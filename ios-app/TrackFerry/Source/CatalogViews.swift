import SwiftUI

// MARK: - 歌曲行

/// 专辑页的曲序号：跟歌名第一行对齐（不是跟两行文字整体居中），本地 / 在线专辑页共用。
struct TrackNumberLabel: View {
    let number: Int?

    var body: some View {
        Text(number.map { "\($0)" } ?? "")
            .font(.system(size: 13).monospacedDigit())
            .foregroundStyle(TF.ink3)
            .frame(width: 26, alignment: .trailing)
            .frame(height: 19)
            .padding(.top, 3.5)
            .frame(width: 26, height: 44, alignment: .top)
    }
}

/// 一行歌：封面 + 歌名 + 歌手·专辑 + 正在播放的标记。
///
/// `number` 给了就在最前面显示序号（专辑页那种「按曲序排」的列表）。
/// `showAlbum` 决定副标题里带不带专辑名。
struct SongRow: View {

    let song: Song
    let isCurrent: Bool
    /// 序号；nil 就不显示。
    var number: Int? = nil
    var showAlbum: Bool = true
    /// 右侧的技术信息，例如 `FLAC 24bit 96k`。
    var tech: String? = nil
    /// 批量选择模式：最前面摆一个圈，封面换成序号位。
    var selecting: Bool = false
    /// 批量选择模式下这一行有没有被选上。
    var checked: Bool = false
    /// 副标题里要省略的歌手名：专辑页/歌手页里歌手的歌不重复写一遍（PWA 的 `by`）。
    var suppressArtist: String? = nil
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(alignment: .top, spacing: 12) {
                if selecting {
                    BatchCheckCircle(on: checked)
                }
                if let number {
                    TrackNumberLabel(number: number)
                } else {
                    CoverImage(id: song.cover ?? song.albumId, size: .small, corner: 8, find: (song.title, song.artist))
                        .frame(width: 44, height: 44)
                }

                // 批次 35：超长的歌名 / 歌手·专辑改成左右滚动，不再截断。
                VStack(alignment: .leading, spacing: 2) {
                    TFMarqueeText(
                        text: song.title,
                        font: .system(size: 15, weight: .medium),
                        color: isCurrent ? TF.stone : TF.ink,
                        height: 19
                    )
                    TFMarqueeText(
                        text: subtitle,
                        font: .system(size: 12),
                        color: TF.ink3,
                        height: 16
                    )
                }
                .padding(.top, 3.5)
                .frame(maxWidth: .infinity, alignment: .leading)

                // 批次 37：右侧的格式 / 时长 / 波形（以及行外的「…」）统一对齐歌名第一行
                // （第一行 19pt 高、从 3.5 起，中心在 13），不再在整行 44pt 里垂直居中。
                if let tech, !tech.isEmpty {
                    Text(tech)
                        .font(.system(size: 11))
                        .foregroundStyle(TF.ink3)
                        .lineLimit(1)
                        .frame(height: 19)
                        .padding(.top, 3.5)
                }

                Text(tfClock(Double(song.durationMs) / 1000))
                    .font(.system(size: 12).monospacedDigit())
                    .foregroundStyle(TF.ink3)
                    .frame(height: 19)
                    .padding(.top, 3.5)

                // 批次 37：歌曲行不再摆红心（收藏在「…」菜单里）；播放中的波形占同样的 24pt 宽，
                // 让播放行 / 未播放行的时长与格式列还是左右对齐。
                Group {
                    if isCurrent {
                        Image(systemName: "waveform")
                            .foregroundStyle(TF.stone)
                            .font(.system(size: 13))
                    } else {
                        Color.clear
                    }
                }
                .frame(width: 24, height: 19)
                .padding(.top, 3.5)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 8)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private var subtitle: String {
        var parts = showAlbum ? [song.artist, song.album] : [song.artist]
        if let suppressArtist, !suppressArtist.isEmpty {
            parts = parts.filter { $0 != suppressArtist }
        }
        return parts.compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · ")
    }
}

/// 歌右侧那格技术信息：格式 + 位深 + 采样率，跟 PWA 的 `track-tech` 同一套写法。
func tfTechLine(_ song: Song) -> String {
    var parts: [String] = []
    if let format = song.format, !format.isEmpty { parts.append(format.uppercased()) }
    if let bits = song.bits, bits > 16, song.format?.lowercased() != "mp3" { parts.append("\(bits)bit") }
    if let rate = song.sampleRate, rate > 48000 { parts.append("\(rate / 1000)k") }
    return parts.joined(separator: " ")
}

// MARK: - 封面

/// 封面缓存：内存 + 磁盘两级，同一张封面只下一次。
///
/// 批次 30：之前只有一块 `NSCache`（600 张上限），一滚就挤掉、每次进页面都重新下，
/// 看着就是「每次打开都重新加载封面」，还会闪占位图。现在内存放最近看过的，
/// 磁盘（Caches/TrackFerryCovers）放所有下载过的，重开 App 也还在；
/// 同一个 URL 的并发请求合并成一次，格子进进出出不会取消/重下。
final class TFCoverCache {

    static let shared = TFCoverCache()

    private let store = NSCache<NSString, UIImage>()
    private let lock = NSLock()
    private var running: [String: Task<UIImage?, Never>] = [:]
    private let folder: URL? = FileManager.default
        .urls(for: .cachesDirectory, in: .userDomainMask).first?
        .appendingPathComponent("TrackFerryCovers", isDirectory: true)

    private init() {
        store.countLimit = 2000
        store.totalCostLimit = 180 * 1024 * 1024
    }

    func image(for url: URL) -> UIImage? {
        store.object(forKey: url.absoluteString as NSString)
    }

    func put(_ image: UIImage, for url: URL) {
        let pixels = image.size.width * image.scale * image.size.height * image.scale
        let cost = max(Int(pixels * 4), 1)
        store.setObject(image, forKey: url.absoluteString as NSString, cost: cost)
    }

    /// 同步查内存缓存（给 CoverImage 建 State 时用，命中就根本不经过占位图）。
    func cached(id: String?, size: CoverSize = .medium) -> UIImage? {
        guard let id, !id.isEmpty,
              let url = try? APIClient.shared.coverURL(id: id, size: size) else { return nil }
        return image(for: url)
    }

    /// 取一张封面：内存 → 磁盘 → 网络。不取消、不重复下。
    func load(_ url: URL) async -> UIImage? {
        if let hit = image(for: url) { return hit }
        let key = url.absoluteString
        lock.lock()
        if let sitting = running[key] {
            lock.unlock()
            return await sitting.value
        }
        let task = Task.detached(priority: .userInitiated) { [weak self] () -> UIImage? in
            guard let self else { return nil }
            let result = await self.loadUncached(url)
            self.lock.lock()
            self.running.removeValue(forKey: key)
            self.lock.unlock()
            return result
        }
        running[key] = task
        lock.unlock()
        return await task.value
    }

    /// 预取一批封面（专辑墙 / 新到的专辑 / 歌手），后台慢慢拉，等滑到那里已经在缓存里了。
    func prefetch(_ urls: [URL]) {
        for url in urls where image(for: url) == nil {
            Task { [weak self] in _ = await self?.load(url) }
        }
    }

    private func loadUncached(_ url: URL) async -> UIImage? {
        if let hit = image(for: url) { return hit }
        if let cached = readDisk(url) {
            put(cached, for: url)
            return cached
        }
        guard let data = await fetchData(url), let loaded = UIImage(data: data) else { return nil }
        put(loaded, for: url)
        writeDisk(data, for: url)
        return loaded
    }

    private func fetchData(_ url: URL) async -> Data? {
        var request = URLRequest(url: url)
        for (field, value) in APIClient.shared.authHeaders {
            request.setValue(value, forHTTPHeaderField: field)
        }
        request.timeoutInterval = 30
        guard let (data, response) = try? await URLSession.shared.data(for: request),
              let http = response as? HTTPURLResponse,
              (200..<300).contains(http.statusCode),
              !data.isEmpty else { return nil }
        return data
    }

    // MARK: 磁盘缓存

    private func fileName(_ key: String) -> String {
        var hash: UInt64 = 0xcbf29ce484222325
        for byte in key.utf8 {
            hash ^= UInt64(byte)
            hash = hash &* 0x100000001b3
        }
        return String(hash, radix: 16) + "-" + String(key.utf8.count)
    }

