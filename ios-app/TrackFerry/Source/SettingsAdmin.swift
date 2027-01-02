import SwiftUI

// MARK: - 模型

/// 取歌地址（服务端 `publicURLBody`）。
struct PublicURLState: Decodable {
    let url: String?
    let ok: Bool?
    /// `page`（在这一页设的）/ `config`（部署时写死的）/ 空。
    let from: String?
    let config: String?
    /// 这台 NAS 上音箱能访问的局域网地址候选。
    let lanUrls: [String]?
}

/// 探一次取歌地址的结果。
struct PublicURLCheck: Decodable {
    let url: String?
    let ok: Bool?
    /// `unreachable` / `other` / `status`。
    let why: String?
    let detail: String?
    let status: Int?
    let ms: Int64?
}

/// 缓存自己的状态（服务端 `cache.Status`）。
struct CacheStatus: Decodable {
    let mounted: Bool?
    let fallback: String?
    let folder: String?
    let on: Bool?
    let bytes: Int64?
    let songs: Int?
    let freeBytes: Int64?
    let diskBytes: Int64?
}

struct StoragePart: Decodable, Identifiable, Hashable {
    let kind: String
    let path: String?
    let bytes: Int64
    let files: Int?
    let clearable: Bool
    let place: String?
    let movable: Bool?

    var id: String { kind }

    var title: String {
        switch kind {
        case "mp3": return "转码出来的文件"
        case "covers": return "封面"
        case "thumbs": return "缩略图"
        case "db": return "数据库"
        default: return kind
        }
    }
}

struct StoragePlace: Decodable {
    let place: String
    let canCache: Bool
}

struct StorageDisk: Decodable {
    let dir: String?
    let freeBytes: Int64?
    let diskBytes: Int64?
}

struct StorageCacheDir: Decodable {
    let dir: String?
    let by: String?
    let freeBytes: Int64?
    let diskBytes: Int64?
}

/// 缓存与空间（服务端 `storageView`）。
struct StorageView: Decodable {
    let data: StorageDisk
    let songs: CacheStatus?
    let parts: [StoragePart]
    /// 所有缓存共用的上限，MB；-1 是不限。
    let limitMb: Int
    let usedBytes: Int64
    let transcode: StoragePlace
    let songsPlace: StoragePlace
    let cacheDir: StorageCacheDir?
    let packaged: Bool?
}

/// 一位家庭成员（服务端 `usersList` 的 `userView`）。
struct FamilyMember: Decodable, Identifiable, Hashable {
    let id: Int64
    let username: String
    let displayName: String
    let role: String
    let disabled: Bool
    let createdAt: String?
    let deviceCount: Int?
    let listIds: [String]?
    let alarmDevices: [String]?

    var isAdmin: Bool { role == "admin" }
}

// MARK: - 小工具

