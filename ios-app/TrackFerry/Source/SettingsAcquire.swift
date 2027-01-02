import SwiftUI

// MARK: - 模型

/// 转存设置（服务端 `acquire.Settings`）。
struct AcquireSettings: Codable {
    var autoFavorite: Bool
    var autoPlaylist: Bool
    var autoScan: Bool
    /// 存放位置的编号；空着就用默认那个。
    var place: String
    var subdir: String
    /// `flat` 歌手 - 歌名 / `nested` 歌手/专辑/歌手 - 歌名。
    var layout: String
    /// `lossless` 无损优先 / `high` 高品质 MP3。
    var preferQuality: String
    /// `skip` 已有就跳过 / `upgrade` 有损就升级成无损。
    var duplicatePolicy: String
    var embedTags: Bool
    var embedCover: Bool
    var embedLyrics: Bool
    var lrc: Bool
    var saveAlbumCover: Bool

    static let `default` = AcquireSettings(
        autoFavorite: true,
        autoPlaylist: true,
        autoScan: true,
        place: "",
        subdir: "",
        layout: "flat",
        preferQuality: "lossless",
        duplicatePolicy: "skip",
        embedTags: true,
        embedCover: true,
        embedLyrics: true,
        lrc: true,
        saveAlbumCover: false
    )
}

/// 一个可以存放下载文件的位置。
struct AcquirePlace: Decodable, Identifiable, Hashable {
    let id: String
    let label: String
    let root: String
    let mounted: Bool
    let writable: Bool
    let freeBytes: Int64?
}

/// 下载目录的现状。
struct AcquireDirInfo: Decodable {
    let dir: String
    let effectiveDir: String
    let place: String
    let places: [AcquirePlace]
    let mounted: Bool
    let writable: Bool
    let subsonicReady: Bool
    let subsonicCount: Int
    let ready: Bool
    let freeBytes: Int64?
    let diskBytes: Int64?
    let downloadedFiles: Int
    let downloadedBytes: Int64
    let error: String?
}

/// 队列里的一条。
struct AcquireCenterTask: Decodable, Identifiable, Hashable {
    let id: String
    let key: String?
    let source: String?
    let origin: String?
    let title: String
    let artist: String
    let album: String?
    let status: String
    let message: String?
    let savedPath: String?
    let format: String?
    let bytes: Int64?
    let trackId: Int64?
    let createdMs: Int64
    let updatedMs: Int64

    var isActive: Bool {
        ["queued", "downloading", "tagging", "scanning"].contains(status)
    }

    var statusText: String {
        switch status {
        case "queued": return "排队中"
        case "downloading": return "下载中"
        case "tagging": return "写标签"
        case "scanning": return "等扫描"
        case "done": return "已入库"
        case "existed": return "曲库已有"
        case "failed": return "失败"
        default: return status
        }
    }
}

/// `GET /api/acquire`：设置、目录现状、任务队列。
struct AcquireCenter: Decodable {
    let settings: AcquireSettings
    let status: AcquireDirInfo
    let tasks: [AcquireCenterTask]
}

