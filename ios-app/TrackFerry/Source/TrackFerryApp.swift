import Combine
import SwiftUI

/// 应用入口：连上了就进主框架，没连上先走连接页。
///
/// 「连上」的判据是钥匙串里有一枚令牌。令牌失效时接口会抛 `APIError.unauthorized`，
/// 各页面清掉它并发 `.trackFerrySignedOut`，入口就切回连接页重新登录。
@main
struct TrackFerryApp: App {

    var body: some Scene {
        WindowGroup {
            ThemedRoot()
        }
    }
}

/// 外面这一层只管一件事：换了界面颜色就把整棵界面重画一遍。
///
/// 颜色都是 `TF` 按当前预设现算的，页面里算好的颜色要等重画才更新，
/// 所以用主题的 `revision` 当 `id`。
private struct ThemedRoot: View {

    @ObservedObject private var theme = TFTheme.shared
    @State private var isConnected = APIClient.shared.isAuthenticated

    var body: some View {
        Group {
            if isConnected {
                RootView()
                    .onReceive(
                        NotificationCenter.default.publisher(for: .trackFerrySignedOut)
                    ) { _ in
                        isConnected = false
                    }
            } else {
                ConnectView {
                    isConnected = true
                }
            }
        }
        .id(theme.revision)
    }
}

extension Notification.Name {
    /// 令牌失效、要回连接页时发这个通知。
    static let trackFerrySignedOut = Notification.Name("trackferry.signedOut")
    /// 详情页「回到曲库首页」用：RootView 收到后切到曲库 tab。
    static let trackFerryGotoLibrary = Notification.Name("trackferry.gotoLibrary")
}
