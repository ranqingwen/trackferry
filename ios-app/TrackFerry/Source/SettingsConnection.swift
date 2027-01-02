import SwiftUI

// MARK: - 模型

/// 一台登录过的手机或电脑，在「连接」里显示它有没有拿到在外地址。
struct NetworkDevice: Decodable, Identifiable, Hashable {
    let id: String
    let name: String
    let platform: String
    let appVersion: String?
    /// `ready` 已就绪 / `need_open` 在家打开一次 / `need_update` 需要更新。
    let status: String
    let syncedAwayUrl: String?
    let lastSeenAt: String?

    var statusText: String {
        switch status {
        case "ready": return "已就绪"
        case "need_update": return "需要更新"
        default: return "在家打开一次"
        }
    }
}

/// `GET /api/network` —— 在家 / 在外两个地址和各自能干什么。
struct NetworkState: Decodable {
    let homeUrl: String
    let awayUrl: String
    /// 在外地址能不能给手机、电脑用。
    let awayClientOk: Bool
    /// 在外地址能不能给音箱取歌。
    let awayStreamOk: Bool
    let awayVerified: Bool
    let hasBoth: Bool
    /// 这次请求是走「在家」还是「在外」进来的。
    let currentRoute: String
    let canTranscode: Bool
    /// 管理员才能改。
    let canEdit: Bool
    let usingAway: Bool
    /// 新地址还没验证时，各设备仍在用的旧地址。
    let awayInUse: String?
    let prefillAway: String?
    let suggestHomeUrl: String?
    /// NAS 换了 IP 时服务端给的新在家地址。
    let ipChangedUrl: String?
    let ipv6Hint: String?
    let devices: [NetworkDevice]?
}

/// `POST /api/network/check` —— 服务端从自己这边去试这个在外地址。
struct NetworkCheckResult: Decodable {
    let url: String
    /// `both_ok` / `stream_only` / `client_only` / `other_service` / `unreachable`。
    let status: String
    let clientOk: Bool
    let streamOk: Bool
    let otherService: Bool?
    let insecureHttp: Bool?
    let canSave: Bool
    let needsVerify: Bool?
    let message: String
    let detail: String?
    let ms: Int64
    let ipv6Hint: String?
}

