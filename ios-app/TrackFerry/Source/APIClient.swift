import Foundation
import Security

// MARK: - 枚举

/// 音质档位。`original` 是原文件，其余三档服务端会转码。
enum StreamQuality: String, CaseIterable {
    case original
    case q320 = "320"
    case q192 = "192"
    case q128 = "128"
}

/// 转码目标。省略时保持原格式。
enum StreamCodec: String {
    case mp3
    case aac
}

/// 封面尺寸。
enum CoverSize: String {
    case small = "160"
    case medium = "600"
    case large = "1024"
}

/// 一次全量同步拼出来的完整镜像。
struct LibrarySnapshot {
    /// 这份镜像覆盖到的曲库版本号，下次增量同步当 `since` 用。
    var version: Int64
    var tracks: [Song]
    var albums: [Album]
    var artists: [Artist]
    var playlists: [Playlist]
}

// MARK: - 客户端

/// 不带字段的请求体（`{}`）。有些 POST 只需要路径，body 得是合法 JSON。
struct EmptyBody: Encodable {}

/// TrackFerry 原生客户端通道（`/api/client/v1`）的唯一出入口。
///
/// 鉴权方式是**设备专属 Bearer Token**：登录一次换一枚长期令牌，之后每个请求带
/// `Authorization: Bearer <token>`。令牌服务端只存哈希、也只在颁发时返回一次，
/// 所以拿到就写进钥匙串。
///
/// 播放流和封面走同一个鉴权，但 `AVPlayer` 不会自己带请求头 —— 用 `authHeaders`
/// 配 `AVURLAsset(url:options:["AVURLAssetHTTPHeaderFieldsKey": …])` 包一层。
final class APIClient {

    static let shared = APIClient()

    private enum Keys {
        static let baseURL = "trackferry.baseURL"
        static let serverId = "trackferry.serverId"
        static let token = "trackferry.token"
    }

    /// 原生客户端通道的固定前缀，挂在主端口 18561 上。
    private static let apiPrefix = "api/client/v1"

    private let session: URLSession
    private let decoder: JSONDecoder
    private let encoder: JSONEncoder

    /// 当前连接配置。改了之后所有方法都用新地址。
    private(set) var config: ServerConfig?

    /// 是否已经拿到令牌、可以调需要鉴权的接口。
    var isAuthenticated: Bool { config?.token?.isEmpty == false }

    private init() {
        let configuration = URLSessionConfiguration.default
        configuration.timeoutIntervalForRequest = 15
        configuration.waitsForConnectivity = true
        session = URLSession(configuration: configuration)

        decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        encoder = JSONEncoder()
        encoder.keyEncodingStrategy = .convertToSnakeCase

        // 启动时把上次存的地址和令牌捞回来。
        if let base = UserDefaults.standard.string(forKey: Keys.baseURL), !base.isEmpty {
            config = ServerConfig(
                baseURL: base,
                token: Keychain.read(Keys.token),
                serverId: UserDefaults.standard.string(forKey: Keys.serverId)
            )
        }
    }

    // MARK: 地址

