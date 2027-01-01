import SwiftUI

// MARK: - 歌曲行

/// 一行歌：封面 + 歌名 + 歌手·专辑 + 正在播放的标记。
///
/// `number` 给了就在最前面显示序号（专辑页那种「按曲序排」的列表）。
/// `showAlbum` 决定副标题里带不带专辑名。
struct SongRow: View {

    let song: Song
    let isCurrent: Bool
    /// 序号；nil 就不显示。
    var number: Int? = nil
    var showAlbum: Bool = true
    /// 右侧的技术信息，例如 `FLAC 24bit 96k`。
    var tech: String? = nil
    /// 批量选择模式：最前面摆一个圈，封面换成序号位。
    var selecting: Bool = false
    /// 批量选择模式下这一行有没有被选上。
    var checked: Bool = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 12) {
                if selecting {
                    BatchCheckCircle(on: checked)
                }
                if let number {
                    Text("\(number)")
                        .font(.system(size: 13).monospacedDigit())
                        .foregroundStyle(TF.ink3)
                        .frame(width: 26, alignment: .trailing)
                } else {
                    CoverImage(id: song.cover ?? song.albumId, size: .small, corner: 8, find: (song.title, song.artist))
                        .frame(width: 44, height: 44)
                }

                VStack(alignment: .leading, spacing: 2) {
                    Text(song.title)
                        .font(.system(size: 15, weight: .medium))
                        .foregroundStyle(isCurrent ? TF.stone : TF.ink)
                        .lineLimit(1)
                    Text(subtitle)
                        .font(.system(size: 12))
                        .foregroundStyle(TF.ink3)
                        .lineLimit(1)
                }

                Spacer(minLength: 8)

                if let tech, !tech.isEmpty {
                    Text(tech)
                        .font(.system(size: 11))
                        .foregroundStyle(TF.ink3)
                        .lineLimit(1)
                }

                Text(tfClock(Double(song.durationMs) / 1000))
                    .font(.system(size: 12).monospacedDigit())
                    .foregroundStyle(TF.ink3)

                if isCurrent {
                    Image(systemName: "waveform")
                        .foregroundStyle(TF.stone)
                        .font(.system(size: 13))
                } else {
                    // 原作者 iOS：每行都能点的小红心。
                    FavHeart(song: song)
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 8)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private var subtitle: String {
        let parts = showAlbum ? [song.artist, song.album] : [song.artist]
        return parts.compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · ")
    }
}

/// 歌右侧那格技术信息：格式 + 位深 + 采样率，跟 PWA 的 `track-tech` 同一套写法。
func tfTechLine(_ song: Song) -> String {
    var parts: [String] = []
    if let format = song.format, !format.isEmpty { parts.append(format.uppercased()) }
    if let bits = song.bits, bits > 16, song.format?.lowercased() != "mp3" { parts.append("\(bits)bit") }
    if let rate = song.sampleRate, rate > 48000 { parts.append("\(rate / 1000)k") }
    return parts.joined(separator: " ")
}

// MARK: - 封面

/// 封面图的内存缓存：同一张封面只下载一次。
///
/// 曲库页、歌单页每次进去都要重画一遍封面墙，没有缓存的话每次都重新下载一遍，
/// 页面就一直转圈。
final class TFCoverCache {

    static let shared = TFCoverCache()

    private let store = NSCache<NSString, UIImage>()

    private init() {
        store.countLimit = 600
    }

    func image(for url: URL) -> UIImage? {
        store.object(forKey: url.absoluteString as NSString)
    }

    func put(_ image: UIImage, for url: URL) {
        store.setObject(image, forKey: url.absoluteString as NSString)
    }
}

/// 带鉴权头的封面图。
///
/// `AsyncImage` 不能自定义请求头，而 `/cover/{id}` 要 Bearer 令牌，所以自己拉。
/// 取不到就留一块灰底，不阻塞列表。
///
/// `find` 是「自己没有封面时让服务端给一张」用的（歌名 + 歌手）；
/// 平台把封面给成一整条 http 地址时，`coverURL` 会自己把它编成 `net-…`。
struct CoverImage: View {

    let id: String?
    var size: CoverSize = .medium
    var corner: CGFloat = 10
    var find: (title: String, artist: String)? = nil

    @State private var image: UIImage?

    /// 换图才重拉：编号变了，或者要找的那首歌变了。
    private var key: String {
        [id ?? "", find?.title ?? "", find?.artist ?? "", size.rawValue].joined(separator: "|")
    }

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: corner, style: .continuous)
                .fill(TF.ink.opacity(0.08))
            if let image {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFill()
            } else {
                Image(systemName: "music.note")
                    .font(.caption)
                    .foregroundStyle(TF.ink3)
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: corner, style: .continuous))
        .task(id: key) {
            await load()
        }
    }

    private func load() async {
        image = nil
        if let id, !id.isEmpty, let url = try? APIClient.shared.coverURL(id: id, size: size) {
            if let cached = TFCoverCache.shared.image(for: url) { image = cached; return }
            if let loaded = await fetch(url) { image = loaded; return }
        }
        // 自己没有封面：让服务端按歌名歌手给一张（不现去线上找，列表里不能每首都问）。
        if let find, let url = try? APIClient.shared.coverFindURL(title: find.title, artist: find.artist, size: size, quick: true) {
            if let cached = TFCoverCache.shared.image(for: url) { image = cached; return }
            if let loaded = await fetch(url) { image = loaded; return }
        }
    }

    private func fetch(_ url: URL) async -> UIImage? {
        var request = URLRequest(url: url)
        for (field, value) in APIClient.shared.authHeaders {
            request.setValue(value, forHTTPHeaderField: field)
        }
        guard let (data, response) = try? await URLSession.shared.data(for: request),
              let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode),
              let loaded = UIImage(data: data), !Task.isCancelled else { return nil }
        TFCoverCache.shared.put(loaded, for: url)
        return loaded
    }
}

