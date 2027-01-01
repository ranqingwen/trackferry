import SwiftUI

/// 一条推流路线（跟网页端 `STEREO_ROUTES` 一致）。
struct StereoRoute: Identifiable, Hashable {
    let value: String
    let title: String
    let method: String
    let hint: String
    var badge: String?

    var id: String { value }

    static let all: [StereoRoute] = [
        StereoRoute(
            value: "url",
            title: "直推地址",
            method: "player_play_url",
            hint: "小爱 Pro（LX06）、Sound / Sound Pro 等立体声常用",
            badge: "推荐先试"
        ),
        StereoRoute(
            value: "music_type",
            title: "音乐模式",
            method: "player_play_music · MUSIC",
            hint: "带正式音乐标识，部分固件可启用灯效与更稳播控"
        ),
        StereoRoute(
            value: "music",
            title: "标准模式",
            method: "player_play_music",
            hint: "默认单机接管接口，适合作为对照排查"
        ),
    ]

    static func label(_ playAPI: String?) -> String {
        guard let playAPI, let route = all.first(where: { $0.value == playAPI }) else { return "未实测" }
        return "\(route.title)（\(route.method)）"
    }
}

/// 立体声组合的「测试与编辑」：选两台音箱、逐条试听推流路线、亲耳确认后启用。
struct StereoLabView: View {

    let existing: StereoPair?
    let devices: [OutputDevice]
    let pairs: [StereoPair]
    var onSaved: (String) -> Void
    var onDeleted: () -> Void

    @Environment(\.dismiss) private var dismiss

    @State private var name: String
    @State private var leadID: String
    @State private var peerID: String
    @State private var source = "stereo_tone"
    @State private var testingAPI: String?
    @State private var savingAPI: String?
    @State private var errorText: String?
    @State private var notice: String?
    @State private var confirmDelete = false

    init(
        existing: StereoPair?,
        devices: [OutputDevice],
        pairs: [StereoPair],
        onSaved: @escaping (String) -> Void,
        onDeleted: @escaping () -> Void
    ) {
        self.existing = existing
        self.devices = devices
        self.pairs = pairs
        self.onSaved = onSaved
        self.onDeleted = onDeleted

        // 别的组合已经占走的音箱不能重复用。
        let occupied = Set(
            pairs
                .filter { $0.id != existing?.id }
                .flatMap { [$0.leadDeviceId, $0.peerDeviceId] }
        )
        let available = devices.filter { !occupied.contains($0.id) }
        let lead = existing?.leadDeviceId ?? available.first?.id ?? ""
        let peer = existing?.peerDeviceId
            ?? available.first(where: { $0.id != lead })?.id
            ?? ""

        _name = State(initialValue: existing?.name ?? "")
        _leadID = State(initialValue: lead)
        _peerID = State(initialValue: peer)
    }

    private var available: [OutputDevice] {
        let occupied = Set(
            pairs
                .filter { $0.id != existing?.id }
                .flatMap { [$0.leadDeviceId, $0.peerDeviceId] }
        )
        var list = devices.filter { !occupied.contains($0.id) }
        // 正在编辑的组合自己那两台要一直在列表里。
        for id in [existing?.leadDeviceId, existing?.peerDeviceId].compactMap({ $0 }) {
            if !list.contains(where: { $0.id == id }), let device = devices.first(where: { $0.id == id }) {
                list.append(device)
            }
        }
        return list
    }

