import SwiftUI
import WidgetKit

/// 桌面小组件：把「此刻在放什么」放到主屏上。
///
/// 数据来自 App Group 里的快照（见 Shared/WidgetSnapshot.swift），
/// 进度按快照的写入时刻推算，所以小组件自己不联网、不起播放器。
struct TFNowPlayingEntry: TimelineEntry {
    let date: Date
    let snapshot: TFWidgetSnapshot?
}

struct TFNowPlayingProvider: TimelineProvider {

    func placeholder(in context: Context) -> TFNowPlayingEntry {
        TFNowPlayingEntry(date: Date(), snapshot: nil)
    }

    func getSnapshot(in context: Context, completion: @escaping (TFNowPlayingEntry) -> Void) {
        completion(TFNowPlayingEntry(date: Date(), snapshot: TFWidgetStore.load()))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<TFNowPlayingEntry>) -> Void) {
        let now = Date()
        guard let snap = TFWidgetStore.load() else {
            // 没在放：给一条空条目，不排后续刷新，等 App 下次重载。
            completion(Timeline(entries: [TFNowPlayingEntry(date: now, snapshot: nil)], policy: .never))
            return
        }
        guard snap.isPlaying else {
            completion(Timeline(entries: [TFNowPlayingEntry(date: now, snapshot: snap)], policy: .never))
            return
        }
        // 在放：按一分钟一档排 30 分钟，进度由小组件顺着时间往前推。
        var entries: [TFNowPlayingEntry] = []
        for minute in 0..<30 {
            let date = now.addingTimeInterval(Double(minute) * 60)
            var item = snap
            let elapsed = date.timeIntervalSince(snap.updatedAt)
            item.position = snap.position + max(elapsed, 0)
            if snap.duration > 0 { item.position = min(item.position, snap.duration) }
            entries.append(TFNowPlayingEntry(date: date, snapshot: item))
        }
        completion(Timeline(entries: entries, policy: .after(now.addingTimeInterval(30 * 60))))
    }
}

private func tfClock(_ seconds: Double) -> String {
    guard seconds.isFinite, seconds >= 0 else { return "--:--" }
    let total = Int(seconds.rounded())
    return String(format: "%d:%02d", total / 60, total % 60)
}

private func tfProgress(_ snap: TFWidgetSnapshot) -> Double {
    guard snap.duration > 0 else { return 0 }
    return min(max(snap.position / snap.duration, 0), 1)
}

/// 小组件上用到的三个跳转：整块点开去播放页；中等尺寸另有搜索 / 曲库两个入口。
private enum TFWidgetLink {
    static let now = URL(string: "trackferry://now")!
    static let search = URL(string: "trackferry://search")!
    static let library = URL(string: "trackferry://library")!
}

struct TFNowPlayingWidgetView: View {
    @Environment(\.widgetFamily) private var family
    let entry: TFNowPlayingEntry

    var body: some View {
        Group {
            if let snap = entry.snapshot {
                switch family {
                case .systemMedium: medium(snap)
                default: small(snap)
                }
            } else {
                empty
            }
        }
        .widgetBackgroundCompat()
    }

    // MARK: 小号

    private func small(_ snap: TFWidgetSnapshot) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Image(systemName: snap.isPlaying ? "waveform" : "pause.fill")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(.tint)
                Spacer(minLength: 0)
                Text(snap.isPlaying ? "在放" : "已暂停")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
            Text(snap.title)
                .font(.headline)
                .lineLimit(2)
            Text(snap.artist)
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(1)
            if snap.duration > 0 {
                ProgressView(value: tfProgress(snap))
                    .tint(.accentColor)
            }
        }
        .widgetURL(TFWidgetLink.now)
    }

    // MARK: 中号

    private func medium(_ snap: TFWidgetSnapshot) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                Image(systemName: snap.isPlaying ? "waveform" : "pause.fill")
                    .font(.system(size: 20, weight: .semibold))
                    .foregroundStyle(.tint)
                VStack(alignment: .leading, spacing: 2) {
                    Text(snap.title)
                        .font(.headline)
                        .lineLimit(1)
                    Text(subtitle(of: snap))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Spacer(minLength: 0)
            }
            if snap.duration > 0 {
                ProgressView(value: tfProgress(snap))
                    .tint(.accentColor)
                HStack {
                    Text(tfClock(snap.position))
                    Spacer(minLength: 0)
                    Text(tfClock(snap.duration))
                }
                .font(.caption2)
                .monospacedDigit()
                .foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
            HStack(spacing: 8) {
                Link(destination: TFWidgetLink.now) {
                    Label("播放页", systemImage: "play.circle")
                        .font(.caption)
                        .lineLimit(1)
                }
                Spacer(minLength: 0)
                Link(destination: TFWidgetLink.search) {
                    Label("搜索", systemImage: "magnifyingglass")
                        .font(.caption)
                        .lineLimit(1)
                }
                Link(destination: TFWidgetLink.library) {
                    Label("曲库", systemImage: "music.note.list")
                        .font(.caption)
                        .lineLimit(1)
                }
            }
        }
    }

    private func subtitle(of snap: TFWidgetSnapshot) -> String {
        if let album = snap.album, !album.isEmpty {
            return "\(snap.artist) · \(album)"
        }
        return snap.artist
    }

    // MARK: 没在放

    private var empty: some View {
        VStack(spacing: 6) {
            Image(systemName: "music.note")
                .font(.title3)
                .foregroundStyle(.tint)
            Text("没有在放")
                .font(.headline)
            Text("打开 TrackFerry 放一首")
                .font(.caption2)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .widgetURL(TFWidgetLink.now)
    }
}

/// iOS 16 没有 containerBackground，小组件默认是白底黑字会很难看；
/// 16.x 用一个深色底垫着，17+ 交给系统。
private extension View {
    @ViewBuilder
    func widgetBackgroundCompat() -> some View {
        if #available(iOS 17.0, *) {
            self.containerBackground(for: .widget) {
                Color(red: 0.07, green: 0.08, blue: 0.11)
            }
        } else {
            self
                .padding(12)
                .background(Color(red: 0.07, green: 0.08, blue: 0.11))
        }
    }
}

struct TFNowPlayingHomeWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: TFNowPlayingWidgetKind, provider: TFNowPlayingProvider()) { entry in
            TFNowPlayingWidgetView(entry: entry)
        }
        .configurationDisplayName("正在播放")
        .description("把此刻在放的那首歌放到桌面上。")
        .supportedFamilies([.systemSmall, .systemMedium])
    }
}
