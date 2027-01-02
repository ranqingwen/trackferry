import Foundation

/// `GET /api/client/v1/search` 的返回。
///
/// 字段都是可选的：`scope` 决定服务端填哪几项（曲库 / 线上 / 全部）。
struct SearchResponse: Decodable {
    let tracks: [Song]?
    let artists: [Artist]?
    let albums: [Album]?
    let online: [OnlineCandidate]?
}

enum SearchScope: String {
    case library
    case online
    case all
}

/// 歌手在搜索结果里按名字去重，名字就是它的编号。
extension Artist: Identifiable {
    var id: String { name }
}

/// 线上音源的一条搜索结果。
///
/// 播它要拿 `online:<key>` 去 `/stream/{ref}`，线上播放接好之前先只展示。
struct OnlineCandidate: Decodable, Identifiable, Hashable {
    let source: String
    let origin: String?
    let key: String?
    let title: String
    let also: String?
    let artist: String
    let durationMs: Int64?
    let restricted: Bool?
    let note: String?
    let dead: String?
    let why: String?
    let album: String?
    let albumId: String?
    let cover: String?

    var id: String { [key ?? "", source, title, artist].joined(separator: "|") }
}

// MARK: - 线上书架（专辑 / 歌手）

/// 平台上的一张专辑或一位歌手（服务端 `online.Shelf`）。
struct OnlineShelf: Decodable, Hashable {
    /// `album` / `artist`
    let kind: String
    let id: String
    let source: String
    let origin: String?
    let name: String
    let artist: String?
    let cover: String?
    /// 平台自己数出来的歌数。
    let songs: Int?
    /// 歌手的专辑数。
    let albums: Int?
    let releasedMs: Int64?
    /// 专辑 / EP / Single
    let albumType: String?
    /// 录音室专辑 / 现场专辑 / 合辑 …
    let subType: String?

    /// 不同平台可能撞编号，所以带上音源。
    var identity: String { "\(source):\(id)" }

    var subtitle: String {
        var parts: [String] = []
        if let artist, !artist.isEmpty { parts.append(artist) }
        if let subType, !subType.isEmpty { parts.append(subType) }
        else if let albumType, !albumType.isEmpty { parts.append(albumType) }
        if let songs, songs > 0 { parts.append("\(songs) 首") }
        return parts.joined(separator: " · ")
    }
}

/// 一页书架。
struct ShelfPage: Decodable {
    let items: [OnlineShelf]
    let total: Int?
    let songs: Int?
    let more: Bool?
    let page: Int?
}

/// 平台上已经读出来的一首歌（服务端 `online.Saved`）。
struct OnlineSaved: Decodable, Hashable {
    let source: String
    let origin: String?
    let id: String
    let ref: String?
    let title: String
    let artist: String
    let durationMs: Int64?
    let listedMs: Int64?
    let track: Int?
    let year: Int?
    let album: String?
    let cover: String?
    let lyric: String?
    let format: String?

    var key: String { "\(source):\(id)" }
}

struct OnlineAlbumResponse: Decodable {
    let album: OnlineShelf
    let songs: [OnlineSaved]
}

extension OnlineCandidate {
    /// 把专辑里读出来的歌变成能直接播的线上候选。
    init(saved: OnlineSaved) {
        self.init(
            source: saved.source,
            origin: saved.origin,
            key: saved.key,
            title: saved.title,
            also: nil,
            artist: saved.artist,
            durationMs: saved.listedMs ?? saved.durationMs,
            restricted: nil,
            note: nil,
            dead: nil,
            why: nil,
            album: saved.album,
            albumId: nil,
            cover: saved.cover
        )
    }
}

// MARK: - 网页端搜索接口（和 PWA 搜索页同一套）

/// `GET /api/library/online` 里一家音源这次答得怎么样（服务端 `online.Outcome`）。
struct OnlineOutcome: Decodable, Hashable {
    let source: String
    let state: String?
    let detail: String?
    /// 没答上来：报错（error）或没开（open）。
    var down: Bool { state == "error" || state == "open" }
}

/// `GET /api/library/search`：曲库命中，歌带 `near`（差一个字才搜到的）。
struct LibrarySearchResult: Decodable {
    let tracks: [Song]?
    let artists: [Artist]?
    let albums: [Album]?
}

/// `GET /api/library/online?q=&page=` 一页（PWA 的 `OnlineFound`）。
struct OnlineSearchPage: Decodable {
    var songs: [OnlineCandidate]?
    var sources: [OnlineOutcome]?
    var page: Int?
    var more: Bool?

    var songList: [OnlineCandidate] { songs ?? [] }
    var downList: [OnlineOutcome] { (sources ?? []).filter(\.down) }
}

// MARK: - 搜索用的小工具（逐条对齐 PWA web/src/copy.ts / pages/OnlineDetail.tsx / pages/Search.tsx）

/// 小写 + 去掉所有空白（PWA 的 `low`）。
func tfSearchLow(_ s: String) -> String {
    s.lowercased().replacingOccurrences(of: "\\s+", with: "", options: .regularExpression)
}

/// 一个歌手字段里几位歌手的间隔（和服务端拆的一致）。
private let tfSingerBetween = try! NSRegularExpression(
    pattern: "\\s*[/&、,，;；|+×]\\s*|\\s+(?:feat\\.?|ft\\.?|vs\\.?)\\s+",
    options: [.caseInsensitive]
)
/// 占位词不算歌手：文件夹名、「未知歌手」、「下载」这些。
private let tfPlaceholderSinger = try! NSRegularExpression(
    pattern: "^(downloads?|unknown( artist)?|music|track\\s*\\d*|未知(歌手|艺术家|艺人)?|佚名|下载)$",
    options: [.caseInsensitive]
)