// MARK: - 专辑与歌手的方块

/// 一张专辑的方块：封面 + 名字 + 歌手（目录页里还带年份）。
struct AlbumTile: View {
    let album: Album
    var showYear: Bool = false
    var width: CGFloat = 108

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            CoverImage(id: album.cover ?? album.id, size: .medium, corner: 10)
                .frame(width: width, height: width)
            Text(album.name)
                .font(.system(size: 14, weight: .medium))
                .foregroundStyle(TF.ink)
                .lineLimit(1)
            if !subtitle.isEmpty {
                Text(subtitle)
                    .font(.system(size: 12))
                    .foregroundStyle(TF.ink3)
                    .lineLimit(1)
            }
        }
    }

    private var subtitle: String {
        var parts: [String] = []
        if !album.artist.isEmpty { parts.append(album.artist) }
        if showYear, let year = album.year, year > 0 { parts.append("\(year)") }
        return parts.joined(separator: " · ")
    }
}

/// 一位歌手的方块：圆头像 + 名字 + 几首。
struct ArtistTile: View {
    let artist: Artist
    /// 固定宽度；不给就跟着外面的格子走（曲库页那排四个的歌手）。
    var width: CGFloat? = nil

    var body: some View {
        VStack(spacing: 6) {
            if let width {
                CoverImage(id: artist.cover, size: .medium, corner: width / 2, find: (artist.name, artist.name))
                    .frame(width: width, height: width)
            } else {
                CoverImage(id: artist.cover, size: .medium, corner: 999, find: (artist.name, artist.name))
                    .aspectRatio(1, contentMode: .fit)
            }
            Text(artist.name)
                .font(.system(size: 15, weight: .medium))
                .foregroundStyle(TF.ink)
                .lineLimit(1)
            Text("\(artist.tracks) 首")
                .font(.system(size: 12))
                .foregroundStyle(TF.ink3)
        }
    }
}

// MARK: - 列表的来历

/// 标题下面那一行「这列表怎么来的」，点开看歌从哪来、为什么这么排。文字由服务端统一写。
struct ListAboutView: View {
    let about: ListAbout?
    @State private var expanded = false

    var body: some View {
        if let about, !about.summary.isEmpty {
            VStack(alignment: .leading, spacing: 6) {
                Button {
                    withAnimation(.easeInOut(duration: 0.18)) { expanded.toggle() }
                } label: {
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text(about.summary)
                            .font(.system(size: 13))
                            .foregroundStyle(TF.ink2)
                            .multilineTextAlignment(.leading)
                        if let points = about.points, !points.isEmpty {
                            Text(expanded ? "收起" : "怎么来的")
                                .font(.system(size: 12))
                                .foregroundStyle(TF.stone)
                        }
                    }
                }
                .buttonStyle(.plain)
                .disabled(about.points?.isEmpty != false)

                if expanded, let points = about.points, !points.isEmpty {
                    VStack(alignment: .leading, spacing: 4) {
                        ForEach(points, id: \.self) { point in
                            HStack(alignment: .top, spacing: 6) {
                                Text("·").foregroundStyle(TF.ink3)
                                Text(point)
                                    .font(.system(size: 12))
                                    .foregroundStyle(TF.ink3)
                            }
                        }
                    }
                }
            }
        }
    }
}

// MARK: - 歌单 / 榜单里的一行

extension OnlineCandidate {
    /// 歌单或榜单里的一条线上歌，换成播放器认的候选。`key` 是它的真实身份。
    init?(entry: PlaylistEntry) {
        guard let key = entry.key, !key.isEmpty else { return nil }
        self.init(
            source: entry.source ?? "",
            origin: entry.origin,
            key: key,
            title: entry.title,
            also: nil,
            artist: entry.artist,
            durationMs: entry.durationMs,
            restricted: nil,
            note: nil,
            dead: nil,
            why: entry.why,
            album: entry.album,
            albumId: nil,
            cover: entry.cover
        )
    }
}

/// 歌单、榜单里的一个条目：曲库歌、线上歌、还是暂时放不了。
///
/// 右边那格写它「从哪来」：曲库 / 线上平台名 / 按歌名找 / 没找到。
struct EntryRow: View {

