import Foundation

// MARK: - 服务器配置

/// 一台 TrackFerry 服务端的连接信息。
///
/// `serverId` 是防串服用的：换了地址之后要核对它是不是同一台，
/// 不然「在外地址」和「在家地址」会互相写坏对方的缓存。
struct ServerConfig: Codable, Equatable {
    /// 例如 `http://192.168.23.250:18561`，不带尾斜杠。
    var baseURL: String
    /// 设备专属 Bearer Token。只在 `POST /auth` 返回一次，必须立刻存下来。
    var token: String?
    /// 服务端稳定唯一标识（UUID v4），来自 `ping` 或 `auth`。
    var serverId: String?
}

// MARK: - 错误

/// 服务端统一的错误体。`message` 已经是中文，可以直接给用户看。
struct APIErrorResponse: Decodable {
    let error: String
    let message: String
}

enum APIError: LocalizedError {
    /// 还没配置服务器地址。
    case notConfigured
    case badURL(String)
    case http(status: Int, code: String, message: String)
    /// 令牌失效（401），需要回登录页重新换令牌。
    case unauthorized
    case decoding(String)
    case transport(String)

    var errorDescription: String? {
        switch self {
        case .notConfigured:
            return "还没有设置服务器地址"
        case .badURL(let path):
            return "地址拼不出来：\(path)"
        case .http(_, _, let message):
            return message
        case .unauthorized:
            return "登录已失效，请重新登录"
        case .decoding(let detail):
            return "读不懂服务端返回的数据（\(detail)）"
        case .transport(let detail):
            return "连不上服务器（\(detail)）"
        }
    }
}

// MARK: - 探活与鉴权

/// `GET /api/client/v1/ping` —— 免登录。
struct PingResponse: Decodable {
    let serverId: String
    let name: String
    let version: String
    let protocolVersion: Int
    let minClientProtocol: Int?
    let time: String
    /// 服务端是否已添加家庭成员。为 true 时登录页要显示用户名框。
    let multiUser: Bool?
    /// 服务端能力位，例如 `{"users": true, "mv": true}`。
    let capabilities: [String: Bool]
}

struct ClientUser: Decodable, Hashable {
    let id: Int64
    let username: String?
    let name: String
    /// `admin` 或 `member`。
    let role: String
}

/// 全功能管理员是 `"*"`，纯听模式固定为空数组。
enum AlarmDevices: Decodable, Hashable {
    case all
    case some([String])

    init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        if let star = try? container.decode(String.self), star == "*" {
            self = .all
        } else {
            self = .some(try container.decode([String].self))
        }
    }
}

struct ClientCapabilities: Decodable, Hashable {
    let settings: Bool
    let alarmDevices: AlarmDevices
    /// `all` 或 `some`。
    let manageLists: String
}

struct PlaybackExperience: Decodable, Hashable {
    /// `switchable` 或 `local_only`。
    let policy: String
    /// `home_control` 或 `local_player`。
    let mode: String
    let canChangeMode: Bool
}

struct ClientMeResponse: Decodable {
    let user: ClientUser
    let can: ClientCapabilities
    let serverId: String?
    let experience: PlaybackExperience?
}

/// `POST /api/client/v1/auth` 的返回。`token` 只此一次，拿到就存。
struct AuthTokenResponse: Decodable {
    let token: String
    let device: ClientDevice
    let serverId: String
}

struct ClientDevice: Decodable, Hashable {
    let id: String
    let name: String
    /// `phone` / `desktop` / `tv`。
    let platform: String
    let osVersion: String?
    let appVersion: String?
    let pairedAt: String
    let lastSeenAt: String?
    /// `lan` / `wan` / 空。
    let lastLink: String?
}

// MARK: - 曲库

/// 曲库里的一个文件。对应契约里的 `ClientTrack`。
///
/// 歌单详情里的 `tracks[]` 是网页那套更胖的 `Track`（多 `path` / `root` / `tagged` 等），
/// 但必填字段完全一致，多出来的键解码时自动忽略，所以两边共用这一个模型。
struct Song: Codable, Identifiable, Hashable {
    let id: Int64
    let title: String
    let artist: String
    let album: String?
    let albumId: String?
    /// 毫秒。
    let durationMs: Int64
    let format: String?
    let sampleRate: Int?
    let bits: Int?
    let size: Int64?
    /// 音频内容版本：同一首歌换了文件会变，做缓存时拿它当 key。
    let mediaVersion: String?
    /// 封面 id，配合 `/cover/{id}` 用。
    let cover: String?
    let favorite: Bool?
    /// 入库时间，毫秒。
    let addedMs: Int64?
    let trackNo: Int?
    let discNo: Int?
    /// 文件标签里的发行年份；没有就是 nil。
    let year: Int?
    /// `files` / `feiniu` / `navidrome` / `jellyfin` / `emby`。
    let sourceKind: String?
    /// 剥掉宿主机前缀的相对目录路径，供离线搭文件夹树。
    let folderRel: String?
    /// 曲库搜索时「差一个字才搜到」的标记（`/api/library/search` 的 `near`），其余接口不带。
    var near: Bool? = nil
}

