import SwiftUI

// MARK: - 模型

/// 一个在线音源的健康状况（服务端 `online.Health`）。
struct OnlineSourceHealth: Decodable, Identifiable, Hashable {
    let source: String
    let label: String?
    let kind: String?
    let brand: String?
    let badge: String?
    let enabled: Bool
    let ok: Int
    let failed: Int
    let lastMs: Int64?
    let lastAtMs: Int64?
    let lastError: String?
    let openUntilMs: Int64?

    var id: String { source }
    var displayName: String { label?.isEmpty == false ? label! : source }
}

struct OnlineSourcesResponse: Decodable {
    let sources: [OnlineSourceHealth]
}

/// 一条运行日志（服务端 `logx.Entry`）。
struct LogEntry: Decodable, Identifiable, Hashable {
    let seq: UInt64
    let time: String
    let level: String
    let topic: String?
    let message: String
    let attrs: [String: String]?

    var id: UInt64 { seq }

    var clock: String {
        // 服务端给的是 RFC3339；只留时分秒。
        if let index = time.firstIndex(of: "T") {
            let rest = time[time.index(after: index)...]
            return String(rest.prefix(8))
        }
        return time
    }
}

struct LogsResponse: Decodable {
    let entries: [LogEntry]
    let topics: [String]?
}

/// 服务端更新状态（服务端 `update.Status`）。
struct UpdateStatus: Decodable {
    let enabled: Bool
    let current: String
    let latest: String?
    let newer: Bool
    let url: String?
    let notes: String?
    let published: String?
    let checkedMs: Int64?
    let error: String?
    let installable: Bool
    let packaged: Bool
    let early: Bool
    let failed: String?
    let image: String?
}

// MARK: - 在线音源

/// 补全封面和歌词的进度（服务端 fillStatus）。
struct FillStatus: Decodable {
    let on: Bool
    let running: Bool
    /// 正在找的话，还剩几张专辑。
    let left: Int
    let asked: Int
    let found: Int
    let lastMs: Int64?
    /// 还有多少首没有封面。
    let missing: Int
}

/// GET /api/library 里 fill 那一项。
struct FillStateResponse: Decodable {
    let fill: FillStatus?
}

struct OnlineSourcesView: View {

    @Environment(\.dismiss) private var dismiss

    @State private var sources: [OnlineSourceHealth] = []
    @State private var fill: FillStatus?
    @State private var loading = false
    @State private var busy: String?
    @State private var errorText: String?

    var body: some View {
        TFSubPage(title: "在线音源") {
            Button("刷新") { Task { await load() } }
                .font(.system(size: 15, weight: .medium))
                .foregroundStyle(TF.ink)
        } content: {
            List {
                if let errorText {
                    Text(errorText)
                        .font(.system(size: 13))
                        .foregroundStyle(TF.bad)
                }
                ForEach(sources) { source in
                    VStack(alignment: .leading, spacing: 4) {
                        HStack {
                            Text(source.displayName)
                                .font(.system(size: 15, weight: .medium))
                                .foregroundStyle(TF.ink)
                            Spacer()
                            if busy == source.source {
                                ProgressView().tint(TF.ink).scaleEffect(0.7)
                            } else {
                                Toggle("", isOn: Binding(
                                    get: { source.enabled },
                                    set: { value in Task { await set(source.source, enabled: value) } }
                                ))
                                .labelsHidden()
                                .tint(TF.teal)
                            }
                        }
                        Text(statusLine(source))
                            .font(.system(size: 12))
                            .foregroundStyle(TF.ink3)
                        if let error = source.lastError, !error.isEmpty {
                            Text(error)
                                .font(.system(size: 12))
                                .foregroundStyle(TF.bad)
                                .lineLimit(2)
                        }
                    }
                    .padding(.vertical, 4)
                }

                if let fill {
                    Section {
                        Toggle("补全封面和歌词", isOn: Binding(
                            get: { fill.on },
                            set: { value in Task { await setFill(value) } }
                        ))
                        .tint(TF.teal)
                        .disabled(busy != nil)
                    } footer: {
                        Text(fillNote(fill))
                    }
                }
            }
            .task { await load() }
            .tfScheme()
        }
    }

    private func fillNote(_ fill: FillStatus) -> String {
        guard fill.on else { return "关着：缺的封面显示占位图。" }
        if fill.running { return "正在找，还剩 \(fill.left) 张专辑。" }
        if fill.missing > 0 { return "还有 \(fill.missing) 首没有封面。" }
        return "曲库都有封面了。"
    }

    private func setFill(_ on: Bool) async {
        busy = "fill"
        errorText = nil
        defer { busy = nil }
        do {
            fill = try await APIClient.shared.setFill(on)
        } catch {
            errorText = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
        }
    }

