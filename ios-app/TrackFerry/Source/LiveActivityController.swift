import ActivityKit
import Foundation

/// 灵动岛 / 锁屏实时活动：把「正在放什么、放到哪」交给系统去画。
///
/// 只在 iOS 16.1 及以上可用（ActivityKit 的实时活动 16.1 才有），
/// 16.0 上调用方用 `if #available` 挡掉即可。
///
/// 这里统一用 **16.1 的那套签名**（`update(using:)` / `end(using:dismissalPolicy:)`），
/// 16.2 才引入的 `ActivityContent` 与 `update(_:)` 不用 —— 那样 16.1 的机器就上不了灵动岛。
///
/// 推送节奏：
///   - 换歌、暂停/继续 —— 立刻推；
///   - 进度 —— 最多两秒一次，系统对更新频率有预算，刷太勤会被丢。
@available(iOS 16.1, *)
final class LiveActivityController {

    static let shared = LiveActivityController()

    private var activity: Activity<NowPlayingAttributes>?
    /// 上一次推的「歌名|歌手|在放」，用来判断是不是状态变了。
    private var lastKey = ""
    private var lastPush = Date.distantPast

    /// 用户在「设置 → App → 实时活动」里关掉了就别折腾。
    private var allowed: Bool { ActivityAuthorizationInfo().areActivitiesEnabled }

    /// 播放状态有变化就同步一次。`current == nil` 时请调 `end()`。
    func sync(title: String, artist: String, isPlaying: Bool, position: Double, duration: Double, lyric: String = "") {
        guard allowed else { return }

        // 歌词换行要立刻推过去，所以把它也算进 key。
        let key = "\(title)|\(artist)|\(isPlaying)|\(lyric)"
        let now = Date()
        if key == lastKey, now.timeIntervalSince(lastPush) < 2 { return }
        lastKey = key
        lastPush = now

        let state = NowPlayingAttributes.ContentState(
            title: title,
            artist: artist,
            isPlaying: isPlaying,
            position: position,
            duration: duration,
            lyric: lyric
        )

        if let activity {
            Task { await activity.update(using: state) }
            return
        }
        // 没有活动时只在真在放的时候起一个；暂停状态下不起，免得挂个空壳。
        guard isPlaying else { return }
        let attributes = NowPlayingAttributes(startedAt: now)
        do {
            activity = try Activity.request(attributes: attributes, contentState: state, pushType: nil)
        } catch {
            // 起不来就算了（系统限制同时存在的活动数等），不影响播放。
            activity = nil
        }
    }

    /// 停止播放时收掉活动。
    func end() {
        guard let activity else { return }
        self.activity = nil
        lastKey = ""
        Task { await activity.end(using: nil, dismissalPolicy: .immediate) }
    }
}
