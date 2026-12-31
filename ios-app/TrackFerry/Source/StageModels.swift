import Foundation

// MARK: - 此刻页用的几个网页端模型

/// `GET /api/tech`：这首歌实际按什么规格在放。
///
/// 服务端 `techView`（`internal/api/tech.go`）把 `online.Tech` 摊平在顶层，
/// 所以这里也是摊平的；`format` 一定有，其余按需给。
struct SongTech: Decodable {
    let format: String?
    let kbps: Int?
    let sampleRate: Int?
    let bits: Int?
    /// `hires` / `lossless` / `high` / `standard` / 空。
    let tier: String?
    /// 「FLAC 24bit 96kHz」这样的整句。
    let label: String?
    /// 规格是从音频里读出来的（false 表示只知道格式）。
    let known: Bool?
    /// 这一份是转码件时，原件是什么规格。
    let from: String?
    /// 曲库歌放在哪：`folder` / `feiniu` / `server`。
    let origin: String?
    let originName: String?
    let brand: String?
    /// 线上歌的上游分类标识。
    let upstream: String?
    /// 线上歌实际从哪个音源放的（要的那家关着、换了别家代放时才写）。
    let source: String?

    /// 无损档：胶囊底色要更亮一点。
    var isLossless: Bool { tier == "hires" || tier == "lossless" }

    /// 胶囊里那半句音质文字。
    var shortText: String {
        let base = label?.isEmpty == false ? label! : (format?.uppercased() ?? "")
        if let from, !from.isEmpty, !base.isEmpty {
            return "转码 \(base) · 原 \(from)"
        }
        return base
    }
}

/// `GET /api/library/tracks/{id}/favorite` 与 `GET /api/library/online/favorite`。
struct FavoriteState: Decodable {
    let favorite: Bool?
    /// 收藏在哪些位置（服务端给的是位置标识）。
    let locations: [String]?
}

/// `PUT .../favorite` 的返回。
struct FavoriteWrite: Decodable {
    let favorite: Bool?
    let changed: Bool?
}

/// 一条评论。服务端 `comments.Item`。
struct CommentItem: Decodable, Identifiable, Hashable {
    let id: Int64
    let user: String
    let text: String
    let likes: Int64?
    /// 发布时间，毫秒。
    let at: Int64?
}

/// `GET /api/comments` 的一页。服务端 `comments.Page` 外面再包一层 `on`。
struct CommentsPage: Decodable {
    /// 服务端把热评关掉了。
    let on: Bool?
    let matched: String?
    let by: String?
    let song: String?
    let total: Int64?
    let items: [CommentItem]?
    let more: Bool?
    let next: Int?
}
