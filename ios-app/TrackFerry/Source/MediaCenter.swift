import AVFAudio
import MediaPlayer
import UIKit
import WebKit

/**
 * 锁屏信息的全权负责人。
 *
 * iOS 16.1 的 WebKit 不把页面 mediaSession 的封面画上锁屏（Safari 同病，换 data:
 * URL 也不行），而应用层「只补一项」的写法又会被 WebKit 重申覆盖。所以这里干脆
 * 全面接管：网页经 `window.TrackFerryApp.media(json)`（与安卓端完全同一条桥）把
 * 「在放什么、放没放、放到哪」推给这里，由这里写进系统的 Now Playing——歌名、
 * 歌手、专辑、进度、封面（带登录 Cookie 取的），每秒重申一次，锁屏上始终是我们的
 * 版本。锁屏按键再经 `window.__trackferryMedia` 原样交还页面，换歌、暂停仍是页面
 * 自己决定。顺带把页面标题同步成「歌名 - 歌手」：万一 WebKit 在两次重申之间插进
 * 它自己的版本（回退用页面标题），锁屏短暂显示的也是正确歌名。
 *
 * 音频会话：attach 时（还没放歌）就把 .playback 类别的会话激活一次——此刻没有
 * 任何音频在放，激活不会打断谁；之后 WebKit 的音频借这个活跃会话放，锁屏、
 * 熄屏歌不停。绝不在播放中反复激活：那会打断 WebKit 的音频（表现为放两秒就停）。
 */
final class MediaCenter {

    static let shared = MediaCenter()

    /// 网页推来的那一条状态，字段与安卓端 `Playback.kt` 收到的完全一致。
    private struct State: Decodable {
        var title: String?
        var artist: String?
        var album: String?
        var cover: String?
        var playing: Bool?
        var waiting: Bool?
        var position: Double?   // 毫秒
        var duration: Double?   // 毫秒
    }

    private var loaded = false
    private var playing = false
    private var last: State?
    /// 最近一次网页报进度的时间，用来推算「此刻」应该播到哪了。
    private var stamp: Date?
    private var art: UIImage?
    private var artURL = ""
    private var lastShownTitle = ""
    private weak var web: WKWebView?
    private var bound = false
    private var ticker: Timer?

    // ---- 挂载与会话 ----

    /// WebView 建好就挂进来。趁还没放歌，先把会话激活好。
    func attach(_ web: WKWebView?) {
        self.web = web
        let session = AVAudioSession.sharedInstance()
        if session.category != .playback {
            try? session.setCategory(.playback, mode: .default)
        }
        try? session.setActive(true)
    }

    /// 切后台那一刻再激活一次，给后台播放上双保险（已在放歌时也无害）。
    func enteringBackground() {
        try? AVAudioSession.sharedInstance().setActive(true)
    }

    /// 应用被整个关掉时用：收起一切。
    func reset() {
        loaded = false
        playing = false
        last = nil
        art = nil
        artURL = ""
        lastShownTitle = ""
        stamp = nil
        stopTicker()
        MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
        try? AVAudioSession.sharedInstance().setActive(false, options: [.notifyOthersOnDeactivation])
    }

    // ---- 网页推来的播放状态 ----

    /// 网页经 `window.TrackFerryApp.media(json)` 推来的状态，从这里进系统。
    func ingest(_ json: String?) {
        guard let json, let data = json.data(using: .utf8),
              let s = try? JSONDecoder().decode(State.self, from: data) else {
            BridgeDebug.shared.title = "? 解码失败"
            return
        }

        // 空的 `{}`：队列空了。收起一切，像什么都没放过一样。
        guard let title = s.title, !title.isEmpty else {
            loaded = false
            playing = false
            last = nil
            art = nil
            artURL = ""
            lastShownTitle = ""
            stamp = nil
            stopTicker()
            MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
            try? AVAudioSession.sharedInstance().setActive(false, options: [.notifyOthersOnDeactivation])
            return
        }

        loaded = true
        playing = (s.playing ?? false) && !(s.waiting ?? false)
        last = s
        stamp = Date()

        let d = BridgeDebug.shared
        d.title = title
        d.state = playing ? "playing" : "paused"

        // 页面标题同步成歌名：WebKit 偶尔插进来的回退版本用的就是页面标题，
        // 这样连它的版本都是正确的。
        if title != lastShownTitle {
            lastShownTitle = title
            let artist = s.artist ?? ""
            let full = artist.isEmpty ? title : "\(title) - \(artist)"
            let escaped = full.replacingOccurrences(of: "\\", with: "\\\\")
                .replacingOccurrences(of: "'", with: "\\'")
            web?.evaluateJavaScript("document.title = '\(escaped)'", completionHandler: nil)
        }

        let url = s.cover ?? ""
        if url != artURL {
            artURL = url
            art = nil
            if !url.isEmpty { fetchArt(url) }
        }

        registerCommands()
        publish()
        startTicker()
    }

