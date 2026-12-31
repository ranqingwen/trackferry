import SwiftUI

/// 搜索页：最近搜过 + 曲库里的歌手 / 专辑 / 歌曲。
///
/// 版式跟 PWA 手机端一致：大标题「搜索」+「播放到 本机」胶囊、搜索框、
/// 「最近搜过」词胶囊（点一下直接搜）、歌手横向头像、专辑与歌曲分组。
/// 线上音源的搜索等线上播放接好再上。
struct SearchView: View {

    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var player = AudioPlayerManager.shared
    @ObservedObject private var store = LibraryStore.shared

    @State private var keyword = ""
    @State private var recent: [String] = UserDefaults.standard.stringArray(forKey: Self.recentKey) ?? []
    @State private var response: SearchResponse?
    @State private var isSearching = false
    @State private var errorText: String?
    @State private var selectedAlbum: Album?
    @State private var selectedArtist: Artist?
    @State private var showAllArtists = false
    @State private var showAllAlbums = false
    @State private var showAllSongs = false

    private static let recentKey = "tf.recentSearch"
    private static let recentLimit = 12

    private var trimmed: String {
        keyword.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var tracks: [Song] { response?.tracks ?? [] }
    private var artists: [Artist] { response?.artists ?? [] }
    private var albums: [Album] { response?.albums ?? [] }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                HStack(alignment: .center) {
                    TFPageTitle(text: "搜索")
                    Spacer(minLength: 0)
                    TFPill(icon: "display", label: "播放到", value: "本机")
                }

                TFSearchField(placeholder: "歌名、歌手、专辑", text: $keyword, autoFocus: true) {
                    Task { await run(trimmed) }
                }

                if let errorText {
                    Text(errorText)
                        .font(.system(size: 13))
                        .foregroundStyle(TF.bad)
                }

                if response == nil && !isSearching {
                    recentSection
                } else if isSearching {
                    ProgressView("正在搜索…")
                        .tint(TF.ink)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 40)
                } else if tracks.isEmpty && artists.isEmpty && albums.isEmpty {
                    Text("曲库里没有「\(trimmed)」")
                        .font(.system(size: 14))
                        .foregroundStyle(TF.ink2)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 40)
                } else {
                    resultSections
                }
            }
            .padding(.horizontal, 16)
            .padding(.top, 12)
            .padding(.bottom, 40)
        }
        .background(TFBackground())
        .preferredColorScheme(.dark)
        .sheet(item: $selectedAlbum) { album in
            AlbumSongsView(album: album, songs: store.songs(ofAlbum: album.id))
        }
        .sheet(item: $selectedArtist) { artist in
            ArtistSongsView(artist: artist, songs: store.songs(ofArtist: artist.name))
        }
    }

    // MARK: 最近搜过

    private var recentSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            if !recent.isEmpty {
                HStack {
                    Text("最近搜过")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(TF.ink)
                    Spacer(minLength: 8)
                    Button {
                        recent = []
                        UserDefaults.standard.removeObject(forKey: Self.recentKey)
                    } label: {
                        Text("清空")
                            .font(.system(size: 13))
                            .foregroundStyle(TF.ink3)
                            .padding(.vertical, 8)
                            .padding(.leading, 14)
                    }
                    .buttonStyle(.plain)
                }

                FlowChips(words: recent) { word in
                    keyword = word
                    Task { await run(word) }
                }
            } else {
                Text("搜歌名、歌手或专辑。")
                    .font(.system(size: 14))
                    .foregroundStyle(TF.ink2)
            }
        }
    }

    // MARK: 结果

    @ViewBuilder
    private var resultSections: some View {
        if !artists.isEmpty {
            VStack(alignment: .leading, spacing: 12) {
                TFSectionHead(
                    title: "歌手",
                    count: "\(artists.count)",
                    more: artists.count > 6 && !showAllArtists ? "看全部" : nil,
                    onMore: { withAnimation { showAllArtists = true } }
                )
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(alignment: .top, spacing: 18) {
                        ForEach(showAllArtists ? artists : Array(artists.prefix(6))) { artist in
                            Button {
                                selectedArtist = artist
                            } label: {
                                VStack(spacing: 8) {
                                    CoverImage(id: artist.cover, size: .medium, corner: 46)
                                        .frame(width: 92, height: 92)
                                    Text(artist.name)
                                        .font(.system(size: 14))
                                        .foregroundStyle(TF.ink)
                                        .lineLimit(1)
                                }
                                .frame(width: 92)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.horizontal, 2)
                }
            }
        }

        if !albums.isEmpty {
            VStack(alignment: .leading, spacing: 12) {
                TFSectionHead(
                    title: "专辑",
                    count: "\(albums.count)",
                    more: albums.count > 6 && !showAllAlbums ? "看全部" : nil,
                    onMore: { withAnimation { showAllAlbums = true } }
                )
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(alignment: .top, spacing: 14) {
                        ForEach(showAllAlbums ? albums : Array(albums.prefix(6))) { album in
                            Button {
                                selectedAlbum = album
                            } label: {
                                VStack(alignment: .leading, spacing: 6) {
                                    CoverImage(id: album.cover ?? album.id, size: .medium, corner: 10)
                                        .frame(width: 124, height: 124)
                                    Text(album.name)
                                        .font(.system(size: 14))
                                        .foregroundStyle(TF.ink)
                                        .lineLimit(1)
                                    Text(album.artist)
                                        .font(.system(size: 12))
                                        .foregroundStyle(TF.ink3)
                                        .lineLimit(1)
                                }
                                .frame(width: 124, alignment: .leading)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.horizontal, 2)
                }
            }
        }

        if !tracks.isEmpty {
            VStack(alignment: .leading, spacing: 4) {
                TFSectionHead(
                    title: "歌曲",
                    count: tracks.count > 60 ? "60+" : "\(tracks.count)",
                    more: tracks.count > 8 && !showAllSongs ? "看全部" : nil,
                    onMore: { withAnimation { showAllSongs = true } }
                )
                LazyVStack(spacing: 0) {
                    ForEach(showAllSongs ? tracks : Array(tracks.prefix(8))) { song in
                        SongRow(song: song, isCurrent: player.current?.id == song.id) {
                            player.play(song, queue: tracks)
                        }
                    }
                }
            }
        }
    }

    // MARK: 搜索

    private func run(_ word: String) async {
        let query = word.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return }
        remember(query)
        isSearching = true
        errorText = nil
        showAllArtists = false
        showAllAlbums = false
        showAllSongs = false
        do {
            response = try await APIClient.shared.search(query, scope: .library)
        } catch {
            errorText = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
            response = nil
        }
        isSearching = false
    }

    private func remember(_ word: String) {
        var list = recent.filter { $0 != word }
        list.insert(word, at: 0)
        list = Array(list.prefix(Self.recentLimit))
        recent = list
        UserDefaults.standard.set(list, forKey: Self.recentKey)
    }
}

