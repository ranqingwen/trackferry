import Foundation
import SwiftUI

// MARK: - 在线详情页（按 PWA `web/src/pages/OnlineDetail.tsx` 重写）
//
// 歌手页：按名字问每一家的歌手条目拿真头像与专辑墙（`onlineArtistAlbums` 一次拉最多 8 页），
// 歌来自 `searchOnline(name)` 分页；平台没给名单时退回按名字搜专辑（`onlineShelves('album')`）；
// 封面/年份/曲目数从专辑自己的 `onlineAlbum` 补（问过记 10 分钟，一次最多问 3 张）。
// 专辑页：`onlineAlbum(source:id)` 读整张曲目；读不到就退回 `searchOnline("名 歌手")` 里署名对得上的。
// 两页都有「音源切换」（`.bd-plats` 分段胶囊），排序用和本地曲库同样的排序菜单。

private func odLow(_ s: String) -> String {
    s.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
}

/// 一个名字是另一个（PWA `holds`）：相等或一方包含另一方。
private func odHolds(_ a: String, _ b: String) -> Bool {
    let x = odLow(a), y = odLow(b)
    return !x.isEmpty && !y.isEmpty && (x == y || x.contains(y) || y.contains(x))
}

private func odYear(_ ms: Int64?) -> Int? {
    guard let ms, ms > 0 else { return nil }
    var cal = Calendar(identifier: .gregorian)
    cal.timeZone = TimeZone(identifier: "UTC") ?? .current
    return cal.component(.year, from: Date(timeIntervalSince1970: Double(ms) / 1000))
}

/// 真的写了月和日的发行时间才算数：后端只有年时拿 1 月 1 日顶数，那种只显示年。
private func odPrecise(_ ms: Int64?) -> Int64? {
    guard let ms, ms > 0 else { return nil }
    var cal = Calendar(identifier: .gregorian)
    cal.timeZone = TimeZone(identifier: "UTC") ?? .current
    let d = Date(timeIntervalSince1970: Double(ms) / 1000)
    if cal.component(.month, from: d) == 1 && cal.component(.day, from: d) == 1 { return nil }
    return ms
}

/// 同一张专辑的键：专辑名 + 署名的第一位歌手（PWA `albumKey`）。
private func odAlbumKey(_ album: String, _ artist: String) -> String {
    "\(odLow(album))\u{0}\(odLow(tfSearchPeople(artist).first ?? ""))"
}

private func odFactKey(_ source: String, _ name: String, _ artist: String) -> String {
    "\(source)\u{0}\(odAlbumKey(name, artist))"
}

/// 综艺现场 / 拼盘 / 精选 / 合辑 / 翻唱 / 原声带：命中的不是某位歌手本人的正规专辑。
private let odNotOwnAlbum: NSRegularExpression = {
    let pattern = "好声音|新歌声|蒙面唱将|蒙面歌王|歌手|天赐的声音|我们的歌|时光音乐会|披荆斩棘|乘风破浪|声生不息|中国好歌曲|中国梦之声|超级女声|快乐男声|声入人心|我想和你唱|明日之子|创造营|青春有你|合辑|合集|精选|拼盘|群星|various|演唱会|现场|live|翻唱|\\bcover\\b|串烧|dj版|冠军全记录|对唱|第\\d+期|原声带|影视原声|\\bost\\b|热门华语|金歌榜|排行榜|名人百集|宝丽金|珍藏版|主打歌|가요대축제|가요대전|가요대제전|가요무대"
    return try! NSRegularExpression(pattern: pattern, options: [.caseInsensitive])
}()

private func odCompilation(_ name: String, _ typ: String = "", _ sub: String = "") -> Bool {
    let text = "\(name) \(typ) \(sub)"
    let ns = text as NSString
    return odNotOwnAlbum.firstMatch(in: text, range: NSRange(location: 0, length: ns.length)) != nil
}

/// 版本注那类词：Deluxe、Live 本来就是两版，不该并成一张。
private let odFiller: Set<String> = [
    "live", "deluxe", "ep", "ost", "remaster", "remastered", "version", "ver", "single",
    "inst", "instrumental", "cover", "feat", "dj", "cd", "dvd", "bonus", "edition",
    "explicit", "mv", "tv", "伴奏", "重制"
]

private func odAlbumWords(_ name: String) -> (outside: [String], inside: [String], all: [String]) {
    var outside: [String] = []
    var inside: [String] = []
    var all: [String] = []
    var cur = ""
    var paren = false
    func flush() {
        guard !cur.isEmpty else { return }
        if paren { inside.append(cur) } else { outside.append(cur) }
        all.append(cur)
        cur = ""
    }
    for ch in name {
        if "（([【".contains(ch) { flush(); paren = true; continue }
        if "）)]】".contains(ch) { flush(); paren = false; continue }
        if ch.isLetter || ch.isNumber {
            cur += String(ch).lowercased()
        } else {
            flush()
        }
    }
    flush()
    return (outside, inside, all)
}

/// 同一音源里两个渠道给同一张专辑的两种写法：Noir (누아르) 对 누아르 (Noir)。
private func odSameAlbumCopies(_ a: String, _ b: String, _ ya: Int?, _ yb: Int?) -> Bool {
    let x = odAlbumWords(a)
    let y = odAlbumWords(b)
    func setEq(_ p: [String], _ q: [String]) -> Bool {
        if p.count != q.count { return false }
        return p.allSatisfy { q.contains($0) }
    }
    if setEq(x.all, y.all) { return true }
    if (ya ?? 0) > 0 && (yb ?? 0) > 0 && ya != yb { return false }
    func covered(_ small: [String], _ bigAll: Set<String>, _ bigInside: [String]) -> Bool {
        if small.count >= bigAll.count { return false }
        if small.contains(where: { !bigAll.contains($0) }) { return false }
        let s = Set(small)
        var extra = 0
        for w in bigAll where !s.contains(w) {
            extra += 1
            if !bigInside.contains(w) || odFiller.contains(w) { return false }
        }
        return extra > 0
    }
    if covered(x.all, Set(y.all), y.inside) || covered(y.all, Set(x.all), x.inside) { return true }
    for w in x.inside where y.inside.contains(w) && !odFiller.contains(w) && w.count >= 3 { return true }
    return false
}

// MARK: - 专辑自己说的（发行年 / 真实曲目数 / 封面）

private struct OFact: Sendable {
    var year: Int?
    var released: Int64?
    var songs: Int?
    var cover: String?
}

/// 平台的专辑列表经常不带年份和封面（洛雪）：读到过的记 10 分钟，失败 60 秒后再试，同一张不重复问。
private final class OnlineFactStore: @unchecked Sendable {

    static let shared = OnlineFactStore()

    private struct Entry { let at: Date; let fact: OFact? }
    private let lock = NSLock()
    private var cache: [String: Entry] = [:]
    private var pending: [String: Task<OFact?, Never>] = [:]
    private let ttl: TimeInterval = 600

    func cached(_ key: String) -> OFact? {
        lock.lock()
        defer { lock.unlock() }
        guard let e = cache[key], Date().timeIntervalSince(e.at) < ttl else { return nil }
        return e.fact
    }