private func tfNetMessage(of error: Error) -> String {
    (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
}

// MARK: - 连接

/// 「连接」：在家地址、在外地址，以及哪些设备已经拿到在外地址。
struct ConnectionSettingsView: View {

    @State private var state: NetworkState?
    @State private var homeDraft = ""
    @State private var busy = false
    @State private var errorText: String?
    @State private var showAwayEditor = false
    @State private var confirmClearHome = false
    @State private var confirmDeleteAway = false

    var body: some View {
        TFSubPage(title: "连接") {
            List {
                if let errorText {
                    Text(errorText)
                        .font(.system(size: 13))
                        .foregroundStyle(TF.bad)
                }

                if let state {
                    Section("现在") {
                        LabeledContent("这次是从", value: state.usingAway ? "在外" : "在家")
                        if state.hasBoth {
                            Text("两个地址都设了：在家里用在家地址，出了门用在外地址。")
                                .font(.system(size: 13))
                                .foregroundStyle(TF.ink3)
                        }
                    }

                    homeSection(state)
                    awaySection(state)

                    if let hint = state.ipv6Hint, !hint.isEmpty {
                        Section("在外地址连不上？") {
                            Text(hint)
                                .font(.system(size: 13))
                                .foregroundStyle(TF.ink2)
                        }
                    }

                    if let devices = state.devices, !devices.isEmpty {
                        Section("手机和电脑") {
                            ForEach(devices) { device in
                                HStack {
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(device.name)
                                            .font(.system(size: 15, weight: .medium))
                                            .foregroundStyle(TF.ink)
                                        Text([device.platform, device.appVersion].compactMap { $0 }.joined(separator: " · "))
                                            .font(.system(size: 12))
                                            .foregroundStyle(TF.ink3)
                                    }
                                    Spacer(minLength: 8)
                                    Text(device.statusText)
                                        .font(.system(size: 12))
                                        .foregroundStyle(device.status == "ready" ? TF.ok : TF.ink3)
                                }
                                .padding(.vertical, 2)
                            }
                        }
                    }
                } else if errorText == nil {
                    HStack {
                        ProgressView().tint(TF.ink)
                        Text("正在读取…").foregroundStyle(TF.ink3)
                    }
                }
            }
            .tfScheme()
            .task { await load() }
            .refreshable { await load() }
            .sheet(isPresented: $showAwayEditor) {
                AwayAddressEditor(prefill: state?.prefillAway ?? "") {
                    await load()
                }
            }
            .alert("清空在家地址？", isPresented: $confirmClearHome) {
                Button("取消", role: .cancel) {}
                Button("清空", role: .destructive) { Task { await clearHome() } }
            } message: {
                Text("清空后，在外面的设备就没有在家地址可用了。")
            }
            .alert("删除在外地址？", isPresented: $confirmDeleteAway) {
                Button("取消", role: .cancel) {}
                Button("删除", role: .destructive) { Task { await deleteAway() } }
            } message: {
                Text("删除后，出了门就听不到了，要重新填一个。")
            }
        }
    }

    // MARK: 在家地址

    @ViewBuilder
    private func homeSection(_ state: NetworkState) -> some View {
        Section {
            if state.homeUrl.isEmpty {
                Text("还没设。")
                    .foregroundStyle(TF.ink3)
            } else {
                LabeledContent("地址", value: state.homeUrl)
            }

            if state.canEdit {
                if let suggest = state.suggestHomeUrl, !suggest.isEmpty {
                    Button {
                        Task { await saveHome(suggest) }
                    } label: {
                        Text("用现在这个地址：\(suggest)")
                    }
                    .disabled(busy)
                }
                if let changed = state.ipChangedUrl, !changed.isEmpty, changed != state.homeUrl {
                    Button {
                        Task { await saveHome(changed) }
                    } label: {
                        Text("NAS 的 IP 好像变了，改成 \(changed)")
                    }
                    .disabled(busy)
                }

                TextField("http://192.168.1.10:18561", text: $homeDraft)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .keyboardType(.URL)

                Button {
                    Task { await saveHome(homeDraft) }
                } label: {
                    Text("保存在家地址")
                }
                .disabled(busy || homeDraft.trimmingCharacters(in: .whitespaces).isEmpty)

                if !state.homeUrl.isEmpty {
                    Button(role: .destructive) {
                        confirmClearHome = true
                    } label: {
                        Text("清空在家地址")
                    }
                    .disabled(busy)
                }
            }
        } header: {
            Text("在家地址")
        } footer: {
            Text("这台 NAS 在家里局域网里的地址，比如 http://192.168.1.10:18561。")
        }
    }

    // MARK: 在外地址

    @ViewBuilder
    private func awaySection(_ state: NetworkState) -> some View {
        Section {
            if state.awayUrl.isEmpty {
                Text("还没设。出了门就听不到了。")
                    .foregroundStyle(TF.ink3)
            } else {
                LabeledContent("地址", value: state.awayUrl)
                LabeledContent("手机和电脑", value: state.awayClientOk ? "能用" : "不能用")
                LabeledContent("音箱取歌", value: state.awayStreamOk ? "能用" : "不能用")
                if let inUse = state.awayInUse, !inUse.isEmpty {
                    Text("新地址还没验证，各设备现在仍在用 \(inUse)。")
                        .font(.system(size: 13))
                        .foregroundStyle(TF.ink3)
                }
            }

            if state.canEdit {
                Button {
                    showAwayEditor = true
                } label: {
                    Text(state.awayUrl.isEmpty ? "设置在外地址" : "修改在外地址")
                }
                .disabled(busy)

                if !state.awayUrl.isEmpty {
                    Button(role: .destructive) {
                        confirmDeleteAway = true
                    } label: {
                        Text("删除在外地址")
                    }
                    .disabled(busy)
                }
            }
        } header: {
            Text("在外地址")
        } footer: {
            Text("出了门能连回家的地址：公网 IP、域名，或者 Tailscale 之类的组网地址。填好先检测一下再保存。")
        }
    }

    // MARK: 动作

    private func load() async {
        do {
            state = try await APIClient.shared.networkState()
            if let state, homeDraft.isEmpty { homeDraft = state.homeUrl }
            errorText = nil
        } catch {
            errorText = tfNetMessage(of: error)
        }
    }

    private func saveHome(_ raw: String) async {
        let url = raw.trimmingCharacters(in: .whitespaces)
        guard !url.isEmpty else { return }
        busy = true
        errorText = nil
        defer { busy = false }
        do {
            state = try await APIClient.shared.saveHomeURL(url)
            homeDraft = state?.homeUrl ?? url
        } catch {
            errorText = tfNetMessage(of: error)
        }
    }

    private func clearHome() async {
        busy = true
        errorText = nil
        defer { busy = false }
        do {
            state = try await APIClient.shared.clearHomeURL()
            homeDraft = ""
        } catch {
            errorText = tfNetMessage(of: error)
        }
    }

    private func deleteAway() async {
        busy = true
        errorText = nil
        defer { busy = false }
        do {
            state = try await APIClient.shared.deleteAwayURL()
        } catch {
            errorText = tfNetMessage(of: error)
        }
    }
}