    private var canSave: Bool {
        !leadID.isEmpty && !peerID.isEmpty && leadID != peerID
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    devicesCard
                    sourceCard
                    routesCard

                    if let errorText {
                        Text(errorText)
                            .font(.system(size: 13))
                            .foregroundStyle(TF.bad)
                    }
                    if let notice {
                        Text(notice)
                            .font(.system(size: 13))
                            .foregroundStyle(TF.ok)
                    }

                    Button {
                        Task { await save(playApi: existing?.playApi ?? "", verified: false) }
                    } label: {
                        Text(existing == nil ? "先存着，稍后再试" : "保存修改（不改变启用状态）")
                            .font(.system(size: 15, weight: .medium))
                            .foregroundStyle(TF.ink)
                            .frame(maxWidth: .infinity)
                            .frame(height: 46)
                            .background(TF.ink.opacity(0.10), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    }
                    .buttonStyle(.plain)
                    .disabled(!canSave || savingAPI != nil)

                    if existing != nil {
                        Button {
                            confirmDelete = true
                        } label: {
                            Text("解散组合")
                                .font(.system(size: 15, weight: .medium))
                                .foregroundStyle(TF.bad)
                                .frame(maxWidth: .infinity)
                                .frame(height: 46)
                                .background(TF.bad.opacity(0.12), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                        }
                        .buttonStyle(.plain)
                        .disabled(savingAPI != nil)
                    }
                }
                .padding(.horizontal, 16)
                .padding(.top, 8)
                .padding(.bottom, 40)
            }
            .background(TFBackground())
            .navigationBarTitleDisplayMode(.inline)
            .navigationTitle(existing == nil ? "新建立体声组合" : "测试与编辑")
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button("关闭") { dismiss() }
                }
            }
            .confirmationDialog("解散这个组合？", isPresented: $confirmDelete, titleVisibility: .visible) {
                Button("解散", role: .destructive) { Task { await remove() } }
                Button("再想想", role: .cancel) {}
            } message: {
                Text("解散后两台音箱恢复各自独立接管。")
            }
        }
        .preferredColorScheme(.dark)
    }

    // MARK: 卡片

    private var devicesCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 8) {
                Text("组合名称（留空就用「主推音箱 立体声」）")
                    .font(.system(size: 13))
                    .foregroundStyle(TF.ink3)
                TextField("客厅立体声", text: $name)
                    .font(.system(size: 15))
                    .foregroundStyle(TF.ink)
                    .padding(.horizontal, 12)
                    .frame(height: 44)
                    .background(TF.ink.opacity(0.08), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            }

            picker(title: "主推音箱", selection: $leadID)
            picker(title: "配对音箱", selection: $peerID)

            if !canSave {
                Text("两台音箱都要选，而且不能是同一台。")
                    .font(.system(size: 12))
                    .foregroundStyle(TF.bad)
            } else if available.count < 2 {
                Text("可用的音箱不够两台。")
                    .font(.system(size: 12))
                    .foregroundStyle(TF.bad)
            }
        }
        .padding(16)
        .tfStereoCard()
    }

    private func picker(title: String, selection: Binding<String>) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title)
                .font(.system(size: 13))
                .foregroundStyle(TF.ink3)
            Menu {
                ForEach(available) { device in
                    Button {
                        selection.wrappedValue = device.id
                    } label: {
                        Text(deviceTitle(device))
                    }
                }
            } label: {
                HStack {
                    Text(available.first(where: { $0.id == selection.wrappedValue }).map { deviceTitle($0) } ?? "选一台音箱")
                        .font(.system(size: 15))
                        .foregroundStyle(TF.ink)
                        .lineLimit(1)
                    Spacer()
                    Image(systemName: "chevron.up.chevron.down")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(TF.ink3)
                }
                .padding(.horizontal, 12)
                .frame(height: 44)
                .background(TF.ink.opacity(0.08), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            }
        }
    }

    private func deviceTitle(_ device: OutputDevice) -> String {
        if let kind = device.kind, !kind.isEmpty {
            return "\(device.name)（\(kind.uppercased())）"
        }
        return device.name
    }

    private var sourceCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("试听音源")
                .font(.system(size: 13))
                .foregroundStyle(TF.ink3)
            HStack(spacing: 8) {
                sourceChip(value: "stereo_tone", label: "立体声测试音")
                sourceChip(value: "library", label: "曲库随机一首")
            }
            Text("测试音会左→右→双声道各响一段，最容易听出是不是两只都在出声。")
                .font(.system(size: 12))
                .foregroundStyle(TF.ink3)
        }
        .padding(16)
        .tfStereoCard()
    }

    private func sourceChip(value: String, label: String) -> some View {
        Button {
            source = value
        } label: {
            Text(label)
                .font(.system(size: 14, weight: source == value ? .semibold : .regular))
                .foregroundStyle(source == value ? TF.ink : TF.ink2)
                .padding(.horizontal, 14)
                .frame(height: 38)
                .background(Capsule().fill(source == value ? TF.ink.opacity(0.20) : TF.ink.opacity(0.08)))
        }
        .buttonStyle(.plain)
    }

    private var routesCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("逐条试听推流路线")
                .font(.system(size: 13))
                .foregroundStyle(TF.ink3)
            ForEach(StereoRoute.all) { route in
                routeRow(route)
            }
            Text("两条都出声、播控也稳的那一条，点「确认启用这条」。没确认之前组合仍按普通单机运行。")
                .font(.system(size: 12))
                .foregroundStyle(TF.ink3)
        }
        .padding(16)
        .tfStereoCard()
    }

    private func routeRow(_ route: StereoRoute) -> some View {
        let isCurrent = existing?.playApi == route.value && existing?.verified == true
        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Text(route.title)
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(TF.ink)
                if let badge = route.badge {
                    Text(badge)
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(TF.stone)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .overlay(Capsule().strokeBorder(TF.stone.opacity(0.6), lineWidth: 0.8))
                }
                if isCurrent {
                    Text("已启用")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(TF.bg)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(TF.ok, in: Capsule())
                }
                Spacer(minLength: 0)
            }
            Text(route.method)
                .font(.system(size: 12, design: .monospaced))
                .foregroundStyle(TF.ink3)
            Text(route.hint)
                .font(.system(size: 13))
                .foregroundStyle(TF.ink2)

            HStack(spacing: 8) {
                Button {
                    Task { await test(route) }
                } label: {
                    HStack(spacing: 6) {
                        if testingAPI == route.value {
                            ProgressView()
                                .tint(TF.ink)
                                .scaleEffect(0.7)
                        }
                        Text(testingAPI == route.value ? "推送中…" : "试听")
                            .font(.system(size: 14, weight: .medium))
                    }
                    .foregroundStyle(TF.ink)
                    .frame(maxWidth: .infinity)
                    .frame(height: 40)
                    .background(TF.ink.opacity(0.10), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                }
                .buttonStyle(.plain)
                .disabled(!canSave || testingAPI != nil || savingAPI != nil)

                Button {
                    Task { await save(playApi: route.value, verified: true) }
                } label: {
                    HStack(spacing: 6) {
                        if savingAPI == route.value {
                            ProgressView()
                                .tint(TF.bg)
                                .scaleEffect(0.7)
                        }
                        Text(savingAPI == route.value ? "保存中…" : "确认启用这条")
                            .font(.system(size: 14, weight: .semibold))
                    }
                    .foregroundStyle(TF.bg)
                    .frame(maxWidth: .infinity)
                    .frame(height: 40)
                    .background(TF.stone, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                }
                .buttonStyle(.plain)
                .disabled(!canSave || testingAPI != nil || savingAPI != nil)
            }
        }
        .padding(14)
        .background(TF.ink.opacity(0.05), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    // MARK: 动作

    private func test(_ route: StereoRoute) async {
        guard canSave else { return }
        testingAPI = route.value
        errorText = nil
        notice = nil
        defer { testingAPI = nil }
        do {
            try await APIClient.shared.stereoTest(
                deviceId: leadID,
                peerDeviceId: peerID,
                playApi: route.value,
                source: source
            )
            notice = "已用「\(route.title)」推给主推音箱。听一下两只是不是都出声。点歌时只有一只出声就换下一条。"
        } catch {
            errorText = message(of: error)
        }
    }

    private func save(playApi: String, verified: Bool) async {
        guard canSave else { return }
        savingAPI = playApi.isEmpty ? "plain" : playApi
        errorText = nil
        notice = nil
        defer { savingAPI = nil }
        do {
            _ = try await APIClient.shared.stereoSave(
                id: existing?.id,
                name: name.trimmingCharacters(in: .whitespacesAndNewlines),
                leadDeviceId: leadID,
                peerDeviceId: peerID,
                playApi: playApi,
                verified: verified
            )
            onSaved(verified ? "已启用立体声组合" : "已保存组合")
            dismiss()
        } catch {
            errorText = message(of: error)
        }
    }

    private func remove() async {
        guard let existing else { return }
        savingAPI = "delete"
        errorText = nil
        defer { savingAPI = nil }
        do {
            try await APIClient.shared.stereoDelete(id: existing.id)
            onDeleted()
            dismiss()
        } catch {
            errorText = message(of: error)
        }
    }

    private func message(of error: Error) -> String {
        (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
    }
}

private extension View {
    func tfStereoCard() -> some View {
        background(TF.cardSolid.opacity(0.92), in: RoundedRectangle(cornerRadius: 20, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 20, style: .continuous)
                    .strokeBorder(TF.ink.opacity(0.08), lineWidth: 0.5)
            )
    }
}