    private func readDisk(_ url: URL) -> UIImage? {
        guard let folder else { return nil }
        let file = folder.appendingPathComponent(fileName(url.absoluteString))
        guard let data = try? Data(contentsOf: file) else { return nil }
        return UIImage(data: data)
    }

    private func writeDisk(_ data: Data, for url: URL) {
        guard let folder else { return }
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let file = folder.appendingPathComponent(fileName(url.absoluteString))
        try? data.write(to: file, options: .atomic)
    }
}

/// 带鉴权头的封面图。
///
/// `AsyncImage` 不能自定义请求头，而 `/cover/{id}` 要 Bearer 令牌，所以自己拉。
/// 取不到就留一块灰底，不阻塞列表。
///
/// `find` 是「自己没有封面时让服务端给一张」用的（歌名 + 歌手）；
/// 平台把封面给成一整条 http 地址时，`coverURL` 会自己把它编成 `net-…`。
///
/// 批次 30：
/// - 默认裁成正方形（PWA `.cover { aspect-ratio: 1; object-fit: cover }`）：
///   以前非方封面会把格子撑高 / 溢出（例如竖版或横版专辑图）；
/// - 建视图时先同步取内存缓存，命中就不闪占位图；已经画好的同一张不再重拉。
struct CoverImage: View {

    let id: String?
    var size: CoverSize = .medium
    var corner: CGFloat = 10
    var find: (title: String, artist: String)? = nil
    /// 说法的横幅大图之类的非方图传 false；其余一律裁成正方形。
    var square: Bool = true

    @State private var image: UIImage?
    /// 当前 `image` 对应的是哪个 key：换了封面而新图还没到时不显示旧图。
    @State private var loadedKey: String = ""

    init(id: String?, size: CoverSize = .medium, corner: CGFloat = 10,
         find: (title: String, artist: String)? = nil, square: Bool = true) {
        self.id = id
        self.size = size
        self.corner = corner
        self.find = find
        self.square = square
        let k = Self.cacheKey(id: id, find: find, size: size)
        var first: UIImage?
        for url in Self.candidateURLs(id: id, find: find, size: size) {
            if let hit = TFCoverCache.shared.image(for: url) { first = hit; break }
        }
        _image = State(initialValue: first)
        _loadedKey = State(initialValue: first == nil ? "" : k)
    }

    /// 换图才重拉：编号变了，或者要找的那首歌变了。
    private var key: String {
        Self.cacheKey(id: id, find: find, size: size)
    }

    private static func cacheKey(id: String?, find: (title: String, artist: String)?, size: CoverSize) -> String {
        [id ?? "", find?.title ?? "", find?.artist ?? "", size.rawValue].joined(separator: "|")
    }

    private static func candidateURLs(id: String?, find: (title: String, artist: String)?, size: CoverSize) -> [URL] {
        var out: [URL] = []
        if let id, !id.isEmpty, let url = try? APIClient.shared.coverURL(id: id, size: size) {
            out.append(url)
        }
        // 自己没有封面：让服务端按歌名歌手给一张（不现去线上找，列表里不能每首都问）。
        if let find, let url = try? APIClient.shared.coverFindURL(title: find.title, artist: find.artist, size: size, quick: true) {
            out.append(url)
        }
        return out
    }

    var body: some View {
        Group {
            if square {
                Color.clear
                    .aspectRatio(1, contentMode: .fit)
                    .overlay { art }
            } else {
                art
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: corner, style: .continuous))
        .task(id: key) { await load() }
    }

    private var art: some View {
        ZStack {
            RoundedRectangle(cornerRadius: corner, style: .continuous)
                .fill(TF.ink.opacity(0.08))
            if let image, loadedKey == key {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFill()
            } else {
                Image(systemName: "music.note")
                    .font(.caption)
                    .foregroundStyle(TF.ink3)
            }
        }
    }

    private func load() async {
        // 这张已经画好了，`.task` 重跑也不用再来一遍。
        if loadedKey == key, image != nil { return }
        let urls = Self.candidateURLs(id: id, find: find, size: size)
        // 内存里有的同步就能画，不经过占位图（不闪）。
        for url in urls {
            if let hit = TFCoverCache.shared.image(for: url) {
                image = hit
                loadedKey = key
                return
            }
        }
        if loadedKey != key { image = nil }
        for url in urls {
            if let loaded = await TFCoverCache.shared.load(url) {
                if Task.isCancelled { return }
                image = loaded
                loadedKey = key
                return
            }
        }
    }
}

// MARK: - 专辑与歌手的方块

/// 一张专辑的方块：封面 + 名字 + 歌手（目录页里还带年份）。
struct AlbumTile: View {
    let album: Album
    var showYear: Bool = false
    var width: CGFloat = 108
    /// 跟着格子的宽度走（曲库首页「新到的专辑」一排三格），不用固定 px。
    var fill: Bool = false

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if fill {
                Color.clear
                    .aspectRatio(1, contentMode: .fit)
                    .overlay {
                        CoverImage(id: album.cover ?? album.id, size: .medium, corner: 10)
                    }
            } else {
                CoverImage(id: album.cover ?? album.id, size: .medium, corner: 10)
                    .frame(width: width, height: width)
            }
            TFMarqueeText(
                text: album.name,
                font: .system(size: 14, weight: .medium),
                color: TF.ink,
                height: 19
            )
            if !subtitle.isEmpty {
                TFMarqueeText(
                    text: subtitle,
                    font: .system(size: 12),
                    color: TF.ink3,
                    height: 16
                )
            }
        }
    }

    private var subtitle: String {
        var parts: [String] = []
        if !album.artist.isEmpty { parts.append(album.artist) }
        if showYear, let year = album.year, year > 0 { parts.append("\(year)") }
        return parts.joined(separator: " · ")
    }
}

/// 一位歌手的方块：圆头像 + 名字 + 几首。
struct ArtistTile: View {
    let artist: Artist
    /// 固定宽度；不给就跟着外面的格子走（曲库页那排四个的歌手）。
    var width: CGFloat? = nil

    var body: some View {
        VStack(spacing: 6) {
            if let width {
                CoverImage(id: artist.cover, size: .medium, corner: width / 2, find: (artist.name, artist.name))
                    .frame(width: width, height: width)
            } else {
                CoverImage(id: artist.cover, size: .medium, corner: 999, find: (artist.name, artist.name))
                    .aspectRatio(1, contentMode: .fit)
            }
            TFMarqueeText(
                text: artist.name,
                font: .system(size: 15, weight: .medium),
                color: TF.ink,
                height: 20,
                alignment: .center
            )
            Text("\(artist.tracks) 首")
                .font(.system(size: 12))
                .foregroundStyle(TF.ink3)
        }
    }
}

// MARK: - 列表的来历

/// 标题下面那一行「这列表怎么来的」，点开看歌从哪来、为什么这么排。文字由服务端统一写。
struct ListAboutView: View {
    let about: ListAbout?
    @State private var expanded = false

    var body: some View {
        if let about, !about.summary.isEmpty {
            VStack(alignment: .leading, spacing: 6) {
                Button {
                    withAnimation(.easeInOut(duration: 0.18)) { expanded.toggle() }
                } label: {
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text(about.summary)
                            .font(.system(size: 13))
                            .foregroundStyle(TF.ink2)
                            .multilineTextAlignment(.leading)
                        if let points = about.points, !points.isEmpty {
                            Text(expanded ? "收起" : "怎么来的")
                                .font(.system(size: 12))
                                .foregroundStyle(TF.stone)
                        }
                    }
                }
                .buttonStyle(.plain)
                .disabled(about.points?.isEmpty != false)

                if expanded, let points = about.points, !points.isEmpty {
                    VStack(alignment: .leading, spacing: 4) {
                        ForEach(points, id: \.self) { point in
                            HStack(alignment: .top, spacing: 6) {
                                Text("·").foregroundStyle(TF.ink3)
                                Text(point)
                                    .font(.system(size: 12))
                                    .foregroundStyle(TF.ink3)
                            }
                        }
                    }
                }
            }
        }
    }
}

// MARK: - 歌单 / 榜单里的一行

