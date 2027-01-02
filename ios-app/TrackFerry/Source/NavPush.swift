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
    /// 系统 pop 时会把绑定置回 false；这里延迟一点再清 nil，
    /// 免得退回动画还没播完内容就先变空。
    func tfPushItem<I, D: View>(_ item: Binding<I?>, @ViewBuilder destination: @escaping (I) -> D) -> some View {
        let live = Binding<Bool>(
            get: { item.wrappedValue != nil },
            set: { on in
                if !on {
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) {
                        if item.wrappedValue != nil { item.wrappedValue = nil }
                    }
                }
            }
        )
        return self.navigationDestination(isPresented: live) {
            TFNavTarget(item: item, build: destination)
        }
    }

    /// 打开导航栈时启用系统左缘右滑返回（自定义左上角返回按钮时系统默认会关掉手势）。
    func tfSwipeBack() -> some View {
        self.background(TFNavGestureEnabler())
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

/// 按可选值渲染被推入的页面（值还在就画，不做类型擦除）。
private struct TFNavTarget<I, D: View>: View {
    let item: Binding<I?>
    let build: (I) -> D

    var body: some View {
        if let value = item.wrappedValue {
            build(value)
        }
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
