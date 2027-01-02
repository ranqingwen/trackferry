import SwiftUI

/// 榜单页。版式跟 PWA 手机端 `#/charts` 一致（安卓端 `ChartsScreen.kt` 是它的 1:1 复刻）：
///
/// 1. 平台切换栏（图标 + 名字，选中全彩、未选中压暗）
/// 2. 榜单 Tab（大号粗字 + 琥珀金下划线）
/// 3. 统计数字行（在榜 / 曲库有 / 平台有）
/// 4. 主操作行（实心「播放全榜 N 首」+「全部转存」+ 描边「存成歌单」）
/// 5. 更新时间与说明（含「怎么来的」展开）
/// 6. 过滤 Tab（「全榜」/「只看曲库有的」）+ 榜单歌曲行
struct ChartsView: View {

    var pushed: Bool = false
    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var player = AudioPlayerManager.shared

    @State private var platforms: [ChartPlatform] = []
    @State private var platformKey = "netease"
    @State private var charts: [ChartView] = []
    @State private var chartKey: String?
    @State private var detail: ChartDetail?
    @State private var onlyLibrary = false
    @State private var showAbout = false

    @State private var isLoadingCharts = false
    @State private var isLoadingDetail = false
    @State private var errorText: String?
    @State private var notice: String?

    @State private var acquireReady = false
    @State private var isSaving = false
    @State private var isAcquiring = false
    @State private var exportURL: URL?

    private var entries: [ChartEntry] { detail?.entries ?? [] }

    private var visibleEntries: [ChartEntry] {
        onlyLibrary ? entries.filter { $0.state == "library" } : entries
    }

    private var playableItems: [PlayItem] {
        visibleEntries.compactMap { entry in
            if entry.state == "library", let track = entry.track { return .library(Song(chartTrack: track)) }
            if let candidate = entry.onlineCandidate { return .online(candidate) }
            return nil
        }
    }

    private var currentChart: ChartView? {
        charts.first { $0.key == chartKey } ?? charts.first
    }

