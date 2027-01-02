import SwiftUI

/// 点开一张歌单时要带走的东西：编号、名字、封面。
struct OpenedList: Identifiable, Hashable {
    let id: String
    let name: String
    /// 封面：本地歌单是编号，网易云歌单可能是平台给的一整条地址。
    let cover: String?
}

/// 歌单页看哪一边：全部、网易云账号里的、留在这边的本地歌单。
enum ListsPick: String, CaseIterable, Hashable {
    case all
    case netease
    case local

    var label: String {
        switch self {
        case .all: return "全部歌单"
        case .netease: return "网易云歌单"
        case .local: return "本地歌单"
        }
    }

    var hint: String {
        switch self {
        case .all: return "网易云账号里的歌单，和留在这边的本地歌单，点开就是它的曲目。"
        case .netease: return "网易云账号里的歌单，点开就是它的曲目。"
        case .local: return "留在这台机器上的歌单，点开就是它的曲目。"
        }
    }

    var empty: String {
        switch self {
        case .all: return "还没有歌单。"
        case .netease: return "这个账号还没有歌单。"
        case .local: return "还没有本地歌单。在曲库或播放页把歌加入歌单时，可以新建一张。"
        }
    }
}

/// 歌单页那份列表的缓存：再进页面先拿它画出来，后台再问一遍。
final class PlaylistsCache: ObservableObject {

    static let shared = PlaylistsCache()

    @Published var mine: [NeteaseMineList] = []
    @Published var local: [PlaylistInfo] = []
    @Published var mineLoaded = false
    @Published var localLoaded = false
    /// 上一次问成功是什么时候。
    @Published var at = Date.distantPast

    private init() {}
}

/// 「歌单」页。
///
/// 版式跟 PWA 手机端的 `PlaylistsPage` 一致：播放到胶囊 → 大标题带数量 → 一句说明
/// → 三个页签（全部 / 网易云 / 本地）+ 右边的刷新或新建 → 找歌单 → 三列封面网格。
struct PlaylistsView: View {

    @State private var pick: ListsPick = .all
    @ObservedObject private var cache = PlaylistsCache.shared
    @State private var mineError: String?
    @State private var localError: String?
    @State private var busy = ""
    @State private var keyword = ""
    @State private var shown = 24
    @State private var opened: OpenedList?
    @State private var showOutputs = false

    private var mine: [NeteaseMineList] { cache.mine }
    private var local: [PlaylistInfo] { cache.local }
    private var mineLoaded: Bool { cache.mineLoaded }
    private var localLoaded: Bool { cache.localLoaded }

    @State private var showNew = false
    @State private var newName = ""
    @State private var newError: String?
    @State private var isCreating = false

    /// 「···」里的导入导出。
    @State private var showImport = false
    @State private var exported: ExportedFile?
    @State private var exporting = false
    @State private var transferError: String?

    /// 网格里的一格。
    private struct Row: Identifiable {
        let id: String
        let name: String
        let count: Int
        let cover: String?
        /// 数量后面那一截：「　网易云」/「　已同步」/「　本地」/「　网易云副本」。
        let note: String
        /// 网易云账号里的那张的编号；本地歌单是 nil。
        let mineID: String?
        /// 网易云那张的「我喜欢的音乐」标记。
        let liked: Bool
        /// 已经同步到本机后的本地编号。
        let followed: String?
        /// 本地歌单的编号；网易云那张是 nil。
        let guid: String?
    }

    // MARK: 取数与拼行

    private var mineRows: [Row] {
        mine.map { item in
            Row(
                id: "n:\(item.id)",
                name: item.displayName,
                count: item.count,
                cover: item.cover,
                note: pick == .all ? "　网易云" : (item.followed?.isEmpty == false ? "　已同步" : ""),
                mineID: item.id,
                liked: item.liked == true,
                followed: item.followed,
                guid: nil
            )
        }
    }

