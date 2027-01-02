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
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .center, spacing: 8) {
                TFBackButton(title: backTitle, action: onBack)
                Spacer(minLength: 8)
                trailing()
            }
            Text(title)
                .font(.system(size: 32, weight: .bold))
                .foregroundStyle(TF.ink)
                .lineLimit(1)
        }
        .padding(.horizontal, 16)
        .padding(.top, 8)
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

/// 找到所在的 `UINavigationController`，把右滑返回手势的 delegate 接过来，只要求「栈里多于一层」。
final class TFNavPopDelegate: NSObject, UIGestureRecognizerDelegate {
    static let shared = TFNavPopDelegate()
    weak var nav: UINavigationController?

    func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        (nav?.viewControllers.count ?? 0) > 1
    }
}

struct TFNavGestureEnabler: UIViewControllerRepresentable {
    final class Probe: UIViewController {
        override func didMove(toParent parent: UIViewController?) {
            super.didMove(toParent: parent)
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
                    TFNavPopDelegate.shared.nav = nav
                    nav.interactivePopGestureRecognizer?.delegate = TFNavPopDelegate.shared
                    nav.interactivePopGestureRecognizer?.isEnabled = true
                    break
                }
                vc = cur.parent
            }
        }
    }
    func makeUIViewController(context: Context) -> Probe { Probe() }
    func updateUIViewController(_ uiViewController: Probe, context: Context) {}
}
