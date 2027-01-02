import SwiftUI
import UIKit

/// 主框架：底部 Dock 切四个标签页；搜索是根层的整页（PWA 那样，底栏还在，不是弹窗）。
/// 播放页不再单独全屏盖一层：此刻页就是播放页（PWA 里同一个页面），点迷你播放条切回此刻页，
/// 所以底下的 Dock 一直在。
struct RootView: View {

    @State private var tab: TFDockTab = .home
    @StateObject private var fold = FoldCenter.shared
    @State private var showSearch = false
    /// 搜索页的初始词（此刻页「来源胶囊」找歌 / 菜单「找其它版本」时带进来）。
    @State private var searchQuery = ""
    /// 带词打开搜索的次数：同一个词再打开一次也要重新填进去重搜。
    @State private var searchNonce = 0

    var body: some View {
        ZStack(alignment: .bottom) {
            TFBackground()

            // 四个页签全部常驻（ZStack 叠着），只切可见性：切页不重建视图，
            // 滚动位置和已加载的封面都还在，就不会闪一下（PWA 的单页切换也是这样不闪的）。
            ZStack {
                HomeView(
                    onFindSongs: { tab = .library },
                    onOpenSearch: { openSearch() }
                )
                .opacity(tab == .home ? 1 : 0)
                .allowsHitTesting(tab == .home)
                .accessibilityHidden(tab != .home)

                // 批次 30：曲库 / 歌单 / 更多 主界面支持左右滑动切换页签（跟 PWA 在这些主界面左右滑一致）。
                // 此刻页不挂：它的舞台本来就是横向分页（封面 ↔ 歌词）。
                // 批次 34：主界面左右滑切换页签不再用 SwiftUI 的 simultaneousGesture（会抢按钮的点击），
                // 改用挂在窗口上的 UIPanGestureRecognizer（见文件末尾 TFTabSwipeCatcher）。
                LibraryView(onOpenSearch: { openSearch() })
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

            // 整页搜索：PWA 的 `/search` 是页面不是弹窗 —— 底栏照常在下面，点别的页签就离开搜索。
            // 常驻在 ZStack 里只切可见性：来回切页签搜索词和结果都还在（PWA 的 keptQ）。
            SearchView(initialText: searchQuery, openTurn: searchNonce, active: showSearch)
                .opacity(showSearch ? 1 : 0)
                .allowsHitTesting(showSearch)
                .accessibilityHidden(!showSearch)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .zIndex(1)

            DockView(
                tab: $tab,
                searching: showSearch,
                onSearch: { showSearch = true },
                onOpenPlayer: { tab = .home },
                closeSearch: { showSearch = false }
            )
            .padding(.bottom, 6)
            .zIndex(2)
        }
        .background(TFTabSwipeCatcher(onSwipe: handleTabSwipe))
        .tfScheme()
        .environmentObject(fold)
        .task { BrandStore.shared.refresh() }
        .onChange(of: tab) { newTab in
            showSearch = false
            fold.activate(newTab)
        }
        // 搜索是整页盖在最上面（不是页签）：PWA 的搜索页不折底栏，打开时先摊开。
        .onChange(of: showSearch) { on in
            fold.setSearch(on)
        }
        // 详情页的「回到曲库首页」按钮。
        .onReceive(NotificationCenter.default.publisher(for: .trackFerryGotoLibrary)) { _ in
            showSearch = false
            tab = .library
            fold.activate(.library)
        }
        // 此刻页的来源胶囊 / 歌曲菜单「找其它版本」：带词打开整页搜索。
        .onReceive(NotificationCenter.default.publisher(for: .trackFerryOpenSearch)) { note in
            if let query = note.object as? String, !query.isEmpty {
                openSearch(query)
            }
        }
        // 桌面小组件 / 灵动岛点进来的跳转：trackferry://now | search | library | home
        .onOpenURL { url in
            switch url.host {
            case "now": tab = .home
            case "search": openSearch()
            case "library": tab = .library
            case "playlists": tab = .playlists
            case "home": tab = .home
            default: break
            }
        }
    }

    /// 主界面左右滑动切页签：横向位移明显大于纵向、够远才切，避免和上下滚动打架。
    /// 批次 34：改由 UIKit 的 UIPanGestureRecognizer（TFTabSwipeCatcher）转发。
    private func handleTabSwipe(dx: CGFloat, dy: CGFloat) {
        guard !showSearch else { return }
        guard abs(dx) >= 72, abs(dx) > abs(dy) * 1.6 else { return }
        let all = TFDockTab.allCases
        guard let index = all.firstIndex(of: tab) else { return }
        let target = dx < 0 ? index + 1 : index - 1
        guard all.indices.contains(target) else { return }
        withAnimation(.easeOut(duration: 0.22)) {
            tab = all[target]
        }
    }

    /// 打开整页搜索；带词时填进去并直接在线搜（PWA 的 `lookFor`）。
    private func openSearch(_ query: String = "") {
        if !query.isEmpty {
            searchQuery = query
            searchNonce += 1
        }
        showSearch = true
    }
}


/// 批次 34：主界面左右滑动切页签的手势采集器。
///
/// 之前用 SwiftUI 的 `.simultaneousGesture(DragGesture(minimumDistance: 28))` 挂在曲库 / 歌单 / 更多
/// 整页上（包括推入的歌手 / 专辑页），它会和页面里的 Button / ScrollView 手势抢触摸：
/// 专辑墙、新到的专辑、歌手、歌单卡片经常要点两次才进，或者长按才响应，偶尔整页都点不动。
/// 现在改成 UIKit 的 UIPanGestureRecognizer 挂在窗口上：
/// `cancelsTouchesInView = false`、`delaysTouchesBegan = false`，并允许与其它手势同时识别，
/// 只在横向滑动超过阈值时回调，完全不影响按钮点击、滚动和左缘右滑返回。
struct TFTabSwipeCatcher: UIViewRepresentable {
    var onSwipe: (CGFloat, CGFloat) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(onSwipe: onSwipe) }

