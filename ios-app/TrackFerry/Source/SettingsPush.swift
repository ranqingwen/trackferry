import SwiftUI
import UIKit

// MARK: - 模型

/// 推送音频的设置（服务端 pushConfig）。字段名跟服务端一一对应，
/// 多一个字段服务端都会拒（readJSON 开了 DisallowUnknownFields）。
struct PushConfig: Codable, Hashable {
    var enabled: Bool
    /// 空 = 所有连着的音箱。
    var speakers: [String]
    /// 插播时的音量上限；0 = 不限。
    var maxVolume: Int
    /// 免打扰开始（NAS 的时间，"HH:mm"）；空 = 不设免打扰。
    var quietFrom: String
    var quietTo: String
    /// 允许被拉取的内网地址，host:port。
    var hosts: [String]

    static let empty = PushConfig(enabled: false, speakers: [], maxVolume: 0, quietFrom: "", quietTo: "", hosts: [])
}

/// NAS 的时钟（服务端 nasClock）。
struct PushClock: Decodable {
    let zone: String?
    /// 相对 UTC 往东多少分钟。
    let offsetMin: Int
    let nowMs: Int64?
}

/// 推送音频的状态：设置 + 有没有令牌 + NAS 的时钟。
struct PushStatus: Decodable {
    let enabled: Bool
    let speakers: [String]
    let maxVolume: Int
    let quietFrom: String
    let quietTo: String
    let hosts: [String]
    let hasToken: Bool
    let clock: PushClock?

    var config: PushConfig {
        PushConfig(
            enabled: enabled,
            speakers: speakers,
            maxVolume: maxVolume,
            quietFrom: quietFrom,
            quietTo: quietTo,
            hosts: hosts
        )
    }
}