    private func statusLine(_ source: OnlineSourceHealth) -> String {
        var parts = ["成功 \(source.ok)", "失败 \(source.failed)"]
        if let ms = source.lastMs, ms > 0 { parts.append("上次 \(ms) 毫秒") }
        if source.openUntilMs != nil { parts.append("暂时熔断中") }
        return parts.joined(separator: " · ")
    }

    private func load() async {
        loading = true
        errorText = nil
        defer { loading = false }
        do {
            sources = try await APIClient.shared.onlineSources()
        } catch {
            errorText = message(of: error)
        }
        fill = (try? await APIClient.shared.fillState())?.fill
    }

    private func set(_ name: String, enabled: Bool) async {
        busy = name
        errorText = nil
        defer { busy = nil }
        do {
            sources = try await APIClient.shared.setOnlineSource(name: name, enabled: enabled)
        } catch {
            errorText = message(of: error)
        }
    }

    private func message(of error: Error) -> String {
        (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
    }
}

// MARK: - 运行日志

struct LogsView: View {

    @State private var entries: [LogEntry] = []
    @State private var topics: [String] = []
    @State private var level = ""
    @State private var topic = ""
    @State private var keyword = ""
    @State private var loading = false
    @State private var errorText: String?

    private static let levels = ["", "info", "warn", "error"]