/// 专辑摘要。
struct Album: Codable, Identifiable, Hashable {
    let id: String
    let name: String
    let artist: String
    let cover: String?
    /// 这张专辑有几首。
    let tracks: Int
    let addedMs: Int64?
    /// 发行年份；标签里没有就是 nil。
    let year: Int?
}

/// 歌手摘要。合唱按人拆开。
struct Artist: Codable, Hashable {
    let name: String
    let cover: String?
    let tracks: Int
    let albums: Int?
}

/// 同步接口给的歌单摘要。注意字段名和 `/playlists` 的 `PlaylistInfo` 不一样。
struct Playlist: Codable, Identifiable, Hashable {
    let id: String
    let name: String
    let source: String?
    let count: Int
    let cover: String?
    let readOnly: Bool?
    let canManage: Bool?
}

/// `GET /api/client/v1/playlists`（和 `/api/library/playlists` 是同一套）给的歌单列表项。
struct PlaylistInfo: Codable, Identifiable, Hashable {
    /// 歌单的唯一编号，详情接口用它。
    let guid: String
    let name: String
    /// 开着不止一个服务器时，歌单在哪一个上。
    let from: String?
    let trackCount: Int
    let coverId: String?
    let local: Bool?
    /// `mirror`（同步来的）或 `chart`（榜单），这两种只能看。
    let kind: String?
    let readOnly: Bool?
    let source: String?
    let liked: Bool?
    let deletable: Bool?
    let canManage: Bool?
    let managers: [ListManager]?
    /// 同步来的歌单上次同步的时间，毫秒。
    let syncedMs: Int64?
    /// 上次同步没成功的理由。
    let syncError: String?
    /// 曲库里有几首；服务端知道时才给。
    let library: Int?

    var id: String { guid }
}

/// 歌单详情里的一个条目。
///
/// 详情有 `entries` 和 `tracks` 两个数组：`entries` 保留原顺序、重复、线上与暂不可播的条目，
/// `tracks` 只有曲库歌。**要按歌单原顺序播，必须用 `entries`。**
struct PlaylistEntry: Decodable, Hashable {
    let ref: String
    let title: String
    let artist: String
    let album: String?
    let durationMs: Int64?
    /// `library` / `online` / `missing`。
    let state: String
    /// 只有 `state == "library"` 时有。
    let track: Song?
    let cover: String?
    /// 线上歌的 key，播它要用 `online:<key>`。
    let key: String?
    let source: String?
    /// Subsonic 条目的来源分类标识。
    let origin: String?
    /// 它自己的平台放不了（QQ，或者关掉的那家），轮到它时按歌名到开着的音源上找。
    let byName: Bool?
    /// 刚试过放不了的原因；放的时候会自动跳过。
    let why: String?
    /// 哪些合集里有它。
    let locations: [PlaylistSource]?

    /// 这一行能不能直接点播放。
    var isPlayable: Bool { state == "library" || state == "online" }

    /// 右侧那格状态文字，跟 PWA 的 `stateWord` 一致。
    var stateWord: String {
        if why?.isEmpty == false { return "放不了" }
        switch state {
        case "library": return "曲库"
        case "online": return byName == true ? "按歌名找" : ""
        default: return "没找到"
        }
    }
}

/// `GET /api/library/playlists/{guid}` 的返回。
///
/// ⚠ 别和 `/api/client/v1/playlists/{id}` 混：后者把同一份数据包在 `list` 里，
/// 顶层没有 `name` / `local` 这些键，直接解会整批失败。
struct PlaylistDetail: Decodable {
    let name: String
    let coverId: String?
    let local: Bool?
    let from: String?
    let deletable: Bool?
    let tracks: [Song]
    let entries: [PlaylistEntry]
    let total: Int?
    let readOnly: Bool?
    let randomExcluded: Bool?
    let listening: PlaylistListening?
    let resume: PlaylistResume?
    let canManage: Bool?
    let managers: [ListManager]?
    let about: ListAbout?
    /// 批次 28：最近一次同步到本机的时间（毫秒）、上次同步失败的原因、是不是「我喜欢的音乐」。
    /// 老服务端没有这几个键，所以都是可选的。
    let syncedMs: Int64?
    let syncError: String?
    let liked: Bool?