    func fact(source: String, id: String, key: String) async -> OFact? {
        lock.lock()
        if let e = cache[key], Date().timeIntervalSince(e.at) < ttl {
            lock.unlock()
            return e.fact
        }
        if let running = pending[key] {
            lock.unlock()
            return await running.value
        }
        let job = Task<OFact?, Never> { [weak self] in
            guard let self else { return nil }
            do {
                let r = try await APIClient.shared.onlineAlbum(source: source, id: id)
                let songs = r.songs
                let firstYear = songs.first(where: { ($0.year ?? 0) > 0 })?.year
                let v = OFact(
                    year: odYear(r.album.releasedMs) ?? firstYear,
                    released: odPrecise(r.album.releasedMs),
                    songs: (r.album.songs ?? 0) > 0 ? (r.album.songs ?? songs.count) : songs.count,
                    cover: !((r.album.cover ?? "").isEmpty) ? r.album.cover : songs.first(where: { !(($0.cover ?? "").isEmpty) })?.cover
                )
                self.lock.lock()
                self.cache[key] = Entry(at: Date(), fact: v)
                self.pending.removeValue(forKey: key)
                self.lock.unlock()
                return v
            } catch {
                self.lock.lock()
                self.cache[key] = Entry(at: Date().addingTimeInterval(-(self.ttl - 60)), fact: nil)
                self.pending.removeValue(forKey: key)
                self.lock.unlock()
                return nil
            }
        }
        pending[key] = job
        lock.unlock()
        return await job.value
    }
}

/// 上一页卡片上见过的封面：点开专辑时先摆这一张，不要先给一张画出来的图再换过去。
private final class OnlineCoverSeed {
    static let shared = OnlineCoverSeed()
    private var map: [String: String] = [:]
    func remember(name: String, artist: String, cover: String) {
        guard !cover.isEmpty else { return }
        if map.count > 400 { map.removeAll() }
        map[odAlbumKey(name, artist)] = cover
    }
    func cover(name: String, artist: String) -> String? {
        map[odAlbumKey(name, artist)]
    }
}

// MARK: - 行 / 卡 / 数据模型

/// 一首歌（搜到的候选或专辑里读到的），两处共用一套形状。
private struct ORow: Identifiable {
    let key: String
    let source: String
    let origin: String?
    let title: String
    let artist: String
    let album: String?
    let albumId: String?
    let cover: String?
    let durationMs: Int64
    let track: Int?
    let year: Int?
    let restricted: Bool
    let dead: String?
    let note: String?

    var id: String { key }

    init(candidate c: OnlineCandidate) {
        let k = (c.key ?? "").isEmpty ? "\(c.source):\(c.id)" : (c.key ?? "")
        key = k
        source = c.source
        origin = c.origin
        title = c.title
        artist = c.artist
        album = c.album
        albumId = c.albumId
        cover = c.cover
        durationMs = c.durationMs ?? 0
        track = nil
        year = nil
        restricted = c.restricted == true
        dead = c.dead
        note = c.note
    }

    init(saved s: OnlineSaved) {
        key = s.key
        source = s.source
        origin = s.origin
        title = s.title
        artist = s.artist
        album = s.album
        albumId = nil
        cover = s.cover
        durationMs = s.durationMs ?? s.listedMs ?? 0
        track = s.track
        year = s.year
        restricted = false
        dead = nil
        note = nil
    }

    var candidate: OnlineCandidate {
        OnlineCandidate(
            source: source,
            origin: origin,
            key: key,
            title: title,
            also: nil,
            artist: artist,
            durationMs: durationMs > 0 ? durationMs : nil,
            restricted: restricted ? true : nil,
            note: note,
            dead: dead,
            why: nil,
            album: album,
            albumId: albumId,
            cover: cover
        )
    }

    var locked: Bool { restricted || dead != nil }
}

private struct OTile: Identifiable {
    let key: String
    let name: String
    var artist: String
    var cover: String
    var tracks: Int
    var songs: Int?
    var year: Int?
    var released: Int64?
    let source: String
    var albumId: String?
    let origin: String?

    var id: String { key }
}

private struct OGathered {
    let name: String
    let artist: String
    var cover: String
    var tracks: Int
    var albumId: String?
    let source: String
    let origin: String?
}

/// 一位歌手在一家音源上的专辑墙。
private struct OWall {
    let shelf: OnlineShelf
    var items: [OnlineShelf]
    var total: Int
    var songs: Int
    var more: Bool
    var page: Int
}

private struct IdentifiedOnlineAlbum: Identifiable {
    let name: String
    let by: String
    let source: String
    let albumId: String
    let cover: String?

    var id: String { "\(source)\u{0}\(name)\u{0}\(by)\u{0}\(albumId)" }
}

/// 在线歌手页的歌曲排序（PWA `SortChips random defaultLabel="热度"`）。
private enum OSongOrder: String, CaseIterable {
    case hot, random, old, new, pinyin, reverse

    var title: String {
        switch self {
        case .hot: return "热度"
        case .random: return "随机"
        case .old: return "发行 ↑"
        case .new: return "发行 ↓"
        case .pinyin: return "拼音 A→Z"
        case .reverse: return "拼音 Z→A"
        }
    }

    var icon: String {
        switch self {
        case .hot: return "flame"
        case .random: return "shuffle"
        case .old, .new: return "calendar"
        case .pinyin, .reverse: return "textformat"
        }
    }
}

// MARK: - 共用小视图

private struct OnlineDetailTopBar: View {
    let backTitle: String
    let onBack: () -> Void
    let onTarget: () -> Void

    var body: some View {
        HStack(alignment: .center, spacing: 8) {
            TFBackButton(title: backTitle, action: onBack)
            Spacer(minLength: 8)
            TFPill(icon: "display", label: "播放到", value: "本机", action: onTarget)
        }
        .padding(.horizontal, 16)
        .padding(.top, 8)
    }
}

/// 音源切换（PWA `.bd-plats`）：全部音源 | 带图标的各家；多于一家答了才出现。
private struct OnlineSourceChips: View {
    let sources: [String]
    let selected: String
    let select: (String) -> Void

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 0) {
                chip(title: "全部音源", icon: nil, on: selected.isEmpty) { select("") }
                ForEach(sources, id: \.self) { s in
                    chip(title: tfSourceLabel(s), icon: s, on: selected == s) { select(s) }
                }
            }
            .padding(3)
            .background(TF.ink.opacity(0.08), in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        }
    }

    private func chip(title: String, icon: String?, on: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 7) {
                if let icon {
                    SourceIconView(platform: icon, size: 18)
                }
                Text(title)
                    .font(.system(size: 13, weight: on ? .medium : .regular))
                    .lineLimit(1)
            }
            .foregroundStyle(on ? TF.ink : TF.ink2)
            .padding(.horizontal, 12)
            .frame(height: 34)
            .background(
                RoundedRectangle(cornerRadius: 17, style: .continuous)
                    .fill(on ? TF.ink.opacity(0.14) : Color.clear)
            )
            .contentShape(RoundedRectangle(cornerRadius: 17, style: .continuous))
        }
        .buttonStyle(.plain)
    }
}

private struct OnlineMoreButton: View {
    let busy: Bool
    let title: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                if busy {
                    ProgressView().controlSize(.mini).tint(TF.ink)
                }
                Text(busy ? "正在加载" : title)
                    .font(.system(size: 14, weight: .medium))
            }
            .foregroundStyle(TF.ink)
            .frame(maxWidth: .infinity)
            .frame(height: 42)
            .tfGlass(corner: 21, stroke: 0.16)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(busy)
    }
}

private struct OnlineErrorLine: View {
    let text: String
    var body: some View {
        Text(text)
            .font(.system(size: 13))
            .foregroundStyle(TF.bad)
            .padding(.horizontal, 16)
    }
}

// MARK: - 线上专辑

/// 线上专辑：整张曲目，点一首就从那首开始播整张（PWA `OnlinePage` 的专辑分支）。
struct OnlineAlbumView: View {

    let name: String
    var by: String = ""
    var source: String = ""
    var albumId: String = ""
    var fallbackCover: String? = nil
    var pushed: Bool = false

    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var player = AudioPlayerManager.shared

    @State private var showOutputs = false
    @State private var shelf: OnlineShelf?
    @State private var exactRows: [ORow]?
    @State private var exactSrc = ""
    @State private var exactErr = ""
    @State private var rows: [ORow] = []
    @State private var page = 0
    @State private var more = false
    @State private var busy = false
    @State private var paging = false
    @State private var errorText: String?
    /// 音源 chips 选中的那一家；空是全部。从某一家点进来时就是那一家。
    @State private var only = ""
    @State private var order: TrackSort = .track
    @State private var orderedSongs: [ORow] = []
    @State private var bio: String?
    @State private var bioLoaded = false
    @State private var retryTurn = 0