    let entry: PlaylistEntry
    /// 榜单带名次；歌单不带。
    var rank: Int? = nil
    let isCurrent: Bool
    let isBusy: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 12) {
                if let rank {
                    Text("\(rank)")
                        .font(.system(size: 13).monospacedDigit())
                        .foregroundStyle(TF.ink3)
                        .frame(width: 26, alignment: .trailing)
                }

                CoverImage(id: entry.track?.cover ?? entry.cover, size: .small, corner: 8, find: (entry.title, entry.artist))
                    .frame(width: 44, height: 44)

                VStack(alignment: .leading, spacing: 2) {
                    Text(entry.title)
                        .font(.system(size: 15, weight: .medium))
                        .foregroundStyle(isCurrent ? TF.stone : (entry.isPlayable ? TF.ink : TF.ink3))
                        .lineLimit(1)
                    Text(subtitle)
                        .font(.system(size: 12))
                        .foregroundStyle(TF.ink3)
                        .lineLimit(1)
                }

                Spacer(minLength: 8)

                if isBusy {
                    ProgressView().tint(TF.ink)
                } else if isCurrent {
                    Image(systemName: "waveform")
                        .foregroundStyle(TF.stone)
                        .font(.system(size: 13))
                } else {
                    Text(stateText)
                        .font(.system(size: 12))
                        .foregroundStyle(stateColor)
                        .lineLimit(1)
                }

                Text(tfClock(Double(entry.track?.durationMs ?? entry.durationMs ?? 0) / 1000))
                    .font(.system(size: 12).monospacedDigit())
                    .foregroundStyle(TF.ink3)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 8)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private var subtitle: String {
        var parts: [String] = []
        if !entry.artist.isEmpty { parts.append(entry.artist) }
        if let album = entry.album, !album.isEmpty { parts.append(album) }
        if let why = entry.why, !why.isEmpty { parts.append("\(why)，放的时候跳过") }
        return parts.joined(separator: " · ")
    }

    /// 线上歌显示平台名；其余显示状态词。
    private var stateText: String {
        if entry.state == "online", entry.byName != true, let source = entry.source, !source.isEmpty {
            return tfSourceLabel(source)
        }
        return entry.stateWord
    }

    private var stateColor: Color {
        switch entry.state {
        case "library": return TF.ok
        case "online": return TF.teal
        default: return TF.bad
        }
    }
}

// MARK: - 专辑详情

/// 专辑详情：按碟号、音轨号排好的歌。
///
/// 数据来自服务端的 `/api/library/albums/{id}`（带曲序、来历和上次听到哪儿）；
/// `songs` 是搜索页带过来的本地结果，先摆出来，服务器那份到了再换。
struct AlbumSongsView: View {

    let album: Album
    var songs: [Song] = []

    @ObservedObject private var player = AudioPlayerManager.shared
    @ObservedObject private var offline = OfflineManager.shared
    @Environment(\.dismiss) private var dismiss

    @State private var loaded: AlbumDetailResponse?
    @State private var errorText: String?
    @State private var shown = 50
    @State private var selecting = false
    @StateObject private var batch = TrackBatch()
    @State private var showBatchAdd = false
    /// 专辑介绍（外部资料，取不到就不显示）。
    @State private var bio: String?
    @State private var bioLoaded = false

    /// 音轨排序（原作者 iOS：「默认曲目排序 / 按歌名排序 / 按时长播放」）。
    @State private var trackSort: TrackSort = .track
    /// 长专辑的列表内搜索。
    @State private var keyword = ""
    /// 整张加入歌单。
    @State private var showAlbumAdd = false

    private var baseTracks: [Song] { loaded?.tracks ?? songs }
    private var tracks: [Song] { trackSort.sorted(baseTracks) }
    private var hit: [Song] {
        let key = keyword.trimmingCharacters(in: .whitespaces)
        guard !key.isEmpty else { return tracks }
        return tracks.filter {
            TFPinyin.matches($0.title, query: key)
                || TFPinyin.matches($0.artist, query: key)
                || TFPinyin.matches($0.album ?? "", query: key)
        }
    }
    private var visible: [Song] { Array(hit.prefix(shown)) }

    /// 合作歌手：这首歌的演唱者跟专辑艺术家不一样的那些人（原包的「合作歌手」）。
    private var collaborators: [String] {
        let main = album.artist
        var seen: Set<String> = []
        for song in tracks where !song.artist.isEmpty && song.artist != main {
            seen.insert(song.artist)
        }
        return seen.sorted()
    }

