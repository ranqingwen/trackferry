import ActivityKit
import Foundation

/// 灵动岛 / 锁屏实时活动：把「正在放什么、放到哪、唱到哪一句」交给系统去画。
///
/// 只在 iOS 16.1 及以上可用（ActivityKit 的实时活动 16.1 才有），
/// 16.0 上调用方用 `if #available` 挡掉即可。
///
/// 这里统一用 **16.1 的那套签名**（`update(using:)` / `end(using:dismissalPolicy:)`），
/// 16.2 才引入的 `ActivityContent` 与 `update(_:)` 不用 —— 那样 16.1 的机器就上不了灵动岛。
///
/// 推送节奏：
///   - 换歌、暂停/继续、换歌词行 —— 立刻推；
///   - 进度 —— 最多两秒一次，系统对更新频率有预算，刷太勤会被丢。
///
/// 实时活动起不来（系统关了、请求报错）时记下原因并把 `fallbackActive` 置真，
/// 播放器会把当前歌词改写到锁屏 Now Playing 的标题行，保证锁屏上仍能看到歌词。
@available(iOS 16.1, *)
final class LiveActivityController {

    static let shared = LiveActivityController()

    private var activity: Activity<NowPlayingAttributes>?
    /// 上一次推的「歌名|歌手|在放|歌词」，用来判断是不是状态变了。
    private var lastKey = ""
    private var lastPush = Date.distantPast
    private var lastAttempt = Date.distantPast
    /// 当前正在发起的请求（避免重复发起）。
    private var starting = false

    /// 实时活动用不了：播放器改用 Now Playing 标题行兜底显示歌词。
    private(set) var fallbackActive = false
    /// 最近一次失败原因，设置里可以看（`tf.liveActivityError`）。
    private(set) var lastError: String?

    private static let errorKey = "tf.liveActivityError"

    /// 用户在「设置 → App → 实时活动」里关掉了就别折腾。
    private var allowed: Bool { ActivityAuthorizationInfo().areActivitiesEnabled }

    /// 播放状态有变化就同步一次。`current == nil` 时请调 `end()`。
    func sync(title: String, artist: String, isPlaying: Bool, position: Double, duration: Double, lyric: String = "") {
        if !Thread.isMainThread {
            DispatchQueue.main.async {
                self.sync(title: title, artist: artist, isPlaying: isPlaying, position: position, duration: duration, lyric: lyric)
            }
            return
        }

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

        guard allowed else {
            markFallback("实时活动被系统关闭")
            return
        }

        if let activity {
            fallbackActive = false
            Task { await activity.update(using: state) }
            return
        }

        // 没有活动时只在真在放的时候起一个；暂停状态下不起，免得挂个空壳。
        guard isPlaying, !starting else { return }
        // 失败后别每一帧都重试。
        guard now.timeIntervalSince(lastAttempt) >= 1 else { return }
        lastAttempt = now
        starting = true
        let attributes = NowPlayingAttributes(startedAt: now)
        do {
            activity = try Activity.request(attributes: attributes, contentState: state, pushType: nil)
            starting = false
            fallbackActive = false
            lastError = nil
            UserDefaults.standard.removeObject(forKey: Self.errorKey)
        } catch {
            starting = false
            markFallback("实时活动启动失败：\(error.localizedDescription)")
        }
    }

    private func markFallback(_ why: String) {
        let changed = lastError != why || !fallbackActive
        lastError = why
        fallbackActive = true
        if changed {
            UserDefaults.standard.set(why, forKey: Self.errorKey)
            // 让播放器立刻按兜底方式重写一次 Now Playing（歌词进标题行）。
            DispatchQueue.main.async {
                AudioPlayerManager.shared.refreshNowPlaying(force: true)
            }
        }
    }

    /// 停止播放时收掉活动。
    func end() {
        fallbackActive = false
        guard let activity else { return }
        self.activity = nil
        lastKey = ""
        Task { await activity.end(using: nil, dismissalPolicy: .immediate) }
    }

    /// 给设置页看的诊断文字。
    static var diagnostic: String {
        UserDefaults.standard.string(forKey: errorKey) ?? ""
    }
}
