import Foundation
import WidgetKit

/// 把播放状态写给桌面小组件。
///
/// 桌面小组件和实时活动不一样：系统不允许 App 主动推给它，
/// 只能写一份快照 + 请系统重载时间线。进度由小组件按快照的写入时刻自己推算，
/// 所以这里不用每秒都写 —— 换歌、暂停/继续时立刻写；只是进度挪动时最多 30 秒补一次，
/// 顺便把小组件自己推算出来的进度拉回真实位置。
enum WidgetBridge {

    private static var lastKey = ""
    private static var lastWrite = Date.distantPast

    /// 播放状态变了就同步一次。写完请系统重载，桌面马上跟着变。
    static func sync(title: String, artist: String, album: String?, isPlaying: Bool, position: Double, duration: Double) {
        let key = "\(title)|\(artist)|\(isPlaying)"
        let now = Date()
        let stateChanged = key != lastKey
        guard stateChanged || now.timeIntervalSince(lastWrite) >= 30 else { return }
        lastKey = key
        lastWrite = now

        TFWidgetStore.save(
            TFWidgetSnapshot(
                title: title,
                artist: artist,
                album: album,
                isPlaying: isPlaying,
                position: position,
                duration: duration,
                updatedAt: now
            )
        )
        reload()
    }

    /// 停止播放：清掉快照，小组件回到「没有在放」的样子。
    static func clear() {
        lastKey = ""
        lastWrite = .distantPast
        TFWidgetStore.clear()
        reload()
    }

    private static func reload() {
        WidgetCenter.shared.reloadTimelines(ofKind: TFNowPlayingWidgetKind)
    }
}
