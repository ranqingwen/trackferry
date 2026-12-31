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
