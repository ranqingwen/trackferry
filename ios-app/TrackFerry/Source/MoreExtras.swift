import SwiftUI

// MARK: - 播放偏好

/// 播放页要记住的几样偏好：歌词字号。
final class PlayerPrefs: ObservableObject {

    static let shared = PlayerPrefs()

    private static let fontKey = "tf.lyricFont"

    /// 歌词字号三档：小 18 / 中 23 / 大 29（PWA 手机播放页是 6vw，390 宽的屏上约 23）。
    static let sizes: [CGFloat] = [18, 23, 29]

    static func label(_ size: CGFloat) -> String {
        size <= 19 ? "小" : (size <= 25 ? "中" : "大")
    }

    @Published var lyricFont: CGFloat {
        didSet { UserDefaults.standard.set(Double(lyricFont), forKey: Self.fontKey) }
    }

    private init() {
        let saved = CGFloat(UserDefaults.standard.double(forKey: Self.fontKey))
        // 老版本存下来的字号不在三档里，就近归到一档。
        if let hit = Self.sizes.first(where: { abs($0 - saved) < 0.5 }) {
            lyricFont = hit
        } else if saved > 0 {
            lyricFont = Self.sizes.min(by: { abs($0 - saved) < abs($1 - saved) }) ?? 23
        } else {
            lyricFont = 23
        }
    }
}

// MARK: - 睡眠定时

/// 睡眠定时：到点自己把歌停掉。
final class SleepTimer: ObservableObject {

    static let shared = SleepTimer()

    /// 什么时候停；没开就是 nil。
    @Published private(set) var until: Date?
    private var task: Task<Void, Never>?

    private init() {}

    var isOn: Bool { until != nil }

    func start(minutes: Int) {
        cancel()
        let end = Date().addingTimeInterval(Double(minutes) * 60)
        until = end
        task = Task { [weak self] in
            let nanos = UInt64(minutes) * 60 * 1_000_000_000
            try? await Task.sleep(nanoseconds: nanos)
            guard !Task.isCancelled else { return }
            await MainActor.run {
                AudioPlayerManager.shared.pause()
                self?.until = nil
                self?.task = nil
            }
        }
    }

    func cancel() {
        task?.cancel()
        task = nil
        until = nil
    }

    /// 还剩多久，「12:34」这样。
    var remainingText: String {
        guard let until else { return "" }
        let seconds = max(0, Int(until.timeIntervalSinceNow))
        return String(format: "%d:%02d", seconds / 60, seconds % 60)
    }
}

// MARK: - 最近播放

/// 最近播放：只记这台设备上放过的歌（服务端没有历史接口，PWA 也是记在本机）。
struct HistoryEntry: Codable, Identifiable, Hashable {
    let song: Song
    /// 什么时候放的，毫秒。
    let at: Int64

    var id: Int64 { song.id }
}

final class HistoryStore: ObservableObject {

    static let shared = HistoryStore()

    private static let key = "tf.history"
    private static let limit = 200

    @Published private(set) var items: [HistoryEntry] = []

    private init() {
        if let data = UserDefaults.standard.data(forKey: Self.key),
           let saved = try? JSONDecoder().decode([HistoryEntry].self, from: data) {
            items = saved
        }
    }

    /// 记一首。同一首歌只留最近这一次，插到最前面。
    func record(_ song: Song) {
        var list = items.filter { $0.song.id != song.id }
        list.insert(HistoryEntry(song: song, at: Int64(Date().timeIntervalSince1970 * 1000)), at: 0)
        items = Array(list.prefix(Self.limit))
        save()
    }

    func clear() {
        items = []
        save()
    }

    private func save() {
        guard let data = try? JSONEncoder().encode(items) else { return }
        UserDefaults.standard.set(data, forKey: Self.key)
    }
}

// MARK: - 播放设置

/// 睡眠定时 + 歌词大小。
struct PlayerSettingsView: View {

    var pushed: Bool = false
    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var timer = SleepTimer.shared
    @ObservedObject private var prefs = PlayerPrefs.shared

    private let minutes = [15, 30, 60, 90]

