import SwiftUI

/// 音源准备状态：选定单曲后要核验（线上歌还要缓存到本地）才能保存。
private enum AlarmPrepState: Equatable {
    case idle
    case preparing
    case ready
    case failed
}

private struct AlarmChartOption: Identifiable, Hashable {
    let platform: String
    let key: String
    let label: String
    var id: String { platform + ":" + key }
}

/// 一个可选项：`value` 交给服务端，`label` 给人看。
private struct AlarmOption: Identifiable, Hashable {
    let value: String
    let label: String
    var id: String { value }
}

private struct AlarmWeekday: Identifiable, Hashable {
    let bit: Int
    let label: String
    var id: Int { bit }
}

private struct AlarmChip: View {
    let label: String
    let on: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(label)
                .font(.system(size: 14, weight: on ? .semibold : .regular))
                .foregroundStyle(on ? TF.ink : TF.ink2)
                .padding(.horizontal, 14)
                .frame(height: 38)
                .background(
                    Capsule().fill(on ? TF.ink.opacity(0.20) : TF.ink.opacity(0.08))
                )
        }
        .buttonStyle(.plain)
    }
}

/// 一排会自动换行的选项胶囊。
private struct AlarmChipFlow: View {
    let options: [AlarmOption]
    let selected: String
    let onPick: (String) -> Void

    private var rows: [[AlarmOption]] {
        // 汉字按 14pt、其余按 7.5pt 粗估，够用了：只是决定第几个换行。
        var rows: [[AlarmOption]] = [[]]
        var width: CGFloat = 0
        for option in options {
            let textWidth = option.label.reduce(0) { acc, character -> CGFloat in
                let scalar = character.unicodeScalars.first?.value ?? 0
                return acc + (scalar > 0x2E80 ? 14 : 7.5)
            }
            let w = textWidth + 28
            if width + w > 320, !rows[rows.count - 1].isEmpty {
                rows.append([])
                width = 0
            }
            rows[rows.count - 1].append(option)
            width += w + 8
        }
        return rows
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ForEach(rows.indices, id: \.self) { index in
                HStack(spacing: 8) {
                    ForEach(rows[index]) { option in
                        AlarmChip(label: option.label, on: option.value == selected) {
                            onPick(option.value)
                        }
                    }
                }
            }
        }
    }
}

private struct AlarmDayButton: View {
    let label: String
    let on: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(label)
                .font(.system(size: 15, weight: on ? .semibold : .regular))
                .foregroundStyle(on ? TF.bg : TF.ink2)
                .frame(width: 40, height: 40)
                .background(Circle().fill(on ? TF.stone : TF.ink.opacity(0.08)))
        }
        .buttonStyle(.plain)
    }
}

/// 新建 / 编辑一个音乐闹钟。字段跟网页端 `Alarms.tsx` 的表单一一对应。
struct AlarmEditorView: View {

    let existing: AlarmItem?
    let devices: [OutputDevice]
    var onSaved: () -> Void
    var onDeleted: () -> Void

    @Environment(\.dismiss) private var dismiss

    @State private var name: String
    @State private var enabled: Bool
    @State private var deviceId: String
    @State private var time: Date
    @State private var repeatKind: String
    @State private var weekdaysMask: Int
    @State private var sourceKind: String
    @State private var sourceRef: AlarmSourceRef
    @State private var sourceLabel: String
    @State private var shuffle: Bool
    @State private var endMode: String
    @State private var endValue: Int
    @State private var volume: Int
    @State private var restoreVolume: Bool
    @State private var conflictSkip: Bool
    @State private var fallbackTone: Bool

    @State private var preview: [AlarmNext] = []
    @State private var calWarn: String?
    @State private var playlists: [PlaylistInfo] = []
    @State private var chartOpts: [AlarmChartOption] = []

    @State private var searchQ = ""
    @State private var searching = false
    @State private var libHits: [Song] = []
    @State private var onlineHits: [OnlineCandidate] = []
    @State private var prepState: AlarmPrepState = .idle
    @State private var prepMsg = ""

    @State private var busy = false
    @State private var errorText: String?
    @State private var confirmDelete = false

    private static let repeatOptions: [AlarmOption] = [
        AlarmOption(value: "cn_workday", label: "法定工作日（含调休）"),
        AlarmOption(value: "cn_restday", label: "法定休息日"),
        AlarmOption(value: "cn_holiday", label: "仅法定节假日"),
        AlarmOption(value: "weekdays", label: "自定义星期"),
        AlarmOption(value: "once", label: "仅响一次"),
    ]

