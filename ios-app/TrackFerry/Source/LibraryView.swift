import Combine
import SwiftUI

/// 千分位：1119 → 「1,119」。跟 PWA 的 `toLocaleString('zh-CN')` 一样。
func tfCount(_ value: Int) -> String {
    let formatter = NumberFormatter()
    formatter.locale = Locale(identifier: "zh_CN")
    formatter.numberStyle = .decimal
    formatter.usesGroupingSeparator = true
    return formatter.string(from: NSNumber(value: value)) ?? "\(value)"
}

/// 曲库页首屏的一份缓存：再进页面先拿它画出来，后台再问一遍。
///
/// 专辑墙、歌手这些每次进页面都重画，没有缓存的话每次都要重新问一遍、封面重新下载一遍，
/// 页面就一直转圈。
final class LibraryFrontCache: ObservableObject {

    static let shared = LibraryFrontCache()

    @Published var status: LibraryStatus?
    @Published var sources: LibrarySources?
    @Published var shelf: Shelf?
    @Published var lack = 0
    /// 服务器开没开「文件夹视图」（`folders_enabled && folders_available`），没开就不摆文件夹入口。
    @Published var foldersReady = false
    /// 上一次问成功是什么时候。
    @Published var at = Date.distantPast

    private init() {}

    var hasData: Bool { status != nil }

    func adopt(status: LibraryStatus, sources: LibrarySources?, shelf: Shelf, lack: Int, foldersReady: Bool) {
        self.status = status
        self.sources = sources
        self.shelf = shelf
        self.lack = lack
        self.foldersReady = foldersReady
        at = Date()
    }
}

/// 「曲库」页。
///
/// 版式跟 PWA 手机端的 `Front` 一致：「播放到 本机」胶囊 → 大标题「N 首歌」→ 副标题
/// （专辑数、歌手数、来源）→ 搜索入口 → 三行自动漂移的专辑封面墙 → 「缺歌 N / 换一批」
/// → 新到的专辑 → 歌手 → 全部歌曲（分页）。
struct LibraryView: View {

    var onOpenSearch: () -> Void

    /// 批次 35：不再 `@ObservedObject` 整个播放器 —— `position` 每 0.5 秒发布一次，会让整个曲库页
    /// （含专辑墙、新到专辑、歌手网格）跟着重算，点击卡片时很容易被这次重算打断。
    /// 这里只用到 `play` / `current`，直接取单例就好。
    private var player: AudioPlayerManager { AudioPlayerManager.shared }
    /// 首屏数据放在缓存里：进页面先画缓存，再后台刷新。
    @ObservedObject private var cache = LibraryFrontCache.shared

    @State private var errorText: String?
    @State private var isLoading = false
    @State private var isRedrawing = false
    @State private var showOutputs = false
    /// 手指按在专辑墙上时整面墙停住（PWA 是鼠标悬停时停）。

    @State private var selectedAlbum: Album?
    @State private var selectedArtist: Artist?
    @State private var showMissing = false
    @State private var showFolders = false
    @State private var catalogKind: CatalogKind?

    // 全部歌曲那一段
    @State private var allSongs: CatalogPage<Song>?
    @State private var allSongsSort: CatalogSort = .added
    @State private var allSongsPage = 1
    @State private var allSongsLoading = false
    @State private var allSongsError: String?
    /// 批次 14：全部歌曲的「随机播放」（PWA `library_random`）。
    @State private var randomBusy = false

    // MARK: 取数