    /// 详情里到底有几首。服务端没给就按条目数算。
    var count: Int { total ?? entries.count }

    /// 这一张是不是存在这台机器上、能在这儿改。
    var isLocal: Bool { local == true }
}

/// `GET /api/client/v1/library/sync` 的返回。
struct LibrarySyncResponse: Decodable {
    /// 本次响应覆盖到的版本号。下次同步把它当 `since` 传回去。
    let version: Int64
    /// 服务端当前最新版本号。
    let latestVersion: Int64
    /// true 表示这是全量同步（`since=0` 或版本号过旧）。
    let fullSync: Bool
    let hasMore: Bool
    /// 全量分页游标，下一页传进 `cursor`。
    let nextCursor: Int64
    let tracks: [Song]
    let deletedTrackIds: [Int64]
    /// **只在全量第一页、增量最后一页给出。**
    let albums: [Album]
    let artists: [Artist]
    /// `albums` / `artists` 的内容标记，下次同步用 `catalog` 参数带回。
    let catalogTag: String?
    let playlists: [Playlist]
    let deletedPlaylistIds: [String]
}

// MARK: - 歌词

/// 歌词接口的原始返回。`lyrics` 是没解析过的 LRC 文本。
struct LyricsPayload: Decodable {
    let lyrics: String
    /// 歌词比实际提前多少毫秒；解析时要用标签时间减去它。
    let offsetMs: Int?
    /// 歌词来源的展示名，例如「网易云」。
    let from: String?
    /// `builtin` / `online` / 空。
    let origin: String?
    let choice: String?
}

/// 一条歌词候选（服务端 `LyricCandidate`）。
struct LyricCandidate: Decodable, Identifiable, Hashable {
    let id: String
    /// `builtin` / `online`
    let origin: String
    let source: String
    let originPlatform: String?
    let sourceLabel: String
    let title: String?
    let artist: String?
    let album: String?
    let durationMs: Int64?
    /// `yrc` / `lrc` / `plain`
    let format: String
    let formatLabel: String
    let hasTranslation: Bool?
    let lineCount: Int
    let preview: String?
    let lyrics: String
    let selected: Bool?
}

/// `GET /api/client/v1/tracks/{id}/lyrics/candidates` 的返回。
struct LyricCandidatesResponse: Decodable {
    /// `builtin` / `online` / 空（没存过选择）
    let mode: String?
    let selected: String?
    let query: String?
    let candidates: [LyricCandidate]
}

/// 解析好的一行歌词。
struct LyricLine: Identifiable, Hashable {
    /// 行序号，用作 `Identifiable`。
    let id: Int
    /// 这一行开始的时刻，毫秒，已扣掉 `offset_ms`。
    let at: Int
    let text: String
}

enum LRCParser {
    /// `[mm:ss.xx]`，毫秒位 1~3 位都认；`[ti:]` `[ar:]` 这类非数字标签天然不匹配。
    private static let timeTag = try! NSRegularExpression(
        pattern: #"\[(\d{1,4}):([0-5]?\d)(?:[.:](\d{1,3}))?\]"#
    )

    /// 把 LRC 原文拆成按时间排好的行。
    ///
    /// - 一行挂多个时间标签就产出多条（同一句词在副歌里重复出现）；
    /// - 文本为空的时间行是「上一行到此为止」的结束标记，这里原样保留成空行，
    ///   播放器可以拿它当停顿；
    /// - `offsetMs` 是服务端的 `offset_ms`，语义是歌词提前多少，所以要减。
    static func parse(_ raw: String, offsetMs: Int = 0) -> [LyricLine] {
        var lines: [LyricLine] = []

        for rawLine in raw.split(separator: "\n", omittingEmptySubsequences: true) {
            let line = String(rawLine)
            let ns = line as NSString
            let whole = NSRange(location: 0, length: ns.length)
            let matches = timeTag.matches(in: line, range: whole)
            guard !matches.isEmpty else { continue }

            let text = timeTag
                .stringByReplacingMatches(in: line, range: whole, withTemplate: "")
                .trimmingCharacters(in: .whitespaces)

            for match in matches {
                let minutes = Int(ns.substring(with: match.range(at: 1))) ?? 0
                let seconds = Int(ns.substring(with: match.range(at: 2))) ?? 0
                var millis = 0
                if match.range(at: 3).location != NSNotFound {
                    // 「12」是 120 毫秒，「123」是 123 毫秒。
                    let digits = ns.substring(with: match.range(at: 3))
                    millis = Int(digits.padding(toLength: 3, withPad: "0", startingAt: 0)) ?? 0
                }
                let at = max(0, minutes * 60_000 + seconds * 1_000 + millis - offsetMs)
                lines.append(LyricLine(id: lines.count, at: at, text: text))
            }
        }

        let sorted = lines.sorted { $0.at < $1.at }
        return sorted.enumerated().map { item in
            LyricLine(id: item.offset, at: item.element.at, text: item.element.text)
        }
    }
}

