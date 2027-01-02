import ActivityKit
import Foundation

/// 灵动岛 / 锁屏实时活动的数据形状。App 和小组件扩展编译的是同一份。
@available(iOS 16.1, *)
struct NowPlayingAttributes: ActivityAttributes {

    /// 会随播放变化的部分。
    struct ContentState: Codable, Hashable {
        var title: String
        var artist: String
        var isPlaying: Bool
        /// 已播秒数。
        var position: Double
        /// 总长秒数；还没读到时长之前是 0。
        var duration: Double
        /// 锁屏上显示的当前一句歌词；双语时取中文翻译行，没有歌词时是空串。
        var lyric: String = ""
    }

    /// 这一轮播放是什么时候起来的。
    var startedAt: Date
}
