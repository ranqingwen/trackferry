import SwiftUI

// MARK: - 模型

/// 一台 Subsonic 系服务器（Navidrome、Gonic、洛雪……）。
struct SubsonicServer: Decodable, Identifiable, Hashable {
    let id: String
    /// 它在在线音源里的名字。
    let source: String
    let name: String
    let url: String
    let user: String
    let type: String?
    let serverVersion: String?
    let addedMs: Int64
    /// 存了密码。
    let password: Bool
    /// 存了管理密码（读洛雪的渠道配置用）。
    let adminPass: Bool
    /// 听过的歌留在这台机器上。
    let keep: Bool
    /// 留成 MP3，而不是原文件。
    let keepMp3: Bool
    let castMp3: Bool
    let badge: String?

    var kindText: String {
        let parts = [type, serverVersion].compactMap { $0 }.filter { !$0.isEmpty }
        return parts.isEmpty ? "Subsonic" : parts.joined(separator: " ")
    }
}

struct SubsonicServersResponse: Decodable {
    let servers: [SubsonicServer]
    let max: Int
}

struct SubsonicStep: Decodable, Hashable {
    let name: String
    let ok: Bool
    let detail: String?
    let ms: Int64

    var title: String {
        switch name {
        case "address": return "地址"
        case "connect": return "连接"
        case "signin": return "登录"
        case "library": return "曲库"
        case "search": return "搜索"
        default: return name
        }
    }
}

struct SubsonicSample: Decodable, Hashable {
    let title: String
    let artist: String
    let album: String?
    let note: String?
}

struct SubsonicInfo: Decodable, Hashable {
    let type: String?
    let serverVersion: String?
    let api: String
    let openSubsonic: Bool
    let songs: Int64?
    let scanning: Bool?
    let token: Bool
}

/// 试一下的结果：每一步怎么样、能搜到什么歌。
struct SubsonicReport: Decodable {
    let ok: Bool
    let base: String?
    let name: String?
    let info: SubsonicInfo?
    let steps: [SubsonicStep]
    let samples: [SubsonicSample]
    let error: String?
}

struct SubsonicSaveResponse: Decodable {
    let servers: [SubsonicServer]
    let max: Int
    let server: SubsonicServer?
    let report: SubsonicReport?
}

/// 表单里填的内容。密码留空表示沿用原来存的那个。
struct SubsonicDraft: Encodable {
    let name: String
    let url: String
    let user: String
    let password: String
    let adminPass: String
}

