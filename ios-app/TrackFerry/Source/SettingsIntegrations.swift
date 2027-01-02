import SwiftUI

// MARK: - 模型

/// 一套内置品牌形象。
struct BrandPreset: Decodable, Identifiable, Hashable {
    let id: String
    let name: String
    let note: String
    /// `swim` / `float` / `pulse`。
    let motion: String
}

/// 界面形象（服务端 `brandView`）。
struct BrandState: Decodable {
    let preset: String
    let custom: Bool
    let version: Int64
    let imageUrl: String?
    let markUrl: String?
    let presets: [BrandPreset]
}

/// Home Assistant 接口的状态。
struct HomeState: Decodable {
    let enabled: Bool
    let hasToken: Bool
    /// 当前连着的客户端数。
    let connected: Int?
}

/// 一个事件推送地址（服务端 `hookView`）。
struct HookItem: Decodable, Identifiable, Hashable {
    let id: String
    let url: String?
    /// 只有通用 Webhook 才会给。
    let secret: String?
    let events: [String]
    let on: Bool
    let provider: String
    let name: String?
    let target: String?
    let keyword: String?
    let hasSigningSecret: Bool?

    var title: String {
        if let name, !name.isEmpty { return name }
        return HookProvider(rawValue: provider)?.label ?? provider
    }
}

/// 推送类型。
enum HookProvider: String, CaseIterable {
    case generic
    case dingtalk
    case feishu
    case wecom
    case slack
    case discord
    case telegram

    var label: String {
        switch self {
        case .generic: return "通用 Webhook"
        case .dingtalk: return "钉钉"
        case .feishu: return "飞书"
        case .wecom: return "企业微信"
        case .slack: return "Slack"
        case .discord: return "Discord"
        case .telegram: return "Telegram"
        }
    }
}

/// 一次发送的结果（服务端 `hooks.Result`）。
struct HookResult: Decodable, Hashable {
    let atMs: Int64?
    let hook: String?
    let url: String?
    let event: String?
    let ok: Bool
    let status: Int?
    let error: String?
    let tries: Int?
    let cancelled: Bool?
}

struct HooksResponse: Decodable {
    let hooks: [HookItem]
    /// 可以勾选的事件。
    let events: [String]
    let results: [HookResult]
    let last: [String: HookResult]?
    /// 签名头名字。
    let header: String?
}

