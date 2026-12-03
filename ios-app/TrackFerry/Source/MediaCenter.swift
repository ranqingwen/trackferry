import AVFAudio
import MediaPlayer
import UIKit
import WebKit

/**
 * 锁屏封面的补全者。
 *
 * 网页在 Safari 里怎么被系统对待，客户端里就让它原样发生：页面自己的
 * navigator.mediaSession 照常工作，WebKit 把标题、歌手、进度和上一首/下一首
 * 搬上锁屏——±10 秒的问题作者在 v1.9.0 已修过（页面不再注册 seekbackward /
 * seekforward，系统就直接给上一首/下一首），前提是别去动页面的 mediaSession。
 * 之前注入脚本把它按成 undefined，作者的修复没机会生效，WebKit 才退回默认的
 * 快进快退；现在完全不碰，锁屏行为与 Safari 一致。
 *
 * 这里只补 Safari 也给不了的那一块——封面：iOS 16.1 的 WebKit 不会把页面
 * mediaSession 的封面画上锁屏（Safari 同病）。由原生层带登录 Cookie 把封面
 * 取回来，单独写进 MPNowPlayingInfoCenter 的 artwork 一项；其余字段一概不碰，
 * 不和 WebKit 抢「整份信息」的写入权，谁也不覆盖谁。WebKit 每次重写整份信息
 * 把封面丢了，就再补回去（一秒内）。
 *
 * 顺带，播放期间由这里保住 AVAudioSession：熄屏、切后台，歌不停——
 * 这是安卓端保活服务在 iOS 上的对应物。
 */
final class MediaCenter {

    static let shared = MediaCenter()

    private weak var web: WKWebView?
    private var pollTimer: Timer?
    private var reapplyTimer: Timer?
    private var art: UIImage?
    private var artURL = ""
    private var lastTitle = ""

    // ---- 从网页到原生 ----

    /// WebView 建好就挂进来，开始轮询页面的 mediaSession（取歌名与封面地址）。
    func attach(_ web: WKWebView?) {
        self.web = web
        startTimers()
    }

    /// 网页经桥推来的状态（与安卓端同一条路）。这里只拿它做两件事：
    /// 放歌了就保住音频会话；队列空了就收摊。锁屏信息本身不归它管。
    func ingest(_ json: String?) {
        guard let json, let data = json.data(using: .utf8),
              let s = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return }
        let title = s["title"] as? String ?? ""
        if !title.isEmpty {
            let playing = (s["playing"] as? Bool ?? false) && !(s["waiting"] as? Bool ?? false)
            if playing { keepAudioSession() }
        } else {
            teardown()
        }
    }

    /// 应用被整个关掉时用：收起一切。
    func reset() {
        teardown()
    }

    private func teardown() {
        art = nil
        artURL = ""
        lastTitle = ""
        MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
        try? AVAudioSession.sharedInstance().setActive(false, options: [.notifyOthersOnDeactivation])
    }

    // ---- 轮询页面的 mediaSession ----

    private func startTimers() {
        if pollTimer == nil {
            let t = Timer(timeInterval: 2.0, repeats: true) { [weak self] _ in self?.pollOnce() }
            RunLoop.main.add(t, forMode: .common)
            pollTimer = t
        }
        if reapplyTimer == nil {
            let t = Timer(timeInterval: 1.0, repeats: true) { [weak self] _ in
                self?.applyArtwork(overwrite: false)
            }
            RunLoop.main.add(t, forMode: .common)
            reapplyTimer = t
        }
    }

    private static let pollJS = """
    (function () {
      try {
        var ms = navigator.mediaSession;
        if (!ms || !ms.metadata) return JSON.stringify({ t: '' });
        var m = ms.metadata;
        var a = (m.artwork && m.artwork.length > 0) ? m.artwork[m.artwork.length - 1].src : '';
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
        let state = j["s"] as? String ?? ""
        let src = j["a"] as? String ?? ""
        let d = BridgeDebug.shared
        d.state = state.isEmpty ? "-" : state
        d.title = title.isEmpty ? "-" : title

        if state == "playing" { keepAudioSession() }

        // 换歌了：旧封面作废，先把锁屏上的旧图撤掉，等新图取回来再上。
        if title != lastTitle {
            lastTitle = title
            art = nil
            artURL = ""
            if !title.isEmpty, let info = MPNowPlayingInfoCenter.default().nowPlayingInfo {
                var fresh = info
                fresh.removeValue(forKey: MPMediaItemPropertyArtwork)
                MPNowPlayingInfoCenter.default().nowPlayingInfo = fresh
            }
        }
        if !src.isEmpty, src != artURL {
            artURL = src
            fetchArt(src)
        }
    }

    // ---- 封面 ----

    /// 只动 artwork 这一项：其余字段原样保留（那是 WebKit 写的，标题进度都靠它）。
    /// overwrite 为 true 时强制替换（刚取到新图）；false 时只补缺（WebKit 重写
    /// 整份信息把封面丢了，就补回去）。
    private func applyArtwork(overwrite: Bool) {
        guard let art else { return }
        let center = MPNowPlayingInfoCenter.default()
        var info = center.nowPlayingInfo ?? [:]
        if !overwrite, info[MPMediaItemPropertyArtwork] != nil { return }
        info[MPMediaItemPropertyArtwork] = MPMediaItemArtwork(boundsSize: art.size) { _ in art }
        center.nowPlayingInfo = info
    }

    /// 封面要带上页面的登录 cookie 才取得到。取不到就不放图，锁屏照样能控制。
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
            URLSession.shared.dataTask(with: request) { data, _, _ in
                guard let data, let image = UIImage(data: data) else { return }
                DispatchQueue.main.async {
                    guard let self, url == self.artURL else { return }
                    self.art = image
                    BridgeDebug.shared.art = "OK"
                    self.applyArtwork(overwrite: true)
                }
            }.resume()
        }
    }

    // ---- 音频会话 ----

    /// 放歌期间拿住会话：熄屏后一首放完，下一首照样取得到。
    /// 暂停了系统自然会睡，不需要这里放手。
    private func keepAudioSession() {
        let session = AVAudioSession.sharedInstance()
        if session.category != .playback {
            try? session.setCategory(.playback, mode: .default)
        }
        try? session.setActive(true)
    }
}
