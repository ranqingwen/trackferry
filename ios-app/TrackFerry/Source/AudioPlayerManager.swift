import AVFoundation
import Combine
import MediaPlayer
import Network
import UIKit

/// 播放器总管：AVPlayer + 锁屏/灵动岛/耳机线控 + 歌词行跟随。
///
/// 专门补 PWA 在 iOS 上补不上的那几件事：
/// 1. **后台持续播放** —— `AVAudioSession(.playback, policy: .longFormAudio)`，
///    熄屏、切后台歌不停（PWA 在 Safari 里会被策略掐掉）；
/// 2. **锁屏封面与进度** —— `MPNowPlayingInfoCenter`；iOS 16.1 的 WebKit 锁屏封面是灰块，
///    这里用原生层带着鉴权头去取，任何系统版本都显示；
/// 3. **耳机 / 灵动岛切歌与暂停** —— `MPRemoteCommandCenter`；
/// 4. **音频中断恢复** —— 来电、闹钟、切到别的 App 之后自己接回去。
///
/// 用法：
/// ```swift
/// AudioPlayerManager.shared.play(song, queue: songs)   // 播一首，队列跟着给
/// AudioPlayerManager.shared.togglePlayPause()
/// ```
///
/// 约定：**所有 `@Published` 状态只在主线程写**。播放器自己的观察全部
/// `receive(on: DispatchQueue.main)`，定时观察器也挂在 `.main` 队列上，
/// 异步任务（封面、歌词）回来时用 `MainActor.run` 落到主线程。
///
/// Info.plist 里要声明 `UIBackgroundModes: [audio]`，否则后台起不来。
/// 播放模式。名字和服务端播放会话的 `mode` 一致（`order` / `loop` / `shuffle` / `one`）。
enum RepeatMode: String, CaseIterable, Identifiable {
    case order
    case loop
    case shuffle
    case one

    var id: String { rawValue }

    var title: String {
        switch self {
        case .order: return "顺序播放"
        case .loop: return "列表循环"
        case .shuffle: return "随机播放"
        case .one: return "单曲循环"
        }
    }

    var icon: String {
        switch self {
        case .order: return "arrow.right.to.line"
        case .loop: return "repeat"
        case .shuffle: return "shuffle"
        case .one: return "repeat.1"
        }
    }

    /// 下一个模式：顺序 → 列表循环 → 随机 → 单曲循环 → 顺序。
    var next: RepeatMode {
        switch self {
        case .order: return .loop
        case .loop: return .shuffle
        case .shuffle: return .one
        case .one: return .order
        }
    }
}

/// 队列里的一首：曲库里的歌，或者线上音源。
enum PlayItem {
    case library(Song)
    case online(OnlineCandidate)
}

final class AudioPlayerManager: ObservableObject {

    static let shared = AudioPlayerManager()

    // MARK: 对外状态

    @Published private(set) var current: Song?
    @Published private(set) var isPlaying = false
    /// 正在缓冲：转圈的时候用。
    @Published private(set) var isBuffering = false
    /// 当前播放位置，秒。
    @Published private(set) var position: Double = 0
    /// 这首歌多长，秒。还没读到时长之前是 0。
    @Published private(set) var duration: Double = 0
    @Published private(set) var queue: [Song] = []
    @Published private(set) var lyrics: [LyricLine] = []
    /// 当前唱到第几行；没歌词或还没到第一句时是 nil。
    @Published private(set) var currentLineIndex: Int?
    /// 出错时给用户看的一句话；播下一首成功后清掉。
    @Published private(set) var error: String?
    /// 音质档位，默认原文件。改了之后要重新 `play` 才会生效。
    @Published var quality: StreamQuality = .original

    /// 5.8 网络形态：出门（蜂窝/热点）就是 true，按「出门音质」拉流。
    @Published private(set) var networkAway = false

    /// 这一首已经完整播过的遍数（5.5 循环次数用），换歌归零。
    private var loopsDone = 0

