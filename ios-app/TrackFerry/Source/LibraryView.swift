import SwiftUI

/// 首页：曲库。
///
/// 版式跟网页版曲库页一致 —— 顶上「新到的专辑」横着铺封面墙，下面专辑网格，
/// 最后是「全部歌曲」列表（默认按最近收录，可切歌名）。
/// 底部挂一条悬浮的迷你播放栏，点开是全屏播放页。
struct LibraryView: View {

    @ObservedObject private var player = AudioPlayerManager.shared

    @State private var snapshot: LibrarySnapshot?
    @State private var isLoading = false
    @State private var errorText: String?
    @State private var sortByName = false
    @State private var selectedAlbum: Album?
    @State private var showNowPlaying = false

    // MARK: 派生数据

    private var albums: [Album] { snapshot?.albums ?? [] }
    private var songs: [Song] { snapshot?.tracks ?? [] }

    /// 新到的专辑：按入库时间新的在前，取前 12 张。
    private var newest: [Album] {
        Array(albums.sorted { ($0.addedMs ?? 0) > ($1.addedMs ?? 0) }.prefix(12))
    }

    private var sortedSongs: [Song] {
        sortByName
            ? songs.sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
            : songs.sorted { ($0.addedMs ?? 0) > ($1.addedMs ?? 0) }
    }

    private func songs(of album: Album) -> [Song] {
        songs
            .filter { $0.albumId == album.id }
            .sorted { ($0.discNo ?? 0, $0.trackNo ?? 0) < ($1.discNo ?? 0, $1.trackNo ?? 0) }
    }

    // MARK: 视图

    var body: some View {
        NavigationStack {
            Group {
                if let snapshot, !snapshot.tracks.isEmpty {
                    content
                } else if isLoading {
                    ProgressView("正在同步曲库…")
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    emptyState
                }
            }
            .navigationTitle("曲库")
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button {
                        Task { await load() }
                    } label: {
                        Image(systemName: "arrow.clockwise")
                    }
                    .disabled(isLoading)
                    .accessibilityLabel("重新同步")
                }
            }
        }
        .task {
            // 只在第一次进来时拉，之后下拉刷新。
            if snapshot == nil { await load() }
        }
        .sheet(item: $selectedAlbum) { album in
            AlbumSongsView(album: album, songs: songs(of: album))
        }
        .fullScreenCover(isPresented: $showNowPlaying) {
            NowPlayingView()
        }
        // 底部悬浮播放栏：挂在安全区里，内容不会被它盖住。
        .safeAreaInset(edge: .bottom) {
            if player.current != nil {
                MiniPlayerBar(isExpanded: $showNowPlaying)
                    .padding(.horizontal, 12)
                    .padding(.bottom, 6)
            }
        }
    }

    private var content: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 28) {
                if let errorText {
                    Text(errorText)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .padding(.horizontal)
                }

                if !newest.isEmpty {
                    sectionTitle("新到的专辑")
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(alignment: .top, spacing: 14) {
                            ForEach(newest) { album in
                                AlbumWallTile(album: album) { selectedAlbum = album }
                            }
                        }
                        .padding(.horizontal)
                    }
                }

                if !albums.isEmpty {
                    sectionTitle("专辑")
                    LazyVGrid(
                        columns: [GridItem(.adaptive(minimum: 108), spacing: 14)],
                        spacing: 18
                    ) {
                        ForEach(albums) { album in
                            AlbumGridTile(album: album) { selectedAlbum = album }
                        }
                    }
                    .padding(.horizontal)
                }

                songSection
            }
            .padding(.vertical, 12)
        }
        .refreshable { await load() }
    }

    private var songSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                sectionTitle("全部歌曲")
                if !songs.isEmpty {
                    Text("\(songs.count)")
                        .font(.subheadline)
                        .foregroundStyle(.tertiary)
                }
                Spacer()
                // 跟网页版同一套分段控件：最近收录 / 歌名。
                Picker("排序", selection: $sortByName) {
                    Text("最近收录").tag(false)
                    Text("歌名").tag(true)
                }
                .pickerStyle(.segmented)
                .frame(width: 168)
            }
            .padding(.horizontal)

            LazyVStack(spacing: 0) {
                ForEach(sortedSongs) { song in
                    SongRow(song: song, isCurrent: player.current?.id == song.id) {
                        // 整份列表当队列，播完自动接下一首。
                        player.play(song, queue: sortedSongs)
                    }
                    Divider().padding(.leading, 64)
                }
            }
        }
    }

    private var emptyState: some View {
        VStack(spacing: 14) {
            Image(systemName: "music.note.list")
                .font(.system(size: 40))
                .foregroundStyle(.tertiary)
            Text(errorText ?? "曲库还是空的")
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
            Button("重新同步") {
                Task { await load() }
            }
            .buttonStyle(.bordered)
        }
        .padding(32)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func sectionTitle(_ text: String) -> some View {
        Text(text)
            .font(.headline)
            .padding(.horizontal)
    }

    // MARK: 数据

    private func load() async {
        isLoading = true
        errorText = nil
        do {
            snapshot = try await APIClient.shared.fetchFullLibrary()
        } catch {
            errorText = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
            // 令牌失效：清掉它并发通知，入口会切回连接页重新登录。
            if let apiError = error as? APIError, case .unauthorized = apiError {
                APIClient.shared.logout()
                NotificationCenter.default.post(name: .trackFerrySignedOut, object: nil)
            }
        }
        isLoading = false
    }
}

