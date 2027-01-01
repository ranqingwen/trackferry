import SwiftUI

/// 搜索页。
///
/// 版式跟 PWA 手机端 `web/src/pages/Search.tsx` 一致：
/// 搜索框 → 一级「在线音源 / 曲库」→ 二级「全部 / 歌手 / 专辑 / 歌曲」→ 分组结果，
/// 每个分组右上角「看全部」点开切到对应的单项视图。
///
/// 线上歌曲来自一次搜索；线上歌手、线上专辑另走平台目录接口，搜完再补。
struct SearchView: View {

    /// 从「找其它版本 / 搜这位歌手」带进来的初始词。
    var initialText: String = ""

    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var player = AudioPlayerManager.shared
    @ObservedObject private var store = LibraryStore.shared

    @State private var keyword = ""
    @State private var recent: [String] = UserDefaults.standard.stringArray(forKey: Self.recentKey) ?? []
    /// 8.2 搜索书签：置顶常用的搜索词。
    @State private var bookmarks: [String] = UserDefaults.standard.stringArray(forKey: Self.bookmarkKey) ?? []
    @State private var response: SearchResponse?
    @State private var isSearching = false
    @State private var errorText: String?
    @State private var selectedAlbum: Album?
    @State private var selectedArtist: Artist?
    /// 线上歌手 / 线上专辑：另走平台目录接口，搜完再补。
    @State private var onlineArtists: [OnlineShelf] = []
    @State private var onlineAlbums: [OnlineShelf] = []
    @State private var selectedOnlineArtist: IdentifiedShelf?
    @State private var selectedOnlineAlbum: IdentifiedShelf?
    /// 「播放到」面板。
    @State private var showOutputs = false

    /// 一级：看在线音源还是看曲库。
    @State private var side: Side = .here
    /// 二级：看全部还是只看一类。
    @State private var kind: Kind = .all

    private enum Side: String, CaseIterable {
        case online, here
        var title: String { self == .online ? "在线音源" : "曲库" }
    }

    private enum Kind: String, CaseIterable {
        case all, artist, album, song
        var title: String {
            switch self {
            case .all: return "全部"
            case .artist: return "歌手"
            case .album: return "专辑"
            case .song: return "歌曲"
            }
        }
    }

    private static let recentKey = "tf.recentSearch"
    private static let bookmarkKey = "tf.searchBookmarks"
    private static let recentLimit = 12