    /// 把用户敲进来的东西理成一个 base：允许只填主机、允许带端口、允许已经粘了整条网址，
    /// 也允许漏掉协议 —— 局域网里没有证书是常态，一律补成 http。
    ///
    /// 与安卓端的 `Server.kt` 和旧套壳版 `Server.swift` 的 `normalize` 规则一致。
    static func normalizeBase(_ raw: String) -> String? {
        var text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return nil }
        if !text.lowercased().hasPrefix("http://") && !text.lowercased().hasPrefix("https://") {
            text = "http://" + text
        }
        guard let url = URL(string: text), let host = url.host, !host.isEmpty else { return nil }
        let port = url.port.map { ":\($0)" } ?? ""
        return "\(url.scheme ?? "http")://\(host)\(port)"
    }

    /// 换服务器地址。令牌先留着，等 `ping` 核对完 `server_id` 再决定要不要清。
    func setBaseURL(_ base: String) throws {
        guard let normalized = Self.normalizeBase(base) else { throw APIError.badURL(base) }
        config = ServerConfig(baseURL: normalized, token: config?.token, serverId: config?.serverId)
        UserDefaults.standard.set(normalized, forKey: Keys.baseURL)
    }

    // MARK: 探活与登录

    /// 免登录探活，顺带做防串服校验。**不用**带令牌。
    ///
    /// `multiUser` 为 true 时说明服务端有家庭成员，登录页要显示用户名框。
    func ping() async throws -> PingResponse {
        let response: PingResponse = try await send(request(try url("ping")), as: PingResponse.self)

        // 换了机器就把旧令牌和旧 server_id 作废，不然会把 A 机的令牌发给 B 机。
        if let known = config?.serverId, known != response.serverId {
            clearToken()
        }
        config?.serverId = response.serverId
        UserDefaults.standard.set(response.serverId, forKey: Keys.serverId)
        return response
    }

    /// 用用户名和密码换一枚设备专属令牌，并立刻落盘。
    ///
    /// - Parameter username: 只有管理员时可省略；有家庭成员后服务端会返回 400。
    @discardableResult
    func login(
        username: String? = nil,
        password: String,
        deviceName: String,
        osVersion: String? = nil,
        appVersion: String? = nil
    ) async throws -> AuthTokenResponse {

        struct Body: Encodable {
            let username: String?
            let password: String
            let deviceName: String
            let platform: String
            let osVersion: String?
            let appVersion: String?
        }

        let body = Body(
            username: username?.isEmpty == true ? nil : username,
            password: password,
            deviceName: deviceName,
            platform: "phone",
            osVersion: osVersion,
            appVersion: appVersion
        )
        var req = request(try url("auth"), method: "POST")
        req.httpBody = try encoder.encode(body)
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")

        let response: AuthTokenResponse = try await send(req, as: AuthTokenResponse.self, tokenExpiredOn401: false)

        guard var current = config else { throw APIError.notConfigured }
        current.token = response.token
        current.serverId = response.serverId
        config = current
        Keychain.save(response.token, for: Keys.token)
        UserDefaults.standard.set(response.serverId, forKey: Keys.serverId)
        return response
    }

    /// 当前设备所属的用户身份与权限。
    func me() async throws -> ClientMeResponse {
        try await send(request(try url("me")), as: ClientMeResponse.self)
    }

    /// 丢掉令牌。地址保留，下次要重新登录。
    func logout() {
        clearToken()
    }

    // MARK: 曲库

    /// 按曲库版本号增量或全量同步。
    ///
    /// - Parameters:
    ///   - since: 本机持有的版本号。传 0 会得到一次全量同步。
    ///   - cursor: 全量同步的分页游标，第一页传 0。
    func syncLibrary(since: Int64 = 0, limit: Int = 500, cursor: Int64 = 0) async throws -> LibrarySyncResponse {
        let endpoint = try url("library/sync", query: [
            URLQueryItem(name: "since", value: String(since)),
            URLQueryItem(name: "limit", value: String(min(max(limit, 1), 1000))),
            URLQueryItem(name: "cursor", value: String(cursor)),
        ])
        return try await send(request(endpoint), as: LibrarySyncResponse.self)
    }

    /// 把整座曲库拉全：翻完所有分页，拼成一份完整镜像。
    ///
    /// `albums` 和 `artists` 服务端只在**全量第一页**给出，所以只取第一页的，别累加。
    func fetchFullLibrary(limit: Int = 500) async throws -> LibrarySnapshot {
        var snapshot = LibrarySnapshot(version: 0, tracks: [], albums: [], artists: [], playlists: [])
        var cursor: Int64 = 0
        var isFirstPage = true

        while true {
            let page = try await syncLibrary(since: 0, limit: limit, cursor: cursor)
            snapshot.tracks += page.tracks
            snapshot.playlists += page.playlists
            snapshot.version = page.version

            if isFirstPage {
                snapshot.albums = page.albums
                snapshot.artists = page.artists
                isFirstPage = false
            }

            guard page.hasMore else { break }
            // 游标没往前走就是服务端不想让我们再翻了，停下来，别死循环。
            guard page.nextCursor > cursor else { break }
            cursor = page.nextCursor
        }
        return snapshot
    }

    // MARK: 歌单

    /// 歌单列表。字段形状是 `PlaylistInfo`（`guid` / `trackCount`），
    /// 和同步接口里的 `Playlist`（`id` / `count`）不是一套，别混。
    func playlists() async throws -> [PlaylistInfo] {
        struct Response: Decodable { let playlists: [PlaylistInfo] }
        let response: Response = try await send(request(try url("playlists")), as: Response.self)
        return response.playlists
    }

    /// 歌单详情。要按原顺序播就用返回的 `entries`，`tracks` 只有曲库歌。
    ///
    /// 走网页端的 `/api/library/playlists/{guid}`：它把歌单自己的字段摊在顶层，
    /// 和 `PlaylistDetail` 对得上。原生通道的 `/playlists/{id}` 把同一份数据包在 `list` 里。
    func playlist(id: String) async throws -> PlaylistDetail {
        try await webGet("library/playlists/\(encodePathComponent(id))")
    }

    /// 歌单列表（网页端那一套，多带 `linked` / `writable`）。
    func playlistsWeb() async throws -> PlaylistsResponse {
        try await webGet("library/playlists")
    }

    // MARK: 播放流与封面

    /// 曲目引用：曲库歌是 `track:42`，线上歌是 `online:<key>`。
    static func ref(for song: Song) -> String { "track:\(song.id)" }
    static func ref(online key: String) -> String { "online:\(key)" }

    /// 在线播放流的地址。带 `Range`、ETag 和转码支持。
    ///
    /// **这个地址不能直接喂给 `AVPlayer`**，得先包一层带上鉴权头：
    ///
    /// ```swift
    /// let asset = AVURLAsset(
    ///     url: try APIClient.shared.streamURL(ref: ref),
    ///     options: ["AVURLAssetHTTPHeaderFieldsKey": APIClient.shared.authHeaders]
    /// )
    /// player.replaceCurrentItem(with: AVPlayerItem(asset: asset))
    /// ```
    func streamURL(ref: String, quality: StreamQuality = .original, codec: StreamCodec? = nil) throws -> URL {
        var query = [URLQueryItem(name: "quality", value: quality.rawValue)]
        if let codec { query.append(URLQueryItem(name: "codec", value: codec.rawValue)) }
        return try url("stream/\(encodePathComponent(ref))", query: query)
    }

    /// 离线下载的地址。参数和播放流一样，响应多一个 `Content-Disposition`。
    func downloadURL(ref: String, quality: StreamQuality = .original, codec: StreamCodec? = nil) throws -> URL {
        var query = [URLQueryItem(name: "quality", value: quality.rawValue)]
        if let codec { query.append(URLQueryItem(name: "codec", value: codec.rawValue)) }
        return try url("download/\(encodePathComponent(ref))", query: query)
    }

    /// 封面地址。`id` 取自 `Song.cover` / `Album.cover` / `PlaylistInfo.coverId`。
    /// 拉图时同样要带 `authHeaders`。
    ///
    /// 平台（网易云歌单就是）常把封面给成一整条 http 地址；服务端不直接放行图床，
    /// 要先编成 `net-<base64url>` 让它代取 —— 和 PWA 的 `coverURL` 同一套规则。
    func coverURL(id: String, size: CoverSize = .medium) throws -> URL {
        try url("cover/\(encodePathComponent(Self.normalizedCoverID(id)))", query: [URLQueryItem(name: "size", value: size.rawValue)])
    }

    /// 把平台给的封面整理成 `/cover/{id}` 认的编号。普通编号原样返回。
    static func normalizedCoverID(_ raw: String) -> String {
        let lowered = raw.lowercased()
        guard lowered.hasPrefix("http://") || lowered.hasPrefix("https://") else { return raw }
        let encoded = Data(raw.utf8)
            .base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
        return "net-" + encoded
    }

    /// 自己没有封面的歌，让服务端给一张：先看曲库里的同一首，再看以前找到过的，
    /// `quick` 时不去线上现找（列表里一屏几十首，不能每首都去问平台）。
    func coverFindURL(title: String, artist: String, album: String? = nil, size: CoverSize = .medium, quick: Bool = true) throws -> URL {
        var query = [
            URLQueryItem(name: "title", value: title),
            URLQueryItem(name: "artist", value: artist),
            URLQueryItem(name: "size", value: size.rawValue),
        ]
        if let album, !album.isEmpty { query.append(URLQueryItem(name: "album", value: album)) }
        if quick { query.append(URLQueryItem(name: "quick", value: "1")) }
        return try webURL("cover/find", query: query)
    }

    /// 鉴权请求头。给 `AVURLAsset` 和 `URLRequest` 用。
    var authHeaders: [String: String] {
        guard let token = config?.token, !token.isEmpty else { return [:] }
        return ["Authorization": "Bearer \(token)"]
    }

    // MARK: 歌词

    /// 曲库歌曲的歌词，已解析成按时间排好的行。
    func lyrics(trackID: Int64) async throws -> [LyricLine] {
        let payload: LyricsPayload = try await send(
            request(try url("tracks/\(trackID)/lyrics")),
            as: LyricsPayload.self
        )
        return LRCParser.parse(payload.lyrics, offsetMs: payload.offsetMs ?? 0)
    }

    /// 线上歌曲的歌词。
    func lyrics(online key: String) async throws -> [LyricLine] {
        let payload: LyricsPayload = try await send(
            request(try url("lyrics", query: [URLQueryItem(name: "online", value: key)])),
            as: LyricsPayload.self
        )
        return LRCParser.parse(payload.lyrics, offsetMs: payload.offsetMs ?? 0)
    }

    /// 曲库歌曲的歌词原文（不解析），带来源、选用项和偏移。
    func lyricsPayload(trackID: Int64) async throws -> LyricsPayload {
        try await send(request(try url("tracks/\(trackID)/lyrics")), as: LyricsPayload.self)
    }

    /// 找歌词候选：内置一条 + 在线多条。`query` 留空就按歌名歌手搜。
    func lyricCandidates(trackID: Int64, query: String? = nil) async throws -> LyricCandidatesResponse {
        var items = [URLQueryItem]()
        if let query, !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            items.append(URLQueryItem(name: "q", value: query))
        }
        return try await send(
            request(try url("tracks/\(trackID)/lyrics/candidates", query: items)),
            as: LyricCandidatesResponse.self
        )
    }

    /// 选用一条歌词。`mode`：`auto`（恢复自动）/ `builtin`（内置）/ `online`（某条在线候选）。
    @discardableResult
    func saveLyricChoice(trackID: Int64, mode: String, candidate: LyricCandidate? = nil) async throws -> LyricsPayload {
        struct Body: Encodable {
            let mode: String
            let candidateId: String
            let source: String
            let sourceLabel: String
            let lyrics: String
        }
        let body = Body(
            mode: mode,
            candidateId: candidate?.id ?? "",
            source: candidate?.source ?? "",
            sourceLabel: candidate?.sourceLabel ?? "",
            lyrics: mode == "online" ? (candidate?.lyrics ?? "") : ""
        )
        var req = request(try url("tracks/\(trackID)/lyrics/choice"), method: "PUT")
        req.httpBody = try encoder.encode(body)
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        return try await send(req, as: LyricsPayload.self)
    }

    /// 歌词整体提前 / 延后（毫秒，最多 ±60 秒）。返回存下来的值。
    @discardableResult
    func setLyricsOffset(trackID: Int64, offsetMs: Int) async throws -> Int {
        struct Body: Encodable { let offsetMs: Int }
        struct Response: Decodable { let offsetMs: Int }
        var req = request(try url("tracks/\(trackID)/lyrics/offset"), method: "PUT")
        req.httpBody = try encoder.encode(Body(offsetMs: offsetMs))
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        let response: Response = try await send(req, as: Response.self)
        return response.offsetMs
    }

    // MARK: 搜索

    /// 搜索。`scope` 决定只搜曲库、只搜线上音源，还是两边都搜。
    /// 返回里 `tracks`/`artists`/`albums` 是曲库命中，`online` 是线上候选。
    func search(_ query: String, scope: SearchScope = .library) async throws -> SearchResponse {
        try await send(
            request(try url("search", query: [
                URLQueryItem(name: "q", value: query),
                URLQueryItem(name: "scope", value: scope.rawValue)
            ])),
            as: SearchResponse.self
        )
    }

    // MARK: 榜单

    /// 支持哪些平台、每个平台有哪些榜。
    func charts() async throws -> ChartsOverview {
        try await send(request(try url("charts")), as: ChartsOverview.self)
    }

    /// 一个平台的全部榜单，带曲库命中摘要（不含歌）。
    func charts(platform: String) async throws -> [ChartView] {
        struct Wrapper: Decodable { let charts: [ChartView] }
        let wrapper: Wrapper = try await send(
            request(try url("charts/\(encodePathComponent(platform))")),
            as: Wrapper.self
        )
        return wrapper.charts
    }

    /// 一张榜的名次明细。
    func chart(platform: String, key: String) async throws -> ChartDetail {
        try await send(
            request(try url("charts/\(encodePathComponent(platform))/\(encodePathComponent(key))")),
            as: ChartDetail.self
        )
    }

    // MARK: 网页端接口

    /// `/api/...` 这套网页端接口，设备令牌同样认（服务端 `resolvePrincipal` 第二条），
    /// 而且设备令牌不走 CSRF。所以「怎么说」和 AI 模式这类只有网页端才有的功能，
    /// 原生端也能直接调，不用改服务端。
    private func webURL(_ path: String, query: [URLQueryItem] = []) throws -> URL {
        guard let base = config?.baseURL else { throw APIError.notConfigured }
        guard let url = URL(string: base + "/api/" + path) else { throw APIError.badURL(path) }
        guard !query.isEmpty else { return url }
        guard var components = URLComponents(url: url, resolvingAgainstBaseURL: false) else {
            throw APIError.badURL(path)
        }
        components.queryItems = query
        guard let resolved = components.url else { throw APIError.badURL(path) }
        return resolved
    }

    func webGet<T: Decodable>(_ path: String, query: [URLQueryItem] = []) async throws -> T {
        try await send(request(try webURL(path, query: query)), as: T.self)
    }

    func webPost<T: Decodable, B: Encodable>(_ path: String, body: B) async throws -> T {
        var req = request(try webURL(path), method: "POST")
        req.httpBody = try encoder.encode(body)
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        return try await send(req, as: T.self)
    }

    /// 不关心返回体的 POST（比如保存设置）。
    func webPostVoid<B: Encodable>(_ path: String, body: B) async throws {
        var req = request(try webURL(path), method: "POST")
        req.httpBody = try encoder.encode(body)
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        try await sendVoid(req)
    }

    // MARK: 线上书架（专辑 / 歌手）

    /// 在平台上搜专辑或歌手。`kind`：`album` / `artist`。
    func onlineShelves(kind: String, query: String, page: Int = 1, source: String? = nil) async throws -> ShelfPage {
        var items = [
            URLQueryItem(name: "q", value: query),
            URLQueryItem(name: "page", value: String(page)),
        ]
        if let source, !source.isEmpty {
            items.append(URLQueryItem(name: "source", value: source))
        }
        return try await webGet("library/online/\(kind)s", query: items)
    }

    /// 平台上的一张专辑：整张曲目。
    func onlineAlbum(source: String, id: String) async throws -> OnlineAlbumResponse {
        try await webGet(
            "library/online/album",
            query: [
                URLQueryItem(name: "source", value: source),
                URLQueryItem(name: "id", value: id),
            ]
        )
    }

    /// 一位线上歌手的专辑，从最早的排起。
    func onlineArtistAlbums(source: String, id: String, page: Int = 1) async throws -> ShelfPage {
        try await webGet(
            "library/online/artists/\(encodePathComponent(source))/\(encodePathComponent(id))/albums",
            query: [URLQueryItem(name: "page", value: String(page))]
        )
    }

    // MARK: 设置里要用到的东西（网页端接口）

    /// 在线音源的健康状况（需要管理员）。
    func onlineSources() async throws -> [OnlineSourceHealth] {
        let response: OnlineSourcesResponse = try await webGet("sources")
        return response.sources
    }

    /// 开 / 关一个在线音源，返回新的全部音源状况。
    @discardableResult
    func setOnlineSource(name: String, enabled: Bool) async throws -> [OnlineSourceHealth] {
        struct Body: Encodable { let enabled: Bool }
        var req = request(try webURL("sources/\(encodePathComponent(name))"), method: "PATCH")
        req.httpBody = try encoder.encode(Body(enabled: enabled))
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        let response: OnlineSourcesResponse = try await send(req, as: OnlineSourcesResponse.self)
        return response.sources
    }

    /// 最近的结构化日志（需要管理员）。
    func logs(level: String?, topic: String?, query: String?, limit: Int = 200) async throws -> LogsResponse {
        var items = [URLQueryItem(name: "limit", value: String(limit))]
        if let level, !level.isEmpty { items.append(URLQueryItem(name: "level", value: level)) }
        if let topic, !topic.isEmpty { items.append(URLQueryItem(name: "topic", value: topic)) }
        if let query, !query.isEmpty { items.append(URLQueryItem(name: "q", value: query)) }
        return try await webGet("logs", query: items)
    }

    /// 服务端版本与更新状态（需要管理员）。
    func updateStatus() async throws -> UpdateStatus {
        try await webGet("update")
    }

    /// 立刻去查一次有没有新版本。
    func checkUpdate() async throws -> UpdateStatus {
        struct Empty: Encodable {}
        return try await webPost("update", body: Empty())
    }

    /// 改自己的密码。
    func changePassword(current: String, new: String) async throws {
        struct Body: Encodable {
            let current: String
            let new: String
        }
        try await webPutVoid("me/password", body: Body(current: current, new: new))
    }

    /// 不关心返回体的 PUT。
    func webPutVoid<B: Encodable>(_ path: String, body: B) async throws {
        var req = request(try webURL(path), method: "PUT")
        req.httpBody = try encoder.encode(body)
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        try await sendVoid(req)
    }

    // MARK: 榜单（网页端接口）

    /// 把榜单存成一份本地歌单。`name` 留空就用榜单自己的名字。
    func saveChart(platform: String, key: String, name: String?) async throws -> ChartSaveResult {
        struct Body: Encodable { let name: String? }
        return try await webPost(
            "charts/\(encodePathComponent(platform))/\(encodePathComponent(key))/save",
            body: Body(name: name)
        )
    }

    // MARK: 转存（网页端接口，需要管理员）

    /// 转存服务是否就绪；没就绪就不显示「全部转存」。
    func acquireReady() async throws -> Bool {
        let overview: AcquireOverview = try await webGet("acquire")
        return overview.status?.ready == true
    }

    /// 转存中心：设置、目录现状、任务队列。
    func acquireCenter() async throws -> AcquireCenter {
        try await webGet("acquire")
    }

    func saveAcquireSettings(_ settings: AcquireSettings) async throws -> AcquireCenter {
        try await webPut("acquire/settings", body: settings)
    }

    /// 重试失败的；`id` 为空时全部重试。
    func acquireRetry(id: String?) async throws -> AcquireCenter {
        struct Body: Encodable { let id: String? }
        struct Reply: Decodable { let overview: AcquireCenter }
        let reply: Reply = try await webPost("acquire/tasks/retry", body: Body(id: id))
        return reply.overview
    }

    /// 把最近在线放过、曲库还没有的歌送去转存。
    func acquireMissing(limit: Int) async throws -> AcquireCenter {
        struct Body: Encodable { let limit: Int }
        struct Reply: Decodable { let overview: AcquireCenter }
        let reply: Reply = try await webPost("acquire/missing", body: Body(limit: limit))
        return reply.overview
    }

    /// 让曲库马上扫一遍。
    func acquireScanNow() async throws -> AcquireCenter {
        struct Reply: Decodable { let overview: AcquireCenter }
        let reply: Reply = try await webPost("acquire/scan", body: EmptyBody())
        return reply.overview
    }

    /// 清掉已完成的任务记录。
    func acquireClearFinished() async throws -> AcquireCenter {
        struct Reply: Decodable { let removed: Int; let overview: AcquireCenter }
        let reply: Reply = try await webDelete("acquire/tasks")
        return reply.overview
    }

    /// 把线上歌加入转存队列。返回 `queued`（已排队）或 `existed`（已经在曲库里）。
    func acquireEnqueue(_ songs: [AcquireSong]) async throws -> String {
        struct Body: Encodable { let songs: [AcquireSong] }
        let result: AcquireResult = try await webPost("acquire/tasks", body: Body(songs: songs))
        return result.tasks?.first?.status == "existed" ? "existed" : "queued"
    }

    func webPut<T: Decodable, B: Encodable>(_ path: String, body: B) async throws -> T {
        var req = request(try webURL(path), method: "PUT")
        req.httpBody = try encoder.encode(body)
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        return try await send(req, as: T.self)
    }

    /// 要返回体的 PATCH。
    func webPatch<T: Decodable, B: Encodable>(_ path: String, body: B) async throws -> T {
        var req = request(try webURL(path), method: "PATCH")
        req.httpBody = try encoder.encode(body)
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        return try await send(req, as: T.self)
    }

    // MARK: 输出设备、遥控与接力

    /// 音箱与电视/投屏设备。
    func outputs() async throws -> OutputsResponse {
        try await send(request(try url("outputs")), as: OutputsResponse.self)
    }

    /// 一台电视/投屏设备正在放的队列。`relay` 为 true 时只要正在放的那一首。
    func outputSnapshot(id: String, relay: Bool = false) async throws -> OutputSnapshot {
        var query = [URLQueryItem]()
        if relay { query.append(URLQueryItem(name: "relay", value: "1")) }
        return try await send(
            request(try url("outputs/\(encodePathComponent(id))/snapshot", query: query)),
            as: OutputSnapshot.self
        )
    }

    /// 给电视/投屏设备发一条指令，并等它确认。
    @discardableResult
    func outputCommand(id: String, _ body: TVCommandBody) async throws -> TVCommandResult {
        var req = request(try url("outputs/\(encodePathComponent(id))/commands"), method: "POST")
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.httpBody = try encoder.encode(body)
        req.timeoutInterval = 30
        return try await send(req, as: TVCommandResult.self)
    }

    /// 把手机当前的队列和进度交给一台设备接着放。
    ///
    /// `wait_for_confirmation` 打开时，音箱要真的响起来才返回；没确认服务端会自己撤回，
    /// 手机这边继续放，所以这里不用额外兜底。
    @discardableResult
    func handoff(_ body: HandoffRequest) async throws -> HandoffResult {
        var req = request(try url("handoff"), method: "POST")
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.httpBody = try encoder.encode(body)
        req.timeoutInterval = 30
        return try await send(req, as: HandoffResult.self)
    }

    // MARK: 曲库来源顺序（网页端接口，需要管理员）

    /// 把开着的来源按新的先后存回去，返回存完后的来源。
    func setLibraryOrder(_ order: [String]) async throws -> LibrarySources? {
        struct Body: Encodable { let order: [String] }
        let response: LibrarySourcesResponse = try await webPut("library/sources", body: Body(order: order))
        return response.sources
    }

    /// 开 / 关一个服务器来源。
    func setLibraryServer(kind: String, on: Bool) async throws -> LibrarySources? {
        struct Server: Encodable { let kind: String; let on: Bool }
        struct Body: Encodable { let server: Server }
        let response: LibrarySourcesResponse = try await webPut("library/sources", body: Body(server: Server(kind: kind, on: on)))
        return response.sources
    }

    /// 开 / 关音乐文件夹。
    func setLibraryFolder(on: Bool) async throws -> LibrarySources? {
        struct Body: Encodable { let folder: Bool }
        let response: LibrarySourcesResponse = try await webPut("library/sources", body: Body(folder: on))
        return response.sources
    }

    // MARK: 收藏和歌单放在哪（网页端接口）

    func listsHome() async throws -> ListsHomeState {
        try await webGet("lists")
    }

    /// 改默认位置，返回存完后的位置。
    func setListsHome(_ home: String) async throws -> String {
        struct Body: Encodable { let home: String }
        struct Response: Decodable { let home: String }
        let response: Response = try await webPut("lists/home", body: Body(home: home))
        return response.home
    }

    /// 把曲库服务器上的收藏和歌单复制一份过来。
    func copyLists() async throws -> ListsCopyResult {
        try await webPost("lists/copy-feiniu", body: EmptyBody())
    }

    // MARK: 扩展与接口（网页端接口）

    /// 自己架的那套接口列表。
    func otherAPIs() async throws -> OtherAPIView {
        try await webGet("sources/other")
    }

    /// 加一条（服务端只认 ncm 这一种）。加上去就是开着的。
    func addOtherAPI(kind: String, name: String, url: String) async throws -> OtherAPIView {
        struct Body: Encodable { let kind: String; let name: String; let url: String }
        return try await webPost("sources/other", body: Body(kind: kind, name: name, url: url))
    }

    /// 改一条；不传的项不动。
    func editOtherAPI(id: String, name: String?, url: String?, on: Bool?) async throws -> OtherAPIView {
        struct Body: Encodable { let name: String?; let url: String?; let on: Bool? }
        return try await webPut("sources/other/\(encodePathComponent(id))", body: Body(name: name, url: url, on: on))
    }

    /// 删一条。
    func dropOtherAPI(id: String) async throws -> OtherAPIView {
        try await webDelete("sources/other/\(encodePathComponent(id))")
    }

    /// 「用不用」那三个开关的当前值。
    func otherFlag(_ flag: OtherAPIKindFlag) async throws -> OtherFlag {
        try await webGet("sources/other/\(flag.rawValue)")
    }

    /// 改「用不用」那三个开关。
    func setOtherFlag(_ flag: OtherAPIKindFlag, on: Bool) async throws -> OtherFlag {
        struct Body: Encodable { let on: Bool }
        return try await webPut("sources/other/\(flag.rawValue)", body: Body(on: on))
    }

    // MARK: MV 文件夹（网页端接口，需要管理员）

    func mvFolders() async throws -> MVFolders {
        try await webGet("mv/folders")
    }

    /// 整份存回去（清空时传空数组）。
    func setMVFolders(_ dirs: [String]) async throws -> MVFolders {
        struct Body: Encodable { let folders: [String] }
        return try await webPut("mv/folders", body: Body(folders: dirs))
    }

    // MARK: MV（客户端接口）

    /// 哪些歌有 MV。
    func mvTracks() async throws -> MVTracksResponse {
        try await send(request(try url("mv")), as: MVTracksResponse.self)
    }

    /// 这首歌的 MV。没有 MV 时服务端回 404 no_mv。
    func mvOf(trackID: Int64) async throws -> [MVItem] {
        let payload: MVItemsResponse = try await send(
            request(try url("mv/\(trackID)")),
            as: MVItemsResponse.self
        )
        return payload.items
    }

    /// 管理员：服务端找到的全部 MV（最多 50 支）。
    func mvPool(query: String) async throws -> MVPoolResponse {
        let items = query.isEmpty ? [] : [URLQueryItem(name: "q", value: query)]
        return try await send(request(try url("mv/pool", query: items)), as: MVPoolResponse.self)
    }

    /// 管理员：指定这首歌用哪一支 MV。`video` 传 nil 恢复自动匹配，传 0 表示不要 MV。
    func setMV(trackID: Int64, video: Int64?) async throws -> [MVItem] {
        struct Body: Encodable {
            let video: Int64?

            enum CodingKeys: String, CodingKey { case video }

            func encode(to encoder: Encoder) throws {
                var container = encoder.container(keyedBy: CodingKeys.self)
                if let video {
                    try container.encode(video, forKey: .video)
                } else {
                    try container.encodeNil(forKey: .video)
                }
            }
        }
        var req = request(try url("mv/\(trackID)"), method: "PUT")
        req.httpBody = try encoder.encode(Body(video: video))
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        let payload: MVItemsResponse = try await send(req, as: MVItemsResponse.self)
        return payload.items
    }

    /// MV 的流地址。`AVURLAsset` 要自己带 `authHeaders`。
    func mvStreamURL(trackID: Int64, videoID: Int64) throws -> URL {
        try url("mv/\(trackID)/stream", query: [URLQueryItem(name: "v", value: String(videoID))])
    }

    // MARK: 补全封面和歌词（网页端接口，需要管理员）

    func fillState() async throws -> FillStateResponse {
        try await webGet("library")
    }

    func setFill(_ on: Bool) async throws -> FillStatus {
        struct Body: Encodable { let on: Bool }
        struct Response: Decodable { let fill: FillStatus }
        let response: Response = try await webPut("library/fill", body: Body(on: on))
        return response.fill
    }

    // MARK: 音质（网页端接口）

    /// 跟音质有关的几项：在线音源的档位、能不能转码、投屏转不转 MP3。
    func qualityState() async throws -> QualityLibraryState {
        try await webGet("library")
    }

    /// 改在线音源的档位：lossless / high / standard。
    func setOnlineQuality(_ quality: String) async throws -> String {
        struct Body: Encodable { let quality: String }
        struct Response: Decodable { let quality: String }
        let response: Response = try await webPut("sources/quality", body: Body(quality: quality))
        return response.quality
    }

    /// 投屏时无损歌先不先转 MP3。
    func setCastMP3(_ on: Bool) async throws -> Bool {
        struct Body: Encodable { let mp3: Bool }
        struct Response: Decodable { let castMp3: Bool }
        let response: Response = try await webPut("library/cast", body: Body(mp3: on))
        return response.castMp3
    }

    /// 音箱列表（网页端那份，带转码相关的标记）。
    func qualityDevices() async throws -> [QualityDevice] {
        let response: QualityDevicesResponse = try await webGet("devices")
        return response.devices
    }

    /// 某一台音箱的无损歌先不先转 MP3。
    func setDeviceMP3(id: String, on: Bool) async throws -> QualityDevice {
        struct Body: Encodable { let mp3: Bool }
        return try await webPatch("devices/\(encodePathComponent(id))", body: Body(mp3: on))
    }

    // MARK: 歌曲热评设置（网页端接口，需要管理员）

    func commentsSettings() async throws -> CommentsPrefs {
        try await webGet("comments/settings")
    }

    func saveCommentsSettings(_ prefs: CommentsPrefs) async throws -> CommentsPrefs {
        try await webPut("comments/settings", body: prefs)
    }

    // MARK: 推送音频（网页端接口，需要管理员）

    /// 推送音频的设置 + 有没有令牌 + NAS 的时钟。
    func pushSettings() async throws -> PushStatus {
        try await webGet("push/settings")
    }

    /// 整份存回去，返回存完后的状态。
    func savePush(_ config: PushConfig) async throws -> PushStatus {
        try await webPut("push/settings", body: config)
    }

    /// 换一枚新令牌，只返回这一次。
    func newPushToken() async throws -> String {
        struct Response: Decodable { let token: String }
        let response: Response = try await webPost("push/settings/token", body: EmptyBody())
        return response.token
    }

    // MARK: 传声

    /// 能传声的音箱，以及现在传不了的原因。
    func announceTargets() async throws -> AnnounceTargets {
        try await send(request(try url("announce")), as: AnnounceTargets.self)
    }

    /// 把一段 WAV 播到选中的音箱上。`volume` 传 nil 或 0 表示用音箱自己的音量。
    func announce(wav: Data, devices: [String], volume: Int?, chime: Bool = true) async throws -> AnnounceJob {
        var query = devices.map { URLQueryItem(name: "device", value: $0) }
        if let volume, volume > 0 { query.append(URLQueryItem(name: "volume", value: String(volume))) }
        if !chime { query.append(URLQueryItem(name: "chime", value: "0")) }
        var req = request(try url("announce", query: query), method: "POST")
        req.setValue("audio/wav", forHTTPHeaderField: "Content-Type")
        req.httpBody = wav
        // 一分钟的话在慢网络上传不完，别按普通请求的 15 秒掐掉。
        req.timeoutInterval = 150
        return try await send(req, as: AnnounceJob.self)
    }

    /// 这次传声在每台音箱上的进度。
    func announceState(id: String) async throws -> AnnounceJob {
        try await send(request(try url("announce/\(encodePathComponent(id))")), as: AnnounceJob.self)
    }

    /// 中途停下还在播的传声。
    @discardableResult
    func announceStop(id: String) async throws -> AnnounceJob {
        try await send(request(try url("announce/\(encodePathComponent(id))"), method: "DELETE"), as: AnnounceJob.self)
    }

    // MARK: 怎么说（网页端接口）

    /// 识别器认得的所有说法。
    func intentGuide() async throws -> IntentGuide {
        try await webGet("intent")
    }

    /// 一句话会被怎么理解、为什么。
    func intentExplain(_ text: String) async throws -> IntentReading {
        struct Body: Encodable { let text: String }
        return try await webPost("intent", body: Body(text: text))
    }

    /// 试一句：只走一遍找歌的路，不出声。
    func routeTry(_ text: String) async throws -> RouteDecision {
        struct Body: Encodable { let text: String }
        let response: RouteTryResponse = try await webPost("route/try", body: Body(text: text))
        return response.route
    }

    // MARK: 流转（网页端接口）

    /// 最近的点歌记录：谁在哪台音箱上说了什么、最后放了什么。
    func flowCommands(limit: Int = 50) async throws -> [FlowCommand] {
        let response: FlowCommandsResponse = try await webGet(
            "commands",
            query: [URLQueryItem(name: "limit", value: String(limit))]
        )
        return response.commands
    }

    // MARK: 音箱（网页端接口）

    /// 从小米账号重新同步音箱列表。需要管理员。
    func syncSpeakers() async throws {
        struct Empty: Encodable {}
        try await webPostVoid("devices/sync", body: Empty())
    }

    /// 立体声组合。
    func stereoPairs() async throws -> StereoPairsResponse {
        try await webGet("stereo")
    }

    /// 新建或改一个立体声组合。`verified` 为 true 表示用户已亲耳确认这条推流路线。
    @discardableResult
    func stereoSave(
        id: String?,
        name: String,
        leadDeviceId: String,
        peerDeviceId: String,
        playApi: String,
        verified: Bool
    ) async throws -> StereoPair {
        struct Body: Encodable {
            let id: String?
            let name: String
            let leadDeviceId: String
            let peerDeviceId: String
            let playApi: String
            let verified: Bool
        }
        struct Response: Decodable { let pair: StereoPair }
        let response: Response = try await webPost(
            "stereo",
            body: Body(
                id: id,
                name: name,
                leadDeviceId: leadDeviceId,
                peerDeviceId: peerDeviceId,
                playApi: playApi,
                verified: verified
            )
        )
        return response.pair
    }

    /// 解散一个立体声组合。
    func stereoDelete(id: String) async throws {
        try await webDelete("stereo/\(encodePathComponent(id))")
    }

    /// 用指定推流路线往主推音箱推一次立体声测试，让用户亲耳确认哪条路线能双边出声。
    /// `source`：`stereo_tone`（左→右→双声道测试音）或 `library`（曲库随机一首）。
    func stereoTest(deviceId: String, peerDeviceId: String?, playApi: String, source: String) async throws {
        struct Body: Encodable {
            let deviceId: String
            let peerDeviceId: String?
            let playApi: String
            let source: String
        }
        try await webPostVoid(
            "stereo/test",
            body: Body(deviceId: deviceId, peerDeviceId: peerDeviceId, playApi: playApi, source: source)
        )
    }

    /// 音乐闹钟。
    func alarms() async throws -> [AlarmItem] {
        let response: AlarmsResponse = try await webGet("alarms")
        return response.alarms
    }

    /// 让一个闹钟现在就响一次（试铃）。
    func alarmTest(id: Int64) async throws {
        struct Empty: Encodable {}
        try await webPostVoid("alarms/\(id)/test", body: Empty())
    }

    /// 把正在响的闹钟停掉。
    func alarmStop(id: Int64) async throws {
        struct Empty: Encodable {}
        try await webPostVoid("alarms/\(id)/stop", body: Empty())
    }

    /// 再睡五分钟（只对正在响的闹钟有效）。
    func alarmSnooze(id: Int64) async throws {
        struct Empty: Encodable {}
        try await webPostVoid("alarms/\(id)/snooze", body: Empty())
    }

    /// 新建一个闹钟。
    @discardableResult
    func alarmCreate(_ body: AlarmWrite) async throws -> AlarmItem {
        try await webPost("alarms", body: body)
    }

    /// 改一个闹钟（整份覆盖）。
    @discardableResult
    func alarmUpdate(id: Int64, _ body: AlarmWrite) async throws -> AlarmItem {
        try await webPut("alarms/\(id)", body: body)
    }

    /// 删一个闹钟。
    func alarmDelete(id: Int64) async throws {
        try await webDelete("alarms/\(id)")
    }

    /// 算一下按这个时间和重复规则，接下来三次会在什么时候响。
    func alarmPreview(hour: Int, minute: Int, repeatKind: String, weekdaysMask: Int) async throws -> AlarmPreviewResponse {
        struct Body: Encodable {
            let hour: Int
            let minute: Int
            let repeatKind: String
            let weekdaysMask: Int
        }
        return try await webPost(
            "alarms/preview",
            body: Body(hour: hour, minute: minute, repeatKind: repeatKind, weekdaysMask: weekdaysMask)
        )
    }

    /// 选定音源后核验一下到点能不能响（线上歌会顺手缓存到本地）。
    func alarmPrepare(sourceKind: String, sourceRef: String) async throws -> AlarmPrepareResult {
        struct Body: Encodable {
            let sourceKind: String
            let sourceRef: String
        }
        return try await webPost("alarms/prepare", body: Body(sourceKind: sourceKind, sourceRef: sourceRef))
    }

    /// 不带请求体的 DELETE。
    func webDelete(_ path: String) async throws {
        try await sendVoid(request(try webURL(path), method: "DELETE"))
    }

    /// 要返回体的 DELETE。
    func webDelete<T: Decodable>(_ path: String) async throws -> T {
        try await send(request(try webURL(path), method: "DELETE"), as: T.self)
    }

    // MARK: 电视与投放（网页端接口）

    /// 已经配对的电视。
    func pairedTVs() async throws -> [PairedTV] {
        let response: PairedTVsResponse = try await webGet("tv/devices")
        return response.devices
    }

    /// 用电视屏幕上的配对码配对一台电视。`password` 是管理员密码。
    @discardableResult
    func pairTV(code: String, password: String) async throws -> PairedTV {
        struct Body: Encodable { let code: String; let password: String }
        return try await webPost("tv/devices", body: Body(code: code, password: password))
    }

    /// 取消配对。
    func revokeTV(id: String) async throws {
        try await sendVoid(request(try webURL("tv/devices/\(encodePathComponent(id))"), method: "DELETE"))
    }

    /// 局域网里找到的 DLNA / Chromecast 设备。
    func castListing() async throws -> CastListing {
        try await webGet("cast")
    }

    /// 重新搜一遍。
    func rescanCast() async throws -> CastListing {
        struct Empty: Encodable {}
        return try await webPost("cast/scan", body: Empty())
    }

    /// 把一台投放设备打开或关掉；打开后它才出现在输出设备里。
    @discardableResult
    func setCast(id: String, on: Bool) async throws -> CastListing {
        struct Body: Encodable { let on: Bool }
        return try await webPut("cast/\(encodePathComponent(id))", body: Body(on: on))
    }

    // MARK: 曲库首页、目录与详情（网页端接口）

    /// 曲库现在的状态和来源。
    func libraryStatus() async throws -> LibraryStatusResponse {
        try await webGet("library")
    }

    /// 首页书架。`seed` / `from` 是「随手翻到」那一轮的位置，不给就只看专辑和歌手。
    func shelf(seed: Int? = nil, from: Int = 0) async throws -> Shelf {
        var query = [URLQueryItem]()
        if let seed {
            query.append(URLQueryItem(name: "seed", value: String(seed)))
            query.append(URLQueryItem(name: "from", value: String(from)))
        }
        return try await webGet("library/shelf", query: query)
    }

    /// 只重抽那面专辑墙。
    func wall() async throws -> [Album] {
        let response: WallResponse = try await webGet("library/wall")
        return response.wall
    }

    /// 缺歌清单：最近在线放过、曲库还没有的歌。
    func missingSongs() async throws -> [MissingSong] {
        let response: MissingResponse = try await webGet("library/missing")
        return response.songs
    }

    /// 一页歌手。
    func catalogArtists(page: Int, sort: CatalogSort) async throws -> CatalogPage<Artist> {
        try await webGet("library/artists", query: [
            URLQueryItem(name: "page", value: String(page)),
            URLQueryItem(name: "sort", value: sort.rawValue),
        ])
    }

    /// 一页专辑。
    func catalogAlbums(page: Int, sort: CatalogSort) async throws -> CatalogPage<Album> {
        try await webGet("library/albums", query: [
            URLQueryItem(name: "page", value: String(page)),
            URLQueryItem(name: "sort", value: sort.rawValue),
        ])
    }

    /// 一页全部歌曲，每页 50 首。
    func catalogTracks(page: Int, sort: CatalogSort) async throws -> CatalogPage<Song> {
        try await webGet("library/tracks", query: [
            URLQueryItem(name: "page", value: String(page)),
            URLQueryItem(name: "sort", value: sort.rawValue),
        ])
    }

    /// 一张专辑和它的歌，按专辑自己的曲序。
    func albumDetail(id: String) async throws -> AlbumDetailResponse {
        try await webGet("library/albums/\(encodePathComponent(id))")
    }

    /// 一位歌手的歌。
    func artistDetail(name: String) async throws -> ArtistDetailResponse {
        try await webGet("library/artist", query: [URLQueryItem(name: "name", value: name)])
    }

    /// 歌手介绍（外部资料；设置里关了或没取到就报错，调用方隐藏即可）。
    func artistBio(name: String) async throws -> String {
        struct Wrapper: Decodable { let bio: String }
        let wrapper: Wrapper = try await webGet("library/artist-bio", query: [URLQueryItem(name: "name", value: name)])
        return wrapper.bio
    }

    /// 专辑介绍（外部资料；同上，取不到就隐藏）。
    func albumBio(name: String, artist: String) async throws -> String {
        struct Wrapper: Decodable { let bio: String }
        let wrapper: Wrapper = try await webGet(
            "library/album-bio",
            query: [
                URLQueryItem(name: "name", value: name),
                URLQueryItem(name: "artist", value: artist),
            ]
        )
        return wrapper.bio
    }

    // MARK: 歌单的增删改（网页端接口）

    /// 网易云账号里的歌单。
    func neteaseMine() async throws -> [NeteaseMineList] {
        let response: NeteaseMineResponse = try await webGet("lists/netease/mine")
        return response.lists
    }

    /// 把一张网易云歌单同步过来（或者「我喜欢的音乐」）。需要管理员。
    @discardableResult
    func neteaseFollow(link: String) async throws -> PlaylistInfo {
        struct Body: Encodable { let link: String }
        return try await webPost("lists/netease", body: Body(link: link))
    }

    /// 把网易云的「我喜欢的音乐」同步过来。需要管理员。
    @discardableResult
    func neteaseFollowLiked() async throws -> PlaylistInfo {
        struct Body: Encodable { let liked: Bool }
        return try await webPost("lists/netease", body: Body(liked: true))
    }

    /// 在本机新建一张歌单。
    @discardableResult
    func createList(name: String) async throws -> PlaylistInfo {
        struct Body: Encodable { let name: String; let source: String }
        return try await webPost("lists", body: Body(name: name, source: "local"))
    }

    /// 给一张同步来的歌单立刻刷新一次。
    @discardableResult
    func syncList(id: String) async throws -> PlaylistInfo {
        struct Empty: Encodable {}
        return try await webPost("lists/\(encodePathComponent(id))/sync", body: Empty())
    }

    /// 改歌单名。
    func renameList(id: String, name: String) async throws {
        struct Body: Encodable { let name: String }
        var req = request(try webURL("lists/\(encodePathComponent(id))"), method: "PATCH")
        req.httpBody = try encoder.encode(Body(name: name))
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        try await sendVoid(req)
    }

    /// 删掉一张歌单。里面的歌留在曲库和收藏里。
    func deleteList(id: String) async throws {
        try await sendVoid(request(try webURL("lists/\(encodePathComponent(id))"), method: "DELETE"))
    }

    /// 从歌单里拿掉一首。
    func removeFromList(id: String, ref: String) async throws {
        struct Body: Encodable { let ref: String }
        var req = request(try webURL("lists/\(encodePathComponent(id))/items"), method: "DELETE")
        req.httpBody = try encoder.encode(Body(ref: ref))
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        try await sendVoid(req)
    }

    /// 把一首歌加进歌单。曲库歌给 `trackId`，线上歌给 `online`（key）。
    @discardableResult
    func addToList(id: String, trackId: Int64?, online: String?, title: String?, artist: String?) async throws -> Bool {
        struct Body: Encodable {
            let trackId: Int64?
            let key: String?
            let title: String?
            let artist: String?
        }
        struct Result: Decodable { let changed: Bool? }
        let result: Result = try await webPost(
            "library/playlists/\(encodePathComponent(id))/tracks",
            body: Body(trackId: trackId, key: online, title: title, artist: artist)
        )
        return result.changed ?? false
    }

    // MARK: 音质、收藏、热评（网页端接口）

    /// 这首歌实际按什么规格在放。曲库歌给 `trackID`，线上歌给 `online` key。
    ///
    /// `kbps` 只对曲库歌有意义：传了就是「按这个码率转码之后会是什么规格」。
    func tech(trackID: Int64?, online key: String?, kbps: Int? = nil) async throws -> SongTech {
        var query: [URLQueryItem] = []
        if let trackID {
            query.append(URLQueryItem(name: "track", value: String(trackID)))
        } else if let key, !key.isEmpty {
            query.append(URLQueryItem(name: "online", value: key))
        }
        if let kbps, kbps > 0 {
            query.append(URLQueryItem(name: "kbps", value: String(kbps)))
            query.append(URLQueryItem(name: "codec", value: "aac"))
        }
        return try await webGet("tech", query: query)
    }

    /// 曲库歌有没有被收藏。
    func isFavorite(trackID: Int64) async throws -> Bool {
        let state: FavoriteState = try await webGet("library/tracks/\(trackID)/favorite")
        return state.favorite ?? false
    }

    /// 收藏 / 取消收藏一首曲库歌。返回收藏后的状态。
    @discardableResult
    func setFavorite(trackID: Int64, on: Bool) async throws -> Bool {
        struct Body: Encodable { let on: Bool }
        let result: FavoriteWrite = try await webPut("library/tracks/\(trackID)/favorite", body: Body(on: on))
        return result.favorite ?? on
    }

    /// 线上歌有没有被收藏。
    func isFavorite(online key: String) async throws -> Bool {
        let state: FavoriteState = try await webGet(
            "library/online/favorite",
            query: [URLQueryItem(name: "key", value: key)]
        )
        return state.favorite ?? false
    }

    @discardableResult
    func setFavorite(online key: String, on: Bool) async throws -> Bool {
        struct Body: Encodable {
            let key: String
            let on: Bool
        }
        let result: FavoriteWrite = try await webPut("library/online/favorite", body: Body(key: key, on: on))
        return result.favorite ?? on
    }

    /// 一首歌的热评 / 最新评论。服务端取不到就返回空页，不会报错。
    func comments(title: String, artist: String, online key: String?, tab: String = "hot", offset: Int = 0) async throws -> CommentsPage {
        var query = [
            URLQueryItem(name: "title", value: title),
            URLQueryItem(name: "artist", value: artist),
            URLQueryItem(name: "tab", value: tab)
        ]
        if let key, !key.isEmpty { query.append(URLQueryItem(name: "online", value: key)) }
        if offset > 0 { query.append(URLQueryItem(name: "offset", value: String(offset))) }
        return try await webGet("comments", query: query)
    }

    /// AI 模式现在的状态（只有管理员能看）。
    func aiState() async throws -> AIState {
        try await webGet("ai-mode")
    }

    /// 整份存回 AI 模式的配置，返回存完后的状态。
    func saveAI(_ config: AIConfigWrite) async throws -> AIState {
        try await webPut("ai-mode", body: config)
    }

    // MARK: 歌单导入导出（网页端接口）

    /// 导入第一步：把内容交给服务端预检，看每一条能不能对上。
    func importPreview(content: String, filename: String? = nil, format: String = "auto", name: String? = nil) async throws -> ImportPreview {
        struct Body: Encodable {
            let content: String
            let filename: String?
            let format: String
            let playlistName: String?
        }
        return try await webPost(
            "lists/import/preview",
            body: Body(content: content, filename: filename, format: format, playlistName: name)
        )
    }

    /// 导入第二步：按预检结果和选的冲突策略落库。
    func importCommit(_ body: ImportCommitReq) async throws -> ImportCommitResult {
        try await webPost("lists/import/commit", body: body)
    }

    /// 把所有能导的歌单打成一个 zip，存到临时目录，返回文件地址。
    func exportAllPlaylists() async throws -> URL {
        let req = request(try webURL("lists/export.zip"))
        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await session.data(for: req)
        } catch {
            throw APIError.transport(error.localizedDescription)
        }
        guard let http = response as? HTTPURLResponse else {
            throw APIError.transport("不是 HTTP 响应")
        }
        guard (200..<300).contains(http.statusCode) else {
            if http.statusCode == 401 { throw APIError.unauthorized }
            throw APIError.http(status: http.statusCode, code: "http_\(http.statusCode)", message: "导出没成功（\(http.statusCode)）")
        }
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("trackferry-playlists.zip")
        try data.write(to: url, options: .atomic)
        return url
    }

    // MARK: - 使用模式与播放偏好

    /// 切换这台设备的使用模式：`home_control`（管家里的音箱）或 `local_player`（纯听）。
    ///
    /// 必须走客户端通道：网页端那条 `PUT /api/me/experience` 只认浏览器会话，
    /// 带 Bearer 令牌的请求会被服务端直接拒掉。
    func setExperienceMode(_ mode: String) async throws -> PlaybackExperience {
        struct Body: Encodable { let mode: String }
        struct Out: Decodable { let experience: PlaybackExperience }
        var req = request(try url("me/experience"), method: "PUT")
        req.httpBody = try encoder.encode(Body(mode: mode))
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        return try await send(req, as: Out.self).experience
    }

    /// 连续播放：放完接着放什么。
    func playingPrefs() async throws -> PlayingPrefs {
        try await webGet("playing")
    }

    func setPlayingPrefs(_ prefs: PlayingPrefs) async throws -> PlayingPrefs {
        try await webPut("playing", body: prefs)
    }

    /// 听歌识别：多久问一次小米音箱听到了什么。
    func listeningPrefs() async throws -> ListeningResponse {
        try await webGet("listening")
    }

    func setListeningPrefs(_ prefs: ListeningPrefs) async throws -> ListeningResponse {
        try await webPut("listening", body: prefs)
    }

    /// 点歌格式：同一首歌有几种格式时先放哪种。
    func voiceFormatPrefs() async throws -> VoiceFormatPrefs {
        try await webGet("voice-format")
    }

    func setVoiceFormatPrefs(mode: String?, order: [String]?) async throws -> VoiceFormatPrefs {
        struct Body: Encodable {
            let mode: String?
            let order: [String]?
        }
        return try await webPut("voice-format", body: Body(mode: mode, order: order))
    }

    // MARK: - 取歌地址、空间与家庭成员

    /// 音箱被告知去哪取歌的地址。
    func publicURLState() async throws -> PublicURLState {
        try await webGet("public-url")
    }

    func savePublicURL(_ url: String) async throws -> PublicURLState {
        struct Body: Encodable { let url: String }
        return try await webPut("public-url", body: Body(url: url))
    }

    /// 清空页面里设的地址，回到配置文件里的值。
    func resetPublicURL() async throws -> PublicURLState {
        struct Body: Encodable { let empty: Bool }
        return try await webPut("public-url", body: Body(empty: true))
    }

    /// 像音箱那样从 `/stream/` 探一下这个地址通不通。
    func checkPublicURL(_ url: String) async throws -> PublicURLCheck {
        struct Body: Encodable { let url: String }
        return try await webPost("public-url/check", body: Body(url: url))
    }

    func storageState() async throws -> StorageView {
        try await webGet("storage")
    }

    /// 所有缓存共用的上限（MB，-1 是不限）和「听过的线上歌要不要留着」。
    /// 注意：这条接口回的是缓存自己的状态，不是整页的空间视图。
    @discardableResult
    func setCacheLimit(limitMB: Int?, on: Bool?) async throws -> CacheStatus {
        struct Body: Encodable {
            let limitMb: Int?
            let on: Bool?
        }
        return try await webPut("cache", body: Body(limitMb: limitMB, on: on))
    }

    /// 清掉一类缓存（`songs` / `mp3` / `covers` / `thumbs`）。
    func clearStorage(kind: String) async throws -> StorageView {
        try await send(request(try webURL("storage/\(encodePathComponent(kind))"), method: "DELETE"), as: StorageView.self)
    }

    /// 家庭成员。
    func familyMembers() async throws -> [FamilyMember] {
        struct Out: Decodable { let users: [FamilyMember] }
        let out: Out = try await webGet("users")
        return out.users
    }

    func addFamilyMember(username: String, displayName: String, password: String) async throws {
        struct Body: Encodable {
            let username: String
            let displayName: String
            let password: String
        }
        struct Out: Decodable { let id: Int64? }
        let _: Out = try await webPost("users", body: Body(username: username, displayName: displayName, password: password))
    }

    func updateFamilyMember(id: Int64, displayName: String?, disabled: Bool?) async throws {
        struct Body: Encodable {
            let displayName: String?
            let disabled: Bool?
        }
        struct Out: Decodable { let id: Int64? }
        var req = request(try webURL("users/\(id)"), method: "PATCH")
        req.httpBody = try encoder.encode(Body(displayName: displayName, disabled: disabled))
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        let _: Out = try await send(req, as: Out.self)
    }

    func deleteFamilyMember(id: Int64) async throws {
        try await webDelete("users/\(id)")
    }

    func resetFamilyMemberPassword(id: Int64, password: String) async throws {
        struct Body: Encodable { let password: String }
        try await webPutVoid("users/\(id)/password", body: Body(password: password))
    }

    // MARK: - 界面形象、Home Assistant、事件推送

    func brandState() async throws -> BrandState {
        try await webGet("brand")
    }

    func saveBrandPreset(_ preset: String) async throws -> BrandState {
        struct Body: Encodable { let preset: String }
        return try await webPut("brand", body: Body(preset: preset))
    }

    func deleteBrandImage() async throws -> BrandState {
        try await send(request(try webURL("brand/image"), method: "DELETE"), as: BrandState.self)
    }

    func homeState() async throws -> HomeState {
        try await webGet("home")
    }

    func setHomeEnabled(_ enabled: Bool) async throws -> HomeState {
        struct Body: Encodable { let enabled: Bool }
        return try await webPut("home", body: Body(enabled: enabled))
    }

    /// 生成一枚新的 Home Assistant 令牌。只返回这一次。
    func newHomeToken() async throws -> String {
        struct Out: Decodable { let token: String }
        let out: Out = try await webPost("home/token", body: EmptyBody())
        return out.token
    }

    func hooksState() async throws -> HooksResponse {
        try await webGet("hooks")
    }

    /// 新建（`id` 为 nil）或改一个推送地址。
    ///
    /// 服务端是整体覆盖：`events`、`on` 每次都得带上，漏了就被清掉；
    /// `url` 留空则沿用原来的。
    @discardableResult
    func saveHook(id: String?, url: String, provider: String, name: String,
                  keyword: String, events: [String], on: Bool) async throws -> HookItem {
        struct Body: Encodable {
            let url: String
            let provider: String
            let name: String
            let keyword: String
            let events: [String]
            let on: Bool
        }
        let body = Body(url: url, provider: provider, name: name, keyword: keyword, events: events, on: on)
        if let id {
            return try await webPut("hooks/\(encodePathComponent(id))", body: body)
        }
        return try await webPost("hooks", body: body)
    }

    func deleteHook(id: String) async throws {
        try await webDelete("hooks/\(encodePathComponent(id))")
    }

    /// 给这个地址换一枚新的签名密钥，旧密钥立刻作废。
    @discardableResult
    func newHookSecret(id: String) async throws -> HookItem {
        try await webPost("hooks/\(encodePathComponent(id))/secret", body: EmptyBody())
    }

    /// 现在就往这个地址发一个测试事件。
    @discardableResult
    func tryHook(id: String, event: String? = nil) async throws -> HookResult {
        var query: [URLQueryItem] = []
        if let event, !event.isEmpty {
            query.append(URLQueryItem(name: "event", value: event))
        }
        var req = request(try webURL("hooks/\(encodePathComponent(id))/try", query: query), method: "POST")
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        return try await send(req, as: HookResult.self)
    }

    // MARK: - 这台设备与小米账号

    /// 我这个账号登过的所有设备（浏览器会话 + 客户端）。
    func myDevices() async throws -> [MyDevice] {
        struct Out: Decodable { let devices: [MyDevice] }
        let out: Out = try await webGet("me/devices")
        return out.devices
    }

    /// 把某台设备踢下线。`kind` 是 `web` 或 `client`。
    func kickMyDevice(kind: String, id: String) async throws {
        try await webDelete("me/devices/\(encodePathComponent(kind))/\(encodePathComponent(id))")
    }

    func xiaomiStatus() async throws -> XiaomiStatus {
        try await webGet("xiaomi")
    }

    func unlinkXiaomi() async throws -> XiaomiStatus {
        try await send(request(try webURL("xiaomi"), method: "DELETE"), as: XiaomiStatus.self)
    }

    /// 开始一次扫码登录。二维码图片在 `xiaomi/qr.png`。
    func startXiaomiQR() async throws -> XiaomiQR {
        try await webPost("xiaomi/qr", body: EmptyBody())
    }

    func xiaomiQR() async throws -> XiaomiQR {
        try await webGet("xiaomi/qr")
    }

    func cancelXiaomiQR() async throws {
        try await webDelete("xiaomi/qr")
    }

    /// 扫码用的二维码图片。
    func xiaomiQRImage() async throws -> Data {
        let req = request(try webURL("xiaomi/qr.png"))
        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await session.data(for: req)
        } catch {
            throw APIError.transport(error.localizedDescription)
        }
        guard let http = response as? HTTPURLResponse else {
            throw APIError.transport("不是 HTTP 响应")
        }
        guard (200..<300).contains(http.statusCode) else {
            throw APIError.http(status: http.statusCode, code: "http_\(http.statusCode)", message: "二维码没取到（\(http.statusCode)）")
        }
        return data
    }

    // MARK: 备份（网页端接口，需要管理员）

    /// 导出一份备份，原样交给用户存起来。
    func configExportData(credentials: Bool) async throws -> Data {
        let req = request(try webURL("config/export", query: [
            URLQueryItem(name: "credentials", value: credentials ? "1" : "0")
        ]))
        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await session.data(for: req)
        } catch {
            throw APIError.transport(error.localizedDescription)
        }
        guard let http = response as? HTTPURLResponse else {
            throw APIError.transport("不是 HTTP 响应")
        }
        guard (200..<300).contains(http.statusCode) else {
            if http.statusCode == 401 { throw APIError.unauthorized }
            let body = try? decoder.decode(APIErrorResponse.self, from: data)
            throw APIError.http(
                status: http.statusCode,
                code: body?.error ?? "http_\(http.statusCode)",
                message: body?.message ?? "服务端返回 \(http.statusCode)"
            )
        }
        return data
    }

    /// 把备份原样交回去。`dryRun` 为真时只试一遍，不写。
    func configImport(data: Data, dryRun: Bool) async throws -> ConfigImportResult {
        let query = dryRun ? [URLQueryItem(name: "dry_run", value: "1")] : []
        var req = request(try webURL("config/import", query: query), method: "POST")
        req.httpBody = data
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        return try await send(req, as: ConfigImportResult.self)
    }

    // MARK: 非音乐放行（网页端接口）

    func nonMusicWords() async throws -> NonMusicWords {
        try await webGet("intent/non-music")
    }

    /// 整份存回去（清空时传空数组）。需要管理员。
    func saveNonMusicWords(_ words: [String]) async throws -> NonMusicWords {
        struct Body: Encodable { let words: [String] }
        return try await webPut("intent/non-music", body: Body(words: words))
    }

    // MARK: Subsonic 系服务器（网页端接口，需要管理员）

    func subsonicServers() async throws -> SubsonicServersResponse {
        try await webGet("sources/subsonic")
    }

    /// 按表单去试一台服务器，不保存。`id` 是改已有那台时用来沿用密码的。
    func trySubsonic(id: String?, draft: SubsonicDraft) async throws -> SubsonicReport {
        struct Body: Encodable {
            let id: String?
            let name: String
            let url: String
            let user: String
            let password: String
            let adminPass: String
        }
        return try await webPost("sources/subsonic/try", body: Body(
            id: id,
            name: draft.name,
            url: draft.url,
            user: draft.user,
            password: draft.password,
            adminPass: draft.adminPass
        ))
    }

    /// 新加（`id` 为空）或改一台。
    func saveSubsonic(id: String?, draft: SubsonicDraft) async throws -> SubsonicSaveResponse {
        if let id, !id.isEmpty {
            return try await webPut("sources/subsonic/\(encodePathComponent(id))", body: draft)
        }
        return try await webPost("sources/subsonic", body: draft)
    }

    func deleteSubsonic(id: String) async throws -> SubsonicServersResponse {
        try await webDelete("sources/subsonic/\(encodePathComponent(id))")
    }

    /// 听过的歌留不留、留成什么。
    func setSubsonicAudio(id: String, keep: Bool, mp3: Bool, castMp3: Bool) async throws -> SubsonicServersResponse {
        struct Body: Encodable {
            let keep: Bool
            let mp3: Bool
            let castMp3: Bool
        }
        return try await webPut("sources/subsonic/\(encodePathComponent(id))/keep", body: Body(keep: keep, mp3: mp3, castMp3: castMp3))
    }

    // MARK: 音乐文件夹（网页端接口，需要管理员）

    /// 列一层文件夹。刚打开时不传 `dir`。
    func folderBrowse(dir: String) async throws -> FolderBrowseResponse {
        let query = dir.isEmpty ? [] : [URLQueryItem(name: "dir", value: dir)]
        return try await webGet("library/folder/browse", query: query)
    }

    /// 改主文件夹路径；`dir` 传空字符串表示恢复默认目录。
    func setMusicDir(_ dir: String, move: Bool) async throws -> FolderDirResponse {
        struct Body: Encodable { let dir: String; let move: Bool }
        return try await webPut("library/folder/dir", body: Body(dir: dir, move: move))
    }

    func addExtraFolder(_ dir: String) async throws -> FolderChangedResponse {
        struct Body: Encodable { let dir: String }
        return try await webPost("library/folder/extra", body: Body(dir: dir))
    }

    func removeExtraFolder(name: String) async throws -> FolderChangedResponse {
        try await webDelete("library/folder/extra/\(encodePathComponent(name))")
    }

    /// 曲库页里要不要显示文件夹视图。
    func setFoldersEnabled(_ on: Bool) async throws -> FoldersSettingResponse {
        struct Body: Encodable { let enabled: Bool }
        return try await webPut("library/folders/setting", body: Body(enabled: on))
    }

    /// 马上扫一遍曲库。
    func startLibraryScan() async throws -> ScanStartedResponse {
        try await webPost("library/scan", body: EmptyBody())
    }

    // MARK: 连接（网页端接口：在家 / 在外地址）

    func networkState() async throws -> NetworkState {
        try await webGet("network")
    }

    /// 服务端从自己这边去试这个在外地址。
    func checkNetwork(url: String) async throws -> NetworkCheckResult {
        struct Body: Encodable { let url: String }
        return try await webPost("network/check", body: Body(url: url))
    }

    func saveHomeURL(_ url: String) async throws -> NetworkState {
        struct Body: Encodable { let url: String }
        return try await webPut("network/home", body: Body(url: url))
    }

    func clearHomeURL() async throws -> NetworkState {
        struct Body: Encodable { let empty: Bool }
        return try await webPut("network/home", body: Body(empty: true))
    }

    func saveAwayURL(
        url: String,
        clientOk: Bool,
        streamOk: Bool,
        verified: Bool,
        allowHTTP: Bool,
        forceUnverified: Bool
    ) async throws -> NetworkState {
        struct Body: Encodable {
            let url: String
            let clientOk: Bool
            let streamOk: Bool
            let verified: Bool
            let allowHttp: Bool
            let forceUnverified: Bool
        }
        return try await webPut("network/away", body: Body(
            url: url,
            clientOk: clientOk,
            streamOk: streamOk,
            verified: verified,
            allowHttp: allowHTTP,
            forceUnverified: forceUnverified
        ))
    }

    func deleteAwayURL() async throws -> NetworkState {
        try await webDelete("network/away")
    }

    // MARK: - 内部

    /// 拼一个完整地址。`path` 里的动态片段要已经过 `encodePathComponent`。
    private func url(_ path: String, query: [URLQueryItem] = []) throws -> URL {
        guard let base = config?.baseURL else { throw APIError.notConfigured }
        guard let url = URL(string: base + "/" + Self.apiPrefix + "/" + path) else {
            throw APIError.badURL(path)
        }
        guard !query.isEmpty else { return url }
        guard var components = URLComponents(url: url, resolvingAgainstBaseURL: false) else {
            throw APIError.badURL(path)
        }
        components.queryItems = query
        guard let resolved = components.url else { throw APIError.badURL(path) }
        return resolved
    }

    /// 路径片段里可能带 `:`（`online:<key>`）和 `/`（线上 key 常是 base64），
    /// 单独编码一次。`urlPathAllowed` 本身是放行 `/` 的，这里得把它摘掉，
    /// 不然片段里的斜杠会被当成路径分隔符，服务端就取不到完整的 ref。
    private func encodePathComponent(_ raw: String) -> String {
        let allowed = CharacterSet.urlPathAllowed.subtracting(CharacterSet(charactersIn: "/"))
        return raw.addingPercentEncoding(withAllowedCharacters: allowed) ?? raw
    }

    private func request(_ url: URL, method: String = "GET") -> URLRequest {
        var req = URLRequest(url: url)
        req.httpMethod = method
        for (field, value) in authHeaders {
            req.setValue(value, forHTTPHeaderField: field)
        }
        return req
    }

    /// - Parameter tokenExpiredOn401: 平时 401 就是「令牌失效」，回登录页重换；
    ///   但登录接口本身的 401 是「密码不对」，得让服务端那句中文原样透出来。
    private func send<T: Decodable>(_ req: URLRequest, as type: T.Type, tokenExpiredOn401: Bool = true) async throws -> T {
        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await session.data(for: req)
        } catch {
            throw APIError.transport(error.localizedDescription)
        }

        guard let http = response as? HTTPURLResponse else {
            throw APIError.transport("不是 HTTP 响应")
        }

        guard (200..<300).contains(http.statusCode) else {
            if http.statusCode == 401 && tokenExpiredOn401 { throw APIError.unauthorized }
            let body = try? decoder.decode(APIErrorResponse.self, from: data)
            throw APIError.http(
                status: http.statusCode,
                code: body?.error ?? "http_\(http.statusCode)",
                message: body?.message ?? "服务端返回 \(http.statusCode)"
            )
        }

        do {
            return try decoder.decode(T.self, from: data)
        } catch {
            // 把解码器原话带上：哪个类型、哪个键对不上，一眼能看出来，
            // 不然只会得到一句「读不懂服务端返回的数据」。
            throw APIError.decoding("\(String(describing: type))：\(String(describing: error))")
        }
    }

    /// 只看状态码、不解返回体。有些接口成功时压根不返回 JSON。
    private func sendVoid(_ req: URLRequest, tokenExpiredOn401: Bool = true) async throws {
        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await session.data(for: req)
        } catch {
            throw APIError.transport(error.localizedDescription)
        }
        guard let http = response as? HTTPURLResponse else {
            throw APIError.transport("不是 HTTP 响应")
        }
        guard (200..<300).contains(http.statusCode) else {
            if http.statusCode == 401 && tokenExpiredOn401 { throw APIError.unauthorized }
            let body = try? decoder.decode(APIErrorResponse.self, from: data)
            throw APIError.http(
                status: http.statusCode,
                code: body?.error ?? "http_\(http.statusCode)",
                message: body?.message ?? "服务端返回 \(http.statusCode)"
            )
        }
    }

    private func clearToken() {
        config?.token = nil
        config?.serverId = nil
        Keychain.delete(Keys.token)
        UserDefaults.standard.removeObject(forKey: Keys.serverId)
    }
}

