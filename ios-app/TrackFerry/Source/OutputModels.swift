import Foundation

// MARK: - 输出设备

/// 一台远程输出：小爱音箱或电视/投屏。
///
/// 形状来自服务端 `clientOutputItem`（`internal/api/client_music.go`）。
struct OutputDevice: Decodable, Identifiable, Hashable {

    let id: String
    /// `speaker` | `tv`
    let type: String
    /// 音箱是硬件型号（L15A…），电视是 `tv` 或投放设备的种类（dlna / cast）。
    let kind: String?
    let name: String
    let online: Bool
    /// 音箱的接管方式：`off` / `observe` / `takeover`。
    let mode: String?
    let takeoverAllowed: Bool?
    let playing: Bool?
    let currentTitle: String?
    let currentArtist: String?

    var isSpeaker: Bool { type == "speaker" }
    var isTv: Bool { type == "tv" }

    /// 「在线 · L15A」那一行。
    var statusLine: String {
        var parts = [online ? "在线" : "离线"]
        if let kind, !kind.isEmpty, kind != "tv" { parts.append(kind.uppercased()) }
        return parts.joined(separator: " · ")
    }

    /// 「正在听 · 歌名 — 歌手」那一行；没在放就是 nil。
    var nowPlayingLine: String? {
        guard playing == true, let title = currentTitle, !title.isEmpty else { return nil }
        if let artist = currentArtist, !artist.isEmpty {
            return "正在听 · \(title) — \(artist)"
        }
        return "正在听 · \(title)"
    }
}

/// `GET /api/client/v1/outputs`
struct OutputsResponse: Decodable {
    let speakers: [OutputDevice]
    let tvs: [OutputDevice]
    let nowMs: Int64?

    var all: [OutputDevice] { speakers + tvs }
}

// MARK: - 电视快照与遥控

/// 队列里的一首：曲库歌带 `id`，线上歌带 `online` key。
///
/// 服务端 `tv.Ref`：两者互斥，`id` 为 0 表示线上歌。
struct TVRef: Codable, Hashable {
    var id: Int64?
    var online: String?
    var title: String?
    var artist: String?
}

/// 电视/投屏设备当前的播放状态。服务端 `tv.Playback`。
struct TVPlayback: Decodable {
    let revision: String
    let entry: String
    let current: TVRef?
    let index: Int
    let count: Int
    let positionMs: Int64
    let durationMs: Int64?
    let phase: String
    let mode: String?
    let seekable: Bool?
    let volume: Int?
    let atMs: Int64?
    let drift: Bool?
    let list: String?
    let playlistId: String?
    let sessionMs: Int64?
}

/// 快照里的队列行。服务端 `tvTrack`。
struct TVTrack: Decodable, Identifiable, Hashable {

    let trackId: Int64
    let online: String?
    let title: String
    let artist: String
    let album: String?
    let albumId: String?
    let durationMs: Int64?
    let cover: String?
    let source: String?
    let origin: String?
    let byName: Bool?

    /// 线上歌和曲库歌的 id 会撞（线上歌的 `id` 是 0），列表里用这个当稳定标识。
    var id: String { online.map { "online:\($0)" } ?? "track:\(trackId)" }

    enum CodingKeys: String, CodingKey {
        case trackId = "id"
        case online, title, artist, album, albumId, durationMs, cover, source, origin, byName
    }
}

/// `GET /api/client/v1/outputs/{id}/snapshot`
struct OutputSnapshot: Decodable {
    let playback: TVPlayback
    let items: [TVTrack]
    /// false：队列太长，`items` 只是正在放的那首附近的一段。
    let whole: Bool?
    let from: Int?
}

