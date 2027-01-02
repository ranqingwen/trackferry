import ActivityKit
import SwiftUI
import WidgetKit

/// 小组件扩展干两件事：把实时活动画出来（锁屏横幅 + 灵动岛），以及桌面上的「正在播放」小组件。
/// 实时活动的状态由 App 侧的 LiveActivityController 推过来；桌面小组件读 App Group 里的快照。
/// 两边都不联网。
@main
struct TrackFerryWidgetBundle: WidgetBundle {
    var body: some Widget {
        NowPlayingLiveActivity()
        TFNowPlayingHomeWidget()
    }
}

/// 秒 → m:ss。
private func tfClock(_ seconds: Double) -> String {
    guard seconds.isFinite, seconds >= 0 else { return "--:--" }
    let total = Int(seconds.rounded())
    return String(format: "%d:%02d", total / 60, total % 60)
}

/// 0…1 的进度，duration 还没读到时返回 0。
private func tfProgress(_ state: NowPlayingAttributes.ContentState) -> Double {
    guard state.duration > 0 else { return 0 }
    return min(max(state.position / state.duration, 0), 1)
}

private func tfGlyph(_ isPlaying: Bool) -> String {
    isPlaying ? "waveform" : "pause.fill"
}

struct NowPlayingLiveActivity: Widget {

    var body: some WidgetConfiguration {
        ActivityConfiguration(for: NowPlayingAttributes.self) { context in
            // 锁屏 / 通知中心上的横幅。
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 10) {
                    Image(systemName: tfGlyph(context.state.isPlaying))
                        .font(.system(size: 18, weight: .semibold))
                        .foregroundStyle(.tint)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(context.state.title)
                            .font(.headline)
                            .lineLimit(1)
                        Text(context.state.artist)
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                    Spacer(minLength: 0)
                }
                if !context.state.lyric.isEmpty {
                    Text(context.state.lyric)
                        .font(.system(size: 15, weight: .medium))
                        .lineLimit(1)
                        .minimumScaleFactor(0.75)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                if context.state.duration > 0 {
                    ProgressView(value: tfProgress(context.state))
                    HStack {
                        Text(tfClock(context.state.position))
                        Spacer(minLength: 0)
                        Text(tfClock(context.state.duration))
                    }
                    .font(.caption2)
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
                }
            }
            .padding(14)
            .activityBackgroundTint(Color.black.opacity(0.35))
        } dynamicIsland: { context in
            DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    Image(systemName: tfGlyph(context.state.isPlaying))
                        .font(.title3)
                        .foregroundStyle(.tint)
                }
                DynamicIslandExpandedRegion(.trailing) {
                    Text(tfClock(max(context.state.duration - context.state.position, 0)))
                        .font(.caption2)
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                }
                DynamicIslandExpandedRegion(.center) {
                    VStack(spacing: 2) {
                        Text(context.state.title)
                            .font(.headline)
                            .lineLimit(1)
                        Text(context.state.artist)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }
                DynamicIslandExpandedRegion(.bottom) {
                    if context.state.duration > 0 {
                        ProgressView(value: tfProgress(context.state))
                    }
                }
            } compactLeading: {
                Image(systemName: tfGlyph(context.state.isPlaying))
                    .foregroundStyle(.tint)
            } compactTrailing: {
                Text(tfClock(context.state.position))
                    .font(.caption2)
                    .monospacedDigit()
            } minimal: {
                Image(systemName: tfGlyph(context.state.isPlaying))
                    .foregroundStyle(.tint)
            }
            .widgetURL(URL(string: "trackferry://now"))
        }
    }
}