    // ---- 写锁屏 ----

    /// 写进系统的 Now Playing。进度用「网页最后一次报的位置 + 这之后的时长」推算，
    /// 锁屏上的时间条由系统按速率自己走，两次写入之间不会停在那里。
    private func publish() {
        guard loaded, let s = last else { return }
        var elapsed = (s.position ?? 0) / 1000
        if playing, let stamp {
            elapsed += Date().timeIntervalSince(stamp)
        }
        if let d = s.duration, d > 0 {
            elapsed = min(max(0, elapsed), d / 1000)
        }
        var info: [String: Any] = [
            MPMediaItemPropertyTitle: s.title ?? "",
            MPMediaItemPropertyArtist: s.artist ?? "",
            MPMediaItemPropertyAlbumTitle: s.album ?? "",
            MPNowPlayingInfoPropertyElapsedPlaybackTime: elapsed,
            MPNowPlayingInfoPropertyPlaybackRate: playing ? 1.0 : 0.0,
        ]
        if let d = s.duration, d > 0 {
            info[MPMediaItemPropertyPlaybackDuration] = d / 1000
        }
        if let art {
            info[MPMediaItemPropertyArtwork] = MPMediaItemArtwork(boundsSize: art.size) { _ in art }
        }
        MPNowPlayingInfoCenter.default().nowPlayingInfo = info
    }

    /// 每秒重申一次：把我们的版本保持为「最后写入者」，WebKit 插进来的版本
    /// 一秒内就被覆盖回去。
    private func startTicker() {
        guard ticker == nil else { return }
        let t = Timer(timeInterval: 1.0, repeats: true) { [weak self] _ in
            guard let self else { return }
            guard self.loaded else { self.stopTicker(); return }
            let c = MPRemoteCommandCenter.shared()
            c.skipForwardCommand.isEnabled = false
            c.skipBackwardCommand.isEnabled = false
            self.publish()
        }
        RunLoop.main.add(t, forMode: .common)
        ticker = t
    }

    private func stopTicker() {
        ticker?.invalidate()
        ticker = nil
    }

    // ---- 封面 ----

    /// 封面要带上页面的登录 cookie 才取得到。取到立即重写一次锁屏。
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
                    self.publish()
                }
            }.resume()
        }
    }

    // ---- 锁屏按键 → 页面 ----

    /// 把锁屏上按下的键交给页面。换歌、暂停仍是页面自己决定。
    private func send(_ cmd: String, _ arg: Int? = nil) {
        guard let web else { return }
        let js = arg.map { "window.__trackferryMedia&&window.__trackferryMedia('\(cmd)',\($0))" }
            ?? "window.__trackferryMedia&&window.__trackferryMedia('\(cmd)')"
        web.evaluateJavaScript(js, completionHandler: nil)
    }

    private func registerCommands() {
        guard !bound else { return }
        bound = true
        let c = MPRemoteCommandCenter.shared()
        c.playCommand.addTarget { _ in self.send("play"); return .success }
        c.pauseCommand.addTarget { _ in self.send("pause"); return .success }
        c.togglePlayPauseCommand.addTarget { _ in
            self.send(self.playing ? "pause" : "play")
            return .success
        }
        c.nextTrackCommand.addTarget { _ in self.send("next"); return .success }
        c.previousTrackCommand.addTarget { _ in self.send("previous"); return .success }
        c.stopCommand.addTarget { _ in self.send("stop"); return .success }
        c.changePlaybackPositionCommand.addTarget { event in
            if let e = event as? MPChangePlaybackPositionCommandEvent {
                self.send("seek", Int(e.positionTime * 1000))
            }
            return .success
        }
        // 不注册 ±10 秒快进快退：iOS 会拿它们顶掉锁屏上的上一首/下一首，
        // 网页在 Safari 里也是同样的取舍，两边保持一致。
        c.skipForwardCommand.isEnabled = false
        c.skipBackwardCommand.isEnabled = false
    }
}