extension OnlineCandidate {
    /// 歌单或榜单里的一条线上歌，换成播放器认的候选。`key` 是它的真实身份。
    init?(entry: PlaylistEntry) {
        guard let key = entry.key, !key.isEmpty else { return nil }
        self.init(
            source: entry.source ?? "",
            origin: entry.origin,
            key: key,
            title: entry.title,
            also: nil,
            artist: entry.artist,
            durationMs: entry.durationMs,
            restricted: nil,
            note: nil,
            dead: nil,
            why: entry.why,
            album: entry.album,
            albumId: nil,
            cover: entry.cover
        )
    }
}

/// 歌单、榜单里的一个条目：曲库歌、线上歌、还是暂时放不了。
///
/// 右边那格写它「从哪来」：曲库 / 线上平台名 / 按歌名找 / 没找到。
struct EntryRow: View {

    let entry: PlaylistEntry
    /// 榜单带名次；歌单不带。
    var rank: Int? = nil
    let isCurrent: Bool
    let isBusy: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 12) {
                if let rank {
                    Text("\(rank)")
                        .font(.system(size: 13).monospacedDigit())
                        .foregroundStyle(TF.ink3)
                        .frame(width: 26, alignment: .trailing)
                }

                CoverImage(id: entry.track?.cover ?? entry.cover, size: .small, corner: 8, find: (entry.title, entry.artist))
                    .frame(width: 44, height: 44)

                VStack(alignment: .leading, spacing: 2) {
                    Text(entry.title)
                        .font(.system(size: 15, weight: .medium))
                        .foregroundStyle(isCurrent ? TF.stone : (entry.isPlayable ? TF.ink : TF.ink3))
                        .lineLimit(1)
                    Text(subtitle)
                        .font(.system(size: 12))
                        .foregroundStyle(TF.ink3)
                        .lineLimit(1)
                }

                Spacer(minLength: 8)

                if isBusy {
                    ProgressView().tint(TF.ink)
                } else if isCurrent {
                    Image(systemName: "waveform")
                        .foregroundStyle(TF.stone)
                        .font(.system(size: 13))
                } else {
                    Text(stateText)
                        .font(.system(size: 12))
                        .foregroundStyle(stateColor)
                        .lineLimit(1)
                }

                Text(tfClock(Double(entry.track?.durationMs ?? entry.durationMs ?? 0) / 1000))
                    .font(.system(size: 12).monospacedDigit())
                    .foregroundStyle(TF.ink3)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 8)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private var subtitle: String {
        var parts: [String] = []
        if !entry.artist.isEmpty { parts.append(entry.artist) }
        if let album = entry.album, !album.isEmpty { parts.append(album) }
        if let why = entry.why, !why.isEmpty { parts.append("\(why)，放的时候跳过") }
        return parts.joined(separator: " · ")
    }

    /// 线上歌显示平台名；其余显示状态词。
    private var stateText: String {
        if entry.state == "online", entry.byName != true, let source = entry.source, !source.isEmpty {
            return tfSourceLabel(source)
        }
        return entry.stateWord
    }

    private var stateColor: Color {
        switch entry.state {
        case "library": return TF.ok
        case "online": return TF.teal
        default: return TF.bad
        }
    }
}

// MARK: - 专辑详情

/// 专辑详情：按碟号、音轨号排好的歌。
///
/// 数据来自服务端的 `/api/library/albums/{id}`（带曲序、来历和上次听到哪儿）；
/// `songs` 是搜索页带过来的本地结果，先摆出来，服务器那份到了再换。
struct AlbumSongsView: View {

    let album: Album
    var songs: [Song] = []
    /// 批次 21：从上一层 push 进来（外层已有导航栈）时为 true，不再自己套 NavigationStack。
    var pushed: Bool = false
    /// 批次 37：顶部返回胶囊上的文字（曲库 / 歌手 / 搜索…）。
    var backTitle: String = "返回"

    @ObservedObject private var player = AudioPlayerManager.shared
    @ObservedObject private var offline = OfflineManager.shared
    @Environment(\.dismiss) private var dismiss

    @State private var loaded: AlbumDetailResponse?
    @State private var errorText: String?
    @State private var shown = 50
    @State private var selecting = false
    @StateObject private var batch = TrackBatch()
    @State private var showBatchAdd = false
    /// 专辑介绍（外部资料，取不到就不显示）。
    @State private var bio: String?
    @State private var bioLoaded = false

    /// 音轨排序（原作者 iOS：「默认曲目排序 / 按歌名排序 / 按时长播放」）。
    @State private var trackSort: TrackSort = .track
    /// 长专辑的列表内搜索。
    @State private var keyword = ""
    /// 整张加入歌单。
    @State private var showAlbumAdd = false

    /// 排好序、筛好的列表缓存：播放进度每半秒推一次 body，不能每次重排 + 重转拼音。
    @State private var sortedTracks: [Song]?
    @State private var hitSongs: [Song]?

    private var baseTracks: [Song] { loaded?.tracks ?? songs }
    private var tracks: [Song] { sortedTracks ?? baseTracks }
    private var hit: [Song] { hitSongs ?? tracks }
    private var visible: [Song] { Array(hit.prefix(shown)) }

    private var buildKey: String {
        "\(baseTracks.count)|\(String(describing: baseTracks.first?.id))|\(trackSort.rawValue)|\(keyword)|\(loaded != nil)"
    }

    private func rebuild() {
        let ordered = trackSort.sorted(baseTracks)
        sortedTracks = ordered
        let key = keyword.trimmingCharacters(in: .whitespaces)
        if key.isEmpty {
            hitSongs = ordered
        } else {
            hitSongs = ordered.filter {
                TFPinyin.matches($0.title, query: key)
                    || TFPinyin.matches($0.artist, query: key)
                    || TFPinyin.matches($0.album ?? "", query: key)
            }
        }
    }

    /// 合作歌手：这首歌的演唱者跟专辑艺术家不一样的那些人（原包的「合作歌手」）。
    private var collaborators: [String] {
        let main = album.artist
        var seen: Set<String> = []
        for song in tracks where !song.artist.isEmpty && song.artist != main {
            seen.insert(song.artist)
        }
        return seen.sorted()
    }

    private var totalMinutes: Int {
        // durationMs 是 Int64，初始值得写明类型，不然会被推成 Int 而对不上。
        let total = tracks.reduce(Int64(0)) { $0 + $1.durationMs }
        return Int((total + 30_000) / 60_000)
    }

