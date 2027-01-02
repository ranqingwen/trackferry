import SwiftUI

// MARK: - 模型

/// 连续播放（服务端 `takeover.Prefs`）。三个字段都得带上：服务端是「先读旧值再整体覆盖」。
struct PlayingPrefs: Codable, Equatable {
    /// 单曲播完后继续随机放音乐。
    var single: Bool
    /// 随机音乐的来源：`library` / `favorites`。
    var pool: String
    /// 音箱自动续播的最长小时数；0 是不限。
    var hours: Int
}

/// 听歌识别（服务端 `observe.Prefs`）。
struct ListeningPrefs: Codable, Equatable {
    /// 关掉后语音点歌不再响应。
    var listen: Bool
    /// 多久读一次，毫秒。1–10 秒。
    var intervalMs: Int
    /// 没人说话时放慢。
    var idle: Bool
    /// 放慢后多久读一次，毫秒。不小于 `intervalMs`，最大 30 秒。
    var idleMs: Int
    /// 多久没人说话算安静，分钟。1–60。
    var quietMin: Int
    /// 睡眠时段完全不读。
    var sleep: Bool
    /// "23:00"，按 NAS 的时钟存。
    var sleepFrom: String
    /// "07:00"；早于开始就是跨零点。
    var sleepTo: String
    /// 一台被限流，同账号的音箱一起等。
    var together: Bool

    static let `default` = ListeningPrefs(
        listen: true, intervalMs: 1000, idle: true, idleMs: 6000,
        quietMin: 10, sleep: false, sleepFrom: "01:00", sleepTo: "07:00", together: true
    )
}

/// 服务端的时钟：睡眠时段按它算，手机上按本机时间填。
struct NasClock: Decodable, Equatable {
    let zone: String?
    let offsetMin: Int
    let nowMs: Int64
}

struct ListeningResponse: Decodable {
    let listen: Bool
    let intervalMs: Int
    let idle: Bool
    let idleMs: Int
    let quietMin: Int
    let sleep: Bool
    let sleepFrom: String
    let sleepTo: String
    let together: Bool
    let clock: NasClock?

    var prefs: ListeningPrefs {
        ListeningPrefs(
            listen: listen, intervalMs: intervalMs, idle: idle, idleMs: idleMs,
            quietMin: quietMin, sleep: sleep, sleepFrom: sleepFrom, sleepTo: sleepTo, together: together
        )
    }
}

/// 会自动转成 MP3 的音箱：始终优先放现成的 MP3，不受点歌格式影响。
struct MP3Speaker: Decodable, Identifiable, Hashable {
    let deviceId: String
    let name: String

    var id: String { deviceId }
}

/// 点歌格式（服务端 `library.FormatPrefs` + 会转 MP3 的音箱）。
struct VoiceFormatPrefs: Decodable {
    /// `mp3` / `lossless` / `custom`。
    let mode: String
    /// 四类格式的完整排列：`mp3` / `lossless` / `aac_ogg` / `hires`。
    let order: [String]
    let mp3Speakers: [MP3Speaker]?
}

// MARK: - 小工具

func tfMessage(of error: Error) -> String {
    (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
}

/// "23:00" → 1380 分钟。解析不了返回 nil。
private func tfMinutes(_ text: String) -> Int? {
    let parts = text.split(separator: ":")
    guard parts.count == 2, let h = Int(parts[0]), let m = Int(parts[1]),
          (0..<24).contains(h), (0..<60).contains(m) else { return nil }
    return h * 60 + m
}

private func tfHHMM(_ minutes: Int) -> String {
    let m = ((minutes % 1440) + 1440) % 1440
    return String(format: "%02d:%02d", m / 60, m % 60)
}

/// 一行「标题 + 说明 + 右侧控件」的设置行，样式跟网页端的 `.kept` 一致。
struct TFKeptRow<Control: View>: View {
    let title: String
    let note: String?
    let control: () -> Control

    init(_ title: String, note: String? = nil, @ViewBuilder control: @escaping () -> Control) {
        self.title = title
        self.note = note
        self.control = control
    }

    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                    .font(.system(size: 15, weight: .medium))
                    .foregroundStyle(TF.ink)
                if let note, !note.isEmpty {
                    Text(note)
                        .font(.system(size: 12))
                        .foregroundStyle(TF.ink3)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 8)
            control()
        }
        .padding(.vertical, 6)
    }
}

/// 单选的胶囊组（网页端 `Pick` 的样子）。
struct TFPick<Value: Hashable>: View {
    struct Choice: Identifiable {
        let value: Value
        let label: String
        var id: Value { value }
    }

