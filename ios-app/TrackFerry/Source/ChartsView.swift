import SwiftUI

/// 榜单页：平台 → 榜单 → 名次明细。
///
/// 信息架构跟原作者的 `ChartBrowser` 一致（平台切换 + 每张榜的曲库命中摘要 + 明细里
/// 曲库/线上/缺失三种状态），配色和版式跟 PWA。
struct ChartsView: View {

    @Environment(\.dismiss) private var dismiss

    @State private var overview: ChartsOverview?
    @State private var platformKey = "netease"
    @State private var charts: [ChartView] = []
    @State private var isLoading = false
    @State private var errorText: String?
    @State private var selected: ChartView?

    private var platforms: [ChartPlatform] { overview?.platforms ?? [] }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    TFPageTitle(text: "榜单")

                    if !platforms.isEmpty {
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 8) {
                                ForEach(platforms) { platform in
                                    Button {
                                        platformKey = platform.key
                                        Task { await loadCharts() }
                                    } label: {
                                        Text(platform.name)
                                            .font(.system(size: 13))
                                            .foregroundStyle(platform.key == platformKey ? TF.solid : TF.ink2)
                                            .padding(.horizontal, 14)
                                            .frame(height: 32)
                                            .background(
                                                platform.key == platformKey ? TF.stone : TF.ink.opacity(0.08),
                                                in: Capsule()
                                            )
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                        }
                    }

                    if let errorText {
                        Text(errorText)
                            .font(.system(size: 13))
                            .foregroundStyle(TF.bad)
                    }

                    if isLoading && charts.isEmpty {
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
                        VStack(spacing: 0) {
                            ForEach(Array(charts.enumerated()), id: \.element.id) { index, chart in
                                Button {
                                    selected = chart
                                } label: {
                                    ChartRow(chart: chart)
                                }
                                .buttonStyle(.plain)

                                if index < charts.count - 1 {
                                    Divider()
                                        .overlay(TF.lineSoft)
                                        .padding(.leading, 16)
                                }
                            }
                        }
                        .background(TF.cardSolid.opacity(0.92), in: RoundedRectangle(cornerRadius: 22, style: .continuous))
                    }
                }
                .padding(.horizontal, 16)
                .padding(.top, 8)
                .padding(.bottom, 40)
            }
            .background(TFBackground())
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button("完成") { dismiss() }
                }
            }
            .sheet(item: $selected) { chart in
                ChartDetailView(platform: platformKey, chart: chart)
            }
            .task {
                await loadOverview()
                await loadCharts()
            }
        }
        .preferredColorScheme(.dark)
    }

    private func loadOverview() async {
        guard overview == nil else { return }
        do {
            let result = try await APIClient.shared.charts()
            overview = result
            if !result.platforms.contains(where: { $0.key == platformKey }),
               let first = result.platforms.first {
                platformKey = first.key
            }
        } catch {
            errorText = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
        }
    }

    private func loadCharts() async {
        isLoading = true
        errorText = nil
        do {
            charts = try await APIClient.shared.charts(platform: platformKey)
        } catch {
            charts = []
            errorText = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
        }
        isLoading = false
    }
}

/// 榜单列表里的一项：名字 + 命中摘要。
private struct ChartRow: View {

    let chart: ChartView

    var body: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                Text(chart.displayName)
                    .font(.system(size: 16, weight: .medium))
                    .foregroundStyle(TF.ink)
                    .lineLimit(1)
                if let error = chart.error, !error.isEmpty {
                    Text(error)
                        .font(.system(size: 12))
                        .foregroundStyle(TF.bad)
                        .lineLimit(1)
                } else {
                    Text(subtitle)
                        .font(.system(size: 12))
                        .foregroundStyle(TF.ink3)
                }
            }
            Spacer(minLength: 8)
            Image(systemName: "chevron.right")
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(TF.ink3)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 14)
        .contentShape(Rectangle())
    }

    private var subtitle: String {
        var parts = ["\(chart.summary.total) 首"]
        if chart.summary.library > 0 { parts.append("曲库有 \(chart.summary.library)") }
        if chart.summary.online > 0 { parts.append("线上 \(chart.summary.online)") }
        if chart.summary.missing > 0 { parts.append("缺 \(chart.summary.missing)") }
        return parts.joined(separator: " · ")
    }
}

/// 榜单明细：名次 + 歌，点一下就播。
struct ChartDetailView: View {

    let platform: String
    let chart: ChartView

    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var player = AudioPlayerManager.shared

    @State private var detail: ChartDetail?
    @State private var isLoading = true
    @State private var errorText: String?
    @State private var showAbout = false

    private var entries: [ChartEntry] { detail?.entries ?? [] }

    /// 曲库命中的那些，凑成能播的队列。
    private var librarySongs: [Song] {
        entries.compactMap { $0.track.map { Song(chartTrack: $0) } }
    }

