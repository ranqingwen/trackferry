import SwiftUI

// MARK: - 写回服务端的形状

/// 服务端 aimode.Config 的可写形状。字段一个都不能多（readJSON 开了 DisallowUnknownFields），
/// 也一个都不能少：整份存回去。
struct AIProviderWrite: Encodable {
    var kind: String
    var url: String
    var model: String
    /// 留空表示「不换密钥」；服务端看到 hasKey 且地址没变就沿用旧的。
    var key: String
    var hasKey: Bool
}

struct AIVoiceWrite: Encodable {
    var kind: String
    var url: String
    var model: String
    var key: String
    var hasKey: Bool
    var voice: String
    var style: String
}

struct AIDeviceWrite: Encodable {
    var id: String
    var continuous: Bool
}

struct AIConfigWrite: Encodable {
    var enabled: Bool
    var phrase: String
    var triggers: [String]
    var identity: String
    var prompt: String
    var waitCue: Bool
    var musicSkill: Bool
    var chat: AIProviderWrite
    var speech: AIVoiceWrite
    var fallback: String
    var devices: [AIDeviceWrite]
}

private func tfAIMessage(of error: Error) -> String {
    (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
}

// MARK: - 编辑

/// 改 AI 模式的配置。整份存回去，所以每一项都要带上现在的值。
struct AIModeEditView: View {

    let config: AIConfig
    /// 存好了：把服务端返回的新状态交回去。
    let onSaved: (AIState) -> Void

    @Environment(\.dismiss) private var dismiss

    @State private var enabled = false
    @State private var phrase = ""
    @State private var triggersText = ""
    @State private var identity = ""
    @State private var prompt = ""
    @State private var waitCue = true
    @State private var musicSkill = true
    @State private var fallback = ""

    @State private var chatKind = "responses"
    @State private var chatURL = ""
    @State private var chatModel = ""
    @State private var chatKey = ""
    @State private var chatHasKey = false

    @State private var speechKind = "xiaoai"
    @State private var speechURL = ""
    @State private var speechModel = ""
    @State private var speechVoice = ""
    @State private var speechStyle = ""
    @State private var speechKey = ""
    @State private var speechHasKey = false

    /// 选中的音箱 id → 是不是连续对话。
    @State private var picked: [String: Bool] = [:]
    @State private var devices: [QualityDevice] = []
    @State private var busy = false
    @State private var errorText: String?

    private static let chatKinds = ["responses", "chat", "gemini", "mimo", "mimo-chat"]
    private static let speechKinds = ["xiaoai", "speech", "mimo", "azure", "volc", "minimax"]

    var body: some View {
        NavigationStack {
            Form {
                if let errorText {
                    Section {
                        Text(errorText)
                            .font(.system(size: 13))
                            .foregroundStyle(TF.bad)
                    }
                }

                Section("开关") {
                    Toggle("启用 AI 模式", isOn: $enabled)
                        .tint(TF.teal)
                    TextField("唤醒词", text: $phrase)
                    TextField("触发词，用逗号隔开", text: $triggersText)
                    Toggle("会选歌", isOn: $musicSkill)
                        .tint(TF.teal)
                    Toggle("等待提示音", isOn: $waitCue)
                        .tint(TF.teal)
                }

                Section("人设") {
                    TextField("身份", text: $identity)
                    TextField("说话的要求", text: $prompt, axis: .vertical)
                        .lineLimit(3...8)
                }

                Section("问答模型") {
                    Picker("类型", selection: $chatKind) {
                        ForEach(Self.chatKinds, id: \.self) { Text($0).tag($0) }
                    }
                    TextField("地址", text: $chatURL)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .keyboardType(.URL)
                    TextField("模型", text: $chatModel)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    SecureField(chatHasKey ? "已存，留空就不换" : "密钥", text: $chatKey)
                }

                Section("语音") {
                    Picker("类型", selection: $speechKind) {
                        ForEach(Self.speechKinds, id: \.self) { Text($0).tag($0) }
                    }
                    TextField("地址", text: $speechURL)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .keyboardType(.URL)
                    TextField("模型", text: $speechModel)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    TextField("音色", text: $speechVoice)
                    TextField("风格", text: $speechStyle)
                    SecureField(speechHasKey ? "已存，留空就不换" : "密钥", text: $speechKey)
                    Picker("备用声音", selection: $fallback) {
                        Text("不用").tag("")
                        Text("小爱").tag("xiaoai")
                    }
                }

                Section {
                    ForEach(devices) { device in
                        Toggle(isOn: Binding(
                            get: { picked[device.deviceId] != nil },
                            set: { value in
                                if value { picked[device.deviceId] = picked[device.deviceId] ?? false }
                                else { picked[device.deviceId] = nil }
                            }
                        )) {
                            Text(device.title)
                        }
                        .tint(TF.teal)

                        if picked[device.deviceId] != nil {
                            Toggle("连续对话", isOn: Binding(
                                get: { picked[device.deviceId] ?? false },
                                set: { value in picked[device.deviceId] = value }
                            ))
                            .tint(TF.teal)
                            .padding(.leading, 18)
                        }
                    }
                    if devices.isEmpty {
                        Text("没有可用的音箱。")
                            .font(.system(size: 14))
                            .foregroundStyle(TF.ink3)
                    }
                } header: {
                    Text("音箱")
                } footer: {
                    Text("启用时至少要选一台设为观察或接管的音箱。")
                }
            }
            .navigationTitle("改 AI 模式")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("保存") { Task { await save() } }
                        .disabled(busy)
                }
            }
            .preferredColorScheme(.dark)
            .task { await prepare() }
        }
    }

    // MARK: 准备

    private func prepare() async {
        enabled = config.enabled ?? false
        phrase = config.phrase ?? ""
        triggersText = (config.triggers ?? []).joined(separator: "，")
        identity = config.identity ?? ""
        prompt = config.prompt ?? ""
        waitCue = config.waitCue ?? true
        musicSkill = config.musicSkill ?? true
        fallback = config.fallback ?? ""

        chatKind = config.chat?.kind ?? "responses"
        chatURL = config.chat?.url ?? ""
        chatModel = config.chat?.model ?? ""
        chatHasKey = config.chat?.hasKey ?? false

        speechKind = config.speech?.kind ?? "xiaoai"
        speechURL = config.speech?.url ?? ""
        speechModel = config.speech?.model ?? ""
        speechVoice = config.speech?.voice ?? ""
        speechStyle = config.speech?.style ?? ""
        speechHasKey = config.speech?.hasKey ?? false

        var pickedNow: [String: Bool] = [:]
        for device in config.devices ?? [] { pickedNow[device.id] = device.continuous ?? false }
        picked = pickedNow

        let all = (try? await APIClient.shared.qualityDevices()) ?? []
        devices = all.filter { $0.inAccount && $0.mode != "off" }
        // 已经选上、但现在不在可用列表里的（音箱离线或被关掉），也照原样留着，别把配置弄丢。
        let known = Set(devices.map(\.deviceId))
        for id in pickedNow.keys where !known.contains(id) {
            devices.append(nilDevice(id))
        }
    }

    /// 一台已经不在可用列表里的音箱：只保留 id，名字就写 id。
    private func nilDevice(_ id: String) -> QualityDevice {
        QualityDevice(
            deviceId: id,
            name: id,
            alias: nil,
            hardware: nil,
            model: nil,
            inAccount: false,
            mode: "off",
            mp3: false,
            canMp3: false,
            serverMp3: false,
            notes: nil
        )
    }

    // MARK: 保存

    private func save() async {
        busy = true
        errorText = nil
        defer { busy = false }

        let triggers = triggersText
            .split(whereSeparator: { $0 == "，" || $0 == "," || $0 == "、" || $0 == " " })
            .map { String($0).trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }

        let body = AIConfigWrite(
            enabled: enabled,
            phrase: phrase.trimmingCharacters(in: .whitespaces),
            triggers: triggers,
            identity: identity,
            prompt: prompt,
            waitCue: waitCue,
            musicSkill: musicSkill,
            chat: AIProviderWrite(
                kind: chatKind,
                url: chatURL.trimmingCharacters(in: .whitespaces),
                model: chatModel.trimmingCharacters(in: .whitespaces),
                key: chatKey.trimmingCharacters(in: .whitespaces),
                hasKey: chatHasKey
            ),
            speech: AIVoiceWrite(
                kind: speechKind,
                url: speechURL.trimmingCharacters(in: .whitespaces),
                model: speechModel.trimmingCharacters(in: .whitespaces),
                key: speechKey.trimmingCharacters(in: .whitespaces),
                hasKey: speechHasKey,
                voice: speechVoice.trimmingCharacters(in: .whitespaces),
                style: speechStyle.trimmingCharacters(in: .whitespaces)
            ),
            fallback: fallback,
            devices: picked.map { AIDeviceWrite(id: $0.key, continuous: $0.value) }
        )

        do {
            let state = try await APIClient.shared.saveAI(body)
            onSaved(state)
            dismiss()
        } catch {
            errorText = tfAIMessage(of: error)
        }
    }
}