    private var totalMinutes: Int {
        // durationMs 是 Int64，初始值得写明类型，不然会被推成 Int 而对不上。
        let total = tracks.reduce(Int64(0)) { $0 + $1.durationMs }
        return Int((total + 30_000) / 60_000)
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    header

                    if let about = loaded?.about {
                        ListAboutView(about: about)
                    }

                    // 专辑介绍（PWA 的 `AlbumBio`）：默认只露三行，「展开」看全文。
                    if bioLoaded {
                        if let bio, !bio.isEmpty {
                            TFBio(text: bio)
                        } else {
                            Text("暂无专辑简介")
                                .font(.system(size: 13))
                                .foregroundStyle(TF.ink3)
                        }
                    }

                    if let resume = loaded?.resume {
                        resumeLine(resume)
                    }

                    if let errorText {
                        Text(errorText)
                            .font(.system(size: 13))
                            .foregroundStyle(TF.bad)
                    }

                    // 音轨排序 chips（对齐原作者 iOS 专辑页）。
                    if !selecting {
                        HStack(spacing: 8) {
                            SortChip(title: "默认曲目排序", on: trackSort == .track) { trackSort = .track }
                            SortChip(title: "按歌名排序", on: trackSort == .name) { trackSort = .name }
                            SortChip(title: "按时长播放", on: trackSort == .duration) { trackSort = .duration }
                            Spacer(minLength: 0)
                        }
                        .padding(.horizontal, 16)
                    }

                    // 长专辑的列表内搜索（原包的 ListSearchBar）。
                    if tracks.count > 30 && !selecting {
                        TFSearchField(placeholder: "在这张专辑里找", text: $keyword)
                            .padding(.horizontal, 16)
                    }

                    LazyVStack(spacing: 0) {
                        ForEach(Array(visible.enumerated()), id: \.element.id) { index, song in
                            HStack(spacing: 4) {
                                SongRow(
                                    song: song,
                                    isCurrent: player.current?.id == song.id,
                                    number: selecting ? nil : (song.trackNo ?? (index + 1)),
                                    showAlbum: false,
                                    tech: tfTechLine(song),
                                    selecting: selecting,
                                    checked: batch.contains(song)
                                ) {
                                    if selecting {
                                        _ = batch.toggle(song)
                                    } else {
                                        player.play(song, queue: hit)
                                    }
                                }
                                if !selecting {
                                    SongMenuButton(song: song, inQueue: hit)
                                }
                            }
                        }
                    }

                    if !keyword.trimmingCharacters(in: .whitespaces).isEmpty && hit.isEmpty {
                        Text("没有找到。")
                            .font(.system(size: 13))
                            .foregroundStyle(TF.ink3)
                            .padding(.horizontal, 16)
                    }

                    if shown < hit.count {
                        moreButton
                    }

                    if tracks.isEmpty && errorText == nil && loaded != nil {
                        Text("这张专辑还没有歌曲。")
                            .font(.system(size: 13))
                            .foregroundStyle(TF.ink3)
                            .padding(.horizontal, 16)
                    }
                }
                .padding(.bottom, 40)
            }
            .navigationTitle(album.name)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    Button(selecting ? "取消" : "选择") {
                        selecting.toggle()
                        if !selecting { batch.clear() }
                    }
                }
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button("完成") { dismiss() }
                }
            }
            .safeAreaInset(edge: .bottom) {
                if selecting {
                    BatchBar(batch: batch, page: visible, onCancel: {
                        selecting = false
                        batch.clear()
                    }, onAdd: { showBatchAdd = true })
                    .padding(.horizontal, 12)
                    .padding(.bottom, 6)
                }
            }
            .sheet(isPresented: $showBatchAdd) {
                BatchAddSheet(songs: batch.picked) {
                    selecting = false
                    batch.clear()
                }
            }
            .sheet(isPresented: $showAlbumAdd) {
                AddToPlaylistSheet(songs: tracks)
            }
        }
        .tfScheme()
        .task {
            await load()
        }
    }

    private var header: some View {
        HStack(alignment: .top, spacing: 14) {
            CoverImage(id: album.cover ?? album.id, size: .medium, corner: 12)
                .frame(width: 96, height: 96)
            VStack(alignment: .leading, spacing: 5) {
                Text(album.name)
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(TF.ink)
                    .lineLimit(2)
                if !album.artist.isEmpty {
                    Text(album.artist)
                        .font(.system(size: 14))
                        .foregroundStyle(TF.ink2)
                        .lineLimit(1)
                }
                Text(countLine)
                    .font(.system(size: 12))
                    .foregroundStyle(TF.ink3)
                if !collaborators.isEmpty {
                    Text("合作歌手：\(collaborators.joined(separator: " / "))")
                        .font(.system(size: 12))
                        .foregroundStyle(TF.ink3)
                        .lineLimit(2)
                }
                if !tracks.isEmpty {
                    Button {
                        player.play(tracks[0], queue: tracks)
                    } label: {
                        Label(loaded?.resume == nil ? "播放专辑" : "继续播放", systemImage: "play.fill")
                            .font(.system(size: 13, weight: .medium))
                            .foregroundStyle(TF.stone)
                    }
                    .buttonStyle(.plain)
                    .padding(.top, 2)
                }
            }
            Spacer(minLength: 0)
            // 整张的更多操作（对齐原作者 iOS）。
            if !tracks.isEmpty {
                Menu {
                    Button {
                        player.play(tracks[0], queue: tracks)
                    } label: {
                        Label("播放整张", systemImage: "play.circle")
                    }
                    Button {
                        player.appendToQueue(tracks.map { PlayItem.library($0) })
                    } label: {
                        Label("追加到队列", systemImage: "plus.circle")
                    }
                    Button {
                        showAlbumAdd = true
                    } label: {
                        Label("加入歌单", systemImage: "music.badge.plus")
                    }
                    Button {
                        for song in tracks { offline.download(song) }
                    } label: {
                        Label("下载整张", systemImage: "arrow.down.circle")
                    }
                } label: {
                    Image(systemName: "ellipsis")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(TF.ink2)
                        .frame(width: 32, height: 32)
                        .contentShape(Rectangle())
                }
            }
        }
        .padding(.horizontal, 16)
        .padding(.top, 12)
    }

    private var countLine: String {
        let count = tracks.isEmpty ? album.tracks : tracks.count
        var parts = ["\(count) 首，\(totalMinutes) 分钟"]
        if let y = album.year, y > 0 { parts.append("\(y)") }
        return parts.joined(separator: " · ")
    }

    private func resumeLine(_ resume: PlaylistResume) -> some View {
        HStack(spacing: 10) {
            Text("上次听到第 \(resume.index + 1) 首 · \(resume.title) · \(tfClock(Double(resume.positionMs) / 1000))")
                .font(.system(size: 12))
                .foregroundStyle(TF.ink3)
                .lineLimit(1)
            Spacer(minLength: 0)
            Button {
                guard let first = tracks.first else { return }
                player.play(first, queue: tracks)
            } label: {
                Text("从头播放")
                    .font(.system(size: 13))
                    .foregroundStyle(TF.stone)
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 16)
    }

    private var moreButton: some View {
        Button {
            shown += 50
        } label: {
            Text("更多")
                .font(.system(size: 14))
                .foregroundStyle(TF.ink2)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 12)
        }
        .buttonStyle(.plain)
    }

    private func load() async {
        do {
            loaded = try await APIClient.shared.albumDetail(id: album.id)
            errorText = nil
        } catch {
            // 本地那份已经在页上，服务器读不到不算错。
            errorText = songs.isEmpty ? ((error as? LocalizedError)?.errorDescription ?? error.localizedDescription) : nil
        }
        // 介绍是外部资料，取不到就悄悄不显示。
        bio = try? await APIClient.shared.albumBio(name: album.name, artist: album.artist)
        bioLoaded = true
    }
}

