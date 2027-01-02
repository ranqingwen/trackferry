import SwiftUI
import Combine
import UIKit

/// Dock 折叠状态中心（PWA `Dock` 组件里的 `small / folded`）。
///
/// 对齐 `web/src/components/Dock.tsx`：
/// - 只在内容页折叠；**此刻**与**搜索页**不折叠（`tab !== 'home' && tab !== 'search'`）；
/// - 被推入的详情页（专辑 / 歌手 / 歌单 / 设置子页…）也照样折叠：PWA 的滚动监听是挂在整页上的；
/// - 不按绝对偏移，而是按「滚动方向累计」：往下滚过 36pt 折起来；往回滚 24pt 或回到离顶 40pt 内展开；
/// - 轻点折叠后的圆胶囊只展开，不滚回顶部；再点当前页签才滚回顶部。
final class FoldCenter: ObservableObject {

    static let shared = FoldCenter()

    @Published var folded = false

    /// 返回顶部请求（当前页签的 ScrollView 监听）。
    @Published var scrollTopTick = 0

    private var activeTab: TFDockTab = .home
    /// 正在上报的滚动面（页签根页 / 某个被推入的页面）：换了面就重新起算，不拿上一页的偏移做差。
    private var lastKey: String = ""
    /// 上一帧的滚动偏移（0 = 顶部，往下为正）。
    private var lastY: CGFloat = 0
    /// 方向累计：换向就重置，跟 PWA 的 `run` 一样。
    private var run: CGFloat = 0
    /// 搜索整页（根层）是不是盖在最上面：PWA 的搜索页不折。
    private var searchOpen = false

    /// 切换页签时重置，避免上一页的滚动状态把新页折起来。
    func activate(_ tab: TFDockTab) {
        if activeTab != tab {
            activeTab = tab
            lastKey = ""
            lastY = 0
            run = 0
            unfold()
        }
    }

    /// 整页搜索打开 / 关闭（根层调用）：打开时先摊开，搜索页永远不折。
    func setSearch(_ on: Bool) {
        searchOpen = on
        if on {
            lastKey = ""
            run = 0
            unfold()
        }
    }

    /// 每页滚动偏移回报（minY：0 = 顶部，往下滚为负）。
    func report(_ tab: TFDockTab, minY: CGFloat) {
        guard tab == activeTab else { return }
        feed("tab-\(tab.rawValue)", y: -minY, allowFold: tab != .home && !searchOpen)
    }

    /// 被推入的详情页滚动偏移回报（contentOffset.y，已加上顶部内边距）。
    /// 不管当前停在哪个页签（从搜索里推出来的详情页也可能压在此刻页上面），都按 PWA 一样可折叠。
    func reportPush(_ key: String, y: CGFloat) {
        feed("push-\(key)", y: y, allowFold: true)
    }

    private func feed(_ key: String, y raw: CGFloat, allowFold: Bool) {
        let y = max(0, raw)
        if key != lastKey {
            lastKey = key
            lastY = y
            run = 0
        }
        let d = y - lastY
        lastY = y
        guard allowFold else {
            run = 0
            unfold()
            return
        }
        if d == 0 { return }
        run = (d > 0) == (run > 0) ? run + d : d
        if y < 40 || run < -24 {
            unfold()
        } else if run > 36 {
            fold()
        }
    }

    private func fold() {
        guard !folded else { return }
        withAnimation(.easeOut(duration: 0.24)) { folded = true }
    }

    private func unfold() {
        guard folded else { return }
        withAnimation(.easeOut(duration: 0.22)) { folded = false }
    }

    /// 轻点折叠后的圆胶囊：只展开 Dock（PWA `if (folded) { setSmall(false); return; }`）。
    func expand() {
        unfold()
    }

    func backToTop() {
        scrollTopTick += 1
        unfold()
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

// MARK: - 批次 27：被推入的详情页也能折叠底栏

/// 挂在被推入页面外层的滚动探针：找到页面里那支竖直可滚的 UIScrollView，KVO 它的 `contentOffset`，
/// 把偏移报给 `FoldCenter`。批次 26 之前只有三个页签根页包了 `FoldedScroll`，推到专辑 / 歌手页后
/// 怎么往下滑底栏都不折 —— PWA 的滚动监听挂在整页上，推到哪都折。
struct TFScrollFoldProbe: UIViewRepresentable {
    func makeUIView(context: Context) -> TFScrollFoldProbeView { TFScrollFoldProbeView() }
    func updateUIView(_ uiView: TFScrollFoldProbeView, context: Context) {}
}

final class TFScrollFoldProbeView: UIView {

    private let key = UUID().uuidString
    private weak var target: UIScrollView?
    private var obs: NSKeyValueObservation?
    private var tries = 0

    override func didMoveToWindow() {
        super.didMoveToWindow()
        if window == nil {
            obs = nil
            target = nil
            return
        }
        tries = 0
        findSoon()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        if target == nil { findSoon() }
    }

    private func findSoon() {
        guard target == nil, tries < 10 else { return }
        tries += 1
        Task { @MainActor [weak self] in
            guard let self, self.window != nil else { return }
            if let sv = self.discover() {
                self.attach(sv)
            } else {
                self.findSoon()
            }
        }
    }

    /// 从自己往上找几层；每层在自己的子树里 BFS 找第一支「竖直、可滚、看得见」的滚动视图。
    private func discover() -> UIScrollView? {
        var node: UIView? = superview
        var up = 0
        while let cur = node, up < 6 {
            if let sv = firstVerticalScroll(in: cur) { return sv }
            node = cur.superview
            up += 1
        }
        return nil
    }

    private func firstVerticalScroll(in root: UIView) -> UIScrollView? {
        var q: [UIView] = [root]
        var head = 0
        var steps = 0
        while head < q.count, steps < 4000 {
            let v = q[head]
            head += 1
            steps += 1
            if v.isHidden || v.alpha < 0.02 { continue }
            if let sv = v as? UIScrollView, sv !== self,
               sv.window != nil, !sv.isHidden, sv.alpha > 0.02,
               sv.bounds.width > 120, sv.bounds.height > 160,
               sv.contentSize.height > sv.bounds.height + 1,
               sv.contentSize.width <= sv.bounds.width + 8 || sv.alwaysBounceVertical {
                return sv
            }
            q.append(contentsOf: v.subviews)
        }
        return nil
    }

    private func attach(_ sv: UIScrollView) {
        target = sv
        let k = key
        obs = sv.observe(\.contentOffset, options: [.new]) { v, _ in
            let raw = v.contentOffset.y + v.adjustedContentInset.top
            Task { @MainActor in
                FoldCenter.shared.reportPush(k, y: raw)
            }
        }
    }
}

extension View {
    /// 给被推入的详情页（`TFNavShell(pushed: true)` / `TFSubPage`）挂上滚动折叠探针。
    func tfFoldProbe() -> some View {
        background(TFScrollFoldProbe())
    }
}
