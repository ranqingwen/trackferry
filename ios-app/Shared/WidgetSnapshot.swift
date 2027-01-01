import Foundation

/// 桌面小组件要画的「此刻在放什么」。App 写、扩展读，两边编译同一份。
struct TFWidgetSnapshot: Codable, Hashable {
    var title: String
    var artist: String
    var album: String?
    var isPlaying: Bool
    var position: Double
    var duration: Double
    /// 写这份快照的时间。小组件靠它把进度往前推算。
    var updatedAt: Date
}

/// App 与小组件扩展之间的唯一通道：App Group 里的 UserDefaults。
///
/// 桌面小组件不能像实时活动那样被 App 推着走，只能自己按时间线来读，
/// 所以 App 每次刷新播放状态时把快照写进来，再让 WidgetCenter 重载时间线。
enum TFWidgetStore {
    /// 必须与两个 target 的 entitlements 里的 application-groups 一致。
    static let appGroup = "group.app.trackferry.ios.t"
    static let key = "nowplaying.snapshot"

    static var defaults: UserDefaults? { UserDefaults(suiteName: appGroup) }

    static func load() -> TFWidgetSnapshot? {
        guard let data = defaults?.data(forKey: key) else { return nil }
        return try? JSONDecoder().decode(TFWidgetSnapshot.self, from: data)
    }

    static func save(_ snapshot: TFWidgetSnapshot) {
        guard let data = try? JSONEncoder().encode(snapshot) else { return }
        defaults?.set(data, forKey: key)
    }

    static func clear() {
        defaults?.removeObject(forKey: key)
    }
}

/// 桌面小组件的 kind，App 重载时间线和扩展注册时用同一个值。
let TFNowPlayingWidgetKind = "TFNowPlaying"
