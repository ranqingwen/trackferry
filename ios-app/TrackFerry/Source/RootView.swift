import SwiftUI

/// 主框架：底部 Dock 切四个标签页，搜索是弹出的整页，播放页是全屏盖上来。
struct RootView: View {

    @State private var tab: TFDockTab = .home
    @State private var showSearch = false
    @State private var showPlayer = false

    var body: some View {
        ZStack(alignment: .bottom) {
            TFBackground()

            Group {
                switch tab {
                case .home:
                    HomeView(
                        onFindSongs: { tab = .library },
                        onOpenSearch: { showSearch = true }
                    )
                case .library:
                    LibraryView(onOpenSearch: { showSearch = true })
                case .playlists:
                    PlaylistsView()
                case .more:
                    MoreView()
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)

            DockView(
                tab: $tab,
                onSearch: { showSearch = true },
                onOpenPlayer: { showPlayer = true }
            )
            .padding(.bottom, 6)
        }
        .preferredColorScheme(.dark)
        .sheet(isPresented: $showSearch) {
            SearchView()
        }
        .fullScreenCover(isPresented: $showPlayer) {
            NowPlayingView()
        }
        // 桌面小组件 / 灵动岛点进来的跳转：trackferry://now | search | library | home
        .onOpenURL { url in
            switch url.host {
            case "now": showPlayer = true
            case "search": showSearch = true
            case "library": tab = .library
            case "playlists": tab = .playlists
            case "home": tab = .home
            default: break
            }
        }
    }
}
