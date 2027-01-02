import SwiftUI
import UniformTypeIdentifiers

// MARK: - 模型

/// `POST /api/config/import` 的答复：先试跑（`dry_run`）看会改什么，再真导入。
struct ConfigImportResult: Decodable {
    let dryRun: Bool
    let appliedSettings: Int
    let skippedSettings: [String]
    let appliedDevices: [String]
    let skippedDevices: [String]
    let appliedSubsonic: [String]
    let pendingSubsonic: [String]
    let importedAlarms: [String]
    let skippedAlarms: [String]
    let hasCredentials: Bool
    let restartRecommended: Bool
}

private func tfBackupMessage(of error: Error) -> String {
    (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
}

// MARK: - 备份

/// 「备份」：把设置、音箱、Subsonic 服务器、闹钟导出成一份文件；换机器时再导回来。
struct BackupSettingsView: View {

    @State private var withCredentials = false
    @State private var exportedURL: URL?
    @State private var pendingData: Data?
    @State private var preview: ConfigImportResult?
    @State private var result: ConfigImportResult?
    @State private var busy = false
    @State private var errorText: String?
    @State private var showImporter = false

    var body: some View {
        TFSubPage(title: "备份") {
            List {
                if let errorText {
                    Text(errorText)
                        .font(.system(size: 13))
                        .foregroundStyle(TF.bad)
                }

                Section {
                    Toggle("连账号密码一起导出", isOn: $withCredentials)
                        .tint(TF.teal)
                        .disabled(busy)
                    Button {
                        Task { await exportBackup() }
                    } label: {
                        Text(busy ? "正在导出…" : "导出备份")
                    }
                    .disabled(busy)
                    if let exportedURL {
                        ShareLink(item: exportedURL) {
                            Label("分享或存到文件", systemImage: "square.and.arrow.up")
                        }
                    }
                } header: {
                    Text("导出")
                } footer: {
                    Text("备份里有设置、音箱、Subsonic 服务器和闹钟。不勾凭据的话，账号密码不会进备份。")
                }

                Section {
                    Button {
                        showImporter = true
                    } label: {
                        Text("选备份文件…")
                    }
                    .disabled(busy)
                } header: {
                    Text("导入")
                } footer: {
                    Text("导入前会先试一遍，告诉你会改什么；确认之后才真的写进去。闹钟导入后默认是关着的。")
                }

                if let preview {
                    Section("这次会改") {
                        LabeledContent("设置", value: "\(preview.appliedSettings) 项")
                        if !preview.skippedSettings.isEmpty {
                            LabeledContent("跳过的设置", value: "\(preview.skippedSettings.count) 项")
                        }
                        LabeledContent("音箱", value: preview.appliedDevices.isEmpty ? "无" : preview.appliedDevices.joined(separator: "、"))
                        if !preview.skippedDevices.isEmpty {
                            LabeledContent("找不到的音箱", value: preview.skippedDevices.joined(separator: "、"))
                        }
                        if !preview.appliedSubsonic.isEmpty {
                            LabeledContent("服务器", value: preview.appliedSubsonic.joined(separator: "、"))
                        }
                        if !preview.pendingSubsonic.isEmpty {
                            LabeledContent("要重新加的服务器", value: preview.pendingSubsonic.joined(separator: "、"))
                        }
                        LabeledContent("闹钟", value: preview.importedAlarms.isEmpty ? "无" : preview.importedAlarms.joined(separator: "、"))
                        if preview.hasCredentials {
                            Text("这份备份带了账号密码；这里只恢复设置，不会写回密码。")
                                .font(.system(size: 13))
                                .foregroundStyle(TF.ink3)
                        }
                        Button {
                            Task { await commit() }
                        } label: {
                            Text("确认导入")
                        }
                        .disabled(busy)
                        Button(role: .destructive) {
                            self.preview = nil
                            pendingData = nil
                        } label: {
                            Text("算了")
                        }
                        .disabled(busy)
                    }
                }

                if let result {
                    Section("导入好了") {
                        LabeledContent("设置", value: "\(result.appliedSettings) 项")
                        LabeledContent("音箱", value: "\(result.appliedDevices.count) 台")
                        LabeledContent("闹钟", value: "\(result.importedAlarms.count) 个")
                        if result.restartRecommended {
                            Text("有些设置要重启服务端才生效。")
                                .font(.system(size: 13))
                                .foregroundStyle(TF.ink3)
                        }
                    }
                }
            }
            .tfScheme()
            .fileImporter(isPresented: $showImporter, allowedContentTypes: [.json]) { picked in
                switch picked {
                case .success(let url):
                    Task { await readPicked(url) }
                case .failure(let error):
                    errorText = error.localizedDescription
                }
            }
        }
    }

    // MARK: 动作

    private func exportBackup() async {
        busy = true
        errorText = nil
        defer { busy = false }
        do {
            let data = try await APIClient.shared.configExportData(credentials: withCredentials)
            let stamp = tfBackupStamp()
            let url = FileManager.default.temporaryDirectory.appendingPathComponent("TrackFerry-备份-\(stamp).json")
            try data.write(to: url, options: .atomic)
            exportedURL = url
        } catch {
            errorText = tfBackupMessage(of: error)
        }
    }

    private func readPicked(_ url: URL) async {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        do {
            let data = try Data(contentsOf: url)
            guard data.count <= 4 << 20 else {
                errorText = "备份文件超过 4 MB，导不进去。"
                return
            }
            pendingData = data
            result = nil
            busy = true
            errorText = nil
            defer { busy = false }
            preview = try await APIClient.shared.configImport(data: data, dryRun: true)
        } catch {
            preview = nil
            errorText = tfBackupMessage(of: error)
        }
    }

    private func commit() async {
        guard let pendingData else { return }
        busy = true
        errorText = nil
        defer { busy = false }
        do {
            result = try await APIClient.shared.configImport(data: pendingData, dryRun: false)
            preview = nil
            self.pendingData = nil
        } catch {
            errorText = tfBackupMessage(of: error)
        }
    }
}

/// 备份文件名里的日期：20260101-1130。
private func tfBackupStamp() -> String {
    let formatter = DateFormatter()
    formatter.dateFormat = "yyyyMMdd-HHmm"
    return formatter.string(from: Date())
}
