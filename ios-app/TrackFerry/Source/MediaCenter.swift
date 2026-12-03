import AVFAudio
import MediaPlayer
import UIKit
import WebKit

/**
 * 锁屏的补全者。
 *
 * 两个已知事实决定了这里的写法：
 *
 * 1) WKWebView 一旦自己在放媒体，就会接管并覆盖应用写进 MPNowPlayingInfoCenter
 *    的一切（社区公认，连锁屏标题都只认页面的 document.title）。所以「原生写
 *    封面」在 WKWebView 里注定被抹掉——封面只能由页面交上去。
 *
 * 2) iOS 16.1 的 WebKit 不会替页面去取封面图（Safari 同病，锁屏只剩灰块），
 *    新系统已修。绕法是：原生带着登录 Cookie 把封面取下来，缩到 300px 的 JPEG，
 *    转成 data: URL 写回页面的 mediaSession.metadata——图是现成的，WebKit 不用
 *    再联网取，旧系统取图失败的那一环也就绕开了。页面之后若因换歌/拖进度重设了
 *    metadata（变回 http 地址），轮询会在几秒内再注入一次。
 *
 * 标题与歌手由页面自身如实上报，WebKit 会搬上锁屏；这里再把 document.title 同步
 * 成「歌名 - 歌手」，让 WebKit 那份回退信息也不会显示成 TrackFerry。
 *
 * 原生仍写一份完整的 Now Playing（歌名/歌手/封面/进度）作兜底：新系统上若 WebKit
 * 让位，它会生效；旧系统上被覆盖也无害。锁屏按键同样注册在原生，经
 * `window.__trackferryMedia` 交还页面，换歌暂停仍是页面自己决定。
 *
 * 音频会话：attach 时（还没放歌）就把 .playback 类别设好并激活一次——此刻没有
 * 音频在放，不会打断谁。后台播放的根子则在 WebView 的 allowsBackgroundMediaPlayback
 * 上（见 WebViewScreen.swift）：不放它，锁屏就会暂停。
 */
final class MediaCenter {

    static let shared = MediaCenter()

    /// 网页经桥推来的那一条状态，字段与安卓端 `Playback.kt` 收到的完全一致。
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
    private var stamp: Date?
    private var art: UIImage?
    private var artB64 = ""
    private let artMIME = "image/jpeg"
    private var artURL = ""
    private var lastShownTitle = ""
    private var pollTimer: Timer?
    private weak var web: WKWebView?
    private var bound = false
    private var ticker: Timer?

    // ---- 挂载与会话 ----

    func attach(_ web: WKWebView?) {
        self.web = web
        let session = AVAudioSession.sharedInstance()
        if session.category != .playback {
            try? session.setCategory(.playback, mode: .default)
        }
        try? session.setActive(true)
        startPoll()
    }

    /// 切后台那一刻再激活一次，给后台播放上双保险。
    func enteringBackground() {
        try? AVAudioSession.sharedInstance().setActive(true)
    }

    func reset() {
        loaded = false
        playing = false
        last = nil
        art = nil
        artB64 = ""
        artURL = ""
        lastShownTitle = ""
        stamp = nil
        stopTicker()
        MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
        try? AVAudioSession.sharedInstance().setActive(false, options: [.notifyOthersOnDeactivation])
    }

    // ---- 网页推来的播放状态 ----

    /// 网页经 `window.TrackFerryApp.media(json)` 推来的状态。
    func ingest(_ json: String?) {
        guard let json, let data = json.data(using: .utf8),
              let s = try? JSONDecoder().decode(State.self, from: data) else {
            BridgeDebug.shared.title = "? 解码失败"
            return
        }

        // 空的 `{}`：队列空了。收起一切。
        guard let title = s.title, !title.isEmpty else {
            loaded = false
            playing = false
            last = nil
            art = nil
            artB64 = ""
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

        // 页面标题同步成歌名：WebKit 的回退信息用的就是页面标题。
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
            artB64 = ""
            if !url.isEmpty { fetchArt(url) }
        }

        registerCommands()
        publish()
        startTicker()
    }