    var body: some View {
        TFNavShell(pushed: pushed) {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    VStack(alignment: .leading, spacing: TFHead.gap) {
                        HStack(spacing: 0) {
                            TFBackButton(title: "更多") { dismiss() }
                            Spacer(minLength: 0)
                        }
                        .frame(height: TFHead.bar)
                        TFPageTitle(text: "榜单")
                    }
                    platformBar
                    chartTabs

                    if let errorText {
                        Text(errorText)
                            .font(.system(size: 13))
                            .foregroundStyle(TF.bad)
                    }

                    if isLoadingCharts && charts.isEmpty {
                        ProgressView("正在读榜单…")
                            .tint(TF.ink)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 40)
                    } else if charts.isEmpty {
                        Text("这个平台现在没有榜单。")
                            .font(.system(size: 14))
                            .foregroundStyle(TF.ink2)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 40)
                    } else {
                        stats
                        actions
                        meta
                        filterTabs
                        rows
                    }
                }
                .padding(.horizontal, 16)
                .padding(.top, TFHead.top)
                .padding(.bottom, 40)
            }
            .background(TFBackground())
            .tfNavHidden()
            .tfSwipeBack()
            .task { await bootstrap() }
        }
        .tfScheme()
    }

    // MARK: 1 平台

    /// 批次 28：四个平台（网易云 / 酷我 / 酷狗 / QQ）一行摊开，不再横滑被右边缘切掉半个。
    private var platformBar: some View {
        HStack(spacing: 6) {
            ForEach(platforms) { platform in
                let on = platform.key == platformKey
                Button {
                    guard platform.key != platformKey else { return }
                    platformKey = platform.key
                    chartKey = nil
                    detail = nil
                    Task { await loadCharts() }
                } label: {
                    HStack(spacing: 5) {
                        SourceIconView(platform: platform.key, size: 18)
                        Text(platform.name)
                            .font(.system(size: 13, weight: .medium))
                            .foregroundStyle(on ? TF.ink : TF.ink3)
                            .lineLimit(1)
                            .minimumScaleFactor(0.7)
                    }
                    .padding(.horizontal, 6)
                    .frame(maxWidth: .infinity)
                    .frame(height: 36)
                    .background(TF.ink.opacity(on ? 0.14 : 0.06), in: Capsule())
                    .saturation(on ? 1 : 0)
                    .opacity(on ? 1 : 0.7)
                }
                .buttonStyle(.plain)
            }
        }
    }

    // MARK: 2 榜单 Tab

    private var chartTabs: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 22) {
                ForEach(charts) { chart in
                    Button {
                        guard chart.key != chartKey else { return }
                        chartKey = chart.key
                        Task { await loadDetail() }
                    } label: {
                        VStack(spacing: 8) {
                            Text(chart.title)
                                .font(.system(size: 22, weight: .bold))
                                .foregroundStyle(chart.key == (chartKey ?? charts.first?.key) ? TF.ink : TF.ink3)
                            Rectangle()
                                .fill(chart.key == (chartKey ?? charts.first?.key) ? TF.stone : Color.clear)
                                .frame(height: 3)
                                .frame(width: 44)
                        }
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    // MARK: 3 统计

    private var stats: some View {
        HStack(spacing: 26) {
            stat(value: detail?.summary.total ?? currentChart?.summary.total ?? 0, label: "在榜", color: TF.ink)
            stat(value: detail?.summary.library ?? currentChart?.summary.library ?? 0, label: "曲库有", color: TF.stone)
            stat(value: detail?.summary.online ?? currentChart?.summary.online ?? 0, label: "平台有", color: TF.ink)
        }
    }

    private func stat(value: Int, label: String, color: Color) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("\(value)")
                .font(.system(size: 26, weight: .bold))
                .foregroundStyle(color)
            Text(label)
                .font(.system(size: 12))
                .foregroundStyle(TF.ink3)
        }
    }

    // MARK: 4 操作

    private var actions: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 14) {
                Button {
                    player.play(playableItems)
                } label: {
                    HStack(spacing: 8) {
                        Image(systemName: "play.fill")
                        Text(playLabel)
                    }
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(TF.solid)
                    .padding(.horizontal, 18)
                    .frame(height: 46)
                    .background(TF.inkBright, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                }
                .buttonStyle(.plain)
                .disabled(playableItems.isEmpty || isLoadingDetail)

                if acquireReady {
                    Button {
                        Task { await acquireAll() }
                    } label: {
                        Text(isAcquiring ? "正在提交…" : "全部转存（\(acquireSongs.count) 首）")
                            .font(.system(size: 15))
                            .foregroundStyle(TF.ink2)
                    }
                    .buttonStyle(.plain)
                    .disabled(isAcquiring || acquireSongs.isEmpty)
                }
            }

            Button {
                Task { await saveAsPlaylist() }
            } label: {
                Text(isSaving ? "正在存…" : "存成歌单")
                    .font(.system(size: 15))
                    .foregroundStyle(TF.ink)
                    .padding(.horizontal, 18)
                    .frame(height: 42)
                    .overlay(
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .strokeBorder(TF.ink.opacity(0.28), lineWidth: 1)
                    )
            }
            .buttonStyle(.plain)
            .disabled(isSaving || detail == nil)
        }
    }

    private var playLabel: String {
        let n = playableItems.count
        return onlyLibrary ? "播放这 \(n) 首" : "播放全榜 \(n) 首"
    }

    /// 能转存的是线上那些（曲库里的已经在库里了）。
    private var acquireSongs: [AcquireSong] {
        entries.compactMap { entry in
            guard entry.state == "online", let key = entry.key else { return nil }
            return AcquireSong(key: key, title: entry.title, artist: entry.artist, album: entry.album)
        }
    }

    // MARK: 5 说明

    private var meta: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Text(SourceIcon.displayName(for: platformKey))
                if let synced = detail?.syncedMs ?? currentChart?.syncedMs {
                    Text("·")
                    Text(Self.relative(synced))
                }
                Text("·")
                if let url = exportURL {
                    ShareLink(item: url) {
                        Text("导出曲库没有的")
                            .foregroundStyle(TF.stone)
                    }
                } else {
                    Button {
                        exportURL = makeMissingCSV()
                    } label: {
                        Text("导出曲库没有的")
                            .foregroundStyle(TF.stone)
                    }
                    .buttonStyle(.plain)
                }
            }
            .font(.system(size: 13))
            .foregroundStyle(TF.ink3)

            if let about = detail?.about {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(about.summary)
                        .font(.system(size: 14))
                        .foregroundStyle(TF.ink2)
                    if let points = about.points, !points.isEmpty {
                        Button {
                            withAnimation { showAbout.toggle() }
                        } label: {
                            HStack(spacing: 3) {
                                Text("怎么来的")
                                Image(systemName: showAbout ? "chevron.up" : "chevron.down")
                                    .font(.system(size: 9, weight: .semibold))
                            }
                            .font(.system(size: 14))
                            .foregroundStyle(TF.stone)
                        }
                        .buttonStyle(.plain)
                    }
                }
                if showAbout, let points = about.points {
                    VStack(alignment: .leading, spacing: 4) {
                        ForEach(points, id: \.self) { point in
                            Text("· " + point)
                                .font(.system(size: 13))
                                .foregroundStyle(TF.ink3)
                        }
                    }
                }
            }

            if platformKey == "qq" {
                Text("QQ 音乐的榜要在别处找歌，播不了；存成歌单或转存之后再听。")
                    .font(.system(size: 13))
                    .foregroundStyle(TF.ink3)
            }

            if let notice {
                Text(notice)
                    .font(.system(size: 13))
                    .foregroundStyle(TF.ok)
            }
        }
    }

    // MARK: 6 过滤 + 行

    private var filterTabs: some View {
        HStack(spacing: 22) {
            filterTab(title: "全榜", active: !onlyLibrary) { onlyLibrary = false }
            filterTab(title: "只看曲库有的", active: onlyLibrary) { onlyLibrary = true }
        }
    }

    private func filterTab(title: String, active: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 6) {
                Text(title)
                    .font(.system(size: 15, weight: active ? .semibold : .regular))
                    .foregroundStyle(active ? TF.ink : TF.ink3)
                Rectangle()
                    .fill(active ? TF.stone : Color.clear)
                    .frame(height: 2)
            }
        }
        .buttonStyle(.plain)
    }

    private var rows: some View {
        LazyVStack(spacing: 0) {
            if isLoadingDetail && entries.isEmpty {
                ProgressView("正在读榜单…")
                    .tint(TF.ink)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 30)
            } else if visibleEntries.isEmpty {
                Text(onlyLibrary ? "这张榜里没有曲库已有的歌。" : "这张榜现在是空的。")
                    .font(.system(size: 14))
                    .foregroundStyle(TF.ink2)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 30)
            } else {
                ForEach(Array(visibleEntries.enumerated()), id: \.element.id) { index, entry in
                    ChartSongRow(
                        rank: index + 1,
                        entry: entry,
                        isCurrent: isCurrent(entry),
                        onPlay: { play(entry) },
                        onEnqueueNext: { enqueueNext(entry) }
                    )
                    Divider()
                        .overlay(TF.lineSoft)
                        .padding(.leading, 62)
                }
            }
        }
    }

    // MARK: 行为

    private func isCurrent(_ entry: ChartEntry) -> Bool {
        guard let current = player.current else { return false }
        if entry.state == "library", let track = entry.track { return track.id == current.id }
        if entry.state == "online", let key = entry.key { return player.currentOnlineKey == key }
        return false
    }

    private func item(for entry: ChartEntry) -> PlayItem? {
        if entry.state == "library", let track = entry.track { return .library(Song(chartTrack: track)) }
        if let candidate = entry.onlineCandidate { return .online(candidate) }
        return nil
    }

    private func play(_ entry: ChartEntry) {
        guard let item = item(for: entry) else { return }
        player.play([item] + playableItems.filter { other in
            // 点哪首就从哪首开始，其余按榜上顺序接在后面。
            switch (item, other) {
            case (.library(let a), .library(let b)): return a.id != b.id
            case (.online(let a), .online(let b)): return a.key != b.key
            default: return true
            }
        })
    }

    private func enqueueNext(_ entry: ChartEntry) {
        guard let item = item(for: entry) else { return }
        player.enqueueNext(item)
        notice = "已排到下一首"
    }

    private func bootstrap() async {
        do {
            let overview = try await APIClient.shared.charts()
            platforms = overview.platforms
            if !platforms.contains(where: { $0.key == platformKey }), let first = platforms.first {
                platformKey = first.key
            }
        } catch {
            errorText = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
        }
        await loadCharts()
        // 转存是管理员功能，问一次就行；没权限或没配好就不显示按钮。
        acquireReady = (try? await APIClient.shared.acquireReady()) ?? false
    }

    private func loadCharts() async {
        isLoadingCharts = true
        errorText = nil
        notice = nil
        do {
            charts = try await APIClient.shared.charts(platform: platformKey)
            chartKey = charts.first?.key
        } catch {
            charts = []
            errorText = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
        }
        isLoadingCharts = false
        await loadDetail()
    }

    private func loadDetail() async {
        guard let key = chartKey ?? charts.first?.key else { return }
        isLoadingDetail = true
        errorText = nil
        exportURL = nil
        do {
            detail = try await APIClient.shared.chart(platform: platformKey, key: key)
        } catch {
            detail = nil
            errorText = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
        }
        isLoadingDetail = false
    }

    private func saveAsPlaylist() async {
        guard let key = chartKey ?? charts.first?.key else { return }
        isSaving = true
        notice = nil
        do {
            let result = try await APIClient.shared.saveChart(platform: platformKey, key: key, name: nil)
            let name = result.list?.name ?? detail?.name ?? "榜单"
            notice = "已存成歌单「\(name)」，新增 \(result.added ?? 0) 首"
        } catch {
            errorText = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
        }
        isSaving = false
    }

    private func acquireAll() async {
        let songs = acquireSongs
        guard !songs.isEmpty else { return }
        isAcquiring = true
        notice = nil
        do {
            let result = try await APIClient.shared.acquireEnqueue(songs)
            notice = result == "existed" ? "这些歌已经在曲库里了" : "正在转存到曲库，完成后自动同步"
        } catch {
            errorText = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
        }
        isAcquiring = false
    }

    /// 曲库里没有的那些（线上 + 缺歌）导成 CSV。
    private func makeMissingCSV() -> URL? {
        let rows = entries.filter { $0.state != "library" }
        guard !rows.isEmpty else { return nil }
        func field(_ text: String?) -> String {
            let value = (text ?? "").replacingOccurrences(of: "\"", with: "\"\"")
            return "\"\(value)\""
        }
        var csv = "\u{FEFF}标题,歌手,专辑\n"
        for row in rows {
            csv += [field(row.title), field(row.artist), field(row.album)].joined(separator: ",") + "\n"
        }
        let name = (detail?.name ?? "榜单") + "-曲库没有的.csv"
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(name)
        guard (try? csv.write(to: url, atomically: true, encoding: .utf8)) != nil else { return nil }
        return url
    }

    /// 榜单什么时候更新的：刚刚 / N 分钟前 / N 小时前 / 日期。
    static func relative(_ ms: Int64) -> String {
        let date = Date(timeIntervalSince1970: Double(ms) / 1000)
        let delta = Date().timeIntervalSince(date)
        if delta < 60 { return "刚刚更新" }
        if delta < 3600 { return "\(Int(delta / 60)) 分钟前更新" }
        if delta < 86400 { return "\(Int(delta / 3600)) 小时前更新" }
        let formatter = DateFormatter()
        formatter.dateFormat = "M 月 d 日更新"
        return formatter.string(from: date)
    }
}