    private var localRows: [Row] {
        local.map { item in
            Row(
                id: "h:\(item.guid)",
                name: item.name,
                count: item.trackCount,
                cover: item.coverId,
                note: pick == .all ? "　本地" : (item.kind == "mirror" ? "　网易云副本" : ""),
                mineID: nil,
                liked: false,
                followed: nil,
                guid: item.guid
            )
        }
    }

    /// 「全部」里同一个歌单不摆两遍：已经同步到本机的，上面那张账号里的歌单就是它。
    private var rows: [Row] {
        let key = keyword.trimmingCharacters(in: .whitespaces).lowercased()
        let base: [Row]
        switch pick {
        case .netease:
            base = mineRows
        case .local:
            base = localRows
        case .all:
            let synced = Set(mine.compactMap { $0.followed })
            base = mineRows + localRows.filter { row in
                guard let guid = row.guid else { return true }
                return !synced.contains(guid)
            }
        }
        guard !key.isEmpty else { return base }
        // 歌单名也支持全拼 / 首字母搜。
        return base.filter { TFPinyin.matches($0.name, query: key) }
    }

    private var total: Int? {
        switch pick {
        case .netease: return mineLoaded ? mine.count : nil
        case .local: return localLoaded ? local.count : nil
        case .all:
            guard mineLoaded, localLoaded else { return nil }
            let synced = Set(mine.compactMap { $0.followed })
            return mine.count + localRows.filter { row in
                guard let guid = row.guid else { return true }
                return !synced.contains(guid)
            }.count
        }
    }

    private var ready: Bool {
        switch pick {
        case .netease: return mineLoaded
        case .local: return localLoaded
        case .all: return mineLoaded && localLoaded
        }
    }

    private var failed: Bool {
        switch pick {
        case .netease: return mineError != nil
        case .local: return localError != nil
        case .all: return mineError != nil || localError != nil
        }
    }

    // MARK: 版面