    init(
        name: String,
        by: String = "",
        source: String = "",
        albumId: String = "",
        fallbackCover: String? = nil,
        pushed: Bool = false
    ) {
        self.name = name
        self.by = by
        self.source = source
        self.albumId = albumId
        self.fallbackCover = fallbackCover
        self.pushed = pushed
        _only = State(initialValue: source)
    }

    // MARK: 派生

    /// 本页手里的歌：整张读到了就是它自己的曲目，否则是搜到的。
    private var baseRows: [ORow] { exactRows ?? rows }

    private var sources: [String] {
        var out: [String] = []
        for r in baseRows where !out.contains(r.source) { out.append(r.source) }
        if !exactSrc.isEmpty && !out.contains(exactSrc) { out.append(exactSrc) }
        return out
    }

    private var pick: String {
        if only.isEmpty { return "" }
        if sources.isEmpty || sources.contains(only) { return only }
        return ""
    }

    private var exact: Bool {
        exactRows != nil && (pick.isEmpty || pick == exactSrc)
    }

    /// 这一页摆出来的歌：整张曲目（且选中的音源就是读到它的那家）优先，否则只留点名这张专辑的。
    private var songs: [ORow] {
        if exact, let er = exactRows { return er }
        let scoped = pick.isEmpty ? baseRows : baseRows.filter { $0.source == pick }
        return scoped.filter { r in
            guard let al = r.album, !al.isEmpty else { return false }
            if !odHolds(al, name) { return false }
            if !by.isEmpty && !r.artist.isEmpty && !odHolds(r.artist, by) { return false }
            return true
        }
    }

    private var playable: [ORow] { orderedSongs.filter { !$0.locked } }

    private var albumLead: String? {
        if let c = shelf?.cover, !c.isEmpty { return c }
        if let c = OnlineCoverSeed.shared.cover(name: name, artist: by), !c.isEmpty { return c }
        if let c = songs.first(where: { !(($0.cover ?? "").isEmpty) })?.cover { return c }
        if let c = fallbackCover, !c.isEmpty { return c }
        return nil
    }

    private var albumByLine: String {
        var parts: [String] = []
        if let r = odPrecise(shelf?.releasedMs) {
            parts.append(tfSearchDayLabel(r))
        } else if let y = odYear(shelf?.releasedMs) ?? songs.compactMap({ $0.year }).first(where: { $0 > 0 }) {
            parts.append("\(y) 年")
        }
        let speaking = !pick.isEmpty ? pick : (exactRows != nil ? exactSrc : "")
        parts.append(speaking.isEmpty ? "在线源" : tfSourceLabel(speaking))
        let count = orderedSongs.count
        if !busy && count > 0 {
            parts.append("\(count) 首\(exact ? "（专辑完整曲目）" : "")")
        }
        return parts.joined(separator: "\u{3000}")
    }

    private var derivedKey: String {
        "\(pick)|\(order.rawValue)|\(exactRows?.count ?? -1)|\(rows.count)|\(sources.joined(separator: ","))|\(exactSrc)|\(retryTurn)"
    }

    // MARK: body