// MARK: - 歌手详情

/// 歌手详情：这位歌手的歌，还有他几张专辑。
struct ArtistSongsView: View {

    let artist: Artist
    var songs: [Song] = []

    @ObservedObject private var player = AudioPlayerManager.shared
    @Environment(\.dismiss) private var dismiss

    @State private var loaded: ArtistDetailResponse?
    @State private var errorText: String?
    @State private var keyword = ""
    @State private var shown = 50
    @State private var selectedAlbum: Album?
    @State private var selecting = false
    @StateObject private var batch = TrackBatch()
    @State private var showBatchAdd = false
    /// 歌手介绍（外部资料，取不到就不显示）。
    @State private var bio: String?
    @State private var bioLoaded = false
    /// 专辑「查看全部」面板。
    @State private var showAllAlbums = false

    private var tracks: [Song] { loaded?.tracks ?? songs }

    private var hit: [Song] {
        let key = keyword.trimmingCharacters(in: .whitespaces)
        guard !key.isEmpty else { return tracks }
        // 直接写、全拼、首字母都能命中（安卓的 PinyinSearch 同款）。
        return tracks.filter {
            TFPinyin.matches($0.title, query: key)
                || TFPinyin.matches($0.album ?? "", query: key)
        }
    }

    private var visible: [Song] { Array(hit.prefix(shown)) }

