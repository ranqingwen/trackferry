import SwiftUI

// MARK: - 模型

/// 服务端对音乐文件夹的体检（`fscheck.Music`）。
struct MusicFolderCheck: Decodable {
    let path: String
    let readable: Bool
    let readOnly: Bool
    let topLevelEntries: Int
    let note: String?
    let error: String?
}

/// 额外加进来的一个文件夹。
struct ExtraFolderState: Decodable, Identifiable, Hashable {
    let name: String
    let dir: String
    let readable: Bool
    /// `missing` 不在 / `denied` 没权限 / `empty` 是空的。
    let error: String?

    var id: String { dir }

    var statusText: String {
        switch error {
        case "missing": return "这个文件夹不在了"
        case "denied": return "没有权限读"
        case "empty": return "里面没有歌"
        case .some(let other): return other
        case nil: return readable ? "正常" : "读不了"
        }
    }
}

/// 浏览文件夹时的一项。
struct FolderChoice: Decodable, Hashable, Identifiable {
    let name: String
    let path: String

    var id: String { path }
}

/// `GET /api/library/folder/browse`。
struct FolderBrowseResponse: Decodable {
    /// 当前这一层的完整路径；刚打开时为空。
    let dir: String
    let parent: String
    /// 飞牛应用包里用户授权过的文件夹。
    let authorized: [FolderChoice]
    let dirs: [FolderChoice]
}

/// `PUT /api/library/folder/dir` 的返回。
struct FolderDirResponse: Decodable {
    let dir: String
    let folderConfiguredDir: String?
    let folder: MusicFolderCheck?
    let use: LibrarySources?
    let library: LibraryStatus?
}

/// 增删额外文件夹后的返回。
struct FolderChangedResponse: Decodable {
    let folderExtra: [ExtraFolderState]
    let folder: MusicFolderCheck?
    let use: LibrarySources?
    let library: LibraryStatus?
}

struct FoldersSettingResponse: Decodable {
    let foldersEnabled: Bool
    let foldersAvailable: Bool
}

struct ScanStartedResponse: Decodable {
    let started: Bool
}