// MARK: - 改在外地址

/// 填地址 → 检测 → 保存。
private struct AwayAddressEditor: View {

    let prefill: String
    /// 保存或删掉之后回调，让外面重新读一遍。
    let onDone: () async -> Void

    @Environment(\.dismiss) private var dismiss

    @State private var draft = ""
    @State private var result: NetworkCheckResult?
    @State private var allowHTTP = false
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
                    TextField("https://xxx.duckdns.org:18561", text: $draft)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .keyboardType(.URL)
                        .onChange(of: draft) { _ in result = nil }

                    Button {
                        Task { await check() }
                    } label: {
                        Text(busy ? "正在检测…" : "检测")
                    }
                    .disabled(busy || draft.trimmingCharacters(in: .whitespaces).isEmpty)
                } header: {
                    Text("在外地址")
                } footer: {
                    Text("先检测：服务端会从自己这边去连这个地址，看手机电脑和音箱取歌能不能走通。")
                }

                if let result {
                    Section("检测结果") {
                        Text(result.message)
                            .font(.system(size: 14, weight: .medium))
                            .foregroundStyle(result.canSave ? TF.ok : TF.ink)
                        if let detail = result.detail, !detail.isEmpty {
                            Text(detail)
                                .font(.system(size: 13))
                                .foregroundStyle(TF.ink2)
                        }
                        LabeledContent("地址", value: result.url)
                        LabeledContent("手机和电脑", value: result.clientOk ? "能用" : "不能用")
                        LabeledContent("音箱取歌", value: result.streamOk ? "能用" : "不能用")
                        LabeledContent("耗时", value: "\(result.ms) 毫秒")
                        if let hint = result.ipv6Hint, !hint.isEmpty {
                            Text(hint)
                                .font(.system(size: 13))
                                .foregroundStyle(TF.ink2)
                        }
                    }

                    if result.insecureHttp == true {
                        Section {
                            Toggle("我知道公网 HTTP 没有加密", isOn: $allowHTTP)
                                .tint(TF.teal)
                        } footer: {
                            Text("公网 HTTP 没有加密，密码和令牌可能被看到。最好用 https。")
                        }
                    }

                    Section {
                        Button {
                            Task { await save(result) }
                        } label: {
                            Text(result.canSave ? "保存" : "仍然保存（没验证过）")
                        }
                        .disabled(busy || (result.insecureHttp == true && !allowHTTP))
                    } footer: {
                        if result.needsVerify == true {
                            Text("服务端自己连不上这个地址，多半是路由器没做端口转发。可以在手机流量下用浏览器打开它验证一次，或者先仍然保存。")
                        } else if !result.canSave {
                            Text("没检测通就保存的话，各设备会先继续用原来的地址，验证通过后才换过去。")
                        }
                    }
                }
            }
            .navigationTitle("在外地址")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    Button("取消") { dismiss() }
                }
            }
            .tfScheme()
            .task {
                if draft.isEmpty { draft = prefill }
            }
        }
    }

    private func check() async {
        busy = true
        errorText = nil
        defer { busy = false }
        do {
            result = try await APIClient.shared.checkNetwork(url: draft.trimmingCharacters(in: .whitespaces))
            allowHTTP = false
        } catch {
            result = nil
            errorText = tfNetMessage(of: error)
        }
    }

    private func save(_ result: NetworkCheckResult) async {
        busy = true
        errorText = nil
        defer { busy = false }
        do {
            _ = try await APIClient.shared.saveAwayURL(
                url: result.url,
                clientOk: result.clientOk,
                streamOk: result.streamOk,
                verified: result.canSave && (result.clientOk || result.streamOk),
                allowHTTP: result.insecureHttp == true && allowHTTP,
                forceUnverified: !result.canSave
            )
            await onDone()
            dismiss()
        } catch {
            errorText = tfNetMessage(of: error)
        }
    }
}
