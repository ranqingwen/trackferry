import SwiftUI
import Combine
import UIKit

/// Dock 折叠状态中心（PWA `Dock` 组件里的 `small / folded`）。
///
/// 对齐 `web/src/components/Dock.tsx`：
/// - 只在内容页折叠；**此刻**页不折叠；搜索页批次 32 起也折叠；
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

    /// 整页搜索打开 / 关闭（根层调用）：每次开关都先摊开并重置滚动基准。
    func setSearch(_ on: Bool) {
        searchOpen = on
        lastKey = ""
        run = 0
        unfold()
    }

    /// 每页滚动偏移回报（minY：0 = 顶部，往下滚为负）。
    ///
    /// 批次 30：底部橡皮筋回弹时 offset 会超过内容底边、再弹回来（d 为负），
    /// 以前会误当成「往回滚」把折叠又展开（滑到底界面弹一下）。现在按内容高度与
    /// 视口高度把偏移夹在 [0, maxY]，回弹段 d 恒为 0，不会误触发。
    func report(_ tab: TFDockTab, minY: CGFloat, contentHeight: CGFloat = 0, viewport: CGFloat = 0) {
        guard tab == activeTab else { return }
        var y = -minY
        if contentHeight > 0, viewport > 0 {
            y = min(max(0, y), max(0, contentHeight - viewport))
        }
        feed("tab-\(tab.rawValue)", y: y, allowFold: tab != .home && !searchOpen)
    }

    /// 被推入的详情页滚动偏移回报（contentOffset.y，已加上顶部内边距）。
    /// 不管当前停在哪个页签（从搜索里推出来的详情页也可能压在此刻页上面），都按 PWA 一样可折叠。
    ///
    /// `active`：当前是不是手指拖动 / 惯性减速（UIScrollView 的 isDragging || isDecelerating）。
    /// 不是就不累计，只把基准挪过去并清掉这轮累计 —— 对应 PWA 的 `scrollend` 归零 run。
    func reportPush(_ key: String, y raw: CGFloat, active: Bool = true) {
        let k = "push-\(key)"
        let y = max(0, raw)
        guard active else {
            if k == lastKey {
                lastY = y
                run = 0
            }
            return
        }
        // 批次 32：搜索页往上滑时底栏也要收缩（以前 searchOpen 时禁止折叠）。
        feed(k, y: y, allowFold: true)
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

/// 每个页签页的 ScrollView 都套这层：滚动回报 + 返回顶部。
///
/// 批次 31：根页和推入页统一改用 UIScrollView KVO 探针（`TFScrollFoldProbe`）——
/// 之前根页靠 GeometryReader 偏好值上报，歌单页的可刷新 ScrollView 下经常收不到稳定偏移，
/// 导致「更多能折、歌单不折」。现在直接读 UIScrollView.contentOffset，并只在拖动/减速时
/// 累计（跟 PWA 的 scrolling/scrollend 一致），底部橡皮筋回弹也不会误展开。
struct FoldedScroll<Content: View>: View {
    var tab: TFDockTab
    @ViewBuilder var content: () -> Content

    @EnvironmentObject private var fold: FoldCenter

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView(showsIndicators: false) {
                content()
                    .id(TFScrollTopAnchor.id)
            }
            // 批次 32：根页 tab 也铺主题背景（NavigationStack 的系统黑底会盖住根层 TFBackground）。
            .background(TFBackground())
            .background(TFScrollFoldProbe())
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
    /// 所在页面当前是不是露在屏幕上（搜索页常驻根视图、只切可见性）：
    /// 由隐藏变可见时让探针重新找一次滚动视图（批次 32 搜索页也要折叠）。
    var active: Bool = true

    func makeUIView(context: Context) -> TFScrollFoldProbeView {
        let v = TFScrollFoldProbeView()
        v.isActive = active
        // 批次 34：纯观察用的探针，不参与交互（避免万一挡住下层触摸）。
        v.isUserInteractionEnabled = false
        return v
    }

    func updateUIView(_ uiView: TFScrollFoldProbeView, context: Context) {
        uiView.setActive(active)
    }
}

final class TFScrollFoldProbeView: UIView {

    var isActive = true

    private let key = UUID().uuidString
    private weak var target: UIScrollView?
    private var obs: NSKeyValueObservation?

    override func didMoveToWindow() {
        super.didMoveToWindow()
        if window == nil {
            findTask?.cancel()
            findTask = nil
            obs = nil
            target = nil
            return
        }
        findSoon()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        if target == nil && isActive { findSoon() }
    }

    func setActive(_ on: Bool) {
        guard isActive != on else { return }
        isActive = on
        if on, target == nil {
            findTask?.cancel()
            findTask = nil
            findSoon()
        }
    }

    private var findTask: Task<Void, Never>?

    private func findSoon() {
        guard isActive, target == nil, findTask == nil else { return }
        findTask = Task { @MainActor [weak self] in
            // 内容（歌单网格 / 书架）是异步加载的，刚进来时页面可能还不够高、找不到可滚的
            // UIScrollView，这里每 150ms 再试一次，最多约 9 秒。
            for _ in 0..<60 {
                guard let s = self, s.window != nil else { break }
                if let sv = s.discover() {
                    s.findTask = nil
                    s.attach(sv)
                    return
                }
                try? await Task.sleep(nanoseconds: 150_000_000)
            }
            self?.findTask = nil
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
        // 先同步一次基准位置，避免第一次拖动从旧的 0 起算。
        let inset0 = sv.adjustedContentInset
        let max0 = max(0, sv.contentSize.height + inset0.top + inset0.bottom - sv.bounds.height)
        let raw0 = min(max(0, sv.contentOffset.y + inset0.top), max0)
        Task { @MainActor in FoldCenter.shared.reportPush(k, y: raw0, active: false) }
        obs = sv.observe(\.contentOffset, options: [.new]) { v, _ in
            // 批次 30：
            // - 只在手指拖动 / 惯性减速时算滚动；布局变化、程序滚动（返回顶部）不算；
            // - 把偏移夹在内容范围内：滑到底的橡皮筋回弹（offset 超过底边再弹回）不会再被当成
            //   往回滚 24pt 而把折叠展开（PWA 里 scrollY 本身就不会超过底边）。
            let active = v.isDragging || v.isDecelerating
            let inset = v.adjustedContentInset
            let maxY = max(0, v.contentSize.height + inset.top + inset.bottom - v.bounds.height)
            let raw = min(max(0, v.contentOffset.y + inset.top), maxY)
            Task { @MainActor in
                FoldCenter.shared.reportPush(k, y: raw, active: active)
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
