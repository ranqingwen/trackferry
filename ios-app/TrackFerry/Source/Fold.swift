import SwiftUI
import Combine

/// Dock 折叠状态中心（PWA 的 `.folded`）：列表页上滑后 Dock 收成紧凑形态，
/// 回到顶部时展开。四个页签常驻，只有当前页签的滚动才驱动折叠。
@MainActor
final class FoldCenter: ObservableObject {

    @Published var folded = false

    /// 返回顶部请求（当前页签的 ScrollView 监听）。
    @Published var scrollTopTick = 0

    private var activeTab: TFDockTab = .home
    private var offsets: [TFDockTab: CGFloat] = [:]

    /// 切换页签时重置，避免上一页的滚动状态把新页折起来。
    func activate(_ tab: TFDockTab) {
        if activeTab != tab {
            activeTab = tab
            withAnimation(.easeOut(duration: 0.2)) { folded = false }
        }
    }

    /// 每页滚动偏移回报（minY，0 = 顶部）。
    func report(_ tab: TFDockTab, minY: CGFloat) {
        offsets[tab] = minY
        guard tab == activeTab else { return }
        let y = minY
        // 带迟滞，避免停在阈值附近时抖动。
        if !folded, y < -140 {
            withAnimation(.easeOut(duration: 0.2)) { folded = true }
        } else if folded, y > -50 {
            withAnimation(.easeOut(duration: 0.2)) { folded = false }
        }
    }

    func backToTop() {
        scrollTopTick += 1
        withAnimation(.easeOut(duration: 0.2)) { folded = false }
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
            }
            .coordinateSpace(name: "tf-fold-\(tab.rawValue)")
            .modifier(ScrollFoldTracker(tab: tab))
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