    var body: some View {
        TFNavShell(pushed: pushed) {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    OnlineDetailTopBar(backTitle: "搜索", onBack: { dismiss() }, onTarget: { showOutputs = true })
                    headerBlock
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
                    if let errorText {
                        OnlineErrorLine(text: errorText)
                    }
                    if !busy && exactRows == nil && !exactErr.isEmpty {
                        Text("读不到这张专辑的完整曲目：\(exactErr)　下面是搜到的歌，数目不一定对。")
                            .font(.system(size: 13))
                            .foregroundStyle(TF.ink2)
                            .padding(.horizontal, 16)
                    }
                    if busy && orderedSongs.isEmpty {
                        ProgressView()
                            .tint(TF.ink)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 32)
                    }
                    if sources.count > 1 {
                        OnlineSourceChips(sources: sources, selected: pick) { src in
                            only = src
                        }
                        .padding(.horizontal, 16)
                    }
                    if !orderedSongs.isEmpty {
                        songsBlock
                    }
                    if !busy && orderedSongs.isEmpty && errorText == nil {
                        Text("在线没有这张专辑的完整曲目。")
                            .font(.system(size: 14))
                            .foregroundStyle(TF.ink2)
                            .padding(.horizontal, 16)
                            .padding(.vertical, 12)
                    }
                }
                .padding(.bottom, 150)
            }
            .background(TFBackground())
            .tfNavHidden()
            .tfSwipeBack()
            .task(id: "\(name)\u{0}\(by)\u{0}\(source)\u{0}\(albumId)\u{0}\(retryTurn)") {
                await load()
            }
            .task(id: derivedKey) {
                refreshDerived()
            }
        }
        .tfScheme()
        .sheet(isPresented: $showOutputs) { OutputPickerSheet() }
    }

    private var headerBlock: some View {
        VStack(alignment: .leading, spacing: 14) {
            // 批次 36：在线专辑页的封面也跟播放页封面一样大（左右再各留 14，共 30；不要投影）。
            CoverImage(id: albumLead, size: .large, corner: 10)
                .aspectRatio(1, contentMode: .fit)
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                .padding(.horizontal, 14)

            VStack(alignment: .leading, spacing: 8) {
                Text(shelf?.name ?? name)
                    .font(.system(size: 30, weight: .bold))
                    .foregroundStyle(TF.ink)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)

                HStack(alignment: .center, spacing: 12) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(by.isEmpty ? (shelf?.artist ?? "没有歌手信息") : by)
                            .font(.system(size: 15))
                            .foregroundStyle(TF.ink2)
                            .lineLimit(1)
                        Text(albumByLine)
                            .font(.system(size: 13))
                            .foregroundStyle(TF.ink3)
                            .lineLimit(2)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 8)
                    if !playable.isEmpty {
                        TFGlassButton(icon: "play.fill", title: "播放专辑") {
                            playFromTop()
                        }
                    }
                }
            }
        }
        .padding(.horizontal, 16)
        .padding(.top, 8)
    }

    private var songsBlock: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                Text("歌曲")
                    .font(.system(size: 19, weight: .semibold))
                    .foregroundStyle(TF.ink)
                Spacer(minLength: 0)
                TFSortMenu(title: order.title) {
                    ForEach(TrackSort.all, id: \.self) { option in
                        Button {
                            order = option
                        } label: {
                            Label(option.title, systemImage: order == option ? "checkmark" : option.icon)
                        }
                    }
                }
            }
            .padding(.horizontal, 16)

            LazyVStack(spacing: 0) {
                ForEach(orderedSongs.indices, id: \.self) { index in
                    songRow(orderedSongs[index], index: index)
                }
            }

            if !exact && more {
                OnlineMoreButton(busy: paging, title: "加载更多") {
                    Task { await loadMoreSongs() }
                }
                .padding(.horizontal, 16)
                .padding(.top, 4)
            }
        }
    }

    private func songRow(_ row: ORow, index: Int) -> some View {
        let current = player.currentOnlineKey != nil && player.currentOnlineKey == row.key
        let track = row.track ?? 0
        return Button {
            play(row)
        } label: {
            // 批次 37：顶部对齐，歌名第一行跟序号 / 右侧波形上下对齐。
            // 批次 39：专辑页行首只显示音轨号、不放封面；平台没给曲序（QQ 专辑 track 恒 0）
            // 就按专辑顺序从 1 数 —— 跟本地专辑 song.trackNo ?? index + 1 一个规矩。
            HStack(alignment: .top, spacing: 12) {
                TrackNumberLabel(number: track > 0 ? track : index + 1)
                VStack(alignment: .leading, spacing: 2) {
                    Text(row.title)
                        .font(.system(size: 15, weight: .medium))
                        .foregroundStyle(current ? TF.stone : TF.ink)
                        .lineLimit(1)
                    Text(songMeta(row))
                        .font(.system(size: 12))
                        .foregroundStyle(TF.ink3)
                        .lineLimit(1)
                        .frame(height: 16, alignment: .leading)
                }
                .padding(.top, 3.5)
                Spacer(minLength: 8)
                // 批次 40：和本地专辑行一样，时长放右侧（副标题里不再重复），没有 M4A 格式列。
                Text(tfClock(Double(row.durationMs) / 1000))
                    .font(.system(size: 12).monospacedDigit())
                    .foregroundStyle(TF.ink3)
                    .frame(height: 19)
                    .padding(.top, 3.5)
                Group {
                    if current {
                        Image(systemName: "waveform")
                            .font(.system(size: 13))
                            .foregroundStyle(TF.stone)
                    } else {
                        Color.clear
                    }
                }
                .frame(width: 24, height: 19)
                .padding(.top, 3.5)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 8)
            .opacity(row.locked ? 0.5 : 1)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(row.locked || row.key.isEmpty)
    }

    private func songMeta(_ row: ORow) -> String {
        // 批次 40：副标题跟本地专辑行一致只写歌手（和专辑歌手同一位就不重复写），时长在右侧。
        let credited = tfSearchPeople(row.artist)
        let own = tfSearchPeople(by).map { $0.lowercased() }
        let rest = credited.filter { name in
            let low = name.lowercased()
            if own.contains(low) { return false }
            if !by.isEmpty && odHolds(name, by) { return false }
            return true
        }
        var parts: [String] = []
        if credited.isEmpty {
            parts.append("没有歌手信息")
        } else if !rest.isEmpty {
            parts.append(rest.joined(separator: " / "))
        }
        if sources.count > 1 && pick.isEmpty { parts.append(tfSourceLabel(row.source)) }
        let note: String
        if row.dead != nil { note = "放不了" }
        else if row.restricted { note = "要会员" }
        else { note = row.note ?? "" }
        if !note.isEmpty { parts.append(note) }
        return parts.joined(separator: "\u{3000}")
    }

    // MARK: 播放

    private func play(_ row: ORow) {
        let list = playable
        guard !list.isEmpty else { return }
        let idx = list.firstIndex(where: { $0.key == row.key }) ?? 0
        player.play(list.map { PlayItem.online($0.candidate) }, startAt: idx)
    }

    private func playFromTop() {
        let list = playable
        guard !list.isEmpty else { return }
        player.play(list.map { PlayItem.online($0.candidate) }, startAt: 0)
    }

    // MARK: 派生刷新

    private func refreshDerived() {
        orderedSongs = sortAlbumSongs(songs)
    }

    private func sortAlbumSongs(_ list: [ORow]) -> [ORow] {
        switch order {
        case .track:
            return list.enumerated().sorted { a, b in
                let x = a.element.track ?? 9999
                let y = b.element.track ?? 9999
                if x != y { return x < y }
                return a.offset < b.offset
            }.map { $0.element }
        case .pinyin:
            return list.sorted { TFPinyin.less($0.title, $1.title) }
        case .reverse:
            return list.sorted { TFPinyin.less($1.title, $0.title) }
        }
    }

    // MARK: 数据

    private func albumFit(_ items: [OnlineShelf], prefer: String) -> OnlineShelf? {
        let fit = items.filter { x in
            guard odHolds(x.name, name) else { return false }
            if by.isEmpty { return true }
            if let ar = x.artist, !ar.isEmpty { return odHolds(ar, by) }
            return true
        }
        if !prefer.isEmpty, let hit = fit.first(where: { $0.source == prefer }) { return hit }
        return fit.first
    }

    private func load() async {
        busy = true
        errorText = nil
        shelf = nil
        exactRows = nil
        exactSrc = ""
        exactErr = ""
        rows = []
        page = 0
        more = false
        bioLoaded = false
        bio = nil

        let query = [name, by].filter { !$0.isEmpty }.joined(separator: " ")
        var src = source
        var id = albumId

        // 没带平台编号：按名字问谁有这张专辑（先只问进来的那一家，同名专辑各家不是同一张）。
        if id.isEmpty {
            var hit: OnlineShelf?
            if !src.isEmpty,
               let found = try? await APIClient.shared.onlineShelves(kind: "album", query: query, page: 1, source: src) {
                hit = albumFit(found.items, prefer: src)
            }
            if hit == nil,
               let all = try? await APIClient.shared.onlineShelves(kind: "album", query: query, page: 1) {
                hit = albumFit(all.items, prefer: src)
            }
            if let hit {
                if !hit.source.isEmpty { src = hit.source }
                id = hit.id
            }
        }

        if !id.isEmpty && !src.isEmpty {
            do {
                let r = try await APIClient.shared.onlineAlbum(source: src, id: id)
                if Task.isCancelled { return }
                if !r.songs.isEmpty {
                    shelf = r.album
                    exactSrc = src
                    exactRows = r.songs.map { ORow(saved: $0) }
                }
            } catch {
                if Task.isCancelled { return }
                exactErr = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
            }
        }

        if exactRows == nil {
            await fillFirst()
        } else {
            busy = false
        }

        let bn = self.shelf?.name ?? name
        let ba = by.isEmpty ? (self.shelf?.artist ?? "") : by
        let loadedBio = try? await APIClient.shared.albumBio(name: bn, artist: ba)
        if Task.isCancelled { return }
        bio = loadedBio
        bioLoaded = true
        busy = false
    }

    private func fillFirst() async {
        let query = [name, by].filter { !$0.isEmpty }.joined(separator: " ")
        var p = 0
        var hasMore = true
        do {
            while p < 2 && hasMore {
                let r = try await APIClient.shared.searchOnline(query, page: p + 1)
                if Task.isCancelled { return }
                p += 1
                hasMore = r.more == true
                let seen = Set(rows.map(\.key))
                let add = r.songList.filter { !seen.contains($0.key ?? "\($0.source):\($0.id)") }
                if add.isEmpty {
                    hasMore = false
                    break
                }
                rows.append(contentsOf: add.map { ORow(candidate: $0) })
            }
            more = hasMore
        } catch {
            if Task.isCancelled { return }
            errorText = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
        }
        page = p
        busy = false
    }

    private func loadMoreSongs() async {
        guard more, !paging, exactRows == nil else { return }
        paging = true
        defer { paging = false }
        let query = [name, by].filter { !$0.isEmpty }.joined(separator: " ")
        do {
            let r = try await APIClient.shared.searchOnline(query, page: page + 1)
            page += 1
            more = r.more == true
            let seen = Set(rows.map(\.key))
            let add = r.songList
                .filter { !seen.contains($0.key ?? "\($0.source):\($0.id)") }
                .map { ORow(candidate: $0) }
            if add.isEmpty { more = false }
            rows.append(contentsOf: add)
        } catch {
            errorText = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
        }
    }

    private func retry() {
        shelf = nil
        exactRows = nil
        exactSrc = ""
        exactErr = ""
        rows = []
        page = 0
        more = false
        errorText = nil
        busy = true
        orderedSongs = []
        retryTurn += 1
    }
}

// MARK: - 线上歌手

/// 线上歌手：他的歌和专辑墙（PWA `OnlinePage` 的歌手分支）。
struct OnlineArtistView: View {

    let name: String
    var source: String = ""
    var fallbackCover: String? = nil
    var pushed: Bool = false

    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var player = AudioPlayerManager.shared
    /// 批次 37：搜索页记下来的头像（真头像 / 锁定的兜底封面）跟这里共用，进页头像不会先错后对。
    @ObservedObject private var faces = ArtistFaceStore.shared

    @State private var showOutputs = false