    private var status: LibraryStatus? { cache.status }
    private var sources: LibrarySources? { cache.sources }
    private var shelf: Shelf? { cache.shelf }
    private var lack: Int { cache.lack }
    /// 文件夹入口只在服务器开了文件夹视图时出现（跟 PWA 的 `foldersReady` 一样）。
    private var foldersReady: Bool { cache.foldersReady }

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
        NavigationStack {
        FoldedScroll(tab: .library) {
            VStack(alignment: .leading, spacing: 16) {
                // 批次 32：和歌单 / 更多 / 推入页统一顶部节奏 —— 胶囊行 34pt，隔 12pt，30pt 大标题。
                VStack(alignment: .leading, spacing: TFHead.gap) {
                    HStack(spacing: 8) {
                        TFPill(icon: "display", label: "播放到", value: "本机") {
                            showOutputs = true
                        }
                        Spacer(minLength: 0)
                    }
                    .frame(height: TFHead.bar)

                    // 批次 33：其他页大标题统一 24pt，曲库「N 首歌」保持 30pt。
                    TFPageTitle(text: "\(tfCount(titleCount)) 首歌", size: 30)

                    VStack(alignment: .leading, spacing: 16) {
                        Text(subtitle)
                            .font(.system(size: 14))
                            .foregroundStyle(TF.ink2)

                        // 曲库页的搜索入口：不做真输入框（之前 TextField 包在 Button 里点不动），
                        // 用一个长得一样的静态胶囊，整块都能点开搜索页。
                        Button(action: onOpenSearch) {
                            HStack(spacing: 8) {
                                Image(systemName: "magnifyingglass")
                                    .font(.system(size: 15, weight: .medium))
                                    .foregroundStyle(TF.ink2)
                                Text("歌名、歌手、专辑")
                                    .font(.system(size: 15))
                                    .foregroundStyle(TF.ink3)
                                Spacer(minLength: 0)
                            }
                            .padding(.horizontal, 14)
                            .frame(height: 44)
                            .background(TF.ink.opacity(0.10), in: Capsule())
                            .contentShape(Capsule())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("搜索歌名、歌手、专辑")

                        if let errorText {
                            Text(errorText)
                                .font(.system(size: 13))
                                .foregroundStyle(TF.bad)
                        }
                    }
                }
                .padding(.horizontal, 16)

                if status == nil && isLoading {
                    ProgressView("正在读取曲库…")
                        .tint(TF.ink)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 60)
                } else {
                    // 专辑墙是通栏的，不跟别的内容一样留边，所以单摆一层。
                    if showWall {
                        wallView
                    }

                    if shelf != nil || lack > 0 || foldersReady {
                        pills
                            .padding(.horizontal, 16)
                    }

                    if let albums = shelf?.albums, albums > 0 {
                        newestSection
                            .padding(.horizontal, 16)
                    }

                    if (status?.artists ?? 0) > 0 {
                        artistSection
                            .padding(.horizontal, 16)
                    }
                    // 批次 28：曲库首页下面不再摆「全部歌曲」（PWA 手机端也去掉了）。
                }
            }
            .padding(.top, TFHead.top)
            .padding(.bottom, 150)
        }
        .task { await load() }
        .refreshable { await load(force: true) }
        .tfNavHidden()
        .tfSwipeBack()
        // 批次 21：全部改成 push 新页面（打开新界面 + 左缘右滑返回），不再弹浮窗。
        .tfPushItem($selectedAlbum) { album in AlbumSongsView(album: album, pushed: true, backTitle: "曲库") }
        .tfPushItem($selectedArtist) { artist in ArtistSongsView(artist: artist, pushed: true, backTitle: "曲库") }
        .tfPush($showMissing) { MissingSongsView(pushed: true) }
        .tfPush($showFolders) { FoldersView(pushed: true) }
        .tfPushItem($catalogKind) { kind in CatalogListView(kind: kind, pushed: true) }
        .sheet(isPresented: $showOutputs) {
            OutputPickerSheet()
        }
        // 此刻页「来源胶囊」：点了歌名旁边的专辑/歌手，直接进对应的专辑页/歌手页。
        .onReceive(NotificationCenter.default.publisher(for: .trackFerryOpenAlbum)) { note in
            if let album = note.object as? Album { tfPushNow($selectedAlbum, album) }
        }
        .onReceive(NotificationCenter.default.publisher(for: .trackFerryOpenArtist)) { note in
            if let artist = note.object as? Artist { tfPushNow($selectedArtist, artist) }
        }
        }
    }

    // MARK: 封面墙

    /// 专辑墙占的高度：三行 110 的封面、两行 14 的缝，上下再各留 26（PWA 的 `padding-block`）。
    private static let wallHeight: CGFloat = 410

    /// 三行专辑墙：第 r 行放第 r、r+3、r+6… 张，整面墙自己慢慢漂，斜着摆。
    ///
    /// 跟 PWA 的 `.wall` 一样：三行各自横着漂（奇偶行反向），整体左倾 2.2°、放大 3%，
    /// 手指按上去就停住。墙比屏幕宽，所以放在一个固定高度的框里裁掉，页面宽度不受它影响。
    private var wallView: some View {
        WallStage(
            albums: wall,
            onOpen: { album in selectedAlbum = album }
        )
        .frame(height: Self.wallHeight)
    }

    // MARK: 缺歌 / 换一批

    private var pills: some View {
        // 放得下就一行靠右；放不下就自动排成竖排，每个按钮都保持单行文字，不互相挤压变形。
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 10) {
                Spacer(minLength: 0)
                pillRow
            }
            VStack(alignment: .trailing, spacing: 10) {
                pillRow
            }
        }
    }

    @ViewBuilder
    private var pillRow: some View {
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
                .lineLimit(1)
                .fixedSize(horizontal: true, vertical: false)
                .padding(.horizontal, 18)
                .padding(.vertical, 10)
                .tfGlass(corner: 20, stroke: 0.18)
            }
            .buttonStyle(.plain)
        }
        if folderVisible {
            Button {
                showFolders = true
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "folder")
                        .font(.system(size: 14))
                    Text("文件夹")
                }
                .font(.system(size: 14))
                .foregroundStyle(TF.ink)
                .lineLimit(1)
                .fixedSize(horizontal: true, vertical: false)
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
                .lineLimit(1)
                .fixedSize(horizontal: true, vertical: false)
                .padding(.horizontal, 18)
                .padding(.vertical, 10)
                .tfGlass(corner: 20, stroke: 0.18)
            }
            .buttonStyle(.plain)
            .disabled(isRedrawing)
        }
    }

    /// 文件夹按钮：只在服务器开了「文件夹视图」且可用时显示。
    private var folderVisible: Bool { foldersReady }

    // MARK: 新到的专辑

    /// 新到的专辑：两排、一排 3 张，封面跟上面专辑墙的封面一样大（批次 28，PWA 手机端同样）。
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
                LazyVGrid(
                    columns: Array(
                        repeating: GridItem(.flexible(), spacing: 14, alignment: .top),
                        count: 3
                    ),
                    spacing: 18
                ) {
                    ForEach(newest.prefix(6)) { album in
                        Button {
                            tfPushNow($selectedAlbum, album)
                        } label: {
                            AlbumTile(album: album, fill: true)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
    }

    // MARK: 歌手

    /// 歌手：一排四个，往下排满，不横着滑（PWA 手机端 `.artists` 的四列）。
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
                LazyVGrid(
                    columns: Array(
                        repeating: GridItem(.flexible(), spacing: 12, alignment: .top),
                        count: 4
                    ),
                    spacing: 22
                ) {
                    ForEach(artists) { artist in
                        // 批次 37：整块（头像 + 名字 + 几首）都能点；推入前用 tfPushNow 清一次旧值，避免卡住点不进。
                        Button {
                            tfPushNow($selectedArtist, artist)
                        } label: {
                            ArtistTile(artist: artist)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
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
                // PWA 全部歌曲标题右侧的「随机播放」。
                Button {
                    playRandom()
                } label: {
                    HStack(spacing: 4) {
                        if randomBusy {
                            ProgressView().tint(TF.ink).scaleEffect(0.7).frame(width: 12, height: 12)
                        } else {
                            Image(systemName: "shuffle")
                                .font(.system(size: 11, weight: .semibold))
                        }
                        Text("随机播放")
                            .font(.system(size: 13, weight: .medium))
                    }
                    .foregroundStyle(TF.ink)
                    .padding(.horizontal, 10)
                    .frame(height: 28)
                    .tfGlass(corner: 14, stroke: 0.16)
                }
                .buttonStyle(.plain)
                .disabled(randomBusy)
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

    /// 进页面时：有缓存先画缓存；刚看过（半分钟内）就不再问，否则后台悄悄刷新一遍。
    private func load(force: Bool = false) async {
        let fresh = Date().timeIntervalSince(cache.at) < 30
        if !force, cache.hasData, fresh {
            await loadAllSongs()
            return
        }
        isLoading = !cache.hasData
        errorText = nil
        do {
            async let statusTask = APIClient.shared.libraryStatus()
            async let shelfTask = APIClient.shared.shelf()
            async let lackTask = APIClient.shared.missingSongs()
            let (s, sh, missing) = try await (statusTask, shelfTask, lackTask)
            cache.adopt(status: s.library, sources: s.use, shelf: sh, lack: missing.count,
                        foldersReady: s.foldersEnabled == true && s.foldersAvailable == true)
            prefetchCovers(sh)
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

    /// 曲库首页的封面先在后台拉进缓存：专辑墙、新到的专辑、歌手头像，滑过去就有图，不闪空白。
    private func prefetchCovers(_ shelf: Shelf?) {
        guard let shelf else { return }
        var urls: [URL] = []
        let albums = (shelf.wall ?? []) + Array((shelf.newest ?? []).prefix(6))
        for album in albums {
            let id = album.cover ?? album.id
            if !id.isEmpty, let url = try? APIClient.shared.coverURL(id: id, size: .medium) {
                urls.append(url)
            }
        }
        for artist in (shelf.artists ?? []).prefix(12) {
            if let id = artist.cover, !id.isEmpty, let url = try? APIClient.shared.coverURL(id: id, size: .medium) {
                urls.append(url)
            }
        }
        TFCoverCache.shared.prefetch(urls)
    }

    /// 曲库随机歌曲：取曲库曲目（最多 4 页）打乱后整队播放。
    private func playRandom() {
        guard !randomBusy else { return }
        randomBusy = true
        Task {
            do {
                let first = try await APIClient.shared.catalogTracks(page: 1, sort: .added)
                var songs = first.items
                var page = 2
                while page <= min(first.pages, 4) {
                    if let next = try? await APIClient.shared.catalogTracks(page: page, sort: .added) {
                        songs.append(contentsOf: next.items)
                    }
                    page += 1
                }
                songs.shuffle()
                await MainActor.run {
                    randomBusy = false
                    if let lead = songs.first {
                        player.play(lead, queue: songs)
                    } else {
                        errorText = "曲库里还没有歌"
                    }
                }
            } catch {
                await MainActor.run {
                    randomBusy = false
                    errorText = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
                }
            }
        }
    }

    /// 「换一批」只重抽上面那面专辑墙：下面的东西不动，页面不会跳。
    private func redraw() async {
        guard !isRedrawing else { return }
        isRedrawing = true
        defer { isRedrawing = false }
        do {
            let next = try await APIClient.shared.wall()
            if let current = cache.shelf {
                cache.shelf = Shelf(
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
        allSongsLoading = allSongs == nil
        allSongsError = nil
        do {
            allSongs = try await APIClient.shared.catalogTracks(page: allSongsPage, sort: allSongsSort)
        } catch {
            allSongsError = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
        }
        allSongsLoading = false
    }
}

// MARK: - 专辑墙

/// 专辑墙本体：三行各自横着漂（奇偶行反向），整体左倾 2.2°、放大 3%。
///
/// 墙比屏幕宽，所以放在一个固定尺寸的框里裁掉，页面宽度不受它影响。
struct WallStage: View {

    let albums: [Album]
    let onOpen: (Album) -> Void

    /// 批次 28：跟手机屏三列（16 边距、14 缝）一格一样宽，和下面「新到的专辑」同尺寸。
    private static let tile: CGFloat = 110
    private static let gap: CGFloat = 14

    /// 封面图预载好再交给漂移行：漂移行里不放带 `.task` 的视图，
    /// 免得每帧重算时封面反复进入加载态（批次 30：以前会闪白/空白、看着还不流畅）。
    @State private var covers: [String: UIImage] = [:]
    /// 批次 36：整面墙可以手指左右滑 —— 手动拖动累计位移 + 本次拖动位移，三行一起动。
    @State private var manual: CGFloat = 0
    @State private var dragX: CGFloat = 0
    @State private var dragHorizontal = false
    /// 批次 37：松手后的惯性（像 PWA 那样手指停了还会继续滑一段再慢慢停）。
    @State private var glide: Task<Void, Never>? = nil
    /// 本次拖动的上一拍位移 / 时间，用来算松手时的速度。
    @State private var dragLastX: CGFloat = 0
    @State private var dragLastT: Date = Date()
    @State private var dragVelocity: CGFloat = 0

    /// 第 r 行放第 r、r+3、r+6… 张。
    private func row(_ index: Int) -> [Album] {
        var out: [Album] = []
        var offset = index
        while offset < albums.count {
            out.append(albums[offset])
            offset += 3
        }
        return out
    }

    private func coverKey(_ album: Album) -> String { album.cover ?? album.id }

    private var wallKey: String {
        albums.map { "\($0.id)|\(coverKey($0))" }.joined(separator: ",")
    }

    var body: some View {
        let first = row(0)
        let second = row(1)
        let third = row(2)
        return GeometryReader { geo in
            VStack(spacing: Self.gap) {
                WallDriftRow(
                    albums: first,
                    size: Self.tile,
                    gap: Self.gap,
                    reverse: false,
                    covers: covers,
                    extra: manual + dragX,
                    viewport: geo.size.width,
                    onOpen: onOpen
                )
                WallDriftRow(
                    albums: second,
                    size: Self.tile,
                    gap: Self.gap,
                    reverse: true,
                    covers: covers,
                    extra: manual + dragX,
                    viewport: geo.size.width,
                    onOpen: onOpen
                )
                WallDriftRow(
                    albums: third,
                    size: Self.tile,
                    gap: Self.gap,
                    reverse: false,
                    covers: covers,
                    extra: manual + dragX,
                    viewport: geo.size.width,
                    onOpen: onOpen
                )
            }
            .fixedSize()
            .rotationEffect(.degrees(-2.2))
            .scaleEffect(1.03)
            .frame(width: geo.size.width, height: geo.size.height)
            .clipped()
            .contentShape(Rectangle())
            // 批次 36：左右拖动专辑墙（横向为主才接管，竖向留给页面滚动）。
            // 批次 37：松手按速度继续惯性滑一段再停（和 PWA 一样）。
            .simultaneousGesture(
                DragGesture(minimumDistance: 10, coordinateSpace: .local)
                    .onChanged { value in
                        let dx = value.translation.width
                        let dy = value.translation.height
                        if !dragHorizontal {
                            if abs(dx) > abs(dy) {
                                dragHorizontal = true
                                // 手指再按下就停住上一次的惯性。
                                glide?.cancel()
                                glide = nil
                                dragLastX = dx
                                dragLastT = Date()
                                dragVelocity = 0
                            } else if abs(dy) > 12 {
                                return
                            }
                        }
                        guard dragHorizontal else { return }
                        dragX = dx
                        let now = Date()
                        let dt = now.timeIntervalSince(dragLastT)
                        if dt > 0.001 {
                            let inst = (dx - dragLastX) / CGFloat(dt)
                            // 平滑一下，单帧抖动不要影响松手速度。
                            dragVelocity = dragVelocity * 0.6 + inst * 0.4
                            dragLastX = dx
                            dragLastT = now
                        }
                    }
                    .onEnded { value in
                        if dragHorizontal {
                            manual += value.translation.width
                            // 系统按减速模型预测的「还会滑多远」，换算成初速度；不够快就只当普通拖放。
                            let predicted = value.predictedEndTranslation.width - value.translation.width
                            let v = abs(predicted) > 4 ? predicted * 3.2 : dragVelocity
                            startGlide(velocity: v)
                        }
                        dragX = 0
                        dragHorizontal = false
                        dragVelocity = 0
                    }
            )
        }
        .task(id: wallKey) { await loadCovers() }
        .onDisappear {
            glide?.cancel()
            glide = nil
        }
    }

    /// 松手后的惯性：位移按指数衰减，大约一两秒内滑停。
    private func startGlide(velocity v0: CGFloat) {
        glide?.cancel()
        guard abs(v0) > 60 else { glide = nil; return }
        glide = Task { @MainActor in
            var v = v0
            var last = Date()
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 8_333_333)
                if Task.isCancelled { break }
                let now = Date()
                let dt = min(max(now.timeIntervalSince(last), 0), 0.05)
                last = now
                manual += v * CGFloat(dt)
                v *= CGFloat(pow(0.94, dt * 60))
                if abs(v) < 24 { break }
            }
        }
    }

    private func loadCovers() async {
        let ids = Array(Set(albums.map { coverKey($0) }))
        var loaded: [String: UIImage] = [:]
        for id in ids {
            if let hit = TFCoverCache.shared.cached(id: id, size: .medium) { loaded[id] = hit }
        }
        covers = loaded
        let missing = ids.filter { loaded[$0] == nil }
        guard !missing.isEmpty else { return }
        await withTaskGroup(of: (String, UIImage?).self) { group in
            for id in missing {
                group.addTask {
                    guard let url = try? APIClient.shared.coverURL(id: id, size: .medium) else { return (id, nil) }
                    let image = await TFCoverCache.shared.load(url)
                    return (id, image)
                }
            }
            for await (id, image) in group {
                if let image { loaded[id] = image }
            }
        }
        covers = loaded
    }
}

// MARK: - 专辑墙的一行

/// 专辑墙里自己慢慢漂的一行封面。
///
/// 跟 PWA 的 `.wall-row` 一样：同一排封面摆两遍，漂过一遍的宽度就接回开头，看不出接缝；
/// 一排有几张就漂几秒一张（`len * 6s`），奇偶行方向相反。
///
/// 批次 34：从「TimelineView 里每帧重建一堆 Button」改成「TimelineView + Canvas 画封面」，
/// 点击用 SpatialTapGesture 按落点 + 当时漂移相位反算是哪一张。以前每帧重建 Button，
/// 按钮身份 / 位置每帧都在变，点击经常要点两次、长按才进或者干脆点不动（点一次只停住墙）。
struct WallDriftRow: View {

    let albums: [Album]
    let size: CGFloat
    let gap: CGFloat
    let reverse: Bool
    let covers: [String: UIImage]
    /// 整面墙统一的手动拖动位移（批次 36：专辑墙可以左右滑）。
    var extra: CGFloat = 0
    /// 这一行露出来的宽度（批次 37：按它多铺几份封面，横向滑到相位哪儿都不会露白）。
    var viewport: CGFloat = 390
    let onOpen: (Album) -> Void

    /// 一份的宽度：漂过一份就接回开头。
    private var span: CGFloat {
        CGFloat(albums.count) * (size + gap)
    }

    private var period: Double {
        Double(max(albums.count, 1)) * 6
    }

    /// 要铺几份才盖得住：相位从 -span 起放（左右各多留 48 给旋转 / 缩放后的边角），
    /// 以前只摆两遍又按居中裁，滑到某一相位时右边会露白。
    private var passes: Int {
        guard span > 0 else { return 1 }
        let need = max(viewport, 1) + 48
        return max(2, Int(ceil((need + gap) / span)) + 2)
    }

    /// 多份的总宽。
    private var totalWidth: CGFloat {
        max(CGFloat(passes) * span - gap, 1)
    }

    /// 按当前时刻算这排该漂到哪儿。相位取自系统时钟，跟渲染帧无关，永远连续。
    private func offset(at date: Date) -> CGFloat {
        guard span > 0, period > 0 else { return 0 }
        let phase = (date.timeIntervalSinceReferenceDate / period)
            .truncatingRemainder(dividingBy: 1)
        return reverse ? -(1 - phase) * span : -phase * span
    }

    /// 实际画的位置 = 自动漂移 + 手动拖动 / 惯性，折回到 [-2span, -span)：
    /// 起点永远在左边外面至少一份，往右还铺着 passes 份，怎么滑都盖满整行。
    private func shownOffset(at date: Date) -> CGFloat {
        guard span > 0 else { return 0 }
        let raw = offset(at: date) + extra
        let m = raw.truncatingRemainder(dividingBy: span)
        let pos = m < 0 ? m + span : m
        return pos - 2 * span
    }

    var body: some View {
        // 批次 35：Canvas 版在真机上整面墙画不出来，改回普通视图格子（预载好的 UIImage，不挂 .task）；
        // 点击不再挂在格子里的 Button 上（那样每帧重建按钮手势，会点不动 / 要点两次），
        // 而是整行只挂一个稳定的 SpatialTapGesture，按落点 + 当前漂移相位反算是哪一张。
        TimelineView(.animation) { timeline in
            HStack(spacing: gap) {
                ForEach(0..<passes, id: \.self) { pass in
                    ForEach(albums) { album in
                        tile(album)
                            .accessibilityHidden(pass > 0)
                    }
                }
            }
            .offset(x: shownOffset(at: timeline.date))
        }
        .frame(width: max(viewport, 1), height: size, alignment: .leading)
        .contentShape(Rectangle())
        .gesture(
            SpatialTapGesture(count: 1, coordinateSpace: .local)
                .onEnded { value in
                    open(at: value.location)
                }
        )
    }

    private func tile(_ album: Album) -> some View {
        let image = covers[album.cover ?? album.id]
        return ZStack {
            RoundedRectangle(cornerRadius: 4, style: .continuous)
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
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))
    }

    /// 落点在当前相位下对应哪一张封面。
    private func open(at point: CGPoint) {
        guard !albums.isEmpty, span > 0 else { return }
        let off = shownOffset(at: Date())
        var x = (point.x - off).truncatingRemainder(dividingBy: span)
        if x < 0 { x += span }
        let slot = Int(x / (size + gap))
        guard slot >= 0, slot < albums.count else { return }
        let within = x - CGFloat(slot) * (size + gap)
        guard within <= size else { return }
        onOpen(albums[slot])
    }
}

// MARK: - 目录页（全部歌手 / 全部专辑 / 全部歌曲）

extension CatalogKind: Identifiable {
    var id: String { rawValue }
}

/// 「看全部」进去的目录页：歌手 / 专辑 / 歌曲，带排序和分页。
struct CatalogListView: View {

    let kind: CatalogKind
    var pushed: Bool = false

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
    @State private var selecting = false
    @StateObject private var batch = TrackBatch()
    @State private var showBatchAdd = false

    init(kind: CatalogKind, pushed: Bool = false) {
        self.kind = kind
        self.pushed = pushed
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
        TFNavShell(pushed: pushed) {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    // 批次 37：返回条 / 选择按钮跟内容一起滚，不再吸顶。
                    TFScrollBackBar(
                        title: selecting && kind == .tracks ? "取消" : "曲库",
                        onBack: {
                            if selecting && kind == .tracks {
                                selecting = false
                                batch.clear()
                            } else {
                                dismiss()
                            }
                        }
                    ) {
                        if kind == .tracks && !selecting {
                            Button("选择") {
                                selecting = true
                            }
                            .font(.system(size: 15, weight: .medium))
                            .foregroundStyle(TF.ink2)
                            .frame(height: TFHead.bar)
                            .contentShape(Rectangle())
                        }
                    }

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
                    .padding(.bottom, 40)
                }
            }
            .tfNavHidden()
            .safeAreaInset(edge: .bottom) {
                if selecting && kind == .tracks {
                    BatchBar(batch: batch, page: tracks?.items ?? [], onCancel: {
                        selecting = false
                        batch.clear()
                    }, onAdd: { showBatchAdd = true })
                    .padding(.horizontal, 12)
                    .padding(.bottom, 6)
                }
            }
            .sheet(isPresented: $showBatchAdd) {
                BatchAddSheet(songs: batch.picked) {
                    selecting = false
                    batch.clear()
                }
            }
        }
        .tfScheme()
        .task { await load() }
        .tfPushItem($selectedAlbum) { album in AlbumSongsView(album: album, pushed: true) }
        .tfPushItem($selectedArtist) { artist in ArtistSongsView(artist: artist, pushed: true) }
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
                        tfPushNow($selectedAlbum, album)
                    } label: {
                        AlbumTile(album: album, showYear: true)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
        case .artists:
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 14), GridItem(.flexible(), spacing: 14), GridItem(.flexible(), spacing: 14)], spacing: 18) {
                ForEach(artists?.items ?? []) { artist in
                    Button {
                        tfPushNow($selectedArtist, artist)
                    } label: {
                        ArtistTile(artist: artist, width: 92)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
        case .tracks:
            LazyVStack(spacing: 0) {
                ForEach(tracks?.items ?? []) { song in
                    HStack(alignment: .top, spacing: 4) {
                        SongRow(
                            song: song,
                            isCurrent: player.current?.id == song.id,
                            tech: tfTechLine(song),
                            selecting: selecting,
                            checked: batch.contains(song)
                        ) {
                            if selecting {
                                _ = batch.toggle(song)
                            } else {
                                player.play(song, queue: tracks?.items ?? [])
                            }
                        }
                        if !selecting {
                            SongMenuButton(song: song, inQueue: tracks?.items ?? [])
                                .padding(.top, 6)
                        }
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