    /// 已经预载过的下一首 ref（5.1 预加载去重）。
    private var prefetchedRef: String?

    /// 播放模式。改了立刻生效，下次自动接歌按新模式走。
    @Published var repeatMode: RepeatMode {
        didSet { UserDefaults.standard.set(repeatMode.rawValue, forKey: Self.repeatKey) }
    }

    /// 当前这首如果是线上音源，这里是它的 key（`online:<key>` 里的 key）。
    @Published private(set) var currentOnlineKey: String?

    private static let repeatKey = "tf.repeatMode"

    /// 线上歌在队列里用的假 id → 真实 key。播放、歌词都靠它认。
    private var onlineKeys: [Int64: String] = [:]

    // MARK: 内部

    private let player = AVPlayer()
    private let api = APIClient.shared

    private var timeObserver: Any?
    /// 跟当前 `AVPlayerItem` 绑定的观察，换歌时整体取消。
    private var itemCancellables = Set<AnyCancellable>()
    /// 跟播放器本身绑定的观察（timeControlStatus）。
    private var playerCancellables = Set<AnyCancellable>()
    /// 全局通知（中断、路由变化）。
    private var notificationCancellables = Set<AnyCancellable>()

    private var remoteCommandsInstalled = false
    private var remoteTargets: [Any] = []

    private var artworkTask: Task<Void, Never>?
    private var lyricsTask: Task<Void, Never>?
    private var artwork: MPMediaItemArtwork?

    /// 中断（来电等）之前是不是在放 —— 决定中断结束后要不要自己接回去。
    private var wasPlayingBeforeInterruption = false
    /// 锁屏信息上一次写进去的位置；状态变了要强制重写，位置只挪了一点就不写。
    private var lastReportedPosition: Double = -1

    private init() {
        // 批次 28：默认全部循环（PWA 的默认就是 loop，启动/停止后接着放不会到队尾就停）。
        repeatMode = RepeatMode(rawValue: UserDefaults.standard.string(forKey: Self.repeatKey) ?? "") ?? .loop
        observePlayer()
        watchNetwork()
        observeSessionNotifications()
        addTimeObserver()
        installRemoteCommands()
    }

    // MARK: - 播放控制

    /// 播一首歌。给了 `queue` 就把它当播放队列，播完自动接下一首。
    func play(_ song: Song, queue: [Song]? = nil) {
        if let queue {
            self.queue = queue
        } else if !self.queue.contains(where: { $0.id == song.id }) {
            self.queue = [song]
        }
        start(song)
    }

    /// 播一条线上音源。队列里放的是按 key 造出来的 `Song`，真实身份记在 `onlineKeys` 里。
    func play(online candidate: OnlineCandidate, queue: [OnlineCandidate]? = nil) {
        let list = (queue?.isEmpty == false) ? queue! : [candidate]
        play(list.map { PlayItem.online($0) })
    }

    /// 播一串混合来源的条目（榜单就是这种：曲库的和线上的混在一起）。
    func play(_ items: [PlayItem], startAt index: Int = 0) {
        let songs: [Song] = items.compactMap { item in
            switch item {
            case .library(let song):
                return song
            case .online(let candidate):
                guard let key = candidate.key else { return nil }
                let id = Self.stableID(for: key)
                onlineKeys[id] = key
                return Song(online: candidate, id: id)
            }
        }
        guard !songs.isEmpty else {
            error = "这里没有能播的歌"
            return
        }
        queue = songs
        start(songs[min(max(index, 0), songs.count - 1)])
    }

    /// 插到当前这首的后面，下一首就放它。
    func enqueueNext(_ item: PlayItem) {
        let song: Song
        switch item {
        case .library(let value):
            song = value
        case .online(let candidate):
            guard let key = candidate.key else { return }
            let id = Self.stableID(for: key)
            onlineKeys[id] = key
            song = Song(online: candidate, id: id)
        }
        guard let index = currentIndex else {
            play(song)
            return
        }
        var list = queue
        list.removeAll { $0.id == song.id }
        list.insert(song, at: min(index + 1, list.count))
        queue = list
        updateRemoteCommandAvailability()
    }

