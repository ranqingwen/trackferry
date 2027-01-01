import Foundation

// MARK: - 曲库状态

/// `GET /api/library` 里 `library` 那一项：曲库现在有多少歌、是不是正在扫。
struct LibraryStatus: Decodable {
    let running: Bool
    /// 这次扫描已经看过的文件数；扫描中用它当标题。
    let seen: Int
    let tracks: Int
    let artists: Int
}

/// 曲库的来源。`order` 是开着的来源按先后排的，`files` 指「音乐文件夹」。
struct LibrarySources: Decodable {
    let order: [String]?
    let servers: [LibraryServerRef]?
    /// 飞牛音乐开没开。
    let feiniu: Bool?
    /// 音乐文件夹开没开。
    let folder: Bool?
    /// 飞牛音乐连上没有。
    let linked: Bool?
    /// 音乐文件夹现在能不能开；不能开时 folderWhy 说原因。
    let folderAllowed: Bool?
    let folderWhy: String?
}

struct LibraryServerRef: Decodable, Hashable {
    let kind: String
    let name: String
    /// 连上没有；没连上就不能开。
    let linked: Bool?
    let on: Bool?
}

/// `GET /api/library` 的返回。页面只用得上这几项，其余键解码时自动忽略。
struct LibraryStatusResponse: Decodable {
    let library: LibraryStatus
    let use: LibrarySources?
    let foldersEnabled: Bool?
    let foldersAvailable: Bool?
    /// 音乐文件夹的体检结果。
    let folder: MusicFolderCheck?
    /// 设置里写的那条路径；空表示用默认目录。
    let folderConfiguredDir: String?
    /// 实际在用的路径。
    let folderMainDir: String?
    /// 额外加进来的文件夹。
    let folderExtra: [ExtraFolderState]?
}

// MARK: - 曲库首页的书架

/// `GET /api/library/shelf`：首页那几栏的素材。
///
/// `wall` 是那面可以「换一批」的专辑墙，`newest` 是「新到的专辑」，`artists` 是歌手栏。
/// 三个都可能为空（曲库还小，或者正在扫描）。
struct Shelf: Decodable {
    let newest: [Album]?
    let wall: [Album]?
    let artists: [Artist]?
    let favorites: [Song]?
    let picks: [Song]?
    /// 这一轮随手翻到的歌一共几首。
    let round: Int?
    /// 曲库里一共几张专辑。
    let albums: Int
}

/// `GET /api/library/wall`：只重抽那面专辑墙。
struct WallResponse: Decodable {
    let wall: [Album]
}

// MARK: - 目录（全部歌手 / 全部专辑 / 全部歌曲）

/// 一页目录。服务端一页 50 条。
struct CatalogPage<Item: Decodable>: Decodable {
    let items: [Item]
    let page: Int
    let pages: Int
    let total: Int
}

enum CatalogKind: String, CaseIterable, Hashable {
    case artists
    case albums
    case tracks

    var title: String {
        switch self {
        case .artists: return "歌手"
        case .albums: return "专辑"
        case .tracks: return "歌曲"
        }
    }

    var unit: String {
        switch self {
        case .artists: return "位歌手"
        case .albums: return "张专辑"
        case .tracks: return "首歌"
        }
    }

    /// 这一类能按什么排。
    var sorts: [CatalogSort] {
        switch self {
        case .artists: return [.tracks, .name]
        case .albums: return [.added, .year, .tracks, .name]
        case .tracks: return [.added, .name]
        }
    }
}

enum CatalogSort: String, Hashable {
    case added
    case tracks
    case name
    case year

    var label: String {
        switch self {
        case .added: return "最近收录"
        case .tracks: return "歌曲数最多"
        case .name: return "名称顺序"
        case .year: return "发行时间"
        }
    }
}

// MARK: - 专辑与歌手详情

/// `GET /api/library/albums/{id}`。
struct AlbumDetailResponse: Decodable {
    let album: Album
    let tracks: [Song]
    let listening: PlaylistListening?
    let randomExcluded: Bool?
    let resume: PlaylistResume?
    let about: ListAbout?
}

/// `GET /api/library/artist?name=`。
///
/// ⚠ 这里的 `artist` 只有 `name` 和 `cover` 两项（服务端现拼的），**不是**曲库目录里那个
/// 带 `tracks` 的 `Artist`，直接用 `Artist` 解会整批失败。
struct ArtistDetailResponse: Decodable {
    let artist: ArtistRef?
    let tracks: [Song]?
}

/// 歌手详情里附带的那个头像条目。
struct ArtistRef: Decodable {
    let name: String
    let cover: String?
}

// MARK: - 缺歌

/// `GET /api/library/missing`：最近在线放过、曲库还没有的歌。
struct MissingSong: Decodable, Identifiable, Hashable {
    let title: String
    let artist: String
    let plays: Int
    let lastMs: Int64
    /// 曲库其实已经有了（只是没认出来）。
    let owned: Bool
    /// 在哪些网易云歌单里。
    let lists: [String]?

    var id: String { "\(title)|\(artist)" }
}

struct MissingResponse: Decodable {
    let songs: [MissingSong]
}

// MARK: - 网易云账号里的歌单

/// `GET /api/lists/netease/mine`：网易云账号里的歌单。
///
/// `followed` 是它同步到这台机器之后的本地编号；没有就说明还没同步过。
struct NeteaseMineList: Decodable, Identifiable, Hashable {
    let id: String
    let name: String
    let cover: String?
    let count: Int
    let liked: Bool?
    let owner: String?
    let mine: Bool?
    let followed: String?

    /// 「我喜欢的音乐」在网易云里没有真名，各端都显示这个。
    var displayName: String { liked == true ? "我喜欢的音乐" : name }
}

struct NeteaseMineResponse: Decodable {
    let lists: [NeteaseMineList]
}

// MARK: - 列表的通用零件

/// 一个列表现在有多少首、其中曲库/线上/暂不可播各占多少。
struct ListSummary: Decodable, Hashable {
    let total: Int
    let library: Int
    let online: Int
    let missing: Int
    /// `online` 里只知道歌名、要到开着的音源上按歌名找的那几首。
    let byName: Int
}

/// 列表的来历：一行摘要，点开看歌从哪来、为什么这么排。文字由服务端统一写。
/// （类型本身在 `ChartModels.swift` 里，榜单和歌单共用同一份。）

/// 一个列表的播放规则，全家共用。
struct PlaylistListening: Decodable, Hashable {
    let ordered: Bool
    let remember: Bool
    let byTitle: Bool
}

/// 上次听到哪一首、听到哪儿。
struct PlaylistResume: Decodable, Hashable {
    let ref: String
    let trackId: Int64?
    let online: String?
    let title: String
    let positionMs: Int64
    let index: Int
    let recursive: Bool?
}

/// 歌单的管理者。指定了之后，家里其他人只能听、不能改。
struct ListManager: Codable, Hashable, Identifiable {
    let id: Int64
    let name: String
}

/// 歌单存在哪儿（本地、或者哪一台曲库服务器）。
struct PlaylistSource: Decodable, Hashable, Identifiable {
    let id: String
    let name: String
    let canCreate: Bool?
}

/// `GET /api/library/playlists` 的返回。
struct PlaylistsResponse: Decodable {
    let playlists: [PlaylistInfo]
    let linked: Bool?
    let writable: Bool?
}