/// 一个歌手字段拆成每位歌手（PWA 的 `singers`）：`A;B`、`A feat. B` 都是 A 和 B，大小写去重。
func tfSearchPeople(_ name: String?) -> [String] {
    let raw = name ?? ""
    let ns = raw as NSString
    var out: [String] = []
    var start = 0
    for m in tfSingerBetween.matches(in: raw, range: NSRange(location: 0, length: ns.length)) {
        let piece = ns.substring(with: NSRange(location: start, length: m.range.location - start))
        tfAppendSinger(piece, to: &out)
        start = m.range.location + m.range.length
    }
    if start < ns.length {
        tfAppendSinger(ns.substring(from: start), to: &out)
    }
    return out
}

private func tfAppendSinger(_ piece: String, to out: inout [String]) {
    let n = piece.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !n.isEmpty else { return }
    let ns = n as NSString
    if tfPlaceholderSinger.firstMatch(in: n, range: NSRange(location: 0, length: ns.length)) != nil { return }
    if out.contains(where: { $0.lowercased() == n.lowercased() }) { return }
    out.append(n)
}

/// 歌名去掉括号 / 破折号后面的说明、标点和空格：「明天，你好-《加油吧实习生》插曲」和
/// 「明天你好 (Cover)」都是「明天你好」（PWA 的 `bare`）。
func tfSearchBare(_ t: String) -> String {
    let s = tfCutSuffix(tfCutSuffix(t, tfBareCutOpen), tfBareCutDash)
    let keep = CharacterSet.punctuationCharacters.union(.symbols)
    var view = String.UnicodeScalarView()
    view.append(contentsOf: tfSearchLow(s).unicodeScalars.filter { !keep.contains($0) })
    let stripped = String(view)
    return stripped.isEmpty ? tfSearchLow(t) : stripped
}

private let tfBareCutOpen = try! NSRegularExpression(pattern: "[\\[(（【《〈<].*$", options: [])
private let tfBareCutDash = try! NSRegularExpression(pattern: "\\s[-–—~～].*$|[-–—]\\s*[《(（].*$", options: [])

private func tfCutSuffix(_ s: String, _ re: NSRegularExpression) -> String {
    let ns = s as NSString
    guard let m = re.firstMatch(in: s, range: NSRange(location: 0, length: ns.length)) else { return s }
    return ns.substring(to: m.range.location)
}

/// 综艺现场 / 拼盘 / 精选 / 合辑 / 翻唱 / 原声带的特征词（PWA `NOT_OWN_ALBUM`）：
/// 命中的不是某位歌手本人的正规专辑，搜索页的专辑墙里不摆。
private let tfNotOwnAlbum = try! NSRegularExpression(
    pattern: "好声音|新歌声|蒙面唱将|蒙面歌王|歌手|天赐的声音|我们的歌|时光音乐会|披荆斩棘|乘风破浪|声生不息|中国好歌曲|中国梦之声|超级女声|快乐男声|声入人心|我想和你唱|明日之子|创造营|青春有你|合辑|合集|精选|拼盘|群星|various|演唱会|现场|live|翻唱|\\bcover\\b|串烧|dj版|冠军全记录|对唱|第\\d+期|原声带|影视原声|\\bost\\b|热门华语|金歌榜|排行榜|名人百集|宝丽金|珍藏版|主打歌|가요대축제|가요대전|가요대제전|가요무대",
    options: [.caseInsensitive]
)

/// 是不是拼盘 / 原声 / 翻唱 / 合集。
func tfSearchIsCompilation(name: String, type: String?, sub: String?) -> Bool {
    let text = [name, type ?? "", sub ?? ""].joined(separator: " ")
    return tfNotOwnAlbum.firstMatch(in: text, range: NSRange(location: 0, length: (text as NSString).length)) != nil
}

/// 搜索页的专辑该不该摆出来：拼盘 / 原声 / 翻唱 / 合集 / Cover 不要；
/// 艺人和搜的词对不上、名字只是把搜的词前后加了东西的也不要；名字正好是搜的词的留着。
func tfSearchAlbumFits(_ x: OnlineShelf, q: String) -> Bool {
    if tfSearchIsCompilation(name: x.name, type: x.albumType, sub: x.subType) { return false }
    let lead = tfSearchPeople(x.artist).first ?? ""
    let w = tfSearchLow(q)
    let related = lead.isEmpty || tfSearchLow(lead).contains(w) || w.contains(tfSearchLow(lead))
    return related || tfSearchLow(x.name) == w
}

/// 发行日：`2000 年 1 月 2 日`（按 UTC 算，和 PWA 的 `dayLabel` 一样）。
func tfSearchDayLabel(_ ms: Int64) -> String {
    var cal = Calendar(identifier: .gregorian)
    cal.timeZone = TimeZone(identifier: "UTC") ?? TimeZone.current
    let d = Date(timeIntervalSince1970: Double(ms) / 1000)
    let c = cal.dateComponents([.year, .month, .day], from: d)
    return "\(c.year ?? 0) 年 \(c.month ?? 0) 月 \(c.day ?? 0) 日"
}
