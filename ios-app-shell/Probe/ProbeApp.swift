// 媒体探针（TF探针）
//
// 存在的唯一理由：定位「锁屏上到底有没有我们这个应用的播放器」。
//
// 上一版只测了一种配置（.playback 不带选项、写全局信息中心 + playbackState + 封面），
// 结果锁屏上没有播放器。但同类项目 Music Assistant 用的是 `.playback + mixWithOthers`、
// 连 playbackState 都不设，锁屏上却有播放器、点歌名还能进应用。所以差别只剩「会话配置」，
// 这一版把三种配置做成三个按钮，装一次就能逐个试。
//
//   ① 普通会话  .playback，不带选项
//   ② 混音会话  .playback + mixWithOthers（参照项目就是这么设的）
//   ③ 会话版    MPNowPlayingSession（苹果给应用内播放器的正规入口）
//
// 每种都注册遥控按键、都写封面和 playbackState。测法：点一个 → 锁屏 → 看有没有卡片。

import SwiftUI
import UIKit
import AVFoundation
import MediaPlayer

@main
struct ProbeApp: App {
    @StateObject private var core = ProbeCore()

    var body: some Scene {
        WindowGroup {
            VStack(spacing: 16) {
                Text("媒体探针 v3")
                    .font(.title2).bold()

                Text(core.status)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: .infinity)

                ForEach(ProbeCore.Mode.allCases, id: \.self) { m in
                    Button(m.title) { core.start(m) }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.large)
                        .frame(maxWidth: .infinity)
                }

                Button("停止") { core.stop() }
                    .buttonStyle(.bordered)
                    .controlSize(.large)
                    .frame(maxWidth: .infinity)
            }
            .padding(24)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Color(red: 0.05, green: 0.08, blue: 0.09))
            .preferredColorScheme(.dark)
        }
    }
}

final class ProbeCore: ObservableObject {
    enum Mode: String, CaseIterable {
        case plain, mixed, session

        var title: String {
            switch self {
            case .plain: return "① 普通会话（不带选项）"
            case .mixed: return "② 混音会话（mixWithOthers）"
            case .session: return "③ 会话版（MPNowPlayingSession）"
            }
        }
    }

    @Published var status = "选一个按钮，然后锁屏，看锁屏上有没有播放器。"
    @Published var running = false
    @Published var mode: Mode = .plain

    private var queue: AVQueuePlayer?
    private var looper: AVPlayerLooper?
    private var ticker: Timer?
    private var npSession: Any?
    private var bound = false

    private static let seconds: Double = 30

    // ---- 开始 ----

    func start(_ m: Mode) {
        stop()
        mode = m
        guard let url = toneFile() else {
            status = "音轨生成失败"
            return
        }

        // 会话配置就是这一版要对照的东西。
        let session = AVAudioSession.sharedInstance()
        do {
            switch m {
            case .plain:  try session.setCategory(.playback, mode: .default, options: [])
            case .mixed:  try session.setCategory(.playback, mode: .default, options: [.mixWithOthers])
            case .session: try session.setCategory(.playback, mode: .default, options: [])
            }
            try session.setActive(true)
        } catch {
            status = "会话设置失败：\(error.localizedDescription)"
            return
        }

        let item = AVPlayerItem(url: url)
        let q = AVQueuePlayer()
        q.automaticallyWaitsToMinimizeStalling = false
        looper = AVPlayerLooper(player: q, templateItem: item)
        queue = q

        registerCommands()
        // 老 API：不注册也能播，但有些系统版本据此判断「这个应用接受遥控」。
        UIApplication.shared.beginReceivingRemoteControlEvents()

        if m == .session, #available(iOS 16.0, *) {
            let s = MPNowPlayingSession(players: [q])
            s.automaticallyPublishesNowPlayingInfo = false
            s.becomeActiveIfPossible(completion: { _ in })
            bindCommands(s.remoteCommandCenter)
            npSession = s
        }

        q.play()
        running = true
        publish(0)
        startTicker()