    /// 把一批歌追加到队尾（不改变正在放的这首）。队列里已有的会去重。
    func appendToQueue(_ items: [PlayItem]) {
        var songs: [Song] = []
        for item in items {
            switch item {
            case .library(let value):
                songs.append(value)
            case .online(let candidate):
                guard let key = candidate.key else { continue }
                let id = Self.stableID(for: key)
                onlineKeys[id] = key
                songs.append(Song(online: candidate, id: id))
            }
        }
        let existing = Set(queue.map(\.id))
        queue.append(contentsOf: songs.filter { !existing.contains($0.id) })
        updateRemoteCommandAvailability()
    }

    /// 按 key 算一个稳定的负数 id，只用来在队列里认出这一首。
    private static func stableID(for key: String) -> Int64 {
        var hash: UInt64 = 5381
        for byte in key.utf8 { hash = hash &* 33 &+ UInt64(byte) }
        return -Int64(hash % 9_000_000_000_000) - 1
    }

    /// 队列里这一首对应的线上 key；曲库歌是 nil。接力到音箱或电视时要用。
    func onlineKey(for song: Song) -> String? { onlineKeys[song.id] }

    // MARK: 队列编辑（队列面板：调整顺序 / 移除 / 仅保留当前曲目）

    /// 整队替换。正在放的歌还在新队里就保持现状；不在了也不动 current（由调用方决定去留）。
    func replaceQueue(_ songs: [Song]) {
        queue = songs
        updateRemoteCommandAvailability()
    }

    /// 从队列里移除一首。移的是正在放的就顺延到下一首，队空了就停。
    func removeFromQueue(_ song: Song) {
        guard let index = queue.firstIndex(where: { $0.id == song.id }) else { return }
        let wasCurrent = song.id == current?.id
        var list = queue
        list.remove(at: index)
        if wasCurrent {
            guard !list.isEmpty else { stop(); return }
            queue = list
            start(list[min(index, list.count - 1)])
        } else {
            queue = list
        }
        updateRemoteCommandAvailability()
    }

    /// 队列内移动（拖动排序用，直接接 List 的 onMove 参数）。
    func moveInQueue(_ source: IndexSet, to target: Int) {
        guard let from = source.first, queue.indices.contains(from) else { return }
        var list = queue
        let song = list.remove(at: from)
        list.insert(song, at: min(max(target, 0), list.count))
        queue = list
        updateRemoteCommandAvailability()
    }

    /// 把当前队列和进度整成一次接力请求。
    ///
    /// 没有在放的歌就返回 nil —— 没东西可接力。
    func handoffRequest(to target: OutputDevice) -> HandoffRequest? {
        guard let index = currentIndex, queue.indices.contains(index) else { return nil }
        let items = queue.map { song -> TVRef in
            if let key = onlineKeys[song.id] {
                return TVRef(id: nil, online: key, title: song.title, artist: song.artist)
            }
            return TVRef(id: song.id, online: nil, title: song.title, artist: song.artist)
        }
        return HandoffRequest(
            targetType: target.isSpeaker ? "speaker" : "tv",
            targetId: target.id,
            waitForConfirmation: true,
            items: items,
            index: index,
            positionMs: Int64(max(0, position) * 1000),
            drift: nil,
            mode: repeatMode.rawValue,
            list: nil,
            playlistId: nil,
            sessionMs: nil
        )
    }

