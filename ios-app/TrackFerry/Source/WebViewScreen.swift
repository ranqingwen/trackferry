import SwiftUI
import WebKit
#if canImport(ObjectiveC)
import ObjectiveC
#endif

/// 页面底色，与网页的底色一致，启动和重建时不先闪一下白。
let PAGE = Color(red: 0x0d / 255, green: 0x14 / 255, blue: 0x17 / 255)
let INK = Color(red: 0xf6 / 255, green: 0xf3 / 255, blue: 0xec / 255)

/// 临时诊断面板：锁屏的每一环有没有通，一眼看完。定位完就移除。
final class BridgeDebug: ObservableObject {
    static let shared = BridgeDebug()
    @Published var boot = "?"       // 文档开始的注入脚本跑了没有
    @Published var adopted = "?"    // 页面把桥接过去了没有（__trackferryMedia 存在）
    @Published var count = 0        // 收到网页推来的 media(json) 条数
    @Published var title = "-"      // 页面 mediaSession 里的歌名
    @Published var state = "-"      // 页面 mediaSession 的播放状态
    @Published var art = "-"        // 封面取到没有（取到/已注入/注入:xxx）
    @Published var error = "-"      // 页面最近一条 console.error
    @Published var pref = "?"       // 后台开关设进了哪里（prefs/config/无）
    @Published var alive = 0        // 后台期间活过的秒数，还在涨就是没被挂起
    @Published var stolen = 0       // 后台播放被系统掐掉的次数
    @Published var lock = "-"       // 我们写的封面还在不在锁屏信息里（有/抹）
    @Published var bg = ""          // 上一次从后台回来的小结
    @Published var native = "-"     // 原生播放器接管情况（原生:连…/放/失败/无声）
    @Published var np = "-"         // Now Playing 会话有没有拿到（活跃/被占/无）
    @Published var ms = "?"         // 网页自建会话按住没有（影/无）
}

/// 网页那一层，没有任何工具栏：地址栏、刷新按钮、标题条一概没有，剩下的只有页面本身。
struct WebViewScreen: View {
    @ObservedObject var shell: Shell
    @ObservedObject var debug = BridgeDebug.shared
    @Environment(\.scenePhase) private var phase

    var body: some View {
        ZStack {
            // Safari 是怎么铺的，这里就怎么铺：整页延伸到状态栏和底部横条
            // 底下，留白由页面自己的 env(safe-area-inset) 处理，不会露出
            // 一圈不同色的底。
            PlaybackWebView(shell: shell)
                .ignoresSafeArea(.all)
            if let notice = shell.notice {
                overlay(notice)
            }
            debugStrip
        }
        .background(PAGE.ignoresSafeArea())
        .onChange(of: phase) { newPhase in
            if newPhase == .active { shell.cameForeground() }
            if newPhase == .background { MediaCenter.shared.enteringBackground() }
        }
    }