    let choices: [Choice]
    let value: Value
    let onPick: (Value) -> Void

    var body: some View {
        Menu {
            ForEach(choices) { choice in
                Button {
                    onPick(choice.value)
                } label: {
                    HStack {
                        Text(choice.label)
                        if choice.value == value {
                            Image(systemName: "checkmark")
                        }
                    }
                }
            }
        } label: {
            HStack(spacing: 4) {
                Text(choices.first { $0.value == value }?.label ?? "选一个")
                    .font(.system(size: 14))
                    .foregroundStyle(TF.ink)
                Image(systemName: "chevron.up.chevron.down")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(TF.ink3)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background(TF.cardSolid.opacity(0.9), in: Capsule())
            .overlay(Capsule().strokeBorder(TF.ink.opacity(0.12), lineWidth: 0.5))
        }
    }
}

extension TFPick {
    init(_ pairs: [(Value, String)], value: Value, onPick: @escaping (Value) -> Void) {
        self.init(
            choices: pairs.map { Choice(value: $0.0, label: $0.1) },
            value: value,
            onPick: onPick
        )
    }
}

// MARK: - 使用模式

/// 使用模式：这台设备是「管家里的音箱」还是「只自己听」。
struct ExperienceModeView: View {

    @State private var experience: PlaybackExperience?
    @State private var busy = false
    @State private var errorText: String?

    var body: some View {
        TFSubPage(title: "使用模式") {
            List {
                if let errorText {
                    Text(errorText)
                        .font(.system(size: 13))
                        .foregroundStyle(TF.bad)
                }
                if let experience {
                    Section {
                        TFKeptRow("管家里的音箱", note: "能点歌、控制音箱、看「此刻」和电视投放") {
                            Image(systemName: experience.mode == "home_control" ? "checkmark.circle.fill" : "circle")
                                .foregroundStyle(experience.mode == "home_control" ? TF.teal : TF.ink3)
                        }
                        .contentShape(Rectangle())
                        .onTapGesture { Task { await set("home_control") } }

                        TFKeptRow("只自己听", note: "只放歌，不碰家里的音箱；也不读音箱在说什么") {
                            Image(systemName: experience.mode == "local_player" ? "checkmark.circle.fill" : "circle")
                                .foregroundStyle(experience.mode == "local_player" ? TF.teal : TF.ink3)
                        }
                        .contentShape(Rectangle())
                        .onTapGesture { Task { await set("local_player") } }
                    } header: {
                        Text("这台设备")
                    } footer: {
                        Text(experience.canChangeMode
                             ? "换了之后要重新进一次 App 才完全生效。"
                             : "你的账号被设成了固定一种模式，改不了。")
                    }
                } else if busy {
                    HStack { ProgressView().tint(TF.ink); Text("正在读取…").foregroundStyle(TF.ink3) }
                }
            }
            .tfScheme()
            .task { await load() }
        }
    }

    private func load() async {
        do {
            experience = try await APIClient.shared.me().experience
        } catch {
            errorText = tfMessage(of: error)
        }
    }

    private func set(_ mode: String) async {
        guard !busy, experience?.mode != mode, experience?.canChangeMode == true else { return }
        busy = true
        errorText = nil
        defer { busy = false }
        do {
            experience = try await APIClient.shared.setExperienceMode(mode)
        } catch {
            errorText = tfMessage(of: error)
        }
    }
}

// MARK: - 连续播放

/// 连续播放：放完接着放什么。音箱、本机、电视和投放都一样。
struct PlayingPrefsView: View {

    @State private var prefs: PlayingPrefs?
    @State private var busy = false
    @State private var errorText: String?

    private static let hours = [1, 2, 3, 4, 6, 8, 12, 24]

