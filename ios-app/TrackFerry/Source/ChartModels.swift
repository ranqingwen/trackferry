import Foundation

// MARK: - 榜单

/// `GET /api/client/v1/charts`：支持的平台和每个平台有哪些榜。
struct ChartPlatform: Decodable, Identifiable, Hashable {
    let key: String
    let name: String
    let charts: [ChartBrief]
    /// 这个平台的歌能不能直接播。QQ 的要在别处找。
    let plays: Bool

    var id: String { key }
}

/// 总览里的一张榜（只有名字，没有歌）。
struct ChartBrief: Decodable, Identifiable, Hashable {
    let platform: String
    let key: String
    let title: String

    var id: String { platform + ":" + key }
}

struct ChartsOverview: Decodable {
    let platforms: [ChartPlatform]
}

/// 一张榜里的歌各占多少。
struct ChartSummary: Decodable, Hashable {
    let total: Int
    let library: Int
    let online: Int
    let missing: Int
    /// 线上歌里「只知道歌名」的那些。
    let byName: Int?
}

/// `GET /charts/{platform}` 里的一项：榜单本身 + 曲库命中摘要。
///
/// 服务端把 `lists.List` 内嵌进来，JSON 里字段是摊平的，所以这里也摊平写。
struct ChartView: Decodable, Identifiable, Hashable {
    let key: String
    let title: String
    let summary: ChartSummary
    let error: String?

    // 内嵌的 lists.List
    let guid: String?
    let name: String?
    let coverId: String?
    let trackCount: Int?
    let kind: String?
    let source: String?
    let syncedMs: Int64?
    let library: Int?

    var id: String { key }
    var displayName: String { name ?? title }
}

/// 榜单明细里的一首。
struct ChartEntry: Decodable, Identifiable, Hashable {
    let title: String
    let artist: String
    let album: String?
    let durationMs: Int64?
    /// `library` / `online` / `missing`。
    let state: String
    /// 只有 `state == "library"` 时有。
    let track: ChartTrack?
    let cover: String?
    /// 线上歌的 key，播它要用 `online:<key>`。
    let key: String?
    let source: String?
    let origin: String?
    let byName: Bool?

    var id: String {
        [key ?? "", source ?? "", title, artist, String(durationMs ?? 0)].joined(separator: "|")
    }

    /// 能不能播：曲库里有，或者线上能取到 key。
    var isPlayable: Bool {
        (state == "library" && track != nil) || (state == "online" && key != nil)
    }

    var onlineCandidate: OnlineCandidate? {
        guard state == "online", let key else { return nil }
        return OnlineCandidate(
            source: source ?? "",
            key: key,
            title: title,
            artist: artist,
            durationMs: durationMs,
            album: album,
            albumId: nil,
            cover: cover
        )
    }
}

/// 榜单里那首歌在曲库中的样子。
struct ChartTrack: Decodable, Hashable {
    let online: String?
    let id: Int64
    let title: String
    let artist: String
    let album: String?
    let albumId: String?
    let durationMs: Int64
    let cover: String?
    let source: String?
    let origin: String?
    let byName: Bool?
}

/// `GET /charts/{platform}/{key}`：一张榜的名次明细。
struct ChartDetail: Decodable {
    let name: String
    let syncedMs: Int64?
    let entries: [ChartEntry]
    let summary: ChartSummary
    let about: ListAbout?
}

/// 列表标题下那句话，点「怎么来的」展开的细节。
struct ListAbout: Decodable, Hashable {
    let summary: String
    let points: [String]?
}

// MARK: - 换算

extension Song {
    /// 榜单里曲库命中的那首，换成播放器和列表都认的 `Song`。
    init(chartTrack track: ChartTrack) {
        self.init(
            id: track.id,
            title: track.title,
            artist: track.artist,
            album: track.album,
            albumId: track.albumId,
            durationMs: track.durationMs,
            format: nil,
            sampleRate: nil,
            bits: nil,
            size: nil,
            mediaVersion: nil,
            cover: track.cover,
            favorite: nil,
            addedMs: nil,
            trackNo: nil,
            discNo: nil,
            year: nil,
            sourceKind: nil,
            folderRel: nil
        )
    }

    /// 线上音源的一条结果。`id` 是我们按 key 算出来的稳定负数，
    /// 只为了在队列里能唯一认出一首，真实身份是 `online:<key>`。
    init(online candidate: OnlineCandidate, id: Int64) {
        self.init(
            id: id,
            title: candidate.title,
            artist: candidate.artist,
            album: candidate.album,
            albumId: candidate.albumId,
            durationMs: candidate.durationMs ?? 0,
            format: nil,
            sampleRate: nil,
            bits: nil,
            size: nil,
            mediaVersion: nil,
            cover: candidate.cover,
            favorite: nil,
            addedMs: nil,
            trackNo: nil,
            discNo: nil,
            year: nil,
            sourceKind: candidate.source,
            folderRel: nil
        )
    }
}

extension OnlineCandidate {
    /// 榜单、播放会话这些地方给出的线上条目，凑成和搜索结果一样的形状。
    init(source: String, key: String?, title: String, artist: String,
         durationMs: Int64?, album: String?, albumId: String?, cover: String?) {
        self.init(
            source: source,
            origin: nil,
            key: key,
            title: title,
            also: nil,
            artist: artist,
            durationMs: durationMs,
            restricted: nil,
            note: nil,
            dead: nil,
            why: nil,
            album: album,
            albumId: albumId,
            cover: cover
        )
    }

    /// 播不了的那些（没 key、会员专享、刚才放不出来），给用户一句实话。
    var unavailableNote: String? {
        if let dead, !dead.isEmpty { return dead }
        if restricted == true { return note ?? "会员专享" }
        if key == nil { return "这条没有可播的地址" }
        return nil
    }
}

// MARK: - 存成歌单与转存

/// `POST /api/charts/{platform}/{key}/save` 的返回。
struct ChartSaveResult: Decodable {
    let added: Int?
    let list: SavedList?
}

struct SavedList: Decodable {
    let guid: String?
    let name: String?
}

/// `GET /api/acquire` 的返回（只关心能不能转存）。
struct AcquireOverview: Decodable {
    let status: AcquireStatus?
}

struct AcquireStatus: Decodable {
    let ready: Bool?
}

/// 送去转存的一条线上歌。
struct AcquireSong: Encodable {
    let key: String
    let title: String
    let artist: String
    let album: String?
}

struct AcquireResult: Decodable {
    let tasks: [AcquireTask]?
}

struct AcquireTask: Decodable {
    let status: String?
}
