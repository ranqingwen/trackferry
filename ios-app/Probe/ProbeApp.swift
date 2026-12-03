// 媒体探针（TF探针）
//
// 存在的唯一理由：把「锁屏点歌名打不开应用」这件事拆成两半来定位。
//
// 主应用里既有原生播放器、又有一个 WKWebView 页面在放静音音频，两者混在一起，
// 没法判断到底是哪一半让系统不认这个「正在播放的应用」。这个探针只有原生这一半，
// 用的是同一套 Info.plist（后台音频 + 媒体意图声明）、同样的 TrollStore 安装方式。
//
//   探针能点开 → 问题出在 WebKit 那一半（页面音频抢走了媒体会话）
//   探针也点不开 → 跟 WebView 无关，是应用/系统层面的东西
//
// 播放的是一条本地生成的轻音轨，不联网、不需要登录，装上就能测。

import SwiftUI
import UIKit
import AVFoundation
import MediaPlayer

@main
struct ProbeApp: App {
    @StateObject private var core = ProbeCore()

    var body: some Scene {
        WindowGroup {
            VStack(spacing: 22) {
                Text("媒体探针")
                    .font(.title2).bold()

                Text(core.status)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: .infinity)

                Button(core.running ? "停止" : "开始播放") { core.toggle() }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.large)
            }
            .padding(28)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Color(red: 0.05, green: 0.08, blue: 0.09))
            .preferredColorScheme(.dark)
        }
    }
}

final class ProbeCore: ObservableObject {
    @Published var status = "还没开始。点下面开始，然后锁屏。"
    @Published var running = false

    private var queue: AVQueuePlayer?
    private var looper: AVPlayerLooper?
    private var ticker: Timer?

    private static let seconds: Double = 30

    func toggle() {
        if running { stop() } else { start() }
    }

    func start() {
        guard let url = toneFile() else {
            status = "音轨生成失败"
            return
        }
        // 和主应用一模一样：.playback、不带 .mixWithOthers、会话活跃。
        let session = AVAudioSession.sharedInstance()
        try? session.setCategory(.playback, mode: .default, options: [])
        try? session.setActive(true)

        let item = AVPlayerItem(url: url)
        let q = AVQueuePlayer()
        q.automaticallyWaitsToMinimizeStalling = true
        // 循环播放同一个片段，音轨只有 30 秒也能一直挂着。
        looper = AVPlayerLooper(player: q, templateItem: item)
        queue = q
        q.play()
        running = true
        status = "播放中。现在锁屏，然后点锁屏卡片上的「TrackFerry 探针」。"
        publish(0)
        startTicker()
    }

    func stop() {
        ticker?.invalidate(); ticker = nil
        queue?.pause()
        queue = nil
        looper = nil
        running = false
        let center = MPNowPlayingInfoCenter.default()
        center.nowPlayingInfo = nil
        center.playbackState = .stopped
        try? AVAudioSession.sharedInstance().setActive(false, options: [.notifyOthersOnDeactivation])
        status = "已停止。"
    }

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
            MPMediaItemPropertyAlbumTitle: "探针",
            MPMediaItemPropertyPlaybackDuration: Self.seconds,
            MPMediaItemPropertyArtwork: Self.artwork(),
            MPNowPlayingInfoPropertyElapsedPlaybackTime: max(0, min(elapsed, Self.seconds)),
            MPNowPlayingInfoPropertyPlaybackRate: 1.0,
            MPNowPlayingInfoPropertyMediaType: MPNowPlayingInfoMediaType.audio.rawValue,
            MPNowPlayingInfoPropertyIsLiveStream: false,
        ]
        let center = MPNowPlayingInfoCenter.default()
        center.nowPlayingInfo = info
        // 第一版漏了这一行，结果「有声音、锁屏上没有播放器」：iOS 13 以后系统
        // 靠 playbackState 判断这个应用在不在播，漏了就当 .stopped 处理。
        center.playbackState = .playing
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
