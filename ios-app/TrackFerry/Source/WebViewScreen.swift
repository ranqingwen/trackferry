import SwiftUI
import WebKit

/// 页面底色，与网页的底色一致，启动和重建时不先闪一下白。
let PAGE = Color(red: 0x0d / 255, green: 0x14 / 255, blue: 0x17 / 255)
let INK = Color(red: 0xf6 / 255, green: 0xf3 / 255, blue: 0xec / 255)

/// 网页那一层，没有任何工具栏：地址栏、刷新按钮、标题条一概没有，剩下的只有页面本身。
struct WebViewScreen: View {
    @ObservedObject var shell: Shell
    @Environment(\.scenePhase) private var phase

    var body: some View {
        ZStack {
            PlaybackWebView(shell: shell)
            if let notice = shell.notice {
                overlay(notice)
            }
        }
        .background(PAGE.ignoresSafeArea())
        .onChange(of: phase) { _, newPhase in
            if newPhase == .active { shell.cameForeground() }
        }
    }

    /// 连不上时盖一层说明。网络一回来、或每隔一会儿会自动重试，这里也给手动 buttons。
    private func overlay(_ text: String) -> some View {
        VStack(spacing: 12) {
            Text(text)
                .multilineTextAlignment(.center)
                .font(.system(size: 16))
                .lineSpacing(5)
                .foregroundStyle(INK)
            Button {
                shell.load()
            } label: {
                Text("重试")
                    .font(.system(size: 15, weight: .medium))
                    .foregroundStyle(PAGE)
                    .frame(minWidth: 132, minHeight: 44)
                    .background(INK.clipShape(Capsule()))
            }
            Button {
                shell.changeAddress()
            } label: {
                Text("换个地址")
                    .font(.system(size: 15, weight: .medium))
                    .foregroundStyle(INK)
                    .frame(minWidth: 132, minHeight: 44)
                    .background(Capsule().strokeBorder(INK.opacity(0.3), lineWidth: 1))
            }
        }
        .padding(28)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(PAGE.ignoresSafeArea())
    }
}

/// 全屏 WKWebView。整个应用只有一个，跟着 `Shell` 活着。
struct PlaybackWebView: UIViewRepresentable {
    @ObservedObject var shell: Shell

    func makeUIView(context: Context) -> WKWebView {
        let web = context.coordinator.buildWebView()
        shell.web = web
        shell.bootIfNeeded()
        return web
    }

    func updateUIView(_ uiView: WKWebView, context: Context) {}

    func makeCoordinator() -> Coordinator { Coordinator(shell: shell) }

    @MainActor
    final class Coordinator: NSObject, WKNavigationDelegate, WKScriptMessageHandler {

        private weak var shell: Shell?
        private var web: WKWebView?

        init(shell: Shell) {
            self.shell = shell
        }

        func buildWebView() -> WKWebView {
            if let web { return web }

            let configuration = WKWebViewConfiguration()
            // 自己家的页面要能直接起播，不必先点一下。
            configuration.mediaTypesRequiringUserActionForPlayback = []
            configuration.allowsInlineMediaPlayback = true
            // 登录要跨启动留着：用持久化的数据仓。
            configuration.websiteDataStore = .default()

            // 锁屏那座桥。网页一进来就会探测 window.TrackFerryApp，所以要在
            // 它自己的脚本跑起来之前就放好。页面自己的 navigator.mediaSession
            // 顺手按掉：它和这里的远端控制会互相打架，一个键可能触发两次切换；
            // 封面、后台播放都由 MediaCenter 负责，页面的那条路用不上。
            let boot = """
            window.TrackFerryApp = { media: function (json) { window.webkit.messageHandlers.TrackFerryApp.postMessage(json); } };
            try { Object.defineProperty(navigator, 'mediaSession', { get: function () { return undefined; } }); } catch (e) {}
            """
            configuration.userContentController.addUserScript(
                WKUserScript(source: boot, injectionTime: .atDocumentStart, forMainFrameOnly: true)
            )
            configuration.userContentController.add(self, name: "TrackFerryApp")

            let view = WKWebView(frame: .zero, configuration: configuration)
            // 页面自己滚；整页再拉出一道系统的回弹光晕不像应用。
            view.scrollView.bounces = false
            view.backgroundColor = UIColor(red: 0x0d / 255, green: 0x14 / 255, blue: 0x17 / 255, alpha: 1)
            view.isOpaque = true
            view.navigationDelegate = self
            web = view
            return view
        }

        // ---- 网页推来的播放状态 ----

        func userContentController(_ userContentController: WKUserContentController,
                                   didReceive message: WKScriptMessage) {
            guard message.name == "TrackFerryApp" else { return }
            MediaCenter.shared.ingest(message.body as? String, web: web)
        }

        // ---- 出事时自己恢复，不留黑屏 ----

        func webView(_ webView: WKWebView,
                     decidePolicyFor navigationResponse: WKNavigationResponse,
                     decisionHandler: @escaping (WKNavigationResponsePolicy) -> Void) {
            // NAS 重启、反向代理后面的服务还没起来时是 502/503/504。
            if navigationResponse.isForMainFrame,
               let http = navigationResponse.response as? HTTPURLResponse,
               http.statusCode >= 500 {
                decisionHandler(.cancel)
                shell?.fail(webView.url?.host)
                return
            }
            decisionHandler(.allow)
        }

        func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
            shell?.fail(webView.url?.host)
        }

        func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
            shell?.fail(webView.url?.host)
        }

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            shell?.pageFinished()
        }

        /// 网页的渲染进程被系统杀掉（极少见）：重新载入，应用本身不退出。
        func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
            webView.reload()
        }
    }
}