    var body: some View {
        TFNavShell(pushed: pushed) {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    // 批次 37：返回条放进内容里，跟页面一起上下滚（不再用吸顶的系统导航栏）。
                    TFScrollBackBar(title: selecting ? "取消" : backTitle) {
                        if selecting {
                            selecting = false
                            batch.clear()
                        } else {
                            dismiss()
                        }
                    }
                    header

                    // 专辑介绍（PWA 的 `AlbumBio`）：默认只露三行，「展开」看全文。
                    if bioLoaded {
                        if let bio, !bio.isEmpty {
                            TFBio(text: bio)
                        } else {
                            Text("暂无专辑简介")
                                .font(.system(size: 13))
                                .foregroundStyle(TF.ink3)
                                .padding(.horizontal, 16)
                        }
                    }

                    if let resume = loaded?.resume {
                        resumeLine(resume)
                    }

                    if let errorText {
                        Text(errorText)
                            .font(.system(size: 13))
                            .foregroundStyle(TF.bad)
                    }

                    // 排序（PWA 专辑页 `SortChips album noYear`：音轨 / 拼音 A→Z / 拼音 Z→A）。
                    if !selecting {
                        HStack(spacing: 10) {
                            TFSortMenu(title: trackSort.title) {
                                ForEach(TrackSort.all, id: \.self) { option in
                                    Button {
                                        trackSort = option
                                    } label: {
                                        Label(option.title, systemImage: trackSort == option ? "checkmark" : option.icon)
                                    }
                                }
                            }
                            Spacer(minLength: 0)
                        }
                        .padding(.horizontal, 16)
                    }

                    // 长专辑的列表内搜索（原包的 ListSearchBar）。
                    if tracks.count > 30 && !selecting {
                        TFSearchField(placeholder: "在这张专辑里找", text: $keyword)
                            .padding(.horizontal, 16)
                    }

                    LazyVStack(spacing: 0) {
                        ForEach(Array(visible.enumerated()), id: \.element.id) { index, song in
                            // 批次 37：整行顶部对齐，「…」也对齐歌名第一行（行内上边距 8 + 首行中心 13 = 21，按钮 30 高 → 上移 6）。
                            HStack(alignment: .top, spacing: 4) {
                                SongRow(
                                    song: song,
                                    isCurrent: player.current?.id == song.id,
                                    number: selecting ? nil : (song.trackNo ?? (index + 1)),
                                    showAlbum: false,
                                    tech: tfTechLine(song),
                                    selecting: selecting,
                                    checked: batch.contains(song),
                                    suppressArtist: album.artist
                                ) {
                                    if selecting {
                                        _ = batch.toggle(song)
                                    } else {
                                        player.play(song, queue: hit)
                                    }
                                }
                                if !selecting {
                                    SongMenuButton(song: song, inQueue: hit)
                                        .padding(.top, 6)
                                }
                            }
                        }
                    }

                    if !keyword.trimmingCharacters(in: .whitespaces).isEmpty && hit.isEmpty {
                        Text("没有找到。")
                            .font(.system(size: 13))
                            .foregroundStyle(TF.ink3)
                            .padding(.horizontal, 16)
                    }

                    if shown < hit.count {
                        moreButton
                    }

                    if tracks.isEmpty && errorText == nil && loaded != nil {
                        Text("这张专辑还没有歌曲。")
                            .font(.system(size: 13))
                            .foregroundStyle(TF.ink3)
                            .padding(.horizontal, 16)
                    }
                }
                .padding(.bottom, 40)
            }
            .tfNavHidden()
            .safeAreaInset(edge: .bottom) {
                if selecting {
                    BatchBar(batch: batch, page: visible, onCancel: {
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
            .sheet(isPresented: $showAlbumAdd) {
                AddToPlaylistSheet(songs: tracks)
            }
        }
        .tfScheme()
        .task {
            await load()
        }
        .task(id: buildKey) {
            rebuild()
        }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 14) {
            // 大封面：跟播放页封面一样大（左右各再留 14，共 30 的边距；圆角 10；不要投影）。
            Color.clear
                .aspectRatio(1, contentMode: .fit)
                .overlay(
                    CoverImage(id: album.cover ?? album.id, size: .large, corner: 10, find: (album.name, album.artist))
                )
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                .padding(.horizontal, 14)

            VStack(alignment: .leading, spacing: 8) {
                Text(album.name)
                    .font(.system(size: 30, weight: .bold))
                    .foregroundStyle(TF.ink)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)

                HStack(alignment: .center, spacing: 12) {
                    VStack(alignment: .leading, spacing: 3) {
                        if !album.artist.isEmpty {
                            Text(album.artist)
                                .font(.system(size: 15))
                                .foregroundStyle(TF.ink2)
                                .lineLimit(1)
                        }
                        Text(countLine)
                            .font(.system(size: 13))
                            .foregroundStyle(TF.ink3)
                    }
                    Spacer(minLength: 8)
                    if !tracks.isEmpty {
                        TFGlassButton(icon: "play.fill", title: loaded?.resume == nil ? "播放专辑" : "继续播放") {
                            player.play(tracks[0], queue: tracks)
                        }
                    }
                }

                if !collaborators.isEmpty {
                    Text("合作歌手：\(collaborators.joined(separator: " / "))")
                        .font(.system(size: 12))
                        .foregroundStyle(TF.ink3)
                        .lineLimit(2)
                }

            }
        }
        .padding(.horizontal, 16)
        .padding(.top, 8)
    }

    private var countLine: String {
        let count = tracks.isEmpty ? album.tracks : tracks.count
        var parts = ["\(count) 首，\(totalMinutes) 分钟"]
        if let y = album.year, y > 0 { parts.append("\(y)") }
        return parts.joined(separator: " · ")
    }

    private func resumeLine(_ resume: PlaylistResume) -> some View {
        HStack(spacing: 10) {
            Text("上次听到第 \(resume.index + 1) 首 · \(resume.title) · \(tfClock(Double(resume.positionMs) / 1000))")
                .font(.system(size: 12))
                .foregroundStyle(TF.ink3)
                .lineLimit(1)
            Spacer(minLength: 0)
            Button {
                guard let first = tracks.first else { return }
                player.play(first, queue: tracks)
            } label: {
                Text("从头播放")
                    .font(.system(size: 13))
                    .foregroundStyle(TF.stone)
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 16)
    }

    private var moreButton: some View {
        Button {
            shown += 50
        } label: {
            Text("更多")
                .font(.system(size: 14))
                .foregroundStyle(TF.ink2)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 12)
        }
        .buttonStyle(.plain)
    }

    private func load() async {
        do {
            let detail = try await APIClient.shared.albumDetail(id: album.id)
            loaded = detail
            errorText = nil
        } catch {
            // 本地那份已经在页上，服务器读不到不算错。
            errorText = songs.isEmpty ? ((error as? LocalizedError)?.errorDescription ?? error.localizedDescription) : nil
        }
        // 介绍是外部资料，取不到就悄悄不显示。
        bio = try? await APIClient.shared.albumBio(name: album.name, artist: album.artist)
        bioLoaded = true
    }
}

// MARK: - 歌手详情

/// 歌手详情：这位歌手的歌，还有他几张专辑。
struct ArtistSongsView: View {

    let artist: Artist
    var songs: [Song] = []
    /// 批次 21：从上一层 push 进来时为 true。
    var pushed: Bool = false
    /// 批次 37：顶部返回胶囊上的文字（曲库 / 搜索…）。
    var backTitle: String = "返回"

    @ObservedObject private var player = AudioPlayerManager.shared
    @Environment(\.dismiss) private var dismiss

    @State private var loaded: ArtistDetailResponse?
    @State private var errorText: String?
    @State private var keyword = ""
    @State private var shown = 50
    @State private var selectedAlbum: Album?
    @State private var selecting = false
    @StateObject private var batch = TrackBatch()
    @State private var showBatchAdd = false
    /// 歌手介绍（外部资料，取不到就不显示）。
    @State private var bio: String?
    @State private var bioLoaded = false
    /// 专辑「查看全部」面板。
    @State private var showAllAlbums = false
    /// PWA 的分组折叠与排序。
    @State private var albumsOpen = true
    @State private var songsOpen = true
    /// 专辑排序（PWA AlbumSortChips：发行 ↑ / 发行 ↓ / 专辑名 A→Z / 专辑名 Z→A）。
    @State private var albumOrder: ArtistAlbumOrder = .old
    /// 歌曲排序（PWA 歌手页 SortChips：随机 / 发行 ↑ / 发行 ↓ / 拼音 A→Z / 拼音 Z→A）。
    @State private var songOrder: ArtistSongOrder = .old
    /// 随机排序的种子：每次点「随机」重新抽一批，同一批播放期间顺序不变。
    @State private var songSeed = Int.random(in: 0..<1_000_000_000)

    @State private var orderedCache: [Song]?
    @State private var albumsCache: [Album]?
    @State private var sortedAlbumsCache: [Album]?
    @State private var hitCache: [Song]?

    private var tracks: [Song] { loaded?.tracks ?? songs }

    /// 排序后的歌曲列表（PWA 歌手页的 SortChips：随机 / 发行 ↑ / 发行 ↓ / 拼音 A→Z / 拼音 Z→A）。
    private var orderedTracks: [Song] { orderedCache ?? tracks }

    /// 专辑排序（PWA AlbumSortChips：发行 ↑ / 发行 ↓ / 专辑名 A→Z / 专辑名 Z→A）。
    private var sortedAlbums: [Album] { sortedAlbumsCache ?? albums }

    private var hit: [Song] { hitCache ?? orderedTracks }

    private var visible: [Song] { Array(hit.prefix(shown)) }

    /// 这位歌手的专辑：按歌里带的专辑编号聚出来。
    private var albums: [Album] { albumsCache ?? [] }

    /// 排序、聚合、搜索一次算好缓存下来；body 不再每半秒重算（之前一进歌手页就卡死）。
    private var buildKey: String {
        "\(tracks.count)|\(String(describing: tracks.first?.id))|\(songOrder.rawValue)|\(albumOrder.rawValue)|\(songSeed)|\(keyword)|\(loaded != nil)"
    }