    /// 临时诊断条：左上角一小行，不挡手，确认后移除。
    private var debugStrip: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text("包:\(Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "?")")
            Text("桥 注入:\(debug.boot) 页面:\(debug.adopted) 收到:\(debug.count) 影:\(debug.ms)")
            Text("曲:\(debug.title) 态:\(debug.state) 封面:\(debug.art)")
            Text("\(debug.native) 会话:\(debug.np) 图:\(debug.lock) 后台:\(debug.pref) 活:\(debug.alive)s")
            if !debug.bg.isEmpty { Text(debug.bg) }
            if debug.error != "-" { Text("页错:\(debug.error)") }
        }
        .font(.system(size: 10, weight: .medium, design: .monospaced))
        .foregroundStyle(.yellow.opacity(0.85))
        .lineLimit(1)
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .allowsHitTesting(false)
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
        MediaCenter.shared.attach(web)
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

            // 这个 WebKit 内部开关（allowsBackgroundMediaPlayback）以前是必需的：
            // 那时出声的是页面自己，不打开它，锁屏一按页面音频就被掐掉。
            // 现在出声的是原生 AVPlayer，页面那条只剩一条静音的时间线，而开关的副作用
            // 恰恰是致命的——开关一开，WebKit 就在后台继续持有自己的媒体会话，锁屏卡片
            // 的归属一直挂在 WebKit 身上。点歌名时系统把这件事派给 WebKit，它又无从
            // 打开一个 web app，于是表现成「点了完全没反应」。参照项目（纯原生播放器，
            // 没有 WKWebView）一直是好的，差别就在这里。
            //
            // 关掉它：进后台后系统掐掉页面音频，WebKit 的会话随之失效，锁屏只剩原生
            // 一家，点击自然归回本应用。页面时间线的恢复由 MediaCenter 在回前台时
            // 「让页面追上原生」负责（这也顺手修掉了「锁屏到 20 秒、解锁退回 12 秒」）。
            // 万一某些机器上原生接管失败、退回页面发声，可以用 TF_KEEP_BG 编回旧行为。
            #if TF_KEEP_BG
            let prefOK = Self.forceTrue(configuration.preferences,
                                        key: "allowsBackgroundMediaPlayback",
                                        ivar: "_allowsBackgroundMediaPlayback")
            let configOK = prefOK ? false : Self.forceTrue(configuration,
                                                           key: "allowsBackgroundMediaPlayback",
                                                           ivar: "_allowsBackgroundMediaPlayback")
            BridgeDebug.shared.pref = prefOK ? "prefs" : (configOK ? "config" : "无")
            #else
            BridgeDebug.shared.pref = "关"
            #endif

            // 锁屏那座桥（后台播放保活与诊断用）。网页一进来就会探测
            // window.TrackFerryApp，所以要在它自己的脚本跑起来之前就放好。
            // 页面的 navigator.mediaSession 不做任何手脚，见 bootJS 处的说明。
            configuration.userContentController.addUserScript(
                WKUserScript(source: Self.bootJS, injectionTime: .atDocumentStart, forMainFrameOnly: true)
            )
            configuration.userContentController.add(self, name: "TrackFerryApp")
            configuration.userContentController.add(self, name: "TrackFerryCmd")
            configuration.userContentController.add(self, name: "TrackFerryLog")

            let view = WKWebView(frame: .zero, configuration: configuration)
            // 页面自己滚；整页再拉出一道系统的回弹光晕不像应用。
            view.scrollView.bounces = false
            // 视口多大页面就多大多高，系统别自作主张加内边距——留白页面自己管。
            view.scrollView.contentInsetAdjustmentBehavior = .never
            view.backgroundColor = UIColor(red: 0x0d / 255, green: 0x14 / 255, blue: 0x17 / 255, alpha: 1)
            view.isOpaque = true
            view.navigationDelegate = self
            web = view
            return view
        }

        /// 把某个 WebKit 内部开关设成 true。这些键多半没 setter 只有 ivar，
        /// 所以先查 ivar 再 KVC，设完顺手读回来确认。
        static func forceTrue(_ obj: NSObject, key: String, ivar: String) -> Bool {
            let setter = NSSelectorFromString("set" + key.prefix(1).uppercased() + String(key.dropFirst()) + ":")
            guard hasIvar(obj, ivar) || obj.responds(to: setter) else { return false }
            obj.setValue(true, forKey: key)
            return (obj.value(forKey: key) as? Bool) ?? true
        }

        /// 顺着继承链找有没有这个实例变量。
        static func hasIvar(_ obj: NSObject, _ name: String) -> Bool {
            var cls = type(of: obj) as AnyClass
            while true {
                var count: UInt32 = 0
                if let list = class_copyIvarList(cls, &count) {
                    for i in 0..<Int(count) {
                        if let raw = ivar_getName(list[i]), String(cString: raw) == name {
                            free(list)
                            return true
                        }
                    }
                    free(list)
                }
                guard let parent = class_getSuperclass(cls) else { return false }
                cls = parent
            }
        }

        /// 桥（后台播放与诊断用），文档开始时注入一次；页面万一从缓存恢复
        /// 没赶上那一针，didFinish 里还会再补一次。
        ///
        /// 关于 navigator.mediaSession：这里把它换成一只「影子」——页面读写一切照常
        /// （metadata、playbackState、setActionHandler 都能用，不会抛错），但 WebKit
        /// 收不到这些注册，也就不会替网页建一个自己的「正在播放」会话。
        ///
        /// 为什么必须这么做：锁屏卡片的「点歌名打开应用」是按会话归属去派发的
        /// （WebKit bug 267810 记录过同类现象：点标题打不开正确的应用）。应用里只要有
        /// 网页音频在播，WebKit 就会建一个归属「网页」的会话；点标题时系统派给它，
        /// 它又找不到可打开的 web app，于是就毫无反应。把网页会话拿掉，锁屏就只剩
        /// 原生这一家，点击自然归回本应用。
        static let bootJS = """
        window.TrackFerryApp = { media: function (json) { window.webkit.messageHandlers.TrackFerryApp.postMessage(json); } };
        (function () {
          try {
            var stub = {
              metadata: null,
              playbackState: 'none',
              setActionHandler: function () {},
              setPositionState: function () {},
              setCameraActive: function () {},
              setMicrophoneActive: function () {}
            };
            var ok = false;
            try {
              Object.defineProperty(navigator, 'mediaSession', {
                get: function () { return stub; },
                configurable: true
              });
              ok = (navigator.mediaSession === stub);
            } catch (e) {}
            if (!ok) {
              // 实例上盖不住就盖原型；再不行只屏蔽按键注册，至少别让它建会话。
              try {
                Object.defineProperty(Object.getPrototypeOf(navigator), 'mediaSession', {
                  get: function () { return stub; },
                  configurable: true
                });
                ok = (navigator.mediaSession === stub);
              } catch (e) {}
            }
            if (!ok) {
              try {
                var real = navigator.mediaSession;
                if (real) {
                  real.setActionHandler = function () {};
                  ok = true;
                }
              } catch (e) {}
            }
            window.__tfMS = ok ? 1 : 0;
          } catch (e) { window.__tfMS = 0; }
        })();
        window.__tfBootOK = true;
        try {
          var __tfErr = console.error;
          console.error = function () {
            try { window.webkit.messageHandlers.TrackFerryLog.postMessage(Array.prototype.map.call(arguments, String).join(' ').slice(0, 200)); } catch (e) {}
            __tfErr.apply(console, arguments);
          };
          window.addEventListener('error', function (e) {
            try { window.webkit.messageHandlers.TrackFerryLog.postMessage(String(e.message || e).slice(0, 200)); } catch (x) {}
          });
        } catch (e) {}

        // 界面上的「上一首」按钮：网页自己那条规则是「位置超过 4 秒先回到本曲开头」
        // （Apple Music / Spotify 的手感），点一下只是跳回开头，用起来像按钮坏了。
        // 国内播放器（网易云、QQ 音乐）都是直接切上一首，用户按的也是那个手感。
        // 这里在捕获阶段把它截下来交给原生，和锁屏按键走同一套规则——
        // 好处是不必等用户重新部署服务端，界面上立刻就对了。
        (function () {
          // 这份脚本在文档开始时注入一次，didFinish 里还会再补一次（防缓存恢复漏针）。
          // 监听必须幂等：挂两遍的话一次点击会发两次 previous，表现就是「点上一首跳到上两首」。
          // 另外用 stopImmediatePropagation——stopPropagation 只挡别的节点，挡不住挂在
          // 同一个 document 上的第二个监听。
          if (window.__tfPrevHooked) return;
          try {
            document.addEventListener('click', function (e) {
              var el = e.target;
              while (el && el !== document) {
                if (el.tagName === 'BUTTON' && el.getAttribute('title') === '上一首') {
                  e.preventDefault();
                  e.stopImmediatePropagation();
                  try { window.webkit.messageHandlers.TrackFerryCmd.postMessage('previous'); } catch (x) {}
                  return;
                }
                el = el.parentElement;
              }
            }, true);
            window.__tfPrevHooked = true;
          } catch (e) { window.__tfPrevHooked = false; }
        })();
        """

        /// 探针：注入跑了没有、页面接上了没有、网页自建会话有没有被按住。
        static let probeJS = "JSON.stringify({boot: !!window.__tfBootOK, adopt: (typeof window.__trackferryMedia === 'function'), ms: window.__tfMS === 1})"

        // ---- 网页推来的播放状态 ----

        func userContentController(_ userContentController: WKUserContentController,
                                   didReceive message: WKScriptMessage) {
            switch message.name {
            case "TrackFerryApp":
                BridgeDebug.shared.count += 1
                MediaCenter.shared.ingest(message.body as? String)
            case "TrackFerryLog":
                let d = BridgeDebug.shared
                d.error = String((message.body as? String)?.prefix(60) ?? "?")
            case "TrackFerryCmd":
                // 页面上的「上一首」按钮被下面的注入脚本截住了，交回原生按统一规则处理。
                if (message.body as? String) == "previous" { MediaCenter.shared.forcePrevious() }
            default:
                break
            }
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
            // 保险：万一文档开始那一针没赶上（缓存恢复等），页面跑起来后再补一次。
            webView.evaluateJavaScript(Self.bootJS, completionHandler: nil)
            probe(webView)
            // 页面脚本万一比 didFinish 晚收尾：再探两次。
            for delay in [2.0, 5.0] {
                DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
                    self?.probe(webView)
                }
            }
            shell?.pageFinished()
        }

        private func probe(_ webView: WKWebView) {
            webView.evaluateJavaScript(Self.probeJS) { result, _ in
                guard let s = result as? String,
                      let data = s.data(using: .utf8),
                      let j = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return }
                DispatchQueue.main.async {
                    let d = BridgeDebug.shared
                    d.boot = (j["boot"] as? Bool == true) ? "OK" : "NO"
                    d.adopted = (j["adopt"] as? Bool == true) ? "OK" : "NO"
                    d.ms = (j["ms"] as? Bool == true) ? "影" : "无"
                }
            }
        }

        /// 网页的渲染进程被系统杀掉（极少见）：重新载入，应用本身不退出。
        func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
            webView.reload()
        }
    }
}
