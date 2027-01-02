import SwiftUI

private func tfSourcesMessage(of error: Error) -> String {
    (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
}

/// 音乐文件夹为什么不让开。
private func tfFolderWhy(_ why: String?) -> String {
    switch why {
    case "packaged": return "这个安装包不带音乐文件夹。"
    case "unconfigured": return "还没在网页端设置音乐文件夹的位置。"
    case "not_docker": return "只有 Docker 版能开音乐文件夹。"
    case "missing": return "设置的音乐文件夹不在了。"
    default: return "现在开不了。"
    }
}

// MARK: - 曲库来源

/// 曲库来源：飞牛音乐、Subsonic 系服务器、音乐文件夹各开各的。
/// 同一首歌几处都有时用哪一份，由「来源顺序」决定。
struct LibrarySourcesView: View {

    @State private var use: LibrarySources?
    @State private var busy = false
    @State private var errorText: String?

    var body: some View {
        TFSubPage(title: "曲库来源") {
            List {
                if let errorText {
                    Text(errorText)
                        .font(.system(size: 13))
                        .foregroundStyle(TF.bad)
                }
                if let use {
                    Section {
                        ForEach(use.servers ?? [], id: \.kind) { server in
                            Toggle(isOn: Binding(
                                get: { server.on == true },
                                set: { value in Task { await setServer(server.kind, value) } }
                            )) {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(server.name)
                                        .font(.system(size: 15, weight: .medium))
                                        .foregroundStyle(TF.ink)
                                    Text(server.linked == true ? (server.on == true ? "已开" : "已关") : "还没连上，去网页端配置")
                                        .font(.system(size: 12))
                                        .foregroundStyle(server.linked == true ? TF.ink3 : TF.bad)
                                }
                            }
                            .tint(TF.teal)
                            .disabled(busy || server.linked != true)
                        }

                        Toggle(isOn: Binding(
                            get: { use.folder == true },
                            set: { value in Task { await setFolder(value) } }
                        )) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("音乐文件夹")
                                    .font(.system(size: 15, weight: .medium))
                                    .foregroundStyle(TF.ink)
                                Text(use.folderAllowed == false ? tfFolderWhy(use.folderWhy) : (use.folder == true ? "已开" : "已关"))
                                    .font(.system(size: 12))
                                    .foregroundStyle(use.folderAllowed == false ? TF.bad : TF.ink3)
                            }
                        }
                        .tint(TF.teal)
                        .disabled(busy || use.folderAllowed == false)
                    } header: {
                        Text("来源")
                    } footer: {
                        Text("可以同时开多个。开了不止一个，就在「来源顺序」里排先后。")
                    }

                    Section {
                        NavigationLink {
                            LibraryOrderView()
                        } label: {
                            Text("来源顺序")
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
            use = try await APIClient.shared.libraryStatus().use
        } catch {
            errorText = tfSourcesMessage(of: error)
        }
    }

    private func setServer(_ kind: String, _ on: Bool) async {
        busy = true
        errorText = nil
        defer { busy = false }
        do {
            use = try await APIClient.shared.setLibraryServer(kind: kind, on: on)
        } catch {
            errorText = tfSourcesMessage(of: error)
            await load()
        }
    }

    private func setFolder(_ on: Bool) async {
        busy = true
        errorText = nil
        defer { busy = false }
        do {
            use = try await APIClient.shared.setLibraryFolder(on: on)
        } catch {
            errorText = tfSourcesMessage(of: error)
            await load()
        }
    }
}