private func tfAdminMessage(of error: Error) -> String {
    (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
}

/// 字节数 → 「1.2 GB」。
private func tfBytes(_ value: Int64) -> String {
    let units = ["B", "KB", "MB", "GB", "TB"]
    var size = Double(value)
    var index = 0
    while size >= 1024, index < units.count - 1 {
        size /= 1024
        index += 1
    }
    return index == 0 ? "\(Int(size)) \(units[index])" : String(format: "%.1f %@", size, units[index])
}

// MARK: - 取歌地址

/// 取歌地址：音箱被告知去哪取歌。
struct PublicURLView: View {

    @State private var state: PublicURLState?
    @State private var draft = ""
    @State private var busy = false
    @State private var checkText: String?
    @State private var checkOK = false
    @State private var errorText: String?

    var body: some View {
        TFSubPage(title: "取歌地址") {
            List {
                if let errorText {
                    Text(errorText)
                        .font(.system(size: 13))
                        .foregroundStyle(TF.bad)
                }
                if let state {
                    Section {
                        if let current = state.url, !current.isEmpty {
                            LabeledContent("现在用的", value: current)
                            LabeledContent("来自", value: state.from == "page" ? "这一页设的" : "部署时写死的")
                        } else {
                            Text("还没设。音箱取不到歌。")
                                .foregroundStyle(TF.bad)
                        }
                    } footer: {
                        Text("要填这台 NAS 在局域网里的地址，比如 http://192.168.1.10:18561。不能填 127.0.0.1、localhost 或会变动的中继域名。")
                    }

                    Section("改地址") {
                        TextField("http://192.168.1.10:18561", text: $draft)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .keyboardType(.URL)
                        if let lan = state.lanUrls, !lan.isEmpty {
                            ForEach(lan, id: \.self) { candidate in
                                Button {
                                    draft = candidate
                                } label: {
                                    HStack {
                                        Text(candidate)
                                            .font(.system(size: 13))
                                            .foregroundStyle(TF.ink2)
                                        Spacer(minLength: 0)
                                        Image(systemName: "arrow.down.left")
                                            .font(.system(size: 11))
                                            .foregroundStyle(TF.ink3)
                                    }
                                }
                                .buttonStyle(.plain)
                            }
                        }
                        Button {
                            Task { await check() }
                        } label: {
                            Text(busy ? "正在试…" : "试一下")
                        }
                        .disabled(busy || draft.trimmingCharacters(in: .whitespaces).isEmpty)

                        Button {
                            Task { await save() }
                        } label: {
                            Text("保存")
                        }
                        .disabled(busy || draft.trimmingCharacters(in: .whitespaces).isEmpty)

                        if state.from == "page" {
                            Button(role: .destructive) {
                                Task { await reset() }
                            } label: {
                                Text("清空，回到部署时的地址")
                            }
                            .disabled(busy)
                        }
                    }

                    if let checkText {
                        Section {
                            Text(checkText)
                                .font(.system(size: 13))
                                .foregroundStyle(checkOK ? TF.ok : TF.ink2)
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
            let result = try await APIClient.shared.publicURLState()
            state = result
            draft = result.url ?? ""
        } catch {
            errorText = tfAdminMessage(of: error)
        }
    }

    private func check() async {
        busy = true
        errorText = nil
        checkText = nil
        defer { busy = false }
        do {
            let result = try await APIClient.shared.checkPublicURL(draft)
            checkOK = result.ok == true
            if checkOK {
                checkText = "通了：音箱能从这个地址取到歌（\(result.ms ?? 0) 毫秒）。"
            } else {
                switch result.why {
                case "unreachable":
                    checkText = "连不上。从 NAS 自己探外网地址可能不通（路由器不回头），音箱在局域网里未必有问题；先确认地址没填错。"
                case "other":
                    checkText = "这个地址有东西在应答，但不是这台 TrackFerry。"
                case "status":
                    checkText = "页面能打开，但取歌路径没通（HTTP \(result.status ?? 0)）。反代要放行 /stream/。"
                default:
                    checkText = "没通过。"
                }
                if let detail = result.detail, !detail.isEmpty {
                    checkText = (checkText ?? "") + "\n" + detail
                }
            }
        } catch {
            errorText = tfAdminMessage(of: error)
        }
    }

    private func save() async {
        busy = true
        errorText = nil
        defer { busy = false }
        do {
            state = try await APIClient.shared.savePublicURL(draft)
            draft = state?.url ?? draft
        } catch {
            errorText = tfAdminMessage(of: error)
        }
    }

    private func reset() async {
        busy = true
        errorText = nil
        defer { busy = false }
        do {
            state = try await APIClient.shared.resetPublicURL()
            draft = state?.url ?? ""
        } catch {
            errorText = tfAdminMessage(of: error)
        }
    }
}

// MARK: - 缓存与空间

/// 上限下拉里的一项。
private struct LimitChoice: Identifiable {
    let mb: Int
    let label: String

    var id: Int { mb }
}

/// 缓存与空间：数据目录占了多少、各类缓存多大、要不要清。
struct StorageSettingsView: View {

    @State private var state: StorageView?
    @State private var busy = false
    @State private var errorText: String?
    @State private var confirmClear: String?

    private static let limits: [LimitChoice] = [
        LimitChoice(mb: 512, label: "512 MB"), LimitChoice(mb: 1024, label: "1 GB"),
        LimitChoice(mb: 2048, label: "2 GB"), LimitChoice(mb: 4096, label: "4 GB"),
        LimitChoice(mb: 8192, label: "8 GB"), LimitChoice(mb: 16384, label: "16 GB"),
        LimitChoice(mb: 32768, label: "32 GB"), LimitChoice(mb: 102400, label: "100 GB"),
    ]

    var body: some View {
        TFSubPage(title: "缓存与空间") {
            List {
                if let errorText {
                    Text(errorText)
                        .font(.system(size: 13))
                        .foregroundStyle(TF.bad)
                }
                if let state {
                    Section("用量") {
                        LabeledContent("已用", value: tfBytes(state.usedBytes))
                        LabeledContent("上限", value: state.limitMb < 0 ? "不限" : tfBytes(Int64(state.limitMb) * 1024 * 1024))
                        if let free = state.data.freeBytes, let total = state.data.diskBytes, total > 0 {
                            LabeledContent("数据盘", value: "剩 \(tfBytes(free)) / 共 \(tfBytes(total))")
                        }
                        if let dir = state.data.dir {
                            LabeledContent("数据目录", value: dir)
                        }
                    }

                    Section("上限") {
                        Picker("所有缓存共用的上限", selection: Binding(
                            get: { state.limitMb },
                            set: { value in Task { await setLimit(value) } }
                        )) {
                            ForEach(limitChoices(state.limitMb)) { item in
                                Text(item.label).tag(item.mb)
                            }
                        }
                    }

                    if let songs = state.songs {
                        Section("听过的线上歌") {
                            Toggle("留着听过的歌", isOn: Binding(
                                get: { songs.on ?? false },
                                set: { value in Task { await setOn(value) } }
                            ))
                            .tint(TF.teal)
                            LabeledContent("存了", value: "\(songs.songs ?? 0) 首 · \(tfBytes(songs.bytes ?? 0))")
                            if let folder = songs.folder {
                                LabeledContent("放在", value: folder)
                            }
                            if let fallback = songs.fallback, !fallback.isEmpty {
                                Text(fallback)
                                    .font(.system(size: 12))
                                    .foregroundStyle(TF.bad)
                            }
                            Button(role: .destructive) {
                                confirmClear = "songs"
                            } label: {
                                Text("清空听过的歌")
                            }
                            .disabled(busy || (songs.songs ?? 0) == 0)
                        }
                    }

                    Section("其他") {
                        ForEach(state.parts) { part in
                            HStack {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(part.title)
                                        .font(.system(size: 15, weight: .medium))
                                        .foregroundStyle(TF.ink)
                                    Text(part.path ?? "")
                                        .font(.system(size: 11))
                                        .foregroundStyle(TF.ink3)
                                        .lineLimit(1)
                                }
                                Spacer(minLength: 8)
                                VStack(alignment: .trailing, spacing: 2) {
                                    Text(tfBytes(part.bytes))
                                        .font(.system(size: 14))
                                        .foregroundStyle(TF.ink)
                                    if let files = part.files {
                                        Text("\(files) 个文件")
                                            .font(.system(size: 11))
                                            .foregroundStyle(TF.ink3)
                                    }
                                }
                            }
                            .padding(.vertical, 2)
                            .swipeActions(edge: .trailing) {
                                if part.clearable {
                                    Button(role: .destructive) {
                                        confirmClear = part.kind
                                    } label: {
                                        Text("清空")
                                    }
                                }
                            }
                        }
                    }
                } else {
                    HStack { ProgressView().tint(TF.ink); Text("正在读取…").foregroundStyle(TF.ink3) }
                }
            }
            .tfScheme()
            .task { await load() }
            .confirmationDialog("清空后下次用到会重新生成。", isPresented: Binding(
                get: { confirmClear != nil },
                set: { if !$0 { confirmClear = nil } }
            ), titleVisibility: .visible) {
                Button("清空", role: .destructive) {
                    if let kind = confirmClear {
                        Task { await clear(kind) }
                    }
                    confirmClear = nil
                }
                Button("取消", role: .cancel) { confirmClear = nil }
            }
        }
    }

    private func limitChoices(_ have: Int) -> [LimitChoice] {
        var out = Self.limits
        if have > 0, !out.contains(where: { $0.mb == have }) {
            out.append(LimitChoice(mb: have, label: tfBytes(Int64(have) * 1024 * 1024)))
            out.sort { $0.mb < $1.mb }
        }
        out.append(LimitChoice(mb: -1, label: "不限"))
        return out
    }

    private func load() async {
        do {
            state = try await APIClient.shared.storageState()
        } catch {
            errorText = tfAdminMessage(of: error)
        }
    }

    private func setLimit(_ mb: Int) async {
        busy = true
        errorText = nil
        defer { busy = false }
        do {
            _ = try await APIClient.shared.setCacheLimit(limitMB: mb, on: nil)
            await load()
        } catch {
            errorText = tfAdminMessage(of: error)
        }
    }

    private func setOn(_ on: Bool) async {
        busy = true
        errorText = nil
        defer { busy = false }
        do {
            _ = try await APIClient.shared.setCacheLimit(limitMB: nil, on: on)
            await load()
        } catch {
            errorText = tfAdminMessage(of: error)
        }
    }

    private func clear(_ kind: String) async {
        busy = true
        errorText = nil
        defer { busy = false }
        do {
            state = try await APIClient.shared.clearStorage(kind: kind)
        } catch {
            errorText = tfAdminMessage(of: error)
        }
    }
}

// MARK: - 家庭成员

/// 家庭成员：谁有账号、能不能改设置。
struct FamilyMembersView: View {

    @State private var members: [FamilyMember] = []
    @State private var busy = false
    @State private var errorText: String?
    @State private var showAdd = false
    @State private var editing: FamilyMember?

    var body: some View {
        TFSubPage(title: "家庭成员") {
            Button {
                showAdd = true
            } label: {
                Image(systemName: "plus")
            }
            .disabled(busy)
        } content: {
            List {
                if let errorText {
                    Text(errorText)
                        .font(.system(size: 13))
                        .foregroundStyle(TF.bad)
                }
                ForEach(members) { member in
                    Button {
                        editing = member
                    } label: {
                        HStack(spacing: 12) {
                            VStack(alignment: .leading, spacing: 2) {
                                HStack(spacing: 6) {
                                    Text(member.displayName)
                                        .font(.system(size: 15, weight: .medium))
                                        .foregroundStyle(TF.ink)
                                    if member.isAdmin {
                                        Text("管理员")
                                            .font(.system(size: 11))
                                            .foregroundStyle(TF.ink3)
                                            .padding(.horizontal, 6)
                                            .padding(.vertical, 2)
                                            .background(Capsule().strokeBorder(TF.ink.opacity(0.2), lineWidth: 0.5))
                                    }
                                    if member.disabled {
                                        Text("已停用")
                                            .font(.system(size: 11))
                                            .foregroundStyle(TF.bad)
                                    }
                                }
                                Text("@\(member.username) · \(member.deviceCount ?? 0) 台设备")
                                    .font(.system(size: 12))
                                    .foregroundStyle(TF.ink3)
                            }
                            Spacer(minLength: 8)
                            Image(systemName: "chevron.right")
                                .font(.system(size: 13, weight: .medium))
                                .foregroundStyle(TF.ink3)
                        }
                        .padding(.vertical, 2)
                    }
                    .buttonStyle(.plain)
                }
            }
            .tfScheme()
            .task { await load() }
            .sheet(isPresented: $showAdd) {
                FamilyMemberEditor(existing: nil) { await load() }
            }
            .sheet(item: $editing) { member in
                FamilyMemberEditor(existing: member) { await load() }
            }
        }
    }

    private func load() async {
        do {
            members = try await APIClient.shared.familyMembers()
        } catch {
            errorText = tfAdminMessage(of: error)
        }
    }
}

/// 新建或改一位家庭成员。
struct FamilyMemberEditor: View {

    let existing: FamilyMember?
    let onSaved: () async -> Void

    @Environment(\.dismiss) private var dismiss

    @State private var username = ""
    @State private var displayName = ""
    @State private var password = ""
    @State private var disabled = false
    @State private var busy = false
    @State private var errorText: String?
    @State private var confirmDelete = false

    var body: some View {
        NavigationStack {
            List {
                if let errorText {
                    Text(errorText)
                        .font(.system(size: 13))
                        .foregroundStyle(TF.bad)
                }
                Section {
                    if existing == nil {
                        TextField("用户名（1 到 20 个字）", text: $username)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                    } else {
                        LabeledContent("用户名", value: existing?.username ?? "")
                    }
                    TextField("显示名", text: $displayName)
                    if existing == nil {
                        SecureField("密码（至少 8 位）", text: $password)
                    }
                }
                if existing != nil {
                    Section {
                        Toggle("停用这个账号", isOn: $disabled)
                            .tint(TF.teal)
                            .disabled(existing?.isAdmin == true)
                    } footer: {
                        if existing?.isAdmin == true {
                            Text("管理员账号不能停用。")
                        }
                    }
                    Section("重设密码") {
                        SecureField("新密码（至少 8 位）", text: $password)
                        Button {
                            Task { await resetPassword() }
                        } label: {
                            Text("改掉密码")
                        }
                        .disabled(busy || password.count < 8)
                    }
                    if existing?.isAdmin != true {
                        Section {
                            Button(role: .destructive) {
                                confirmDelete = true
                            } label: {
                                Text("删除这个成员")
                            }
                            .disabled(busy)
                        }
                    }
                }
            }
            .navigationTitle(existing == nil ? "添加成员" : "成员")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(busy ? "正在保存…" : "保存") {
                        Task { await save() }
                    }
                    .disabled(busy || !canSave)
                }
            }
            .tfScheme()
            .confirmationDialog("删除后这个账号和它的登录状态都会没了。", isPresented: $confirmDelete, titleVisibility: .visible) {
                Button("删除", role: .destructive) {
                    Task { await remove() }
                }
                Button("取消", role: .cancel) {}
            }
        }
        .task {
            if let existing {
                displayName = existing.displayName
                disabled = existing.disabled
            }
        }
    }

    private var canSave: Bool {
        if existing == nil {
            return !username.trimmingCharacters(in: .whitespaces).isEmpty && password.count >= 8
        }
        return !displayName.trimmingCharacters(in: .whitespaces).isEmpty
    }

    private func save() async {
        busy = true
        errorText = nil
        defer { busy = false }
        do {
            if let existing {
                try await APIClient.shared.updateFamilyMember(
                    id: existing.id,
                    displayName: displayName.trimmingCharacters(in: .whitespaces),
                    disabled: existing.isAdmin ? nil : disabled
                )
            } else {
                try await APIClient.shared.addFamilyMember(
                    username: username.trimmingCharacters(in: .whitespaces),
                    displayName: displayName.trimmingCharacters(in: .whitespaces),
                    password: password
                )
            }
            await onSaved()
            dismiss()
        } catch {
            errorText = tfAdminMessage(of: error)
        }
    }

    private func resetPassword() async {
        guard let existing else { return }
        busy = true
        errorText = nil
        defer { busy = false }
        do {
            try await APIClient.shared.resetFamilyMemberPassword(id: existing.id, password: password)
            password = ""
            await onSaved()
            dismiss()
        } catch {
            errorText = tfAdminMessage(of: error)
        }
    }

    private func remove() async {
        guard let existing else { return }
        busy = true
        errorText = nil
        defer { busy = false }
        do {
            try await APIClient.shared.deleteFamilyMember(id: existing.id)
            await onSaved()
            dismiss()
        } catch {
            errorText = tfAdminMessage(of: error)
        }
    }
}
