import AVFoundation
import Intents
import MediaPlayer
import UIKit
import WebKit

/**
 * 声音改由原生放，网页只当遥控器。
 *
 * 为什么走到这一步：WKWebView 里只要网页自己在放媒体，锁屏信息就由 WebKit 写，应用
 * 写进去的会被它整份覆盖；而 iOS 16.1 的 WebKit 又不替网页取封面（Safari 同病），
 * 于是锁屏永远是灰块。这条路在旧系统上堵死，试过 data:/blob: 注入、每秒重申，都被覆盖。
 *
 * 所以这里换个活法——「影子播放器」：
 *
 * - 网页那份音频照常播放，但**静音**（`muted`，iOS 上 volume 改不动，muted 改得动）。
 *   队列、自动接歌、歌词、进度、封面、EQ 判断、断流自愈全留在页面里，一行没改。
 * - 原生 AVPlayer 放**同一路流**（`/api/here/audio?...`，带网页的 Cookie 取），
 *   声音从原生出，锁屏信息就归原生写——封面、歌名、上一首/下一首、进度全部到位，
 *   后台播放也不再依赖 WebKit 那个设不进去的内部开关。
 * - 两边靠轮询对齐：位置差超过 1.2 秒就拉回页面那条时间线（页面是 UI 的真相）。
 * - 锁屏按键（上一首/下一首/播放/暂停/拖进度）经 `__trackferryMedia` 交还页面，
 *   页面自己的 mediaSession 按键在接管成功后被摘掉，避免一个键触发两次。
 * - 原生要是放不出来（Cookie 过期、格式不支持），自动退回网页发声，绝不留个哑巴。
 */
final class MediaCenter: NSObject {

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

    private weak var web: WKWebView?

    // ---- 页面那一份（标题、封面、进度、播放意图）----
    private var state: State?
    private var playing = false
    private var stamp = Date()

    // ---- 原生这一路 ----
    private var player: AVPlayer?
    private var item: AVPlayerItem?
    private var src = ""        // 原生正在放的流地址
    private var loading = ""    // 正在建的那一路
    private var nativeOK = false
    private var gaveUp = false

    private var art: UIImage?
    private var artURL = ""

    // ---- 锁屏歌词 ----
    /// iOS 的锁屏卡片没有歌词区，能写字的地方只有标题、副标题两行。同类应用
    /// （Music Assistant）的做法是：**把正在唱的那一句放进标题**，副标题写「歌名 · 歌手」。
    /// 那就得知道每一句的时间轴，所以这里自己去服务端要一份 LRC，按原生播放位置算当前行——
    /// 不依赖页面的定时器（锁屏后页面的 JS 会被系统掐停，行就不会走了）。
    private var lyricLines: [LyricLine] = []
    private var lyricSrc = ""        // 歌词属于哪一路流，换歌就作废
    private var currentLyric = ""
    private var lyricTask: URLSessionDataTask?

    /// iOS 16 起给「应用内的播放器」用的正规入口。用 `Any?` 存是为了不让
    /// 部署目标（16.0）以上版本判断散落在存储属性上。
    private var npSession: Any?

    /// 是否启用 MPNowPlayingSession。它是苹果给「应用内播放器」的正规入口。
    ///
    /// 包 8 拿它和「只写全局信息中心」做过一次对照（两个包都装在同一台手机上）：
    /// 两种做法在锁屏上表现一致，点歌名都打不开应用——说明卡住的地方不在会话归属，
    /// 而在 WebKit 一直替网页持有媒体会话（见 WebViewScreen 里那个后台媒体开关）。
    /// 所以默认关掉，只保留代码路径，需要时定义 TF_NPS 即可编回会话方案。
    #if TF_NPS
    private static let useNowPlayingSession = true
    #else
    private static let useNowPlayingSession = false
    #endif

    private var poll: Timer?
    private var ticker: Timer?
    private var bound = false
    private var silent: AVAudioPlayer?
    private var lastSeek = Date.distantPast
    private var muteTicks = 0
    private var pageStopped = false   // 页面在后台被系统掐了，原生还在顶着
    /// 刚从后台回来的这几秒内，页面那条时间线是不可信的（它停在锁屏那一刻），
    /// 这时才让页面去追原生。过了这个窗口，两台时间线对不上几乎总是因为用户
    /// 自己拖了进度条或者点了「上一曲」（页面会跳回本曲开头），必须让原生跟过去。
    private var pageCatchUpUntil = Date.distantPast
    /// 这一小段时间里不做时间线对齐。用在「故意把页面拨到别处」的操作上
    /// （比如按上一曲前先把页面拨回 0），免得轮询立刻又把它纠正回来。
    private var suppressAlignUntil = Date.distantPast

    // ---- 后台观测（诊断用）----
    private var inBackground = false
    private var aliveTicks = 0
    private var stolen = 0
    private var wasPlaying = false
    private var aliveTimer: Timer?
    private var watching = false

    // ---- 挂载 ----