private func tfIntegrationMessage(of error: Error) -> String {
    (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
}

/// 事件代号 → 中文。
private func tfEventLabel(_ event: String) -> String {
    switch event {
    case "song.started": return "开始放歌"
    case "song.finished": return "放完一首"
    case "song.failed": return "放不出来"
    case "song.missing": return "找不到歌"
    case "song.played": return "听过的歌"
    case "command": return "语音口令"
    case "list.synced": return "歌单同步好了"
    case "list.sync_failed": return "歌单同步失败"
    case "test": return "试发"
    default: return event
    }
}

// MARK: - 界面形象

/// 界面形象：登录页和首页那套插画用哪一套。
struct BrandSettingsView: View {

    @State private var state: BrandState?
    @State private var busy = false
    @State private var errorText: String?

    var body: some View {
        TFSubPage(title: "界面形象") {
            List {
                if let errorText {
                    Text(errorText)
                        .font(.system(size: 13))
                        .foregroundStyle(TF.bad)
                }
                if let state {
                    Section {
                        ForEach(state.presets) { preset in
                            Button {
                                Task { await pick(preset.id) }
                            } label: {
                                HStack(spacing: 12) {
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(preset.name)
                                            .font(.system(size: 15, weight: .medium))
                                            .foregroundStyle(TF.ink)
                                        Text(preset.note)
                                            .font(.system(size: 12))
                                            .foregroundStyle(TF.ink3)
                                    }
                                    Spacer(minLength: 8)
                                    if busy && state.preset == preset.id {
                                        ProgressView().tint(TF.ink).scaleEffect(0.7)
                                    } else {
                                        Image(systemName: state.preset == preset.id ? "checkmark.circle.fill" : "circle")
                                            .foregroundStyle(state.preset == preset.id ? TF.teal : TF.ink3)
                                    }
                                }
                                .padding(.vertical, 2)
                            }
                            .buttonStyle(.plain)
                            .disabled(busy)
                        }
                    } footer: {
                        Text("换了自己上传的图片要去网页端上传；这里只切换内置的八套。")
                    }

                    if state.custom {
                        Section {
                            Button(role: .destructive) {
                                Task { await dropCustom() }
                            } label: {
                                Text("删掉自己上传的图片")
                            }
                            .disabled(busy)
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
            let value = try await APIClient.shared.brandState()
            state = value
            BrandStore.shared.adopt(value)
        } catch {
            errorText = tfIntegrationMessage(of: error)
        }
    }

    private func pick(_ id: String) async {
        guard state?.preset != id else { return }
        busy = true
        errorText = nil
        defer { busy = false }
        do {
            let value = try await APIClient.shared.saveBrandPreset(id)
            state = value
            BrandStore.shared.adopt(value)
        } catch {
            errorText = tfIntegrationMessage(of: error)
        }
    }

    private func dropCustom() async {
        busy = true
        errorText = nil
        defer { busy = false }
        do {
            let value = try await APIClient.shared.deleteBrandImage()
            state = value
            BrandStore.shared.adopt(value)
        } catch {
            errorText = tfIntegrationMessage(of: error)
        }
    }
}

// MARK: - Home Assistant

/// Home Assistant：给智能家居开一个只读/控制用的接口。
struct HomeAssistantView: View {

    @State private var state: HomeState?
    @State private var token: String?
    @State private var busy = false
    @State private var errorText: String?

    var body: some View {
        TFSubPage(title: "Home Assistant") {
            List {
                if let errorText {
                    Text(errorText)
                        .font(.system(size: 13))
                        .foregroundStyle(TF.bad)
                }
                if let state {
                    Section {
                        Toggle("打开接口", isOn: Binding(
                            get: { state.enabled },
                            set: { value in Task { await setEnabled(value) } }
                        ))
                        .tint(TF.teal)
                        .disabled(busy)
                        LabeledContent("令牌", value: state.hasToken ? "已生成" : "还没生成")
                        LabeledContent("连着的客户端", value: "\(state.connected ?? 0)")
                    } footer: {
                        Text("接口在 /api/ha/ 下，用自己的令牌，只开它，不开别的。")
                    }

                    Section("令牌") {
                        Button {
                            Task { await newToken() }
                        } label: {
                            Text(state.hasToken ? "换一枚新令牌" : "生成令牌")
                        }
                        .disabled(busy)
                        if let token {
                            Text(token)
                                .font(.system(size: 12, design: .monospaced))
                                .foregroundStyle(TF.ink)
                                .textSelection(.enabled)
                            Text("只显示这一次，服务端只存它的哈希。旧令牌立刻作废。")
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
            state = try await APIClient.shared.homeState()
        } catch {
            errorText = tfIntegrationMessage(of: error)
        }
    }

    private func setEnabled(_ on: Bool) async {
        busy = true
        errorText = nil
        defer { busy = false }
        do {
            state = try await APIClient.shared.setHomeEnabled(on)
        } catch {
            errorText = tfIntegrationMessage(of: error)
        }
    }

    private func newToken() async {
        busy = true
        errorText = nil
        defer { busy = false }
        do {
            token = try await APIClient.shared.newHomeToken()
            await load()
        } catch {
            errorText = tfIntegrationMessage(of: error)
        }
    }
}

// MARK: - 事件推送

/// 事件推送：把「放了什么歌、哪句口令、歌单同步好了」POST 给你自己的地址。
struct HooksView: View {

    @State private var response: HooksResponse?
    @State private var busy = false
    @State private var errorText: String?
    @State private var feedback: String?
    @State private var showAdd = false

    var body: some View {
        TFSubPage(title: "事件推送") {
            Button {
                showAdd = true
            } label: {
                Image(systemName: "plus")
            }
            .disabled(busy)
        } content: {
            List {
                if let errorText {
                    Text(errorText)
                        .font(.system(size: 13))
                        .foregroundStyle(TF.bad)
                }
                if let feedback {
                    Text(feedback)
                        .font(.system(size: 13))
                        .foregroundStyle(TF.ink2)
                }
                if let response {
                    if response.hooks.isEmpty {
                        Text("还没有推送地址。右上角加一个。")
                            .foregroundStyle(TF.ink3)
                    }
                    ForEach(response.hooks) { hook in
                        HookRow(hook: hook, last: response.last?[hook.id], onToggle: { value in
                            Task { await toggle(hook, on: value) }
                        }, onTry: {
                            Task { await trySend(hook) }
                        }, onDelete: {
                            Task { await remove(hook) }
                        })
                    }

                    if let header = response.header, !header.isEmpty {
                        Section {
                            Text("通用 Webhook 会带一个 \(header) 头：sha256= 加上请求体的 HMAC-SHA256（十六进制），密钥就是这个地址自己的 secret。")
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
            .sheet(isPresented: $showAdd) {
                HookEditor(events: response?.events ?? []) { await load() }
            }
        }
    }

    private func load() async {
        do {
            response = try await APIClient.shared.hooksState()
        } catch {
            errorText = tfIntegrationMessage(of: error)
        }
    }

    private func toggle(_ hook: HookItem, on: Bool) async {
        busy = true
        errorText = nil
        feedback = nil
        defer { busy = false }
        do {
            _ = try await APIClient.shared.saveHook(
                id: hook.id, url: hook.url ?? "", provider: hook.provider,
                name: hook.name ?? "", keyword: hook.keyword ?? "", events: hook.events, on: on
            )
            await load()
        } catch {
            errorText = tfIntegrationMessage(of: error)
        }
    }

    private func trySend(_ hook: HookItem) async {
        busy = true
        errorText = nil
        feedback = nil
        defer { busy = false }
        do {
            let result = try await APIClient.shared.tryHook(id: hook.id)
            if result.ok {
                feedback = hook.provider == "generic"
                    ? "接收端返回 HTTP \(result.status ?? 200)"
                    : "\(HookProvider(rawValue: hook.provider)?.label ?? "对方") 已接收"
            } else {
                feedback = "没发成：\(result.error ?? "HTTP \(result.status ?? 0)")"
            }
            await load()
        } catch {
            errorText = tfIntegrationMessage(of: error)
        }
    }

    private func remove(_ hook: HookItem) async {
        busy = true
        errorText = nil
        feedback = nil
        defer { busy = false }
        do {
            try await APIClient.shared.deleteHook(id: hook.id)
            await load()
        } catch {
            errorText = tfIntegrationMessage(of: error)
        }
    }
}

/// 一个推送地址的列表行。
private struct HookRow: View {

    let hook: HookItem
    let last: HookResult?
    let onToggle: (Bool) -> Void
    let onTry: () -> Void
    let onDelete: () -> Void

    @State private var confirmDelete = false

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(hook.title)
                        .font(.system(size: 15, weight: .medium))
                        .foregroundStyle(TF.ink)
                    Text(hook.url ?? hook.target ?? "")
                        .font(.system(size: 11))
                        .foregroundStyle(TF.ink3)
                        .lineLimit(1)
                }
                Spacer(minLength: 8)
                Toggle("", isOn: Binding(get: { hook.on }, set: { onToggle($0) }))
                    .labelsHidden()
                    .tint(TF.teal)
            }
            if !hook.events.isEmpty {
                Text(hook.events.map(tfEventLabel).joined(separator: "、"))
                    .font(.system(size: 12))
                    .foregroundStyle(TF.ink2)
            }
            if let last {
                Text(last.ok
                     ? "上次试发成功（\(tfEventLabel(last.event ?? ""))）"
                     : "上次没发成：\(last.error ?? "HTTP \(last.status ?? 0)")")
                    .font(.system(size: 12))
                    .foregroundStyle(last.ok ? TF.ink3 : TF.bad)
            }
            if let secret = hook.secret, !secret.isEmpty {
                Text("secret：\(secret)")
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundStyle(TF.ink3)
                    .textSelection(.enabled)
            }
            HStack(spacing: 16) {
                Button("试发一下", action: onTry)
                    .font(.system(size: 13))
                Button("删除", role: .destructive) { confirmDelete = true }
                    .font(.system(size: 13))
            }
            .buttonStyle(.borderless)
            .padding(.top, 2)
        }
        .padding(.vertical, 4)
        .confirmationDialog("删掉这个推送地址？", isPresented: $confirmDelete, titleVisibility: .visible) {
            Button("删除", role: .destructive, action: onDelete)
            Button("取消", role: .cancel) {}
        }
    }
}

/// 新建一个通用 Webhook。
private struct HookEditor: View {

    let events: [String]
    let onSaved: () async -> Void

    @Environment(\.dismiss) private var dismiss

    @State private var name = ""
    @State private var url = ""
    @State private var picked: Set<String> = []
    @State private var busy = false
    @State private var errorText: String?

    var body: some View {
        NavigationStack {
            List {
                if let errorText {
                    Text(errorText)
                        .font(.system(size: 13))
                        .foregroundStyle(TF.bad)
                }
                Section {
                    TextField("名字（可不填）", text: $name)
                    TextField("https://example.com/hook", text: $url)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .keyboardType(.URL)
                } footer: {
                    Text("事件会用 JSON POST 发过去，并带上签名头。")
                }
                Section("推送哪些事件") {
                    ForEach(events, id: \.self) { event in
                        Button {
                            if picked.contains(event) {
                                picked.remove(event)
                            } else {
                                picked.insert(event)
                            }
                        } label: {
                            HStack {
                                Text(tfEventLabel(event))
                                    .foregroundStyle(TF.ink)
                                Spacer(minLength: 0)
                                Image(systemName: picked.contains(event) ? "checkmark.square.fill" : "square")
                                    .foregroundStyle(picked.contains(event) ? TF.teal : TF.ink3)
                            }
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            .navigationTitle("加一个推送地址")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(busy ? "正在保存…" : "保存") {
                        Task { await save() }
                    }
                    .disabled(busy || url.trimmingCharacters(in: .whitespaces).isEmpty || picked.isEmpty)
                }
            }
            .tfScheme()
        }
    }

    private func save() async {
        busy = true
        errorText = nil
        defer { busy = false }
        do {
            _ = try await APIClient.shared.saveHook(
                id: nil,
                url: url.trimmingCharacters(in: .whitespaces),
                provider: HookProvider.generic.rawValue,
                name: name.trimmingCharacters(in: .whitespaces),
                keyword: "",
                events: events.filter { picked.contains($0) },
                on: true
            )
            await onSaved()
            dismiss()
        } catch {
            errorText = tfIntegrationMessage(of: error)
        }
    }
}