    /// 真正起播：拼地址、换 item、刷锁屏、拉封面和歌词。
    private func start(_ song: Song) {
        let onlineKey = onlineKeys[song.id]
        let ref = onlineKey.map { APIClient.ref(online: $0) } ?? APIClient.ref(for: song)

        // 5.5 换歌时循环计数归零；5.2/5.8 按在家/出门取音质。
        loopsDone = 0
        quality = effectiveQuality()

        activateSession()

        // 离线优先：本地有下载好的音频就直接播本地文件（4.2）。
        if let localURL = OfflineManager.shared.fileURL(for: ref) {
            let item = AVPlayerItem(asset: AVURLAsset(url: localURL))
            observe(item)
            player.replaceCurrentItem(with: item)

            current = song
            currentOnlineKey = onlineKey
            position = 0
            duration = 0
            lastReportedPosition = -1
            lyrics = []
            currentLineIndex = nil
            error = nil

            player.play()
            refreshNowPlaying(force: true)
            updateRemoteCommandAvailability()
            loadArtwork(for: song)
            return
        }

        guard let url = try? api.streamURL(ref: ref, quality: quality) else {
            error = "拼不出播放地址"
            return
        }

        // ⚠ 关键：播放流要 Bearer 令牌，而 AVPlayer 不会自己带请求头。
        // 不包这一层，服务端一律 401。
        let asset = AVURLAsset(
            url: url,
            options: ["AVURLAssetHTTPHeaderFieldsKey": api.authHeaders]
        )
        let item = AVPlayerItem(asset: asset)

        observe(item)
        player.replaceCurrentItem(with: item)

        current = song
        currentOnlineKey = onlineKey
        position = 0
        duration = 0
        lastReportedPosition = -1
        lyrics = []
        currentLineIndex = nil
        error = nil

        player.play()
        refreshNowPlaying(force: true)
        updateRemoteCommandAvailability()
        loadArtwork(for: song)
        loadLyrics(for: song)
    }

    func pause() {
        player.pause()
        refreshNowPlaying(force: true)
    }

    func resume() {
        guard player.currentItem != nil else { return }
        activateSession()
        player.play()
        refreshNowPlaying(force: true)
    }

    func togglePlayPause() {
        isPlaying ? pause() : resume()
    }

    /// 跳到某个位置，秒。
    func seek(to seconds: Double) {
        guard player.currentItem != nil else { return }
        let target = max(0, min(seconds, duration > 0 ? duration : seconds))
        player.seek(to: CMTime(seconds: target, preferredTimescale: 600)) { [weak self] _ in
            // completion 不在主线程上。
            DispatchQueue.main.async {
                guard let self else { return }
                self.position = target
                self.updateCurrentLine()
                self.refreshNowPlaying(force: true)
            }
        }
    }