private func tfFolderMessage(of error: Error) -> String {
    (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
}

// MARK: - 音乐文件夹

/// 音乐文件夹：主文件夹放哪、额外再加哪些、文件夹视图开不开、马上扫一遍。
struct MusicFolderSettingsView: View {

    @State private var check: MusicFolderCheck?
    @State private var configuredDir = ""
    @State private var mainDir = ""
    @State private var extra: [ExtraFolderState] = []
    @State private var foldersEnabled = false
    @State private var foldersAvailable = true
    @State private var library: LibraryStatus?

    @State private var dirDraft = ""
    @State private var moveFiles = false
    @State private var extraDraft = ""
    @State private var busy = false
    @State private var errorText: String?
    @State private var toast: String?
    /// 正在给哪个输入框挑文件夹：`dir` 主文件夹，`extra` 额外文件夹。
    @State private var picking: String?

    var body: some View {
        TFSubPage(title: "音乐文件夹") {
            List {
                if let errorText {
                    Text(errorText)
                        .font(.system(size: 13))
                        .foregroundStyle(TF.bad)
                }

                Section("主文件夹") {
                    if let check {
                        LabeledContent("位置", value: check.path.isEmpty ? "还没设" : check.path)
                        LabeledContent("能读", value: check.readable ? "能" : "不能")
                        LabeledContent("只读", value: check.readOnly ? "是" : "不是")
                        LabeledContent("顶层条目", value: "\(check.topLevelEntries)")
                        if let note = check.note, !note.isEmpty {
                            Text(note)
                                .font(.system(size: 13))
                                .foregroundStyle(TF.ink2)
                        }
                        if let err = check.error, !err.isEmpty {
                            Text(err)
                                .font(.system(size: 13))
                                .foregroundStyle(TF.bad)
                        }
                    } else {
                        Text("还没读到。")
                            .foregroundStyle(TF.ink3)
                    }
                    if !mainDir.isEmpty, mainDir != check?.path {
                        LabeledContent("实际在用", value: mainDir)
                    }
                }

                Section {
                    TextField("/vol1/1000/Music", text: $dirDraft)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .keyboardType(.URL)
                    Toggle("把歌一起搬过去", isOn: $moveFiles)
                        .tint(TF.teal)
                    Button {
                        picking = "dir"
                    } label: {
                        Text("浏览文件夹…")
                    }
                    .disabled(busy)
                    Button {
                        Task { await saveDir(dirDraft) }
                    } label: {
                        Text("保存路径")
                    }
                    .disabled(busy || dirDraft.trimmingCharacters(in: .whitespaces).isEmpty)
                    Button {
                        Task { await saveDir("") }
                    } label: {
                        Text("恢复默认目录")
                    }
                    .disabled(busy)
                } header: {
                    Text("改路径")
                } footer: {
                    Text("换路径后曲库会重新扫一遍。不勾「搬过去」的话，新路径里有什么就扫什么。")
                }

                Section {
                    if extra.isEmpty {
                        Text("还没加。")
                            .foregroundStyle(TF.ink3)
                    }
                    ForEach(extra) { item in
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(item.name)
                                    .font(.system(size: 15, weight: .medium))
                                    .foregroundStyle(TF.ink)
                                Text(item.dir)
                                    .font(.system(size: 12))
                                    .foregroundStyle(TF.ink3)
                                Text(item.statusText)
                                    .font(.system(size: 12))
                                    .foregroundStyle(item.error == nil ? TF.ink3 : TF.bad)
                            }
                            Spacer(minLength: 8)
                            Button(role: .destructive) {
                                Task { await removeExtra(item.name) }
                            } label: {
                                Image(systemName: "minus.circle")
                            }
                            .buttonStyle(.plain)
                            .disabled(busy)
                        }
                        .padding(.vertical, 2)
                    }

                    TextField("/vol2/1000/Live", text: $extraDraft)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .keyboardType(.URL)
                    Button {
                        picking = "extra"
                    } label: {
                        Text("浏览文件夹…")
                    }
                    .disabled(busy)
                    Button {
                        Task { await addExtra() }
                    } label: {
                        Text("添加文件夹")
                    }
                    .disabled(busy || extraDraft.trimmingCharacters(in: .whitespaces).isEmpty)
                } header: {
                    Text("额外的文件夹")
                } footer: {
                    Text("主文件夹之外还想扫的目录，比如现场录音。移除只把歌从曲库里拿掉，硬盘上的文件不动。")
                }

                Section {
                    Toggle("在曲库里显示文件夹视图", isOn: Binding(
                        get: { foldersEnabled },
                        set: { value in Task { await setFolders(value) } }
                    ))
                    .tint(TF.teal)
                    .disabled(busy || !foldersAvailable)
                } footer: {
                    Text(foldersAvailable ? "打开后，曲库页可以按硬盘上的目录一层层翻。" : "现在用不了：只有 Docker 版或飞牛应用包带文件夹视图。")
                }

                Section("扫描") {
                    if let library {
                        LabeledContent("歌曲", value: "\(library.tracks)")
                        LabeledContent("正在扫描", value: library.running ? "是" : "否")
                    }
                    Button {
                        Task { await scan() }
                    } label: {
                        Text("马上扫一遍")
                    }
                    .disabled(busy)
                }
            }
            .tfScheme()
            .task { await load() }
            .refreshable { await load() }
            .sheet(item: Binding(
                get: { picking.map { PickTarget(id: $0) } },
                set: { picking = $0?.id }
            )) { target in
                FolderPickerSheet { picked in
                    if target.id == "dir" {
                        dirDraft = picked
                    } else {
                        extraDraft = picked
                    }
                }
            }
            .overlay(alignment: .top) {
                if let toast {
                    Text(toast)
                        .font(.system(size: 13))
                        .foregroundStyle(TF.ink)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 8)
                        .background(TF.ink.opacity(0.12), in: Capsule())
                        .padding(.top, 8)
                }
            }
        }
    }

    private struct PickTarget: Identifiable {
        let id: String
    }

    private func say(_ text: String) {
        toast = text
        Task {
            try? await Task.sleep(nanoseconds: 1_800_000_000)
            if toast == text { toast = nil }
        }
    }

    // MARK: 动作

    private func load() async {
        do {
            let status = try await APIClient.shared.libraryStatus()
            check = status.folder
            configuredDir = status.folderConfiguredDir ?? ""
            mainDir = status.folderMainDir ?? ""
            extra = status.folderExtra ?? []
            foldersEnabled = status.foldersEnabled ?? false
            foldersAvailable = status.foldersAvailable ?? false
            library = status.library
            if dirDraft.isEmpty { dirDraft = configuredDir }
            errorText = nil
        } catch {
            errorText = tfFolderMessage(of: error)
        }
    }

    private func saveDir(_ raw: String) async {
        let dir = raw.trimmingCharacters(in: .whitespaces)
        busy = true
        errorText = nil
        defer { busy = false }
        do {
            let result = try await APIClient.shared.setMusicDir(dir, move: moveFiles)
            check = result.folder ?? check
            if let lib = result.library { library = lib }
            dirDraft = result.folderConfiguredDir ?? ""
            say(dir.isEmpty ? "已恢复默认目录" : "路径已改，正在重新扫描")
            await load()
        } catch {
            errorText = tfFolderMessage(of: error)
        }
    }

    private func addExtra() async {
        let dir = extraDraft.trimmingCharacters(in: .whitespaces)
        guard !dir.isEmpty else { return }
        busy = true
        errorText = nil
        defer { busy = false }
        do {
            let result = try await APIClient.shared.addExtraFolder(dir)
            extra = result.folderExtra
            extraDraft = ""
            say("已添加")
            await load()
        } catch {
            errorText = tfFolderMessage(of: error)
        }
    }

    private func removeExtra(_ name: String) async {
        busy = true
        errorText = nil
        defer { busy = false }
        do {
            let result = try await APIClient.shared.removeExtraFolder(name: name)
            extra = result.folderExtra
            say("已移除")
        } catch {
            errorText = tfFolderMessage(of: error)
        }
    }

    private func setFolders(_ on: Bool) async {
        busy = true
        errorText = nil
        defer { busy = false }
        do {
            let result = try await APIClient.shared.setFoldersEnabled(on)
            foldersEnabled = result.foldersEnabled
            foldersAvailable = result.foldersAvailable
        } catch {
            errorText = tfFolderMessage(of: error)
            await load()
        }
    }

    private func scan() async {
        busy = true
        errorText = nil
        defer { busy = false }
        do {
            let result = try await APIClient.shared.startLibraryScan()
            say(result.started ? "已经开始扫描" : "现在没法扫，可能正在扫")
        } catch {
            errorText = tfFolderMessage(of: error)
        }
    }
}

