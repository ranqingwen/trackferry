import SwiftUI

/// 主框架：底部 Dock 切四个标签页，搜索是弹出的整页。
/// 播放页不再单独全屏盖一层：此刻页就是播放页（PWA 里同一个页面），点迷你播放条切回此刻页，
/// 所以底下的 Dock 一直在。
struct RootView: View {

    @State private var tab: TFDockTab = .home
    @StateObject private var fold = FoldCenter()
    @State private var showSearch = false
    /// 搜索页的初始词（此刻页「来源胶囊」找歌时带进来）。
    @State private var searchQuery = ""

    var body: some View {
        ZStack(alignment: .bottom) {
            TFBackground()

            // 四个页签全部常驻（ZStack 叠着），只切可见性：切页不重建视图，
            // 滚动位置和已加载的封面都还在，就不会闪一下（PWA 的单页切换也是这样不闪的）。
            ZStack {
                HomeView(
                    onFindSongs: { tab = .library },
                    onOpenSearch: { showSearch = true }
                )
                .opacity(tab == .home ? 1 : 0)
                .allowsHitTesting(tab == .home)
                .accessibilityHidden(tab != .home)

                LibraryView(onOpenSearch: { showSearch = true })
                    .opacity(tab == .library ? 1 : 0)
                    .allowsHitTesting(tab == .library)
                    .accessibilityHidden(tab != .library)

                PlaylistsView()
                    .opacity(tab == .playlists ? 1 : 0)
                    .allowsHitTesting(tab == .playlists)
                    .accessibilityHidden(tab != .playlists)

                MoreView()
                    .opacity(tab == .more ? 1 : 0)
                    .allowsHitTesting(tab == .more)
                    .accessibilityHidden(tab != .more)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)

            DockView(
                tab: $tab,
                onSearch: { showSearch = true },
                onOpenPlayer: { tab = .home }
            )
            .padding(.bottom, 6)
        }
        .tfScheme()
        .environmentObject(fold)
        .task { BrandStore.shared.refresh() }
        .onChange(of: tab) { fold.activate($0) }
        // 详情页的「回到曲库首页」按钮。
        .onReceive(NotificationCenter.default.publisher(for: .trackFerryGotoLibrary)) { _ in
            tab = .library
            fold.activate(.library)
        }
        .sheet(isPresented: $showSearch) {
            SearchView(initialText: searchQuery)
        }
        // 此刻页的来源胶囊要「去搜这首」：带词弹搜索页。
        .onReceive(NotificationCenter.default.publisher(for: .trackFerryOpenSearch)) { note in
            if let query = note.object as? String, !query.isEmpty {
                searchQuery = query
                showSearch = true
            }
        }
        // 桌面小组件 / 灵动岛点进来的跳转：trackferry://now | search | library | home
        .onOpenURL { url in
            switch url.host {
            case "now": tab = .home
            case "search": showSearch = true
            case "library": tab = .library
            case "playlists": tab = .playlists
            case "home": tab = .home
            default: break
            }
        }
    }
}
