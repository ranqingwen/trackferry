import SwiftUI
import Combine

/// Dock 折叠状态中心（PWA `Dock` 组件里的 `small / folded`）。
///
/// 对齐 `web/src/components/Dock.tsx`：
/// - 只在内容页（曲库 / 歌单 / 更多）折叠；**此刻**与**搜索**不折叠（`tab !== 'home' && tab !== 'search'`）；
/// - 不按绝对偏移，而是按「滚动方向累计」：往下滚过 36pt 折起来；往回滚 24pt 或回到离顶 40pt 内展开；
/// - 轻点折叠后的圆胶囊只展开，不滚回顶部；再点当前页签才滚回顶部。
@MainActor
final class FoldCenter: ObservableObject {

    @Published var folded = false

    /// 返回顶部请求（当前页签的 ScrollView 监听）。
    @Published var scrollTopTick = 0

    private var activeTab: TFDockTab = .home
    /// 上一帧的滚动偏移（0 = 顶部，往下为正）。
    private var lastY: CGFloat = 0
    /// 方向累计：换向就重置，跟 PWA 的 `run` 一样。
    private var run: CGFloat = 0

    /// 切换页签时重置，避免上一页的滚动状态把新页折起来。
    func activate(_ tab: TFDockTab) {
        if activeTab != tab {
            activeTab = tab
            lastY = 0
            run = 0
            withAnimation(.easeOut(duration: 0.22)) { folded = false }
        }
    }

    /// 每页滚动偏移回报（minY：0 = 顶部，往下滚为负）。
    func report(_ tab: TFDockTab, minY: CGFloat) {
        guard tab == activeTab else { return }
        let y = max(0, -minY)
        let d = y - lastY
        lastY = y
        // 此刻不折（PWA：`tab !== 'home'`）。
        if tab == .home {
            if folded { withAnimation(.easeOut(duration: 0.22)) { folded = false } }
            return
        }
        run = (d > 0) == (run > 0) ? run + d : d
        if y < 40 || run < -24 {
            if folded { withAnimation(.easeOut(duration: 0.22)) { folded = false } }
        } else if run > 36 {
            if !folded { withAnimation(.easeOut(duration: 0.22)) { folded = true } }
        }
    }

    /// 轻点折叠后的圆胶囊：只展开 Dock（PWA `if (folded) { setSmall(false); return; }`）。
    func expand() {
        withAnimation(.easeOut(duration: 0.22)) { folded = false }
    }

    func backToTop() {
        scrollTopTick += 1
        withAnimation(.easeOut(duration: 0.22)) { folded = false }
    }
}

/// 挂在页签页 ScrollView 上的滚动偏移回报。
private struct ScrollFoldKey: PreferenceKey {
    static var defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = nextValue() }
}

struct ScrollFoldTracker: ViewModifier {
    var tab: TFDockTab
    @EnvironmentObject private var fold: FoldCenter

    func body(content: Content) -> some View {
        content
            .background(
                GeometryReader { g in
                    Color.clear.preference(key: ScrollFoldKey.self,
                                           value: g.frame(in: .named("tf-fold-\(tab.rawValue)")).minY)
                }
            )
            .onPreferenceChange(ScrollFoldKey.self) { fold.report(tab, minY: $0) }
    }
}

/// 每个页签页的 ScrollView 都套这层：滚动回报 + 返回顶部。
struct FoldedScroll<Content: View>: View {
    var tab: TFDockTab
    @ViewBuilder var content: () -> Content

    @EnvironmentObject private var fold: FoldCenter

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView(showsIndicators: false) {
                content()
                    // 滚动回报必须挂在滚动内容里：挂在 ScrollView 自身上时，
                    // 它自己的坐标系里永远是 0，滚多少都不会折（批次 15 修）。
                    .background(
                        GeometryReader { g in
                            Color.clear.preference(
                                key: ScrollFoldKey.self,
                                value: g.frame(in: .named("tf-fold-\(tab.rawValue)")).minY
                            )
                        }
                    )
            }
            .coordinateSpace(name: "tf-fold-\(tab.rawValue)")
            .onPreferenceChange(ScrollFoldKey.self) { fold.report(tab, minY: $0) }
            .onChange(of: fold.scrollTopTick) { _ in
                guard fold.scrollTopTick > 0 else { return }
                withAnimation(.spring(response: 0.4, dampingFraction: 0.85)) {
                    proxy.scrollTo(TFScrollTopAnchor.id, anchor: .top)
                }
            }
        }
    }
}

/// 返回顶部锚点 id（每页内容最顶端放一个）。
enum TFScrollTopAnchor {
    static let id = "tf-scroll-top"
    static var anchorView: some View {
        Color.clear.frame(height: 0).id(id)
    }
}
