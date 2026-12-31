import Combine
import SwiftUI

/// 应用入口：连上了就直接进曲库，没连上先走连接页。
///
/// 「连上」的判据是钥匙串里有一枚令牌。令牌失效时曲库接口会抛
/// `APIError.unauthorized`，`LibraryView` 把这句话摆出来，用户点「重新登录」
/// 会回到连接页。
@main
struct TrackFerryApp: App {

    @State private var isConnected = APIClient.shared.isAuthenticated

    var body: some Scene {
        WindowGroup {
            if isConnected {
                LibraryView()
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
    }
}

extension Notification.Name {
    /// 令牌失效、要回连接页时发这个通知。
    static let trackFerrySignedOut = Notification.Name("trackferry.signedOut")
}