    var body: some View {
        TFNavShell(pushed: pushed) {
            List {
                Section("睡眠定时") {
                    if timer.isOn {
                        HStack {
                            Text("还剩")
                            Spacer()
                            Text(timer.remainingText)
                                .foregroundStyle(TF.stone)
                                .monospacedDigit()
                        }
                        Button("取消定时", role: .destructive) { timer.cancel() }
                    } else {
                        ForEach(minutes, id: \.self) { value in
                            Button {
                                timer.start(minutes: value)
                            } label: {
                                Text("\(value) 分钟后停")
                                    .foregroundStyle(TF.ink)
                            }
                        }
                    }
                }

                Section("歌词大小") {
                    HStack(spacing: 8) {
                        ForEach(PlayerPrefs.sizes, id: \.self) { size in
                            Button {
                                prefs.lyricFont = size
                            } label: {
                                Text(PlayerPrefs.label(size))
                                    .font(.system(size: 15, weight: .medium))
                                    .foregroundStyle(prefs.lyricFont == size ? TF.ink : TF.ink2)
                                    .frame(maxWidth: .infinity)
                                    .frame(height: 40)
                                    .background(
                                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                                            .fill(prefs.lyricFont == size ? TF.ink.opacity(0.16) : TF.ink.opacity(0.06))
                                    )
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.vertical, 4)
                }
            }
            .navigationTitle("播放设置")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    TFBackButton(title: "返回") { dismiss() }
                }
            }
        }
        .tfScheme()
    }
}

// MARK: - 音质与音效

/// 播放音质。均衡器要走服务端另一套接口，这里先只管音质。
struct SoundSettingsView: View {

    var pushed: Bool = false
    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var player = AudioPlayerManager.shared

    var body: some View {
        TFNavShell(pushed: pushed) {
            List {
                Section {
                    ForEach(StreamQuality.allCases, id: \.self) { item in
                        Button {
                            player.quality = item
                        } label: {
                            HStack {
                                Text(label(item))
                                    .foregroundStyle(TF.ink)
                                Spacer()
                                if player.quality == item {
                                    Image(systemName: "checkmark")
                                        .foregroundStyle(TF.stone)
                                }
                            }
                        }
                    }
                } header: {
                    Text("播放音质")
                } footer: {
                    Text("原文件最好听，也最费流量；选了转码档，下一首开始按这个码率放。")
                }
            }
            .navigationTitle("音质与音效")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    TFBackButton(title: "返回") { dismiss() }
                }
            }
        }
        .tfScheme()
    }

    private func label(_ item: StreamQuality) -> String {
        switch item {
        case .original: return "原文件"
        case .q320: return "320 kbps"
        case .q192: return "192 kbps"
        case .q128: return "128 kbps"
        }
    }
}

// MARK: - 最近播放

struct HistoryView: View {

    var pushed: Bool = false
    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var store = HistoryStore.shared
    @ObservedObject private var player = AudioPlayerManager.shared
    @State private var confirmClear = false

    var body: some View {
        TFNavShell(pushed: pushed) {
            List {
                if store.items.isEmpty {
                    Text("这台设备上还没有听过歌。")
                        .font(.system(size: 14))
                        .foregroundStyle(TF.ink3)
                }
                ForEach(store.items) { entry in
                    SongRow(song: entry.song, isCurrent: player.current?.id == entry.song.id) {
                        player.play(entry.song, queue: store.items.map(\.song))
                    }
                }
            }
            .listStyle(.plain)
            .navigationTitle("最近播放")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    TFBackButton(title: "返回") { dismiss() }
                }
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button("清空") { confirmClear = true }
                        .disabled(store.items.isEmpty)
                }
            }
            .confirmationDialog("清空最近播放？", isPresented: $confirmClear, titleVisibility: .visible) {
                Button("清空", role: .destructive) { store.clear() }
                Button("取消", role: .cancel) {}
            }
        }
        .tfScheme()
    }
}

// MARK: - 关于

struct AboutView: View {

    var pushed: Bool = false
    @Environment(\.dismiss) private var dismiss
    @State private var serverVersion: String?

    private var appVersion: String {
        let short = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "1.0"
        let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "1"
        return "\(short)（\(build)）"
    }

    var body: some View {
        TFNavShell(pushed: pushed) {
            List {
                Section("这台设备") {
                    LabeledContent("TrackFerry", value: appVersion)
                }
                Section("服务器") {
                    LabeledContent("地址", value: APIClient.shared.config?.baseURL ?? "未配置")
                    LabeledContent("版本", value: serverVersion ?? "还没问到")
                }
            }
            .navigationTitle("关于")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    TFBackButton(title: "返回") { dismiss() }
                }
            }
            .task {
                if let ping = try? await APIClient.shared.ping() {
                    serverVersion = ping.version
                }
            }
        }
        .tfScheme()
    }
}
