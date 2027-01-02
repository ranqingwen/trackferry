import SwiftUI

/// 分段切换条：跟 PWA 的 `Segments` 一样，圆角槽里选中项是一块亮底。
struct TFSegmentItem: Identifiable, Hashable {
    let key: String
    let label: String
    var badge: String?

    var id: String { key }
}

struct TFSegments: View {
    let items: [TFSegmentItem]
    @Binding var selected: String

    var body: some View {
        HStack(spacing: 0) {
            ForEach(items) { item in
                Button {
                    selected = item.key
                } label: {
                    HStack(spacing: 6) {
                        Text(item.label)
                            .font(.system(size: 15, weight: item.key == selected ? .semibold : .regular))
                        if let badge = item.badge {
                            Text(badge)
                                .font(.system(size: 12))
                                .foregroundStyle(TF.ink3)
                        }
                    }
                    .foregroundStyle(item.key == selected ? TF.ink : TF.ink2)
                    .frame(maxWidth: .infinity)
                    .frame(height: 40)
                    .background(
                        RoundedRectangle(cornerRadius: 18, style: .continuous)
                            .fill(item.key == selected ? TF.ink.opacity(0.16) : .clear)
                    )
                }
                .buttonStyle(.plain)
            }
        }
        .padding(3)
        .background(TF.ink.opacity(0.08), in: RoundedRectangle(cornerRadius: 21, style: .continuous))
    }
}

/// 音箱页。版式跟 PWA 手机端 `#/speakers`：
///
/// 1. 大标题「音箱」+ 右侧「从小米同步」
/// 2. 分段：设备 N / 音乐闹钟
/// 3. AI 问答卡
/// 4. 设备行（在线 · 型号 / 正在听 … / 右侧「接管」或「观察」）
/// 5. 立体声组合卡
struct SpeakersView: View {

    var pushed: Bool = false
    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var player = AudioPlayerManager.shared

    @State private var tab = "devices"
    @State private var speakers: [OutputDevice] = []
    @State private var pairs: [StereoPair] = []
    @State private var alarms: [AlarmItem] = []
    @State private var isLoading = false
    @State private var isSyncing = false
    @State private var errorText: String?
    @State private var notice: String?
    @State private var handingOff: String?
    @State private var showAI = false
    @State private var watching: OutputDevice?
    @State private var testingAlarm: Int64?
    @State private var editingAlarm: AlarmItem?
    @State private var showNewAlarm = false
    @State private var editingPair: StereoPair?
    @State private var showNewPair = false
    @State private var deletingPair: String?
    // 批次 7：设备详情 / 队列 / 玩法指南。
    @State private var detailDevice: OutputDevice?
    @State private var queueDevice: OutputDevice?
    @State private var showGuide = false

    private var segments: [TFSegmentItem] {
        [
            TFSegmentItem(key: "devices", label: "设备", badge: speakers.isEmpty ? nil : String(speakers.count)),
            TFSegmentItem(key: "alarms", label: "音乐闹钟", badge: alarms.isEmpty ? nil : String(alarms.count)),
        ]
    }