    /// 这位歌手的专辑：按歌里带的专辑编号聚出来。
    private var albums: [Album] {
        var map: [String: Album] = [:]
        for song in tracks {
            guard let id = song.albumId, let name = song.album, !name.isEmpty else { continue }
            if var existing = map[id] {
                existing = Album(id: existing.id, name: existing.name, artist: existing.artist, cover: existing.cover ?? song.cover, tracks: existing.tracks + 1, addedMs: existing.addedMs, year: existing.year ?? song.year)
                map[id] = existing
            } else {
                map[id] = Album(id: id, name: name, artist: song.artist, cover: song.cover, tracks: 1, addedMs: song.addedMs, year: song.year)
            }
        }
        return map.values.sorted { $0.tracks > $1.tracks }
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    header

                    if let errorText {
                        Text(errorText)
                            .font(.system(size: 13))
                            .foregroundStyle(TF.bad)
                            .padding(.horizontal, 16)
                    }

                    // 歌手介绍（PWA 的 `ArtistBio`）：默认三行，可展开。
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

                    if !albums.isEmpty {
                        TFSectionHead(title: "专辑", count: "\(albums.count)", more: albums.count > 9 ? "查看全部" : nil) {
                            showAllAlbums = true
                        }
                            .padding(.horizontal, 16)
                        // 跟 PWA 的 `.album-grid` 一样：歌手的专辑一排三张往下排，不横着滑。
                        LazyVGrid(columns: [GridItem(.flexible(), spacing: 14), GridItem(.flexible(), spacing: 14), GridItem(.flexible(), spacing: 14)], spacing: 18) {
                            ForEach(albums) { album in
                                Button {
                                    selectedAlbum = album
                                } label: {
                                    AlbumTile(album: album, showYear: true)
                                }
                                .buttonStyle(.plain)
                            }
                        }
                        .padding(.horizontal, 16)
                    }

                    TFSectionHead(title: "歌曲", count: "\(tracks.count)")
                        .padding(.horizontal, 16)

                    if tracks.isEmpty && errorText == nil && loaded != nil {
                        Text("还没有这位歌手的歌曲。")
                            .font(.system(size: 13))
                            .foregroundStyle(TF.ink3)
                            .padding(.horizontal, 16)
                    }

                    if tracks.count > 30 {
                        TFSearchField(placeholder: "在\(artist.name)的歌里找", text: $keyword)
                            .padding(.horizontal, 16)
                    }

                    LazyVStack(spacing: 0) {
                        ForEach(visible) { song in
                            HStack(spacing: 4) {
                                SongRow(
                                    song: song,
                                    isCurrent: player.current?.id == song.id,
                                    tech: tfTechLine(song),
                                    selecting: selecting,
                                    checked: batch.contains(song)
                                ) {
                                    if selecting {
                                        _ = batch.toggle(song)
                                    } else {
                                        player.play(song, queue: hit)
                                    }
                                }
                                if !selecting {
                                    SongMenuButton(song: song, inQueue: hit)
                                }
                            }
                        }
                    }

                    if !keyword.trimmingCharacters(in: .whitespaces).isEmpty && hit.isEmpty {
                        Text("没有找到。")
                            .font(.system(size: 13))
                            .foregroundStyle(TF.ink3)
                            .padding(.horizontal, 16)
                    }

                    if shown < hit.count {
                        Button {
                            shown += 50
                        } label: {
                            Text("更多")
                                .font(.system(size: 14))
                                .foregroundStyle(TF.ink2)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 12)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.bottom, 40)
            }
            .navigationTitle(artist.name)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    Button(selecting ? "取消" : "选择") {
                        selecting.toggle()
                        if !selecting { batch.clear() }
                    }
                }
                ToolbarItem(placement: .navigationBarTrailing) {
                    HStack(spacing: 14) {
                        // 原作者 iOS：详情页可以一键回到曲库首页。
                        Button {
                            dismiss()
                            NotificationCenter.default.post(name: .trackFerryGotoLibrary, object: nil)
                        } label: {
                            Image(systemName: "books.vertical")
                                .font(.system(size: 15))
                        }
                        Button("完成") { dismiss() }
                    }
                }
            }
            .safeAreaInset(edge: .bottom) {
                if selecting {
                    BatchBar(batch: batch, page: visible, onCancel: {
                        selecting = false
                        batch.clear()
                    }, onAdd: { showBatchAdd = true })
                    .padding(.horizontal, 12)
                    .padding(.bottom, 6)
                }
            }
            .sheet(isPresented: $showBatchAdd) {
                BatchAddSheet(songs: batch.picked) {
                    selecting = false
                    batch.clear()
                }
            }
        }
        .tfScheme()
        .task {
            do {
                loaded = try await APIClient.shared.artistDetail(name: artist.name)
                errorText = nil
            } catch {
                errorText = songs.isEmpty ? ((error as? LocalizedError)?.errorDescription ?? error.localizedDescription) : nil
            }
            // 介绍是外部资料，取不到就悄悄不显示，不算页面错误。
            bio = try? await APIClient.shared.artistBio(name: artist.name)
            bioLoaded = true
        }
        .sheet(item: $selectedAlbum) { album in
            AlbumSongsView(album: album, songs: tracks.filter { $0.albumId == album.id })
        }
        .sheet(isPresented: $showAllAlbums) {
            AlbumGridSheet(albums: albums)
        }
    }

    private var header: some View {
        HStack(alignment: .top, spacing: 14) {
            CoverImage(id: loaded?.artist?.cover ?? artist.cover, size: .medium, corner: 48, find: (artist.name, artist.name))
                .frame(width: 96, height: 96)
            VStack(alignment: .leading, spacing: 5) {
                Text(artist.name)
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(TF.ink)
                    .lineLimit(2)
                Text("歌曲 \(tracks.count) 首　专辑 \(albums.count) 张")
                    .font(.system(size: 12))
                    .foregroundStyle(TF.ink3)
                if !tracks.isEmpty {
                    Button {
                        player.play(tracks[0], queue: tracks)
                    } label: {
                        Label("播放这个歌手", systemImage: "play.fill")
                            .font(.system(size: 13, weight: .medium))
                            .foregroundStyle(TF.stone)
                    }
                    .buttonStyle(.plain)
                    .padding(.top, 2)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 16)
        .padding(.top, 12)
    }
}

// MARK: - 缺歌清单

/// 最近在线放过、曲库还没有的歌。补进曲库后自动消失。
struct MissingSongsView: View {

    @Environment(\.dismiss) private var dismiss

    @State private var songs: [MissingSong] = []
    @State private var isLoading = false
    @State private var errorText: String?

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    Text("最近在线放过、曲库还没有的歌。补进曲库后自动消失。")
                        .font(.system(size: 14))
                        .foregroundStyle(TF.ink2)
                        .padding(.horizontal, 16)

                    if let errorText {
                        Text(errorText)
                            .font(.system(size: 13))
                            .foregroundStyle(TF.bad)
                            .padding(.horizontal, 16)
                    }

                    if isLoading && songs.isEmpty {
                        ProgressView("正在读取…")
                            .tint(TF.ink)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 40)
                    } else if songs.isEmpty {
                        Text("没有缺歌。")
                            .font(.system(size: 13))
                            .foregroundStyle(TF.ink3)
                            .padding(.horizontal, 16)
                    } else {
                        LazyVStack(spacing: 0) {
                            ForEach(songs) { song in
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(song.title)
                                        .font(.system(size: 15, weight: .medium))
                                        .foregroundStyle(TF.ink)
                                        .lineLimit(1)
                                    Text(subtitle(song))
                                        .font(.system(size: 12))
                                        .foregroundStyle(TF.ink3)
                                        .lineLimit(2)
                                }
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(.horizontal, 16)
                                .padding(.vertical, 9)
                            }
                        }
                    }
                }
                .padding(.top, 12)
                .padding(.bottom, 40)
            }
            .navigationTitle("缺歌清单")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button("完成") { dismiss() }
                }
            }
        }
        .tfScheme()
        .task { await load() }
        .refreshable { await load() }
    }

    private func subtitle(_ song: MissingSong) -> String {
        var parts: [String] = [song.artist.isEmpty ? "没有歌手信息" : song.artist]
        if song.plays > 0 { parts.append("放过 \(song.plays) 次") }
        if song.lastMs > 0 { parts.append(tfDay(song.lastMs)) }
        if let lists = song.lists, !lists.isEmpty {
            parts.append("在网易云歌单\(lists.map { "“\($0)”" }.joined())里")
        }
        return parts.joined(separator: "　")
    }

    private func load() async {
        isLoading = true
        errorText = nil
        do {
            songs = try await APIClient.shared.missingSongs()
        } catch {
            errorText = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
        }
        isLoading = false
    }
}

// MARK: - 小工具