/// `POST /api/client/v1/outputs/{id}/commands` 的请求体。
///
/// 服务端 `tv.Command` + `wait_for_confirmation`。省略的字段不会发出去。
struct TVCommandBody: Encodable {
    var action: String
    var items: [TVRef]? = nil
    var index: Int? = nil
    var positionMs: Int64? = nil
    var mode: String? = nil
    var revision: String? = nil
    var entry: String? = nil
    var queueMode: String? = nil
    var volume: Int? = nil
    var drift: Bool? = nil
    var list: String? = nil
    var playlistId: String? = nil
    var sessionMs: Int64? = nil
    var waitForConfirmation: Bool? = nil
}

/// 命令的返回：等确认时是 `{confirmed: true}`，不等就是 `tv.Result`。
struct TVCommandResult: Decodable {
    let confirmed: Bool?
    let id: String?
    let state: String?
    let message: String?
}

// MARK: - 接力

/// `POST /api/client/v1/handoff`：把手机当前的队列和进度交给一台设备接着放。
struct HandoffRequest: Encodable {
    var targetType: String
    var targetId: String
    var waitForConfirmation: Bool
    var items: [TVRef]
    var index: Int
    var positionMs: Int64
    /// 只接一首时服务端会顺手补随机队列；单首队列默认打开。
    var drift: Bool? = nil
    var mode: String? = nil
    var list: String? = nil
    var playlistId: String? = nil
    var sessionMs: Int64? = nil
}

struct HandoffResult: Decodable {
    let confirmed: Bool?
    let runId: String?
    let took: String?
    let targetType: String?
    let targetId: String?
}

// MARK: - 传声

/// 能传声的音箱。服务端 `announceSpeaker`。
struct AnnounceSpeaker: Decodable, Identifiable, Hashable {
    let id: String
    let name: String
    let hardware: String?
    /// 正在放我们的歌，传完会接着放。
    let playing: Bool?
    /// 立体声组合里对外发言的那一台。
    let stereo: Bool?
}

/// `GET /api/client/v1/announce`
struct AnnounceTargets: Decodable {
    let speakers: [AnnounceSpeaker]
    let maxSeconds: Int?
    /// 非空说明现在传不了，原因就在里面。
    let unavailable: String?
}

/// 一台音箱上这次传声的进度。服务端 `announceTarget`。
struct AnnounceTargetState: Decodable, Identifiable {
    let deviceId: String
    let name: String
    /// `waiting` / `playing` / `done` / `failed` / `cancelled`
    let state: String
    let detail: String?
    /// 传完后原来的歌接着放了。
    let resumed: Bool?

    var id: String { deviceId }

    var stateText: String {
        switch state {
        case "waiting": return "排队中"
        case "playing": return "正在播"
        case "done": return "播完了"
        case "failed": return "没播出来"
        case "cancelled": return "已停下"
        default: return state
        }
    }
}

/// `POST /api/client/v1/announce` 与 `GET /api/client/v1/announce/{id}`
struct AnnounceJob: Decodable {
    let id: String
    let done: Bool
    let lengthMs: Int64?
    let targets: [AnnounceTargetState]
}

// MARK: - 怎么说

struct IntentExample: Decodable, Hashable {
    let say: String
    let then: String
    let kind: String?
}

/// `GET /api/intent`：识别器认得的所有说法。
struct IntentGuide: Decodable {
    let verbs: [String]
    let polite: [String]
    let tails: [String]
    let notMusic: [String]
    let customNotMusic: [String]?
    /// 播放控制词：`pause` / `resume` / `stop` / `next` / `previous` → 说法
    let controls: [String: [String]]
    let yes: [IntentExample]
    let no: [IntentExample]
}

/// `POST /api/intent`：一句话会被怎么理解，以及为什么。
struct IntentReading: Decodable {
    let kind: String
    let title: String?
    let artist: String?
    let control: String?
    let follow: Bool?
    let inOrder: Bool?
    let verb: String?
    let word: String?
    /// `song` / `artist` / `random` / `control` / `no_verb` / `not_music` / `empty` / `version` / `list` / `favorite`
    let why: String
}

