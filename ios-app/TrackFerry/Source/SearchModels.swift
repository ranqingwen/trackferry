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