    func attach(_ web: WKWebView?) {
        self.web = web
        let session = AVAudioSession.sharedInstance()
        // 现在真的由原生放音，.playback + 活跃会话就是正经音乐应用的做法；
        // 不能加 .mixWithOthers——混音会让系统把本应用当次要音频应用，锁屏就不归它管。
        if session.category != .playback {
            try? session.setCategory(.playback, mode: .default, options: [])
        }
        try? session.setActive(true)
        watchLifecycle()
        startPoll()
    }

    func enteringBackground() {
        try? AVAudioSession.sharedInstance().setActive(true)
        if nativeOK, playing { player?.play() }
        if let silent, !silent.isPlaying { silent.play() }
    }

    func reset() {
        state = nil
        playing = false
        stamp = Date()
        art = nil
        artURL = ""
        lyricTask?.cancel()
        lyricTask = nil
        lyricLines = []
        lyricSrc = ""
        currentLyric = ""
        if #available(iOS 16.0, *), let s = npSession as? MPNowPlayingSession {
            s.nowPlayingInfoCenter.nowPlayingInfo = nil
            s.nowPlayingInfoCenter.playbackState = .stopped
        }
        MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
        MPNowPlayingInfoCenter.default().playbackState = .stopped
        stopNative()
        stopTicker()
        stopSilent()
        try? AVAudioSession.sharedInstance().setActive(false, options: [.notifyOthersOnDeactivation])
    }

    // ---- 网页推来的播放状态 ----

    func ingest(_ json: String?) {
        guard let json, let data = json.data(using: .utf8),
              let s = try? JSONDecoder().decode(State.self, from: data) else {
            BridgeDebug.shared.title = "? 解码失败"
            return
        }

        // 空的 `{}`：队列空了。收起一切，网页回去自己放。
        guard let title = s.title, !title.isEmpty else {
            reset()
            return
        }

        let nowPlaying = (s.playing ?? false) && !(s.waiting ?? false)
        // 后台被系统掐掉的那一次：页面从「在放」变成「没放」，而且不是换歌途中的 waiting。
        let systemStop = inBackground && playing && !nowPlaying
            && !(s.waiting ?? false) && nativeOK && !gaveUp
        if inBackground && wasPlaying && !nowPlaying {
            stolen += 1
            BridgeDebug.shared.stolen = stolen
        }
        wasPlaying = nowPlaying

        let previousTitle = state?.title
        state = s
        if systemStop {
            // 页面被挂起了，但原生这一路还在放：绝不能跟着停，否则又变成「锁屏即暂停」。
            // 页面时间线等回前台再拉起来（见下面的 willEnterForeground）。
            pageStopped = true
            BridgeDebug.shared.native = "原生:放(页被掐)"
        } else {
            playing = nowPlaying
            stamp = Date()
        }

        let d = BridgeDebug.shared
        d.title = title
        d.state = playing ? "playing" : "paused"

        // 换歌：原生这一路重来过（流地址变了，轮询里会换）。封面也跟着换。
        let url = s.cover ?? ""
        if url != artURL {
            artURL = url
            art = nil
            d.art = url.isEmpty ? "无" : "取…"
            if !url.isEmpty { fetchArt(url) }
        } else if previousTitle != title, art == nil, !url.isEmpty {
            fetchArt(url)
        }

        registerCommands()
        publish()
        startTicker()
        if !nativeOK { if playing { startSilent() } else { stopSilent() } }
    }

    // ---- 跟着页面走：每 0.4 秒对一次时间线 ----

    private static let pageJS = """
    (function () {
      try {
        var a = document.querySelector('audio');
        if (!a) return JSON.stringify({ s: '', t: 0, p: true });
        return JSON.stringify({ s: String(a.currentSrc || a.src || ''), t: Number(a.currentTime) || 0, p: !!a.paused });
      } catch (e) { return JSON.stringify({ s: '', t: 0, p: true }); }
    })()
    """

    private func startPoll() {
        guard poll == nil else { return }
        let t = Timer(timeInterval: 0.4, repeats: true) { [weak self] _ in self?.follow() }
        RunLoop.main.add(t, forMode: .common)
        poll = t
    }

    private func follow() {
        guard !gaveUp, let web else { return }
        web.evaluateJavaScript(Self.pageJS) { [weak self] result, _ in
            guard let self, let s = result as? String,
                  let data = s.data(using: .utf8),
                  let j = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let url = j["s"] as? String, !url.isEmpty else { return }
            let at = (j["t"] as? Double) ?? 0
            let paused = (j["p"] as? Bool) ?? true
            DispatchQueue.main.async {
                self.apply(url: url, at: at, pagePlaying: !paused)
            }
        }
    }

    private func apply(url: String, at pageTime: Double, pagePlaying: Bool) {
        if url != src {
            if url != loading { switchTo(url, at: pageTime, play: pagePlaying) }
            return
        }
        guard nativeOK, let p = player else { return }
        // 页面偶尔会重建 audio 元素（换歌、软刷新），静音会跟着丢——定期重申一次。
        muteTicks += 1
        if muteTicks % 5 == 0 { mutePage() }
        // 页面在后台被系统掐住时，它的时间和状态都不可信：这一段完全听原生的。
        guard !pageStopped else {
            if playing, p.rate == 0 { p.play() }
            return
        }
        if pagePlaying, p.rate == 0 { p.play() }
        if !pagePlaying, p.rate != 0 { p.pause() }
        // 漂了才拉：来回微调反而会有咔哒声。后台不动它，免得把前面的时间拉回来。
        //
        // 方向很重要——这里曾经出过一个很显眼的 bug：放 10 秒锁屏，解锁后回到 12 秒。
        // 原因是页面在锁屏后还会走一点点才被系统掐住，时间线停在了 12 秒；回前台后
        // 这段代码只按「差得多就对齐」办事，一律把原生拉到页面那边，于是把已经放到
        // 二十几秒的原生拽回了 12 秒。
        //
        // 但反过来也不能一律让页面追原生：用户按「上一曲」时，页面会跳到本曲开头
        // （前端的规则是超过 4 秒先回开头），那是用户的意图，不能被当成掉队纠正回来。
        // 所以只在「刚从后台回来」的窗口内才让页面追原生，其余时间用户操作优先。
        let now = p.currentTime().seconds
        guard !inBackground, Date() >= suppressAlignUntil,
              now.isFinite, pageTime.isFinite,
              Date().timeIntervalSince(lastSeek) > 1 else { return }

        // 页面比原生靠前：用户拖了进度条、或者页面自己跳了一段 → 原生跟过去。
        if pageTime > now + 1.2 {
            lastSeek = Date()
            seekNative(to: pageTime)
            return
        }
        // 原生比页面靠前：页面在换歌、缓冲里掉队了。
        // 这种情况【绝不能】把原生拽回去——那正是「开头那一秒来回重复」的来源：
        // 页面还停在 0.2 秒，原生已经放到 3 秒，每秒被拽回一次，听起来就是卡带。
        // 只有两种情形才动页面：刚从后台回来的追赶窗口，或者页面自己说在等数据。
        let waiting = state?.waiting ?? false
        if now > pageTime + 1.2, (Date() < pageCatchUpUntil || waiting) {
            lastSeek = Date()
            seekPage(to: now)
        }
    }

    /// 界面上的「上一首」按钮经注入脚本转到这里。和锁屏按键走同一套规则，
    /// 免得「界面上点一次只是回开头、锁屏上点一次却直接切歌」这种两头不一致。
    func forcePrevious() { previous() }

    /// 「上一曲 / 下一曲」：一律交给页面自己去做。
    ///
    /// 界面上点这两个按钮是什么效果，锁屏上点就该是同一个效果——用户要的是这个一致性，
    /// 不是我在原生这边另写一套切歌逻辑。
    ///
    /// 「上一曲」有一个坑：页面（服务端上部署的那版）在位置超过 4 秒时只回到本曲开头，
    /// 那是 Apple Music / Spotify 的手感，而国内播放器都是直接切上一首。页面那个函数在
    /// 模块闭包里改不了，但它的判断依据就是「当前播放位置」——所以把 audio.currentTime
    /// 拨到 0，紧接着在**同一次 JS 调用里**再发 previous，它读到的就是 0，直接切歌。
    ///
    /// 以前是分两次发、中间隔 0.25 秒：锁屏时页面 JS 被系统节流，第二次的 seek 偶尔
    /// 会落到**新歌**上，于是「先响几秒，再猛跳回开头」。原子化之后这条路径没有了。
    private func skip(_ dir: String) {
        guard let web, nativeOK else {
            send(dir)
            return
        }
        suppressAlignUntil = Date().addingTimeInterval(2.0)
        lastSeek = Date()
        // 关键：把位置归零本身也是一次 seek。页面里的 where() 在 audio.seeking 为真时
        // 不读元素时间，而是回退到 s.at——也就是你刚拖到的那个位置。于是「上一曲」又
        // 判成「位置超过 4 秒 → 只回本曲开头」，表现就是：进度条归零，歌不变。
        // （拖动过进度条之后必现，没拖过时偶尔才中。）
        // 所以这里等这一次 seek 真正落定（!a.seeking），再发 previous。
        let js = """
        (function(){
          var a = document.querySelector('audio');
          function fire(){ try{ window.__trackferryMedia && window.__trackferryMedia('\(dir)'); }catch(e){} }
          if (!a) return fire();
          try { a.currentTime = 0; } catch (e) { return fire(); }
          var n = 0;
          (function wait(){
            n++;
            if ((!a.seeking && a.currentTime < 0.6) || n > 25) return fire();
            setTimeout(wait, 20);
          })();
        })()
        """
        web.evaluateJavaScript(js, completionHandler: nil)
    }

    private func previous() { skip("previous") }
    private func next() { skip("next") }

    /// 让页面追上原生：只动页面那一条时间线，原生位置不碰。
    /// 页面在后台被掐住过时，它停在旧位置，回前台要靠这个追上来。
    ///
    /// 页面的 seek 有个前提：`audio.seekable` 非空。它算目标点用的是「最近的已缓冲区间」，
    /// 而换歌的那一小会儿新流还没起来、seekable 是空的，它就找不到落点，弹一句
    /// 「这首歌暂时不能定位」并丢掉这次 seek（用户看到的就是莫名其妙的提示）。
    /// 我们正是换歌后最容易发 seek 的一方，所以先问一句能不能定位，不能就等它，
    /// 而不是丢进页面里挨一句提示。
    private func seekPage(to seconds: Double, attempt: Int = 0) {
        guard seconds.isFinite, seconds >= 0, let web else { return }
        let ms = Int(seconds * 1000)
        let js = """
        (function(){
          var a = document.querySelector('audio');
          if (!a) return 'noelem';
          if (!a.seekable || !a.seekable.length) return 'wait';
          try { window.__trackferryMedia && window.__trackferryMedia('seek', \(ms)); } catch (e) { return 'err'; }
          return 'ok';
        })()
        """
        web.evaluateJavaScript(js) { [weak self] result, _ in
            guard (result as? String) == "wait", attempt < 10 else { return }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) {
                self?.seekPage(to: seconds, attempt: attempt + 1)
            }
        }
    }

    /// 直接让页面那个 audio 元素播起来，绕开页面自己的状态机。
    /// 系统把页面挂起过之后，元素可能停在 paused，而页面的 s.on 还是 true——
    /// 这时候发 'play' 命令会被页面判成「本来就在播」而什么都不做，下一轮轮询
    /// 就会读到 paused 并把原生一起暂停，听起来像「解锁后自己停了」。
    private func resumePageAudio() {
        web?.evaluateJavaScript(
            "(function(){try{var a=document.querySelector('audio');"
            + "if(a&&a.paused){a.play().catch(function(){});}}catch(e){}})()",
            completionHandler: nil)
    }

    private func seekNative(to seconds: Double) {
        guard let p = player, seconds.isFinite, seconds >= 0 else { return }
        p.seek(to: CMTime(seconds: seconds, preferredTimescale: 600),
               toleranceBefore: .zero, toleranceAfter: .zero)
    }

    // ---- 换流：同一路流，带网页的 Cookie ----

    private func switchTo(_ urlString: String, at pageTime: Double, play: Bool) {
        guard let url = URL(string: urlString), url.host != nil else { return }
        loading = urlString
        let store = web?.configuration.websiteDataStore ?? WKWebsiteDataStore.default()
        store.httpCookieStore.getAllCookies { [weak self] cookies in
            guard let self else { return }
            let host = url.host ?? ""
            let mine = cookies.filter { c in
                let d = c.domain
                let bare = d.hasPrefix(".") ? String(d.dropFirst()) : d
                return d == host || bare == host || host.hasSuffix(bare)
            }
            let header = mine.map { "\($0.name)=\($0.value)" }.joined(separator: "; ")
            // 双保险：既塞共享 Cookie（部分系统的 AVFoundation 会读），也直接挂请求头。
            HTTPCookieStorage.shared.setCookies(cookies, for: url, mainDocumentURL: nil)

            var options: [String: Any] = [:]
            if !header.isEmpty {
                options["AVURLAssetHTTPHeaderFieldsKey"] = ["Cookie": header]
            }
            let asset = AVURLAsset(url: url, options: options)
            let newItem = AVPlayerItem(asset: asset)
            // 换歌时最怕「先空几秒」。缓冲目标压到很小，宁可刚起播时偶尔顿一下，
            // 也不要让锁屏上的进度条走了一段还没声音。
            newItem.preferredForwardBufferDuration = 1

            DispatchQueue.main.async {
                guard urlString == self.loading else { return }
                self.install(newItem, src: urlString, at: pageTime, play: play)
            }
        }
    }

    private func install(_ newItem: AVPlayerItem, src urlString: String, at pageTime: Double, play: Bool) {
        player?.pause()
        let p = AVPlayer(playerItem: newItem)
        // 不为了「最少卡顿」等满缓冲：换歌后越快出声越好，这一路是本地/局域网流，
        // 等缓冲反而变成用户听到的「空两秒」。
        p.automaticallyWaitsToMinimizeStalling = false
        player = p
        item = newItem
        src = urlString
        nativeOK = false
        bindSession(p)
        // 先对齐到页面那条时间线，再出声：差个几百毫秒听不出来，但别一开始就错一拍。
        if pageTime > 0.5 { seekNative(to: pageTime) }
        if play {
            try? AVAudioSession.sharedInstance().setActive(true)
            p.playImmediately(atRate: 1)
            donateMediaIntent()
        }
        BridgeDebug.shared.native = "原生:连…"
        loadLyrics(for: urlString)
        watchStart(urlString)
    }

    /// 看它到底有没有真的放出声音。放不出来就退回网页发声，绝不留个哑巴。
    private func watchStart(_ urlString: String) {
        chase(urlString, tries: 0)
    }

    // ---- 锁屏歌词 ----

    /// 从这一路流的地址推出歌词地址。
    ///
    /// 页面取歌词用的是 `/api/library/tracks/{id}/lyrics`（曲库里的歌）和
    /// `/api/online/lyrics?key=`（线上搜来的歌），而流地址里正好带着同样的标识：
    /// `/api/here/audio?track=123` 或 `?online=<key>&title=…`。
    private func lyricsURL(for stream: URL) -> URL? {
        guard let comps = URLComponents(url: stream, resolvingAgainstBaseURL: false) else { return nil }
        let items = comps.queryItems ?? []
        var api = URLComponents()
        api.scheme = comps.scheme
        api.host = comps.host
        api.port = comps.port
        if let key = items.first(where: { $0.name == "online" })?.value, !key.isEmpty {
            api.path = "/api/online/lyrics"
            api.queryItems = [URLQueryItem(name: "key", value: key)]
            return api.url
        }
        if let id = items.first(where: { $0.name == "track" })?.value, !id.isEmpty {
            api.path = "/api/library/tracks/\(id)/lyrics"
            return api.url
        }
        return nil
    }

    /// 换歌时顺手要一份歌词。跟音频走同一套 Cookie，所以权限和播放一致。
    /// 拿不到就算了——锁屏退回「歌名 + 歌手」，不影响任何别的事。
    private func loadLyrics(for stream: String) {
        guard let url = URL(string: stream), let api = lyricsURL(for: url) else { return }
        guard lyricSrc != stream else { return }
        lyricSrc = stream
        lyricLines = []
        currentLyric = ""
        lyricTask?.cancel()

        let finish: (String, Double) -> Void = { [weak self] text, offset in
            let lines = Lyrics.parse(text)
            guard !lines.isEmpty else { return }
            // 接口带回来的 offset_ms 是「歌词比实际早/晚多少毫秒」，
            // 网页那边是拿 `行.at - offset` 去比的，这里把偏移折进时间轴。
            let shift = offset / 1000
            let moved = lines.map { LyricLine(at: $0.at - shift, text: $0.text, end: $0.end.map { $0 - shift }) }
            DispatchQueue.main.async {
                guard let self, self.lyricSrc == stream else { return }
                self.lyricLines = moved
            }
        }

        cookieHeader(for: api) { [weak self] header in
            var req = URLRequest(url: api)
            req.timeoutInterval = 12
            if !header.isEmpty { req.setValue(header, forHTTPHeaderField: "Cookie") }
            let task = URLSession.shared.dataTask(with: req) { data, _, _ in
                guard let data,
                      let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                      let text = obj["lyrics"] as? String else { return }
                let offset = (obj["offset_ms"] as? NSNumber)?.doubleValue ?? 0
                finish(text, offset)
            }
            // 这个回调不在主线程：句柄要回主线程记，换歌时的 cancel 才和它同一个队列。
            DispatchQueue.main.async { [weak self] in self?.lyricTask = task }
            task.resume()
        }
    }

    private func cookieHeader(for url: URL, _ done: @escaping (String) -> Void) {
        let store = web?.configuration.websiteDataStore ?? WKWebsiteDataStore.default()
        store.httpCookieStore.getAllCookies { cookies in
            let host = url.host ?? ""
            let mine = cookies.filter { c in
                let d = c.domain
                let bare = d.hasPrefix(".") ? String(d.dropFirst()) : d
                return d == host || bare == host || host.hasSuffix(bare)
            }
            done(mine.map { "\($0.name)=\($0.value)" }.joined(separator: "; "))
        }
    }

    /// 此刻唱到哪一句。时间取原生播放位置——锁屏之后页面的定时器会被系统掐停，
    /// 只有原生这一路还在走，所以歌词也得跟着它算。
    private func refreshLyric() {
        guard !lyricLines.isEmpty else {
            currentLyric = ""
            return
        }
        currentLyric = Lyrics.line(in: lyricLines, at: elapsedNow) ?? ""
    }

    private func chase(_ urlString: String, tries: Int) {
        guard src == urlString, !nativeOK else { return }
        if let item, item.status == .failed {
            giveUp("失败")
            return
        }
        let t = player?.currentTime().seconds ?? 0
        let running = (player?.timeControlStatus ?? .paused) == .playing
        if running || (t.isFinite && t > 0.2) {
            takeOver()
            return
        }
        if tries >= 20 {   // 8 秒还没出声
            giveUp("无声")
            return
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { [weak self] in
            self?.chase(urlString, tries: tries + 1)
        }
    }

    /// 接管成功：把网页那份音频静音（它的时间线继续走，UI 一切照旧）。
    private func takeOver() {
        nativeOK = true
        stopSilent()
        BridgeDebug.shared.native = "原生:放"
        mutePage()
        detachPageHandlers()
        // 刚换歌这两秒半不对齐时间线。页面那边的音频还在加载，currentTime 会在
        // 0 和 1 秒之间来回跳；轮询追着它 seek，听起来就是「前 1 秒反复播几次」。
        // 等它稳下来再接管对齐。
        suppressAlignUntil = Date().addingTimeInterval(2.5)
        // WebKit 会给网页媒体维护一份共享音频会话，可能带 .mixWithOthers；
        // 而 mixable 的会话永远不会被系统选成「正在播放的应用」，锁屏卡片上的点击
        // 也就不会回到本应用。接管这一刻把会话重新断言成一份干净的 .playback。
        let sess = AVAudioSession.sharedInstance()
        try? sess.setCategory(.playback, mode: .default, options: [])
        try? sess.setActive(true)
        activateSession()
        publish()
    }

    private func giveUp(_ why: String) {
        gaveUp = true
        nativeOK = false
        BridgeDebug.shared.native = "原生:\(why)"
        stopNative()
        unmutePage()
        if playing { startSilent() }
    }

    private func stopNative() {
        player?.pause()
        player = nil
        item = nil
        src = ""
        loading = ""
        nativeOK = false
        // 会话跟着播放器一起放掉，否则系统会认为本应用还在占着锁屏。
        npSession = nil
    }

    private static let muteJS = """
    (function () {
      try {
        var a = document.querySelector('audio');
        if (!a) return 'no';
        a.muted = true;
        return a.muted ? 'ok' : 'no';
      } catch (e) { return 'err'; }
    })()
    """

    private static let unmuteJS = """
    (function () {
      try {
        var a = document.querySelector('audio');
        if (!a) return 'no';
        a.muted = false;
        return 'ok';
      } catch (e) { return 'err'; }
    })()
    """

    /// 摘掉页面自己注册的锁屏按键：现在锁屏归原生，一个键不能触发两次。
    /// 只关按键，不动 metadata/playbackState——页面还要靠它们记状态。
    private static let detachJS = """
    (function () {
      try {
        var ms = navigator.mediaSession;
        if (!ms) return 'no';
        ['play', 'pause', 'nexttrack', 'previoustrack', 'seekto', 'stop', 'seekbackward', 'seekforward']
          .forEach(function (k) { try { ms.setActionHandler(k, null); } catch (e) {} });
        return 'ok';
      } catch (e) { return 'err'; }
    })()
    """

    private func mutePage() {
        web?.evaluateJavaScript(Self.muteJS) { result, _ in
            BridgeDebug.shared.native = (result as? String == "ok") ? "原生:放" : "原生:放(页未静音)"
        }
    }

    private func unmutePage() {
        web?.evaluateJavaScript(Self.unmuteJS, completionHandler: nil)
    }

    private func detachPageHandlers() {
        web?.evaluateJavaScript(Self.detachJS, completionHandler: nil)
    }

    // ---- 原生那份 Now Playing（这次是我们自己的，不用抢）----

    /// 把当前播放器挂到一个 Now Playing 会话上。
    ///
    /// 为什么非用它不可：锁屏卡片上的「点歌名打开应用」是按会话归属派发的。
    /// 只裸写 `MPNowPlayingInfoCenter` 虽然能把卡片画出来，但系统并不认这是
    /// 本应用的播放会话，点击时就找不到该唤起谁。`MPNowPlayingSession` 是苹果
    /// 在 iOS 16 给「应用内播放器」的正规入口，用它之后会话明确归属本应用。
    private func bindSession(_ p: AVPlayer) {
        guard #available(iOS 16.0, *) else { return }
        // 暂不走 MPNowPlayingSession：能正常工作的原生播放器（Music Assistant）只用
        // 全局信息中心 + 局内 AVPlayer，多包一层会话反而可能让系统认不出「该唤起谁」。
        // 这里保留代码路径，出问题时把下面这行删掉即可回到会话方案。
        if !Self.useNowPlayingSession { return }
        if let s = npSession as? MPNowPlayingSession {
            // players 是只读的，换播放器要走 add/remove。
            for old in s.players where old !== p { s.removePlayer(old) }
            if !s.players.contains(where: { $0 === p }) { s.addPlayer(p) }
            return
        }
        let s = MPNowPlayingSession(players: [p])
        // 它默认会拿 AVPlayer 的元数据自动生成信息（没有封面），所以关掉，自己写。
        s.automaticallyPublishesNowPlayingInfo = false
        // 会话自己的命令中心要单独挂一套，否则锁屏按键派发不过来。
        bindCommands(s.remoteCommandCenter)
        npSession = s
    }

    private func activateSession() {
        guard #available(iOS 16.0, *), let s = npSession as? MPNowPlayingSession else {
            BridgeDebug.shared.np = "无"
            return
        }
        s.becomeActiveIfPossible(completion: { ok in
            DispatchQueue.main.async {
                BridgeDebug.shared.np = ok ? "活跃" : "被占"
            }
        })
    }

    private var elapsedNow: Double {
        if nativeOK, let t = player?.currentTime().seconds, t.isFinite, t >= 0 { return t }
        var e = (state?.position ?? 0) / 1000
        if playing { e += Date().timeIntervalSince(stamp) }
        return max(0, e)
    }

    /// 告诉系统「这是一次由本应用发起的媒体播放」。
    ///
    /// 同类项目 Music Assistant 里写得很清楚：Siri / 系统的媒体应用清单，靠的是应用
    /// 成功播放后**捐赠** `INPlayMediaIntent`——「用户是通过这个应用听音乐的」这个信号。
    /// 没有这个信号，锁屏卡片虽然画的是我们的信息（探针 ① 已证明能画），
    /// 但「点歌名打开应用」这一步系统不知道要唤起谁，于是按了没反应。
    /// 捐赠是白送的：失败也只是没生效，不影响播放。
    private var lastDonation = Date.distantPast

    private func donateMediaIntent() {
        guard Date().timeIntervalSince(lastDonation) > 20 else { return }
        lastDonation = Date()
        let intent = INPlayMediaIntent(mediaItems: nil,
                                      mediaContainer: nil,
                                      playShuffled: nil,
                                      playbackRepeatMode: .all,
                                      resumePlayback: true)
        let response = INPlayMediaIntentResponse(code: .success, userActivity: nil)
        INInteraction(intent: intent, response: response).donate { _ in }
    }

    private func publish() {
        guard let s = state else { return }
        var elapsed = elapsedNow
        if let d = s.duration, d > 0 { elapsed = min(elapsed, d / 1000) }

        refreshLyric()
        let title = s.title ?? ""
        let artist = s.artist ?? ""
        // 有歌词就把标题让给正在唱的那一句，歌名和歌手挪到副标题（「歌名 · 歌手」）。
        // 这是 iOS 锁屏能做到的极限：卡片上只有这两行字是应用说了算的。
        var info: [String: Any] = [
            MPMediaItemPropertyTitle: currentLyric.isEmpty ? title : currentLyric,
            MPMediaItemPropertyArtist: currentLyric.isEmpty
                ? artist
                : [title, artist].filter { !$0.isEmpty }.joined(separator: " · "),
            MPMediaItemPropertyAlbumTitle: s.album ?? "",
            MPNowPlayingInfoPropertyElapsedPlaybackTime: elapsed,
            MPNowPlayingInfoPropertyPlaybackRate: playing ? 1.0 : 0.0,
            MPNowPlayingInfoPropertyMediaType: MPNowPlayingInfoMediaType.audio.rawValue,
            MPNowPlayingInfoPropertyIsLiveStream: false,
        ]
        if let d = s.duration, d > 0 { info[MPMediaItemPropertyPlaybackDuration] = d / 1000 }
        if let art {
            info[MPMediaItemPropertyArtwork] = MPMediaItemArtwork(boundsSize: art.size) { _ in art }
        }
        // 有会话就只写会话那一份：两边都写会让系统归属判断摇摆，
        // 「点标题打开应用」反而可能失效。没有会话（iOS 16 以下 / 未绑上）才退回全局。
        //
        // playbackState 必须显式给。iOS 13 以后系统拿它来判断「这个应用到底在不在播」，
        // 不给的话默认是 .stopped——信息写进去了，但 mediaremoted 不认为这是一个
        // 正在播放的应用，锁屏卡片就可能不是它。这也是探针「有声音、锁屏没播放器」
        // 暴露出来的那件事。
        if #available(iOS 16.0, *), let sess = npSession as? MPNowPlayingSession {
            sess.nowPlayingInfoCenter.nowPlayingInfo = info
            sess.nowPlayingInfoCenter.playbackState = playing ? .playing : .paused
        } else {
            let center = MPNowPlayingInfoCenter.default()
            center.nowPlayingInfo = info
            center.playbackState = playing ? .playing : .paused
        }
    }

    private func startTicker() {
        guard ticker == nil else { return }
        var n = 0
        let t = Timer(timeInterval: 1.0, repeats: true) { [weak self] _ in
            guard let self else { return }
            guard self.state != nil else { self.stopTicker(); return }
            let c = MPRemoteCommandCenter.shared()
            c.skipForwardCommand.isEnabled = false
            c.skipBackwardCommand.isEnabled = false
            self.publish()
            if !self.nativeOK && self.playing { self.startSilent() }
            n += 1
            // 每两秒回读一次：封面还在系统里，就说明锁屏信息没被别的东西盖掉。
            if n % 2 == 0 {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { [weak self] in
                    guard let self, self.art != nil else { return }
                    let info: [String: Any]?
                    if #available(iOS 16.0, *), let sess = self.npSession as? MPNowPlayingSession {
                        info = sess.nowPlayingInfoCenter.nowPlayingInfo
                    } else {
                        info = MPNowPlayingInfoCenter.default().nowPlayingInfo
                    }
                    BridgeDebug.shared.lock = (info?[MPMediaItemPropertyArtwork] != nil) ? "有" : "抹"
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

    // ---- 封面 ----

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
            if !header.isEmpty { request.setValue(header, forHTTPHeaderField: "Cookie") }
            URLSession.shared.dataTask(with: request) { data, _, _ in
                guard let data, let image = UIImage(data: data) else {
                    DispatchQueue.main.async { BridgeDebug.shared.art = "取图失败" }
                    return
                }
                // 锁屏上够清楚就行，太大只会拖慢写入。
                let big = Self.downscale(image, to: 600)
                DispatchQueue.main.async {
                    guard let self, url == self.artURL else { return }
                    self.art = big
                    BridgeDebug.shared.art = "OK"
                    self.publish()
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

    // ---- 锁屏按键 → 页面 ----

    private func send(_ cmd: String, _ arg: Int? = nil) {
        guard let web else { return }
        let js = arg.map { "window.__trackferryMedia&&window.__trackferryMedia('\(cmd)',\($0))" }
            ?? "window.__trackferryMedia&&window.__trackferryMedia('\(cmd)')"
        web.evaluateJavaScript(js, completionHandler: nil)
        // 本地立刻跟着动一下，别等页面下一次轮询才反映到锁屏上。
        switch cmd {
        case "play": playing = true
        case "pause", "stop": playing = false
        default: break
        }
        if cmd == "play" { player?.play() }
        if cmd == "pause" || cmd == "stop" { player?.pause() }
        if cmd == "seek", let arg { seekNative(to: Double(arg) / 1000) }
        stamp = Date()
        publish()
    }

    private func registerCommands() {
        guard !bound else { return }
        bound = true
        bindCommands(MPRemoteCommandCenter.shared())
        // 探针里验证过：只有绑按键还不够，必须先跟系统「报到」一次。
        UIApplication.shared.beginReceivingRemoteControlEvents()
    }

    /// 按键挂到命令中心上。共享的那份要挂，会话自己的那份也要挂——
    /// 会话一旦成为系统认定的活跃会话，锁屏按键就只走会话那一份，
    /// 只挂共享那份会全部失灵（上一首/下一首按不动）。
    private func bindCommands(_ c: MPRemoteCommandCenter) {
        c.playCommand.addTarget { _ in self.send("play"); return .success }
        c.pauseCommand.addTarget { _ in self.send("pause"); return .success }
        c.togglePlayPauseCommand.addTarget { _ in
            self.send(self.playing ? "pause" : "play")
            return .success
        }
        c.nextTrackCommand.addTarget { _ in self.next(); return .success }
        c.previousTrackCommand.addTarget { _ in self.previous(); return .success }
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

    // ---- 后台观测与兜底保活 ----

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
            // 后台期间页面被掐过：把它的时间线拉回来，UI 才不会停在暂停态。
            if self.pageStopped {
                self.pageStopped = false
                self.send("play")
            }
            if self.playing, self.nativeOK, self.player?.rate == 0 { self.player?.play() }
            // 回前台这一下是「解锁后退回 12 秒」的另一个关口：锁屏期间原生一直在放，
            // 页面那条时间线停在它被掐住的那一刻。先让页面追上来，再让轮询接管，
            // 否则第一轮 apply 看到页面落后，就会反过来把原生拽回去（以前就是这么错的）。
            if self.nativeOK, self.playing {
                let t = self.player?.currentTime().seconds ?? 0
                if t.isFinite, t > 0 {
                    self.pageCatchUpUntil = Date().addingTimeInterval(3)
                    self.send("play")        // 页面状态机：s.on 若已被置回暂停，拉回来
                    self.resumePageAudio()   // 元素级：绕开状态机，保证它真的在走
                    self.seekPage(to: t)     // 时间线：追上原生，别让轮询把原生拽回去
                    self.lastSeek = Date()
                }
            }
            // WebKit 会给网页媒体维护一份共享音频会话，可能把它改成 mixable；
            // 而 mixable 的会话永远不会被系统选成「正在播放的应用」。每次回前台
            // 重新断言一次：.playback、不带 .mixWithOthers、会话活跃。
            let s = AVAudioSession.sharedInstance()
            try? s.setCategory(.playback, mode: .default, options: [])
            try? s.setActive(true)
        }
    }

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

    /// 只有原生没能接管时才用：一条音量为 0 的循环音轨，把会话钉住。
    private func startSilent() {
        guard !nativeOK else { return }
        if let silent { if !silent.isPlaying { silent.play() }; return }
        guard let data = Self.silentWav(), let p = try? AVAudioPlayer(data: data) else { return }
        p.numberOfLoops = -1
        p.volume = 0
        p.prepareToPlay()
        p.play()
        silent = p
    }

    private func stopSilent() {
        silent?.stop()
        silent = nil
    }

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
}