/// `POST /api/route/try` 的路由结果。
struct RouteDecision: Decodable {
    let preview: Bool?
    /// `local` / `online` / `native`
    let decision: String?
    let reason: String?
    let source: String?
    let origin: String?
    let title: String?
    let artist: String?
    let trackId: Int64?
    let online: String?
    let cover: String?
    let list: String?
}

struct RouteTryResponse: Decodable {
    let route: RouteDecision
}

/// 来源的名字，和 PWA `route.ts` 的 `builtIn` 一致。
func tfSourceLabel(_ source: String?) -> String {
    guard let source else { return "曲库" }
    switch source {
    case "library": return "曲库"
    case "qq": return "QQ音乐"
    case "kuwo": return "酷我"
    case "kugou": return "酷狗"
    case "migu": return "咪咕"
    case "netease": return "网易云"
    case "xiaomi": return "小爱"
    case "link": return "外部音频"
    case "online": return "在线音源"
    default: return source.hasPrefix("subsonic-") ? "音乐服务器" : source
    }
}

// MARK: - 点歌记录（流转）

/// `GET /api/commands` 里的一条。
struct FlowCommand: Decodable, Identifiable {
    let id: Int
    let deviceId: String
    let deviceName: String?
    let query: String
    let answer: String?
    let seenMs: Int64
    let intentKind: String?
    let intentTitle: String?
    let intentArtist: String?
    let intentControl: String?
    let stage: String?
    let route: RouteDecision?
}

struct FlowCommandsResponse: Decodable {
    let commands: [FlowCommand]
}

// MARK: - 立体声组合

/// `GET /api/stereo`
struct StereoPair: Decodable, Identifiable {
    let id: String
    let name: String
    let leadDeviceId: String
    let peerDeviceId: String
    let playApi: String?
    let verified: Bool
    let leadName: String
    let peerName: String
    let leadHardware: String?
    let peerHardware: String?
    let leadMode: String?
    let peerMode: String?
    let leadOnline: Bool
    let peerOnline: Bool

    var stateText: String {
        if verified { return "已启用" }
        return leadOnline && peerOnline ? "待试听确认" : "有一台不在线"
    }
}

struct StereoPairsResponse: Decodable {
    let pairs: [StereoPair]
    let streamReady: Bool?
}

// MARK: - 电视配对与投放

/// `GET /api/tv/devices`
struct PairedTV: Decodable, Identifiable {
    let id: String
    let name: String
    let pairedAt: String?
}

struct PairedTVsResponse: Decodable {
    let devices: [PairedTV]
}

/// `GET /api/cast`
struct CastDevice: Decodable, Identifiable {
    let id: String
    let name: String
    let kind: String
    let model: String?
    let on: Bool
    let present: Bool
    let online: Bool
}

struct CastListing: Decodable {
    let devices: [CastDevice]
    let scanning: Bool?
    let lastMs: Int64?
    let error: String?
}

// MARK: - 音乐闹钟

/// `GET /api/alarms` 里的一条（服务端 `alarmView`）。
struct AlarmItem: Decodable, Identifiable {
    let id: Int64
    let name: String?
    let enabled: Bool
    let deviceId: String?
    let deviceName: String?
    let hour: Int
    let minute: Int
    /// `once` / `weekdays` / `cn_workday` / `cn_restday` / `cn_holiday`
    let repeatKind: String?
    /// bit0 = 周日 … bit6 = 周六
    let weekdaysMask: Int?
    let sourceLabel: String?
    let volume: Int?
    let lastStatus: String?
    let lastError: String?
    let canEdit: Bool?

    // 编辑闹钟要原样带回去的字段。
    /// `track` / `online` / `list` / `favorites` / `chart`
    let sourceKind: String?
    /// 一段 JSON 字符串，形状见 `AlarmSourceRef`。
    let sourceRef: String?
    let shuffle: Bool?
    /// `once` / `repeat_count` / `duration`
    let endMode: String?
    let endValue: Int?
    let restoreVolume: Bool?
    /// `interrupt` / `skip`
    let conflictMode: String?
    /// 拉取失败时回退到提示音。
    let fallbackTone: Bool?

