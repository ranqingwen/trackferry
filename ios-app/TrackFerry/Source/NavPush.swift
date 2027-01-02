import Foundation
import SwiftUI
import UIKit

/// 批次 21：详情页从「浮动弹窗」改成导航栈 push（打开新页面、系统左缘右滑返回）。
///
/// `TFNavShell`：详情页原来自己包了一层 `NavigationStack`（弹窗用）；被 push 进来时
/// 外面已经有导航栈，再套一层会把 push 打断，所以按 `pushed` 决定包不包。
struct TFNavShell<Content: View>: View {
    var pushed: Bool = false
    var content: () -> Content

    init(pushed: Bool = false, @ViewBuilder content: @escaping () -> Content) {
        self.pushed = pushed
        self.content = content
    }

    var body: some View {
        if pushed {
            content()
                // 批次 32：推入页统一铺主题背景（之前 NavigationStack 的系统黑底把根层的渐变盖住了），
                // 列表（List）也把系统不透明底色隐掉，露出主题渐变（夜渡深青 / 晨雾青等）。
                .scrollContentBackground(.hidden)
                .background(TFBackground())
                // 批次 30：被推入的页面底部给 Dock 让位，滑到底最后一行不会被底栏 / 迷你播放条挡住。
                .safeAreaInset(edge: .bottom) { Color.clear.frame(height: TFInsets.dock) }
                .navigationBarBackButtonHidden(true)
                .tfSwipeBack()
                // 批次 27：推入的详情页往下滑时，底栏照 PWA 一样折叠。
                .tfFoldProbe()
        } else {
            NavigationStack {
                content()
            }
        }
    }
}

extension View {
    /// 根页面隐藏系统导航栏（页面自己画标题/按钮）。
    func tfNavHidden() -> some View {
        self.toolbar(.hidden, for: .navigationBar)
    }

    /// 按布尔值 push 新页面。
    func tfPush<D: View>(_ active: Binding<Bool>, @ViewBuilder destination: @escaping () -> D) -> some View {
        self.navigationDestination(isPresented: active, destination: destination)
    }

    /// 按可选值 push 新页面。
    ///
    /// 系统 pop 时会把绑定置回 false；延迟一点再清 nil，免得退回动画还没播完内容就先变空。
    /// 批次 35：
    /// - 以前这里延迟清 nil 不看有没有新的推入 —— 刚退回 0.6 秒内点别的卡片，新选中的会被那次延迟清掉
    ///   （表现成「要点两次才能进」）。现在用 `TFNavGate` 记一个代数，只有期间没有新的推入才清；
    /// - 左缘右滑返回有时不会回调绑定 set(false)，item 一直是旧值，之后再点卡片状态不变就永远推不进去
    ///   （表现成「一直打不开，要重开 App」）。现在由被推入页的 `onDisappear` 兜底清掉旧值。
    func tfPushItem<I, D: View>(_ item: Binding<I?>, @ViewBuilder destination: @escaping (I) -> D) -> some View {
        modifier(TFPushItemModifier(item: item, destination: destination))
    }

    /// 打开导航栈时启用系统左缘右滑返回（自定义左上角返回按钮时系统默认会关掉手势）。
    func tfSwipeBack() -> some View {
        self.background(TFNavGestureEnabler())
    }
}

/// 批次 37：点卡片推入前先清掉可能残留的旧选中值，下一拍再赋新值。
///
/// 系统左缘右滑返回有时不会把 SwiftUI 的 `navigationDestination(isPresented:)` 置回 false，
/// 选中值也一直非空：之后点同一类的卡片（比如曲库页的歌手）值变了但「已展示」还是 true，
/// 整组卡片就都点不进去了（上面专辑那组是另一个绑定，所以还能点）。
/// 这里强制走一次 nil → 新值，让 SwiftUI 重新推入。
func tfPushNow<I>(_ binding: Binding<I?>, _ value: I) {
    if binding.wrappedValue != nil {
        binding.wrappedValue = nil
        DispatchQueue.main.async { binding.wrappedValue = value }
    } else {
        binding.wrappedValue = value
    }
}

/// 批次 24：被推入页面的顶部「返回胶囊 + 大标题」（PWA `.back` + `h1` 的样式）。
struct TFPageHeader<Trailing: View>: View {
    let title: String
    var backTitle: String = "返回"
    let onBack: () -> Void
    let trailing: () -> Trailing

    init(title: String, backTitle: String = "返回", onBack: @escaping () -> Void, @ViewBuilder trailing: @escaping () -> Trailing) {
        self.title = title
        self.backTitle = backTitle
        self.onBack = onBack
        self.trailing = trailing
    }