private func tfSubsonicMessage(of error: Error) -> String {
    (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
}

// MARK: - 曲库服务器

/// Subsonic 系服务器：加、试、改、删，以及听过的歌留不留。
struct SubsonicServersView: View {

    @State private var servers: [SubsonicServer] = []
    @State private var maxCount = 8
    @State private var busy = false
    @State private var errorText: String?
    @State private var editing: SubsonicServer?
    @State private var adding = false
    @State private var deleting: SubsonicServer?

    var body: some View {
        TFSubPage(title: "曲库服务器") {
            List {
                if let errorText {
                    Text(errorText)
                        .font(.system(size: 13))
                        .foregroundStyle(TF.bad)
                }

                Section {
                    if servers.isEmpty {
                        Text("还没加。")
                            .foregroundStyle(TF.ink3)
                    }
                    ForEach(servers) { server in
                        NavigationLink {
                            SubsonicServerDetail(server: server) {
                                await load()
                            }
                        } label: {
                            VStack(alignment: .leading, spacing: 3) {
                                Text(server.name)
                                    .font(.system(size: 15, weight: .medium))
                                    .foregroundStyle(TF.ink)
                                Text("\(server.user) @ \(server.url)")
                                    .font(.system(size: 12))
                                    .foregroundStyle(TF.ink3)
                                    .lineLimit(1)
                                Text([server.kindText, server.keep ? "留歌" : "不留歌"].joined(separator: " · "))
                                    .font(.system(size: 12))
                                    .foregroundStyle(TF.ink3)
                            }
                            .padding(.vertical, 2)
                        }
                        .swipeActions {
                            Button(role: .destructive) {
                                deleting = server
                            } label: {
                                Text("删除")
                            }
                        }
                    }
                } header: {
                    Text("服务器（\(servers.count) / \(maxCount)）")
                } footer: {
                    Text("Navidrome、Gonic、洛雪这些 Subsonic 系服务器都能加。加进来之后在「在线音源」里开关。")
                }

                Section {
                    Button {
                        adding = true
                    } label: {
                        Text("添加服务器")
                    }
                    .disabled(busy || servers.count >= maxCount)
                }
            }
            .tfScheme()
            .task { await load() }
            .refreshable { await load() }
            .sheet(isPresented: $adding) {
                SubsonicEditor(server: nil) { await load() }
            }
            .sheet(item: $editing) { server in
                SubsonicEditor(server: server) { await load() }
            }
            .alert("删除这台服务器？", isPresented: Binding(
                get: { deleting != nil },
                set: { if !$0 { deleting = nil } }
            )) {
                Button("取消", role: .cancel) { deleting = nil }
                Button("删除", role: .destructive) {
                    if let target = deleting {
                        deleting = nil
                        Task { await remove(target.id) }
                    }
                }
            } message: {
                Text("删掉之后它的歌就不能从这里放了；已经留在本机的歌不受影响。")
            }
        }
    }

    private func load() async {
        do {
            let result = try await APIClient.shared.subsonicServers()
            servers = result.servers
            maxCount = result.max
            errorText = nil
        } catch {
            errorText = tfSubsonicMessage(of: error)
        }
    }

    private func remove(_ id: String) async {
        busy = true
        errorText = nil
        defer { busy = false }
        do {
            let result = try await APIClient.shared.deleteSubsonic(id: id)
            servers = result.servers
            maxCount = result.max
        } catch {
            errorText = tfSubsonicMessage(of: error)
        }
    }
}

// MARK: - 单台服务器

private struct SubsonicServerDetail: View {

    let server: SubsonicServer
    let onChanged: () async -> Void

    @State private var keep: Bool
    @State private var keepMp3: Bool
    @State private var castMp3: Bool
    @State private var busy = false
    @State private var errorText: String?
    @State private var showEditor = false

    init(server: SubsonicServer, onChanged: @escaping () async -> Void) {
        self.server = server
        self.onChanged = onChanged
        _keep = State(initialValue: server.keep)
        _keepMp3 = State(initialValue: server.keepMp3)
        _castMp3 = State(initialValue: server.castMp3)
    }

    var body: some View {
        TFSubPage(title: server.name) {
            List {
                if let errorText {
                    Text(errorText)
                        .font(.system(size: 13))
                        .foregroundStyle(TF.bad)
                }

                Section("这台服务器") {
                    LabeledContent("名字", value: server.name)
                    LabeledContent("地址", value: server.url)
                    LabeledContent("账号", value: server.user)
                    LabeledContent("类型", value: server.kindText)
                    LabeledContent("管理密码", value: server.adminPass ? "存了" : "没存")
                }

                Section {
                    Toggle("把听过的歌留在这台机器上", isOn: $keep)
                        .tint(TF.teal)
                        .disabled(busy)
                        .onChange(of: keep) { _ in Task { await push() } }
                    Toggle("留成 MP3（省地方）", isOn: $keepMp3)
                        .tint(TF.teal)
                        .disabled(busy || !keep)
                        .onChange(of: keepMp3) { _ in Task { await push() } }
                    Toggle("投屏时转成 MP3", isOn: $castMp3)
                        .tint(TF.teal)
                        .disabled(busy)
                        .onChange(of: castMp3) { _ in Task { await push() } }
                } footer: {
                    Text("留歌之后，在线放过的歌会存一份在这台 NAS 上，下次不用再连服务器。")
                }

                Section {
                    Button {
                        showEditor = true
                    } label: {
                        Text("改地址或密码")
                    }
                    .disabled(busy)
                }
            }
            .tfScheme()
            .sheet(isPresented: $showEditor) {
                SubsonicEditor(server: server) { await onChanged() }
            }
        }
    }

    private func push() async {
        busy = true
        errorText = nil
        defer { busy = false }
        do {
            _ = try await APIClient.shared.setSubsonicAudio(id: server.id, keep: keep, mp3: keepMp3, castMp3: castMp3)
            await onChanged()
        } catch {
            errorText = tfSubsonicMessage(of: error)
            keep = server.keep
            keepMp3 = server.keepMp3
            castMp3 = server.castMp3
        }
    }
}

// MARK: - 加 / 改

private struct SubsonicEditor: View {

    /// nil 表示新加。
    let server: SubsonicServer?
    let onDone: () async -> Void

    @Environment(\.dismiss) private var dismiss

    @State private var name = ""
    @State private var url = ""
    @State private var user = ""
    @State private var password = ""
    @State private var adminPass = ""
    @State private var report: SubsonicReport?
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
                    TextField("名字（可留空）", text: $name)
                    TextField("http://192.168.1.20:4533", text: $url)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .keyboardType(.URL)
                    TextField("用户名", text: $user)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    SecureField(server == nil ? "密码" : "密码（留空就用原来那个）", text: $password)
                    SecureField("管理密码（洛雪读渠道用，可留空）", text: $adminPass)
                } header: {
                    Text(server == nil ? "新服务器" : "改服务器")
                } footer: {
                    Text("地址填到端口为止，比如 http://192.168.1.20:4533。")
                }

                Section {
                    Button {
                        Task { await tryIt() }
                    } label: {
                        Text(busy ? "正在试…" : "试一下")
                    }
                    .disabled(busy || url.trimmingCharacters(in: .whitespaces).isEmpty)
                }

                if let report {
                    Section("试的结果") {
                        ForEach(Array(report.steps.enumerated()), id: \.offset) { _, step in
                            HStack {
                                Image(systemName: step.ok ? "checkmark.circle" : "xmark.circle")
                                    .foregroundStyle(step.ok ? TF.ok : TF.bad)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(step.title)
                                        .font(.system(size: 14))
                                        .foregroundStyle(TF.ink)
                                    if let detail = step.detail, !detail.isEmpty {
                                        Text(detail)
                                            .font(.system(size: 12))
                                            .foregroundStyle(TF.ink3)
                                    }
                                }
                                Spacer(minLength: 8)
                                Text("\(step.ms) 毫秒")
                                    .font(.system(size: 12))
                                    .foregroundStyle(TF.ink3)
                            }
                        }
                        if let error = report.error, !error.isEmpty {
                            Text(error)
                                .font(.system(size: 13))
                                .foregroundStyle(TF.bad)
                        }
                        if let info = report.info {
                            LabeledContent("接口", value: info.api)
                            LabeledContent("OpenSubsonic", value: info.openSubsonic ? "是" : "不是")
                            if let songs = info.songs {
                                LabeledContent("歌曲", value: "\(songs)")
                            }
                            if info.scanning == true {
                                Text("服务器正在扫描。")
                                    .font(.system(size: 13))
                                    .foregroundStyle(TF.ink3)
                            }
                        }
                    }

                    if !report.samples.isEmpty {
                        Section("搜到的歌") {
                            ForEach(Array(report.samples.enumerated()), id: \.offset) { _, sample in
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(sample.title)
                                        .font(.system(size: 14))
                                        .foregroundStyle(TF.ink)
                                    Text([sample.artist, sample.album].compactMap { $0 }.joined(separator: " · "))
                                        .font(.system(size: 12))
                                        .foregroundStyle(TF.ink3)
                                    if let note = sample.note, !note.isEmpty {
                                        Text(note)
                                            .font(.system(size: 12))
                                            .foregroundStyle(TF.bad)
                                    }
                                }
                            }
                        }
                    }
                }
            }
            .navigationTitle(server == nil ? "添加服务器" : "改服务器")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    Button("取消") { dismiss() }
                }
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button("保存") { Task { await save() } }
                        .disabled(busy || url.trimmingCharacters(in: .whitespaces).isEmpty || user.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
            .tfScheme()
            .task {
                if let server {
                    name = server.name
                    url = server.url
                    user = server.user
                }
            }
        }
    }

    private func draft() -> SubsonicDraft {
        SubsonicDraft(
            name: name.trimmingCharacters(in: .whitespaces),
            url: url.trimmingCharacters(in: .whitespaces),
            user: user.trimmingCharacters(in: .whitespaces),
            password: password,
            adminPass: adminPass
        )
    }

    private func tryIt() async {
        busy = true
        errorText = nil
        defer { busy = false }
        do {
            report = try await APIClient.shared.trySubsonic(id: server?.id, draft: draft())
        } catch {
            report = nil
            errorText = tfSubsonicMessage(of: error)
        }
    }

    private func save() async {
        busy = true
        errorText = nil
        defer { busy = false }
        do {
            _ = try await APIClient.shared.saveSubsonic(id: server?.id, draft: draft())
            await onDone()
            dismiss()
        } catch {
            errorText = tfSubsonicMessage(of: error)
        }
    }
}