    var body: some View {
        TFSubPage(title: "运行日志") {
            Button(loading ? "读取中…" : "刷新") { Task { await load() } }
                .font(.system(size: 15, weight: .medium))
                .foregroundStyle(TF.ink)
                .disabled(loading)
        } content: {
            VStack(spacing: 0) {
                VStack(spacing: 8) {
                    HStack(spacing: 8) {
                        ForEach(Self.levels, id: \.self) { item in
                            Button {
                                level = item
                                Task { await load() }
                            } label: {
                                Text(item.isEmpty ? "全部" : item)
                                    .font(.system(size: 13, weight: level == item ? .semibold : .regular))
                                    .foregroundStyle(level == item ? TF.ink : TF.ink2)
                                    .padding(.horizontal, 12)
                                    .frame(height: 32)
                                    .background(Capsule().fill(level == item ? TF.ink.opacity(0.18) : TF.ink.opacity(0.08)))
                            }
                            .buttonStyle(.plain)
                        }
                        Spacer(minLength: 0)
                    }
                    if !topics.isEmpty {
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 8) {
                                ForEach(topics, id: \.self) { item in
                                    Button {
                                        topic = topic == item ? "" : item
                                        Task { await load() }
                                    } label: {
                                        Text(item)
                                            .font(.system(size: 12, weight: topic == item ? .semibold : .regular))
                                            .foregroundStyle(topic == item ? TF.ink : TF.ink2)
                                            .padding(.horizontal, 10)
                                            .frame(height: 28)
                                            .background(Capsule().fill(topic == item ? TF.ink.opacity(0.18) : TF.ink.opacity(0.08)))
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                        }
                    }
                    TFSearchField(placeholder: "在日志里找关键词", text: $keyword) {
                        Task { await load() }
                    }
                }
                .padding(.horizontal, 16)
                .padding(.top, 8)
                .padding(.bottom, 10)

                if let errorText {
                    Text(errorText)
                        .font(.system(size: 13))
                        .foregroundStyle(TF.bad)
                        .padding(.horizontal, 16)
                }

                List(entries) { entry in
                    VStack(alignment: .leading, spacing: 3) {
                        HStack(spacing: 6) {
                            Text(entry.clock)
                                .font(.system(size: 11, design: .monospaced))
                                .foregroundStyle(TF.ink3)
                            Text(entry.level)
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundStyle(color(of: entry.level))
                            if let topic = entry.topic, !topic.isEmpty {
                                Text(topic)
                                    .font(.system(size: 11))
                                    .foregroundStyle(TF.ink3)
                            }
                        }
                        Text(entry.message)
                            .font(.system(size: 13))
                            .foregroundStyle(TF.ink)
                        if let attrs = entry.attrs, !attrs.isEmpty {
                            Text(attrs.map { "\($0.key)=\($0.value)" }.sorted().joined(separator: "  "))
                                .font(.system(size: 11, design: .monospaced))
                                .foregroundStyle(TF.ink3)
                        }
                    }
                    .padding(.vertical, 2)
                }
                .listStyle(.plain)
            }
            .task { await load() }
            .tfScheme()
        }
    }

    private func color(of level: String) -> Color {
        switch level {
        case "error": return TF.bad
        case "warn": return TF.stone
        default: return TF.ink2
        }
    }

    private func load() async {
        loading = true
        errorText = nil
        defer { loading = false }
        do {
            let result = try await APIClient.shared.logs(
                level: level.isEmpty ? nil : level,
                topic: topic.isEmpty ? nil : topic,
                query: keyword.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : keyword,
                limit: 300
            )
            entries = Array(result.entries.reversed())
            topics = result.topics ?? []
        } catch {
            errorText = message(of: error)
        }
    }

    private func message(of error: Error) -> String {
        (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
    }
}

// MARK: - 更新

struct UpdateView: View {

    @State private var status: UpdateStatus?
    @State private var checking = false
    @State private var errorText: String?

    var body: some View {
        TFSubPage(title: "更新") {
            Button("检查更新") { Task { await check() } }
                .font(.system(size: 15, weight: .medium))
                .foregroundStyle(TF.ink)
                .disabled(checking)
        } content: {
            List {
                if let status {
                    Section("版本") {
                        LabeledContent("当前", value: status.current)
                        LabeledContent("最新", value: status.latest ?? "还没查到")
                        if let published = status.published, !published.isEmpty {
                            LabeledContent("发布时间", value: published)
                        }
                        if let checked = status.checkedMs {
                            LabeledContent("上次检查", value: Self.ago(checked))
                        }
                    }
                    if let error = status.error, !error.isEmpty {
                        Section {
                            Text(error)
                                .font(.system(size: 13))
                                .foregroundStyle(TF.bad)
                        }
                    }
                    if let failed = status.failed, !failed.isEmpty {
                        Section {
                            Text("上次装上的 \(failed) 没能启动。")
                                .font(.system(size: 13))
                                .foregroundStyle(TF.bad)
                        }
                    }
                    if status.newer, let notes = status.notes, !notes.isEmpty {
                        Section("更新说明") {
                            Text(notes)
                                .font(.system(size: 13))
                                .foregroundStyle(TF.ink2)
                        }
                    }
                    if status.packaged {
                        Section {
                            Text("这个版本由包管理器安装：这里只能检查，升级请在 NAS 上用包管理器。")
                                .font(.system(size: 12))
                                .foregroundStyle(TF.ink3)
                        }
                    }
                } else if checking {
                    ProgressView("正在检查…")
                }
                if let errorText {
                    Text(errorText)
                        .font(.system(size: 13))
                        .foregroundStyle(TF.bad)
                }
            }
            .task { await load() }
            .tfScheme()
        }
    }

    /// 毫秒时间戳 → 「12 分钟前」。
    private static func ago(_ ms: Int64) -> String {
        let seconds = max(0, Int(Date().timeIntervalSince1970) - Int(ms / 1000))
        if seconds < 60 { return "刚刚" }
        if seconds < 3600 { return "\(seconds / 60) 分钟前" }
        if seconds < 86400 { return "\(seconds / 3600) 小时前" }
        return "\(seconds / 86400) 天前"
    }

    private func load() async {
        errorText = nil
        do {
            status = try await APIClient.shared.updateStatus()
        } catch {
            errorText = message(of: error)
        }
    }

    private func check() async {
        checking = true
        errorText = nil
        defer { checking = false }
        do {
            status = try await APIClient.shared.checkUpdate()
        } catch {
            errorText = message(of: error)
        }
    }

    private func message(of error: Error) -> String {
        (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
    }
}

// MARK: - 改密码

struct PasswordView: View {

    @Environment(\.dismiss) private var dismiss

    @State private var current = ""
    @State private var next = ""
    @State private var confirm = ""
    @State private var busy = false
    @State private var errorText: String?
    @State private var done = false

    var body: some View {
        TFSubPage(title: "我的账号") {
            List {
                Section {
                    SecureField("当前密码", text: $current)
                    SecureField("新密码（至少 8 位）", text: $next)
                    SecureField("再输一遍新密码", text: $confirm)
                }
                if let errorText {
                    Text(errorText)
                        .font(.system(size: 13))
                        .foregroundStyle(TF.bad)
                }
                if done {
                    Text("密码已改好。")
                        .font(.system(size: 13))
                        .foregroundStyle(TF.ok)
                }
                Section {
                    Button {
                        Task { await save() }
                    } label: {
                        Text(busy ? "正在保存…" : "保存")
                    }
                    .disabled(busy || current.isEmpty || next.count < 8 || next != confirm)
                }
            }
            .tfScheme()
        }
    }

    private func save() async {
        busy = true
        errorText = nil
        done = false
        defer { busy = false }
        do {
            try await APIClient.shared.changePassword(current: current, new: next)
            done = true
            current = ""
            next = ""
            confirm = ""
        } catch {
            errorText = message(of: error)
        }
    }

    private func message(of error: Error) -> String {
        (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
    }
}
