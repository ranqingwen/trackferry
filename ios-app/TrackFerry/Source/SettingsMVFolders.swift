import SwiftUI

// MARK: - 模型

/// 一个 MV 文件夹。
struct MVFolder: Decodable, Identifiable, Hashable {
    let dir: String
    /// 里面有多少个视频。
    let videos: Int
    /// `missing` / `denied`：读不到。
    let error: String?
    /// 随安装包带的那份，用户改不了。
    let deploy: Bool?

    var id: String { dir }

    var trouble: String? {
        switch error {
        case "missing": return "这个文件夹不在了"
        case "denied": return "读不到，去 NAS 上给它读取权限"
        default: return nil
        }
    }
}

/// `GET /api/mv/folders` 的返回。
struct MVFolders: Decodable {
    let folders: [MVFolder]
    /// 服务端自己找到的（和歌放在一起的）。
    let auto: [MVFolder]?
    /// 保存后才有：没有单独存下的那些。
    let covered: [String]?
    let scanning: Bool?
}

private func tfMVMessage(of error: Error) -> String {
    (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
}

// MARK: - MV 文件夹

/// MV 文件夹：单独存放的 MV 在哪。和歌放在一起的服务端自己会找，这里不列。
struct MVFoldersView: View {

    @State private var data: MVFolders?
    @State private var input = ""
    @State private var busy = false
    @State private var errorText: String?

    private var custom: [MVFolder] { (data?.folders ?? []).filter { $0.deploy != true } }

    var body: some View {
        TFSubPage(title: "MV 文件夹") {
            List {
                if let errorText {
                    Text(errorText)
                        .font(.system(size: 13))
                        .foregroundStyle(TF.bad)
                }
                if let data {
                    Section {
                        ForEach(custom) { folder in
                            HStack(spacing: 12) {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(folder.dir)
                                        .font(.system(size: 13, design: .monospaced))
                                        .foregroundStyle(TF.ink)
                                        .lineLimit(2)
                                    Text(folder.trouble ?? "\(folder.videos) 个视频")
                                        .font(.system(size: 12))
                                        .foregroundStyle(folder.trouble == nil ? TF.ink3 : TF.bad)
                                }
                                Spacer(minLength: 8)
                                Button {
                                    Task { await remove(folder.dir) }
                                } label: {
                                    Image(systemName: "xmark.circle")
                                        .foregroundStyle(TF.ink3)
                                }
                                .buttonStyle(.plain)
                                .disabled(busy)
                            }
                        }
                        if custom.isEmpty {
                            Text("还没有单独加 MV 文件夹。")
                                .font(.system(size: 14))
                                .foregroundStyle(TF.ink3)
                        }
                        HStack {
                            TextField("文件夹的完整路径", text: $input)
                                .textInputAutocapitalization(.never)
                                .autocorrectionDisabled()
                                .font(.system(size: 14))
                            Button("添加") { Task { await add() } }
                                .disabled(busy || input.trimmingCharacters(in: .whitespaces).isEmpty)
                        }
                    } header: {
                        Text("单独存放的 MV")
                    } footer: {
                        Text("和歌放在一起的不用加。")
                    }

                    if let auto = data.auto, !auto.isEmpty {
                        Section("服务端自己找到的") {
                            ForEach(auto) { folder in
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(folder.dir)
                                        .font(.system(size: 13, design: .monospaced))
                                        .foregroundStyle(TF.ink2)
                                        .lineLimit(2)
                                    Text(folder.trouble ?? "\(folder.videos) 个视频")
                                        .font(.system(size: 12))
                                        .foregroundStyle(folder.trouble == nil ? TF.ink3 : TF.bad)
                                }
                            }
                        }
                    }

                    if data.scanning == true {
                        HStack {
                            ProgressView().tint(TF.ink).scaleEffect(0.7)
                            Text("还在扫描…")
                                .font(.system(size: 13))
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
            data = try await APIClient.shared.mvFolders()
        } catch {
            errorText = tfMVMessage(of: error)
        }
    }

    private func save(_ dirs: [String]) async {
        busy = true
        errorText = nil
        defer { busy = false }
        do {
            data = try await APIClient.shared.setMVFolders(dirs)
            MVIndex.shared.invalidate()
        } catch {
            errorText = tfMVMessage(of: error)
            await load()
        }
    }

    private func add() async {
        let dir = input.trimmingCharacters(in: .whitespaces)
        guard !dir.isEmpty else { return }
        input = ""
        var next = custom.map(\.dir)
        if !next.contains(dir) { next.append(dir) }
        await save(next)
    }

    private func remove(_ dir: String) async {
        await save(custom.map(\.dir).filter { $0 != dir })
    }
}
