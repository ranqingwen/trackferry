import SwiftUI

/// 千分位：1119 → 「1,119」。跟 PWA 的 `toLocaleString('zh-CN')` 一样。
func tfCount(_ value: Int) -> String {
    let formatter = NumberFormatter()
    formatter.locale = Locale(identifier: "zh_CN")
    formatter.numberStyle = .decimal
    formatter.usesGroupingSeparator = true
    return formatter.string(from: NSNumber(value: value)) ?? "\(value)"
}

/// 「曲库」页。
///
/// 版式跟 PWA 手机端的 `Front` 一致：「播放到 本机」胶囊 → 大标题「N 首歌」→ 副标题
/// （专辑数、歌手数、来源）→ 搜索入口 → 三行专辑封面墙 → 「缺歌 N / 换一批」
/// → 新到的专辑 → 歌手 → 全部歌曲（分页）。
struct LibraryView: View {

    var onOpenSearch: () -> Void

    @ObservedObject private var player = AudioPlayerManager.shared

    @State private var status: LibraryStatus?
    @State private var sources: LibrarySources?
    @State private var shelf: Shelf?
    @State private var lack = 0
    @State private var errorText: String?
    @State private var isLoading = false
    @State private var isRedrawing = false

    @State private var selectedAlbum: Album?
    @State private var selectedArtist: Artist?
    @State private var showMissing = false
    @State private var catalogKind: CatalogKind?

    // 全部歌曲那一段
    @State private var allSongs: CatalogPage<Song>?
    @State private var allSongsSort: CatalogSort = .added
    @State private var allSongsPage = 1
    @State private var allSongsLoading = false
    @State private var allSongsError: String?

    // MARK: 取数

    private var tracks: Int { status?.tracks ?? 0 }
    private var running: Bool { status?.running ?? false }

    private var titleCount: Int {
        guard let status else { return 0 }
        return running ? max(status.seen, status.tracks) : status.tracks
    }

    private var subtitle: String {
        guard let status else { return "" }
        if running { return "正在读取曲库" }
        var parts: [String] = []
        if let albums = shelf?.albums, albums > 0 { parts.append("\(tfCount(albums)) 张专辑") }
        parts.append("\(tfCount(status.artists)) 位歌手")
        let names = sourceNames
        if !names.isEmpty {
            parts.append("来自\(names.joined(separator: "、"))")
        } else if status.tracks > 0 {
            parts.append("来自音乐文件夹")
        }
        return parts.joined(separator: "，")
    }

    /// 曲库来源的名字，按先后：飞牛音乐、Navidrome、Jellyfin、Emby、音乐文件夹。
    private var sourceNames: [String] {
        guard let use = sources else { return [] }
        let servers = use.servers ?? []
        return (use.order ?? []).map { kind in
            if kind == "files" { return "音乐文件夹" }
            return servers.first { $0.kind == kind }?.name ?? kind
        }
    }

    private var wall: [Album] { shelf?.wall ?? [] }
    private var showWall: Bool { wall.count > 11 }
    private var newest: [Album] { shelf?.newest ?? [] }
    private var artists: [Artist] { shelf?.artists ?? [] }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                TFPill(icon: "display", label: "播放到", value: "本机")

                TFPageTitle(text: "\(tfCount(titleCount)) 首歌")

                Text(subtitle)
                    .font(.system(size: 14))
                    .foregroundStyle(TF.ink2)

                Button(action: onOpenSearch) {
                    TFSearchField(placeholder: "歌名、歌手、专辑", text: .constant(""))
                        .allowsHitTesting(false)
                }
                .buttonStyle(.plain)

                if let errorText {
                    Text(errorText)
                        .font(.system(size: 13))
                        .foregroundStyle(TF.bad)
                }