/// 毫秒时间戳 → 「今天」/「昨天」/「12 月 3 日」。
func tfDay(_ ms: Int64) -> String {
    let date = Date(timeIntervalSince1970: Double(ms) / 1000)
    let calendar = Calendar.current
    if calendar.isDateInToday(date) { return "今天" }
    if calendar.isDateInYesterday(date) { return "昨天" }
    let formatter = DateFormatter()
    formatter.locale = Locale(identifier: "zh_CN")
    formatter.dateFormat = calendar.component(.year, from: date) == calendar.component(.year, from: Date())
        ? "M月d日"
        : "yyyy年M月d日"
    return formatter.string(from: date)
}

/// 简介短文（PWA 的 ArtistBio / AlbumBio）：默认只露三行，超出了给一个「展开 / 收起」。
struct TFBio: View {

    let text: String

    @State private var expanded = false
    @State private var truncatable = false

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(text)
                .font(.system(size: 13))
                .foregroundStyle(TF.ink2)
                .lineSpacing(4)
                .multilineTextAlignment(.leading)
                .lineLimit(expanded ? nil : 3)
                .background(
                    // 量一下截断前后高度差：有差才有「展开」按钮。
                    Text(text)
                        .font(.system(size: 13))
                        .lineSpacing(4)
                        .fixedSize(horizontal: false, vertical: true)
                        .hidden()
                        .onReadSize { full in
                            // 粗判：三行 13pt + 行距约 60pt，超过才算被截断。
                            truncatable = full.height > 62
                        }
                )

            if truncatable {
                Button {
                    withAnimation(.easeOut(duration: 0.2)) { expanded.toggle() }
                } label: {
                    Text(expanded ? "收起" : "展开")
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(TF.stone)
                }
                .buttonStyle(.plain)
            }
        }
    }
}

extension View {
    /// 拿到视图自身尺寸的轻量回调。
    func onReadSize(_ handler: @escaping (CGSize) -> Void) -> some View {
        background(
            GeometryReader { g in
                Color.clear.preference(key: TFViewSizeKey.self, value: g.size)
            }
        )
        .onPreferenceChange(TFViewSizeKey.self) { handler($0) }
    }
}

private struct TFViewSizeKey: PreferenceKey {
    static var defaultValue: CGSize = .zero
    static func reduce(value: inout CGSize, nextValue: () -> CGSize) { value = nextValue() }
}


/// 歌行右侧的「…」菜单（对齐原作者 iOS 的 SongOptionList）：
/// 插播 / 收藏这首歌 / 从所有收藏位置移除 / 加入歌单。
struct SongMenuButton: View {

    let song: Song
    /// 当前列表（插播时把这首排到当前歌后面）。
    var inQueue: [Song] = []
    /// 在歌单里用：给了就在菜单里多一个「从歌单移除」。
    var listId: String? = nil
    var entryRef: String? = nil
    var onRemoved: (() -> Void)? = nil

    @ObservedObject private var player = AudioPlayerManager.shared
    @ObservedObject private var offline = OfflineManager.shared
    @State private var favOverride: Bool?
    @State private var favBusy = false
    @State private var showAdd = false
    @State private var showSearch = false
    @State private var searchPreset = ""
    @State private var showComments = false
    @State private var commentItems: [CommentItem] = []
    @State private var commentMatched: String? = nil
    @State private var commentsBusy = false
    @State private var showMV = false
    @State private var removeBusy = false
    @State private var showDetail = false

    private var isFav: Bool { favOverride ?? (song.favorite == true) }

    var body: some View {
        Menu {
            Button {
                player.enqueueNext(.library(song))
            } label: {
                Label("插播", systemImage: "text.line.first.and.arrow.forward")
            }

            Button {
                Task { await toggleFav() }
            } label: {
                Label(isFav ? "从所有收藏位置移除" : "收藏这首歌",
                      systemImage: isFav ? "heart.slash" : "heart")
            }
            .disabled(favBusy)

            Button {
                showAdd = true
            } label: {
                Label("加入歌单", systemImage: "music.badge.plus")
            }

            Button {
                searchPreset = song.title
                showSearch = true
            } label: {
                Label("找其它版本", systemImage: "arrow.triangle.2.circlepath")
            }

            Button {
                searchPreset = song.artist
                showSearch = true
            } label: {
                Label("搜这位歌手", systemImage: "person.crop.circle.badge.plus")
            }

            Button {
                Task { await loadComments() }
            } label: {
                Label(commentsBusy ? "热评加载中…" : "热评", systemImage: "text.bubble")
            }
            .disabled(commentsBusy)

            Button {
                showMV = true
            } label: {
                Label("MV", systemImage: "play.rectangle")
            }

            Button {
                showDetail = true
            } label: {
                Label("歌曲详情", systemImage: "info.circle")
            }

            if offline.isOffline(APIClient.ref(for: song)) {
                Label("已离线", systemImage: "arrow.down.circle.fill")
            } else {
            Button {
                offline.download(song)
            } label: {
                Label("下载这首歌", systemImage: "arrow.down.circle")
            }
            }

            // 5.4 排除随机。
            if ClientPlayPrefs.shared.excludedRandom.contains(song.id) {
                Button {
                    ClientPlayPrefs.shared.excludedRandom.remove(song.id)
                } label: {
                    Label("重新参与随机", systemImage: "shuffle.circle")
                }
            } else {
                Button {
                    ClientPlayPrefs.shared.excludedRandom.insert(song.id)
                } label: {
                    Label("不参与随机", systemImage: "shuffle")
                }
            }

            if listId != nil && entryRef != nil {
                Button(role: .destructive) {
                    Task { await removeFromList() }
                } label: {
                    Label("从歌单移除", systemImage: "minus.circle")
                }
                .disabled(removeBusy)
            }
        } label: {
            Image(systemName: "ellipsis")
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(TF.ink3)
                .frame(width: 30, height: 30)
                .contentShape(Rectangle())
        }
        .sheet(isPresented: $showAdd) {
            AddToPlaylistSheet(songs: [song])
        }
        .sheet(isPresented: $showSearch) {
            SearchView(initialText: searchPreset)
        }
        .sheet(isPresented: $showComments) {
            CommentsSheet(items: commentItems, matched: commentMatched)
        }
        .sheet(isPresented: $showMV) {
            MVSheet(trackID: song.id, songTitle: song.title)
        }
        .sheet(isPresented: $showDetail) {
            SongPageView(song: song)
        }
    }