    /// 停止并清空：锁屏、灵动岛、远端命令全部收掉，音频会话也放掉，不白占。
    func stop() {
        player.pause()
        player.replaceCurrentItem(with: nil)
        itemCancellables.removeAll()
        artworkTask?.cancel()
        lyricsTask?.cancel()
        artwork = nil

        current = nil
        currentOnlineKey = nil
        isPlaying = false
        isBuffering = false
        position = 0
        duration = 0
        lyrics = []
        currentLineIndex = nil
        lastReportedPosition = -1
        // 批次 28：停止播放就把播放列表一起清空（PWA 停止后列表是空的，不再留着旧队列）。
        queue = []
        onlineKeys.removeAll()
        prefetchedRef = nil

        MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
        if #available(iOS 16.1, *) {
            LiveActivityController.shared.end()
        }
        WidgetBridge.clear()
        updateRemoteCommandAvailability()
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }

    // MARK: - 队列

    /// 队列里当前这首歌的下标。
    var currentIndex: Int? {
        guard let current else { return nil }
        return queue.firstIndex { $0.id == current.id }
    }

    var hasNext: Bool {
        guard let index = currentIndex else { return false }
        if repeatMode == .loop || repeatMode == .shuffle { return queue.count > 1 }
        return index + 1 < queue.count
    }

    var hasPrevious: Bool {
        guard let index = currentIndex else { return false }
        return index > 0
    }

    /// 「下一首」键和用户点按钮：单曲循环时也照常换歌。
    func next() {
        guard let index = currentIndex else { return }
        if repeatMode == .shuffle, queue.count > 1 {
            // 5.4 排除随机：被标记的歌不参与抽选。
            let excluded = ClientPlayPrefs.shared.excludedRandom
            let pool = queue.enumerated().filter { $0.offset != index && !excluded.contains($0.element.id) }
            if let pick = pool.randomElement() {
                play(pick.element)
            } else {
                play(queue[index])
            }
            return
        }
        guard index + 1 < queue.count else {
            if repeatMode == .loop, !queue.isEmpty {
                play(queue[0])
                return
            }
            // 队尾了：停在末尾，位置归零，等用户再点。
            player.pause()
            seek(to: 0)
            return
        }
        play(queue[index + 1])
    }

    /// 一首放完自动接：单曲循环就从头再放这一首，其余按「下一首」的规矩走。
    private func advanceAtEnd() {
        let prefs = ClientPlayPrefs.shared

        // 5.6 播完这首暂停。
        if prefs.pauseAtEnd {
            pause()
            return
        }

        // 5.5 这首播几遍：0 = 无限，>1 = 重复指定遍数。
        if prefs.loopCount != 1 {
            if prefs.loopCount == 0 || loopsDone + 1 < prefs.loopCount {
                loopsDone += 1
                seek(to: 0)
                resume()
                return
            }
        }
        loopsDone = 0

        if repeatMode == .one, current != nil {
            seek(to: 0)
            resume()
            return
        }
        next()
    }

    /// 上一首。播了超过 3 秒就先回到本曲开头 —— 和系统播放器的手感一致。
    func previous() {
        if position > 3 {
            seek(to: 0)
            return
        }
        guard let index = currentIndex, index > 0 else {
            seek(to: 0)
            return
        }
        play(queue[index - 1])
    }

    // MARK: - 音频会话（后台播放）

    /// `.longFormAudio` 是长音频（音乐、有声书）专用策略，配合
    /// `UIBackgroundModes: audio` 才能在熄屏后继续放。
    private func activateSession() {
        let session = AVAudioSession.sharedInstance()
        do {
            try session.setCategory(.playback, mode: .default, policy: .longFormAudio)
            try session.setActive(true)
        } catch {
            self.error = "音频会话起不来：\(error.localizedDescription)"
        }
    }

    private func observeSessionNotifications() {
        let center = NotificationCenter.default

        // 来电、闹钟、另一个 App 抢走了音频。
        center.publisher(for: AVAudioSession.interruptionNotification)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] note in
                self?.handleInterruption(note)
            }
            .store(in: &notificationCancellables)

        // 耳机拔掉、切到别的输出设备。
        center.publisher(for: AVAudioSession.routeChangeNotification)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] note in
                self?.handleRouteChange(note)
            }
            .store(in: &notificationCancellables)
    }

    private func handleInterruption(_ note: Notification) {
        guard let raw = note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt,
              let type = AVAudioSession.InterruptionType(rawValue: raw) else { return }

        switch type {
        case .began:
            // 系统已经替我们停了，这里只要记下「本来在放」。
            wasPlayingBeforeInterruption = isPlaying
            player.pause()
            refreshNowPlaying(force: true)

        case .ended:
            let raw = note.userInfo?[AVAudioSessionInterruptionOptionKey] as? UInt ?? 0
            let options = AVAudioSession.InterruptionOptions(rawValue: raw)
            // 只有系统说「可以恢复」且中断前确实在放，才接回去。
            guard options.contains(.shouldResume), wasPlayingBeforeInterruption else { return }
            wasPlayingBeforeInterruption = false
            resume()

        @unknown default:
            break
        }
    }

    private func handleRouteChange(_ note: Notification) {
        guard let raw = note.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt,
              let reason = AVAudioSession.RouteChangeReason(rawValue: raw) else { return }
        // 耳机被拔掉：不该从扬声器继续吵人，暂停。
        if reason == .oldDeviceUnavailable {
            pause()
        }
    }

    // MARK: - 观察

    private func observePlayer() {
        player.publisher(for: \.timeControlStatus)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] status in
                guard let self else { return }
                self.isPlaying = status == .playing
                self.isBuffering = status == .waitingToPlayAtSpecifiedRate
                // 播放/暂停变了，锁屏上的「在放/停着」必须立刻跟上，不能被进度节流吃掉。
                self.refreshNowPlaying(force: true)
            }
            .store(in: &playerCancellables)
    }

    private func observe(_ item: AVPlayerItem) {
        itemCancellables.removeAll()

        item.publisher(for: \.status)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] status in
                guard let self else { return }
                if status == .failed {
                    self.error = item.error?.localizedDescription ?? "这首歌放不出来"
                    self.isBuffering = false
                }
            }
            .store(in: &itemCancellables)

        item.publisher(for: \.duration)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] time in
                guard let self, time.isNumeric, time.seconds.isFinite else { return }
                self.duration = time.seconds
                self.refreshNowPlaying(force: true)
            }
            .store(in: &itemCancellables)

        // 播完了接下一首。
        NotificationCenter.default.publisher(for: .AVPlayerItemDidPlayToEndTime, object: item)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                self?.advanceAtEnd()
            }
            .store(in: &itemCancellables)
    }

    /// 每 0.5 秒回来一次：更新进度、歌词行，顺带按需刷新锁屏。
    private func addTimeObserver() {
        let interval = CMTime(seconds: 0.5, preferredTimescale: 600)
        timeObserver = player.addPeriodicTimeObserver(forInterval: interval, queue: .main) { [weak self] time in
            guard let self, self.player.currentItem != nil else { return }
            let seconds = time.seconds
            guard seconds.isFinite, seconds >= 0 else { return }
            self.position = seconds
            self.updateCurrentLine()
            // 锁屏进度一秒写一次就够，写太勤白白耗电。
            if abs(seconds - self.lastReportedPosition) >= 1 {
                self.refreshNowPlaying()
            }
            // 5.1 播过七成后预热下一首的流。
            if ClientPlayPrefs.shared.prefetchNext {
                self.prefetchNextIfDue()
            }
        }
    }

    // MARK: - 播放偏好接入（批次 5）

    /// 按网络形态取音质：出门（蜂窝/热点）用「出门音质」。
    private func effectiveQuality() -> StreamQuality {
        let prefs = ClientPlayPrefs.shared
        if networkAway {
            return prefs.awayQuality
        }
        return prefs.homeQuality
    }

    /// 网络形态监控：蜂窝或昂贵的链路都算「出门」。
    private func watchNetwork() {
        let monitor = NWPathMonitor()
        monitor.pathUpdateHandler = { [weak self] path in
            let away = path.usesInterfaceType(.cellular) || path.isExpensive
            DispatchQueue.main.async {
                self?.networkAway = away
            }
        }
        monitor.start(queue: DispatchQueue(label: "tf.network.monitor"))
    }

    /// 预加载下一首：顺序模式下提前把下一首的 asset 准备好，系统会缓存到内存。
    private func prefetchNextIfDue() {
        guard duration > 0, position / duration > 0.7 else { return }
        guard repeatMode != .shuffle, let index = currentIndex, index + 1 < queue.count else { return }
        let song = queue[index + 1]
        let ref = onlineKeys[song.id].map { APIClient.ref(online: $0) } ?? APIClient.ref(for: song)
        guard prefetchedRef != ref, !OfflineManager.shared.isOffline(ref) else { return }
        prefetchedRef = ref
        if let url = try? api.streamURL(ref: ref, quality: effectiveQuality()) {
            let asset = AVURLAsset(
                url: url,
                options: ["AVURLAssetHTTPHeaderFieldsKey": api.authHeaders]
            )
            asset.loadValuesAsynchronously(forKeys: ["playable"])
        }
    }

    // MARK: - 歌词

    /// 换过歌词或改过偏移之后重新拉一遍。
    func reloadLyrics() {
        guard let song = current else { return }
        loadLyrics(for: song)
    }

    private func loadLyrics(for song: Song) {
        lyricsTask?.cancel()
        let onlineKey = onlineKeys[song.id]
        lyricsTask = Task { [weak self] in
            guard let self else { return }
            let lines: [LyricLine]
            if let onlineKey {
                lines = (try? await self.api.lyrics(online: onlineKey)) ?? []
            } else {
                lines = (try? await self.api.lyrics(trackID: song.id)) ?? []
            }
            guard !Task.isCancelled else { return }
            await MainActor.run {
                // 歌已经换了就别把上一首的词盖上来。
                guard self.current?.id == song.id else { return }
                self.lyrics = lines
                self.updateCurrentLine()
            }
        }
    }

    /// 找到「最后一个开始时间 ≤ 当前时刻」的那一行。二分，歌词长也不卡。
    private func updateCurrentLine() {
        guard !lyrics.isEmpty else {
            currentLineIndex = nil
            return
        }
        // 5.7 歌词偏移：正 = 歌词提前出现。
        let now = Int(position * 1000) + ClientPlayPrefs.shared.lyricOffsetMs
        var low = 0
        var high = lyrics.count - 1
        var found: Int?

        while low <= high {
            let mid = (low + high) / 2
            if lyrics[mid].at <= now {
                found = mid
                low = mid + 1
            } else {
                high = mid - 1
            }
        }

        if found != currentLineIndex {
            currentLineIndex = found
            // 换了一句就把锁屏 / 灵动岛上的歌词同步过去。
            if current != nil {
                refreshNowPlaying(force: true)
            }
        }
    }

    /// 锁屏显示的那一句歌词；双语时取中文翻译行。
    private var lockLyric: String {
        tfLockLyric(in: lyrics, at: currentLineIndex)
    }

    // MARK: - 锁屏 / 灵动岛

    /// - Parameter force: 播放状态、时长、封面变了必须立刻重写；
    ///   只是位置挪了一点点就可以按一秒一档节流。
    func refreshNowPlaying(force: Bool = false) {
        guard let song = current else {
            MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
            return
        }
        if !force && lastReportedPosition >= 0 && abs(position - lastReportedPosition) < 1 {
            return
        }
        lastReportedPosition = position

        let lyric = lockLyric
        // 灵动岛 / 锁屏实时活动先同步：它起不来时会置 fallbackActive，下面改用标题行兜底显示歌词。
        if #available(iOS 16.1, *) {
            LiveActivityController.shared.sync(
                title: song.title,
                artist: song.artist,
                isPlaying: isPlaying,
                position: position,
                duration: duration,
                lyric: lyric
            )
        }
        var lockTitle = song.title
        var lockArtist = song.artist
        if !lyric.isEmpty {
            // 批次 23：锁屏「正在播放」只有标题/歌手/专辑三个文字位；实时活动在部分机器上
            // （尤其侧载/未签名安装）请求成功却不出卡片，所以歌词一律直接写进标题行，
            // 歌手行写「歌名 · 歌手」，保证锁屏一定能看到当前歌词（双语取中文翻译行）。
            lockTitle = lyric
            lockArtist = [song.title, song.artist].filter { !$0.isEmpty }.joined(separator: " · ")
        }

        var info: [String: Any] = [
            MPMediaItemPropertyTitle: lockTitle,
            MPMediaItemPropertyArtist: lockArtist,
            MPNowPlayingInfoPropertyElapsedPlaybackTime: position,
            MPNowPlayingInfoPropertyPlaybackRate: isPlaying ? 1.0 : 0.0,
            MPNowPlayingInfoPropertyDefaultPlaybackRate: 1.0,
            MPNowPlayingInfoPropertyMediaType: MPNowPlayingInfoMediaType.audio.rawValue,
            MPNowPlayingInfoPropertyIsLiveStream: false,
        ]
        if let album = song.album {
            info[MPMediaItemPropertyAlbumTitle] = album
        }
        if duration > 0 {
            info[MPMediaItemPropertyPlaybackDuration] = duration
        }
        if let artwork {
            info[MPMediaItemPropertyArtwork] = artwork
        }
        if !lyric.isEmpty {
            info[MPMediaItemPropertyLyrics] = lyric
        }
        MPNowPlayingInfoCenter.default().nowPlayingInfo = info
        // 桌面小组件读的是 App Group 里的快照，这里跟着同一份状态写。
        WidgetBridge.sync(
            title: song.title,
            artist: song.artist,
            album: song.album,
            isPlaying: isPlaying,
            position: position,
            duration: duration
        )
        // 「上一首」键在播过 3 秒之后才可用，位置每秒都在变，顺手跟着刷新。
        updateRemoteCommandAvailability()
    }

    /// 封面要带鉴权头去取，取到就写进 Now Playing —— iOS 16.1 的 WebKit 锁屏封面是灰块，
    /// 原生层兜这一下，任何系统版本都显示。
    private func loadArtwork(for song: Song) {
        artworkTask?.cancel()
        artwork = nil

        guard let id = song.cover ?? song.albumId,
              let url = try? api.coverURL(id: id, size: .medium) else { return }

        artworkTask = Task { [weak self] in
            guard let self else { return }
            var request = URLRequest(url: url)
            for (field, value) in self.api.authHeaders {
                request.setValue(value, forHTTPHeaderField: field)
            }
            guard let (data, _) = try? await URLSession.shared.data(for: request),
                  !Task.isCancelled,
                  let image = UIImage(data: data) else { return }

            let art = MPMediaItemArtwork(boundsSize: image.size) { _ in image }
            await MainActor.run {
                guard self.current?.id == song.id else { return }
                self.artwork = art
                self.refreshNowPlaying(force: true)
            }
        }
    }

    // MARK: - 远端命令（耳机线控 / 灵动岛 / 控制中心）

    /// 只装一次。
    private func installRemoteCommands() {
        guard !remoteCommandsInstalled else { return }
        remoteCommandsInstalled = true

        let center = MPRemoteCommandCenter.shared()

        remoteTargets.append(center.playCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.resume() }
            return .success
        })
        remoteTargets.append(center.pauseCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.pause() }
            return .success
        })
        remoteTargets.append(center.togglePlayPauseCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.togglePlayPause() }
            return .success
        })
        remoteTargets.append(center.nextTrackCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.next() }
            return .success
        })
        remoteTargets.append(center.previousTrackCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.previous() }
            return .success
        })
        remoteTargets.append(center.changePlaybackPositionCommand.addTarget { [weak self] event in
            guard let event = event as? MPChangePlaybackPositionCommandEvent else { return .commandFailed }
            Task { @MainActor in self?.seek(to: event.positionTime) }
            return .success
        })

        // 拖进度条由 changePlaybackPositionCommand 负责，这两个按着不用。
        center.seekForwardCommand.isEnabled = false
        center.seekBackwardCommand.isEnabled = false

        updateRemoteCommandAvailability()
    }

    private func updateRemoteCommandAvailability() {
        guard remoteCommandsInstalled else { return }
        let center = MPRemoteCommandCenter.shared()
        let hasSong = current != nil
        center.playCommand.isEnabled = hasSong
        center.pauseCommand.isEnabled = hasSong
        center.togglePlayPauseCommand.isEnabled = hasSong
        center.changePlaybackPositionCommand.isEnabled = hasSong
        center.nextTrackCommand.isEnabled = hasNext
        // 播了 3 秒以上，「上一首」键是「回到开头」，所以也是可用的。
        center.previousTrackCommand.isEnabled = hasPrevious || position > 3
    }
}
