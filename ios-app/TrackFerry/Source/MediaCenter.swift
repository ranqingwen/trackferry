import AVFAudio
import UIKit
import WebKit

/**
 * 封面的搬运工。
 *
 * 锁屏信息由 WebKit 全权负责：页面自己的 navigator.mediaSession 照 Safari 的方式
 * 工作，标题、歌手、进度、上一首/下一首都是 WebKit 搬上锁屏的（±10 秒的问题作者
 * 在 v1.9.0 已修过，前提是不去碰页面的 mediaSession）。原生层不再写
 * MPNowPlayingInfoCenter——WebKit 每次刷新进度都会整份重写锁屏信息，应用层写进去
 * 的东西转眼就被抹掉，两家抢写入权只会两败俱伤。
 *
 * 唯一要补的还是封面：iOS 16.1 的 WebKit 不会替页面去取封面图（Safari 同病，
 * 锁屏只剩灰色占位）。做法是把图搬到页面手里——原生带着登录 Cookie 把封面取
 * 下来，转成 base64 的 data: URL，写回页面的 mediaSession.metadata。WebKit 拿到
 * 的就是现成的图，不用再联网取，旧系统的取图缺陷也就绕开了；而且写入权从头到
 * 尾只有 WebKit 一家，谁也不覆盖谁。页面之后若因换歌/拖进度重设了 metadata（变
 * 回 http 地址），轮询会在两秒内再注入一次，自动纠偏。
 *
 * 音频会话也在这里：起播前把类别定为 .playback（配 Info.plist 的 audio 后台模式，
 * 熄屏歌不停），但绝不反复 setActive——WKWebView 的音频由 WebKit 自己管理激活，
 * 应用层反复激活会把网页音频打断（表现为放两秒就停、锁屏却显示播放中）。只在
 * 切后台那一刻激活一次，给后台播放上一道保险。
 */
final class MediaCenter {

    static let shared = MediaCenter()

    private weak var web: WKWebView?
    private var pollTimer: Timer?
    /// 当前封面原图（取下来的原始字节，注入用）。换歌即作废。
    private var artData: Data?
    private var artMIME = "image/jpeg"
    private var artURL = ""
    private var lastTitle = ""
    private var lastState = ""

    // ---- 挂载与会话 ----

    /// WebView 建好就挂进来。类别要在网页音频起播之前定好。
    func attach(_ web: WKWebView?) {
        self.web = web
        let session = AVAudioSession.sharedInstance()
        if session.category != .playback {
            try? session.setCategory(.playback, mode: .default)
        }
        startTimer()
    }

    /// 切后台那一刻调用：还在放歌就把会话激活一次，保证后台继续放。
    /// 平时（前台）绝不去碰激活——会打断 WebKit 的音频。
    func enteringBackground() {
        guard lastState == "playing" else { return }
        try? AVAudioSession.sharedInstance().setActive(true)
    }

    /// 应用被整个关掉时用：清掉缓存。
    func reset() {
        artData = nil
        artURL = ""
        lastTitle = ""
        lastState = ""
    }

    // ---- 轮询页面的 mediaSession ----

    private func startTimer() {
        guard pollTimer == nil else { return }
        let t = Timer(timeInterval: 2.0, repeats: true) { [weak self] _ in self?.pollOnce() }
        RunLoop.main.add(t, forMode: .common)
        pollTimer = t
    }

    /// 页面 metadata 里的封面地址若已经是 data:（我们注入过的），只回个标记，
    /// 别把几十万字符的 base64 搬来搬去。
    private static let pollJS = """
    (function () {
      try {
        var ms = navigator.mediaSession;
        if (!ms || !ms.metadata) return JSON.stringify({ t: '' });
        var m = ms.metadata;
        var a = (m.artwork && m.artwork.length > 0) ? String(m.artwork[m.artwork.length - 1].src) : '';
        if (a.indexOf('data:') === 0) a = 'data:';
        return JSON.stringify({ t: m.title || '', a: a, s: ms.playbackState || '' });
      } catch (e) { return JSON.stringify({ t: '' }); }
    })()
    """

    private func pollOnce() {
        guard let web else { return }
        web.evaluateJavaScript(Self.pollJS) { [weak self] result, _ in
            guard let self, let s = result as? String,
                  let data = s.data(using: .utf8),
                  let j = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return }
            DispatchQueue.main.async { self.absorb(j) }
        }
    }

    private func absorb(_ j: [String: Any]) {
        let title = j["t"] as? String ?? ""
        let src = j["a"] as? String ?? ""
        let state = j["s"] as? String ?? ""
        let d = BridgeDebug.shared
        d.state = state.isEmpty ? "-" : state
        d.title = title.isEmpty ? "-" : title
        lastState = state

        // 换歌了：旧封面作废，等页面上报新地址再取。
        if title != lastTitle {
            lastTitle = title
            artURL = ""
            artData = nil
        }

        guard !title.isEmpty else { return }

        if src == "data:" {
            // 已经是注入过的版本，鎖屏上的封面就是它，没事可做。
            return
        }
        if src.isEmpty { return }
        if src != artURL {
            // 新的一张：取下来。
            artURL = src
            artData = nil
            fetchArt(src)
            d.art = "取图"
        } else if artData != nil {
            // 地址没变但页面上的 metadata 又变回了 http（换歌/拖进度后页面重设了）：
            // 手里有现成的图，直接再注入一遍，不用重新取。
            injectArtwork()
        }
    }

    // ---- 封面：取下来，注回去 ----

    /// 封面要带上页面的登录 cookie 才取得到。
    private func fetchArt(_ url: String) {
        guard let u = URL(string: url) else { return }
        let store = web?.configuration.websiteDataStore ?? WKWebsiteDataStore.default()
        store.httpCookieStore.getAllCookies { [weak self] cookies in
            var request = URLRequest(url: u, timeoutInterval: 8)
            let host = u.host ?? ""
            let header = cookies
                .filter { $0.domain == host || $0.domain == ".\(host)" || host.hasSuffix($0.domain) }
                .map { "\($0.name)=\($0.value)" }
                .joined(separator: "; ")
            if !header.isEmpty {
                request.setValue(header, forHTTPHeaderField: "Cookie")
            }
            URLSession.shared.dataTask(with: request) { data, response, _ in
                guard let data, let mime = response?.mimeType, mime.hasPrefix("image/") else { return }
                DispatchQueue.main.async {
                    guard let self, url == self.artURL else { return }
                    self.artData = data
                    self.artMIME = mime
                    self.injectArtwork()
                }
            }.resume()
        }
    }

    /// 把现成的封面以 data: URL 写回页面的 metadata。页面若已注入过就跳过。
    private func injectArtwork() {
        guard let web, let data = artData else { return }
        let b64 = data.base64EncodedString()
        let mime = artMIME
        let js = """
        (function () {
          try {
            var ms = navigator.mediaSession;
            if (!ms || !ms.metadata || !window.MediaMetadata) return;
            var m = ms.metadata;
            if (m.artwork && m.artwork.length > 0 && String(m.artwork[m.artwork.length - 1].src).indexOf('data:') === 0) return;
            ms.metadata = new window.MediaMetadata({
              title: m.title || '', artist: m.artist || '', album: m.album || '',
              artwork: [{ src: 'data:\(mime);base64,\(b64)', sizes: '600x600', type: '\(mime)' }]
            });
          } catch (e) {}
        })()
        """
        web.evaluateJavaScript(js, completionHandler: nil)
        BridgeDebug.shared.art = "注入"
    }
}