    // 搜索分页拿到的歌
    @State private var rows: [ORow] = []
    /// 首屏那批歌：专辑墙只从它归堆（「加载更多」只添歌，墙不跟着长）。
    @State private var seed: [ORow] = []
    @State private var page = 0
    @State private var more = false
    @State private var busy = false
    @State private var paging = false
    @State private var errorText: String?

    // 各家平台的歌手专辑墙
    @State private var walls: [String: OWall] = [:]
    @State private var wallBusy = false
    @State private var wallDone = false
    // 平台名单没有时的按名搜专辑兜底
    @State private var extra: [OnlineShelf] = []
    @State private var extraPage = 0
    @State private var extraMore = false
    @State private var extraTried = false
    @State private var extraBusy = false

    // 专辑自己说的年份 / 曲目数 / 封面
    @State private var facts: [String: OFact] = [:]
    @State private var factAsked = Set<String>()

    /// 选中的音源；空是全部。从某一家点进来时先落在那一家的。
    @State private var only = ""
    @State private var albumOrder: ArtistAlbumOrder = .old
    @State private var songOrder: OSongOrder = .hot
    @State private var songSeed = Int.random(in: 0..<1_000_000_000)

    // 派生缓存（排序与归堆只在输入变了时算一次，不随播放进度每半秒重算）
    @State private var albums: [OTile] = []
    @State private var orderedSongs: [ORow] = []
    @State private var albumsOpen = true
    @State private var songsOpen = true

    @State private var bio: String?
    @State private var bioLoaded = false
    @State private var selectedAlbum: IdentifiedOnlineAlbum?
    @State private var retryTurn = 0

    private let albumColumns = [
        GridItem(.flexible(), spacing: 10),
        GridItem(.flexible(), spacing: 10),
        GridItem(.flexible(), spacing: 10),
    ]

    init(name: String, source: String = "", fallbackCover: String? = nil, pushed: Bool = false) {
        self.name = name
        self.source = source
        self.fallbackCover = fallbackCover
        self.pushed = pushed
        _only = State(initialValue: source)
    }

    // MARK: 派生

    private var sources: [String] {
        var out: [String] = []
        for r in rows where !out.contains(r.source) { out.append(r.source) }
        return out
    }

    private var pick: String {
        if only.isEmpty { return "" }
        if sources.isEmpty || sources.contains(only) { return only }
        return ""
    }

    private var scoped: [ORow] {
        pick.isEmpty ? rows : rows.filter { $0.source == pick }
    }

    private var shownWalls: [(key: String, value: OWall)] {
        walls.filter { pick.isEmpty || $0.key == pick }
            .map { (key: $0.key, value: $0.value) }
            .sorted { $0.key < $1.key }
    }

    private var wallItems: [OnlineShelf] {
        shownWalls.flatMap { $0.value.items } + extra
    }

    private var wallCount: Int {
        shownWalls.map { $0.value.total }.max() ?? 0
    }

    private var wallSongs: Int {
        shownWalls.map { $0.value.songs }.max() ?? 0
    }

    private var wallMore: Bool {
        shownWalls.contains { $0.value.more }
    }

    private var wallList: Bool {
        shownWalls.contains { !$0.value.items.isEmpty }
    }

    private var artistShelf: OnlineShelf? {
        if let s = walls[pick]?.shelf { return s }
        if let s = walls[source]?.shelf { return s }
        if let s = walls.values.first(where: { !(($0.shelf.cover ?? "").isEmpty) }) { return s.shelf }
        return walls.values.first?.shelf
    }

    /// 批次 37：头像优先用搜索页已经定下来的那张（真头像 > 锁定的兜底封面），
    /// 没定下来才退回传进来的封面 / 专辑封面 / 歌曲封面 / 专辑墙。
    /// 以前先取 albumShelf，进页头像是别的图，等 walls 回来才换成对的（隔几秒又变一次）；
    /// 现在进来就跟搜索页那张一致，问到的真头像到了再由 `faces` 驱动换一次，不再来回变。
    private var lead: String? {
        if !source.isEmpty {
            if let f = faces.face(name: name, source: source), !f.isEmpty { return f }
            if let c = faces.fallback(name: name, source: source, current: fallbackCover), !c.isEmpty { return c }
        }
        if let c = fallbackCover, !c.isEmpty { return c }
        if let c = albums.first(where: { !$0.cover.isEmpty })?.cover { return c }
        if let c = rows.first(where: { !(($0.cover ?? "").isEmpty) })?.cover { return c }
        if let c = artistShelf?.cover, !c.isEmpty { return c }
        return nil
    }

    private var albumTotal: Int { max(albums.count, wallCount) }

    private var songsTotal: Int {
        max(orderedSongs.count, max(wallSongs, artistShelf?.songs ?? 0))
    }

    private var playable: [ORow] { orderedSongs.filter { !$0.locked } }

    private var wantsSources: [String] {
        pick.isEmpty ? sources : [pick]
    }

    private var albumCanMore: Bool {
        wallMore || (!wallList && (!extraTried || extraMore))
    }

    private var songsTaskKey: String {
        "\(name)\u{0}\(source)\u{0}\(retryTurn)"
    }

    private var wallsTaskKey: String {
        "\(name)\u{0}\(source)\u{0}0\(sources.joined(separator: ","))\u{0}\(pick)\u{0}\(retryTurn)"
    }

    private var derivedKey: String {
        let wallPart = walls.keys.sorted().map { k -> String in
            let w = walls[k]!
            return "\(k):\(w.items.count):\(w.total):\(w.more):\(w.page)"
        }.joined(separator: ",")
        return "\(pick)|\(albumOrder.rawValue)|\(songOrder.rawValue)|\(songSeed)|\(wallPart)|\(extra.count)|\(facts.count)|\(seed.count)|\(rows.count)|\(retryTurn)"
    }

    private var albumSortOptions: [ArtistAlbumOrder] {
        let hasYear = albums.contains { ($0.year ?? 0) > 0 || $0.released != nil }
        var out = ArtistAlbumOrder.allCases.filter { ($0 == .old || $0 == .new) ? hasYear : true }
        if !out.contains(albumOrder) { out.insert(albumOrder, at: 0) }
        return out
    }

    private var songSortOptions: [OSongOrder] {
        let hasYear = orderedSongs.contains { ($0.year ?? 0) > 0 }
        var out: [OSongOrder] = [.hot, .random]
        if hasYear { out += [.old, .new] }
        out += [.pinyin, .reverse]
        if !out.contains(songOrder) { out.insert(songOrder, at: 0) }
        return out
    }

    // MARK: body