    private static let sourceOptions: [AlarmOption] = [
        AlarmOption(value: "favorites", label: "我的收藏"),
        AlarmOption(value: "list", label: "歌单"),
        AlarmOption(value: "chart", label: "平台榜单"),
        AlarmOption(value: "single", label: "指定单曲"),
    ]

    private static let endOptions: [AlarmOption] = [
        AlarmOption(value: "once", label: "整首播完即停"),
        AlarmOption(value: "repeat_count", label: "循环指定次数"),
        AlarmOption(value: "duration", label: "按时长播放"),
    ]

    /// 周一排到周日，跟网页端一致。
    private static let weekdays: [AlarmWeekday] = [
        AlarmWeekday(bit: 1 << 1, label: "一"),
        AlarmWeekday(bit: 1 << 2, label: "二"),
        AlarmWeekday(bit: 1 << 3, label: "三"),
        AlarmWeekday(bit: 1 << 4, label: "四"),
        AlarmWeekday(bit: 1 << 5, label: "五"),
        AlarmWeekday(bit: 1 << 6, label: "六"),
        AlarmWeekday(bit: 1 << 0, label: "日"),
    ]

    init(
        existing: AlarmItem?,
        devices: [OutputDevice],
        onSaved: @escaping () -> Void,
        onDeleted: @escaping () -> Void
    ) {
        self.existing = existing
        self.devices = devices
        self.onSaved = onSaved
        self.onDeleted = onDeleted

        let now = Calendar.current.date(bySettingHour: 7, minute: 30, second: 0, of: Date()) ?? Date()
        _name = State(initialValue: existing?.name ?? "早安音乐")
        _enabled = State(initialValue: existing?.enabled ?? true)
        _deviceId = State(initialValue: existing?.deviceId ?? devices.first?.id ?? "")
        _time = State(initialValue: Calendar.current.date(
            bySettingHour: existing?.hour ?? 7,
            minute: existing?.minute ?? 30,
            second: 0,
            of: Date()
        ) ?? now)
        _repeatKind = State(initialValue: existing?.repeatKind ?? "cn_workday")
        _weekdaysMask = State(initialValue: existing?.weekdaysMask ?? 0b0111110)
        _sourceKind = State(initialValue: existing?.sourceKind ?? "favorites")
        _sourceRef = State(initialValue: AlarmSourceRef.decode(existing?.sourceRef))
        _sourceLabel = State(initialValue: existing?.sourceLabel ?? "我的收藏")
        _shuffle = State(initialValue: existing?.shuffle ?? true)
        _endMode = State(initialValue: existing?.endMode ?? "once")
        _endValue = State(initialValue: existing?.endValue ?? 1)
        _volume = State(initialValue: existing?.volume ?? 35)
        _restoreVolume = State(initialValue: existing?.restoreVolume ?? true)
        _conflictSkip = State(initialValue: (existing?.conflictMode ?? "interrupt") == "skip")
        _fallbackTone = State(initialValue: existing?.fallbackTone ?? true)
    }

    private var hour: Int { Calendar.current.component(.hour, from: time) }
    private var minute: Int { Calendar.current.component(.minute, from: time) }

    /// 「指定单曲」这一栏同时装曲库单曲和线上单曲。
    private var sourceTab: String {
        (sourceKind == "track" || sourceKind == "online") ? "single" : sourceKind
    }