    func makeUIView(context: Context) -> CatcherView {
        let v = CatcherView()
        v.coordinator = context.coordinator
        return v
    }

    func updateUIView(_ uiView: CatcherView, context: Context) {
        context.coordinator.onSwipe = onSwipe
        uiView.coordinator = context.coordinator
        uiView.installIfNeeded()
    }

    static func dismantleUIView(_ uiView: CatcherView, coordinator: Coordinator) {
        coordinator.uninstall()
    }

    final class CatcherView: UIView {
        weak var coordinator: Coordinator?
        override func didMoveToWindow() {
            super.didMoveToWindow()
            installIfNeeded()
        }
        func installIfNeeded() {
            coordinator?.install(on: window)
        }
    }

    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        var onSwipe: (CGFloat, CGFloat) -> Void
        private weak var window: UIWindow?
        private var pan: UIPanGestureRecognizer?
        /// 这次触摸是从左缘 / 有弹窗时开始的：不当作切页签。
        private var ignoreThisTouch = false

        init(onSwipe: @escaping (CGFloat, CGFloat) -> Void) { self.onSwipe = onSwipe }

        func install(on window: UIWindow?) {
            guard let window else { return }
            if self.window === window, pan != nil { return }
            uninstall()
            let g = UIPanGestureRecognizer(target: self, action: #selector(handle(_:)))
            g.delegate = self
            g.cancelsTouchesInView = false
            g.delaysTouchesBegan = false
            g.delaysTouchesEnded = false
            g.maximumNumberOfTouches = 2
            window.addGestureRecognizer(g)
            self.window = window
            self.pan = g
        }

        func uninstall() {
            if let pan { window?.removeGestureRecognizer(pan) }
            pan = nil
            window = nil
        }

        @objc private func handle(_ g: UIPanGestureRecognizer) {
            switch g.state {
            case .began:
                guard let window = g.view as? UIWindow else {
                    ignoreThisTouch = true
                    return
                }
                let x = g.location(in: window).x
                var presented = false
                var vc = window.rootViewController
                while let cur = vc {
                    if cur.presentedViewController != nil { presented = true; break }
                    vc = cur.presentedViewController ?? (cur as? UINavigationController)?.topViewController ?? (cur as? UITabBarController)?.selectedViewController
                }
                // 左缘 24pt 内开始的滑动留给系统「右滑返回」；有弹窗时不管。
                ignoreThisTouch = presented || x < 24
            case .ended, .cancelled, .failed:
                guard !ignoreThisTouch, let v = g.view else { return }
                let t = g.translation(in: v)
                onSwipe(t.x, t.y)
            default:
                break
            }
        }

        func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer,
                               shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool {
            true
        }
    }
}
