import SwiftUI

// MARK: - 模型

/// 一条自己架的接口（服务端 otherView 里的条目）。
struct OtherAPIItem: Decodable, Identifiable, Hashable {
    let id: String
    let kind: String
    let name: String
    let url: String
    let on: Bool
    let inUse: Bool?
}

/// 能加的接口类型。
struct OtherAPIKind: Decodable, Hashable {
    let kind: String
    let name: String
    let says: String
}

/// `GET /api/sources/other` 的返回。
struct OtherAPIView: Decodable {
    let items: [OtherAPIItem]
    let max: Int
    let kinds: [OtherAPIKind]
}

/// 一个只有开关的返回。
struct OtherFlag: Decodable {
    let on: Bool
}

/// 三个「用不用」的开关分别对应哪个接口。
enum OtherAPIKindFlag: String {
    case photos
    case bio
    case albumBio = "album-bio"
}

private func tfOtherMessage(of error: Error) -> String {
    (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
}

/// 列表里只写地址和端口，路径太长读不出来。
private func tfHostOf(_ url: String) -> String {
    guard let parsed = URL(string: url), let host = parsed.host else { return url }
    let path = parsed.path.hasSuffix("/") ? String(parsed.path.dropLast()) : parsed.path
    return host + (parsed.port.map { ":\($0)" } ?? "") + path
}

// MARK: - 扩展与接口

/// 扩展与接口：自己架的那套接口（NCM-API），一家一条，各有开关。
struct OtherAPIsView: View {

    @State private var data: OtherAPIView?
    @State private var photos: Bool?
    @State private var bio: Bool?
    @State private var albumBio: Bool?
    @State private var busy = false
    @State private var errorText: String?
    @State private var editing: OtherAPIItem?
    @State private var adding = false
    @State private var dropping: OtherAPIItem?

    var body: some View {
        TFSubPage(title: "扩展与接口") {
            List {
                if let errorText {
                    Text(errorText)
                        .font(.system(size: 13))
                        .foregroundStyle(TF.bad)
                }
                if let data {
                    Section {
                        ForEach(data.items) { item in
                            HStack(spacing: 12) {
                                Button {
                                    editing = item
                                } label: {
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(item.name.isEmpty ? kindLabel(item.kind, data: data) : item.name)
                                            .font(.system(size: 15, weight: .medium))
                                            .foregroundStyle(TF.ink)
                                        Text("\(kindLabel(item.kind, data: data)) · \(tfHostOf(item.url))")
                                            .font(.system(size: 12))
                                            .foregroundStyle(TF.ink3)
                                            .lineLimit(1)
                                    }
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                }
                                .buttonStyle(.plain)

                                Toggle("", isOn: Binding(
                                    get: { item.on },
                                    set: { value in Task { await flip(item, value) } }
                                ))
                                .labelsHidden()
                                .tint(TF.teal)
                                .disabled(busy)
                            }
                        }
                        .onDelete { offsets in
                            if let index = offsets.first, data.items.indices.contains(index) {
                                dropping = data.items[index]
                            }
                        }
                        if data.items.isEmpty {
                            Text("还没有加接口。")
                                .font(.system(size: 14))
                                .foregroundStyle(TF.ink3)
                        }
                        if data.items.count < data.max {
                            Button("添加接口") { adding = true }
                                .disabled(busy)
                        }
                    } header: {
                        Text("接口（\(data.items.count) / \(data.max)）")
                    } footer: {
                        Text("关掉的那条地址留着，随时能再打开。左滑可以删掉一条。")
                    }

                    Section {
                        Toggle("用接口取歌手头像", isOn: Binding(
                            get: { photos == true },
                            set: { value in Task { await setFlag(.photos, value) } }
                        ))
                        .tint(TF.teal)
                        .disabled(busy || photos == nil)

                        Toggle("歌手页写介绍", isOn: Binding(
                            get: { bio == true },
                            set: { value in Task { await setFlag(.bio, value) } }
                        ))
                        .tint(TF.teal)
                        .disabled(busy || bio == nil)

                        Toggle("专辑页写介绍", isOn: Binding(
                            get: { albumBio == true },
                            set: { value in Task { await setFlag(.albumBio, value) } }
                        ))
                        .tint(TF.teal)
                        .disabled(busy || albumBio == nil)
                    } header: {
                        Text("用不用")
                    } footer: {
                        Text("跟「在用」是两回事：这条接口不当搜索用时，也能只拿来取头像和介绍。")
                    }
                } else {
                    HStack { ProgressView().tint(TF.ink); Text("正在读取…").foregroundStyle(TF.ink3) }
                }
            }
            .tfScheme()
            .task { await load() }
            .sheet(item: $editing) { item in
                OtherAPIEditor(item: item) { name, url in
                    await edit(item.id, name: name, url: url)
                }
            }
            .sheet(isPresented: $adding) {
                OtherAPIEditor(item: nil) { name, url in
                    await add(name: name, url: url)
                }
            }
            .confirmationDialog("删掉这条接口？", isPresented: Binding(
                get: { dropping != nil },
                set: { if !$0 { dropping = nil } }
            ), titleVisibility: .visible) {
                Button("删掉", role: .destructive) {
                    if let dropping { Task { await drop(dropping) } }
                }
                Button("取消", role: .cancel) {}
            }
        }
    }

    private func kindLabel(_ kind: String, data: OtherAPIView) -> String {
        data.kinds.first(where: { $0.kind == kind })?.name ?? kind
    }

    // MARK: 读写

    private func load() async {
        do {
            data = try await APIClient.shared.otherAPIs()
        } catch {
            errorText = tfOtherMessage(of: error)
        }
        photos = (try? await APIClient.shared.otherFlag(.photos))?.on
        bio = (try? await APIClient.shared.otherFlag(.bio))?.on
        albumBio = (try? await APIClient.shared.otherFlag(.albumBio))?.on
    }

    private func flip(_ item: OtherAPIItem, _ on: Bool) async {
        busy = true
        errorText = nil
        defer { busy = false }
        do {
            data = try await APIClient.shared.editOtherAPI(id: item.id, name: nil, url: nil, on: on)
        } catch {
            errorText = tfOtherMessage(of: error)
            await load()
        }
    }

    private func edit(_ id: String, name: String, url: String) async {
        do {
            data = try await APIClient.shared.editOtherAPI(id: id, name: name, url: url, on: nil)
        } catch {
            errorText = tfOtherMessage(of: error)
        }
    }

    private func add(name: String, url: String) async {
        do {
            data = try await APIClient.shared.addOtherAPI(kind: "ncm", name: name, url: url)
        } catch {
            errorText = tfOtherMessage(of: error)
        }
    }

    private func drop(_ item: OtherAPIItem) async {
        busy = true
        errorText = nil
        defer { busy = false }
        do {
            data = try await APIClient.shared.dropOtherAPI(id: item.id)
            dropping = nil
        } catch {
            errorText = tfOtherMessage(of: error)
        }
    }

    private func setFlag(_ flag: OtherAPIKindFlag, _ on: Bool) async {
        busy = true
        errorText = nil
        defer { busy = false }
        do {
            let saved = try await APIClient.shared.setOtherFlag(flag, on: on).on
            switch flag {
            case .photos: photos = saved
            case .bio: bio = saved
            case .albumBio: albumBio = saved
            }
        } catch {
            errorText = tfOtherMessage(of: error)
        }
    }
}

// MARK: - 编辑 / 添加

/// 加一条或改一条接口。
struct OtherAPIEditor: View {

    let item: OtherAPIItem?
    /// 保存：名字、地址。
    let onSave: (String, String) async -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var url = ""
    @State private var busy = false

    var body: some View {
        NavigationStack {
            Form {
                Section("名字") {
                    TextField("可不填", text: $name)
                }
                Section("地址") {
                    TextField("http://192.168.1.10:3000", text: $url)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .keyboardType(.URL)
                }
            }
            .navigationTitle(item == nil ? "添加接口" : "改接口")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("保存") {
                        busy = true
                        Task {
                            await onSave(name, url)
                            busy = false
                            dismiss()
                        }
                    }
                    .disabled(busy || url.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
            .tfScheme()
            .onAppear {
                name = item?.name ?? ""
                url = item?.url ?? ""
            }
        }
    }
}