/// 锁屏上显示的那一句歌词：同一时间戳的一组歌词（原文 + 翻译）里优先取带中文翻译的那一行；
/// 当前行是空行（「这句唱完了」的结束标记）时沿用上一句。
func tfLockLyric(in lines: [LyricLine], at index: Int?) -> String {
    guard let index, lines.indices.contains(index) else { return "" }
    var cursor = index
    while cursor >= 0 {
        let at = lines[cursor].at
        var start = cursor
        while start > 0 && lines[start - 1].at == at { start -= 1 }
        var end = cursor
        while end + 1 < lines.count && lines[end + 1].at == at { end += 1 }

        var segments: [String] = []
        for line in lines[start...end] {
            for part in line.text.split(whereSeparator: { $0 == "\n" || $0 == "\r" }) {
                let text = part.trimmingCharacters(in: .whitespaces)
                if !text.isEmpty { segments.append(text) }
            }
        }
        if !segments.isEmpty {
            if let chinese = segments.first(where: { tfLooksChinese($0) }) { return chinese }
            if let han = segments.first(where: { tfHasHan($0) }) { return han }
            return segments[0]
        }
        cursor = start - 1
    }
    return ""
}

/// 大封面下的小歌词：当前这一组最多两行（原文 + 译文），只有一种语言时一行。
func tfLockLyricRows(in lines: [LyricLine], at index: Int?) -> [String] {
    guard let index, lines.indices.contains(index) else { return [] }
    var cursor = index
    while cursor >= 0 {
        let at = lines[cursor].at
        var start = cursor
        while start > 0 && lines[start - 1].at == at { start -= 1 }
        var end = cursor
        while end + 1 < lines.count && lines[end + 1].at == at { end += 1 }

        var segments: [String] = []
        for line in lines[start...end] {
            for part in line.text.split(whereSeparator: { $0 == "\n" || $0 == "\r" }) {
                let text = part.trimmingCharacters(in: .whitespaces)
                if !text.isEmpty && !segments.contains(text) { segments.append(text) }
            }
        }
        if !segments.isEmpty {
            if segments.count >= 2 {
                let chinese = segments.filter { tfLooksChinese($0) }
                let other = segments.filter { !tfLooksChinese($0) }
                if let c = chinese.first, let o = other.first { return [o, c] }
                return Array(segments.prefix(2))
            }
            return segments
        }
        cursor = start - 1
    }
    return []
}

/// 下一句歌词（封面页单语歌补第二排用）：跳过空行，取下一组的第一行；没有下一句返回 nil。
func tfNextLyricRow(in lines: [LyricLine], after index: Int?) -> String? {
    guard let index, lines.indices.contains(index) else { return nil }
    var end = index
    let at = lines[index].at
    while end + 1 < lines.count && lines[end + 1].at == at { end += 1 }
    var cursor = end + 1
    while cursor < lines.count {
        let nextAt = lines[cursor].at
        var segEnd = cursor
        while segEnd + 1 < lines.count && lines[segEnd + 1].at == nextAt { segEnd += 1 }
        var segments: [String] = []
        for line in lines[cursor...segEnd] {
            for part in line.text.split(whereSeparator: { $0 == "\n" || $0 == "\r" }) {
                let text = part.trimmingCharacters(in: .whitespaces)
                if !text.isEmpty && !segments.contains(text) { segments.append(text) }
            }
        }
        if !segments.isEmpty { return segments[0] }
        cursor = segEnd + 1
    }
    return nil
}

/// 有没有汉字。
private func tfHasHan(_ text: String) -> Bool {
    text.unicodeScalars.contains { scalar in
        (scalar.value >= 0x4E00 && scalar.value <= 0x9FFF)
            || (scalar.value >= 0x3400 && scalar.value <= 0x4DBF)
    }
}

/// 像中文：有汉字，且没有韩文 / 日文假名（韩语、日语歌词配的中文翻译行）。
private func tfLooksChinese(_ text: String) -> Bool {
    var han = false
    for scalar in text.unicodeScalars {
        let v = scalar.value
        if (v >= 0x4E00 && v <= 0x9FFF) || (v >= 0x3400 && v <= 0x4DBF) {
            han = true
        } else if (v >= 0xAC00 && v <= 0xD7A3) || (v >= 0x3040 && v <= 0x30FF) {
            return false
        }
    }
    return han
}
