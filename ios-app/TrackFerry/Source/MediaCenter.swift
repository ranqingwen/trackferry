import AVFAudio
import MediaPlayer
import UIKit
import WebKit

/**
 * 锁屏、控制中心、耳机线控上的播放控制。
 *
 * iOS 的 WKWebView 对页面里的 `navigator.mediaSession` 支持得看版本、看脸色：
 * iOS 16.1 上锁屏只有标题和进度，封面是一块灰色占位。所以和安卓壳一样，不指望页面
 * 自己的 mediaSession，而是让页面经 `TrackFerryApp.media(json)` 把「在放什么、放没放」
 * 告诉这里，由这里写进系统的 Now Playing；锁屏上的按键再经 `window.__trackferryMedia`
 * 原样交还页面，换歌、暂停仍是页面自己决定。
 *
 * 但 iOS 还有一层安卓没有的麻烦：WebKit 会替网页音频自己注册一套锁屏信息——
 * 不知道歌名就写页面标题，不知道封面就空着，还顺手挂上 ±10 秒快进快退。
 * 而且每当前进、后退、暂停，它都会把整份信息重写成自己的默认版，盖掉我们写进去的。
 * 锁屏信息是「最后写入者胜」，所以这里放一个节拍器：播放期间每一秒把带歌名和封面的
 * 版本再写回去，把快进快退再压掉，让系统的锁屏始终显示我们的那份。
 *
 * 封面由这里带着页面的登录 Cookie 去取，取到就设成 `MPMediaItemArtwork`——
 * 这是「iOS 16.1 锁屏不显示封面」的正解：图是原生给的，系统没有画不出来的道理。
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
    private weak var web: WKWebView?
    private var bound = false
    private var ticker: Timer?

    /// 网页经 `window.TrackFerryApp.media(json)` 推来的状态，从这里进系统。
    /// onState 把「这条里显示的歌名」交出去（诊断面板用），解码失败时以"?"标注。
    func ingest(_ json: String?, web: WKWebView?, onState: @escaping (String) -> Void = { _ in }) {
        guard let json, let data = json.data(using: .utf8),
              let s = try? JSONDecoder().decode(State.self, from: data) else {
            onState("? 解码失败")
            return
        }
        self.web = web

        // 空的 `{}`：队列空了。收起卡片，放开音频会话，像什么都没放过一样。
        guard let title = s.title, !title.isEmpty else {
            onState("(队列空)")
            loaded = false
            playing = false
            last = nil
            art = nil
            artURL = ""
            stamp = nil
            stopTicker()
            MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
            try? AVAudioSession.sharedInstance().setActive(false, options: [.notifyOthersOnDeactivation])
            return
        }
        onState(title)

        loaded = true
        playing = (s.playing ?? false) && !(s.waiting ?? false)
        last = s
        stamp = Date()

        // 放着（含缓冲中）就拿住音频会话：熄屏后一首放完，下一首照样取得到。
        // 暂停了系统自然会睡，不需要这里放手。
        let session = AVAudioSession.sharedInstance()
        if session.category != .playback {
            try? session.setCategory(.playback, mode: .default)
        }
        try? session.setActive(true)

        let url = s.cover ?? ""
        if url != artURL {
            artURL = url
            art = nil
            if !url.isEmpty { fetchArt(url, web: web) }
        }

        registerCommands()
        publish()
        startTicker()
    }

    /// 应用被整个关掉时用：收起一切。
    func reset() {
        loaded = false
        playing = false
        last = nil
        art = nil
        artURL = ""
        stamp = nil
        stopTicker()
        MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
        try? AVAudioSession.sharedInstance().setActive(false, options: [.notifyOthersOnDeactivation])
    }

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

    // ---- 对 WebKit 的反超 ----

    /// 播放期间每秒一次：把我们的信息再写回去，把 WebKit 挂上来的 ±10 秒再压掉。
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

    /// 封面要带上页面的登录 cookie 才取得到。取不到就不放图，锁屏照样能控制。
    private func fetchArt(_ url: String, web: WKWebView?) {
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
                    self.publish()
                }
            }.resume()
        }
    }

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
        // 网页在 Safari 里也是同样的取舍，两边保持一致。WebKit 之后还会偷偷
        // 挂上它自己的，节拍器每秒会再压一遍。
        c.skipForwardCommand.isEnabled = false
        c.skipBackwardCommand.isEnabled = false
    }
}