    var body: some View {
        NavigationStack {
        FoldedScroll(tab: .playlists) {
            VStack(alignment: .leading, spacing: 14) {
                TFScrollTopAnchor.anchorView
                TFPill(icon: "display", label: "播放到", value: "本机") {
                    showOutputs = true
                }

                TFPageTitle(text: "歌单", count: (total ?? 0) > 0 ? "\(total ?? 0) 个" : nil)

                Text(pick.hint)
                    .font(.system(size: 14))
                    .foregroundStyle(TF.ink2)

                bar

                if pick != .local, let mineError {
                    Text(mineError)
                        .font(.system(size: 13))
                        .foregroundStyle(TF.bad)
                }
                if pick != .netease, let localError {
                    Text(localError)
                        .font(.system(size: 13))
                        .foregroundStyle(TF.bad)
                }
                if let transferError {
                    Text(transferError)
                        .font(.system(size: 13))
                        .foregroundStyle(TF.bad)
                }

                if (total ?? 0) > 12 {
                    TFSearchField(placeholder: "找歌单", text: $keyword)
                }

                if !ready && !failed {
                    ProgressView("正在读取歌单…")
                        .tint(TF.ink)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 40)
                } else if rows.isEmpty {
                    Text(keyword.trimmingCharacters(in: .whitespaces).isEmpty ? pick.empty : "没有叫这个名字的歌单。")
                        .font(.system(size: 13))
                        .foregroundStyle(TF.ink3)
                } else {
                    grid
                    if rows.count > shown {
                        Button {
                            shown += 24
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
            }
            .padding(.horizontal, 16)
            .padding(.top, 8)
            .padding(.bottom, 150)
        }
        .task { await load() }
        .refreshable { await load(force: true) }
        .tfNavHidden()
        .tfSwipeBack()
        .tfPushItem($opened) { item in
            PlaylistDetailView(opened: item, pushed: true)
        }
        .sheet(isPresented: $showOutputs) { OutputPickerSheet() }
        .sheet(isPresented: $showImport) { ImportPlaylistSheet() }
        .sheet(item: $exported) { file in ShareSheet(items: [file.url]) }
        .alert("新建歌单", isPresented: $showNew) {
            TextField("歌单名称", text: $newName)
            Button("取消", role: .cancel) {}
            Button("新建") { Task { await create() } }
        } message: {
            Text(newError ?? "留在这台机器上，全家共用。")
        }
        }
    }

    private var bar: some View {
        HStack(spacing: 18) {
            ForEach(ListsPick.allCases, id: \.self) { item in
                Button {
                    guard item != pick else { return }
                    pick = item
                    keyword = ""
                    shown = 24
                } label: {
                    VStack(spacing: 6) {
                        Text(item.label)
                            .font(.system(size: 15, weight: pick == item ? .semibold : .regular))
                            .foregroundStyle(pick == item ? TF.stone : TF.ink2)
                            .lineLimit(1)
                            .fixedSize(horizontal: true, vertical: false)
                        Rectangle()
                            .fill(pick == item ? TF.stone : Color.clear)
                            .frame(height: 2)
                    }
                }
                .buttonStyle(.plain)
            }

            Spacer(minLength: 0)

            if pick == .local {
                Button {
                    newName = ""
                    newError = nil
                    showNew = true
                } label: {
                    Text("新建歌单")
                        .font(.system(size: 14))
                        .foregroundStyle(TF.ink2)
                }
                .buttonStyle(.plain)
            } else {
                Button {
                    Task { await loadMine() }
                } label: {
                    if busy == "refresh" {
                        ProgressView().tint(TF.ink).frame(width: 16, height: 16)
                    } else {
                        Text("刷新")
                            .font(.system(size: 14))
                            .foregroundStyle(TF.ink2)
                    }
                }
                .buttonStyle(.plain)
                .disabled(!busy.isEmpty)
            }

            Menu {
                Button {
                    showImport = true
                } label: {
                    Label("导入歌单", systemImage: "square.and.arrow.down")
                }
                Button {
                    Task { await exportAll() }
                } label: {
                    Label("导出全部歌单", systemImage: "square.and.arrow.up")
                }
                .disabled(exporting)
            } label: {
                if exporting {
                    ProgressView().tint(TF.ink).frame(width: 28, height: 28)
                } else {
                    Image(systemName: "ellipsis")
                        .font(.system(size: 16, weight: .medium))
                        .foregroundStyle(TF.ink2)
                        .frame(width: 28, height: 28)
                }
            }
        }
    }

    /// 把能导的歌单全部打成一个 zip，交给分享面板。
    private func exportAll() async {
        exporting = true
        defer { exporting = false }
        do {
            let url = try await APIClient.shared.exportAllPlaylists()
            transferError = nil
            exported = ExportedFile(url: url)
        } catch {
            transferError = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
        }
    }

    private var grid: some View {
        LazyVGrid(
            columns: [GridItem(.flexible(), spacing: 14), GridItem(.flexible(), spacing: 14), GridItem(.flexible(), spacing: 14)],
            spacing: 20
        ) {
            ForEach(Array(rows.prefix(shown))) { row in
                Button {
                    Task { await open(row) }
                } label: {
                    VStack(alignment: .leading, spacing: 6) {
                        CoverImage(id: row.cover, size: .medium, corner: 10)
                            .aspectRatio(1, contentMode: .fit)
                        Text(busy == row.id ? "正在同步…" : row.name)
                            .font(.system(size: 14, weight: .medium))
                            .foregroundStyle(TF.ink)
                            .lineLimit(1)
                        Text("\(tfCount(row.count)) 首\(row.note)")
                            .font(.system(size: 12))
                            .foregroundStyle(TF.ink3)
                            .lineLimit(1)
                    }
                }
                .buttonStyle(.plain)
                .disabled(!busy.isEmpty)
            }
        }
    }

    // MARK: 动作

    /// 进页面时：有缓存先画缓存；刚看过（一分钟内）就不再问，否则后台悄悄刷新一遍。
    private func load(force: Bool = false) async {
        let fresh = Date().timeIntervalSince(cache.at) < 60
        if !force, cache.mineLoaded, cache.localLoaded, fresh { return }
        async let a: Void = loadMine()
        async let b: Void = loadLocal()
        _ = await (a, b)
        cache.at = Date()
    }

    /// 刷新只重读网易云那边的列表，本地那一栏不用动。
    private func loadMine() async {
        busy = "refresh"
        do {
            cache.mine = try await APIClient.shared.neteaseMine()
            mineError = nil
        } catch {
            // 取不到就留着上一份，别把页面清空。
            mineError = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
        }
        cache.mineLoaded = true
        busy = ""
    }

    private func loadLocal() async {
        do {
            let response = try await APIClient.shared.playlistsWeb()
            cache.local = response.playlists
            localError = nil
        } catch {
            localError = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
        }
        cache.localLoaded = true
    }

    /// 点开一张网易云的：同步过就直接看，没同步过的先拿一份再进去。
    private func open(_ row: Row) async {
        if let guid = row.guid {
            opened = OpenedList(id: guid, name: row.name, cover: row.cover)
            return
        }
        guard let mineID = row.mineID else { return }
        if let followed = row.followed, !followed.isEmpty {
            opened = OpenedList(id: followed, name: row.name, cover: row.cover)
            return
        }
        busy = row.id
        mineError = nil
        do {
            // 「我喜欢的音乐」没有歌单编号，走单独的开关。
            let made = row.liked
                ? try await APIClient.shared.neteaseFollowLiked()
                : try await APIClient.shared.neteaseFollow(link: mineID)
            await loadMine()
            opened = OpenedList(id: made.guid, name: made.name, cover: made.coverId ?? row.cover)
        } catch {
            mineError = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
        }
        busy = ""
    }

    private func create() async {
        let name = newName.trimmingCharacters(in: .whitespaces)
        guard !name.isEmpty else { return }
        isCreating = true
        do {
            _ = try await APIClient.shared.createList(name: name)
            await loadLocal()
            newError = nil
        } catch {
            newError = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
            showNew = true
        }
        isCreating = false
    }
}

/// 歌单详情：按歌单自己的顺序列出来。
///
/// `entries` 保留了顺序，也保留了线上和暂不可播的条目；只有曲库里的和线上的能直接播。
struct PlaylistDetailView: View {

    let opened: OpenedList
    var pushed: Bool = false

    @ObservedObject private var player = AudioPlayerManager.shared
    @Environment(\.dismiss) private var dismiss

    @State private var detail: PlaylistDetail?
    @State private var errorText: String?
    @State private var keyword = ""
    @State private var shown = 50
    @State private var pressed = ""

    @State private var showRename = false
    @State private var newName = ""
    @State private var showDelete = false
    @State private var editError: String?
    @State private var isSaving = false

    /// 批次 14：顺序与进度（PWA 歌单页 `playlist-random-rule`）。
    @State private var showProgress = false
    @State private var randomExcluded = false
    @State private var byTitle = false
    @State private var ruleBusy = false

    /// 能播的条目，连着它在歌单里的位次和引用，点哪一首就从哪一首起放。
    private struct Playable: Identifiable {
        let offset: Int
        let ref: String
        let item: PlayItem
        var id: String { "\(offset)#\(ref)" }
    }

    /// 列表里的一行。带上位次是为了让 `ForEach` 有稳定的 id（同一首歌可能在歌单里出现两次）。
    private struct Line: Identifiable {
        let offset: Int
        let entry: PlaylistEntry
        var id: String { "\(offset)#\(entry.ref)" }
    }

    private var playable: [Playable] {
        Array((detail?.entries ?? []).enumerated()).compactMap { pair in
            let entry = pair.element
            if entry.state == "library", let track = entry.track {
                return Playable(offset: pair.offset, ref: entry.ref, item: .library(track))
            }
            if entry.state == "online", let candidate = OnlineCandidate(entry: entry) {
                return Playable(offset: pair.offset, ref: entry.ref, item: .online(candidate))
            }
            return nil
        }
    }

    private var mixed: [Line] {
        let all = Array((detail?.entries ?? []).enumerated()).map { Line(offset: $0.offset, entry: $0.element) }
        let key = keyword.trimmingCharacters(in: .whitespaces).lowercased()
        guard !key.isEmpty else { return all }
        // 直接写、全拼、首字母都能命中。
        return all.filter {
            TFPinyin.matches($0.entry.title, query: key)
                || TFPinyin.matches($0.entry.artist, query: key)
                || TFPinyin.matches($0.entry.album ?? "", query: key)
        }
    }

    private var shownLines: [Line] { Array(mixed.prefix(shown)) }

    private var canManage: Bool {
        guard let detail else { return false }
        return detail.canManage != false
    }

    private var whyCount: Int {
        (detail?.entries ?? []).filter { $0.why?.isEmpty == false }.count
    }

    var body: some View {
        TFNavShell(pushed: pushed) {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    if let detail {
                        header(detail)
                        ListAboutView(about: detail.about)
                            .padding(.horizontal, 16)

                        if let resume = detail.resume {
                            resumeLine(resume)
                        }


                        progressFold

                        if let editError, !showRename {
                            Text(editError)
                                .font(.system(size: 13))
                                .foregroundStyle(TF.bad)
                                .padding(.horizontal, 16)
                        }

                        if whyCount > 0 {
                            Text("有 \(whyCount) 首刚试过放不了，放的时候会自动跳过")
                                .font(.system(size: 13))
                                .foregroundStyle(TF.ink2)
                                .padding(.horizontal, 16)
                        }

                        if detail.count > 30 {
                            TFSearchField(placeholder: "在这个歌单里找", text: $keyword)
                                .padding(.horizontal, 16)
                        }

                        LazyVStack(spacing: 0) {
                            ForEach(shownLines) { line in
                                HStack(spacing: 4) {
                                    EntryRow(
                                        entry: line.entry,
                                        isCurrent: isCurrent(line.entry),
                                        isBusy: pressed == line.id
                                    ) {
                                        Task { await play(line) }
                                    }
                                    // 曲库歌给一个「…」：插播 / 收藏 / 加入歌单 / 从歌单移除
                                    if line.entry.track != nil {
                                        SongMenuButton(song: line.entry.track!, listId: opened.id, entryRef: line.entry.ref, onRemoved: {
                                            Task { await load() }
                                        })
                                    }
                                }
                            }
                        }

                        if !keyword.trimmingCharacters(in: .whitespaces).isEmpty && mixed.isEmpty {
                            Text("这个歌单里没有找到。")
                                .font(.system(size: 13))
                                .foregroundStyle(TF.ink3)
                                .padding(.horizontal, 16)
                        }

                        if shown < mixed.count {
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

                        if detail.count == 0 {
                            Text("这个歌单还是空的。")
                                .font(.system(size: 13))
                                .foregroundStyle(TF.ink3)
                                .padding(.horizontal, 16)
                        }
                    } else if let errorText {
                        Text(errorText)
                            .font(.system(size: 13))
                            .foregroundStyle(TF.bad)
                            .padding(.horizontal, 16)
                            .padding(.top, 20)
                    } else {
                        ProgressView("正在读取歌单…")
                            .tint(TF.ink)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 60)
                    }
                }
                .padding(.top, 8)
                .padding(.bottom, 40)
            }
            .navigationTitle(opened.name)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    TFBackButton(title: "歌单") { dismiss() }
                }
            }
        }
        .tfScheme()
        .task { await load() }
        .refreshable { await load() }
        .alert("重命名歌单", isPresented: $showRename) {
            TextField("歌单名称", text: $newName)
            Button("取消", role: .cancel) {}
            Button("保存名称") { Task { await rename() } }
        } message: {
            Text(editError ?? "")
        }
        .confirmationDialog(
            detail?.isLocal == true ? "删除本地歌单" : "在\(detail?.from ?? "曲库服务器")上删除歌单",
            isPresented: $showDelete,
            titleVisibility: .visible
        ) {
            Button("确认删除", role: .destructive) { Task { await remove() } }
            Button("取消", role: .cancel) {}
        } message: {
            Text(detail?.isLocal == true
                 ? "删除「\(opened.name)」？里面的歌曲会留在曲库和收藏中。"
                 : "在\(detail?.from ?? "曲库服务器")上删除「\(opened.name)」？那边的 App 里也会一起消失，里面的歌曲会留在曲库和收藏中。")
        }
    }

    private func header(_ detail: PlaylistDetail) -> some View {
        HStack(alignment: .top, spacing: 14) {
            CoverImage(id: detail.coverId ?? opened.cover, size: .medium, corner: 12)
                .frame(width: 96, height: 96)
            VStack(alignment: .leading, spacing: 5) {
                Text(detail.isLocal ? "TrackFerry 本地歌单" : (detail.from ?? "曲库歌单"))
                    .font(.system(size: 12))
                    .foregroundStyle(TF.ink3)
                Text(detail.name)
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(TF.ink)
                    .lineLimit(2)
                Text("\(tfCount(detail.count)) 首")
                    .font(.system(size: 12))
                    .foregroundStyle(TF.ink3)
                if detail.count > 0 {
                    Button {
                        Task { await playAll() }
                    } label: {
                        Label(detail.resume == nil ? "播放歌单" : "继续播放", systemImage: "play.fill")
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
        .padding(.top, 8)
    }

    private func resumeLine(_ resume: PlaylistResume) -> some View {
        HStack(spacing: 10) {
            Text("上次听到第 \(resume.index + 1) 首 · \(resume.title) · \(tfClock(Double(resume.positionMs) / 1000))")
                .font(.system(size: 12))
                .foregroundStyle(TF.ink3)
                .lineLimit(1)
            Spacer(minLength: 0)
            Button {
                Task { await playFromStart() }
            } label: {
                Text("从头播放")
                    .font(.system(size: 13))
                    .foregroundStyle(TF.stone)
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 16)
    }

    @ViewBuilder
    private func acts(_ detail: PlaylistDetail) -> some View {
        HStack(spacing: 14) {
            if detail.isLocal, canManage {
                Button {
                    newName = detail.name
                    editError = nil
                    showRename = true
                } label: {
                    Text("重命名")
                        .font(.system(size: 13))
                        .foregroundStyle(TF.ink2)
                }
                .buttonStyle(.plain)
            }
            if (detail.isLocal || detail.deletable == true), canManage {
                Button {
                    editError = nil
                    showDelete = true
                } label: {
                    Text("删除歌单")
                        .font(.system(size: 13))
                        .foregroundStyle(TF.bad)
                }
                .buttonStyle(.plain)
            }
            if let managers = detail.managers, !managers.isEmpty {
                Text("由 \(managers.map(\.name).joined(separator: "、")) 管理")
                    .font(.system(size: 12))
                    .foregroundStyle(TF.ink3)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 16)
    }

    // MARK: 播放

    // MARK: 顺序与进度

    private var progressFold: some View {
        VStack(alignment: .leading, spacing: 8) {
            Button {
                withAnimation(.easeInOut(duration: 0.2)) { showProgress.toggle() }
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "chevron.right")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(TF.ink3)
                        .rotationEffect(.degrees(showProgress ? 90 : 0))
                    Text("顺序与进度")
                        .font(.system(size: 14, weight: .medium))
                        .foregroundStyle(TF.ink2)
                    Spacer(minLength: 0)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            if showProgress {
                VStack(spacing: 0) {
                    HStack(alignment: .top, spacing: 12) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("其中的曲目不参与音乐随机")
                                .font(.system(size: 14, weight: .medium))
                                .foregroundStyle(TF.ink)
                            Text("适合故事、有声书等歌单。主动播放这个歌单照常。")
                                .font(.system(size: 12))
                                .foregroundStyle(TF.ink3)
                        }
                        Spacer(minLength: 8)
                        Toggle("", isOn: Binding(
                            get: { randomExcluded },
                            set: { next in setExcluded(next) }
                        ))
                        .labelsHidden()
                        .tint(TF.stone)
                        .disabled(ruleBusy)
                    }
                    .padding(.vertical, 8)

                    Divider().overlay(TF.lineSoft)

                    HStack(alignment: .top, spacing: 12) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("曲目排序")
                                .font(.system(size: 14, weight: .medium))
                                .foregroundStyle(TF.ink)
                            Text(byTitle ? "按名称和集数" : "按歌单原顺序")
                                .font(.system(size: 12))
                                .foregroundStyle(TF.ink3)
                        }
                        Spacer(minLength: 8)
                        Toggle("", isOn: Binding(
                            get: { byTitle },
                            set: { next in setByTitle(next) }
                        ))
                        .labelsHidden()
                        .tint(TF.stone)
                        .disabled(ruleBusy)
                    }
                    .padding(.vertical, 8)
                }
                .padding(.horizontal, 12)
                .tfCard(corner: 14)
            }
        }
        .padding(.horizontal, 16)
    }

    private func setExcluded(_ next: Bool) {
        guard !ruleBusy else { return }
        ruleBusy = true
        Task {
            do {
                let on = try await APIClient.shared.setRandomExcluded(listID: opened.id, exclude: next)
                await MainActor.run { randomExcluded = on; ruleBusy = false }
            } catch {
                await MainActor.run { ruleBusy = false }
            }
        }
    }

    private func setByTitle(_ next: Bool) {
        guard !ruleBusy else { return }
        let listening = detail?.listening
        ruleBusy = true
        Task {
            do {
                let saved = try await APIClient.shared.setPlaylistListening(
                    listID: opened.id,
                    ordered: listening?.ordered ?? true,
                    remember: listening?.remember ?? true,
                    byTitle: next
                )
                await MainActor.run {
                    byTitle = saved.byTitle
                    ruleBusy = false
                }
                await load()
            } catch {
                await MainActor.run { ruleBusy = false }
            }
        }
    }

    private func isCurrent(_ entry: PlaylistEntry) -> Bool {
        guard let current = player.current else { return false }
        if let track = entry.track, track.id == current.id { return true }
        if let key = entry.key, player.currentOnlineKey == key { return true }
        return false
    }

    private func play(_ line: Line) async {
        guard line.entry.isPlayable else { return }
        guard let index = playable.firstIndex(where: { $0.offset == line.offset }) else { return }
        pressed = line.id
        player.play(playable.map(\.item), startAt: index)
        pressed = ""
    }

    private func playAll() async {
        guard !playable.isEmpty else { return }
        if let resume = detail?.resume, let index = playable.firstIndex(where: { $0.ref == resume.ref }) {
            player.play(playable.map(\.item), startAt: index)
            // 进度等播放器把这一首装上再跳，不然会被起播时的归零盖掉。
            let seconds = Double(resume.positionMs) / 1000
            try? await Task.sleep(nanoseconds: 800_000_000)
            if seconds > 0 { player.seek(to: seconds) }
        } else {
            player.play(playable.map(\.item), startAt: 0)
        }
    }

    private func playFromStart() async {
        guard !playable.isEmpty else { return }
        player.play(playable.map(\.item), startAt: 0)
    }

    // MARK: 增删改

    private func load() async {
        do {
            let d = try await APIClient.shared.playlist(id: opened.id)
            detail = d
            randomExcluded = d.randomExcluded ?? false
            byTitle = d.listening?.byTitle ?? false
            errorText = nil
        } catch {
            errorText = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
            if let apiError = error as? APIError, case .unauthorized = apiError {
                APIClient.shared.logout()
                NotificationCenter.default.post(name: .trackFerrySignedOut, object: nil)
            }
        }
    }

    private func rename() async {
        let name = newName.trimmingCharacters(in: .whitespaces)
        guard !name.isEmpty, !isSaving else { return }
        isSaving = true
        do {
            try await APIClient.shared.renameList(id: opened.id, name: name)
            await load()
            editError = nil
        } catch {
            editError = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
            showRename = true
        }
        isSaving = false
    }

    private func remove() async {
        guard !isSaving else { return }
        isSaving = true
        do {
            try await APIClient.shared.deleteList(id: opened.id)
            dismiss()
        } catch {
            editError = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
        }
        isSaving = false
    }
}