private func tfAcquireMessage(of error: Error) -> String {
    (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
}

private func tfAcquireBytes(_ value: Int64?) -> String {
    guard let value else { return "—" }
    let units = ["B", "KB", "MB", "GB", "TB"]
    var size = Double(value)
    var index = 0
    while size >= 1024, index < units.count - 1 {
        size /= 1024
        index += 1
    }
    return index == 0 ? "\(Int(size)) \(units[index])" : String(format: "%.1f %@", size, units[index])
}

// MARK: - 下载转存

/// 「下载转存」：线上听过的歌存到这台 NAS 上。
struct AcquireSettingsView: View {

    @State private var settings = AcquireSettings.default
    @State private var status: AcquireDirInfo?
    @State private var tasks: [AcquireCenterTask] = []
    @State private var loaded = false
    @State private var busy = false
    @State private var errorText: String?
    @State private var toast: String?

    var body: some View {
        TFSubPage(title: "下载转存") {
            List {
                if let errorText {
                    Text(errorText)
                        .font(.system(size: 13))
                        .foregroundStyle(TF.bad)
                }

                if let status {
                    Section("下载目录") {
                        LabeledContent("位置", value: status.effectiveDir.isEmpty ? "还没定" : status.effectiveDir)
                        LabeledContent("状态", value: status.ready ? "可以用" : "不能用")
                        LabeledContent("剩余空间", value: tfAcquireBytes(status.freeBytes))
                        LabeledContent("已经下载", value: "\(status.downloadedFiles) 个文件，\(tfAcquireBytes(status.downloadedBytes))")
                        if let error = status.error, !error.isEmpty {
                            Text(error)
                                .font(.system(size: 13))
                                .foregroundStyle(TF.bad)
                        }
                    }

                    if status.places.count > 1 {
                        Section("存到哪儿") {
                            ForEach(status.places) { place in
                                Button {
                                    settings.place = place.id
                                } label: {
                                    HStack {
                                        VStack(alignment: .leading, spacing: 2) {
                                            Text(place.label)
                                                .font(.system(size: 15))
                                                .foregroundStyle(TF.ink)
                                            Text(place.root)
                                                .font(.system(size: 12))
                                                .foregroundStyle(TF.ink3)
                                        }
                                        Spacer(minLength: 8)
                                        if settings.place == place.id {
                                            Image(systemName: "checkmark")
                                                .foregroundStyle(TF.teal)
                                        } else if !place.mounted || !place.writable {
                                            Text(place.mounted ? "不能写" : "没挂上")
                                                .font(.system(size: 12))
                                                .foregroundStyle(TF.bad)
                                        }
                                    }
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                }

                Section {
                    TextField("子目录（可留空）", text: binding(\.subdir))
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    Picker("文件怎么摆", selection: binding(\.layout)) {
                        Text("歌手 - 歌名").tag("flat")
                        Text("歌手 / 专辑 / 歌手 - 歌名").tag("nested")
                    }
                    Picker("音质", selection: binding(\.preferQuality)) {
                        Text("无损优先").tag("lossless")
                        Text("高品质 MP3").tag("high")
                    }
                    Picker("曲库已有这首歌", selection: binding(\.duplicatePolicy)) {
                        Text("跳过").tag("skip")
                        Text("有损就升级成无损").tag("upgrade")
                    }
                } header: {
                    Text("怎么存")
                } footer: {
                    Text("升级只在「无损优先」时有效。")
                }

                Section("入库之后") {
                    Toggle("自动收藏", isOn: binding(\.autoFavorite))
                        .tint(TF.teal)
                    Toggle("自动加进原来的歌单", isOn: binding(\.autoPlaylist))
                        .tint(TF.teal)
                    Toggle("自动让曲库扫描", isOn: binding(\.autoScan))
                        .tint(TF.teal)
                }

                Section("写进文件里") {
                    Toggle("标签（歌名、歌手、专辑）", isOn: binding(\.embedTags))
                        .tint(TF.teal)
                    Toggle("封面", isOn: binding(\.embedCover))
                        .tint(TF.teal)
                    Toggle("歌词", isOn: binding(\.embedLyrics))
                        .tint(TF.teal)
                    Toggle("另存一份 .lrc", isOn: binding(\.lrc))
                        .tint(TF.teal)
                    Toggle("专辑封面单独存一张", isOn: binding(\.saveAlbumCover))
                        .tint(TF.teal)
                }

                Section {
                    Button {
                        Task { await save() }
                    } label: {
                        Text(busy ? "正在保存…" : "保存设置")
                    }
                    .disabled(busy || !loaded)
                }

                Section("队列（\(tasks.count)）") {
                    if tasks.isEmpty {
                        Text("队列是空的。")
                            .foregroundStyle(TF.ink3)
                    }
                    ForEach(tasks) { task in
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(task.title)
                                    .font(.system(size: 15, weight: .medium))
                                    .foregroundStyle(TF.ink)
                                    .lineLimit(1)
                                Text([task.artist, task.album].compactMap { $0 }.joined(separator: " · "))
                                    .font(.system(size: 12))
                                    .foregroundStyle(TF.ink3)
                                    .lineLimit(1)
                                if let message = task.message, !message.isEmpty {
                                    Text(message)
                                        .font(.system(size: 12))
                                        .foregroundStyle(task.status == "failed" ? TF.bad : TF.ink3)
                                        .lineLimit(2)
                                }
                            }
                            Spacer(minLength: 8)
                            Text(task.statusText)
                                .font(.system(size: 12))
                                .foregroundStyle(task.status == "failed" ? TF.bad : (task.isActive ? TF.teal : TF.ink3))
                        }
                        .padding(.vertical, 2)
                    }

                    Button {
                        Task { await retryFailed() }
                    } label: {
                        Text("重试失败的")
                    }
                    .disabled(busy || !tasks.contains { $0.status == "failed" })

                    Button {
                        Task { await queueMissing() }
                    } label: {
                        Text("把最近缺的歌转存过来（最多 50 首）")
                    }
                    .disabled(busy)

                    Button {
                        Task { await scanNow() }
                    } label: {
                        Text("让曲库马上扫一遍")
                    }
                    .disabled(busy)

                    Button(role: .destructive) {
                        Task { await clearFinished() }
                    } label: {
                        Text("清掉已完成的记录")
                    }
                    .disabled(busy)
                }
            }
            .tfScheme()
            .task {
                await load()
                // 队列里有活儿就隔几秒看一眼。
                while !Task.isCancelled {
                    try? await Task.sleep(nanoseconds: 5_000_000_000)
                    if tasks.contains(where: \.isActive) {
                        await load(quiet: true)
                    }
                }
            }
            .refreshable { await load() }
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

    private func binding<T>(_ keyPath: WritableKeyPath<AcquireSettings, T>) -> Binding<T> {
        Binding(
            get: { settings[keyPath: keyPath] },
            set: { settings[keyPath: keyPath] = $0 }
        )
    }

    private func say(_ text: String) {
        toast = text
        Task {
            try? await Task.sleep(nanoseconds: 1_800_000_000)
            if toast == text { toast = nil }
        }
    }

    private func apply(_ center: AcquireCenter) {
        status = center.status
        tasks = center.tasks
    }

    // MARK: 动作

    private func load(quiet: Bool = false) async {
        if !quiet { busy = true }
        defer { if !quiet { busy = false } }
        do {
            let center = try await APIClient.shared.acquireCenter()
            apply(center)
            if !loaded {
                settings = center.settings
                loaded = true
            }
            if !quiet { errorText = nil }
        } catch {
            if !quiet { errorText = tfAcquireMessage(of: error) }
        }
    }

    private func save() async {
        busy = true
        errorText = nil
        defer { busy = false }
        do {
            apply(try await APIClient.shared.saveAcquireSettings(settings))
            say("已保存")
        } catch {
            errorText = tfAcquireMessage(of: error)
        }
    }

    private func retryFailed() async {
        busy = true
        errorText = nil
        defer { busy = false }
        do {
            apply(try await APIClient.shared.acquireRetry(id: nil))
            say("已重新排队")
        } catch {
            errorText = tfAcquireMessage(of: error)
        }
    }

    private func queueMissing() async {
        busy = true
        errorText = nil
        defer { busy = false }
        do {
            apply(try await APIClient.shared.acquireMissing(limit: 50))
            say("已提交")
        } catch {
            errorText = tfAcquireMessage(of: error)
        }
    }

    private func scanNow() async {
        busy = true
        errorText = nil
        defer { busy = false }
        do {
            apply(try await APIClient.shared.acquireScanNow())
            say("曲库开始扫描")
        } catch {
            errorText = tfAcquireMessage(of: error)
        }
    }

    private func clearFinished() async {
        busy = true
        errorText = nil
        defer { busy = false }
        do {
            apply(try await APIClient.shared.acquireClearFinished())
            say("已清掉")
        } catch {
            errorText = tfAcquireMessage(of: error)
        }
    }
}