                if status == nil && isLoading {
                    ProgressView("正在读取曲库…")
                        .tint(TF.ink)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 60)
                } else {
                    if showWall {
                        wallView
                    }

                    if shelf != nil || lack > 0 {
                        pills
                    }

                    if let albums = shelf?.albums, albums > 0 {
                        newestSection
                    }

                    if (status?.artists ?? 0) > 0 {
                        artistSection
                    }

                    if tracks > 0 && !running {
                        allSongsSection
                    }
                }
            }
            .padding(.horizontal, 16)
            .padding(.top, 8)
            .padding(.bottom, 150)
        }
        .task { await load() }
        .refreshable { await load(force: true) }
        .sheet(item: $selectedAlbum) { album in
            AlbumSongsView(album: album)
        }
        .sheet(item: $selectedArtist) { artist in
            ArtistSongsView(artist: artist)
        }
        .sheet(isPresented: $showMissing) {
            MissingSongsView()
        }
        .sheet(item: $catalogKind) { kind in
            CatalogListView(kind: kind)
        }
    }

    // MARK: 封面墙

    /// 三行专辑墙：第 r 行放第 r、r+3、r+6… 张，横向滚动。
    private var wallView: some View {
        let rows: [[Album]] = (0..<3).map { r in
            wall.enumerated().compactMap { item in
                item.offset % 3 == r ? item.element : nil
            }
        }
        return ScrollView(.horizontal, showsIndicators: false) {
            HStack(alignment: .top, spacing: 10) {
                ForEach(rows.indices, id: \.self) { index in
                    VStack(spacing: 10) {
                        ForEach(rows[index]) { album in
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

    // MARK: 缺歌 / 换一批

    private var pills: some View {
        HStack(spacing: 12) {
            Spacer(minLength: 0)
            if lack > 0 {
                Button {
                    showMissing = true
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "circle.dashed")
                            .font(.system(size: 14))
                        Text("缺歌")
                            .font(.system(size: 14))
                            .foregroundStyle(TF.ink2)
                        Text(tfCount(lack))
                            .font(.system(size: 14, weight: .medium))
                            .foregroundStyle(TF.stone)
                    }
                    .foregroundStyle(TF.ink)
                    .padding(.horizontal, 18)
                    .padding(.vertical, 10)
                    .tfGlass(corner: 20, stroke: 0.18)
                }
                .buttonStyle(.plain)
            }
            if shelf != nil {
                Button {
                    Task { await redraw() }
                } label: {
                    HStack(spacing: 6) {
                        if isRedrawing {
                            ProgressView().tint(TF.ink).frame(width: 16, height: 16)
                        } else {
                            Image(systemName: "arrow.clockwise")
                                .font(.system(size: 14))
                        }
                        Text("换一批")
                    }
                    .font(.system(size: 14))
                    .foregroundStyle(TF.ink)
                    .padding(.horizontal, 18)
                    .padding(.vertical, 10)
                    .tfGlass(corner: 20, stroke: 0.18)
                }
                .buttonStyle(.plain)
                .disabled(isRedrawing)
            }
            Spacer(minLength: 0)
        }
    }

    // MARK: 新到的专辑

    private var newestSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            TFSectionHead(
                title: newest.isEmpty ? "专辑" : "新到的专辑",
                more: "看全部专辑"
            ) {
                catalogKind = .albums
            }
            if newest.isEmpty {
                Text("曲库里还没有专辑。")
                    .font(.system(size: 13))
                    .foregroundStyle(TF.ink3)
            } else {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(alignment: .top, spacing: 12) {
                        ForEach(newest.prefix(20)) { album in
                            Button {
                                selectedAlbum = album
                            } label: {
                                AlbumTile(album: album, width: 118)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }
        }
    }

    // MARK: 歌手

    private var artistSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            TFSectionHead(title: "歌手", more: "看全部歌手") {
                catalogKind = .artists
            }
            if artists.isEmpty {
                Text("曲库里还没有歌手。")
                    .font(.system(size: 13))
                    .foregroundStyle(TF.ink3)
            } else {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(alignment: .top, spacing: 14) {
                        ForEach(artists) { artist in
                            Button {
                                selectedArtist = artist
                            } label: {
                                ArtistTile(artist: artist, width: 92)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }
        }
    }

    // MARK: 全部歌曲

    private var allSongsSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text("全部歌曲")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(TF.ink)
                Text(tfCount(allSongs?.total ?? tracks))
                    .font(.system(size: 13))
                    .foregroundStyle(TF.ink3)
                Spacer(minLength: 8)
                ForEach(CatalogKind.tracks.sorts, id: \.self) { option in
                    Button {
                        guard option != allSongsSort else { return }
                        allSongsSort = option
                        allSongsPage = 1
                        Task { await loadAllSongs() }
                    } label: {
                        Text(option.label)
                            .font(.system(size: 13, weight: option == allSongsSort ? .semibold : .regular))
                            .foregroundStyle(option == allSongsSort ? TF.stone : TF.ink3)
                    }
                    .buttonStyle(.plain)
                }
            }

            if let allSongsError {
                Text(allSongsError)
                    .font(.system(size: 13))
                    .foregroundStyle(TF.bad)
            }

            if allSongsLoading && allSongs == nil {
                ProgressView("正在加载歌曲…")
                    .tint(TF.ink)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 24)
            } else if let page = allSongs {
                LazyVStack(spacing: 0) {
                    ForEach(page.items) { song in
                        SongRow(song: song, isCurrent: player.current?.id == song.id, tech: tfTechLine(song)) {
                            player.play(song, queue: page.items)
                        }
                    }
                }
                pager(page)
            }
        }
    }

    private func pager(_ page: CatalogPage<Song>) -> some View {
        HStack(spacing: 12) {
            Button {
                guard page.page > 1 else { return }
                allSongsPage = page.page - 1
                Task { await loadAllSongs() }
            } label: {
                Label("上一页", systemImage: "chevron.left")
                    .font(.system(size: 13))
            }
            .buttonStyle(.plain)
            .foregroundStyle(page.page > 1 ? TF.ink : TF.ink3)
            .disabled(page.page <= 1)

            Spacer(minLength: 0)

            Text("\(page.page) / \(max(page.pages, 1))")
                .font(.system(size: 13).monospacedDigit())
                .foregroundStyle(TF.ink3)

            Spacer(minLength: 0)

            Button {
                guard page.page < page.pages else { return }
                allSongsPage = page.page + 1
                Task { await loadAllSongs() }
            } label: {
                HStack(spacing: 4) {
                    Text("下一页")
                    Image(systemName: "chevron.right")
                }
                .font(.system(size: 13))
            }
            .buttonStyle(.plain)
            .foregroundStyle(page.page < page.pages ? TF.ink : TF.ink3)
            .disabled(page.page >= page.pages)
        }
        .foregroundStyle(TF.ink)
        .padding(.top, 8)
    }

    // MARK: 动作

    private func load(force: Bool = false) async {
        if status != nil && !force { return }
        isLoading = true
        errorText = nil
        do {
            async let statusTask = APIClient.shared.libraryStatus()
            async let shelfTask = APIClient.shared.shelf()
            async let lackTask = APIClient.shared.missingSongs()
            let (s, sh, missing) = try await (statusTask, shelfTask, lackTask)
            status = s.library
            sources = s.use
            shelf = sh
            lack = missing.count
        } catch {
            errorText = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
            if let apiError = error as? APIError, case .unauthorized = apiError {
                APIClient.shared.logout()
                NotificationCenter.default.post(name: .trackFerrySignedOut, object: nil)
            }
        }
        isLoading = false
        await loadAllSongs()
    }

    /// 「换一批」只重抽上面那面专辑墙：下面的东西不动，页面不会跳。
    private func redraw() async {
        guard !isRedrawing else { return }
        isRedrawing = true
        defer { isRedrawing = false }
        do {
            let next = try await APIClient.shared.wall()
            if let current = shelf {
                shelf = Shelf(
                    newest: current.newest,
                    wall: next,
                    artists: current.artists,
                    favorites: current.favorites,
                    picks: current.picks,
                    round: current.round,
                    albums: current.albums
                )
            }
            errorText = nil
        } catch {
            errorText = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
        }
    }

    private func loadAllSongs() async {
        allSongsLoading = true
        allSongsError = nil
        do {
            allSongs = try await APIClient.shared.catalogTracks(page: allSongsPage, sort: allSongsSort)
        } catch {
            allSongsError = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
        }
        allSongsLoading = false
    }
}

// MARK: - 目录页（全部歌手 / 全部专辑 / 全部歌曲）

extension CatalogKind: Identifiable {
    var id: String { rawValue }
}

/// 「看全部」进去的目录页：歌手 / 专辑 / 歌曲，带排序和分页。
struct CatalogListView: View {

    let kind: CatalogKind

    @ObservedObject private var player = AudioPlayerManager.shared
    @Environment(\.dismiss) private var dismiss

    @State private var page = 1
    @State private var sort: CatalogSort
    @State private var albums: CatalogPage<Album>?
    @State private var artists: CatalogPage<Artist>?
    @State private var tracks: CatalogPage<Song>?
    @State private var isLoading = false
    @State private var errorText: String?
    @State private var showSort = false

    @State private var selectedAlbum: Album?
    @State private var selectedArtist: Artist?

    init(kind: CatalogKind) {
        self.kind = kind
        _sort = State(initialValue: kind.sorts.first ?? .added)
    }

    private var total: Int {
        switch kind {
        case .albums: return albums?.total ?? 0
        case .artists: return artists?.total ?? 0
        case .tracks: return tracks?.total ?? 0
        }
    }

    private var pages: Int {
        switch kind {
        case .albums: return albums?.pages ?? 1
        case .artists: return artists?.pages ?? 1
        case .tracks: return tracks?.pages ?? 1
        }
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    TFSectionHead(title: "全部\(kind.title)", count: total > 0 ? "\(tfCount(total)) \(kind.unit)" : nil)

                    bar

                    if let errorText {
                        Text(errorText)
                            .font(.system(size: 13))
                            .foregroundStyle(TF.bad)
                    }

                    if isLoading && total == 0 {
                        ProgressView("正在加载\(kind.title)…")
                            .tint(TF.ink)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 40)
                    } else if total == 0 {
                        Text("曲库里还没有\(kind.title)。")
                            .font(.system(size: 13))
                            .foregroundStyle(TF.ink3)
                    } else {
                        content
                        pager
                    }
                }
                .padding(.horizontal, 16)
                .padding(.top, 8)
                .padding(.bottom, 40)
            }
            .navigationTitle("全部\(kind.title)")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button("完成") { dismiss() }
                }
            }
        }
        .preferredColorScheme(.dark)
        .task { await load() }
        .sheet(item: $selectedAlbum) { album in AlbumSongsView(album: album) }
        .sheet(item: $selectedArtist) { artist in ArtistSongsView(artist: artist) }
        .confirmationDialog("\(kind.title)排序", isPresented: $showSort, titleVisibility: .visible) {
            ForEach(kind.sorts, id: \.self) { option in
                Button(option.label) {
                    guard option != sort else { return }
                    sort = option
                    page = 1
                    Task { await load() }
                }
            }
            Button("取消", role: .cancel) {}
        }
    }

    private var bar: some View {
        HStack(spacing: 8) {
            Text("排序")
                .font(.system(size: 13))
                .foregroundStyle(TF.ink3)
            Button {
                showSort = true
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: "arrow.up.arrow.down")
                        .font(.system(size: 12))
                    Text(sort.label)
                        .font(.system(size: 13))
                }
                .foregroundStyle(TF.ink)
                .padding(.horizontal, 12)
                .padding(.vertical, 7)
                .tfGlass(corner: 16, stroke: 0.18)
            }
            .buttonStyle(.plain)
            Spacer(minLength: 0)
        }
    }

    @ViewBuilder
    private var content: some View {
        switch kind {
        case .albums:
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 14), GridItem(.flexible(), spacing: 14), GridItem(.flexible(), spacing: 14)], spacing: 18) {
                ForEach(albums?.items ?? []) { album in
                    Button {
                        selectedAlbum = album
                    } label: {
                        AlbumTile(album: album, showYear: true)
                    }
                    .buttonStyle(.plain)
                }
            }
        case .artists:
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 14), GridItem(.flexible(), spacing: 14), GridItem(.flexible(), spacing: 14)], spacing: 18) {
                ForEach(artists?.items ?? []) { artist in
                    Button {
                        selectedArtist = artist
                    } label: {
                        ArtistTile(artist: artist, width: 92)
                    }
                    .buttonStyle(.plain)
                }
            }
        case .tracks:
            LazyVStack(spacing: 0) {
                ForEach(tracks?.items ?? []) { song in
                    SongRow(song: song, isCurrent: player.current?.id == song.id, tech: tfTechLine(song)) {
                        player.play(song, queue: tracks?.items ?? [])
                    }
                }
            }
        }
    }

    private var pager: some View {
        HStack(spacing: 12) {
            Button {
                guard page > 1 else { return }
                page -= 1
                Task { await load() }
            } label: {
                Label("上一页", systemImage: "chevron.left").font(.system(size: 13))
            }
            .buttonStyle(.plain)
            .foregroundStyle(page > 1 ? TF.ink : TF.ink3)
            .disabled(page <= 1)

            Spacer(minLength: 0)
            Text("\(page) / \(max(pages, 1))")
                .font(.system(size: 13).monospacedDigit())
                .foregroundStyle(TF.ink3)
            Spacer(minLength: 0)

            Button {
                guard page < pages else { return }
                page += 1
                Task { await load() }
            } label: {
                HStack(spacing: 4) {
                    Text("下一页")
                    Image(systemName: "chevron.right")
                }
                .font(.system(size: 13))
            }
            .buttonStyle(.plain)
            .foregroundStyle(page < pages ? TF.ink : TF.ink3)
            .disabled(page >= pages)
        }
        .foregroundStyle(TF.ink)
        .padding(.top, 8)
    }

    private func load() async {
        isLoading = true
        errorText = nil
        do {
            switch kind {
            case .albums: albums = try await APIClient.shared.catalogAlbums(page: page, sort: sort)
            case .artists: artists = try await APIClient.shared.catalogArtists(page: page, sort: sort)
            case .tracks: tracks = try await APIClient.shared.catalogTracks(page: page, sort: sort)
            }
        } catch {
            errorText = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
        }
        isLoading = false
    }
}