    var body: some View {
        TFSubPage(title: "连续播放") {
            List {
                if let errorText {
                    Text(errorText)
                        .font(.system(size: 13))
                        .foregroundStyle(TF.bad)
                }
                if let prefs {
                    Section {
                        TFKeptRow("单曲播完", note: "手动排入队列的歌曲先播；标记了排除的歌单曲目不会被自动抽中") {
                            TFPick([(false, "播完停止"), (true, "继续随机放音乐")], value: prefs.single) { value in
                                Task { await save(PlayingPrefs(single: value, pool: prefs.pool, hours: prefs.hours)) }
                            }
                        }
                        if prefs.single {
                            TFKeptRow("随机音乐来源", note: "音乐收藏里没有可抽的歌曲时，从音乐曲库补上") {
                                TFPick([("library", "音乐曲库"), ("favorites", "音乐收藏")], value: prefs.pool) { value in
                                    Task { await save(PlayingPrefs(single: prefs.single, pool: value, hours: prefs.hours)) }
                                }
                            }
                        }
                        TFKeptRow("音箱自动续播时长", note: "达到时限后，播放完正在放的这一首") {
                            TFPick(hourChoices(prefs.hours), value: prefs.hours) { value in
                                Task { await save(PlayingPrefs(single: prefs.single, pool: prefs.pool, hours: value)) }
                            }
                        }
                    } footer: {
                        Text("按列表播放（歌单、专辑、歌手、收藏）按自己的队列继续，到尾按当前播放模式停止或循环。")
                    }
                } else {
                    HStack { ProgressView().tint(TF.ink); Text("正在读取…").foregroundStyle(TF.ink3) }
                }
            }
            .tfScheme()
            .task { await load() }
        }
    }

    private func hourChoices(_ have: Int) -> [(Int, String)] {
        var set = Set(Self.hours)
        if have > 0 { set.insert(have) }
        var out = set.sorted().map { ($0, "\($0) 小时") }
        out.append((0, "不限"))
        return out
    }

    private func load() async {
        do {
            prefs = try await APIClient.shared.playingPrefs()
        } catch {
            errorText = tfMessage(of: error)
        }
    }

    private func save(_ next: PlayingPrefs) async {
        let was = prefs
        prefs = next
        busy = true
        errorText = nil
        defer { busy = false }
        do {
            prefs = try await APIClient.shared.setPlayingPrefs(next)
        } catch {
            prefs = was
            errorText = tfMessage(of: error)
        }
    }
}

// MARK: - 听歌识别

/// 听歌识别：多久问一次小米音箱听到了什么。
struct ListeningPrefsView: View {

    @State private var prefs: ListeningPrefs?
    @State private var clock: NasClock?
    @State private var busy = false
    @State private var errorText: String?

    private static let busyChoices = [1000, 1500, 2000, 3000, 4000, 5000, 8000, 10000]
    private static let quietChoices = [4000, 6000, 10000, 15000, 20000, 30000]

    var body: some View {
        TFSubPage(title: "听歌识别") {
            List {
                if let errorText {
                    Text(errorText)
                        .font(.system(size: 13))
                        .foregroundStyle(TF.bad)
                }
                if let prefs {
                    Section {
                        TFKeptRow("听音箱说的话", note: "关掉后语音点歌不再响应，从网页、电视推歌照常") {
                            Toggle("", isOn: Binding(
                                get: { prefs.listen },
                                set: { value in Task { await save(ListeningPrefs.toggled(prefs, listen: value)) } }
                            ))
                            .labelsHidden()
                            .tint(TF.teal)
                        }
                    } footer: {
                        Text("说「小爱同学，放晴天」靠的就是它。")
                    }

                    if prefs.listen {
                        Section {
                            TFKeptRow("多久读一次", note: "越短出歌越快。默认 1 秒；常被拒或音箱五台以上时调到 2 秒") {
                                TFPick(msChoices(Self.busyChoices, have: prefs.intervalMs, from: 0), value: prefs.intervalMs) { value in
                                    var next = prefs
                                    next.intervalMs = value
                                    next.idleMs = max(prefs.idleMs, value)
                                    Task { await save(next) }
                                }
                            }
                            TFKeptRow("没人说话时放慢", note: "音箱 \(prefs.quietMin) 分钟没人说话就改用下面的间隔，一有人说话马上恢复") {
                                Toggle("", isOn: Binding(
                                    get: { prefs.idle },
                                    set: { value in Task { await save(ListeningPrefs.toggled(prefs, idle: value)) } }
                                ))
                                .labelsHidden()
                                .tint(TF.teal)
                            }
                            if prefs.idle {
                                TFKeptRow("多久没人说话算安静", note: "短一些更省请求；常在固定时段用音箱的，可以调长") {
                                    TFPick(minuteChoices(prefs.quietMin), value: prefs.quietMin) { value in
                                        var next = prefs
                                        next.quietMin = value
                                        Task { await save(next) }
                                    }
                                }
                                TFKeptRow("放慢后多久读一次") {
                                    TFPick(msChoices(Self.quietChoices, have: prefs.idleMs, from: prefs.intervalMs), value: prefs.idleMs) { value in
                                        var next = prefs
                                        next.idleMs = value
                                        Task { await save(next) }
                                    }
                                }
                            }
                            TFKeptRow("被限流时所有音箱一起等", note: "一台被拒，同账号的音箱一起歇一会儿（最多 5 分钟）") {
                                Toggle("", isOn: Binding(
                                    get: { prefs.together },
                                    set: { value in Task { await save(ListeningPrefs.toggled(prefs, together: value)) } }
                                ))
                                .labelsHidden()
                                .tint(TF.teal)
                            }
                        }

                        Section {
                            TFKeptRow("睡眠时段", note: "这段时间完全不读，说话点歌没反应，网页送歌照常") {
                                Toggle("", isOn: Binding(
                                    get: { prefs.sleep },
                                    set: { value in Task { await save(ListeningPrefs.toggled(prefs, sleep: value)) } }
                                ))
                                .labelsHidden()
                                .tint(TF.teal)
                            }
                            if prefs.sleep {
                                TFKeptRow("从几点到几点", note: "结束早于开始时跨过零点，例如 23:00 到 07:00") {
                                    HStack(spacing: 6) {
                                        Text(local(prefs.sleepFrom))
                                            .font(.system(size: 14))
                                            .foregroundStyle(TF.ink)
                                        Text("到")
                                            .font(.system(size: 13))
                                            .foregroundStyle(TF.ink3)
                                        Text(local(prefs.sleepTo))
                                            .font(.system(size: 14))
                                            .foregroundStyle(TF.ink)
                                    }
                                    .padding(.horizontal, 12)
                                    .padding(.vertical, 8)
                                    .background(TF.cardSolid.opacity(0.9), in: Capsule())
                                    .overlay(Capsule().strokeBorder(TF.ink.opacity(0.12), lineWidth: 0.5))
                                }
                                if let note = clockNote {
                                    Text(note)
                                        .font(.system(size: 12))
                                        .foregroundStyle(TF.ink3)
                                }
                            }
                        }
                    }
                } else {
                    HStack { ProgressView().tint(TF.ink); Text("正在读取…").foregroundStyle(TF.ink3) }
                }
            }
            .tfScheme()
            .task { await load() }
        }
    }

