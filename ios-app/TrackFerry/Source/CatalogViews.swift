import SwiftUI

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
                        .font(.system(size: 15, weight: .medium))
                        .foregroundStyle(isCurrent ? TF.stone : TF.ink)
                        .lineLimit(1)
                    Text(subtitle)
                        .font(.system(size: 12))
                        .foregroundStyle(TF.ink3)
                        .lineLimit(1)
                }

                Spacer(minLength: 8)

                if isCurrent {
                    Image(systemName: "waveform")
                        .foregroundStyle(TF.stone)
                        .font(.system(size: 13))
                } else if song.favorite == true {
                    Image(systemName: "heart.fill")
                        .font(.system(size: 12))
                        .foregroundStyle(TF.heart)
                }
            }
            .padding(.horizontal, 16)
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
                .fill(TF.ink.opacity(0.08))
            if let image {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFill()
            } else {
                Image(systemName: "music.note")
                    .font(.caption)
                    .foregroundStyle(TF.ink3)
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

// MARK: - 专辑详情

/// 专辑详情：按碟号、音轨号排好的歌。
struct AlbumSongsView: View {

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
                            Text(album.name)
                                .font(.system(size: 17, weight: .semibold))
                                .foregroundStyle(TF.ink)
                                .lineLimit(2)
                            Text(album.artist)
                                .font(.system(size: 14))
                                .foregroundStyle(TF.ink2)
                            Text("\(songs.count) 首")
                                .font(.system(size: 12))
                                .foregroundStyle(TF.ink3)
                        }
                    }
                    .padding(.vertical, 4)

                    if !songs.isEmpty {
                        Button {
                            player.play(songs[0], queue: songs)
                        } label: {
                            Label("播放全部", systemImage: "play.fill")
                                .foregroundStyle(TF.stone)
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
            .listStyle(.plain)
            .navigationTitle(album.name)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button("完成") { dismiss() }
                }
            }
        }
        .preferredColorScheme(.dark)
    }
}

// MARK: - 歌手详情

/// 歌手详情：这位歌手的歌。
struct ArtistSongsView: View {

    let artist: Artist
    let songs: [Song]

    @ObservedObject private var player = AudioPlayerManager.shared
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                Section {
                    HStack(spacing: 14) {
                        CoverImage(id: artist.cover, size: .medium, corner: 40)
                            .frame(width: 72, height: 72)
                        VStack(alignment: .leading, spacing: 4) {
                            Text(artist.name)
                                .font(.system(size: 17, weight: .semibold))
                                .foregroundStyle(TF.ink)
                                .lineLimit(2)
                            Text("\(songs.count) 首")
                                .font(.system(size: 12))
                                .foregroundStyle(TF.ink3)
                        }
                    }
                    .padding(.vertical, 4)

                    if !songs.isEmpty {
                        Button {
                            player.play(songs[0], queue: songs)
                        } label: {
                            Label("播放全部", systemImage: "play.fill")
                                .foregroundStyle(TF.stone)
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
            .listStyle(.plain)
            .navigationTitle(artist.name)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button("完成") { dismiss() }
                }
            }
        }
        .preferredColorScheme(.dark)
    }
}