        let opts = session.categoryOptions
        let mixed = opts.contains(.mixWithOthers) ? "开" : "关"
        let other = session.isOtherAudioPlaying ? "有别的应用在放" : "没有别的应用在放"
        let kind = session.category.rawValue
        status = m.title + "\n分类 " + kind + " · 混音 " + mixed + " · " + other
            + "\n现在锁屏，看有没有「TrackFerry 探针」的播放器。"
    }

    func stop() {
        ticker?.invalidate(); ticker = nil
        queue?.pause()
        queue = nil
        looper = nil
        running = false
        if #available(iOS 16.0, *), let s = npSession as? MPNowPlayingSession {
            s.nowPlayingInfoCenter.nowPlayingInfo = nil
            s.nowPlayingInfoCenter.playbackState = .stopped
        }
        npSession = nil
        let center = MPNowPlayingInfoCenter.default()
        center.nowPlayingInfo = nil
        center.playbackState = .stopped
        try? AVAudioSession.sharedInstance().setActive(false, options: [.notifyOthersOnDeactivation])
        status = "已停止。"
    }

    // ---- 遥控按键（全局 + 会话各绑一份）----

    private func registerCommands() {
        guard !bound else { return }
        bound = true
        bindCommands(MPRemoteCommandCenter.shared())
    }

    private func bindCommands(_ c: MPRemoteCommandCenter) {
        c.playCommand.addTarget { [weak self] _ in self?.queue?.play(); return .success }
        c.pauseCommand.addTarget { [weak self] _ in self?.queue?.pause(); return .success }
        c.togglePlayPauseCommand.addTarget { [weak self] _ in
            guard let q = self?.queue else { return .commandFailed }
            q.rate == 0 ? q.play() : q.pause()
            return .success
        }
        c.nextTrackCommand.addTarget { _ in .success }
        c.previousTrackCommand.addTarget { _ in .success }
        c.changePlaybackPositionCommand.addTarget { e in
            guard let e = e as? MPChangePlaybackPositionCommandEvent,
                  let q = self.queue else { return .commandFailed }
            q.seek(to: CMTime(seconds: e.positionTime, preferredTimescale: 600))
            return .success
        }
    }

    // ---- 锁屏信息 ----

    private func startTicker() {
        ticker?.invalidate()
        let t = Timer(timeInterval: 1, repeats: true) { [weak self] _ in
            guard let self, let q = self.queue else { return }
            let now = q.currentTime().seconds
            self.publish(now.isFinite ? now : 0)
        }
        RunLoop.main.add(t, forMode: .common)
        ticker = t
    }

    private func publish(_ elapsed: Double) {
        let info: [String: Any] = [
            MPMediaItemPropertyTitle: "TrackFerry 探针",
            MPMediaItemPropertyArtist: "点这里能打开应用吗",
            MPMediaItemPropertyAlbumTitle: "探针 v3",
            MPMediaItemPropertyPlaybackDuration: Self.seconds,
            MPMediaItemPropertyArtwork: Self.artwork(),
            MPNowPlayingInfoPropertyElapsedPlaybackTime: max(0, min(elapsed, Self.seconds)),
            MPNowPlayingInfoPropertyPlaybackRate: (queue?.rate ?? 0) == 0 ? 0.0 : 1.0,
            MPNowPlayingInfoPropertyMediaType: MPNowPlayingInfoMediaType.audio.rawValue,
            MPNowPlayingInfoPropertyIsLiveStream: false,
        ]
        if #available(iOS 16.0, *), let s = npSession as? MPNowPlayingSession {
            s.nowPlayingInfoCenter.nowPlayingInfo = info
            s.nowPlayingInfoCenter.playbackState = .playing
        } else {
            let center = MPNowPlayingInfoCenter.default()
            center.nowPlayingInfo = info
            center.playbackState = .playing
        }
    }

    /// 锁屏卡片上一块纯色图。有封面这件事本身也会影响系统愿不愿意展示这张卡片。
    private static func artwork() -> MPMediaItemArtwork? {
        let size = CGSize(width: 600, height: 600)
        let image = UIGraphicsImageRenderer(size: size).image { ctx in
            UIColor(red: 0.03, green: 0.30, blue: 0.36, alpha: 1).setFill()
            ctx.fill(CGRect(origin: .zero, size: size))
            let text = "TF" as NSString
            let attrs: [NSAttributedString.Key: Any] = [
                .font: UIFont.systemFont(ofSize: 220, weight: .bold),
                .foregroundColor: UIColor.white.withAlphaComponent(0.9),
            ]
            let box = text.size(withAttributes: attrs)
            text.draw(at: CGPoint(x: (size.width - box.width) / 2,
                                  y: (size.height - box.height) / 2), withAttributes: attrs)
        }
        return MPMediaItemArtwork(boundsSize: size) { _ in image }
    }

    /// 本地生成一条很轻的 220Hz 音轨。要点是「有声音」——完全静音的音轨不参与
    /// 音频路由选举，测出来的结论就不可信了。
    private func toneFile() -> URL? {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("tf-probe.wav")
        if FileManager.default.fileExists(atPath: url.path) { return url }
        do {
            try Self.wav(seconds: Self.seconds).write(to: url)
            return url
        } catch {
            return nil
        }
    }

    private static func wav(seconds: Double, rate: Double = 44100) -> Data {
        let frames = Int(seconds * rate)
        let bytes = frames * 2          // 16bit 单声道
        var d = Data()
        func u32(_ v: UInt32) { var x = v.littleEndian; withUnsafeBytes(of: &x) { d.append(contentsOf: $0) } }
        func u16(_ v: UInt16) { var x = v.littleEndian; withUnsafeBytes(of: &x) { d.append(contentsOf: $0) } }
        d.append(contentsOf: Array("RIFF".utf8))
        u32(UInt32(36 + bytes))
        d.append(contentsOf: Array("WAVEfmt ".utf8))
        u32(16)                      // fmt 块大小
        u16(1)                       // PCM
        u16(1)                       // 单声道
        u32(UInt32(rate))            // 采样率
        u32(UInt32(rate * 2))        // 每秒字节数
        u16(2)                       // 块对齐
        u16(16)                      // 位深
        d.append(contentsOf: Array("data".utf8))
        u32(UInt32(bytes))
        for i in 0..<frames {
            let v = sin(2 * Double.pi * 220 * Double(i) / rate) * 0.03
            var s = Int16(v * 32767).littleEndian
            withUnsafeBytes(of: &s) { d.append(contentsOf: $0) }
        }
        return d
    }
}