    // MARK: 时区换算：页面上按本机时间显示，存的时候换回 NAS 的时钟

    /// 本机时区比 NAS 快多少分钟。
    private var shift: Int {
        guard let clock else { return 0 }
        return -TimeZone.current.secondsFromGMT() / 60 - clock.offsetMin
    }

    private func local(_ nas: String) -> String {
        guard let minutes = tfMinutes(nas) else { return nas }
        return tfHHMM(minutes + shift)
    }

    private var clockNote: String? {
        guard let clock, shift != 0 else { return nil }
        return "按你这台设备的时间显示；NAS 在 \(clock.zone ?? "UTC")，会自己换算（比你这里\(shift > 0 ? "慢" : "快") \(abs(shift)) 分钟）。"
    }

    private func msChoices(_ list: [Int], have: Int, from: Int) -> [(Int, String)] {
        var set = Set(list)
        set.insert(have)
        return set.sorted().filter { $0 >= from }.map { ($0, "\($0 / 1000) 秒") }
    }

    private func minuteChoices(_ have: Int) -> [(Int, String)] {
        var set: Set<Int> = [3, 5, 10, 20, 30, 60]
        set.insert(have)
        return set.sorted().map { ($0, "\($0) 分钟") }
    }

    private func load() async {
        do {
            let result = try await APIClient.shared.listeningPrefs()
            prefs = result.prefs
            clock = result.clock
        } catch {
            errorText = tfMessage(of: error)
        }
    }

    private func save(_ next: ListeningPrefs) async {
        let was = prefs
        prefs = next
        busy = true
        errorText = nil
        defer { busy = false }
        do {
            let result = try await APIClient.shared.setListeningPrefs(next)
            prefs = result.prefs
            clock = result.clock
        } catch {
            prefs = was
            errorText = tfMessage(of: error)
        }
    }
}

private extension ListeningPrefs {
    /// 只改一个开关，其余字段原样带回去（服务端是整体覆盖，漏一个就被清掉）。
    static func toggled(_ base: ListeningPrefs, listen: Bool? = nil, idle: Bool? = nil,
                       together: Bool? = nil, sleep: Bool? = nil) -> ListeningPrefs {
        var next = base
        if let listen { next.listen = listen }
        if let idle { next.idle = idle }
        if let together { next.together = together }
        if let sleep { next.sleep = sleep }
        return next
    }
}

// MARK: - 点歌格式

/// 自定义顺序里的一行（给 `ForEach` 一个稳定的身份）。
private struct VoiceFormatRow: Identifiable {
    let index: Int
    let kind: String