    private func rebuild() {
        let base = tracks
        let ordered = songOrder.sorted(base, seed: songSeed)
        orderedCache = ordered

        var map: [String: Album] = [:]
        for song in base {
            guard let id = song.albumId, let name = song.album, !name.isEmpty else { continue }
            if var existing = map[id] {
                existing = Album(id: existing.id, name: existing.name, artist: existing.artist, cover: existing.cover ?? song.cover, tracks: existing.tracks + 1, addedMs: existing.addedMs, year: existing.year ?? song.year)
                map[id] = existing
            } else {
                map[id] = Album(id: id, name: name, artist: song.artist, cover: song.cover, tracks: 1, addedMs: song.addedMs, year: song.year)
            }
        }
        let list = map.values.sorted { $0.tracks > $1.tracks }
        albumsCache = list
        sortedAlbumsCache = albumOrder.sorted(list)

        let key = keyword.trimmingCharacters(in: .whitespaces)
        if key.isEmpty {
            hitCache = ordered
        } else {
            hitCache = ordered.filter {
                TFPinyin.matches($0.title, query: key)
                    || TFPinyin.matches($0.album ?? "", query: key)
            }
        }
    }

    var body: some View {
        TFNavShell(pushed: pushed) {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    // 批次 37：返回条放进内容里，跟页面一起上下滚（不再用吸顶的系统导航栏）。
                    TFScrollBackBar(title: selecting ? "取消" : backTitle) {
                        if selecting {
                            selecting = false
                            batch.clear()
                        } else {
                            dismiss()
                        }
                    }
                    header

                    if let errorText {
                        Text(errorText)
                            .font(.system(size: 13))
                            .foregroundStyle(TF.bad)
                            .padding(.horizontal, 16)
                    }

                    // 歌手介绍（PWA 的 `ArtistBio`）：默认三行，可展开。
                    if bioLoaded {
                        if let bio, !bio.isEmpty {
                            TFBio(text: bio)
                        } else {
                            Text("暂无歌手简介")
                                .font(.system(size: 13))
                                .foregroundStyle(TF.ink3)
                                .padding(.horizontal, 16)
                        }
                    }

                    if !albums.isEmpty {
                        HStack(spacing: 10) {
                            TFFoldHead(title: "专辑", count: albums.count, open: $albumsOpen)
                            Spacer(minLength: 0)
                            TFSortMenu(title: albumOrder.title) {
                                ForEach(ArtistAlbumOrder.allCases, id: \.self) { option in
                                    Button {
                                        albumOrder = option
                                    } label: {
                                        Label(option.title, systemImage: albumOrder == option ? "checkmark" : option.icon)
                                    }
                                }
                            }
                        }
                        .padding(.horizontal, 16)

                        if albumsOpen {
                            // 跟 PWA 的 `.album-grid` 一样：歌手的专辑一排三张往下排，不横着滑。
                            LazyVGrid(columns: [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)], spacing: 16) {
                                ForEach(sortedAlbums) { album in
                                    Button {
                                        tfPushNow($selectedAlbum, album)
                                    } label: {
                                        AlbumTile(album: album, showYear: true)
                                            .contentShape(Rectangle())
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                            .padding(.horizontal, 16)
                        }
                    }

                    HStack(spacing: 10) {
                        TFFoldHead(title: "歌曲", count: tracks.count, open: $songsOpen)
                        Spacer(minLength: 0)
                        TFSortMenu(title: songOrder.title) {
                            ForEach(ArtistSongOrder.allCases, id: \.self) { option in
                                Button {
                                    if option == .random {
                                        // 再点一次「随机」就重新抽一批（跟 PWA 一样）。
                                        songSeed = Int.random(in: 0..<1_000_000_000)
                                    }
                                    songOrder = option
                                } label: {
                                    Label(option.title, systemImage: songOrder == option ? "checkmark" : option.icon)
                                }
                            }
                        }
                    }
                    .padding(.horizontal, 16)

                    if songsOpen {
                        if tracks.isEmpty && errorText == nil && loaded != nil {
                            Text("还没有这位歌手的歌曲。")
                                .font(.system(size: 13))
                                .foregroundStyle(TF.ink3)
                                .padding(.horizontal, 16)
                        }

                        if tracks.count > 30 {
                            TFSearchField(placeholder: "在\(artist.name)的歌里找", text: $keyword)
                                .padding(.horizontal, 16)
                        }

                        LazyVStack(spacing: 0) {
                            ForEach(visible) { song in
                                // 批次 37：整行顶部对齐，「…」也对齐歌名第一行。
                                HStack(alignment: .top, spacing: 4) {
                                    SongRow(
                                        song: song,
                                        isCurrent: player.current?.id == song.id,
                                        tech: tfTechLine(song),
                                        selecting: selecting,
                                        checked: batch.contains(song),
                                        suppressArtist: artist.name
                                    ) {
                                        if selecting {
                                            _ = batch.toggle(song)
                                        } else {
                                            player.play(song, queue: hit)
                                        }
                                    }
                                    if !selecting {
                                        SongMenuButton(song: song, inQueue: hit)
                                            .padding(.top, 6)
                                    }
                                }
                            }
                        }

                        if !keyword.trimmingCharacters(in: .whitespaces).isEmpty && hit.isEmpty {
                            Text("没有找到。")
                                .font(.system(size: 13))
                                .foregroundStyle(TF.ink3)
                                .padding(.horizontal, 16)
                        }

                        if shown < hit.count {
                            Button {
                                shown += 50
                            } label: {
                                Text("更多")
                                    .font(.system(size: 14))
                                    .foregroundStyle(TF.ink2)
                                    .frame(maxWidth: .infinity)
                                    .padding(.vertical, 12)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
                .padding(.bottom, 40)
            }
            .tfNavHidden()
            .safeAreaInset(edge: .bottom) {
                if selecting {
                    BatchBar(batch: batch, page: visible, onCancel: {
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
        .task {
            do {
                loaded = try await APIClient.shared.artistDetail(name: artist.name)
                errorText = nil
            } catch {
                errorText = songs.isEmpty ? ((error as? LocalizedError)?.errorDescription ?? error.localizedDescription) : nil
            }
            // 介绍是外部资料，取不到就悄悄不显示，不算页面错误。
            bio = try? await APIClient.shared.artistBio(name: artist.name)
            bioLoaded = true
        }
        .task(id: buildKey) {
            rebuild()
        }
        .tfPushItem($selectedAlbum) { album in
            AlbumSongsView(album: album, songs: tracks.filter { $0.albumId == album.id }, pushed: true, backTitle: "歌手")
        }
        .tfPush($showAllAlbums) {
            AlbumGridSheet(albums: sortedAlbums, pushed: true)
        }
    }

    private var header: some View {
        HStack(alignment: .top, spacing: 16) {
            CoverImage(id: loaded?.artist?.cover ?? artist.cover, size: .large, corner: 52, find: (artist.name, artist.name))
                .frame(width: 104, height: 104)
                .clipShape(Circle())
                .shadow(color: .black.opacity(0.35), radius: 16, x: 0, y: 10)
            VStack(alignment: .leading, spacing: 6) {
                Text("歌曲 \(tracks.count) 首　专辑 \(albums.count) 张")
                    .font(.system(size: 14))
                    .foregroundStyle(TF.ink2)
                    .lineLimit(1)
                Text(artist.name)
                    .font(.system(size: 30, weight: .bold))
                    .foregroundStyle(TF.ink)
                    .lineLimit(2)
                    .minimumScaleFactor(0.75)
                if !tracks.isEmpty {
                    HStack(spacing: 10) {
                        TFGlassButton(icon: "play.fill", title: "播放这个歌手") {
                            player.play(tracks[0], queue: tracks)
                        }
                    }
                    .padding(.top, 2)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 16)
        .padding(.top, 8)
    }
}

// MARK: - 缺歌清单

/// 最近在线放过、曲库还没有的歌。补进曲库后自动消失。
struct MissingSongsView: View {

    var pushed: Bool = false
    @Environment(\.dismiss) private var dismiss

    @State private var songs: [MissingSong] = []
    @State private var isLoading = false
    @State private var errorText: String?

    var body: some View {
        TFNavShell(pushed: pushed) {
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    TFScrollBackBar(title: "曲库") { dismiss() }
                    Text("最近在线放过、曲库还没有的歌。补进曲库后自动消失。")
                        .font(.system(size: 14))
                        .foregroundStyle(TF.ink2)
                        .padding(.horizontal, 16)

                    if let errorText {
                        Text(errorText)
                            .font(.system(size: 13))
                            .foregroundStyle(TF.bad)
                            .padding(.horizontal, 16)
                    }

                    if isLoading && songs.isEmpty {
                        ProgressView("正在读取…")
                            .tint(TF.ink)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 40)
                    } else if songs.isEmpty {
                        Text("没有缺歌。")
                            .font(.system(size: 13))
                            .foregroundStyle(TF.ink3)
                            .padding(.horizontal, 16)
                    } else {
                        LazyVStack(spacing: 0) {
                            ForEach(songs) { song in
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(song.title)
                                        .font(.system(size: 15, weight: .medium))
                                        .foregroundStyle(TF.ink)
                                        .lineLimit(1)
                                    Text(subtitle(song))
                                        .font(.system(size: 12))
                                        .foregroundStyle(TF.ink3)
                                        .lineLimit(2)
                                }
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(.horizontal, 16)
                                .padding(.vertical, 9)
                            }
                        }
                    }
                }
                .padding(.bottom, 40)
            }
            .tfNavHidden()
        }
        .tfScheme()
        .task { await load() }
        .refreshable { await load() }
    }

    private func subtitle(_ song: MissingSong) -> String {
        var parts: [String] = [song.artist.isEmpty ? "没有歌手信息" : song.artist]
        if song.plays > 0 { parts.append("放过 \(song.plays) 次") }
        if song.lastMs > 0 { parts.append(tfDay(song.lastMs)) }
        if let lists = song.lists, !lists.isEmpty {
            parts.append("在网易云歌单\(lists.map { "“\($0)”" }.joined())里")
        }
        return parts.joined(separator: "　")
    }

    private func load() async {
        isLoading = true
        errorText = nil
        do {
            songs = try await APIClient.shared.missingSongs()
        } catch {
            errorText = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
        }
        isLoading = false
    }
}

// MARK: - 小工具

/// 毫秒时间戳 → 「今天」/「昨天」/「12 月 3 日」。
func tfDay(_ ms: Int64) -> String {
    let date = Date(timeIntervalSince1970: Double(ms) / 1000)
    let calendar = Calendar.current
    if calendar.isDateInToday(date) { return "今天" }
    if calendar.isDateInYesterday(date) { return "昨天" }
    let formatter = DateFormatter()
    formatter.locale = Locale(identifier: "zh_CN")
    formatter.dateFormat = calendar.component(.year, from: date) == calendar.component(.year, from: Date())
        ? "M月d日"
        : "yyyy年M月d日"
    return formatter.string(from: date)
}

/// 简介短文（PWA 的 ArtistBio / AlbumBio）：默认只露三行，超出了给一个「展开 / 收起」。
struct TFBio: View {

    let text: String

    @State private var expanded = false
    @State private var truncatable = false

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(text)
                .font(.system(size: 13))
                .foregroundStyle(TF.ink2)
                .lineSpacing(4)
                .multilineTextAlignment(.leading)
                .lineLimit(expanded ? nil : 3)
                .background(
                    // 量一下截断前后高度差：有差才有「展开」按钮。
                    Text(text)
                        .font(.system(size: 13))
                        .lineSpacing(4)
                        .fixedSize(horizontal: false, vertical: true)
                        .hidden()
                        .onReadSize { full in
                            // 粗判：三行 13pt + 行距约 60pt，超过才算被截断。
                            truncatable = full.height > 62
                        }
                )

            if truncatable {
                Button {
                    withAnimation(.easeOut(duration: 0.2)) { expanded.toggle() }
                } label: {
                    Text(expanded ? "收起" : "展开")
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(TF.stone)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 16)
    }
}

extension View {
    /// 拿到视图自身尺寸的轻量回调。
    func onReadSize(_ handler: @escaping (CGSize) -> Void) -> some View {
        background(
            GeometryReader { g in
                Color.clear.preference(key: TFViewSizeKey.self, value: g.size)
            }
        )
        .onPreferenceChange(TFViewSizeKey.self) { handler($0) }
    }
}

private struct TFViewSizeKey: PreferenceKey {
    static var defaultValue: CGSize = .zero
    static func reduce(value: inout CGSize, nextValue: () -> CGSize) { value = nextValue() }
}


/// 歌行右侧的「…」菜单（对齐原作者 iOS 的 SongOptionList）：
/// 插播 / 收藏这首歌 / 从所有收藏位置移除 / 加入歌单。
struct SongMenuButton: View {

    let song: Song
    /// 当前列表（插播时把这首排到当前歌后面）。
    var inQueue: [Song] = []
    /// 在歌单里用：给了就在菜单里多一个「从歌单移除」。
    var listId: String? = nil
    var entryRef: String? = nil
    var onRemoved: (() -> Void)? = nil

    @ObservedObject private var player = AudioPlayerManager.shared
    @ObservedObject private var offline = OfflineManager.shared
    @State private var favOverride: Bool?
    @State private var favBusy = false
    @State private var showAdd = false
    @State private var showComments = false
    @State private var commentItems: [CommentItem] = []
    @State private var commentMatched: String? = nil
    @State private var commentsBusy = false
    @State private var showMV = false
    @State private var removeBusy = false
    @State private var showDetail = false
    /// PWA 的 TrackMenu 是一个底部面板，不是系统 Menu。
    @State private var showMenu = false
    /// 面板收起后再执行的动作（要开别的 panel 时等它关掉再弹）。
    @State private var pending: (() -> Void)? = nil
    @State private var menuAlbum: Album?
    @State private var menuArtist: Artist?

    private var isFav: Bool { favOverride ?? (song.favorite == true) }

    var body: some View {
        Button {
            showMenu = true
        } label: {
            Image(systemName: "ellipsis")
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(TF.ink3)
                .frame(width: 30, height: 30)
                // 批次 36 / 37：三个点再往左挪一点，不再贴着屏幕右缘。
                .padding(.trailing, 14)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("更多操作")
        .sheet(isPresented: $showMenu, onDismiss: {
            let action = pending
            pending = nil
            action?()
        }) {
            menuSheet
        }
        .sheet(isPresented: $showAdd) {
            AddToPlaylistSheet(songs: [song])
        }
        .sheet(isPresented: $showComments) {
            CommentsSheet(items: commentItems, matched: commentMatched)
        }
        .sheet(isPresented: $showMV) {
            MVSheet(trackID: song.id, songTitle: song.title)
        }
        .tfPush($showDetail) {
            SongPageView(song: song, pushed: true)
        }
        .tfPushItem($menuAlbum) { album in
            AlbumSongsView(album: album, pushed: true)
        }
        .tfPushItem($menuArtist) { artist in
            ArtistSongsView(artist: artist, pushed: true)
        }
    }

    /// PWA `TrackMenu` 的版式：标题 + 歌手/时长/收藏 → 两个大按钮（从这首开始 / 下一首放）
    /// → 图标行列表（放到队尾 / 加入歌单 / MV / 看专辑 / 看歌手 / 热评 / 下载…）。
    private var menuSheet: some View {
        VStack(spacing: 0) {
            Capsule()
                .fill(TF.ink.opacity(0.22))
                .frame(width: 38, height: 5)
                .padding(.top, 8)

            HStack(alignment: .center, spacing: 12) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(song.title)
                        .font(.system(size: 18, weight: .semibold))
                        .foregroundStyle(TF.ink)
                        .lineLimit(1)
                    Text([song.artist, tfClock(Double(song.durationMs) / 1000)].filter { !$0.isEmpty }.joined(separator: "　"))
                        .font(.system(size: 13))
                        .foregroundStyle(TF.ink2)
                        .lineLimit(1)
                }
                Spacer(minLength: 8)
                FavHeart(song: song)
            }
            .padding(.horizontal, 20)
            .padding(.top, 14)
            .padding(.bottom, 12)

            HStack(spacing: 10) {
                Button {
                    run {
                        player.play(song, queue: inQueue.isEmpty ? [song] : inQueue)
                    }
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "play.fill")
                            .font(.system(size: 12, weight: .semibold))
                        Text("从这首开始")
                            .font(.system(size: 15, weight: .semibold))
                    }
                    .foregroundStyle(TF.bg)
                    .frame(maxWidth: .infinity)
                    .frame(height: 50)
                    .background(TF.ink, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                }
                .buttonStyle(.plain)

                Button {
                    run {
                        player.enqueueNext(.library(song))
                    }
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "text.line.first.and.arrowtriangle.forward")
                            .font(.system(size: 12, weight: .semibold))
                        Text("下一首放")
                            .font(.system(size: 15, weight: .semibold))
                    }
                    .foregroundStyle(TF.ink)
                    .frame(maxWidth: .infinity)
                    .frame(height: 50)
                    .tfGlass(corner: 18, stroke: 0.2)
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 10)

            ScrollView(showsIndicators: false) {
                VStack(spacing: 0) {
                    pickRow(icon: "text.line.last.and.arrowtriangle.forward", title: "放到队尾") {
                        player.appendToQueue([.library(song)])
                    }
                    pickRow(icon: "music.note.list", title: "加入歌单") {
                        showAdd = true
                    }
                    pickRow(icon: "play.rectangle", title: "MV") {
                        showMV = true
                    }
                    pickRow(icon: "text.bubble", title: commentsBusy ? "热评加载中…" : "热评") {
                        Task { await loadComments() }
                    }
                    pickRow(icon: isFav ? "heart.slash" : "heart", title: isFav ? "取消收藏" : "收藏这首歌") {
                        Task { await toggleFav() }
                    }
                    if let albumId = song.albumId, !albumId.isEmpty, let name = song.album, !name.isEmpty {
                        pickRow(icon: "opticaldisc", title: "看专辑", detail: name) {
                            menuAlbum = Album(id: albumId, name: name, artist: song.artist, cover: song.cover, tracks: 0, addedMs: nil, year: song.year)
                        }
                    }
                    if !song.artist.isEmpty {
                        pickRow(icon: "person", title: "看歌手", detail: song.artist) {
                            menuArtist = Artist(name: song.artist, cover: song.cover, tracks: 0, albums: nil)
                        }
                    }
                    pickRow(icon: "magnifyingglass", title: "找其它版本") {
                        NotificationCenter.default.post(name: .trackFerryOpenSearch, object: song.title)
                    }
                    pickRow(icon: "info.circle", title: "歌曲详情") {
                        showDetail = true
                    }
                    if offline.isOffline(APIClient.ref(for: song)) {
                        pickRow(icon: "arrow.down.circle.fill", title: "已离线", detail: nil) { }
                    } else {
                        pickRow(icon: "arrow.down.circle", title: "下载这首歌") {
                            offline.download(song)
                        }
                    }
                    if ClientPlayPrefs.shared.excludedRandom.contains(song.id) {
                        pickRow(icon: "shuffle", title: "重新参与随机") {
                            ClientPlayPrefs.shared.excludedRandom.remove(song.id)
                        }
                    } else {
                        pickRow(icon: "shuffle", title: "不参与随机") {
                            ClientPlayPrefs.shared.excludedRandom.insert(song.id)
                        }
                    }
                    if listId != nil && entryRef != nil {
                        pickRow(icon: "trash", title: "从歌单移除", danger: true) {
                            Task { await removeFromList() }
                        }
                    }
                }
                .padding(.horizontal, 10)
                .padding(.bottom, 20)
            }
        }
        .background(TFBackground())
    }

    private func pickRow(icon: String, title: String, detail: String? = nil, danger: Bool = false, action: @escaping () -> Void) -> some View {
        Button {
            run(action)
        } label: {
            HStack(spacing: 12) {
                Image(systemName: icon)
                    .font(.system(size: 15, weight: .medium))
                    .foregroundStyle(danger ? TF.bad : TF.ink2)
                    .frame(width: 32, height: 32)
                Text(title)
                    .font(.system(size: 15, weight: danger ? .semibold : .regular))
                    .foregroundStyle(danger ? TF.bad : TF.ink)
                Spacer(minLength: 8)
                if let detail, !detail.isEmpty {
                    Text(detail)
                        .font(.system(size: 13))
                        .foregroundStyle(TF.ink3)
                        .lineLimit(1)
                }
            }
            .padding(.horizontal, 12)
            .frame(height: 46)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    /// 收起面板，等 onDismiss 再执行（要弹下一个面板时不会打架）。
    private func run(_ action: @escaping () -> Void) {
        pending = action
        showMenu = false
    }

    private func loadComments() async {
        commentsBusy = true
        defer { commentsBusy = false }
        let page = try? await APIClient.shared.comments(
            title: song.title,
            artist: song.artist,
            online: player.onlineKey(for: song)
        )
        commentItems = page?.items ?? []
        commentMatched = page?.matched
        showComments = true
    }

    private func removeFromList() async {
        guard let listId, let entryRef else { return }
        removeBusy = true
        do {
            try await APIClient.shared.removeFromList(id: listId, ref: entryRef)
            onRemoved?()
        } catch {
            // 失败就留在原地，下一轮刷新可见。
        }
        removeBusy = false
    }

    private func toggleFav() async {
        favBusy = true
        defer { favBusy = false }
        let on = !isFav
        do {
            let online = player.onlineKey(for: song)
            let ok: Bool
            if let online {
                ok = try await APIClient.shared.setFavorite(online: online, on: on)
            } else {
                ok = try await APIClient.shared.setFavorite(trackID: song.id, on: on)
            }
            if ok { favOverride = on }
        } catch {
            favOverride = isFav
        }
    }
}

/// 歌行右侧的小红心：已收藏实心，没收藏空心态；点了直接翻状态（乐观更新）。
struct FavHeart: View {

    let song: Song

    @ObservedObject private var player = AudioPlayerManager.shared
    @State private var fav = false
    @State private var busy = false

    init(song: Song) {
        self.song = song
        _fav = State(initialValue: song.favorite == true)
    }

    var body: some View {
        Button {
            Task { await toggle() }
        } label: {
            Image(systemName: fav ? "heart.fill" : "heart")
                .font(.system(size: 12))
                .foregroundStyle(fav ? TF.heart : TF.ink3.opacity(0.55))
                .frame(width: 24, height: 24)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(busy)
        .accessibilityLabel(fav ? "取消收藏" : "收藏")
    }

    private func toggle() async {
        busy = true
        defer { busy = false }
        let on = !fav
        fav = on // 先翻状态，失败了再翻回来。
        do {
            let online = player.onlineKey(for: song)
            let ok: Bool
            if let online {
                ok = try await APIClient.shared.setFavorite(online: online, on: on)
            } else {
                ok = try await APIClient.shared.setFavorite(trackID: song.id, on: on)
            }
            if !ok { fav = !on }
        } catch {
            fav = !on
        }
    }
}

/// 排序小胶囊。
struct SortChip: View {
    let title: String
    let on: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 12, weight: on ? .semibold : .regular))
                .foregroundStyle(on ? TF.stone : TF.ink3)
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .background(
                    Capsule().fill(on ? TF.ink.opacity(0.10) : Color.clear)
                )
                .tfGlass(corner: 15, stroke: on ? 0.18 : 0.10)
        }
        .buttonStyle(.plain)
    }
}


/// 专辑页排序（PWA 专辑页 `SortChips album noYear`：音轨 / 拼音 A→Z / 拼音 Z→A）。
enum TrackSort: String, CaseIterable {
    case track, pinyin, reverse

    static var all: [TrackSort] { [.track, .pinyin, .reverse] }

    var title: String {
        switch self {
        case .track: return "音轨"
        case .pinyin: return "拼音 A→Z"
        case .reverse: return "拼音 Z→A"
        }
    }

    var icon: String {
        switch self {
        case .track: return "music.note"
        case .pinyin, .reverse: return "textformat"
        }
    }

    func sorted(_ songs: [Song]) -> [Song] {
        switch self {
        case .track:
            return songs
        case .pinyin:
            return songs.sorted { TFPinyin.less($0.title, $1.title) }
        case .reverse:
            return songs.sorted { TFPinyin.less($1.title, $0.title) }
        }
    }
}

/// 歌手页专辑排序（PWA 的 AlbumSortChips：发行 ↑ / 发行 ↓ / 专辑名 A→Z / 专辑名 Z→A）。
enum ArtistAlbumOrder: String, CaseIterable {
    case old, new, name, reverse

    var title: String {
        switch self {
        case .old: return "发行 ↑"
        case .new: return "发行 ↓"
        case .name: return "专辑名 A→Z"
        case .reverse: return "专辑名 Z→A"
        }
    }

    var icon: String {
        switch self {
        case .old, .new: return "calendar"
        case .name, .reverse: return "textformat"
        }
    }

    func sorted(_ albums: [Album]) -> [Album] {
        switch self {
        case .old:
            return albums.sorted { a, b in
                Self.byYear(a, b, newestFirst: false) ?? TFPinyin.less(a.name, b.name)
            }
        case .new:
            return albums.sorted { a, b in
                Self.byYear(a, b, newestFirst: true) ?? TFPinyin.less(a.name, b.name)
            }
        case .name:
            return albums.sorted { TFPinyin.less($0.name, $1.name) }
        case .reverse:
            return albums.sorted { TFPinyin.less($1.name, $0.name) }
        }
    }

    /// 有年份的排前面（发行 ↑ 旧的先，发行 ↓ 新的先），没年份的排后面；同年返回 nil 交给名字比。
    private static func byYear(_ a: Album, _ b: Album, newestFirst: Bool) -> Bool? {
        let x = (a.year ?? 0) > 0 ? (a.year ?? 0) : 0
        let y = (b.year ?? 0) > 0 ? (b.year ?? 0) : 0
        if x == 0 || y == 0 {
            if (x == 0) != (y == 0) { return y == 0 }
            return nil
        }
        if x == y { return nil }
        return newestFirst ? x > y : x < y
    }
}

/// 歌手页歌曲排序（PWA 歌手页 `SortChips random defaultChip={false}`：
/// 随机 / 发行 ↑ / 发行 ↓ / 拼音 A→Z / 拼音 Z→A）。
enum ArtistSongOrder: String, CaseIterable {
    case random, old, new, pinyin, reverse

    var title: String {
        switch self {
        case .random: return "随机"
        case .old: return "发行 ↑"
        case .new: return "发行 ↓"
        case .pinyin: return "拼音 A→Z"
        case .reverse: return "拼音 Z→A"
        }
    }

    var icon: String {
        switch self {
        case .random: return "shuffle"
        case .old, .new: return "calendar"
        case .pinyin, .reverse: return "textformat"
        }
    }

    func sorted(_ songs: [Song], seed: Int) -> [Song] {
        switch self {
        case .random:
            return tfDraw(songs, seed: seed)
        case .old:
            guard songs.contains(where: { ($0.year ?? 0) > 0 }) else { return songs }
            return songs.sorted { a, b in
                Self.byYear(a, b, newestFirst: false) ?? TFPinyin.less(a.title, b.title)
            }
        case .new:
            guard songs.contains(where: { ($0.year ?? 0) > 0 }) else { return songs }
            return songs.sorted { a, b in
                Self.byYear(a, b, newestFirst: true) ?? TFPinyin.less(a.title, b.title)
            }
        case .pinyin:
            return songs.sorted { TFPinyin.less($0.title, $1.title) }
        case .reverse:
            return songs.sorted { TFPinyin.less($1.title, $0.title) }
        }
    }

    /// 有年份的排前面（发行 ↑ 旧的先，发行 ↓ 新的先），没年份的排后面；同年返回 nil 交给标题比。
    private static func byYear(_ a: Song, _ b: Song, newestFirst: Bool) -> Bool? {
        let x = (a.year ?? 0) > 0 ? (a.year ?? 0) : 0
        let y = (b.year ?? 0) > 0 ? (b.year ?? 0) : 0
        if x == 0 || y == 0 {
            if (x == 0) != (y == 0) { return y == 0 }
            return nil
        }
        if x == y { return nil }
        return newestFirst ? x > y : x < y
    }
}

/// 带种子的洗牌：跟 PWA `draw` 同一套算法，同一个种子顺序不变，再点「随机」换种子重抽。
func tfDraw<T>(_ list: [T], seed: Int) -> [T] {
    var out = list
    guard out.count > 1 else { return out }
    var s = UInt32(truncatingIfNeeded: seed)
    if s == 0 { s = 1 }
    for i in stride(from: out.count - 1, through: 1, by: -1) {
        s = s &+ 0x6d2b79f5
        var t = s
        t = (t ^ (t >> 15)) &* (t | 1)
        t ^= t &+ (t ^ (t >> 7)) &* (t | 61)
        let at = Int((UInt64(t ^ (t >> 14)) * UInt64(i + 1)) >> 32)
        out.swapAt(i, at)
    }
    return out
}

/// 返回曲库按钮（PWA 的 `Back`：← 曲库）。
/// 固定尺寸的左箭头：不用 SF Symbol，免得系统 toolbar 与自定义头部两处渲染出来的大小不一样。
private struct TFBackChevron: Shape {
    func path(in rect: CGRect) -> Path {
        var p = Path()
        p.move(to: CGPoint(x: rect.maxX, y: rect.minY))
        p.addLine(to: CGPoint(x: rect.minX, y: rect.midY))
        p.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY))
        return p
    }
}

struct TFBackButton: View {
    var title: String = "曲库"
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            // 批次 35：跟曲库页系统 toolbar 里的胶囊对齐 —— 箭头放大到同样大小、胶囊加宽到同样宽度。
            HStack(spacing: 9) {
                TFBackChevron()
                    .stroke(style: StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
                    .frame(width: 6.5, height: 12.5)
                Text(title)
                    .font(.system(size: 15, weight: .medium))
            }
            .foregroundStyle(TF.ink)
            .padding(.horizontal, 15)
            .frame(height: TFHead.bar)
            .background(Capsule().fill(TF.ink.opacity(0.08)))
            .overlay(Capsule().stroke(TF.ink.opacity(0.14), lineWidth: 1))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}


/// 批次 37：推入页顶部的返回条 —— 放进 ScrollView 内容里跟内容一起上下滚，
/// 不再用系统吸顶导航栏（专辑 / 歌手 / 全部专辑 / 全部歌手 / 缺歌 等页）。
struct TFScrollBackBar<Trailing: View>: View {
    var title: String = "曲库"
    let onBack: () -> Void
    let trailing: () -> Trailing