    /// 线上能播的那些。
    private var onlineCandidates: [OnlineCandidate] {
        entries.compactMap(\.onlineCandidate)
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    VStack(alignment: .leading, spacing: 6) {
                        Text(detail?.name ?? chart.displayName)
                            .font(.system(size: 22, weight: .bold))
                            .foregroundStyle(TF.ink)
                        if let about = detail?.about {
                            Text(about.summary)
                                .font(.system(size: 13))
                                .foregroundStyle(TF.ink2)
                            if let points = about.points, !points.isEmpty {
                                Button {
                                    withAnimation { showAbout.toggle() }
                                } label: {
                                    HStack(spacing: 4) {
                                        Text(showAbout ? "收起" : "怎么来的")
                                        Image(systemName: showAbout ? "chevron.up" : "chevron.down")
                                            .font(.system(size: 9, weight: .semibold))
                                    }
                                    .font(.system(size: 13))
                                    .foregroundStyle(TF.ink3)
                                }
                                .buttonStyle(.plain)
                                if showAbout {
                                    VStack(alignment: .leading, spacing: 4) {
                                        ForEach(points, id: \.self) { point in
                                            Text("· " + point)
                                                .font(.system(size: 12))
                                                .foregroundStyle(TF.ink3)
                                        }
                                    }
                                }
                            }
                        }
                    }

                    if let errorText {
                        Text(errorText)
                            .font(.system(size: 13))
                            .foregroundStyle(TF.bad)
                    }

                    if isLoading {
                        ProgressView("正在读榜单…")
                            .tint(TF.ink)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 40)
                    } else {
                        HStack(spacing: 10) {
                            if !librarySongs.isEmpty {
                                Button {
                                    player.play(librarySongs[0], queue: librarySongs)
                                } label: {
                                    Label("播放曲库里的 \(librarySongs.count) 首", systemImage: "play.fill")
                                        .font(.system(size: 13, weight: .medium))
                                        .foregroundStyle(TF.solid)
                                        .padding(.horizontal, 14)
                                        .frame(height: 36)
                                        .background(TF.stone, in: Capsule())
                                }
                                .buttonStyle(.plain)
                            }
                            if !onlineCandidates.isEmpty {
                                Button {
                                    player.play(online: onlineCandidates[0], queue: onlineCandidates)
                                } label: {
                                    Label("听线上 \(onlineCandidates.count) 首", systemImage: "cloud")
                                        .font(.system(size: 13, weight: .medium))
                                        .foregroundStyle(TF.ink)
                                        .padding(.horizontal, 14)
                                        .frame(height: 36)
                                        .background(TF.ink.opacity(0.10), in: Capsule())
                                }
                                .buttonStyle(.plain)
                            }
                        }

                        LazyVStack(spacing: 0) {
                            ForEach(Array(entries.enumerated()), id: \.element.id) { index, entry in
                                ChartEntryRow(
                                    rank: index + 1,
                                    entry: entry,
                                    isCurrent: isCurrent(entry)
                                ) {
                                    play(entry)
                                }
                            }
                        }
                    }
                }
                .padding(.horizontal, 16)
                .padding(.top, 8)
                .padding(.bottom, 40)
            }
            .background(TFBackground())
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button("完成") { dismiss() }
                }
            }
            .task { await load() }
        }
        .preferredColorScheme(.dark)
    }

    private func isCurrent(_ entry: ChartEntry) -> Bool {
        guard let current = player.current else { return false }
        if entry.state == "library", let track = entry.track { return track.id == current.id }
        if entry.state == "online", let key = entry.key { return player.currentOnlineKey == key }
        return false
    }

    private func play(_ entry: ChartEntry) {
        if entry.state == "library", let track = entry.track {
            player.play(Song(chartTrack: track), queue: librarySongs)
        } else if let candidate = entry.onlineCandidate {
            player.play(online: candidate, queue: onlineCandidates)
        }
    }

    private func load() async {
        isLoading = true
        errorText = nil
        do {
            detail = try await APIClient.shared.chart(platform: platform, key: chart.key)
        } catch {
            errorText = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
        }
        isLoading = false
    }
}

/// 榜单明细里的一行：名次 + 歌名歌手 + 状态。
struct ChartEntryRow: View {

    let rank: Int
    let entry: ChartEntry
    let isCurrent: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 12) {
                Text("\(rank)")
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(isCurrent ? TF.stone : TF.ink3)
                    .frame(width: 26, alignment: .trailing)

                CoverImage(id: entry.cover ?? entry.track?.cover, size: .small, corner: 8)
                    .frame(width: 44, height: 44)

                VStack(alignment: .leading, spacing: 2) {
                    Text(entry.title)
                        .font(.system(size: 15, weight: .medium))
                        .foregroundStyle(entry.isPlayable ? (isCurrent ? TF.stone : TF.ink) : TF.ink3)
                        .lineLimit(1)
                    Text(subtitle)
                        .font(.system(size: 12))
                        .foregroundStyle(TF.ink3)
                        .lineLimit(1)
                }

                Spacer(minLength: 8)

                if isCurrent {
                    Image(systemName: "waveform")
                        .foregroundStyle(TF.stone)
                        .font(.system(size: 13))
                } else {
                    Text(stateLabel)
                        .font(.system(size: 11))
                        .foregroundStyle(stateColor)
                        .padding(.horizontal, 8)
                        .frame(height: 22)
                        .background(stateColor.opacity(0.14), in: Capsule())
                }
            }
            .padding(.horizontal, 4)
            .padding(.vertical, 8)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!entry.isPlayable)
    }

    private var subtitle: String {
        var parts = [entry.artist]
        if let album = entry.album, !album.isEmpty { parts.append(album) }
        if let ms = entry.durationMs, ms > 0 { parts.append(tfClock(Double(ms) / 1000)) }
        return parts.joined(separator: " · ")
    }

    private var stateLabel: String {
        switch entry.state {
        case "library": return "曲库"
        case "online": return entry.byName == true ? "线上·按名" : "线上"
        default: return "缺歌"
        }
    }

    private var stateColor: Color {
        switch entry.state {
        case "library": return TF.ok
        case "online": return TF.teal
        default: return TF.ink3
        }
    }
}