/// 榜单歌曲行：名次 + 封面 + 歌名 + 歌手 + 音源图标 + 更多菜单。
private struct ChartSongRow: View {

    let rank: Int
    let entry: ChartEntry
    let isCurrent: Bool
    let onPlay: () -> Void
    let onEnqueueNext: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            Text(String(format: "%02d", rank))
                .font(.system(size: 14, weight: .medium).monospacedDigit())
                .foregroundStyle(isCurrent ? TF.stone : (rank <= 3 ? TF.ink : TF.ink3))
                .frame(width: 26, alignment: .leading)

            Button(action: onPlay) {
                HStack(spacing: 12) {
                    CoverImage(id: entry.cover ?? entry.track?.cover, size: .small, corner: 8)
                        .frame(width: 44, height: 44)

                    VStack(alignment: .leading, spacing: 2) {
                        Text(entry.title)
                            .font(.system(size: 16, weight: .semibold))
                            .foregroundStyle(entry.isPlayable ? (isCurrent ? TF.stone : TF.ink) : TF.ink3)
                            .lineLimit(1)
                        Text(subtitle)
                            .font(.system(size: 13))
                            .foregroundStyle(TF.ink3)
                            .lineLimit(1)
                    }
                    Spacer(minLength: 8)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(!entry.isPlayable)

            SourceIconView(platform: entry.source ?? entry.origin, size: 20)

            Menu {
                Button {
                    onEnqueueNext()
                } label: {
                    Label("下一首播放", systemImage: "text.line.first.and.arrowtriangle.forward")
                }
                .disabled(!entry.isPlayable)
            } label: {
                Image(systemName: "ellipsis")
                    .font(.system(size: 15))
                    .foregroundStyle(TF.ink3)
                    .frame(width: 28, height: 44)
            }
        }
        .padding(.vertical, 8)
    }

    private var subtitle: String {
        var parts = [entry.artist]
        if entry.state == "library" {
            parts.append("曲库有")
        } else if entry.state == "missing" {
            parts.append("缺歌")
        } else if entry.byName == true {
            parts.append("线上·按名")
        }
        return parts.joined(separator: " · ")
    }
}