    /// 接下来几次预计响铃的时间。
    let next: [AlarmNext]?
    /// 法定日历没拉到时的提醒。
    let calendarWarning: String?
    /// 正在响或贪睡中。
    let active: AlarmActive?

    var timeText: String { String(format: "%02d:%02d", hour, minute) }

    var repeatText: String {
        switch repeatKind {
        case "weekdays":
            let names = ["日", "一", "二", "三", "四", "五", "六"]
            let mask = weekdaysMask ?? 0
            let days = (0..<7).compactMap { bit -> String? in
                (mask & (1 << bit)) != 0 ? names[bit] : nil
            }
            return days.isEmpty ? "每周" : "周" + days.joined(separator: "、")
        case "cn_workday": return "工作日"
        case "cn_restday": return "休息日"
        case "cn_holiday": return "法定假日"
        default: return "只响一次"
        }
    }
}

struct AlarmsResponse: Decodable {
    let alarms: [AlarmItem]
}

/// 预计响铃的一次（服务端 `alarm.PreviewItem`）。
struct AlarmNext: Decodable, Hashable {
    let date: String
    let time: String
    let weekday: String
    let note: String?
}

/// 正在响 / 贪睡中的闹钟（服务端 `alarm.ActiveState`）。
struct AlarmActive: Decodable, Hashable {
    let alarmId: Int64?
    let deviceId: String?
    /// `ringing` / `snoozed`
    let status: String?
    let round: Int?
    let test: Bool?
    let currentLabel: String?
}

/// `POST /api/alarms/preview` 的返回。
struct AlarmPreviewResponse: Decodable {
    let items: [AlarmNext]
    let warning: String?
}

/// `POST /api/alarms/prepare` 的返回。
struct AlarmPrepareResult: Decodable {
    let ok: Bool?
    /// `library` / `cached` / `verified` / `ready`
    let state: String?
    let detail: String?
}

/// 闹钟音源引用（服务端 `alarm.SourceRef`）。落库时是 `source_ref` 里的一段 JSON。
struct AlarmSourceRef: Codable, Hashable {
    var trackId: Int64?
    var source: String?
    var key: String?
    var title: String?
    var artist: String?
    var listId: String?
    var platform: String?
    var chartKey: String?

    /// 编码成 `source_ref` 那段字符串。
    func encoded() -> String {
        let encoder = JSONEncoder()
        encoder.keyEncodingStrategy = .convertToSnakeCase
        guard let data = try? encoder.encode(self), let text = String(data: data, encoding: .utf8) else {
            return "{}"
        }
        return text
    }

    /// 从 `source_ref` 那段字符串解出来；解不动就是空的。
    static func decode(_ raw: String?) -> AlarmSourceRef {
        guard let raw, let data = raw.data(using: .utf8) else { return AlarmSourceRef() }
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        return (try? decoder.decode(AlarmSourceRef.self, from: data)) ?? AlarmSourceRef()
    }

    /// 展示用的名字。
    var label: String {
        let name = [title, artist].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " — ")
        return name.isEmpty ? "" : name
    }
}

/// 新建 / 修改闹钟时发给服务端的整份（服务端直接按 `store.Alarm` 读）。
struct AlarmWrite: Encodable {
    var name: String
    var enabled: Bool
    var deviceId: String
    var hour: Int
    var minute: Int
    var repeatKind: String
    var weekdaysMask: Int
    var sourceKind: String
    var sourceRef: String
    var sourceLabel: String
    var shuffle: Bool
    var endMode: String
    var endValue: Int
    /// 0 表示沿用音箱当前音量。
    var volume: Int
    var restoreVolume: Bool
    var conflictMode: String
    var fallbackTone: Bool
}