    init(title: String = "曲库", onBack: @escaping () -> Void, @ViewBuilder trailing: @escaping () -> Trailing) {
        self.title = title
        self.onBack = onBack
        self.trailing = trailing
    }

    var body: some View {
        HStack(alignment: .center, spacing: 8) {
            TFBackButton(title: title, action: onBack)
            Spacer(minLength: 8)
            trailing()
        }
        .frame(height: TFHead.bar)
        .padding(.horizontal, 16)
        .padding(.top, TFHead.top)
    }
}

extension TFScrollBackBar where Trailing == EmptyView {
    init(title: String = "曲库", onBack: @escaping () -> Void) {
        self.init(title: title, onBack: onBack) { EmptyView() }
    }
}

/// 歌手页「查看全部专辑」：跟曲库首页同款的三列网格。
struct AlbumGridSheet: View {
    let albums: [Album]
    var pushed: Bool = false
    @Environment(\.dismiss) private var dismiss
    @State private var keyword = ""

    private var hit: [Album] {
        let key = keyword.trimmingCharacters(in: .whitespaces)
        guard !key.isEmpty else { return albums }
        return albums.filter { TFPinyin.matches($0.name, query: key) || TFPinyin.matches($0.artist, query: key) }
    }

    var body: some View {
        TFNavShell(pushed: pushed) {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    // 批次 37：返回条、标题和搜索框都跟内容一起滚，不再吸顶。
                    TFScrollBackBar(title: "曲库") { dismiss() }
                    TFSectionHead(title: "全部专辑", count: "\(albums.count) 张")
                        .padding(.horizontal, 16)
                    if albums.count > 12 {
                        TFSearchField(placeholder: "找一张专辑", text: $keyword)
                            .padding(.horizontal, 16)
                    }
                    LazyVGrid(columns: [GridItem(.flexible(), spacing: 14), GridItem(.flexible(), spacing: 14), GridItem(.flexible(), spacing: 14)], spacing: 18) {
                        ForEach(hit) { album in
                            AlbumTile(album: album, showYear: true)
                        }
                    }
                    .padding(.horizontal, 16)
                    if hit.isEmpty {
                        Text("没有找到。")
                            .font(.system(size: 13))
                            .foregroundStyle(TF.ink3)
                            .padding(.horizontal, 16)
                            .padding(.top, 16)
                    }
                }
                .padding(.bottom, 40)
            }
            .tfNavHidden()
        }
        .tfScheme()
    }
}