    private var trimmed: String {
        keyword.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var tracks: [Song] { response?.tracks ?? [] }
    private var artists: [Artist] { response?.artists ?? [] }
    private var albums: [Album] { response?.albums ?? [] }
    private var online: [OnlineCandidate] { response?.online ?? [] }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                HStack(alignment: .center, spacing: 10) {
                    TFPageTitle(text: "搜索")
                    Spacer(minLength: 0)
                    TFPill(icon: "display", label: "播放到", value: "本机") {
                        showOutputs = true
                    }
                    Button {
                        dismiss()
                    } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(TF.ink2)
                            .frame(width: 36, height: 36)
                            .background(TF.ink.opacity(0.08), in: Circle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("关闭搜索")
                }

                HStack(spacing: 10) {
                    TFSearchField(placeholder: "歌名、歌手、专辑", text: $keyword, autoFocus: true) {
                        Task { await run(trimmed) }
                    }
                    // 8.2 把当前词收进书签。
                    Button {
                        toggleBookmark()
                    } label: {
                        Image(systemName: bookmarks.contains(keyword.trimmingCharacters(in: .whitespaces)) ? "star.fill" : "star")
                            .font(.system(size: 16, weight: .medium))
                            .foregroundStyle(TF.ink2)
                            .frame(width: 36, height: 36)
                            .background(TF.ink.opacity(0.08), in: Circle())
                    }
                    .buttonStyle(.plain)
                    .disabled(keyword.trimmingCharacters(in: .whitespaces).isEmpty)
                    .accessibilityLabel("收藏这个搜索词")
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
                } else {
                    tabs
                    results
                }
            }
            .padding(.horizontal, 16)
            .padding(.top, 12)
            .padding(.bottom, 40)
        }
        .background(TFBackground())
        .tfScheme()
        // 从「找其它版本 / 搜这位歌手」带词进来：填好并直接搜。
        .onAppear {
            if !initialText.trimmingCharacters(in: .whitespaces).isEmpty {
                keyword = initialText
                Task { await run(initialText.trimmingCharacters(in: .whitespaces)) }
            }
        }
        .sheet(item: $selectedAlbum) { album in
            AlbumSongsView(album: album, songs: store.songs(ofAlbum: album.id))
        }
        .sheet(item: $selectedArtist) { artist in
            ArtistSongsView(artist: artist, songs: store.songs(ofArtist: artist.name))
        }
        .sheet(item: $selectedOnlineArtist) { item in
            OnlineArtistView(shelf: item.value)
        }
        .sheet(item: $selectedOnlineAlbum) { item in
            OnlineAlbumView(source: item.value.source, id: item.value.id, fallbackName: item.value.name)
        }
        .sheet(isPresented: $showOutputs) { OutputPickerSheet() }
    }

    // MARK: 最近搜过

    private var recentSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            // 8.2 书签：置顶的搜索词。
            if !bookmarks.isEmpty {
                HStack {
                    Text("书签")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(TF.ink)
                    Spacer(minLength: 8)
                    Button {
                        bookmarks = []
                        UserDefaults.standard.removeObject(forKey: Self.bookmarkKey)
                    } label: {
                        Text("清空")
                            .font(.system(size: 13))
                            .foregroundStyle(TF.ink3)
                            .padding(.vertical, 8)
                            .padding(.leading, 14)
                    }
                    .buttonStyle(.plain)
                }
                FlowChips(words: bookmarks) { word in
                    keyword = word
                    Task { await run(word) }
                } onDelete: { word in
                    bookmarks.removeAll { $0 == word }
                    UserDefaults.standard.set(bookmarks, forKey: Self.bookmarkKey)
                }
            }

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
                } onDelete: { word in
                    recent.removeAll { $0 == word }
                    UserDefaults.standard.set(recent, forKey: Self.recentKey)
                }
            } else {
                Text("搜歌名、歌手或专辑。")
                    .font(.system(size: 14))
                    .foregroundStyle(TF.ink2)
            }
        }
    }

    // MARK: 两级切换

    private var tabs: some View {
        VStack(alignment: .leading, spacing: 10) {
            // 一级：在线音源 / 曲库，带各自的数量。
            HStack(spacing: 18) {
                ForEach(Side.allCases, id: \.self) { item in
                    Button {
                        withAnimation(.easeOut(duration: 0.16)) { side = item }
                    } label: {
                        HStack(spacing: 5) {
                            Text(item.title)
                                .font(.system(size: 15, weight: side == item ? .semibold : .regular))
                            Text(countText(item))
                                .font(.system(size: 11))
                                .foregroundStyle(TF.ink3)
                        }
                        .foregroundStyle(side == item ? TF.ink : TF.ink3)
                        .padding(.vertical, 6)
                        .overlay(alignment: .bottom) {
                            if side == item {
                                Rectangle()
                                    .fill(TF.stone)
                                    .frame(height: 2)
                                    .offset(y: 2)
                            }
                        }
                    }
                    .buttonStyle(.plain)
                }
                Spacer(minLength: 0)
            }

            // 二级：全部 / 歌手 / 专辑 / 歌曲。
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(Kind.allCases, id: \.self) { item in
                        Button {
                            withAnimation(.easeOut(duration: 0.16)) { kind = item }
                        } label: {
                            Text(item.title)
                                .font(.system(size: 13, weight: kind == item ? .semibold : .regular))
                                .foregroundStyle(kind == item ? TF.ink : TF.ink2)
                                .padding(.horizontal, 12)
                                .frame(height: 32)
                                .background(
                                    Capsule().fill(kind == item ? TF.ink.opacity(0.16) : TF.ink.opacity(0.07))
                                )
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
    }

    private func countText(_ item: Side) -> String {
        switch item {
        case .online:
            let total = online.count + onlineArtists.count + onlineAlbums.count
            return total == 0 ? "" : (total > 60 ? "60+" : "\(total)")
        case .here:
            let total = tracks.count
            return total == 0 ? "" : (total >= 200 ? "200+" : "\(total)")
        }
    }

    // MARK: 结果

    @ViewBuilder
    private var results: some View {
        if side == .online {
            onlineResults
        } else {
            libraryResults
        }
    }

    @ViewBuilder
    private var libraryResults: some View {
        let showArtists = kind == .all || kind == .artist
        let showAlbums = kind == .all || kind == .album
        let showSongs = kind == .all || kind == .song

        if artists.isEmpty && albums.isEmpty && tracks.isEmpty {
            Text("曲库里没有「\(trimmed)」")
                .font(.system(size: 14))
                .foregroundStyle(TF.ink2)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 40)
        }

        if showArtists && !artists.isEmpty {
            VStack(alignment: .leading, spacing: 12) {
                TFSectionHead(
                    title: "歌手",
                    count: "\(artists.count)",
                    more: kind == .all && artists.count > 12 ? "看全部" : nil,
                    onMore: { withAnimation { kind = .artist } }
                )
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(alignment: .top, spacing: 18) {
                        ForEach(kind == .all ? Array(artists.prefix(12)) : artists) { artist in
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
                                    Text("\(artist.tracks) 首")
                                        .font(.system(size: 12))
                                        .foregroundStyle(TF.ink3)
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

        if showAlbums && !albums.isEmpty {
            VStack(alignment: .leading, spacing: 12) {
                TFSectionHead(
                    title: "专辑",
                    count: "\(albums.count)",
                    more: kind == .all && albums.count > 20 ? "看全部" : nil,
                    onMore: { withAnimation { kind = .album } }
                )
                LazyVGrid(
                    columns: [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)],
                    spacing: 16
                ) {
                    ForEach(kind == .all ? Array(albums.prefix(20)) : albums) { album in
                        Button {
                            selectedAlbum = album
                        } label: {
                            VStack(alignment: .leading, spacing: 6) {
                                CoverImage(id: album.cover ?? album.id, size: .medium, corner: 10)
                                    .aspectRatio(1, contentMode: .fit)
                                Text(album.name)
                                    .font(.system(size: 14))
                                    .foregroundStyle(TF.ink)
                                    .lineLimit(1)
                                Text(albumSubtitle(album))
                                    .font(.system(size: 12))
                                    .foregroundStyle(TF.ink3)
                                    .lineLimit(1)
                            }
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }

        if showSongs && !tracks.isEmpty {
            VStack(alignment: .leading, spacing: 4) {
                TFSectionHead(
                    title: "歌曲",
                    count: tracks.count >= 200 ? "200+" : "\(tracks.count)",
                    more: kind == .all && tracks.count > 8 ? "看全部" : nil,
                    onMore: { withAnimation { kind = .song } }
                )
                LazyVStack(spacing: 0) {
                    ForEach(kind == .all ? Array(tracks.prefix(8)) : tracks) { song in
                        SongRow(song: song, isCurrent: player.current?.id == song.id) {
                            player.play(song, queue: tracks)
                        }
                    }
                }
            }
        }
    }

    @ViewBuilder
    private var onlineResults: some View {
        let showArtists = kind == .all || kind == .artist
        let showAlbums = kind == .all || kind == .album
        let showSongs = kind == .all || kind == .song

        if online.isEmpty && onlineArtists.isEmpty && onlineAlbums.isEmpty {
            Text("在线音源也没有找到。")
                .font(.system(size: 14))
                .foregroundStyle(TF.ink2)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 40)
        }

        if showArtists && !onlineArtists.isEmpty {
            VStack(alignment: .leading, spacing: 12) {
                TFSectionHead(
                    title: "歌手",
                    count: "\(onlineArtists.count)",
                    more: kind == .all && onlineArtists.count > 12 ? "看全部" : nil,
                    onMore: { withAnimation { kind = .artist } }
                )
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(alignment: .top, spacing: 18) {
                        ForEach(kind == .all ? Array(onlineArtists.prefix(12)) : onlineArtists, id: \.identity) { artist in
                            Button {
                                selectedOnlineArtist = IdentifiedShelf(artist)
                            } label: {
                                VStack(spacing: 8) {
                                    CoverImage(id: artist.cover, size: .medium, corner: 46)
                                        .frame(width: 92, height: 92)
                                    Text(artist.name)
                                        .font(.system(size: 14))
                                        .foregroundStyle(TF.ink)
                                        .lineLimit(1)
                                    Text(artist.albums.map { "\($0) 张专辑" } ?? "歌手")
                                        .font(.system(size: 12))
                                        .foregroundStyle(TF.ink3)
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

        if showAlbums && !onlineAlbums.isEmpty {
            VStack(alignment: .leading, spacing: 12) {
                TFSectionHead(
                    title: "专辑",
                    count: "\(onlineAlbums.count)",
                    more: kind == .all && onlineAlbums.count > 20 ? "看全部" : nil,
                    onMore: { withAnimation { kind = .album } }
                )
                LazyVGrid(
                    columns: [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)],
                    spacing: 16
                ) {
                    ForEach(kind == .all ? Array(onlineAlbums.prefix(20)) : onlineAlbums, id: \.identity) { album in
                        Button {
                            selectedOnlineAlbum = IdentifiedShelf(album)
                        } label: {
                            VStack(alignment: .leading, spacing: 6) {
                                CoverImage(id: album.cover, size: .medium, corner: 10)
                                    .aspectRatio(1, contentMode: .fit)
                                Text(album.name)
                                    .font(.system(size: 14))
                                    .foregroundStyle(TF.ink)
                                    .lineLimit(1)
                                Text(album.subtitle)
                                    .font(.system(size: 12))
                                    .foregroundStyle(TF.ink3)
                                    .lineLimit(1)
                            }
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }

        if showSongs && !online.isEmpty {
            VStack(alignment: .leading, spacing: 4) {
                TFSectionHead(
                    title: "歌曲",
                    count: online.count > 60 ? "60+" : "\(online.count)",
                    more: kind == .all && online.count > 8 ? "看全部" : nil,
                    onMore: { withAnimation { kind = .song } }
                )
                LazyVStack(spacing: 0) {
                    ForEach(kind == .all ? Array(online.prefix(8)) : online) { candidate in
                        OnlineCandidateRow(
                            candidate: candidate,
                            isCurrent: player.currentOnlineKey == candidate.key
                        ) {
                            player.play(online: candidate, queue: online)
                        }
                    }
                }
            }
        }
    }

    private func albumSubtitle(_ album: Album) -> String {
        if let year = album.year { return "\(album.artist) · \(year) 年" }
        return album.artist
    }

    // MARK: 搜索

    private func run(_ word: String) async {
        let query = word.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return }
        remember(query)
        isSearching = true
        errorText = nil
        kind = .all
        onlineArtists = []
        onlineAlbums = []
        do {
            // 一次把两边都问回来，切换标签页不用再等。
            response = try await APIClient.shared.search(query, scope: .all)
        } catch {
            errorText = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
            response = nil
        }
        isSearching = false

        // 平台目录（歌手、专辑）走另一批接口，慢一点也正常：搜完再补，搜到别的词就丢掉。
        Task {
            let artists = (try? await APIClient.shared.onlineShelves(kind: "artist", query: query).items) ?? []
            guard trimmed == query else { return }
            onlineArtists = artists
        }
        Task {
            let albums = (try? await APIClient.shared.onlineShelves(kind: "album", query: query).items) ?? []
            guard trimmed == query else { return }
            onlineAlbums = albums
        }
    }

    /// 8.2 收藏 / 取消收藏当前搜索词。
    private func toggleBookmark() {
        let word = keyword.trimmingCharacters(in: .whitespaces)
        guard !word.isEmpty else { return }
        if let idx = bookmarks.firstIndex(of: word) {
            bookmarks.remove(at: idx)
        } else {
            bookmarks.insert(word, at: 0)
        }
        UserDefaults.standard.set(bookmarks, forKey: Self.bookmarkKey)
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
    /// 8.1 单条删除（长按胶囊）。
    var onDelete: ((String) -> Void)? = nil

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
                        .contextMenu {
                            if let onDelete {
                                Button(role: .destructive) {
                                    onDelete(word)
                                } label: {
                                    Label("删除这条", systemImage: "trash")
                                }
                            }
                        }
                    }
                }
            }
        }
    }
}