    var id: Int { index }
}

/// 点歌格式：对音箱说话点歌和 AI 点歌时，同一首歌有几种格式先放哪种。
struct VoiceFormatView: View {

    @State private var prefs: VoiceFormatPrefs?
    @State private var busy = false
    @State private var errorText: String?

    private static let meta: [String: (name: String, desc: String)] = [
        "mp3": ("MP3", "每台音箱都能直接播放"),
        "lossless": ("无损", "不超过 16 bit / 48 kHz 的 FLAC、WAV、ALAC"),
        "aac_ogg": ("AAC/OGG", "M4A、AAC、OGG 压缩格式"),
        "hires": ("Hi-Res", "超过 16 bit / 48 kHz 的高解析度无损"),
    ]

    private static let modes: [(String, String)] = [
        ("mp3", "MP3"), ("lossless", "无损"), ("custom", "自己排"),
    ]

    private static let hints: [String: String] = [
        "mp3": "默认，每台音箱都能放（MP3 → 无损 → AAC/OGG → Hi-Res）。",
        "lossless": "优先无损，顺序为：无损 → Hi-Res → MP3 → AAC/OGG。",
        "custom": "按你排的顺序挑选文件。仍会优先匹配正确的歌名、歌手、版本和已收藏的录音。",
    ]

    var body: some View {
        TFSubPage(title: "点歌格式") {
            List {
                if let errorText {
                    Text(errorText)
                        .font(.system(size: 13))
                        .foregroundStyle(TF.bad)
                }
                if let prefs {
                    Section {
                        TFKeptRow("同一首歌有几种格式时，先放", note: Self.hints[prefs.mode]) {
                            TFPick(Self.modes, value: prefs.mode) { value in
                                Task { await save(mode: value, order: nil) }
                            }
                        }
                    }

                    if prefs.mode == "custom" {
                        Section("自己排的顺序") {
                            ForEach(prefs.order.indices.map { VoiceFormatRow(index: $0, kind: prefs.order[$0]) }) { row in
                                HStack(spacing: 12) {
                                    Text("\(row.index + 1)")
                                        .font(.system(size: 13, weight: .semibold))
                                        .foregroundStyle(TF.ink3)
                                        .frame(width: 18)
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(Self.meta[row.kind]?.name ?? row.kind)
                                            .font(.system(size: 15, weight: .medium))
                                            .foregroundStyle(TF.ink)
                                        if let desc = Self.meta[row.kind]?.desc {
                                            Text(desc)
                                                .font(.system(size: 12))
                                                .foregroundStyle(TF.ink3)
                                        }
                                    }
                                    Spacer(minLength: 8)
                                    Button {
                                        Task { await move(row.index, by: -1) }
                                    } label: {
                                        Image(systemName: "arrow.up")
                                    }
                                    .buttonStyle(.borderless)
                                    .disabled(busy || row.index == 0)

                                    Button {
                                        Task { await move(row.index, by: 1) }
                                    } label: {
                                        Image(systemName: "arrow.down")
                                    }
                                    .buttonStyle(.borderless)
                                    .disabled(busy || row.index == prefs.order.count - 1)
                                }
                                .padding(.vertical, 2)
                            }
                        }
                    }

                    if let speakers = prefs.mp3Speakers, !speakers.isEmpty {
                        Section {
                            Text("以下音箱会转为 MP3 播放，始终优先放现成的 MP3，不受这项影响：\(speakers.map(\.name).joined(separator: "、"))。")
                                .font(.system(size: 12))
                                .foregroundStyle(TF.ink3)
                        }
                    }
                } else {
                    HStack { ProgressView().tint(TF.ink); Text("正在读取…").foregroundStyle(TF.ink3) }
                }
            }
            .tfScheme()
            .task { await load() }
        }
    }

    private func load() async {
        do {
            prefs = try await APIClient.shared.voiceFormatPrefs()
        } catch {
            errorText = tfMessage(of: error)
        }
    }

    private func move(_ index: Int, by delta: Int) async {
        guard let prefs else { return }
        let target = index + delta
        guard target >= 0, target < prefs.order.count else { return }
        var order = prefs.order
        order.swapAt(index, target)
        await save(mode: "custom", order: order)
    }

    private func save(mode: String?, order: [String]?) async {
        busy = true
        errorText = nil
        defer { busy = false }
        do {
            prefs = try await APIClient.shared.setVoiceFormatPrefs(mode: mode, order: order)
        } catch {
            errorText = tfMessage(of: error)
        }
    }
}