// MARK: - 钥匙串

/// 令牌只往钥匙串放，不进 UserDefaults。
enum Keychain {

    private static let service = "trackferry.client"

    static func save(_ value: String, for account: String) {
        guard let data = value.data(using: .utf8) else { return }
        delete(account)
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecValueData as String: data,
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlock,
        ]
        SecItemAdd(query as CFDictionary, nil)
    }

    static func read(_ account: String) -> String? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne,
        ]
        var item: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess,
              let data = item as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    static func delete(_ account: String) {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]
        SecItemDelete(query as CFDictionary)
    }
}


// MARK: - 运维（批次 6）

/// `GET /api/update` 的状态（internal/update.Status 的子集）。
struct UpdateStatus: Decodable {
    let enabled: Bool?
    let current: String?
    let latest: String?
    let newer: Bool?
    let url: String?
    let notes: String?
    let published: String?
    let error: String?
    let proxy: String?
    let early: Bool?
    let installable: Bool?
}

extension APIClient {

    /// 原样取回一段 JSON（诊断包用）。
    func rawGet(_ path: String) async throws -> Data {
        let req = request(try url(path))
        let (data, response) = try await session.data(for: req)
        if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
            throw APIError.http(status: http.statusCode, code: "raw", message: "请求没成功（\(http.statusCode)）")
        }
        return data
    }

    func updateStatus() async throws -> UpdateStatus {
        try await webGet("api/update")
    }

    /// 手动触发一次服务端更新检查。
    func updateCheck() async throws -> UpdateStatus {
        var req = request(try url("api/update"), method: "POST")
        for (k, v) in authHeaders { req.setValue(v, forHTTPHeaderField: k) }
        return try await send(req, as: UpdateStatus.self)
    }

    func setUpdateProxy(_ proxy: String) async throws {
        struct Body: Encodable { let proxy: String }
        try await webPutVoid("api/update/proxy", body: Body(proxy: proxy))
    }

    /// 抢先更新：装包管理器还没升级的版本。
    func setUpdateEarly(_ on: Bool) async throws {
        struct Body: Encodable { let on: Bool }
        try await webPutVoid("api/update/early", body: Body(on: on))
    }
}