    var body: some View {
        // 批次 32：和根页 / 设置页统一 —— 返回胶囊行 34pt，隔 12pt，30pt 大标题。
        VStack(alignment: .leading, spacing: TFHead.gap) {
            HStack(alignment: .center, spacing: 8) {
                TFBackButton(title: backTitle, action: onBack)
                Spacer(minLength: 8)
                trailing()
            }
            .frame(height: TFHead.bar)
            Text(title)
                .font(.system(size: TFHead.title, weight: .bold))
                .foregroundStyle(TF.ink)
                .lineLimit(1)
        }
        .padding(.horizontal, 16)
        .padding(.top, TFHead.top)
    }
}

extension TFPageHeader where Trailing == EmptyView {
    init(title: String, backTitle: String = "返回", onBack: @escaping () -> Void) {
        self.init(title: title, backTitle: backTitle, onBack: onBack) { EmptyView() }
    }
}

/// 批次 26：「更多 → 设置」里各个子页统一的外壳：隐藏系统导航栏，顶部画「‹ 设置」胶囊 + 大标题，
/// 右边可放原导航栏上的操作按钮（刷新 / 加号等），并启用左缘右滑返回。
struct TFSubPage<Content: View, Trailing: View>: View {
    let title: String
    var backTitle: String = "设置"
    let trailing: () -> Trailing
    let content: () -> Content
    @Environment(\.dismiss) private var dismiss

    init(title: String, backTitle: String = "设置",
         @ViewBuilder trailing: @escaping () -> Trailing,
         @ViewBuilder content: @escaping () -> Content) {
        self.title = title
        self.backTitle = backTitle
        self.trailing = trailing
        self.content = content
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            TFPageHeader(title: title, backTitle: backTitle, onBack: { dismiss() }, trailing: trailing)
            content()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        // 批次 32：设置子页也铺主题背景，List 的默认不透明底色隐掉（之前整页是系统黑）。
        .scrollContentBackground(.hidden)
        .background(TFBackground())
        // 批次 30：设置子页底部同样给 Dock 留空（List / ScrollView 最后一行能滑到 Dock 上面）。
        .safeAreaInset(edge: .bottom) { Color.clear.frame(height: TFInsets.dock) }
        .tfNavHidden()
        .tfSwipeBack()
        .tfFoldProbe()
    }
}

extension TFSubPage where Trailing == EmptyView {
    init(title: String, backTitle: String = "设置", @ViewBuilder content: @escaping () -> Content) {
        self.init(title: title, backTitle: backTitle, trailing: { EmptyView() }, content: content)
    }
}

/// 推入页的「代数」：每次有页面真正出现（onAppear）就 +1，
/// 延迟清 nil 之前核对代数没变，避免把刚选中、刚开始推入的新页面误清掉。
final class TFNavGate<I>: ObservableObject {
    var generation = 0
    /// 退场动画期间先保住要画的内容（item 清掉后不至于立刻变空）。
    var lastValue: I?
    weak var nav: UINavigationController?
    weak var page: UIViewController?
}

private struct TFPushItemModifier<I, D: View>: ViewModifier {
    let item: Binding<I?>
    let destination: (I) -> D
    @StateObject private var gate = TFNavGate<I>()

    func body(content: Content) -> some View {
        let live = Binding<Bool>(
            get: { item.wrappedValue != nil },
            set: { on in
                guard !on else { return }
                // 批次 36：系统返回时立刻清掉选中值（下一拍动手，避免在视图更新里改状态）。
                // 以前延迟 0.6 秒再清，期间再点别的卡片会被那次延迟清掉 —— 「点快了要点两次」。
                if item.wrappedValue != nil {
                    gate.lastValue = item.wrappedValue
                    DispatchQueue.main.async {
                        item.wrappedValue = nil
                    }
                }
            }
        )
        return content.navigationDestination(isPresented: live) {
            TFNavTarget(item: item, gate: gate, build: destination)
        }
    }
}

/// 按可选值渲染被推入的页面（值还在就画，不做类型擦除）。
private struct TFNavTarget<I, D: View>: View {
    let item: Binding<I?>
    let gate: TFNavGate<I>
    let build: (I) -> D

    var body: some View {
        let value = item.wrappedValue ?? gate.lastValue
        Group {
            if let value {
                build(value)
            }
        }
        .onAppear {
            if let v = item.wrappedValue { gate.lastValue = v }
            gate.generation += 1
        }
        .background(TFNavPageProbe { nav, page in
            gate.nav = nav
            gate.page = page
        })
        .onDisappear {
            // 批次 36：只有真的是本页被弹出（不在导航栈里了）才兜底清值。
            // 以前一 onDisappear 就清 —— 从本页再推入子页（歌手页 → 专辑页、全部专辑 → 专辑页）时
            // 本页也会 onDisappear，0.6 秒后把父页的选中值清掉，整条栈被弹回曲库首页。
            let gen = gate.generation
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.55) {
                guard gate.generation == gen else { return }
                if let nav = gate.nav, let page = gate.page,
                   nav.viewControllers.contains(where: { $0 === page }) {
                    return
                }
                if item.wrappedValue != nil {
                    gate.lastValue = item.wrappedValue
                    item.wrappedValue = nil
                }
            }
        }
    }
}