    var body: some View {
        TFNavShell(pushed: pushed) {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    HStack(spacing: 0) {
                        TFBackButton(title: "更多") { dismiss() }
                        Spacer(minLength: 0)
                    }
                    .frame(height: TFHead.bar)
                    header

                    TFSegments(items: segments, selected: $tab)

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

                    if tab == "devices" {
                        if isLoading && speakers.isEmpty {
                            ProgressView("正在读音箱…")
                                .tint(TF.ink)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 40)
                        } else if speakers.isEmpty {
                            emptyState
                        } else {
                            aiCard
                            deviceList
                            if speakers.count >= 2 || !pairs.isEmpty {
                                stereoCard
                            }
                        }
                    } else {
                        alarmsList
                    }
                }
                .padding(.horizontal, 16)
                .padding(.top, TFHead.top)
                .padding(.bottom, 40)
            }
            .background(TFBackground())
            .tfNavHidden()
            .tfSwipeBack()
            .task { await reload() }
            .refreshable { await reload() }
        }
        .tfScheme()
        .sheet(isPresented: $showAI) { AIModeView() }
        .sheet(isPresented: $showNewAlarm) {
            AlarmEditorView(
                existing: nil,
                devices: speakers,
                onSaved: {
                    notice = "已创建音乐闹钟"
                    Task { await reload() }
                },
                onDeleted: {}
            )
        }
        .sheet(item: $editingAlarm) { alarm in
            AlarmEditorView(
                existing: alarm,
                devices: speakers,
                onSaved: {
                    notice = "已保存闹钟修改"
                    Task { await reload() }
                },
                onDeleted: {
                    notice = "已删除闹钟"
                    Task { await reload() }
                }
            )
        }
        .sheet(isPresented: $showNewPair) {
            StereoLabView(
                existing: nil,
                devices: speakers,
                pairs: pairs,
                onSaved: { text in
                    notice = text
                    Task { await reload() }
                },
                onDeleted: {}
            )
        }
        .sheet(item: $editingPair) { pair in
            StereoLabView(
                existing: pair,
                devices: speakers,
                pairs: pairs,
                onSaved: { text in
                    notice = text
                    Task { await reload() }
                },
                onDeleted: {
                    notice = "已解散组合"
                    Task { await reload() }
                }
            )
        }
        .sheet(item: $watching) { device in
            FlowView(deviceID: device.id)
        }
    }

    // MARK: 头

    private var header: some View {
        HStack(alignment: .center) {
            TFPageTitle(text: "音箱")
            Spacer(minLength: 8)
            Button {
                showGuide = true
            } label: {
                Image(systemName: "questionmark.circle")
                    .font(.system(size: 16, weight: .medium))
                    .foregroundStyle(TF.ink2)
                    .frame(width: 38, height: 38)
                    .background(TF.ink.opacity(0.12), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            }
            .buttonStyle(.plain)
            .accessibilityLabel("玩法指南")
            Button {
                Task { await sync() }
            } label: {
                HStack(spacing: 6) {
                    if isSyncing {
                        ProgressView()
                            .tint(TF.ink)
                            .scaleEffect(0.7)
                    }
                    Text(isSyncing ? "正在同步…" : "从小米同步")
                        .font(.system(size: 14, weight: .medium))
                }
                .foregroundStyle(TF.ink)
                .padding(.horizontal, 14)
                .frame(height: 38)
                .background(TF.ink.opacity(0.12), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            }
            .buttonStyle(.plain)
            .disabled(isSyncing)
        }
    }

    private var emptyState: some View {
        VStack(spacing: 10) {
            Image(systemName: "hifispeaker")
                .font(.system(size: 34, weight: .light))
                .foregroundStyle(TF.ink3)
            Text("还没有音箱。")
                .font(.system(size: 15))
                .foregroundStyle(TF.ink2)
            Text("先在网页端关联小米账号，再回来点「从小米同步」。")
                .font(.system(size: 13))
                .foregroundStyle(TF.ink3)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 44)
    }

    // MARK: AI 问答

    private var aiCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                ZStack {
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(TF.ink.opacity(0.10))
                    Image(systemName: "waveform")
                        .font(.system(size: 18, weight: .medium))
                        .foregroundStyle(TF.teal)
                }
                .frame(width: 40, height: 40)

                Text("AI 问答")
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(TF.ink)
                Text("仅供娱乐")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(TF.stone)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .overlay(
                        Capsule().strokeBorder(TF.stone.opacity(0.6), lineWidth: 0.8)
                    )
                Spacer(minLength: 0)
            }

            Text("在小爱音箱上问大模型，用选好的声音播报。")
                .font(.system(size: 14))
                .foregroundStyle(TF.ink2)

            Button {
                showAI = true
            } label: {
                Text("配置 AI 问答")
                    .font(.system(size: 15, weight: .medium))
                    .foregroundStyle(TF.ink)
                    .frame(maxWidth: .infinity)
                    .frame(height: 46)
                    .background(TF.ink.opacity(0.10), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            }
            .buttonStyle(.plain)
        }
        .padding(16)
        .background(TF.cardSolid.opacity(0.92), in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .strokeBorder(TF.ink.opacity(0.08), lineWidth: 0.5)
        )
    }

    // MARK: 设备

    private var deviceList: some View {
        VStack(spacing: 0) {
            ForEach(Array(speakers.enumerated()), id: \.element.id) { index, speaker in
                deviceRow(speaker)
                if index < speakers.count - 1 {
                    Divider()
                        .overlay(TF.lineSoft)
                        .padding(.leading, 62)
                }
            }
        }
    }

    private func deviceRow(_ speaker: OutputDevice) -> some View {
        HStack(spacing: 14) {
            ZStack {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(TF.ink.opacity(0.08))
                Image(systemName: "hifispeaker.fill")
                    .font(.system(size: 20, weight: .light))
                    .foregroundStyle(speaker.online ? TF.ink : TF.ink3)
            }
            .frame(width: 42, height: 42)

            VStack(alignment: .leading, spacing: 4) {
                Text(speaker.name)
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(TF.ink)
                HStack(spacing: 6) {
                    Circle()
                        .fill(speaker.online ? TF.ok : TF.ink3)
                        .frame(width: 7, height: 7)
                    Text(speaker.statusLine)
                        .font(.system(size: 13))
                        .foregroundStyle(TF.ink2)
                }
                if let now = speaker.nowPlayingLine {
                    Text(now)
                        .font(.system(size: 13))
                        .foregroundStyle(TF.ink3)
                        .lineLimit(1)
                }
            }

            Spacer(minLength: 8)

            Button {
                Task { await takeover(speaker) }
            } label: {
                HStack(spacing: 4) {
                    if handingOff == speaker.id {
                        ProgressView()
                            .tint(TF.stone)
                            .scaleEffect(0.7)
                    }
                    Text(speaker.playing == true ? "观察" : "接管")
                        .font(.system(size: 15, weight: .medium))
                        .foregroundStyle(speaker.playing == true ? TF.ink2 : TF.stone)
                    Image(systemName: "chevron.right")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(TF.ink3)
                }
            }
            .buttonStyle(.plain)
            .disabled(handingOff != nil)
        }
        .padding(.vertical, 14)
        .contentShape(Rectangle())
        .onTapGesture {
            // 点整行是「观察」：看它现在在放什么、怎么来的。
            watching = speaker
        }
        // 批次 7：详情 / 队列。
        .contextMenu {
            Button { detailDevice = speaker } label: { Label("设备详情", systemImage: "slider.horizontal.3") }
            Button { queueDevice = speaker } label: { Label("播放队列", systemImage: "list.bullet") }
        }
        .sheet(item: $detailDevice) { device in
            DeviceDetailSheet(device: device)
        }
        .sheet(item: $queueDevice) { device in
            DeviceQueueSheet(device: device)
        }
        .sheet(isPresented: $showGuide) {
            NavigationStack { SpeakerGuideView() }
        }
    }

    // MARK: 立体声组合

    private var stereoCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .center) {
                Text("立体声组合")
                    .font(.system(size: 19, weight: .bold))
                    .foregroundStyle(TF.ink)
                Spacer(minLength: 8)
                if freeSpeakerCount >= 2 {
                    Button {
                        showNewPair = true
                    } label: {
                        Text("新建组合")
                            .font(.system(size: 14, weight: .medium))
                            .foregroundStyle(TF.ink)
                            .padding(.horizontal, 14)
                            .frame(height: 38)
                            .background(TF.ink.opacity(0.12), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    }
                    .buttonStyle(.plain)
                }
            }
            Text("仅用于已在米家 / 小爱音箱 App 组成原生立体声的两台音箱（不做双推）。组合后逐条试听，只有亲耳确认满意的方案才会启用。")
                .font(.system(size: 14))
                .foregroundStyle(TF.ink2)

            if pairs.isEmpty {
                Text("还没有立体声组合。若两台音箱已在小米端组成原生立体声，但点歌时只有应答那一只出声，可在这里配对并逐条实测。")
                    .font(.system(size: 13))
                    .foregroundStyle(TF.ink3)
            } else {
                VStack(spacing: 12) {
                    ForEach(pairs) { pair in
                        pairRow(pair)
                    }
                }
            }
        }
        .padding(16)
        .background(TF.cardSolid.opacity(0.92), in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .strokeBorder(TF.ink.opacity(0.08), lineWidth: 0.5)
        )
    }

    /// 还没被任何组合占走的音箱数。
    private var freeSpeakerCount: Int {
        let used = Set(pairs.flatMap { [$0.leadDeviceId, $0.peerDeviceId] })
        return speakers.filter { !used.contains($0.id) }.count
    }

    private func pairRow(_ pair: StereoPair) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Text(pair.name)
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(TF.ink)
                Text(pair.verified ? "已启用 · \(StereoRoute.all.first(where: { $0.value == pair.playApi })?.title ?? (pair.playApi ?? ""))" : "待实测确认")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(pair.verified ? TF.bg : TF.stone)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(pair.verified ? TF.ok : TF.ink.opacity(0.08), in: Capsule())
                Spacer(minLength: 0)
            }

            HStack(spacing: 10) {
                pairNode(role: "主推音箱", name: pair.leadName, hardware: pair.leadHardware, online: pair.leadOnline)
                Image(systemName: "arrow.left.arrow.right")
                    .font(.system(size: 13))
                    .foregroundStyle(TF.ink3)
                pairNode(role: "配对音箱", name: pair.peerName, hardware: pair.peerHardware, online: pair.peerOnline)
            }

            Text(pair.verified
                 ? "推流已锁定为 \(StereoRoute.label(pair.playApi))；对「\(pair.peerName)」说话点歌也会自动归并到「\(pair.leadName)」出声。"
                 : "尚未实测确认，当前仍按普通单机运行；点「测试与编辑」逐条试听并确认满意方案。")
                .font(.system(size: 12))
                .foregroundStyle(TF.ink3)

            if pair.leadMode != "takeover" || pair.peerMode != "takeover" {
                Text("提示：请把两台音箱都设为「接管」，保证喊任一只都能接管并归并到主推音箱。")
                    .font(.system(size: 12))
                    .foregroundStyle(TF.stone)
            }

            HStack(spacing: 8) {
                Button {
                    editingPair = pair
                } label: {
                    Text("测试与编辑")
                        .font(.system(size: 14, weight: .medium))
                        .foregroundStyle(TF.ink)
                        .frame(maxWidth: .infinity)
                        .frame(height: 40)
                        .background(TF.ink.opacity(0.10), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                }
                .buttonStyle(.plain)

                Button {
                    Task { await dissolve(pair) }
                } label: {
                    Text(deletingPair == pair.id ? "解散中…" : "解散")
                        .font(.system(size: 14, weight: .medium))
                        .foregroundStyle(TF.bad)
                        .frame(maxWidth: .infinity)
                        .frame(height: 40)
                        .background(TF.bad.opacity(0.10), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                }
                .buttonStyle(.plain)
                .disabled(deletingPair != nil)
            }
        }
        .padding(14)
        .background(TF.ink.opacity(0.05), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    private func pairNode(role: String, name: String, hardware: String?, online: Bool) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(role)
                .font(.system(size: 11))
                .foregroundStyle(TF.ink3)
            Text(name)
                .font(.system(size: 15, weight: .medium))
                .foregroundStyle(TF.ink)
                .lineLimit(1)
            Text("\(hardware?.isEmpty == false ? hardware! : "未知型号") · \(online ? "在线" : "离线")")
                .font(.system(size: 12))
                .foregroundStyle(TF.ink3)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    // MARK: 音乐闹钟

    private var alarmsList: some View {
        VStack(alignment: .leading, spacing: 12) {
            if alarms.isEmpty {
                Text("还没有闹钟。")
                    .font(.system(size: 15))
                    .foregroundStyle(TF.ink2)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 40)
            } else {
                VStack(spacing: 0) {
                    ForEach(Array(alarms.enumerated()), id: \.element.id) { index, alarm in
                        alarmRow(alarm)
                        if index < alarms.count - 1 {
                            Divider()
                                .overlay(TF.lineSoft)
                        }
                    }
                }
            }

            if speakers.isEmpty {
                Text("先在「设备」里从小米同步音箱，再回来设闹钟。")
                    .font(.system(size: 12))
                    .foregroundStyle(TF.ink3)
            } else {
                Button {
                    showNewAlarm = true
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "plus")
                            .font(.system(size: 14, weight: .semibold))
                        Text("新建闹钟")
                            .font(.system(size: 15, weight: .medium))
                    }
                    .foregroundStyle(TF.ink)
                    .frame(maxWidth: .infinity)
                    .frame(height: 46)
                    .background(TF.ink.opacity(0.10), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                }
                .buttonStyle(.plain)
            }

            Text("独立于小爱自带闹钟，需要 NAS 与音箱在线；响铃时说「停止播放」或「关闭闹钟」即可停播。")
                .font(.system(size: 12))
                .foregroundStyle(TF.ink3)
        }
    }

    private func alarmRow(_ alarm: AlarmItem) -> some View {
        HStack(spacing: 14) {
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 8) {
                    Text(alarm.timeText)
                        .font(.system(size: 22, weight: .semibold))
                        .foregroundStyle(alarm.enabled ? TF.ink : TF.ink3)
                    if let name = alarm.name, !name.isEmpty {
                        Text(name)
                            .font(.system(size: 14))
                            .foregroundStyle(TF.ink2)
                    }
                    if alarm.active != nil {
                        Text(alarm.active?.status == "snoozed" ? "贪睡中" : "正在响")
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(TF.bg)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 3)
                            .background(TF.stone, in: Capsule())
                    }
                }
                Text("\(alarm.repeatText) · \(alarm.deviceName ?? "未指定音箱")")
                    .font(.system(size: 13))
                    .foregroundStyle(TF.ink3)
                if let label = alarm.sourceLabel, !label.isEmpty {
                    Text("放：\(label)")
                        .font(.system(size: 13))
                        .foregroundStyle(TF.ink3)
                        .lineLimit(1)
                }
                if let first = alarm.next?.first {
                    Text("下次：\(first.date) \(first.weekday) \(first.time)" + (first.note.map { " · \($0)" } ?? ""))
                        .font(.system(size: 12))
                        .foregroundStyle(TF.ink3)
                }
                if let warn = alarm.calendarWarning, !warn.isEmpty {
                    Text(warn)
                        .font(.system(size: 12))
                        .foregroundStyle(TF.bad)
                }
                if let err = alarm.lastError, !err.isEmpty {
                    Text("上次没响成：\(err)")
                        .font(.system(size: 12))
                        .foregroundStyle(TF.bad)
                        .lineLimit(2)
                }
            }
            Spacer(minLength: 8)
            if testingAlarm == alarm.id {
                ProgressView()
                    .tint(TF.ink)
            } else {
                Menu {
                    if alarm.canEdit != false {
                        Button("编辑") { editingAlarm = alarm }
                    }
                    Button("试铃") { Task { await test(alarm) } }
                    if alarm.active != nil {
                        Button("再睡五分钟") { Task { await snooze(alarm) } }
                    }
                    Button("停掉正在响的") { Task { await stop(alarm) } }
                } label: {
                    Image(systemName: "ellipsis")
                        .font(.system(size: 16, weight: .medium))
                        .foregroundStyle(TF.ink2)
                        .frame(width: 34, height: 34)
                }
            }
        }
        .padding(.vertical, 12)
        .contentShape(Rectangle())
        .onTapGesture {
            if alarm.canEdit != false { editingAlarm = alarm }
        }
    }

    // MARK: 动作

    private func reload() async {
        isLoading = true
        errorText = nil
        do {
            let outputs = try await APIClient.shared.outputs()
            speakers = outputs.speakers
        } catch {
            errorText = message(of: error)
        }
        // 这两块只有管理员能看，成员拿到 403 就安静跳过。
        if let stereo = try? await APIClient.shared.stereoPairs() {
            pairs = stereo.pairs
        }
        if let list = try? await APIClient.shared.alarms() {
            alarms = list
        }
        isLoading = false
    }

    private func sync() async {
        isSyncing = true
        errorText = nil
        notice = nil
        do {
            try await APIClient.shared.syncSpeakers()
            notice = "已从小米同步。"
            await reload()
        } catch {
            errorText = message(of: error)
        }
        isSyncing = false
    }

    private func takeover(_ speaker: OutputDevice) async {
        // 正在放歌的那台是「观察」：看它怎么来的，不抢。
        if speaker.playing == true {
            watching = speaker
            return
        }
        guard let request = player.handoffRequest(to: speaker) else {
            errorText = "手机上先放起一首歌，再接管。"
            return
        }
        handingOff = speaker.id
        errorText = nil
        notice = nil
        do {
            let result = try await APIClient.shared.handoff(request)
            if result.confirmed == true {
                // 音箱已经响起来了，手机这边别再出一份声。
                player.pause()
                notice = "已交给 \(speaker.name)。"
            } else {
                notice = "已发给 \(speaker.name)，等它确认。"
            }
            await reload()
        } catch {
            errorText = message(of: error)
        }
        handingOff = nil
    }

    private func test(_ alarm: AlarmItem) async {
        testingAlarm = alarm.id
        defer { testingAlarm = nil }
        do {
            try await APIClient.shared.alarmTest(id: alarm.id)
            notice = "\(alarm.timeText) 的闹钟正在试铃。"
        } catch {
            errorText = message(of: error)
        }
    }

    private func stop(_ alarm: AlarmItem) async {
        testingAlarm = alarm.id
        defer { testingAlarm = nil }
        do {
            try await APIClient.shared.alarmStop(id: alarm.id)
            notice = "已停掉。"
        } catch {
            errorText = message(of: error)
        }
    }

    private func snooze(_ alarm: AlarmItem) async {
        testingAlarm = alarm.id
        defer { testingAlarm = nil }
        do {
            try await APIClient.shared.alarmSnooze(id: alarm.id)
            notice = "五分钟后再响。"
        } catch {
            errorText = message(of: error)
        }
    }

    private func dissolve(_ pair: StereoPair) async {
        deletingPair = pair.id
        defer { deletingPair = nil }
        do {
            try await APIClient.shared.stereoDelete(id: pair.id)
            notice = "已解散「\(pair.name)」，两台音箱恢复独立接管。"
            await reload()
        } catch {
            errorText = message(of: error)
        }
    }

    private func message(of error: Error) -> String {
        (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
    }
}
