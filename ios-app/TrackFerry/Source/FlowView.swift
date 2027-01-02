import SwiftUI

/// 流转页：每一次点歌是怎么走的。
///
/// 版式跟 PWA `#/flow` 的骨架一致 —— 顶部设备胶囊、当前这台在放什么、接管按钮，
/// 下面是最近的点歌记录。PWA 那条会动的「河」是实时事件流画的，原生端这里用
/// 「去哪找」的三站轨道代替：哪一站接住了，这次点歌就是从那儿出声的。
struct FlowView: View {

    var pushed: Bool = false
    /// 打开时先选中哪台设备；nil 表示「全部」。
    var deviceID: String? = nil

    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var player = AudioPlayerManager.shared

    @State private var devices: [OutputDevice] = []
    @State private var ear: String?
    @State private var commands: [FlowCommand] = []
    @State private var opened: Int?
    @State private var isLoading = false
    @State private var errorText: String?
    @State private var notice: String?
    @State private var isHandingOff = false

    @State private var tryText = ""
    @State private var tryResult: RouteDecision?
    @State private var tryError: String?
    @State private var isTrying = false

    private var selected: OutputDevice? { devices.first { $0.id == ear } }

    private var visibleCommands: [FlowCommand] {
        guard let ear else { return commands }
        return commands.filter { $0.deviceId == ear }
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
                    capsules

                    if let selected {
                        headline(selected)
                    } else {
                        TFPageTitle(text: "流转", count: devices.isEmpty ? nil : "\(devices.count) 台")
                    }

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

                    tryBox
                    lanes
                    history
                }
                .padding(.horizontal, 16)
                .padding(.top, TFHead.top)
                .padding(.bottom, 40)
            }
            .background(TFBackground())
            .tfNavHidden()
            .tfSwipeBack()
            .task {
                if ear == nil { ear = deviceID }
                await reload()
            }
            .refreshable { await reload() }
        }
        .tfScheme()
    }

    // MARK: 设备胶囊

    private var capsules: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 10) {
                Button {
                    ear = nil
                } label: {
                    HStack(spacing: 8) {
                        Image(systemName: "waveform")
                            .font(.system(size: 15))
                        VStack(alignment: .leading, spacing: 1) {
                            Text("全部")
                                .font(.system(size: 15, weight: .medium))
                            Text("\(devices.count) 台")
                                .font(.system(size: 12))
                                .foregroundStyle(TF.ink3)
                        }
                    }
                    .foregroundStyle(ear == nil ? TF.ink : TF.ink2)
                    .padding(.horizontal, 14)
                    .frame(height: 52)
                    .background(TF.ink.opacity(ear == nil ? 0.16 : 0.08), in: Capsule())
                }
                .buttonStyle(.plain)

                ForEach(devices) { device in
                    Button {
                        ear = device.id
                    } label: {
                        HStack(spacing: 8) {
                            Image(systemName: device.isSpeaker ? "hifispeaker" : "tv")
                                .font(.system(size: 15))
                            VStack(alignment: .leading, spacing: 1) {
                                Text(device.name)
                                    .font(.system(size: 15, weight: .medium))
                                    .lineLimit(1)
                                Text(device.playing == true ? "正在听" : (device.online ? "在线" : "离线"))
                                    .font(.system(size: 12))
                                    .foregroundStyle(TF.ink3)
                            }
                        }
                        .foregroundStyle(ear == device.id ? TF.ink : TF.ink2)
                        .padding(.horizontal, 14)
                        .frame(height: 52)
                        .background(TF.ink.opacity(ear == device.id ? 0.16 : 0.08), in: Capsule())
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    // MARK: 当前这台

    private func headline(_ device: OutputDevice) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(device.nowPlayingLine?.replacingOccurrences(of: "正在听 · ", with: "") ?? (device.online ? "没在放歌" : "不在线"))
                .font(.system(size: 28, weight: .bold))
                .foregroundStyle(TF.ink)
                .lineLimit(2)

            Text(subtitle(device))
                .font(.system(size: 16, weight: .medium))
                .foregroundStyle(TF.stone)

            Button {
                Task { await takeover(device) }
            } label: {
                HStack(spacing: 8) {
                    if isHandingOff {
                        ProgressView()
                            .tint(TF.ink)
                            .scaleEffect(0.8)
                    }
                    Text(isHandingOff ? "正在接管…" : "接管")
                        .font(.system(size: 16, weight: .semibold))
                }
                .foregroundStyle(TF.ink)
                .padding(.horizontal, 26)
                .frame(height: 46)
                .background(TF.ink.opacity(0.12), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            }
            .buttonStyle(.plain)
            .disabled(isHandingOff || device.online == false)
        }
    }

    private func subtitle(_ device: OutputDevice) -> String {
        if device.playing == true {
            return device.isSpeaker ? "播放控制由小爱处理" : "由服务器直接控制"
        }
        if !device.online { return "先把它打开" }
        return "把手机上的歌接到这台设备"
    }

    // MARK: 试一句

    private var tryBox: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("试一句")
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(TF.ink)
            HStack(spacing: 10) {
                TextField("写一句点歌的话", text: $tryText)
                    .font(.system(size: 15))
                    .foregroundStyle(TF.ink)
                    .submitLabel(.go)
                    .onSubmit { Task { await tryRoute() } }
                    .padding(.horizontal, 14)
                    .frame(height: 44)
                    .background(TF.ink.opacity(0.10), in: Capsule())
                Button {
                    Task { await tryRoute() }
                } label: {
                    if isTrying {
                        ProgressView()
                            .tint(TF.ink)
                    } else {
                        Text("走一遍")
                            .font(.system(size: 14, weight: .medium))
                            .foregroundStyle(TF.ink)
                    }
                }
                .buttonStyle(.plain)
                .disabled(isTrying || tryText.trimmingCharacters(in: .whitespaces).isEmpty)
            }

            if let tryError {
                Text(tryError)
                    .font(.system(size: 13))
                    .foregroundStyle(TF.bad)
            } else if let tryResult {
                Text(routeText(tryResult))
                    .font(.system(size: 14))
                    .foregroundStyle(tryResult.decision == "native" ? TF.ink2 : TF.ok)
            } else {
                Text("只走一遍找歌的路，不出声。")
                    .font(.system(size: 13))
                    .foregroundStyle(TF.ink3)
            }
        }
        .padding(14)
        .background(TF.cardSolid.opacity(0.92), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
    }

    // MARK: 去哪里找

    private var lanes: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("去哪里找")
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(TF.ink)
            HStack(spacing: 0) {
                lane(name: "你的曲库", note: "先放收藏的，再看原唱", icon: "music.note", hit: lastHit == "library")
                laneDivider
                lane(name: "线上", note: "曲库没有才问", icon: "cloud", hit: lastHit == "online")
                laneDivider
                lane(name: "小爱", note: "都没找到，交给它", icon: "waveform", hit: lastHit == "native")
            }
        }
    }

    private var laneDivider: some View {
        Image(systemName: "chevron.right")
            .font(.system(size: 11, weight: .semibold))
            .foregroundStyle(TF.ink3)
            .padding(.horizontal, 4)
    }

    private func lane(name: String, note: String, icon: String, hit: Bool) -> some View {
        VStack(spacing: 6) {
            Image(systemName: icon)
                .font(.system(size: 18, weight: .light))
                .foregroundStyle(hit ? TF.stone : TF.ink2)
                .frame(width: 40, height: 40)
                .background(TF.ink.opacity(hit ? 0.16 : 0.08), in: Circle())
            Text(name)
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(hit ? TF.ink : TF.ink2)
            Text(note)
                .font(.system(size: 11))
                .foregroundStyle(TF.ink3)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
    }

    /// 最近一条记录是从哪一站出声的。
    private var lastHit: String? {
        guard let route = visibleCommands.first?.route else { return nil }
        if route.decision == "native" { return "native" }
        return route.source == "library" || route.source == nil ? "library" : "online"
    }

    // MARK: 记录

    private var history: some View {
        VStack(alignment: .leading, spacing: 10) {
            TFSectionHead(title: "最近点歌", count: visibleCommands.isEmpty ? nil : String(visibleCommands.count))

            if isLoading && commands.isEmpty {
                ProgressView("正在读记录…")
                    .tint(TF.ink)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 30)
            } else if visibleCommands.isEmpty {
                Text("还没有记录。对音箱说一句「播放某某的歌」，这里就会出现。")
                    .font(.system(size: 14))
                    .foregroundStyle(TF.ink2)
                    .padding(.vertical, 20)
            } else {
                VStack(spacing: 0) {
                    ForEach(Array(visibleCommands.enumerated()), id: \.element.id) { index, command in
                        commandRow(command)
                        if index < visibleCommands.count - 1 {
                            Divider()
                                .overlay(TF.lineSoft)
                        }
                    }
                }
            }
        }
    }

    private func commandRow(_ command: FlowCommand) -> some View {
        let isOpen = opened == command.id
        return VStack(alignment: .leading, spacing: 8) {
            Button {
                withAnimation(.easeOut(duration: 0.18)) {
                    opened = isOpen ? nil : command.id
                }
            } label: {
                HStack(spacing: 12) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(command.query.isEmpty ? "（没听清）" : command.query)
                            .font(.system(size: 16, weight: .medium))
                            .foregroundStyle(TF.ink)
                            .lineLimit(2)
                        HStack(spacing: 6) {
                            Text(command.deviceName ?? command.deviceId)
                            Text("·")
                            Text(clock(command.seenMs))
                        }
                        .font(.system(size: 12))
                        .foregroundStyle(TF.ink3)
                        if let route = command.route {
                            Text(routeText(route))
                                .font(.system(size: 13))
                                .foregroundStyle(route.decision == "native" ? TF.ink2 : TF.ok)
                                .lineLimit(2)
                        }
                    }
                    Spacer(minLength: 8)
                    Image(systemName: isOpen ? "chevron.up" : "chevron.down")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(TF.ink3)
                }
                .padding(.vertical, 12)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            if isOpen {
                VStack(alignment: .leading, spacing: 6) {
                    if command.intentKind != nil {
                        detailLine("听懂成", intentText(command))
                    }
                    if let answer = command.answer, !answer.isEmpty {
                        detailLine("音箱回", answer)
                    }
                    if let route = command.route {
                        detailLine("从哪来", tfSourceLabel(route.source))
                        if let reason = route.reason, !reason.isEmpty {
                            detailLine("为什么", reason)
                        }
                        if let list = route.list, !list.isEmpty {
                            detailLine("连播", list)
                        }
                    }
                    if let stage = command.stage, !stage.isEmpty {
                        detailLine("走到", stage)
                    }
                }
                .padding(.bottom, 12)
            }
        }
    }

    private func detailLine(_ label: String, _ value: String) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Text(label)
                .font(.system(size: 12))
                .foregroundStyle(TF.ink3)
                .frame(width: 52, alignment: .leading)
            Text(value)
                .font(.system(size: 13))
                .foregroundStyle(TF.ink2)
            Spacer(minLength: 0)
        }
    }

    private func intentText(_ command: FlowCommand) -> String {
        switch command.intentKind {
        case "song":
            if let artist = command.intentArtist, !artist.isEmpty, let title = command.intentTitle {
                return "\(artist)的《\(title)》"
            }
            return command.intentTitle.map { "《\($0)》" } ?? "点一首"
        case "artist": return command.intentArtist.map { "\($0)的歌" } ?? "听一位歌手"
        case "version": return command.intentArtist.map { "换成\($0)唱的" } ?? "换个版本"
        case "list": return command.intentTitle.map { "连播 \($0)" } ?? "连播"
        case "favorite": return "收藏 / 歌单"
        case "control": return "播放控制"
        case "random": return "随便放"
        default: return command.intentKind ?? "—"
        }
    }

    private func routeText(_ route: RouteDecision) -> String {
        if route.decision == "native" {
            return "交给小爱" + (route.reason.map { "：\($0)" } ?? "")
        }
        let source = tfSourceLabel(route.source)
        let title = route.title ?? "（没定下歌名）"
        let artist = route.artist.map { "　\($0)" } ?? ""
        return "\(source)会放 \(title)\(artist)"
    }

    // MARK: 动作

    private func reload() async {
        isLoading = true
        errorText = nil
        do {
            let outputs = try await APIClient.shared.outputs()
            devices = outputs.all
        } catch {
            errorText = message(of: error)
        }
        do {
            commands = try await APIClient.shared.flowCommands(limit: 50)
        } catch {
            if errorText == nil { errorText = message(of: error) }
        }
        isLoading = false
    }

    private func takeover(_ device: OutputDevice) async {
        guard let request = player.handoffRequest(to: device) else {
            errorText = "手机上先放起一首歌，再接管。"
            return
        }
        isHandingOff = true
        errorText = nil
        notice = nil
        do {
            let result = try await APIClient.shared.handoff(request)
            if result.confirmed == true {
                player.pause()
                notice = "已交给 \(device.name)。"
            } else {
                notice = "已发给 \(device.name)，等它确认。"
            }
            await reload()
        } catch {
            errorText = message(of: error)
        }
        isHandingOff = false
    }

    private func tryRoute() async {
        let text = tryText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        isTrying = true
        tryError = nil
        tryResult = nil
        do {
            tryResult = try await APIClient.shared.routeTry(text)
        } catch {
            tryError = message(of: error)
        }
        isTrying = false
    }

    private func clock(_ ms: Int64) -> String {
        let date = Date(timeIntervalSince1970: Double(ms) / 1000)
        let formatter = DateFormatter()
        formatter.dateFormat = "HH:mm"
        return formatter.string(from: date)
    }

    private func message(of error: Error) -> String {
        (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
    }
}
