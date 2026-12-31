import SwiftUI

/// 「曲库」页。
///
/// 版式跟 PWA 手机端一致：「播放到 本机」胶囊 → 大标题「N 首歌曲」→ 副标题
/// （专辑数、歌手数）→ 搜索框 → 三行专辑封面墙（横向滚动）→「换一批」→ 全部歌曲。
struct LibraryView: View {

    var onOpenSearch: () -> Void

    @ObservedObject private var player = AudioPlayerManager.shared
    @ObservedObject private var store = LibraryStore.shared

    @State private var sortByName = false
    @State private var selectedAlbum: Album?
    /// 「换一批」：把封面墙的起点往后挪一批。
    @State private var wallOffset = 0

    private var songs: [Song] { store.tracks }
    private var albums: [Album] { store.albums }

    private var sortedSongs: [Song] {
        sortByName
            ? songs.sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
            : songs.sorted { ($0.addedMs ?? 0) > ($1.addedMs ?? 0) }
    }

    /// 封面墙：按入库时间新的在前，三张一列。
    private var wallColumns: [[Album]] {
        let ordered = albums.sorted { ($0.addedMs ?? 0) > ($1.addedMs ?? 0) }
        guard !ordered.isEmpty else { return [] }
        let start = wallOffset % ordered.count
        let rotated = Array(ordered[start...] + ordered[..<start])
        let picked = Array(rotated.prefix(36))
        return stride(from: 0, to: picked.count, by: 3).map {
            Array(picked[$0..<min($0 + 3, picked.count)])
        }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                TFPill(icon: "display", label: "播放到", value: "本机")

                TFPageTitle(text: "\(songs.count.formatted()) 首歌曲")

                Text("\(albums.count) 张专辑，\(store.artists.count) 位歌手")
                    .font(.system(size: 14))
                    .foregroundStyle(TF.ink2)

                Button(action: onOpenSearch) {
                    TFSearchField(placeholder: "歌名、歌手、专辑", text: .constant(""))
                        .allowsHitTesting(false)
                }
                .buttonStyle(.plain)

                if let errorText = store.errorText {
                    Text(errorText)
                        .font(.system(size: 13))
                        .foregroundStyle(TF.bad)
                }

                if store.isLoading && songs.isEmpty {
                    ProgressView("正在同步曲库…")
                        .tint(TF.ink)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 60)
                } else {
                    wall

                    HStack(spacing: 12) {
                        Spacer(minLength: 0)
                        Button {
                            withAnimation(.easeInOut(duration: 0.2)) { wallOffset += 12 }
                        } label: {
                            HStack(spacing: 6) {
                                Image(systemName: "arrow.clockwise")
                                Text("换一批")
                            }
                            .font(.system(size: 14))
                            .foregroundStyle(TF.ink)
                            .padding(.horizontal, 18)
                            .padding(.vertical, 10)
                            .tfGlass(corner: 20, stroke: 0.18)
                        }
                        .buttonStyle(.plain)
                        Spacer(minLength: 0)
                    }
                    .padding(.top, 4)

                    songSection
                }
            }
            .padding(.horizontal, 16)
            .padding(.top, 8)
            .padding(.bottom, 150)
        }
        .task {
            await store.load()
        }
        .refreshable {
            await store.load(force: true)
        }
        .sheet(item: $selectedAlbum) { album in
            AlbumSongsView(album: album, songs: store.songs(ofAlbum: album.id))
        }
    }

    // MARK: 封面墙

    private var wall: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(alignment: .top, spacing: 10) {
                ForEach(wallColumns.indices, id: \.self) { index in
                    VStack(spacing: 10) {
                        ForEach(wallColumns[index]) { album in
                            Button {
                                selectedAlbum = album
                            } label: {
                                CoverImage(id: album.cover ?? album.id, size: .medium, corner: 8)
                                    .frame(width: 118, height: 118)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }
            .padding(.horizontal, 2)
        }
    }

    // MARK: 全部歌曲

    private var songSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                TFSectionHead(title: "全部歌曲", count: songs.isEmpty ? nil : "\(songs.count)")
                Picker("排序", selection: $sortByName) {
                    Text("最近收录").tag(false)
                    Text("歌名").tag(true)
                }
                .pickerStyle(.segmented)
                .frame(width: 168)
            }

            LazyVStack(spacing: 0) {
                ForEach(sortedSongs) { song in
                    SongRow(song: song, isCurrent: player.current?.id == song.id) {
                        // 整份列表当队列，播完自动接下一首。
                        player.play(song, queue: sortedSongs)
                    }
                }
            }
        }
    }
}