    private var previewKey: String {
        "\(hour):\(minute):\(repeatKind):\(weekdaysMask)"
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    timeCard
                    repeatCard
                    sourceCard
                    playCard
                    switchesCard

                    if let errorText {
                        Text(errorText)
                            .font(.system(size: 13))
                            .foregroundStyle(TF.bad)
                    }
                }
                .padding(.horizontal, 16)
                .padding(.top, 8)
                .padding(.bottom, 40)
            }
            .background(TFBackground())
            .navigationBarTitleDisplayMode(.inline)
            .navigationTitle(existing == nil ? "新建音乐闹钟" : "编辑音乐闹钟")
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    Button("取消") { dismiss() }
                }
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button(busy ? "正在保存…" : "保存") { Task { await save() } }
                        .disabled(busy || !canSave)
                }
            }
            .task {
                await loadOptions()
                await refreshPreview()
            }
            .task(id: previewKey) { await refreshPreview() }
            .confirmationDialog("删除这个闹钟？", isPresented: $confirmDelete, titleVisibility: .visible) {
                Button("删除", role: .destructive) { Task { await remove() } }
                Button("再想想", role: .cancel) {}
            } message: {
                Text("删除后无法恢复。")
            }
        }
        .preferredColorScheme(.dark)
    }

    // MARK: 时间与名称

    private var timeCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            DatePicker("响铃时间", selection: $time, displayedComponents: .hourAndMinute)
                .datePickerStyle(.wheel)
                .labelsHidden()
                .frame(maxWidth: .infinity)
                .frame(height: 160)
                .clipped()

            field("闹钟名称") {
                TextField("早安音乐", text: $name)
                    .font(.system(size: 15))
                    .foregroundStyle(TF.ink)
                    .padding(.horizontal, 12)
                    .frame(height: 44)
                    .background(TF.ink.opacity(0.08), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            }

            field("目标音箱") {
                if devices.isEmpty {
                    Text("还没有音箱，先在音箱页「从小米同步」。")
                        .font(.system(size: 13))
                        .foregroundStyle(TF.ink3)
                } else {
                    Menu {
                        ForEach(devices) { device in
                            Button {
                                deviceId = device.id
                            } label: {
                                Text(device.kind.map { "\(device.name)（\($0.uppercased())）" } ?? device.name)
                            }
                        }
                    } label: {
                        HStack {
                            Text(currentDeviceName)
                                .font(.system(size: 15))
                                .foregroundStyle(TF.ink)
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

            Toggle(isOn: $enabled) {
                Text("启用这个闹钟")
                    .font(.system(size: 15))
                    .foregroundStyle(TF.ink)
            }
            .tint(TF.teal)
        }
        .padding(16)
        .cardBackground()
    }

    private var currentDeviceName: String {
        guard let device = devices.first(where: { $0.id == deviceId }) else { return "选一台音箱" }
        if let kind = device.kind, !kind.isEmpty {
            return "\(device.name)（\(kind.uppercased())）"
        }
        return device.name
    }

    // MARK: 重复

    private var repeatCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("重复规则")
                .font(.system(size: 13))
                .foregroundStyle(TF.ink3)

            chips(Self.repeatOptions, selected: repeatKind) { repeatKind = $0 }

            if repeatKind == "weekdays" {
                HStack(spacing: 8) {
                    ForEach(Self.weekdays) { day in
                        AlarmDayButton(
                            label: day.label,
                            on: (weekdaysMask & day.bit) != 0
                        ) {
                            weekdaysMask ^= day.bit
                        }
                    }
                }
            }

            VStack(alignment: .leading, spacing: 6) {
                Text("接下来预计响铃日期")
                    .font(.system(size: 12))
                    .foregroundStyle(TF.ink3)
                if let calWarn, !calWarn.isEmpty {
                    Text(calWarn)
                        .font(.system(size: 12))
                        .foregroundStyle(TF.bad)
                }
                if preview.isEmpty {
                    Text("当前规则下暂无匹配的响铃日期")
                        .font(.system(size: 13))
                        .foregroundStyle(TF.ink3)
                } else {
                    ForEach(preview, id: \.self) { item in
                        Text("\(item.date) \(item.weekday) \(item.time)" + (item.note.map { " · \($0)" } ?? ""))
                            .font(.system(size: 13))
                            .foregroundStyle(TF.ink2)
                    }
                }
            }
        }
        .padding(16)
        .cardBackground()
    }

    // MARK: 音源

    private var sourceCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("响铃音源")
                .font(.system(size: 13))
                .foregroundStyle(TF.ink3)

            chips(Self.sourceOptions, selected: sourceTab) { changeSourceTab($0) }

            if sourceKind == "list" {
                if playlists.isEmpty {
                    Text("还没有可用歌单")
                        .font(.system(size: 13))
                        .foregroundStyle(TF.ink3)
                } else {
                    Menu {
                        ForEach(playlists) { list in
                            Button {
                                sourceRef = AlarmSourceRef(listId: list.guid)
                                sourceLabel = "歌单：\(list.name)"
                            } label: {
                                Text("\(list.name)（\(list.trackCount) 首）")
                            }
                        }
                    } label: {
                        pickerRow(text: sourceLabel.isEmpty ? "选一张歌单" : sourceLabel)
                    }
                }
            }

            if sourceKind == "chart" {
                if chartOpts.isEmpty {
                    Text("正在读取平台榜单…")
                        .font(.system(size: 13))
                        .foregroundStyle(TF.ink3)
                } else {
                    Menu {
                        ForEach(chartOpts) { option in
                            Button {
                                sourceRef = AlarmSourceRef(platform: option.platform, chartKey: option.key)
                                sourceLabel = option.label
                            } label: {
                                Text(option.label)
                            }
                        }
                    } label: {
                        pickerRow(text: sourceLabel.isEmpty ? "选一个榜单" : sourceLabel)
                    }
                }
            }

            if sourceTab == "single" {
                HStack(spacing: 8) {
                    TextField("同时搜索曲库与在线单曲…", text: $searchQ)
                        .font(.system(size: 15))
                        .foregroundStyle(TF.ink)
                        .submitLabel(.search)
                        .onSubmit { Task { await runSearch() } }
                        .padding(.horizontal, 12)
                        .frame(height: 44)
                        .background(TF.ink.opacity(0.08), in: RoundedRectangle(cornerRadius: 12, style: .continuous))

                    Button {
                        Task { await runSearch() }
                    } label: {
                        Text(searching ? "搜索中…" : "搜索")
                            .font(.system(size: 14, weight: .medium))
                            .foregroundStyle(TF.ink)
                            .padding(.horizontal, 14)
                            .frame(height: 44)
                            .background(TF.ink.opacity(0.12), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    }
                    .buttonStyle(.plain)
                    .disabled(searching)
                }

                if !sourceLabel.isEmpty {
                    HStack(spacing: 6) {
                        if prepState == .preparing {
                            ProgressView()
                                .tint(TF.ink)
                                .scaleEffect(0.7)
                        }
                        Text("已选：\(sourceLabel)" + (prepMsg.isEmpty ? "" : " · \(prepMsg)"))
                            .font(.system(size: 13))
                            .foregroundStyle(prepState == .failed ? TF.bad : (prepState == .ready ? TF.ok : TF.ink3))
                    }
                }

                if !libHits.isEmpty || !onlineHits.isEmpty {
                    VStack(spacing: 0) {
                        ForEach(Array(libHits.prefix(8))) { song in
                            hitRow(
                                title: song.title,
                                detail: [song.artist, song.album].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · "),
                                badge: "曲库",
                                picked: sourceKind == "track" && sourceRef.trackId == song.id
                            ) {
                                Task { await pickSingle(kind: "track", ref: AlarmSourceRef(trackId: song.id, title: song.title, artist: song.artist), label: label(of: song.title, song.artist)) }
                            }
                            Divider().overlay(TF.lineSoft)
                        }
                        ForEach(Array(onlineHits.prefix(10))) { candidate in
                            hitRow(
                                title: candidate.title,
                                detail: [candidate.artist, candidate.album].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · "),
                                badge: sourceName(candidate.source),
                                picked: sourceKind == "online" && sourceRef.key == candidate.key
                            ) {
                                Task {
                                    await pickSingle(
                                        kind: "online",
                                        ref: AlarmSourceRef(source: candidate.source, key: candidate.key, title: candidate.title, artist: candidate.artist),
                                        label: label(of: candidate.title, candidate.artist) + "（\(sourceName(candidate.source))）"
                                    )
                                }
                            }
                            Divider().overlay(TF.lineSoft)
                        }
                    }
                }
            }
        }
        .padding(16)
        .cardBackground()
    }

    // MARK: 播放方式

    private var playCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            field("结束方式") {
                chips(Self.endOptions, selected: endMode) { mode in
                    endMode = mode
                    endValue = mode == "duration" ? 10 : (mode == "repeat_count" ? 3 : 1)
                }
            }

            if endMode != "once" {
                field(endMode == "repeat_count" ? "循环次数（1–20）" : "最长分钟数（1–60）") {
                    Stepper(value: $endValue, in: 1...(endMode == "repeat_count" ? 20 : 60)) {
                        Text("\(endValue)")
                            .font(.system(size: 15))
                            .foregroundStyle(TF.ink)
                    }
                }
            }

            field("响铃音量（0 表示沿用音箱当前音量）") {
                VStack(alignment: .leading, spacing: 4) {
                    Slider(
                        value: Binding(
                            get: { Double(volume) },
                            set: { volume = Int($0.rounded()) }
                        ),
                        in: 0...100,
                        step: 1
                    )
                    .tint(TF.teal)
                    Text(volume == 0 ? "沿用音箱当前音量" : "\(volume)%")
                        .font(.system(size: 13))
                        .foregroundStyle(TF.ink2)
                }
            }
        }
        .padding(16)
        .cardBackground()
    }

    private var switchesCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            toggleRow(title: "响铃后恢复原音量", detail: "停止后还回原来的音量", isOn: $restoreVolume)
            toggleRow(title: "拉取失败时兜底", detail: "回退曲库随机或提示音", isOn: $fallbackTone)
            toggleRow(title: "正在播放时跳过", detail: "音箱在播歌时不打断", isOn: $conflictSkip)
            if sourceKind == "favorites" || sourceKind == "list" || sourceKind == "chart" {
                toggleRow(title: "随机挑一首", detail: "每次响铃换不同的歌", isOn: $shuffle)
            }

            if existing != nil {
                Button {
                    confirmDelete = true
                } label: {
                    Text("删除闹钟")
                        .font(.system(size: 15, weight: .medium))
                        .foregroundStyle(TF.bad)
                        .frame(maxWidth: .infinity)
                        .frame(height: 44)
                        .background(TF.bad.opacity(0.12), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                }
                .buttonStyle(.plain)
                .disabled(busy)
            }
        }
        .padding(16)
        .cardBackground()
    }

    // MARK: 小组件

    private func field<C: View>(_ title: String, @ViewBuilder content: () -> C) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title)
                .font(.system(size: 13))
                .foregroundStyle(TF.ink3)
            content()
        }
    }

    private func chips(_ options: [AlarmOption], selected: String, onPick: @escaping (String) -> Void) -> some View {
        AlarmChipFlow(options: options, selected: selected, onPick: onPick)
    }

    private func pickerRow(text: String) -> some View {
        HStack {
            Text(text)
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

    private func hitRow(title: String, detail: String, badge: String, picked: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(.system(size: 15, weight: picked ? .semibold : .regular))
                        .foregroundStyle(TF.ink)
                        .lineLimit(1)
                    if !detail.isEmpty {
                        Text(detail)
                            .font(.system(size: 12))
                            .foregroundStyle(TF.ink3)
                            .lineLimit(1)
                    }
                }
                Spacer(minLength: 8)
                Text(badge)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(picked ? TF.bg : TF.ink2)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(picked ? TF.stone : TF.ink.opacity(0.10), in: Capsule())
            }
            .padding(.vertical, 9)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func toggleRow(title: String, detail: String, isOn: Binding<Bool>) -> some View {
        Toggle(isOn: isOn) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.system(size: 15))
                    .foregroundStyle(TF.ink)
                Text(detail)
                    .font(.system(size: 12))
                    .foregroundStyle(TF.ink3)
            }
        }
        .tint(TF.teal)
    }

    private func label(of title: String, _ artist: String?) -> String {
        guard let artist, !artist.isEmpty else { return title }
        return "\(title) - \(artist)"
    }

    private func sourceName(_ source: String) -> String {
        switch source {
        case "netease": return "网易云"
        case "kuwo": return "酷我"
        case "kugou": return "酷狗"
        case "migu": return "咪咕"
        case "qq": return "QQ 音乐"
        default: return source
        }
    }

    // MARK: 数据

    private var canSave: Bool {
        if deviceId.isEmpty { return false }
        switch sourceKind {
        case "track": return (sourceRef.trackId ?? 0) > 0 && prepState != .preparing && prepState != .failed
        case "online":
            let hasRef = !(sourceRef.key ?? "").isEmpty || !(sourceRef.title ?? "").isEmpty
            return hasRef && prepState != .preparing && prepState != .failed
        case "list": return !(sourceRef.listId ?? "").isEmpty
        case "chart": return !(sourceRef.platform ?? "").isEmpty && !(sourceRef.chartKey ?? "").isEmpty
        default: return true
        }
    }

    private func loadOptions() async {
        if let lists = try? await APIClient.shared.playlistsWeb() {
            playlists = lists.playlists
            if sourceKind == "list", (sourceRef.listId ?? "").isEmpty, let first = playlists.first {
                sourceRef = AlarmSourceRef(listId: first.guid)
                sourceLabel = "歌单：\(first.name)"
            }
        }
        if let overview = try? await APIClient.shared.charts() {
            chartOpts = overview.platforms.flatMap { platform in
                platform.charts.map { chart in
                    AlarmChartOption(
                        platform: chart.platform.isEmpty ? platform.key : chart.platform,
                        key: chart.key,
                        label: "\(platform.name) · \(chart.title)"
                    )
                }
            }
            if sourceKind == "chart", (sourceRef.platform ?? "").isEmpty, let first = chartOpts.first {
                sourceRef = AlarmSourceRef(platform: first.platform, chartKey: first.key)
                sourceLabel = first.label
            }
        }
    }

    private func refreshPreview() async {
        guard let result = try? await APIClient.shared.alarmPreview(
            hour: hour,
            minute: minute,
            repeatKind: repeatKind,
            weekdaysMask: weekdaysMask
        ) else { return }
        preview = result.items
        calWarn = result.warning
    }

    private func runSearch() async {
        let q = searchQ.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return }
        searching = true
        errorText = nil
        defer { searching = false }
        do {
            let result = try await APIClient.shared.search(q, scope: .all)
            libHits = result.tracks ?? []
            onlineHits = result.online ?? []
            if libHits.isEmpty && onlineHits.isEmpty {
                errorText = "没搜到符合条件的歌。"
            }
        } catch {
            errorText = message(of: error)
        }
    }

    private func pickSingle(kind: String, ref: AlarmSourceRef, label: String) async {
        sourceKind = kind
        sourceRef = ref
        sourceLabel = label
        errorText = nil
        if kind == "track" {
            prepState = .ready
            prepMsg = "曲库曲目已就绪，可直接保存"
            return
        }
        prepState = .preparing
        prepMsg = "正在核验并缓存音源到本地，确保响铃稳定可用…"
        do {
            let result = try await APIClient.shared.alarmPrepare(sourceKind: kind, sourceRef: ref.encoded())
            prepState = .ready
            prepMsg = result.detail ?? "音源已缓存就绪"
        } catch {
            prepState = .failed
            prepMsg = message(of: error)
        }
    }

    private func changeSourceTab(_ tab: String) {
        libHits = []
        onlineHits = []
        prepState = .idle
        prepMsg = ""
        switch tab {
        case "favorites":
            sourceKind = "favorites"
            sourceRef = AlarmSourceRef()
            sourceLabel = "我的收藏"
        case "list":
            let first = playlists.first
            sourceKind = "list"
            sourceRef = AlarmSourceRef(listId: first?.guid)
            sourceLabel = first.map { "歌单：\($0.name)" } ?? ""
        case "chart":
            let first = chartOpts.first
            sourceKind = "chart"
            sourceRef = AlarmSourceRef(platform: first?.platform, chartKey: first?.key)
            sourceLabel = first?.label ?? ""
        default:
            sourceKind = "track"
            sourceRef = AlarmSourceRef()
            sourceLabel = ""
        }
    }

    private func save() async {
        guard canSave else {
            errorText = "还差一点：先选好音箱和音源。"
            return
        }
        busy = true
        errorText = nil
        defer { busy = false }
        let body = AlarmWrite(
            name: name.trimmingCharacters(in: .whitespacesAndNewlines),
            enabled: enabled,
            deviceId: deviceId,
            hour: hour,
            minute: minute,
            repeatKind: repeatKind,
            weekdaysMask: repeatKind == "weekdays" ? weekdaysMask : 0,
            sourceKind: sourceKind,
            sourceRef: sourceRef.encoded(),
            sourceLabel: sourceLabel,
            shuffle: shuffle,
            endMode: endMode,
            endValue: endMode == "once" ? 1 : endValue,
            volume: volume,
            restoreVolume: restoreVolume,
            conflictMode: conflictSkip ? "skip" : "interrupt",
            fallbackTone: fallbackTone
        )
        do {
            if let existing {
                _ = try await APIClient.shared.alarmUpdate(id: existing.id, body)
            } else {
                _ = try await APIClient.shared.alarmCreate(body)
            }
            onSaved()
            dismiss()
        } catch {
            errorText = message(of: error)
        }
    }

    private func remove() async {
        guard let existing else { return }
        busy = true
        errorText = nil
        defer { busy = false }
        do {
            try await APIClient.shared.alarmDelete(id: existing.id)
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

// MARK: - 卡片底

private extension View {
    func cardBackground() -> some View {
        background(TF.cardSolid.opacity(0.92), in: RoundedRectangle(cornerRadius: 20, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 20, style: .continuous)
                    .strokeBorder(TF.ink.opacity(0.08), lineWidth: 0.5)
            )
    }
}
