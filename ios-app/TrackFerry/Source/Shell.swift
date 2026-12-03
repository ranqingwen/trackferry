import Combine
import Foundation
import Network
import WebKit

/**
 * 应用那一层的大脑：连上了没有、网页连不连得上、出错时怎么自己恢复。
 *
 * 与安卓端的 `WebActivity.kt` 对应：
 * - 连不上服务器（不在家、NAS 重启中、反向代理 502）：盖一层说明，网络一回来、
 *   或每隔一会儿自动重试，也能手动重试或换地址；
 * - 回到前台：连不上就立刻再试。
 *
 * 只在主线程上使用（SwiftUI、导航代理、定时器都来自主线程），不标隔离。
 */
final class Shell: ObservableObject {

    /// nil：网页正常；非 nil：盖一层说明，写的是给人看的那句话。
    @Published var notice: String?
    /// 连接页 ⇄ 网页层。
    @Published var connected: Bool

    /// 网页与锁屏那座桥共用同一个 WebView；应用活着它就活着。
    var web: WKWebView?
    private var failed = false
    private var booted = false
    private var retry: DispatchWorkItem?
    private var monitor: NWPathMonitor?

    init() {
        connected = Server.base != nil
    }

    /// 连接页连上了：记住地址，进网页层。换地址回来时网页层还在，直接重载。
    func connect(_ base: String) {
        Server.base = base
        connected = true
        failed = false
        notice = nil
        if booted { load() }
    }

    /// 「换个地址」：清掉记忆，回到连接页。网页层留着，连上新的直接换。
    func changeAddress() {
        Server.base = nil
        connected = false
        failed = false
        notice = nil
        MediaCenter.shared.reset()
        retry?.cancel()
    }

    /// 网页层第一次上屏：加载，开始盯着网络。
    func bootIfNeeded() {
        guard !booted else { return }
        booted = true
        load()
        watchNetwork()
    }

    func load() {
        retry?.cancel()
        retry = nil
        guard let base = Server.base, let web else { return }
        // 从出错页恢复过来的：说明层先改成「正在连接…」，等页面真的回来再撤。
        if failed { notice = "正在连接…" }
        failed = false
        web.load(URLRequest(url: Server.page(base)))
    }

    /// 主框架加载失败，或返回 5xx。host 是连的那个地址，写进说明里。
    func fail(_ host: String?) {
        if failed { return }
        failed = true
        let where_ = host ?? "服务器"
        notice = "连不上 \(where_)\n\n不在家里的网络、NAS 正在重启，都会这样。\n网络一回来会自动再试。"
        scheduleRetry()
    }

    /// 页面真的回来了：撤掉说明层。
    func pageFinished() {
        failed = false
        notice = nil
    }

    /// 回到前台：连不上就立刻再试，不等下一轮。
    func cameForeground() {
        if failed { load() }
    }

    private func scheduleRetry() {
        retry?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self, self.failed else { return }
            self.load()
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 8, execute: work)
        retry = work
    }

    /// 网络回来（换了 Wi-Fi、回到家）就立刻再试，不等下一轮。
    private func watchNetwork() {
        let m = NWPathMonitor()
        m.pathUpdateHandler = { [weak self] path in
            guard path.status == .satisfied else { return }
            DispatchQueue.main.async {
                guard let self, self.failed else { return }
                self.load()
            }
        }
        m.start(queue: DispatchQueue.global(qos: .utility))
        monitor = m
    }
}