/// 词胶囊：按行自动折行，跟 PWA 的「最近搜过」一样。
struct FlowChips: View {

    let words: [String]
    let action: (String) -> Void

    private var rows: [[String]] {
        var rows: [[String]] = [[]]
        var width: CGFloat = 0
        for word in words {
            // 粗估宽度：13px 字号下，一个汉字约 13pt、其余约 7pt，再加左右 padding。
            let textWidth = word.reduce(0) { acc, character in
                let scalar = character.unicodeScalars.first?.value ?? 0
                return acc + (scalar > 0x2E80 ? 13 : 7)
            }
            let w = CGFloat(textWidth) + 24
            if width + w > 340, !rows[rows.count - 1].isEmpty {
                rows.append([])
                width = 0
            }
            rows[rows.count - 1].append(word)
            width += w + 8
        }
        return rows
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ForEach(rows.indices, id: \.self) { index in
                HStack(spacing: 8) {
                    ForEach(rows[index], id: \.self) { word in
                        Button {
                            action(word)
                        } label: {
                            Text(word)
                                .font(.system(size: 13))
                                .foregroundStyle(TF.ink2)
                                .padding(.horizontal, 12)
                                .frame(height: 32)
                                .background(TF.ink.opacity(0.08), in: Capsule())
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
    }
}