    // ---- 原生兜底的那份 Now Playing ----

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
            MPNowPlayingInfoPropertyMediaType: MPNowPlayingInfoMediaType.audio.rawValue,
            MPNowPlayingInfoPropertyIsLiveStream: false,
        ]
        if let d = s.duration, d > 0 {
            info[MPMediaItemPropertyPlaybackDuration] = d / 1000
        }
        if let art {
            info[MPMediaItemPropertyArtwork] = MPMediaItemArtwork(boundsSize: art.size) { _ in art }
        }
        MPNowPlayingInfoCenter.default().nowPlayingInfo = info
    }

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

    // ---- 封面：取下来 → 缩到 300px → 注回页面 ----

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
                // 300px 的 JPEG：锁屏上够清楚，base64 只有几十 KB，旧系统也不会嫌大。
                let small = Self.downscale(image, to: 300)
                guard let jpeg = small.jpegData(compressionQuality: 0.72) else { return }
                DispatchQueue.main.async {
                    guard let self, url == self.artURL else { return }
                    self.art = small
                    self.artB64 = jpeg.base64EncodedString()
                    BridgeDebug.shared.art = "取到"
                    self.publish()
                    self.injectArtwork()
                }
            }.resume()
        }
    }

    private static func downscale(_ image: UIImage, to side: CGFloat) -> UIImage {
        let w = image.size.width, h = image.size.height
        guard w > 0, h > 0 else { return image }
        let scale = min(1, side / max(w, h))
        let size = CGSize(width: (w * scale).rounded(), height: (h * scale).rounded())
        let format = UIGraphicsImageRendererFormat.default()
        format.scale = 1
        return UIGraphicsImageRenderer(size: size, format: format).image { _ in
            image.draw(in: CGRect(origin: .zero, size: size))
        }
    }

    /// 把封面以 data: URL 写回页面的 mediaSession.metadata（保留页面自己的歌名歌手）。
    private func injectArtwork() {
        guard let web, !artB64.isEmpty else { return }
        let js = """
        (function () {
          try {
            var ms = navigator.mediaSession;
            if (!ms || !ms.metadata || !window.MediaMetadata) return 'no-ms';
            var m = ms.metadata;
            if (m.artwork && m.artwork.length > 0 && String(m.artwork[m.artwork.length - 1].src).indexOf('data:') === 0) return 'already';
            ms.metadata = new window.MediaMetadata({
              title: m.title || '', artist: m.artist || '', album: m.album || '',
              artwork: [{ src: 'data:\(artMIME);base64,\(artB64)', sizes: '300x300', type: '\(artMIME)' }]
            });
            return 'ok';
          } catch (e) { return 'err'; }
        })()
        """
        web.evaluateJavaScript(js) { result, _ in
            let r = result as? String ?? "?"
            BridgeDebug.shared.art = (r == "ok") ? "已注入" : "注入:\(r)"
        }
    }

    // ---- 轮询：确认页面的 metadata 还带着 data: 封面，被回写就再注入 ----

    private func startPoll() {
        guard pollTimer == nil else { return }
        let t = Timer(timeInterval: 3.0, repeats: true) { [weak self] _ in self?.checkArt() }
        RunLoop.main.add(t, forMode: .common)
        pollTimer = t
    }

    private static let artStateJS = """
    (function () {
      try {
        var ms = navigator.mediaSession;
        if (!ms || !ms.metadata) return JSON.stringify({ a: 'no-ms' });
        var m = ms.metadata;
        var a = (m.artwork && m.artwork.length > 0) ? String(m.artwork[m.artwork.length - 1].src) : '';
        return JSON.stringify({ a: a.indexOf('data:') === 0 ? 'data' : (a ? 'url' : 'none') });
      } catch (e) { return JSON.stringify({ a: 'err' }); }
    })()
    """

    private func checkArt() {
        guard let web, !artB64.isEmpty else { return }
        web.evaluateJavaScript(Self.artStateJS) { [weak self] result, _ in
            guard let self, let s = result as? String,
                  let data = s.data(using: .utf8),
                  let j = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let a = j["a"] as? String else { return }
            DispatchQueue.main.async {
                if a == "url" || a == "none" {
                    // 页面重新设过 metadata，把图再放回去。
                    self.injectArtwork()
                }
            }
        }
    }

    // ---- 锁屏按键 → 页面 ----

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
        c.skipForwardCommand.isEnabled = false
        c.skipBackwardCommand.isEnabled = false
    }
}
