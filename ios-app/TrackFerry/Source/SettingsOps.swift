import SwiftUI
import UniformTypeIdentifiers

// MARK: - 运维与账号（批次 6）

/// 服务端更新 + 诊断包入口（管理员）。
struct UpdateOpsView: View {

    @State private var status: UpdateStatus?
    @State private var proxyInput = ""
    @State private var busy = false
    @State private var message: String?

    var body: some View {
        TFSubPage(title: "服务端更新") {
            List {
                if let status {
                    Section("服务端版本") {
                        LabeledContent("当前版本", value: status.current ?? "—")
                        LabeledContent("最新版本", value: status.latest ?? "—")
                        if status.newer {
                            Text("有新版本可升级")
                                .font(.system(size: 13))
                                .foregroundStyle(TF.stone)
                        }
                        if let notes = status.notes, !notes.isEmpty {
                            Text(notes)
                                .font(.system(size: 12))
                                .foregroundStyle(TF.ink3)
                        }
                        if let err = status.error, !err.isEmpty {
                            Text(err)
                                .font(.system(size: 12))
                                .foregroundStyle(TF.bad)
                        }
                    }

                    // 6.3 抢先更新：装包管理器还没升级的版本。
                    Section("抢先更新") {
                        Toggle("提前装最新版本", isOn: Binding(
                            get: { status.early },
                            set: { on in Task { await setEarly(on) } }
                        ))
                        if status.early {
                            Text("会直接安装比软件源更新的服务端版本。")
                                .font(.system(size: 12))
                                .foregroundStyle(TF.ink3)
                        }
                    }

                    // 6.3 更新代理。
                    Section("更新代理") {
                        TextField("http://代理:端口（留空不挂）", text: $proxyInput)
                            .font(.system(size: 13))
                            .autocorrectionDisabled()
                            .textInputAutocapitalization(.never)
                        Button("保存代理") {
                            Task { await saveProxy() }
                        }
                    }

                    Button {
                        Task { await check() }
                    } label: {
                        if busy {
                            ProgressView().tint(TF.ink)
                        } else {
                            Text("立即检查更新")
                        }
                    }
                } else {
                    HStack { ProgressView().tint(TF.ink); Text("正在读取…").foregroundStyle(TF.ink3) }
                }

                if let message {
                    Section {
                        Text(message)
                            .font(.system(size: 12))
                            .foregroundStyle(TF.ink2)
                    }
                }
            }
            .tfScheme()
            .task { await load() }
        }
    }

    private func load() async {
        do {
            status = try await APIClient.shared.updateStatus()
            proxyInput = ""
        } catch {
            message = tfMessage(of: error)
        }
    }

    private func check() async {
        busy = true
        defer { busy = false }
        do {
            status = try await APIClient.shared.checkUpdate()
            message = nil
        } catch {
            message = tfMessage(of: error)
        }
    }

    private func saveProxy() async {
        do {
            struct ProxyBody: Encodable { let proxy: String }
            try await APIClient.shared.webPutVoid("api/update/proxy", body: ProxyBody(proxy: proxyInput.trimmingCharacters(in: .whitespaces)))
            message = "更新代理已保存。"
        } catch {
            message = tfMessage(of: error)
        }
    }

    private func setEarly(_ on: Bool) async {
        do {
            struct EarlyBody: Encodable { let on: Bool }
            try await APIClient.shared.webPutVoid("api/update/early", body: EarlyBody(on: on))
            message = on ? "已打开抢先更新。" : "已关闭抢先更新。"
        } catch {
            message = tfMessage(of: error)
        }
    }
}

/// 6.1 脱敏诊断包：从服务端取回 JSON，可以直接分享出去。
struct DiagnosticsView: View {

    @State private var text: String?
    @State private var errorText: String?
    @State private var busy = false

    var body: some View {
        TFSubPage(title: "诊断包") {
            if let text {
                ShareLink(item: text, subject: Text("TrackFerry 诊断包")) {
                    Image(systemName: "square.and.arrow.up")
                        .font(.system(size: 16, weight: .medium))
                        .foregroundStyle(TF.ink)
                }
                .accessibilityLabel("分享诊断包")
            }
        } content: {
            Group {
                if busy {
                    ProgressView("正在生成诊断包…")
                        .tint(TF.ink)
                } else if let errorText {
                    Text(errorText)
                        .font(.system(size: 13))
                        .foregroundStyle(TF.bad)
                        .padding()
                } else if let text {
                    ScrollView {
                        Text(text)
                            .font(.system(size: 11, design: .monospaced))
                            .foregroundStyle(TF.ink2)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(16)
                    }
                }
            }
            .tfScheme()
            .task { await load() }
        }
    }

    private func load() async {
        busy = true
        defer { busy = false }
        do {
            let data = try await APIClient.shared.rawGet("api/diagnostics")
            text = String(data: data, encoding: .utf8) ?? "(空)"
        } catch {
            errorText = tfMessage(of: error)
        }
    }
}

/// 6.2 版本与许可。
struct VersionLicenceView: View {

    @State private var serverVersion: String?

    private var appVersion: String {
        let v = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "—"
        let b = Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "—"
        return "\(v)（构建 \(b)）"
    }

    var body: some View {
        TFSubPage(title: "版本与许可") {
            List {
                Section("版本") {
                    LabeledContent("App 版本", value: appVersion)
                    if let serverVersion {
                        LabeledContent("服务端版本", value: serverVersion)
                    }
                }
                Section("开源许可") {
                    ForEach(Self.licences, id: \.0) { item in
                        VStack(alignment: .leading, spacing: 2) {
                            Text(item.0)
                                .font(.system(size: 14, weight: .medium))
                                .foregroundStyle(TF.ink)
                            Text(item.1)
                                .font(.system(size: 12))
                                .foregroundStyle(TF.ink3)
                        }
                        .padding(.vertical, 2)
                    }
                }
            }
            .tfScheme()
            .task {
                serverVersion = (try? await APIClient.shared.updateStatus())?.current
            }
        }
    }

    static let licences: [(String, String)] = [
        ("TrackFerry 客户端", "自研 Swift/SwiftUI 客户端，配合自托管服务端使用"),
        ("FFmpeg", "服务端转码用到（LGPL/GPL，按发行版配置）"),
        ("SwiftUI / AVFoundation", "Apple 平台系统框架"),
    ]
}