// MARK: - 专辑

/// 横排封面墙里的一张：封面 + 专辑名 + 歌手。
private struct AlbumWallTile: View {
    let album: Album
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 6) {
                CoverImage(id: album.cover ?? album.id, size: .medium, corner: 12)
                    .frame(width: 148, height: 148)
                Text(album.name)
                    .font(.subheadline)
                    .lineLimit(1)
                Text(album.artist)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            .frame(width: 148, alignment: .leading)
        }
        .buttonStyle(.plain)
    }
}

/// 网格里的一张。
private struct AlbumGridTile: View {
    let album: Album
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 6) {
                CoverImage(id: album.cover ?? album.id, size: .small, corner: 10)
                    .aspectRatio(1, contentMode: .fit)
                Text(album.name)
                    .font(.footnote)
                    .lineLimit(1)
                Text(album.artist)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
        }
        .buttonStyle(.plain)
    }
}

/// 专辑详情：这专辑里按碟号、音轨号排好的歌。
private struct AlbumSongsView: View {
    let album: Album
    let songs: [Song]

    @ObservedObject private var player = AudioPlayerManager.shared
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                Section {
                    HStack(spacing: 14) {
                        CoverImage(id: album.cover ?? album.id, size: .medium, corner: 12)
                            .frame(width: 84, height: 84)
                        VStack(alignment: .leading, spacing: 4) {
                            Text(album.name).font(.headline).lineLimit(2)
                            Text(album.artist).font(.subheadline).foregroundStyle(.secondary)
                            Text("\(songs.count) 首").font(.caption).foregroundStyle(.tertiary)
                        }
                    }
                    .padding(.vertical, 4)

                    if !songs.isEmpty {
                        Button {
                            player.play(songs[0], queue: songs)
                        } label: {
                            Label("播放全部", systemImage: "play.fill")
                        }
                    }
                }

                Section {
                    ForEach(songs) { song in
                        SongRow(song: song, isCurrent: player.current?.id == song.id) {
                            player.play(song, queue: songs)
                        }
                    }
                }
            }
            .navigationTitle(album.name)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button("完成") { dismiss() }
                }
            }
        }
    }
}

// MARK: - 歌曲行

/// 一行歌：封面 + 歌名 + 歌手·专辑 + 正在播放的标记。
struct SongRow: View {
    let song: Song
    let isCurrent: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 12) {
                CoverImage(id: song.cover ?? song.albumId, size: .small, corner: 8)
                    .frame(width: 44, height: 44)

                VStack(alignment: .leading, spacing: 2) {
                    Text(song.title)
                        .font(.body)
                        .foregroundStyle(isCurrent ? Color.accentColor : .primary)
                        .lineLimit(1)
                    Text(subtitle)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }

                Spacer(minLength: 8)

                if isCurrent {
                    Image(systemName: "waveform")
                        .foregroundStyle(Color.accentColor)
                        .font(.footnote)
                } else if song.favorite == true {
                    Image(systemName: "heart.fill")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            .padding(.horizontal)
            .padding(.vertical, 8)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private var subtitle: String {
        [song.artist, song.album].compactMap { $0 }.joined(separator: " · ")
    }
}

// MARK: - 封面

/// 带鉴权头的封面图。
///
/// `AsyncImage` 不能自定义请求头，而 `/cover/{id}` 要 Bearer 令牌，所以自己拉。
/// 取不到就留一块灰底，不阻塞列表。
struct CoverImage: View {
    let id: String?
    var size: CoverSize = .medium
    var corner: CGFloat = 10

    @State private var image: UIImage?

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: corner, style: .continuous)
                .fill(Color.primary.opacity(0.08))
            if let image {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFill()
            } else {
                Image(systemName: "music.note")
                    .font(.caption)
                    .foregroundStyle(.tertiary)
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: corner, style: .continuous))
        // id 变了（列表复用了行）就重拉。
        .task(id: id) {
            await load()
        }
    }

    private func load() async {
        guard let id, let url = try? APIClient.shared.coverURL(id: id, size: size) else { return }
        var request = URLRequest(url: url)
        for (field, value) in APIClient.shared.authHeaders {
            request.setValue(value, forHTTPHeaderField: field)
        }
        guard let (data, _) = try? await URLSession.shared.data(for: request),
              let loaded = UIImage(data: data),
              !Task.isCancelled else { return }
        image = loaded
    }
}

// MARK: - 预览

#Preview {
    LibraryView()
}