    var body: some View {
        TFNavShell(pushed: pushed) {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    OnlineDetailTopBar(backTitle: "搜索", onBack: { dismiss() }, onTarget: { showOutputs = true })
                    header
                    if let errorText {
                        OnlineErrorLine(text: errorText)
                    }
                    if busy && rows.isEmpty {
                        ProgressView()
                            .tint(TF.ink)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 32)
                    }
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
                    if sources.count > 1 {
                        OnlineSourceChips(sources: sources, selected: pick) { src in
                            selectSource(src)
                        }
                        .padding(.horizontal, 16)
                    }
                    albumsSection
                    songsSection
                    if !busy && rows.isEmpty && albums.isEmpty && errorText == nil {
                        emptyBox
                    }
                }
                .padding(.bottom, 150)
            }
            .background(TFBackground())
            .tfNavHidden()
            .tfSwipeBack()
            .task { await loadBio() }
            .task(id: "\(name)\u{0}\(source)") {
                // 批次 37：兜底封面按搜索页那张锁住，并催一下真头像（已锁定 / 正在问会自动跳过）。
                guard !source.isEmpty else { return }
                faces.lockFallback(name: name, source: source, cover: fallbackCover)
                faces.ensure(name: name, source: source)
            }
            .task(id: songsTaskKey) { await loadSongs() }
            .task(id: wallsTaskKey) { await loadWalls() }
            .task(id: derivedKey) { refreshDerived() }
            .tfPushItem($selectedAlbum) { item in
                OnlineAlbumView(
                    name: item.name,
                    by: item.by,
                    source: item.source,
                    albumId: item.albumId,
                    fallbackCover: item.cover,
                    pushed: true
                )
            }
        }
        .tfScheme()
        .sheet(isPresented: $showOutputs) { OutputPickerSheet() }
    }

    private var header: some View {
        HStack(alignment: .top, spacing: 16) {
            CoverImage(id: lead, size: .large, corner: 52)
                .frame(width: 104, height: 104)
                .clipShape(Circle())
                .shadow(color: .black.opacity(0.35), radius: 16, x: 0, y: 10)
            VStack(alignment: .leading, spacing: 6) {
                if !busy && (songsTotal > 0 || albumTotal > 0) {
                    HStack(spacing: 16) {
                        if songsTotal > 0 {
                            Text("歌曲 \(songsTotal) 首")
                        }
                        if albumTotal > 0 {
                            Text("专辑 \(albumTotal) 张")
                        }
                    }
                    .font(.system(size: 14))
                    .foregroundStyle(TF.ink2)
                }
                Text(name)
                    .font(.system(size: 30, weight: .bold))
                    .foregroundStyle(TF.ink)
                    .lineLimit(2)
                    .minimumScaleFactor(0.75)
                if !playable.isEmpty {
                    TFGlassButton(icon: "play.fill", title: "播放这个歌手") {
                        playFromTop()
                    }
                    .padding(.top, 2)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 16)
        .padding(.top, 8)
    }

    @ViewBuilder
    private var albumsSection: some View {
        if !albums.isEmpty {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 10) {
                    TFFoldHead(title: "专辑", count: albumTotal, open: $albumsOpen)
                    Spacer(minLength: 0)
                    TFSortMenu(title: albumOrder.title) {
                        ForEach(albumSortOptions, id: \.self) { option in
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
                    LazyVGrid(columns: albumColumns, alignment: .leading, spacing: 18) {
                        ForEach(albums) { tile in
                            albumTile(tile)
                        }
                    }
                    .padding(.horizontal, 16)

                    if albumCanMore {
                        OnlineMoreButton(busy: wallMore ? wallBusy : extraBusy, title: "加载更多") {
                            Task {
                                if wallMore {
                                    await loadMoreWall()
                                } else {
                                    await loadMoreExtra()
                                }
                            }
                        }
                        .padding(.horizontal, 16)
                    }
                }
            }
        }
    }

    private func albumTile(_ tile: OTile) -> some View {
        Button {
            OnlineCoverSeed.shared.remember(name: tile.name, artist: tile.artist, cover: tile.cover)
            selectedAlbum = IdentifiedOnlineAlbum(
                name: tile.name,
                by: tile.artist,
                source: tile.source,
                albumId: tile.albumId ?? "",
                cover: tile.cover.isEmpty ? nil : tile.cover
            )
        } label: {
            VStack(alignment: .leading, spacing: 6) {
                CoverImage(
                    id: tile.cover.isEmpty ? (tile.albumId ?? tile.name) : tile.cover,
                    size: .medium,
                    corner: 10
                )
                .aspectRatio(1, contentMode: .fit)
                .overlay(alignment: .topTrailing) {
                    if pick.isEmpty, sources.count > 1, !tile.source.isEmpty {
                        SourceIconView(platform: tile.source, size: 16)
                            .padding(3)
                            .background(Color.black.opacity(0.55), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                            .padding(7)
                    }
                }
                Text(tile.name)
                    .font(.system(size: 14.5, weight: .semibold))
                    .foregroundStyle(TF.ink)
                    .lineLimit(1)
                Text(tileSubtitle(tile))
                    .font(.system(size: 12))
                    .foregroundStyle(TF.ink3)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
                    .multilineTextAlignment(.leading)
            }
        }
        .buttonStyle(.plain)
    }

    private func tileSubtitle(_ t: OTile) -> String {
        var parts: [String] = []
        if !t.artist.isEmpty && !odHolds(t.artist, name) { parts.append(t.artist) }
        if let r = t.released {
            parts.append(tfSearchDayLabel(r))
        } else if let y = t.year, y > 0 {
            parts.append("\(y) 年")
        }
        parts.append("\(t.songs ?? t.tracks) 首")
        return parts.joined(separator: "\u{3000}")
    }

    @ViewBuilder
    private var songsSection: some View {
        if !orderedSongs.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 10) {
                    TFFoldHead(title: "歌曲", count: songsTotal, open: $songsOpen)
                    Spacer(minLength: 0)
                    TFSortMenu(title: songOrder.title) {
                        ForEach(songSortOptions, id: \.self) { option in
                            Button {
                                if option == .random {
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
                    LazyVStack(spacing: 0) {
                        ForEach(orderedSongs) { row in
                            songRow(row)
                        }
                    }
                    if more {
                        OnlineMoreButton(busy: paging, title: "加载更多") {
                            Task { await loadMoreSongs() }
                        }
                        .padding(.horizontal, 16)
                        .padding(.top, 4)
                    }
                }
            }
        }
    }

    private func songRow(_ row: ORow) -> some View {
        let current = player.currentOnlineKey != nil && player.currentOnlineKey == row.key
        return Button {
            play(row)
        } label: {
            // 批次 37：顶部对齐，歌名第一行跟右侧波形上下对齐。
            HStack(alignment: .top, spacing: 12) {
                CoverImage(id: row.cover, size: .small, corner: 8)
                    .frame(width: 44, height: 44)
                VStack(alignment: .leading, spacing: 2) {
                    Text(row.title)
                        .font(.system(size: 15, weight: .medium))
                        .foregroundStyle(current ? TF.stone : TF.ink)
                        .lineLimit(1)
                    Text(songMeta(row))
                        .font(.system(size: 12))
                        .foregroundStyle(TF.ink3)
                        .lineLimit(1)
                }
                .padding(.top, 3.5)
                Spacer(minLength: 8)
                Group {
                    if current {
                        Image(systemName: "waveform")
                            .font(.system(size: 13))
                            .foregroundStyle(TF.stone)
                    } else {
                        Color.clear
                    }
                }
                .frame(width: 24, height: 19)
                .padding(.top, 3.5)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 8)
            .opacity(row.locked ? 0.5 : 1)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(row.locked || row.key.isEmpty)
    }

    private func songMeta(_ row: ORow) -> String {
        let artist = tfSearchPeople(row.artist).joined(separator: " / ")
        var parts: [String] = [artist.isEmpty ? "没有歌手信息" : artist]
        if let album = row.album, !album.isEmpty { parts.append(album) }
        if sources.count > 1 && pick.isEmpty { parts.append(tfSourceLabel(row.source)) }
        let note: String
        if row.dead != nil { note = "放不了" }
        else if row.restricted { note = "要会员" }
        else { note = row.note ?? "" }
        if !note.isEmpty { parts.append(note) }
        return parts.joined(separator: "\u{3000}")
    }

    private var emptyBox: some View {
        VStack(spacing: 12) {
            Text("在线源这次没有给出这位歌手的东西。")
                .font(.system(size: 14))
                .foregroundStyle(TF.ink2)
            Button {
                retry()
            } label: {
                Text("再读一次")
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(TF.ink)
                    .padding(.horizontal, 18)
                    .frame(height: 40)
                    .tfGlass(corner: 20, stroke: 0.18)
                    .contentShape(Capsule())
            }
            .buttonStyle(.plain)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 30)
    }

    // MARK: 播放

    private func play(_ row: ORow) {
        let list = playable
        guard !list.isEmpty else { return }
        let idx = list.firstIndex(where: { $0.key == row.key }) ?? 0
        player.play(list.map { PlayItem.online($0.candidate) }, startAt: idx)
    }

    private func playFromTop() {
        let list = playable
        guard !list.isEmpty else { return }
        player.play(list.map { PlayItem.online($0.candidate) }, startAt: 0)
    }

    // MARK: 音源切换

    private func selectSource(_ src: String) {
        only = src
        // 换了音源，按名字搜出来的那些也是那一家的：留着就成了两家的混排。
        extra = []
        extraPage = 0
        extraMore = false
        extraTried = false
    }

    // MARK: 派生刷新

    private func refreshDerived() {
        albums = buildAlbums()
        orderedSongs = sortSongs(scoped)
    }

    private func sortSongs(_ list: [ORow]) -> [ORow] {
        switch songOrder {
        case .hot:
            return list
        case .random:
            return tfDraw(list, seed: songSeed)
        case .old:
            guard list.contains(where: { ($0.year ?? 0) > 0 }) else { return list }
            return list.sorted { a, b in byYear(a, b, newest: false) }
        case .new:
            guard list.contains(where: { ($0.year ?? 0) > 0 }) else { return list }
            return list.sorted { a, b in byYear(a, b, newest: true) }
        case .pinyin:
            return list.sorted { TFPinyin.less($0.title, $1.title) }
        case .reverse:
            return list.sorted { TFPinyin.less($1.title, $0.title) }
        }
    }

    private func byYear(_ a: ORow, _ b: ORow, newest: Bool) -> Bool {
        let x = (a.year ?? 0) > 0 ? (a.year ?? 0) : 0
        let y = (b.year ?? 0) > 0 ? (b.year ?? 0) : 0
        if x == 0 || y == 0 {
            if (x == 0) != (y == 0) { return y == 0 }
            return TFPinyin.less(a.title, b.title)
        }
        if x == y { return TFPinyin.less(a.title, b.title) }
        return newest ? x > y : x < y
    }

    private func gatheredMap() -> [String: OGathered] {
        var map: [String: OGathered] = [:]
        let base = pick.isEmpty ? seed : seed.filter { $0.source == pick }
        for r in base {
            guard let al = r.album, !al.isEmpty else { continue }
            // 歌的署名里得真有这位歌手：搜「宣美」会把别人的翻唱也带出来。
            guard odHolds(r.artist, name) else { continue }
            let k = odAlbumKey(al, r.artist)
            if var had = map[k] {
                had.tracks += 1
                if had.cover.isEmpty, let c = r.cover, !c.isEmpty { had.cover = c }
                if had.albumId == nil { had.albumId = r.albumId }
                map[k] = had
            } else {
                map[k] = OGathered(
                    name: al,
                    artist: r.artist,
                    cover: r.cover ?? "",
                    tracks: 1,
                    albumId: r.albumId,
                    source: r.source,
                    origin: r.origin
                )
            }
        }
        return map
    }

    private func factFor(source: String, name: String, artist: String) -> OFact? {
        let k = odFactKey(source, name, artist)
        if let f = facts[k] { return f }
        return OnlineFactStore.shared.cached(k)
    }

    private func buildAlbums() -> [OTile] {
        let gathered = gatheredMap()
        var map: [String: OTile] = [:]
        var order: [String] = []

        for x in wallItems {
            let ar = x.artist ?? ""
            let k = pick.isEmpty ? odAlbumKey(x.name, ar) : "\(x.source)\u{0}\(x.origin ?? "")\u{0}\(odAlbumKey(x.name, ar))"
            let got = gathered[odAlbumKey(x.name, ar)]
            let f = factFor(source: x.source, name: x.name, artist: ar)
            let cover = !(got?.cover ?? "").isEmpty ? (got?.cover ?? "") : (!(f?.cover ?? "").isEmpty ? (f?.cover ?? "") : (x.cover ?? ""))
            let tile = OTile(
                key: k,
                name: x.name,
                artist: ar,
                cover: cover,
                tracks: got?.tracks ?? 0,
                songs: (x.songs ?? 0) > 0 ? x.songs : f?.songs,
                year: odYear(x.releasedMs) ?? f?.year,
                released: odPrecise(x.releasedMs) ?? f?.released,
                source: x.source,
                albumId: x.id,
                origin: x.origin
            )
            if map[k] == nil { order.append(k) }
            map[k] = tile
        }

        // 搜到了、平台的名单里却没有的专辑（网易云除外：官方名单就是全的）。
        for (key, g) in gathered where g.source != "netease" {
            let k = pick.isEmpty ? key : "\(g.source)\u{0}\(g.origin ?? "")\u{0}\(key)"
            if map[k] != nil { continue }
            let f = factFor(source: g.source, name: g.name, artist: g.artist)
            map[k] = OTile(
                key: k,
                name: g.name,
                artist: g.artist,
                cover: g.cover.isEmpty ? (f?.cover ?? "") : g.cover,
                tracks: g.tracks,
                songs: f?.songs,
                year: f?.year,
                released: f?.released,
                source: g.source,
                albumId: g.albumId,
                origin: g.origin
            )
            order.append(k)
        }

        // 同一音源里写法不同的同一张并回一张；缺的字段互相补。
        var merged: [OTile] = []
        for k in order {
            guard let t = map[k] else { continue }
            if let idx = merged.firstIndex(where: { x in
                x.source == t.source && (x.origin ?? "") == (t.origin ?? "")
                    && odSameAlbumCopies(x.name, t.name, x.year, t.year)
            }) {
                var twin = merged[idx]
                if !odHolds(twin.artist, name) && odHolds(t.artist, name) {
                    twin.artist = t.artist
                    if let aid = t.albumId { twin.albumId = aid }
                }
                if twin.cover.isEmpty && !t.cover.isEmpty { twin.cover = t.cover }
                if twin.tracks == 0 && t.tracks > 0 { twin.tracks = t.tracks }
                if twin.songs == nil && t.songs != nil { twin.songs = t.songs }
                if twin.year == nil && t.year != nil { twin.year = t.year }
                if twin.released == nil && t.released != nil { twin.released = t.released }
                if twin.albumId == nil && t.albumId != nil { twin.albumId = t.albumId }
                merged[idx] = twin
            } else {
                merged.append(t)
            }
        }
        return sortTiles(merged)
    }

    private func sortTiles(_ list: [OTile]) -> [OTile] {
        func when(_ t: OTile) -> Int64 {
            if let r = t.released, r > 0 { return r }
            if let y = t.year, y > 0 {
                var comps = DateComponents()
                comps.year = y
                comps.month = 1
                comps.day = 1
                var cal = Calendar(identifier: .gregorian)
                cal.timeZone = TimeZone(identifier: "UTC") ?? .current
                let ms = (cal.date(from: comps)?.timeIntervalSince1970 ?? 0) * 1000
                return Int64(ms)
            }
            return 0
        }
        switch albumOrder {
        case .old, .new:
            let hasYear = list.contains { when($0) > 0 }
            guard hasYear else { return list }
            return list.sorted { a, b in
                let x = when(a)
                let y = when(b)
                if x == 0 || y == 0 {
                    if (x == 0) != (y == 0) { return y == 0 }
                    return TFPinyin.less(a.name, b.name)
                }
                if x == y { return TFPinyin.less(a.name, b.name) }
                return albumOrder == .old ? x < y : x > y
            }
        case .name:
            return list.sorted { TFPinyin.less($0.name, $1.name) }
        case .reverse:
            return list.sorted { TFPinyin.less($1.name, $0.name) }
        }
    }

    // MARK: 数据：歌 / 简介

    private func loadBio() async {
        if bioLoaded { return }
        let text = try? await APIClient.shared.artistBio(name: name)
        if Task.isCancelled { return }
        bio = text
        bioLoaded = true
    }

    private func loadSongs() async {
        page = 0
        more = true
        busy = true
        paging = false
        errorText = nil
        rows = []
        seed = []
        var p = 0
        var hasMore = true
        do {
            while p < 2 && hasMore {
                let r = try await APIClient.shared.searchOnline(name, page: p + 1)
                if Task.isCancelled { return }
                p += 1
                hasMore = r.more == true
                let seen = Set(rows.map(\.key))
                let add = r.songList.filter { !seen.contains($0.key ?? "\($0.source):\($0.id)") }
                if add.isEmpty {
                    hasMore = false
                    break
                }
                let mapped = add.map { ORow(candidate: $0) }
                rows.append(contentsOf: mapped)
                if p == 1 { seed = mapped }
            }
            more = hasMore
        } catch {
            if Task.isCancelled { return }
            errorText = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
        }
        page = p
        busy = false
    }

    private func loadMoreSongs() async {
        guard more, !paging, !busy else { return }
        paging = true
        defer { paging = false }
        do {
            let r = try await APIClient.shared.searchOnline(name, page: page + 1)
            page += 1
            more = r.more == true
            let seen = Set(rows.map(\.key))
            let add = r.songList
                .filter { !seen.contains($0.key ?? "\($0.source):\($0.id)") }
                .map { ORow(candidate: $0) }
            if add.isEmpty { more = false }
            rows.append(contentsOf: add)
        } catch {
            errorText = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
        }
    }

    // MARK: 数据：专辑墙

    private func loadWalls() async {
        let wants = wantsSources
        if wants.isEmpty {
            wallDone = true
            return
        }
        let missing = wants.filter { walls[$0] == nil }
        if missing.isEmpty {
            wallDone = true
            await autoExtraIfNeeded()
            return
        }
        let lowName = odLow(name)
        for s in missing {
            if Task.isCancelled { return }
            do {
                // 只问这一家：名字搜索会把两家的条目并成一条，拿到的是先答的那家。
                let found = try await APIClient.shared.onlineShelves(kind: "artist", query: name, page: 1, source: s)
                if Task.isCancelled { return }
                let hit = found.items.first { odLow($0.name) == lowName }
                    ?? found.items.first { odHolds($0.name, name) }
                guard let hit else { continue }

                // 一份名单连着拉几页（最多 8 页），真没拉完的交给「加载更多」。
                var items: [OnlineShelf] = []
                var pg = 0
                var hasMore = true
                var total = 0
                var songsCount = 0
                var i = 0
                while i < 8 && hasMore {
                    if Task.isCancelled { return }
                    let pageRes = try await APIClient.shared.onlineArtistAlbums(source: hit.source, id: hit.id, page: pg + 1)
                    items.append(contentsOf: pageRes.items.filter { x in !items.contains(where: { $0.id == x.id }) })
                    if let t = pageRes.total, t > 0 { total = t }
                    if let sc = pageRes.songs, sc > 0 { songsCount = sc }
                    hasMore = (pageRes.more == true) && !pageRes.items.isEmpty
                    pg += 1
                    i += 1
                }
                walls[hit.source] = OWall(
                    shelf: hit,
                    items: items,
                    total: total,
                    songs: songsCount,
                    more: hasMore,
                    page: pg
                )
            } catch {
                // 平台不给歌手页：这一家的专辑墙退回从歌里归堆
            }
        }
        if Task.isCancelled { return }
        wallDone = true
        await autoExtraIfNeeded()
        await loadFacts()
    }

    /// 平台名单这条路走到头墙还空着：按名字搜一轮专辑自己补上，别让墙空着等人点「加载更多」。
    private func autoExtraIfNeeded() async {
        guard wallDone, !extraTried, !extraBusy, !wallList, !name.isEmpty else { return }
        guard !wantsSources.isEmpty else { return }
        await loadMoreExtra()
    }

    private func loadMoreExtra() async {
        if extraBusy { return }
        extraBusy = true
        let one = !pick.isEmpty ? pick : (sources.count == 1 ? sources[0] : "")
        do {
            let p = try await APIClient.shared.onlineShelves(
                kind: "album",
                query: name,
                page: extraPage + 1,
                source: one.isEmpty ? nil : one
            )
            if Task.isCancelled {
                extraBusy = false
                return
            }
            // 只留署了这位歌手的：不署名的整批不进（会把别人的合辑放进来）。
            let keep = p.items.filter { x in
                guard let ar = x.artist, !ar.isEmpty else { return false }
                return odHolds(ar, name)
            }
            extra.append(contentsOf: keep)
            extraPage += 1
            extraMore = !keep.isEmpty && p.more == true
        } catch {
            extraMore = false
        }
        extraTried = true
        extraBusy = false
        await loadFacts()
    }

    private func loadMoreWall() async {
        if wallBusy { return }
        let grown = shownWalls.filter { $0.value.more }
        if grown.isEmpty { return }
        wallBusy = true
        for (s, w) in grown {
            do {
                let p = try await APIClient.shared.onlineArtistAlbums(source: w.shelf.source, id: w.shelf.id, page: w.page + 1)
                if Task.isCancelled {
                    wallBusy = false
                    return
                }
                var next = w
                let existing = Set(next.items.map(\.id))
                next.items.append(contentsOf: p.items.filter { !existing.contains($0.id) })
                if let t = p.total, t > 0 { next.total = t }
                if let sc = p.songs, sc > 0 { next.songs = sc }
                next.more = p.more == true
                next.page = w.page + 1
                walls[s] = next
            } catch {
                // keep what is on screen
            }
        }
        wallBusy = false
        await loadFacts()
    }

    // MARK: 数据：专辑自己的年份 / 封面

    private func factAsks() -> [(key: String, source: String, id: String)] {
        let gathered = gatheredMap()
        var out: [(key: String, source: String, id: String)] = []
        var seen = Set<String>()
        func add(_ source: String, _ id: String?, _ nm: String, _ ar: String, _ cover: String, _ ms: Int64?) {
            guard let id, !id.isEmpty else { return }
            // 封面有了、年份有了、日子也是真的，就别问了。
            if !cover.isEmpty, odYear(ms) != nil, odPrecise(ms) != nil { return }
            let k = odFactKey(source, nm, ar)
            if seen.contains(k) { return }
            if facts[k] != nil { return }
            seen.insert(k)
            out.append((k, source, id))
        }
        for x in wallItems {
            let ar = x.artist ?? ""
            let got = gathered[odAlbumKey(x.name, ar)]
            add(x.source, x.id, x.name, ar, got?.cover ?? "", x.releasedMs)
        }
        for (_, g) in gathered {
            guard let aid = g.albumId, !aid.isEmpty else { continue }
            if g.source == "netease" { continue }
            add(g.source, aid, g.name, g.artist, g.cover, nil)
        }
        return Array(out.prefix(60))
    }

    private func loadFacts() async {
        let want = factAsks().filter { !factAsked.contains($0.key) && OnlineFactStore.shared.cached($0.key) == nil }
        let list = Array(want.prefix(40))
        if list.isEmpty { return }
        for item in list { factAsked.insert(item.key) }
        var i = 0
        while i < list.count {
            if Task.isCancelled { return }
            let slice = Array(list[i..<min(i + 3, list.count)])
            await withTaskGroup(of: (String, OFact?).self) { group in
                for item in slice {
                    group.addTask {
                        let f = await OnlineFactStore.shared.fact(source: item.source, id: item.id, key: item.key)
                        return (item.key, f)
                    }
                }
                for await (k, f) in group {
                    if let f { facts[k] = f }
                }
            }
            i += 3
        }
    }

    private func retry() {
        rows = []
        seed = []
        walls = [:]
        extra = []
        extraPage = 0
        extraMore = false
        extraTried = false
        wallDone = false
        more = false
        page = 0
        errorText = nil
        busy = true
        albums = []
        orderedSongs = []
        retryTurn += 1
    }
}

/// `.sheet(item:)` / `tfPushItem` 要 `Identifiable`；`OnlineShelf` 的编号在不同平台会撞，包一层。
struct IdentifiedShelf: Identifiable {
    let value: OnlineShelf
    var id: String { value.identity }

    init(_ value: OnlineShelf) { self.value = value }
}
