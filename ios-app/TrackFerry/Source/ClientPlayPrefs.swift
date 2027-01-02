import Foundation
import Combine

// MARK: - 客户端播放偏好（批次 5）

/// 本机播放偏好：全部存 UserDefaults，不进服务端。
final class ClientPlayPrefs: ObservableObject {

    static let shared = ClientPlayPrefs()

    private init() {
        let d = UserDefaults.standard
        prefetchNext = d.object(forKey: "tf.prefetchNext") as? Bool ?? true
        lowRateOnCellular = d.object(forKey: "tf.lowRateOnCellular") as? Bool ?? true
        cacheLimitMB = d.object(forKey: "tf.cacheLimitMB") as? Int ?? 0
        lyricOffsetMs = d.object(forKey: "tf.lyricOffsetMs") as? Int ?? 0
        loopCount = d.object(forKey: "tf.loopCount") as? Int ?? 1
        pauseAtEnd = d.object(forKey: "tf.pauseAtEnd") as? Bool ?? false
        homeQuality = StreamQuality(rawValue: d.string(forKey: "tf.homeQuality") ?? "") ?? .original
        awayQuality = StreamQuality(rawValue: d.string(forKey: "tf.awayQuality") ?? "") ?? .q192
        excludedRandom = Set((d.stringArray(forKey: "tf.excludedRandom") ?? []).compactMap { Int64($0) })
    }

    /// 5.1 预加载下一首（播过 70% 后预热下一条流）。
    @Published var prefetchNext: Bool {
        didSet { UserDefaults.standard.set(prefetchNext, forKey: "tf.prefetchNext") }
    }

    /// 5.2 出门（蜂窝/热点）自动降到出门音质。
    @Published var lowRateOnCellular: Bool {
        didSet { UserDefaults.standard.set(lowRateOnCellular, forKey: "tf.lowRateOnCellular") }
    }

    /// 5.3 离线缓存上限（MB，0 = 不限）。超了就不再接受新下载。
    @Published var cacheLimitMB: Int {
        didSet { UserDefaults.standard.set(cacheLimitMB, forKey: "tf.cacheLimitMB") }
    }

    /// 5.4 排除随机的歌曲 id（本地随机播放跳过它们）。
    @Published var excludedRandom: Set<Int64> {
        didSet {
            UserDefaults.standard.set(excludedRandom.map { String($0) }, forKey: "tf.excludedRandom")
        }
    }

    /// 5.5 这首播几遍：1 = 一遍就过，2/3 = 重复几遍，0 = 无限循环。
    @Published var loopCount: Int {
        didSet { UserDefaults.standard.set(loopCount, forKey: "tf.loopCount") }
    }

    /// 5.6 播完这首暂停。
    @Published var pauseAtEnd: Bool {
        didSet { UserDefaults.standard.set(pauseAtEnd, forKey: "tf.pauseAtEnd") }
    }

    /// 5.7 歌词偏移毫秒（正 = 歌词提前，负 = 歌词延后）。
    @Published var lyricOffsetMs: Int {
        didSet { UserDefaults.standard.set(lyricOffsetMs, forKey: "tf.lyricOffsetMs") }
    }

    /// 5.8 在家音质。
    @Published var homeQuality: StreamQuality {
        didSet { UserDefaults.standard.set(homeQuality.rawValue, forKey: "tf.homeQuality") }
    }

    /// 5.8 出门音质。
    @Published var awayQuality: StreamQuality {
        didSet { UserDefaults.standard.set(awayQuality.rawValue, forKey: "tf.awayQuality") }
    }

    static let qualityChoices: [(StreamQuality, String)] = [
        (.original, "原音质"), (.q320, "320k"), (.q192, "192k"), (.q128, "128k")
    ]

    static let loopChoices: [(Int, String)] = [
        (1, "播一遍就过"), (2, "播两遍"), (3, "播三遍"), (0, "无限循环")
    ]