/// 找到被推入页面所在的导航控制器和栈里对应的那一页
/// （用来判断页面是被更深的子页盖住了，还是真的被弹出了）。
private struct TFNavPageProbe: UIViewControllerRepresentable {
    let onAttach: (UINavigationController, UIViewController) -> Void

    final class Probe: UIViewController {
        var onAttach: ((UINavigationController, UIViewController) -> Void)?
        override func didMove(toParent parent: UIViewController?) {
            super.didMove(toParent: parent)
            attach()
        }
        override func viewDidAppear(_ animated: Bool) {
            super.viewDidAppear(animated)
            attach()
        }
        private func attach() {
            // 批次 37：先沿着父链找到真正包着本探针的那一页（在导航栈里的那个 controller），
            // 拿不到才退回栈顶 —— 以前直接取 viewControllers.last，推入 / 弹出动画期间
            // 偶尔取到的是上一页，导致「本页被弹出」判断失效、选中值清不掉，之后点卡片没反应。
            var chain: [UIViewController] = []
            var vc: UIViewController? = self
            var nav: UINavigationController?
            while let cur = vc {
                chain.append(cur)
                if nav == nil { nav = cur.navigationController }
                vc = cur.parent
            }
            guard let nav else { return }
            let page = chain.first { c in nav.viewControllers.contains(where: { $0 === c }) }
                ?? nav.viewControllers.last
            guard let page else { return }
            onAttach?(nav, page)
        }
    }

    func makeUIViewController(context: Context) -> Probe {
        let probe = Probe()
        probe.onAttach = onAttach
        return probe
    }
    func updateUIViewController(_ uiViewController: Probe, context: Context) {
        uiViewController.onAttach = onAttach
    }
}

/// 底部给 Dock 让出的高度：展开 62 + 底距 6 + 迷你播放条 56 + 间距 8 = 132，再留 8 余量。
enum TFInsets {
    static let dock: CGFloat = 140
}

/// 找到所在的 `UINavigationController`，把右滑返回手势的 delegate 接过来，只要求「栈里多于一层」。
///
/// 批次 30：以前这里是个单例、只有一个 `weak nav`，而四个页签的 NavigationStack 常驻叠在一起，
/// 每个页面上的 Probe 都会去写同一个 `nav` —— 最后挂上去的往往是别的页签的栈（只有一层），
/// 于是右滑返回时 `shouldBegin` 返回 false，只能点左上角按钮。现在每个 nav 一个 delegate。
final class TFNavPopDelegate: NSObject, UIGestureRecognizerDelegate {

    private static var delegates: [ObjectIdentifier: TFNavPopDelegate] = [:]
    private static let lock = NSLock()

    private weak var nav: UINavigationController?

    static func attach(to nav: UINavigationController) {
        let key = ObjectIdentifier(nav)
        lock.lock()
        let delegate: TFNavPopDelegate
        if let existing = delegates[key] {
            delegate = existing
        } else {
            delegate = TFNavPopDelegate()
            delegates[key] = delegate
        }
        delegate.nav = nav
        lock.unlock()
        nav.interactivePopGestureRecognizer?.delegate = delegate
        nav.interactivePopGestureRecognizer?.isEnabled = true
    }

    func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        guard let nav else { return false }
        return nav.viewControllers.count > 1 && nav.transitionCoordinator == nil
    }
}

struct TFNavGestureEnabler: UIViewControllerRepresentable {
    final class Probe: UIViewController {
        override func didMove(toParent parent: UIViewController?) {
            super.didMove(toParent: parent)
            attach()
        }
        override func viewWillAppear(_ animated: Bool) {
            super.viewWillAppear(animated)
            attach()
        }
        override func viewDidAppear(_ animated: Bool) {
            super.viewDidAppear(animated)
            attach()
        }
        private func attach() {
            var vc: UIViewController? = self
            while let cur = vc {
                if let nav = cur.navigationController {
                    TFNavPopDelegate.attach(to: nav)
                    break
                }
                vc = cur.parent
            }
        }
    }
    func makeUIViewController(context: Context) -> Probe { Probe() }
    func updateUIViewController(_ uiViewController: Probe, context: Context) {}
}