private func tfPushMessage(of error: Error) -> String {
    (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
}

private let tfPushDay = 24 * 60

/// "HH:mm" → 当天第几分钟；解析不了返回 nil。
private func tfPushMinutes(_ text: String) -> Int? {
    let parts = text.split(separator: ":")
    guard parts.count == 2, let h = Int(parts[0]), let m = Int(parts[1]),
          (0...23).contains(h), (0...59).contains(m) else { return nil }
    return h * 60 + m
}

private func tfPushClock(_ minutes: Int) -> String {
    let m = ((minutes % tfPushDay) + tfPushDay) % tfPushDay
    return String(format: "%02d:%02d", m / 60, m % 60)
}

// MARK: - 推送音频

/// 推送音频：让别的程序把一个音频网址推到音箱上播（提醒、门铃、播客）。
struct PushAudioView: View {

    @State private var status: PushStatus?
    @State private var form = PushConfig.empty
    @State private var speakers: [AnnounceSpeaker] = []
    @State private var token: String?
    @State private var askingToken = false
    @State private var hostInput = ""
    @State private var mode = "interrupt"
    @State private var copied = ""
    @State private var busy = false
    @State private var errorText: String?

    private var address: String {
        (APIClient.shared.config?.baseURL ?? "") + "/api/push"
    }

    /// 这台设备和 NAS 的时区差（分钟）：NAS 的时间 + 它 = 本机时间。
    private var shift: Int {
        let here = TimeZone.current.secondsFromGMT() / 60
        return here - (status?.clock?.offsetMin ?? here)
    }

    var body: some View {
        List {
            if let errorText {
                Text(errorText)
                    .font(.system(size: 13))
                    .foregroundStyle(TF.bad)
            }
            if status != nil {
                Section {
                    Toggle("启用推送音频", isOn: Binding(
                        get: { form.enabled },
                        set: { value in Task { await save(PushConfig.changing(enabled: value)) } }
                    ))
                    .tint(TF.teal)
                    .disabled(busy)
                } footer: {
                    Text("让别的程序把一个音频网址推到音箱上播，比如提醒、门铃、播客。")
                }

                if form.enabled {
                    addressSection
                    tokenSection
                    if !speakers.isEmpty { speakerSection }
                    volumeSection
                    quietSection
                    hostsSection
                    howSection
                }
            } else {
                HStack { ProgressView().tint(TF.ink); Text("正在读取…").foregroundStyle(TF.ink3) }
            }
        }
        .navigationTitle("推送音频")
        .navigationBarTitleDisplayMode(.inline)
        .preferredColorScheme(.dark)
        .task { await load() }
    }

    // MARK: 推送地址与令牌

    private var addressSection: some View {
        Section("推送地址") {
            HStack {
                Text(address)
                    .font(.system(size: 12, design: .monospaced))
                    .foregroundStyle(TF.ink)
                    .textSelection(.enabled)
                Spacer(minLength: 8)
                copyButton("address", address)
            }
        }
    }

    private var tokenSection: some View {
        Section {
            if let token {
                HStack {
                    Text(token)
                        .font(.system(size: 12, design: .monospaced))
                        .foregroundStyle(TF.ink)
                        .textSelection(.enabled)
                    Spacer(minLength: 8)
                    copyButton("token", token)
                }
                Text("新令牌，只显示这一次。")
                    .font(.system(size: 12))
                    .foregroundStyle(TF.ink3)
            } else if askingToken {
                Text("换新后旧令牌立即失效，用它的程序都要重新填。")
                    .font(.system(size: 12))
                    .foregroundStyle(TF.ink3)
                HStack {
                    Button("取消") { askingToken = false }
                    Spacer()
                    Button("换新", role: .destructive) { Task { await newToken() } }
                        .disabled(busy)
                }
            } else {
                HStack {
                    Text(status?.hasToken == true ? "tfpush_••••••••" : "还没有生成")
                        .font(.system(size: 12, design: .monospaced))
                        .foregroundStyle(TF.ink2)
                    Spacer(minLength: 8)
                    Button(status?.hasToken == true ? "换新" : "生成") {
                        if status?.hasToken == true { askingToken = true } else { Task { await newToken() } }
                    }
                    .disabled(busy)
                }
            }
        } header: {
            Text("令牌")
        } footer: {
            Text("令牌只能推音频，看不到也改不了别的东西。")
        }
    }

    // MARK: 音箱

    private var speakerSection: some View {
        Section {
            ForEach(speakers) { speaker in
                Button {
                    Task { await flip(speaker) }
                } label: {
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(speaker.name)
                                .font(.system(size: 15, weight: .medium))
                                .foregroundStyle(TF.ink)
                            Text(has(speaker) ? "可以推" : "不接收")
                                .font(.system(size: 12))
                                .foregroundStyle(TF.ink3)
                        }
                        Spacer(minLength: 8)
                        Image(systemName: has(speaker) ? "checkmark.circle.fill" : "circle")
                            .foregroundStyle(has(speaker) ? TF.teal : TF.ink3)
                    }
                }
                .buttonStyle(.plain)
                .disabled(busy)
            }
            if !form.speakers.isEmpty {
                Button("全选") { Task { await save(PushConfig.changing(speakers: [])) } }
                    .disabled(busy)
            }
        } header: {
            Text("能推到的音箱")
        } footer: {
            Text(form.speakers.isEmpty ? "全部，以后新添的也算。" : "只推给勾上的这几台。")
        }
    }

    private func has(_ speaker: AnnounceSpeaker) -> Bool {
        form.speakers.isEmpty || form.speakers.contains(speaker.id)
    }

    private func flip(_ speaker: AnnounceSpeaker) async {
        let now = speakers.filter { $0.id == speaker.id ? !has($0) : has($0) }.map(\.id)
        guard !now.isEmpty else {
            errorText = "至少留一台音箱；不想再收推送就关掉上面的开关"
            return
        }
        await save(PushConfig.changing(speakers: now.count == speakers.count ? [] : now))
    }

    // MARK: 音量上限

    private var volumeSection: some View {
        Section {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text("插播音量上限")
                    Spacer()
                    Text(form.maxVolume == 0 ? "不限" : "\(form.maxVolume)")
                        .foregroundStyle(TF.ink2)
                }
                Slider(
                    value: Binding(
                        get: { Double(form.maxVolume == 0 ? 100 : form.maxVolume) },
                        set: { form.maxVolume = Int($0.rounded()) % 100 }
                    ),
                    in: 5...100,
                    step: 5,
                    onEditingChanged: { editing in
                        if !editing { Task { await save(PushConfig.changing(maxVolume: form.maxVolume)) } }
                    }
                )
                .tint(TF.teal)
            }
        } footer: {
            Text("推送的一方要求再响，也不会超过这里。拉到最右是不限。")
        }
    }

    // MARK: 免打扰

    private var quietSection: some View {
        Section {
            Toggle("免打扰", isOn: Binding(
                get: { !form.quietFrom.isEmpty },
                set: { on in
                    Task {
                        await save(PushConfig.changing(
                            quietFrom: on ? nasTime("23:00") : "",
                            quietTo: on ? nasTime("07:00") : ""
                        ))
                    }
                }
            ))
            .tint(TF.teal)
            .disabled(busy)

            if !form.quietFrom.isEmpty {
                DatePicker(
                    "开始",
                    selection: Binding(
                        get: { date(fromLocal: form.quietFrom) },
                        set: { value in
                            Task { await save(PushConfig.changing(quietFrom: nasTime(clock(from: value)))) }
                        }
                    ),
                    displayedComponents: .hourAndMinute
                )
                DatePicker(
                    "结束",
                    selection: Binding(
                        get: { date(fromLocal: form.quietTo) },
                        set: { value in
                            Task { await save(PushConfig.changing(quietTo: nasTime(clock(from: value)))) }
                        }
                    ),
                    displayedComponents: .hourAndMinute
                )
            }
        } footer: {
            if form.quietFrom.isEmpty {
                Text("打开后可以选一段时间，这段时间里的推送一律不播。")
            } else if shift != 0 {
                Text("按你这台设备的时间填。NAS 不在你这个时区，会存成它的 \(form.quietFrom)–\(form.quietTo) 执行。")
            } else {
                Text("这段时间里的推送一律不播。")
            }
        }
    }

    /// NAS 的 "HH:mm" → 本机时间。
    private func localTime(_ nas: String) -> String {
        guard let m = tfPushMinutes(nas) else { return nas }
        return tfPushClock(m + shift)
    }

    /// 本机时间 → NAS 的 "HH:mm"。
    private func nasTime(_ here: String) -> String {
        guard let m = tfPushMinutes(here) else { return here }
        return tfPushClock(m - shift)
    }

    private func date(fromLocal text: String) -> Date {
        let minutes = tfPushMinutes(localTime(text)) ?? 0
        var components = Calendar.current.dateComponents([.year, .month, .day], from: Date())
        components.hour = minutes / 60
        components.minute = minutes % 60
        return Calendar.current.date(from: components) ?? Date()
    }

    private func clock(from date: Date) -> String {
        let parts = Calendar.current.dateComponents([.hour, .minute], from: date)
        return tfPushClock((parts.hour ?? 0) * 60 + (parts.minute ?? 0))
    }

    // MARK: 内网地址

    private var hostsSection: some View {
        Section {
            ForEach(form.hosts, id: \.self) { host in
                HStack {
                    Text(host)
                        .font(.system(size: 13, design: .monospaced))
                        .foregroundStyle(TF.ink)
                    Spacer(minLength: 8)
                    Button {
                        Task { await save(PushConfig.changing(hosts: form.hosts.filter { $0 != host })) }
                    } label: {
                        Image(systemName: "xmark.circle")
                            .foregroundStyle(TF.ink3)
                    }
                    .buttonStyle(.plain)
                    .disabled(busy)
                }
            }
            HStack {
                TextField("地址和端口，如 192.168.1.10:8123", text: $hostInput)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .font(.system(size: 14))
                Button("添加") { Task { await addHosts() } }
                    .disabled(hostInput.trimmingCharacters(in: .whitespaces).isEmpty || busy)
            }
        } header: {
            Text("允许的内网地址")
        } footer: {
            Text("公网上的音频可以直接推。音频放在家里的设备上，要先把它的地址和端口加进来，免得有人借推送打探家里的网络。")
        }
    }

    private func addHosts() async {
        let more = hostInput.split(whereSeparator: { $0 == " " || $0 == "," || $0 == "，" }).map(String.init)
        guard !more.isEmpty else { return }
        var next = form.hosts
        for host in more where !next.contains(host) { next.append(host) }
        hostInput = ""
        await save(PushConfig.changing(hosts: next))
    }

    // MARK: 怎么推

    private var howSection: some View {
        Section("怎么推") {
            Picker("播放方式", selection: $mode) {
                Text("插播").tag("interrupt")
                Text("像放歌一样").tag("play")
            }
            .pickerStyle(.segmented)

            Text(example)
                .font(.system(size: 11, design: .monospaced))
                .foregroundStyle(TF.ink2)
                .textSelection(.enabled)
            HStack {
                Text(mode == "play" ? "从头播到尾，会换掉正在放的歌" : "先停下正在放的歌，播完接着放")
                    .font(.system(size: 12))
                    .foregroundStyle(TF.ink3)
                Spacer(minLength: 8)
                copyButton("example", example)
            }
        }
    }

    private var example: String {
        let speakerName = speakers.first(where: has)?.name ?? "音箱名字"
        let title = mode == "play" ? "早间播客" : "门铃"
        let url = mode == "play" ? "https://example.com/news.mp3" : "https://example.com/ding.mp3"
        let body = "{\"speakers\":[\"\(speakerName)\"],\"url\":\"\(url)\",\"title\":\"\(title)\",\"mode\":\"\(mode)\"}"
        return "curl \(address) -H \"Authorization: Bearer \(token ?? "你的令牌")\" -H \"Content-Type: application/json\" -d '\(body)'"
    }

    // MARK: 小工具

    private func copyButton(_ what: String, _ text: String) -> some View {
        Button {
            UIPasteboard.general.string = text
            copied = what
            Task {
                try? await Task.sleep(nanoseconds: 1_600_000_000)
                if copied == what { copied = "" }
            }
        } label: {
            Text(copied == what ? "已复制" : "复制")
                .font(.system(size: 13))
        }
        .buttonStyle(.plain)
        .foregroundStyle(TF.teal)
    }

    // MARK: 读写

    private func load() async {
        do {
            let state = try await APIClient.shared.pushSettings()
            status = state
            form = state.config
        } catch {
            errorText = tfPushMessage(of: error)
        }
        speakers = (try? await APIClient.shared.announceTargets().speakers) ?? []
    }

    /// 改一项就整份存回去（服务端只接受整份），存完用返回的状态对齐。
    private func save(_ change: PushConfig) async {
        var next = form
        next.enabled = change.enabled ?? next.enabled
        next.speakers = change.speakers ?? next.speakers
        next.maxVolume = change.maxVolume ?? next.maxVolume
        next.quietFrom = change.quietFrom ?? next.quietFrom
        next.quietTo = change.quietTo ?? next.quietTo
        next.hosts = change.hosts ?? next.hosts

        busy = true
        errorText = nil
        defer { busy = false }
        do {
            let state = try await APIClient.shared.savePush(next)
            status = state
            form = state.config
            if !state.enabled { token = nil }
        } catch {
            errorText = tfPushMessage(of: error)
        }
    }

    private func newToken() async {
        busy = true
        errorText = nil
        defer { busy = false }
        do {
            token = try await APIClient.shared.newPushToken()
            askingToken = false
            status = try await APIClient.shared.pushSettings()
        } catch {
            errorText = tfPushMessage(of: error)
        }
    }
}

// MARK: - 只改一项的构造器

private extension PushConfig {
    /// 只给要改的那一项，其余传 nil（表示「不动」）。省得每个调用点把整份抄一遍。
    static func changing(
        enabled: Bool? = nil,
        speakers: [String]? = nil,
        maxVolume: Int? = nil,
        quietFrom: String? = nil,
        quietTo: String? = nil,
        hosts: [String]? = nil
    ) -> PushConfig {
        PushConfig(
            enabled: enabled ?? false
            speakers: speakers ?? [],
            maxVolume: maxVolume ?? 0,
            quietFrom: quietFrom ?? "",
            quietTo: quietTo ?? "",
            hosts: hosts ?? []
        )
    }
}