    private func loadComments() async {
        commentsBusy = true
        defer { commentsBusy = false }
        let page = try? await APIClient.shared.comments(
            title: song.title,
            artist: song.artist,
            online: player.onlineKey(for: song)
        )
        commentItems = page?.items ?? []
        commentMatched = page?.matched
        showComments = true
    }

    private func removeFromList() async {
        guard let listId, let entryRef else { return }
        removeBusy = true
        do {
            try await APIClient.shared.removeFromList(id: listId, ref: entryRef)
            onRemoved?()
        } catch {
            // 失败就留在原地，下一轮刷新可见。
        }
        removeBusy = false
    }

    private func toggleFav() async {
        favBusy = true
        defer { favBusy = false }
        let on = !isFav
        do {
            let online = player.onlineKey(for: song)
            let ok: Bool
            if let online {
                ok = try await APIClient.shared.setFavorite(online: online, on: on)
            } else {
                ok = try await APIClient.shared.setFavorite(trackID: song.id, on: on)
            }
            if ok { favOverride = on }
        } catch {
            favOverride = isFav
        }
    }
}

/// 歌行右侧的小红心：已收藏实心，没收藏空心态；点了直接翻状态（乐观更新）。
struct FavHeart: View {

    let song: Song

    @ObservedObject private var player = AudioPlayerManager.shared
    @State private var fav = false
    @State private var busy = false

    init(song: Song) {
        self.song = song
        _fav = State(initialValue: song.favorite == true)
    }

    var body: some View {
        Button {
            Task { await toggle() }
        } label: {
            Image(systemName: fav ? "heart.fill" : "heart")
                .font(.system(size: 12))
                .foregroundStyle(fav ? TF.heart : TF.ink3.opacity(0.55))
                .frame(width: 24, height: 24)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(busy)
        .accessibilityLabel(fav ? "取消收藏" : "收藏")
    }

    private func toggle() async {
        busy = true
        defer { busy = false }
        let on = !fav
        fav = on // 先翻状态，失败了再翻回来。
        do {
            let online = player.onlineKey(for: song)
            let ok: Bool
            if let online {
                ok = try await APIClient.shared.setFavorite(online: online, on: on)
            } else {
                ok = try await APIClient.shared.setFavorite(trackID: song.id, on: on)
            }
            if !ok { fav = !on }
        } catch {
            fav = !on
        }
    }
}

/// 排序小胶囊。
struct SortChip: View {
    let title: String
    let on: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 12, weight: on ? .semibold : .regular))
                .foregroundStyle(on ? TF.stone : TF.ink3)
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .background(
                    Capsule().fill(on ? TF.ink.opacity(0.10) : Color.clear)
                )
                .tfGlass(corner: 15, stroke: on ? 0.18 : 0.10)
        }
        .buttonStyle(.plain)
    }
}


/// 专辑页音轨排序（原作者 iOS 的「默认曲目排序 / 按歌名排序 / 按时长播放」）。
enum TrackSort {
    case track, name, duration

    func sorted(_ songs: [Song]) -> [Song] {
        switch self {
        case .track:
            return songs
        case .name:
            return songs.sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
        case .duration:
            return songs.sorted { $0.durationMs > $1.durationMs }
        }
    }
}


/// 歌手页「查看全部专辑」：跟曲库首页同款的三列网格。
struct AlbumGridSheet: View {
    let albums: [Album]
    @Environment(\.dismiss) private var dismiss
    @State private var keyword = ""

    private var hit: [Album] {
        let key = keyword.trimmingCharacters(in: .whitespaces)
        guard !key.isEmpty else { return albums }
        return albums.filter { TFPinyin.matches($0.name, query: key) || TFPinyin.matches($0.artist, query: key) }
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                LazyVGrid(columns: [GridItem(.flexible(), spacing: 14), GridItem(.flexible(), spacing: 14), GridItem(.flexible(), spacing: 14)], spacing: 18) {
                    ForEach(hit) { album in
                        AlbumTile(album: album, showYear: true)
                    }
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 14)
                if hit.isEmpty {
                    Text("没有找到。")
                        .font(.system(size: 13))
                        .foregroundStyle(TF.ink3)
                        .padding(.top, 30)
                }
            }
            .navigationTitle("全部专辑（\(albums.count)）")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button("完成") { dismiss() }
                }
            }
            .safeAreaInset(edge: .top) {
                if albums.count > 12 {
                    TFSearchField(placeholder: "找一张专辑", text: $keyword)
                        .padding(.horizontal, 16)
                        .padding(.bottom, 8)
                }
            }
        }
        .tfScheme()
    }
}