    static let cacheChoices: [(Int, String)] = [
        (0, "不限"), (512, "512 MB"), (1024, "1 GB"), (2048, "2 GB"), (4096, "4 GB")
    ]
}

// MARK: - 播放偏好页

import SwiftUI

/// 「更多 → 播放偏好」：本机的预加载/音质/缓存/循环/歌词偏移这些。
struct ClientPlayPrefsView: View {

    @ObservedObject private var prefs = ClientPlayPrefs.shared
    @ObservedObject private var player = AudioPlayerManager.shared

    var body: some View {
        TFSubPage(title: "播放偏好") {
            List {
                Section("预加载与音质") {
                    TFKeptRow("预加载下一首", note: "这首播过七成后，提前把下一首的流准备好") {
                        Toggle("", isOn: $prefs.prefetchNext)
                            .labelsHidden()
                    }
                    TFKeptRow("在家音质", note: "连着家里 Wi-Fi 时用的码率") {
                        TFPick(ClientPlayPrefs.qualityChoices, value: prefs.homeQuality) { value in
                            prefs.homeQuality = value
                        }
                    }
                    TFKeptRow("出门音质", note: "蜂窝网络或热点时用的码率") {
                        TFPick(ClientPlayPrefs.qualityChoices, value: prefs.awayQuality) { value in
                            prefs.awayQuality = value
                        }
                    }
                    TFKeptRow("弱网自动降码率", note: "出门时自动按「出门音质」拉流（当前：\(player.networkAway ? "出门" : "在家")）") {
                        Toggle("", isOn: $prefs.lowRateOnCellular)
                            .labelsHidden()
                    }
                }

                Section("离线缓存") {
                    TFKeptRow("离线缓存上限", note: "超过了就不再接受新的下载（现有 \(OfflineManager.shared.doneCount) 首）") {
                        TFPick(ClientPlayPrefs.cacheChoices, value: prefs.cacheLimitMB) { value in
                            prefs.cacheLimitMB = value
                        }
                    }
                }

                Section("播放行为") {
                    TFKeptRow("这首播几遍", note: "对当前队列里的每一首生效") {
                        TFPick(ClientPlayPrefs.loopChoices, value: prefs.loopCount) { value in
                            prefs.loopCount = value
                        }
                    }
                    TFKeptRow("播完这首暂停", note: "打开后歌曲放完不接下一首") {
                        Toggle("", isOn: $prefs.pauseAtEnd)
                            .labelsHidden()
                    }
                }

                Section("歌词") {
                    HStack {
                        Text("歌词偏移")
                        Spacer()
                        Button {
                            prefs.lyricOffsetMs = max(-5000, prefs.lyricOffsetMs - 200)
                        } label: {
                            Image(systemName: "minus")
                                .frame(width: 30, height: 30)
                        }
                        .buttonStyle(.plain)
                        Text("\(prefs.lyricOffsetMs) ms")
                            .font(.system(size: 13).monospacedDigit())
                            .foregroundStyle(TF.ink2)
                            .frame(minWidth: 84)
                        Button {
                            prefs.lyricOffsetMs = min(5000, prefs.lyricOffsetMs + 200)
                        } label: {
                            Image(systemName: "plus")
                                .frame(width: 30, height: 30)
                        }
                        .buttonStyle(.plain)
                    }
                    if prefs.lyricOffsetMs != 0 {
                        Button("恢复 0") { prefs.lyricOffsetMs = 0 }
                            .font(.system(size: 13))
                    }
                }

                Section("随机排除") {
                    if prefs.excludedRandom.isEmpty {
                        Text("还没有排除的歌。在歌曲的「…」菜单里点「不参与随机」。")
                            .font(.system(size: 13))
                            .foregroundStyle(TF.ink3)
                    } else {
                        LabeledContent("已排除", value: "\(prefs.excludedRandom.count) 首")
                        Button("全部恢复", role: .destructive) {
                            prefs.excludedRandom = []
                        }
                    }
                }
            }
            .tfScheme()
        }
    }
}
