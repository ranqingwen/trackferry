import AVFAudio
import MediaPlayer
import UIKit
import WebKit

/**
 * 锁屏的补全者。
 *
 * 已知的三件事决定了这里的写法：
 *
 * 1) 页面照样由 WebKit 放音（EQ、进度、自动接歌都在页面里，搬不出来）。所以锁屏的
 *    标题/歌手/上一首下一首交给 WebKit 自己的 mediaSession 走——和 Safari 同一引擎，
 *    原作者的 ±10 秒修复也就直接生效。
 *
 * 2) iOS 16.1 的 WebKit 不替页面取封面图（Safari 同病，锁屏只剩灰块），新系统已修。
 *    绕法有两层：把封面以 data: URL 注回页面 metadata；同时原生也写一份带封面的
 *    Now Playing（每秒重申）。哪条通，锁屏就用哪条。
 *
 * 3) 真正的病根是「后台被系统挂起」：一旦应用被挂起，页面音频停、原生写锁屏也停，
 *    于是既没声也没封面。所以这里的重点是——后台一直活着，并且每秒把锁屏信息重申
 *    一次。能否活着由 WebView 的 allowsBackgroundMediaPlayback 决定（见
 *    WebViewScreen.swift）；万一那个开关在这台机器上根本设不进去，就退到静音保活：
 *    一个音量为 0 的循环音轨把音频会话钉住，系统就不会挂起应用。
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
    private var ticker: Timer?
    private var ticks = 0
    private weak var web: WKWebView?
    private var bound = false
    private var watching = false

    // ---- 后台存活观测（诊断用，确认后删）----
    private var inBackground = false
    private var aliveTicks = 0
    private var stolen = 0
    private var wasPlaying = false
    private var aliveTimer: Timer?

    // ---- 兜底保活：音量为 0 的循环音轨 ----
    private var silent: AVAudioPlayer?

    // ---- 挂载与会话 ----

    func attach(_ web: WKWebView?) {
        self.web = web
        let session = AVAudioSession.sharedInstance()
        // 注意：这里绝不能加 .mixWithOthers。混音会让系统把本应用当成「次要」音频
        // 应用，锁屏播放器就归别人管了——信息写得再全也不显示（上一版就栽在这）。
        // 静音保活的那条音轨和网页音频都在本应用自己的会话里，不需要混音。
        if session.category != .playback {
            try? session.setCategory(.playback, mode: .default, options: [])
        }
        try? session.setActive(true)
        watchLifecycle()
        startPoll()
    }

    /// 切后台那一刻再激活一次，给后台播放上双保险。
    func enteringBackground() {
        try? AVAudioSession.sharedInstance().setActive(true)
        if let silent, !silent.isPlaying { silent.play() }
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
        stopSilent()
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
            stopSilent()
            MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
            try? AVAudioSession.sharedInstance().setActive(false, options: [.notifyOthersOnDeactivation])
            return
        }

        let nowPlaying = (s.playing ?? false) && !(s.waiting ?? false)
        // 在后台被掐掉的那一次：页面从「在放」变成「没放」。
        if inBackground && wasPlaying && !nowPlaying {
            stolen += 1
            BridgeDebug.shared.stolen = stolen
        }
        wasPlaying = nowPlaying

        loaded = true
        playing = nowPlaying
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
        if playing { startSilent() } else { stopSilent() }
    }

    // ---- 原生那份 Now Playing（带封面，每秒重申）----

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
            if self.playing { self.startSilent() }
            self.ticks += 1
            // 每三秒问一次：我们写进去的封面还在不在（被 WebKit 抹掉了就会变成「抹」）。
            if self.ticks % 3 == 0 {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.7) { [weak self] in
                    self?.verifyArt()
                }
            }
        }
        RunLoop.main.add(t, forMode: .common)
        ticker = t
    }

    private func stopTicker() {
        ticker?.invalidate()
        ticker = nil
    }

    /// 写进去之后再看一眼：还在就说明没被谁覆盖，没了就说明锁屏信息被别人抢了。
    private func verifyArt() {
        guard loaded, art != nil else { return }
        let info = MPNowPlayingInfoCenter.default().nowPlayingInfo
        BridgeDebug.shared.lock = (info?[MPMediaItemPropertyArtwork] != nil) ? "有" : "抹"
    }

    // ---- 后台存活观测 ----

    private func watchLifecycle() {
        guard !watching else { return }
        watching = true
        let c = NotificationCenter.default
        c.addObserver(forName: UIApplication.didEnterBackgroundNotification, object: nil, queue: .main) { [weak self] _ in
            guard let self else { return }
            self.inBackground = true
            self.aliveTicks = 0
            self.stolen = 0
            BridgeDebug.shared.stolen = 0
            self.startAliveTimer()
            self.enteringBackground()
        }
        c.addObserver(forName: UIApplication.willEnterForegroundNotification, object: nil, queue: .main) { [weak self] _ in
            guard let self else { return }
            self.inBackground = false
            self.stopAliveTimer()
            if self.aliveTicks > 0 {
                BridgeDebug.shared.bg = "后台活了\(self.aliveTicks)s，被掐\(self.stolen)次"
            }
        }
    }

    /// 后台期间每秒加一。数字还在涨，就说明应用没被挂起——这是这轮的关键证据。
    private func startAliveTimer() {
        aliveTimer?.invalidate()
        let t = Timer(timeInterval: 1.0, repeats: true) { [weak self] _ in
            guard let self else { return }
            self.aliveTicks += 1
            BridgeDebug.shared.alive = self.aliveTicks
        }
        RunLoop.main.add(t, forMode: .common)
        aliveTimer = t
    }

    private func stopAliveTimer() {
        aliveTimer?.invalidate()
        aliveTimer = nil
    }

    // ---- 兜底保活：无声循环音轨 ----

    /// 万一把 WebView 的后台开关在这台机器上设不进去，就靠它把音频会话钉住：
    /// 音量为 0 的一秒静音循环，系统认为应用在放音，就不会挂起它。
    private func startSilent() {
        guard BridgeDebug.shared.pref != "prefs", BridgeDebug.shared.pref != "config" else { return }
        if let silent { if !silent.isPlaying { silent.play() }; return }
        guard let data = Self.silentWav() else { return }
        guard let p = try? AVAudioPlayer(data: data) else { return }
        p.numberOfLoops = -1
        p.volume = 0
        p.prepareToPlay()
        p.play()
        silent = p
        BridgeDebug.shared.pref = "静音保活"
    }

    private func stopSilent() {
        silent?.stop()
        silent = nil
    }

    /// 44 字节头 + 一秒 8kHz 单声道 16bit 的静音。
    private static func silentWav() -> Data? {
        let rate: UInt32 = 8000
        let samples: UInt32 = rate
        let dataBytes = samples * 2
        var d = Data()
        func str(_ s: String) { d.append(contentsOf: Array(s.utf8)) }
        func u32(_ v: UInt32) { var x = v.littleEndian; d.append(Data(bytes: &x, count: 4)) }
        func u16(_ v: UInt16) { var x = v.littleEndian; d.append(Data(bytes: &x, count: 2)) }
        str("RIFF"); u32(36 + dataBytes); str("WAVE")
        str("fmt "); u32(16); u16(1); u16(1); u32(rate); u32(rate * 2); u16(2); u16(16)
        str("data"); u32(dataBytes)
        d.append(Data(count: Int(dataBytes)))
        return d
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

    /// 把封面塞回页面的 mediaSession.metadata（保留页面自己的歌名歌手）。
    /// 优先用 blob: 地址：图在本进程内存里，WebKit 不用联网、也不受 data: 的体积限制，
    /// 旧系统那条「取图失败」的路就绕开了；blob 万一不认，退回 data:。
    private func injectArtwork() {
        guard let web, !artB64.isEmpty else { return }
        let js = """
        (function () {
          try {
            var ms = navigator.mediaSession;
            if (!ms || !ms.metadata || !window.MediaMetadata) return 'no-ms';
            var m = ms.metadata;
            var cur = (m.artwork && m.artwork.length > 0) ? String(m.artwork[m.artwork.length - 1].src) : '';
            if (cur.indexOf('blob:') === 0) return 'already';
            var src = '';
            try {
              var bin = atob('\(artB64)');
              var buf = new Uint8Array(bin.length);
              for (var i = 0; i < bin.length; i++) buf[i] = bin.charCodeAt(i);
              window.__tfArt = URL.createObjectURL(new Blob([buf], { type: '\(artMIME)' }));
              src = window.__tfArt;
            } catch (e) {
              src = 'data:\(artMIME);base64,\(artB64)';
            }
            ms.metadata = new window.MediaMetadata({
              title: m.title || '', artist: m.artist || '', album: m.album || '',
              artwork: [{ src: src, sizes: '300x300', type: '\(artMIME)' }]
            });
            return src.indexOf('blob:') === 0 ? 'blob' : 'data';
          } catch (e) { return 'err'; }
        })()
        """
        web.evaluateJavaScript(js) { result, _ in
            let r = result as? String ?? "?"
            BridgeDebug.shared.art = (r == "blob" || r == "data") ? "已注:\(r)" : "注入:\(r)"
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
        var local = a.indexOf('blob:') === 0 || a.indexOf('data:') === 0;
        return JSON.stringify({ a: local ? 'local' : (a ? 'url' : 'none') });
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