// MARK: - 挑文件夹

/// 一层一层往里翻，选一个目录。
private struct FolderPickerSheet: View {

    let onPick: (String) -> Void

    @Environment(\.dismiss) private var dismiss

    @State private var current = ""
    @State private var parent = ""
    @State private var authorized: [FolderChoice] = []
    @State private var dirs: [FolderChoice] = []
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

                Section("现在的位置") {
                    Text(current.isEmpty ? "最外层" : current)
                        .font(.system(size: 14))
                        .foregroundStyle(TF.ink2)
                    if !current.isEmpty {
                        Button {
                            Task { await browse(parent) }
                        } label: {
                            Label("上一级", systemImage: "arrow.up.left")
                        }
                        .disabled(busy)
                    }
                }

                if !authorized.isEmpty {
                    Section("授权过的文件夹") {
                        ForEach(authorized) { item in
                            Button {
                                onPick(item.path)
                                dismiss()
                            } label: {
                                Label(item.name, systemImage: "folder")
                            }
                        }
                    }
                }

                Section("文件夹") {
                    if dirs.isEmpty {
                        Text("这一层没有文件夹。")
                            .foregroundStyle(TF.ink3)
                    }
                    ForEach(dirs) { item in
                        Button {
                            Task { await browse(item.path) }
                        } label: {
                            HStack {
                                Label(item.name, systemImage: "folder")
                                Spacer(minLength: 0)
                                Image(systemName: "chevron.right")
                                    .font(.system(size: 12))
                                    .foregroundStyle(TF.ink3)
                            }
                        }
                        .disabled(busy)
                    }
                }
            }
            .navigationTitle("挑文件夹")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    Button("取消") { dismiss() }
                }
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button("选这里") {
                        onPick(current)
                        dismiss()
                    }
                    .disabled(current.isEmpty)
                }
            }
            .tfScheme()
            .task { await browse("") }
        }
    }

    private func browse(_ dir: String) async {
        busy = true
        errorText = nil
        defer { busy = false }
        do {
            let result = try await APIClient.shared.folderBrowse(dir: dir)
            current = result.dir
            parent = result.parent
            authorized = result.authorized
            dirs = result.dirs
        } catch {
            errorText = tfFolderMessage(of: error)
        }
    }
}
