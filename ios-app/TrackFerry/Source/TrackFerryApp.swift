import SwiftUI

@main
struct TrackFerryApp: App {
    @StateObject private var shell = Shell()

    var body: some Scene {
        WindowGroup {
            Group {
                if shell.connected {
                    WebViewScreen(shell: shell)
                } else {
                    ConnectView(shell: shell)
                }
            }
            .preferredColorScheme(.dark)
        }
    }
}
