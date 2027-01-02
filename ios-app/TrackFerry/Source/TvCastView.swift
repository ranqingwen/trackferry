import AVKit
import SwiftUI

/// 电视和投放。版式跟 PWA 手机端「电视」页：
///
/// 1. 大标题「电视」+ 琥珀实心「配对电视」
/// 2. 配对说明 + 已配对的电视（点进去是遥控）
/// 3. 「投放」+「重新搜索」+ 说明 + 搜到的 DLNA / Chromecast（开关）
/// 4. 「从这台设备投放」—— 系统自带的 AirPlay 选择器
struct TvCastView: View {

    var pushed: Bool = false
    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var player = AudioPlayerManager.shared

    @State private var tvs: [OutputDevice] = []
    @State private var paired: [PairedTV] = []
    // 批次 7：电视重命名。
    @State private var renamingTV: PairedTV?
    @State private var renameInput = ""
    @State private var casts: [CastDevice] = []
    @State private var castError: String?
    @State private var isScanning = false
    @State private var isLoading = false
    @State private var errorText: String?
    @State private var notice: String?

    @State private var showPair = false
    @State private var pairCode = ""
    @State private var pairPassword = ""
    @State private var isPairing = false
    @State private var pairError: String?

    @State private var remoteTarget: OutputDevice?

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

                    Text("打开电视上的 TrackFerry，选择服务器后输入屏幕上的配对码。")
                        .font(.system(size: 15))
                        .foregroundStyle(TF.ink2)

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

                    if isLoading && tvs.isEmpty && paired.isEmpty {
                        ProgressView("正在读设备…")
                            .tint(TF.ink)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 30)
                    } else if !paired.isEmpty {
                        tvList
                    }

                    castSection
                    airplaySection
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
        .tfPushItem($remoteTarget) { device in
            TvRemoteView(device: device, pushed: true)
        }
        .sheet(isPresented: $showPair) { pairSheet }
        .alert("重命名电视", isPresented: Binding(
            get: { renamingTV != nil },
            set: { if !$0 { renamingTV = nil } }
        )) {
            TextField("新名字（1–20 个字）", text: $renameInput)
            Button("保存") {
                if let tv = renamingTV {
                    let name = renameInput
                    Task {
                        do {
                            try await APIClient.shared.renameTV(id: tv.id, name: name)
                            await reload()
                        } catch {
                            errorText = tfMessage(of: error)
                        }
                    }
                }
                renamingTV = nil
            }
            Button("取消", role: .cancel) { renamingTV = nil }
        } message: {
            Text("电视上的显示名会跟着改。")
        }
    }

    // MARK: 头

    private var header: some View {
        HStack(alignment: .center) {
            TFPageTitle(text: "电视")
            Spacer(minLength: 8)
            Button {
                pairCode = ""
                pairPassword = ""
                pairError = nil
                showPair = true
            } label: {
                Text("配对电视")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(Color(hex: 0x1A1408))
                    .padding(.horizontal, 16)
                    .frame(height: 40)
                    .background(TF.stone, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            }
            .buttonStyle(.plain)
        }
    }

    // MARK: 电视

    private var tvList: some View {
        VStack(spacing: 0) {
            ForEach(Array(paired.enumerated()), id: \.element.id) { index, tv in
                tvRow(tv)
                if index < paired.count - 1 {
                    Divider()
                        .overlay(TF.lineSoft)
                        .padding(.leading, 62)
                }
            }
        }
    }

    private func tvRow(_ tv: PairedTV) -> some View {
        let live = tvs.first { $0.id == tv.id }
        return HStack(spacing: 14) {
            ZStack {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(TF.ink.opacity(0.08))
                Image(systemName: "tv")
                    .font(.system(size: 20, weight: .light))
                    .foregroundStyle(live?.online == true ? TF.ink : TF.ink3)
            }
            .frame(width: 42, height: 42)

            VStack(alignment: .leading, spacing: 4) {
                Text(tv.name)
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(TF.ink)
                HStack(spacing: 6) {
                    Circle()
                        .fill(live?.online == true ? TF.ok : TF.ink3)
                        .frame(width: 7, height: 7)
                    Text(live?.online == true ? "在线" : "不在线")
                        .font(.system(size: 13))
                        .foregroundStyle(TF.ink2)
                }
                if let now = live?.nowPlayingLine {
                    Text(now)
                        .font(.system(size: 13))
                        .foregroundStyle(TF.ink3)
                        .lineLimit(1)
                }
            }

            Spacer(minLength: 8)

            Image(systemName: "chevron.right")
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(TF.ink3)
        }
        .padding(.vertical, 14)
        .contentShape(Rectangle())
        .onTapGesture {
            guard let live else {
                errorText = "这台电视现在不在线，先在电视上打开 TrackFerry。"
                return
            }
            remoteTarget = live
        }
        .contextMenu {
            Button {
                renamingTV = tv
            } label: {
                Label("重命名", systemImage: "pencil")
            }
            Button(role: .destructive) {
                Task { await revoke(tv) }
            } label: {
                Label("取消配对", systemImage: "trash")
            }
        }
    }

    // MARK: 投放

    private var castSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .center) {
                Text("投放")
                    .font(.system(size: 24, weight: .bold))
                    .foregroundStyle(TF.ink)
                Spacer(minLength: 8)
                Button {
                    Task { await rescan() }
                } label: {
                    HStack(spacing: 6) {
                        if isScanning {
                            ProgressView()
                                .tint(TF.ink)
                                .scaleEffect(0.7)
                        }
                        Text("重新搜索")
                            .font(.system(size: 15, weight: .medium))
                    }
                    .foregroundStyle(TF.ink)
                }
                .buttonStyle(.plain)
                .disabled(isScanning)
            }

            Text("打开的设备会出现在「播放到」和「切换输出」里，由服务器直接控制，手机关了也照样放。")
                .font(.system(size: 15))
                .foregroundStyle(TF.ink2)

            if let castError, !castError.isEmpty {
                Text(castError)
                    .font(.system(size: 14))
                    .foregroundStyle(TF.bad)
            }

            if casts.isEmpty {
                Text("局域网里没找到 DLNA 或 Chromecast 设备。确认设备已开机、和服务器在同一个网段。")
                    .font(.system(size: 15))
                    .foregroundStyle(TF.ink2)
            } else {
                VStack(spacing: 0) {
                    ForEach(Array(casts.enumerated()), id: \.element.id) { index, device in
                        castRow(device)
                        if index < casts.count - 1 {
                            Divider()
                                .overlay(TF.lineSoft)
                        }
                    }
                }
            }
        }
    }

    private func castRow(_ device: CastDevice) -> some View {
        HStack(spacing: 14) {
            VStack(alignment: .leading, spacing: 3) {
                Text(device.name)
                    .font(.system(size: 16, weight: .medium))
                    .foregroundStyle(TF.ink)
                Text([device.kind.uppercased(), device.model, device.present ? nil : "现在没找到"]
                    .compactMap { $0 }
                    .joined(separator: " · "))
                    .font(.system(size: 13))
                    .foregroundStyle(TF.ink3)
            }
            Spacer(minLength: 8)
            Toggle("", isOn: Binding(
                get: { device.on },
                set: { newValue in Task { await setCast(device, on: newValue) } }
            ))
            .labelsHidden()
            .tint(TF.stone)
        }
        .padding(.vertical, 12)
    }

    // MARK: 本机 AirPlay

    private var airplaySection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("从这台设备投放")
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(TF.ink)
            HStack(alignment: .center, spacing: 12) {
                Text("用系统自带的 AirPlay，把这台手机正在放的声音送出去。")
                    .font(.system(size: 15))
                    .foregroundStyle(TF.ink2)
                Spacer(minLength: 8)
                HStack(spacing: 6) {
                    Text("选择设备")
                        .font(.system(size: 15, weight: .medium))
                        .foregroundStyle(TF.ink)
                    AirPlayRouteButton()
                        .frame(width: 30, height: 30)
                }
            }
        }
    }

    // MARK: 配对

    private var pairSheet: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 16) {
                Text("电视屏幕上会显示一个配对码，连同这台服务器的名字。")
                    .font(.system(size: 14))
                    .foregroundStyle(TF.ink2)

                VStack(alignment: .leading, spacing: 8) {
                    Text("配对码")
                        .font(.system(size: 13))
                        .foregroundStyle(TF.ink3)
                    TextField("例如 123456", text: $pairCode)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .keyboardType(.asciiCapable)
                        .font(.system(size: 17))
                        .padding(.horizontal, 14)
                        .frame(height: 46)
                        .background(TF.ink.opacity(0.10), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                }

                VStack(alignment: .leading, spacing: 8) {
                    Text("管理员密码")
                        .font(.system(size: 13))
                        .foregroundStyle(TF.ink3)
                    SecureField("网页端登录用的密码", text: $pairPassword)
                        .font(.system(size: 17))
                        .padding(.horizontal, 14)
                        .frame(height: 46)
                        .background(TF.ink.opacity(0.10), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                }

                if let pairError {
                    Text(pairError)
                        .font(.system(size: 13))
                        .foregroundStyle(TF.bad)
                }

                Button {
                    Task { await pair() }
                } label: {
                    HStack(spacing: 8) {
                        if isPairing {
                            ProgressView()
                                .tint(Color(hex: 0x1A1408))
                                .scaleEffect(0.8)
                        }
                        Text(isPairing ? "正在配对…" : "配对")
                            .font(.system(size: 16, weight: .semibold))
                    }
                    .foregroundStyle(Color(hex: 0x1A1408))
                    .frame(maxWidth: .infinity)
                    .frame(height: 48)
                    .background(TF.stone, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                }
                .buttonStyle(.plain)
                .disabled(isPairing || pairCode.trimmingCharacters(in: .whitespaces).isEmpty || pairPassword.isEmpty)

                Spacer(minLength: 0)
            }
            .padding(16)
            .background(TFBackground())
            .navigationTitle("配对电视")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button("取消") { showPair = false }
                }
            }
        }
        .tfScheme()
    }

    // MARK: 动作

    private func reload() async {
        isLoading = true
        errorText = nil
        do {
            let outputs = try await APIClient.shared.outputs()
            tvs = outputs.tvs
        } catch {
            errorText = message(of: error)
        }
        if let list = try? await APIClient.shared.pairedTVs() {
            paired = list
        }
        if let listing = try? await APIClient.shared.castListing() {
            casts = listing.devices
            castError = listing.error
        }
        isLoading = false
    }

    private func rescan() async {
        isScanning = true
        defer { isScanning = false }
        do {
            let listing = try await APIClient.shared.rescanCast()
            casts = listing.devices
            castError = listing.error
        } catch {
            errorText = message(of: error)
        }
        // 搜到设备要一会儿，回来再读一次。
        try? await Task.sleep(nanoseconds: 3_000_000_000)
        if let listing = try? await APIClient.shared.castListing() {
            casts = listing.devices
            castError = listing.error
        }
    }

    private func setCast(_ device: CastDevice, on: Bool) async {
        do {
            let listing = try await APIClient.shared.setCast(id: device.id, on: on)
            casts = listing.devices
            castError = listing.error
            await reload()
        } catch {
            errorText = message(of: error)
        }
    }

    private func pair() async {
        isPairing = true
        pairError = nil
        do {
            let tv = try await APIClient.shared.pairTV(
                code: pairCode.trimmingCharacters(in: .whitespaces),
                password: pairPassword
            )
            notice = "已配对 \(tv.name)。"
            showPair = false
            await reload()
        } catch {
            pairError = message(of: error)
        }
        isPairing = false
    }

    private func revoke(_ tv: PairedTV) async {
        do {
            try await APIClient.shared.revokeTV(id: tv.id)
            notice = "已取消配对 \(tv.name)。"
            await reload()
        } catch {
            errorText = message(of: error)
        }
    }

    private func message(of error: Error) -> String {
        (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
    }
}

/// 系统自带的 AirPlay 选择器。
struct AirPlayRouteButton: UIViewRepresentable {
    func makeUIView(context: Context) -> AVRoutePickerView {
        let picker = AVRoutePickerView()
        picker.tintColor = UIColor(TF.ink)
        picker.activeTintColor = UIColor(TF.stone)
        picker.prioritizesVideoDevices = false
        return picker
    }

    func updateUIView(_ uiView: AVRoutePickerView, context: Context) {}
}

/// 电视遥控：看这台电视在放什么、队列是什么，直接控制它。
struct TvRemoteView: View {

    let device: OutputDevice
    var pushed: Bool = false

    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var player = AudioPlayerManager.shared

    @State private var snapshot: OutputSnapshot?
    @State private var errorText: String?
    @State private var notice: String?
    @State private var isBusy = false
    @State private var volume: Double = 50
    @State private var hasVolume = false
    @State private var isHandingOff = false

    private var playback: TVPlayback? { snapshot?.playback }

    var body: some View {
        TFNavShell(pushed: pushed) {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    VStack(alignment: .leading, spacing: TFHead.gap) {
                        HStack(spacing: 0) {
                            TFBackButton(title: "更多") { dismiss() }
                            Spacer(minLength: 0)
                        }
                        .frame(height: TFHead.bar)
                        TFPageTitle(text: device.name)
                    }
                    if let playback {
                        nowPlaying(playback)
                        controls(playback)
                        if let items = snapshot?.items, !items.isEmpty {
                            queue(playback, items: items)
                        }
                    } else if errorText == nil {
                        ProgressView("正在读电视…")
                            .tint(TF.ink)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 50)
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

                    Button {
                        Task { await handoffHere() }
                    } label: {
                        HStack(spacing: 8) {
                            if isHandingOff {
                                ProgressView()
                                    .tint(TF.ink)
                                    .scaleEffect(0.8)
                            }
                            Text(isHandingOff ? "正在接力…" : "把手机上的歌接到这台电视")
                                .font(.system(size: 15, weight: .medium))
                        }
                        .foregroundStyle(TF.ink)
                        .frame(maxWidth: .infinity)
                        .frame(height: 46)
                        .background(TF.ink.opacity(0.12), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    }
                    .buttonStyle(.plain)
                    .disabled(isHandingOff)
                }
                .padding(.horizontal, 16)
                .padding(.top, TFHead.top)
                .padding(.bottom, 40)
            }
            .background(TFBackground())
            .tfNavHidden()
            .tfSwipeBack()
            .task { await load() }
            .refreshable { await load() }
        }
        .tfScheme()
    }

    private func nowPlaying(_ playback: TVPlayback) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 14) {
                CoverImage(id: snapshot?.items.first { $0.id == currentItemID(playback) }?.cover, size: .medium, corner: 12)
                    .frame(width: 72, height: 72)
                VStack(alignment: .leading, spacing: 4) {
                    Text(playback.current?.title ?? "没在放歌")
                        .font(.system(size: 18, weight: .semibold))
                        .foregroundStyle(TF.ink)
                        .lineLimit(2)
                    Text(playback.current?.artist ?? "—")
                        .font(.system(size: 14))
                        .foregroundStyle(TF.ink2)
                    Text("\(playback.index + 1) / \(playback.count) · \(playback.phase == "playing" ? "正在放" : "停着")")
                        .font(.system(size: 12))
                        .foregroundStyle(TF.ink3)
                }
                Spacer(minLength: 0)
            }

            let duration = Double(playback.durationMs ?? 0) / 1000
            let position = Double(playback.positionMs) / 1000
            VStack(spacing: 4) {
                ProgressView(value: duration > 0 ? min(position / duration, 1) : 0)
                    .tint(TF.stone)
                HStack {
                    Text(tfClock(position))
                    Spacer()
                    Text(duration > 0 ? tfClock(duration) : "--:--")
                }
                .font(.system(size: 12))
                .foregroundStyle(TF.ink3)
            }
        }
    }

    private func controls(_ playback: TVPlayback) -> some View {
        VStack(spacing: 16) {
            HStack(spacing: 34) {
                Button {
                    Task { await send("previous") }
                } label: {
                    Image(systemName: "backward.fill")
                        .font(.system(size: 22))
                        .foregroundStyle(TF.ink)
                }
                .buttonStyle(.plain)

                Button {
                    Task { await send(playback.phase == "playing" ? "pause" : "play") }
                } label: {
                    Image(systemName: playback.phase == "playing" ? "pause.circle.fill" : "play.circle.fill")
                        .font(.system(size: 54, weight: .light))
                        .foregroundStyle(TF.ink)
                }
                .buttonStyle(.plain)
                .disabled(isBusy)

                Button {
                    Task { await send("next") }
                } label: {
                    Image(systemName: "forward.fill")
                        .font(.system(size: 22))
                        .foregroundStyle(TF.ink)
                }
                .buttonStyle(.plain)
            }

            HStack(spacing: 12) {
                Image(systemName: "speaker.fill")
                    .font(.system(size: 13))
                    .foregroundStyle(TF.ink3)
                Slider(value: $volume, in: 0...100, step: 1) { editing in
                    if !editing {
                        Task { await send("volume", volume: Int(volume)) }
                    }
                }
                .tint(TF.stone)
                Text(hasVolume ? "\(Int(volume))" : "—")
                    .font(.system(size: 13))
                    .foregroundStyle(TF.ink3)
                    .frame(width: 30)
            }

            HStack(spacing: 10) {
                ForEach(["order", "loop", "shuffle", "one"], id: \.self) { mode in
                    Button {
                        Task { await send("mode", mode: mode) }
                    } label: {
                        Text(modeName(mode))
                            .font(.system(size: 13, weight: .medium))
                            .foregroundStyle(playback.mode == mode ? TF.stone : TF.ink2)
                            .padding(.horizontal, 12)
                            .frame(height: 34)
                            .background(TF.ink.opacity(playback.mode == mode ? 0.16 : 0.08), in: Capsule())
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 8)
    }

    private func queue(_ playback: TVPlayback, items: [TVTrack]) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            TFSectionHead(title: "队列", count: String(playback.count))
            VStack(spacing: 0) {
                ForEach(Array(items.enumerated()), id: \.element.id) { offset, item in
                    let index = (snapshot?.from ?? 0) + offset
                    Button {
                        Task { await send("jump", index: index) }
                    } label: {
                        HStack(spacing: 12) {
                            Text("\(index + 1)")
                                .font(.system(size: 13))
                                .foregroundStyle(index == playback.index ? TF.stone : TF.ink3)
                                .frame(width: 26, alignment: .trailing)
                            CoverImage(id: item.cover, size: .small, corner: 8)
                                .frame(width: 38, height: 38)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(item.title)
                                    .font(.system(size: 15, weight: index == playback.index ? .semibold : .regular))
                                    .foregroundStyle(TF.ink)
                                    .lineLimit(1)
                                Text(item.artist)
                                    .font(.system(size: 12))
                                    .foregroundStyle(TF.ink3)
                                    .lineLimit(1)
                            }
                            Spacer(minLength: 8)
                        }
                        .padding(.vertical, 8)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
            if snapshot?.whole == false {
                Text("队列太长，这里只显示正在放的那首附近的一段。")
                    .font(.system(size: 12))
                    .foregroundStyle(TF.ink3)
            }
        }
    }

    private func currentItemID(_ playback: TVPlayback) -> String? {
        guard let current = playback.current else { return nil }
        if let online = current.online, !online.isEmpty { return "online:\(online)" }
        if let id = current.id, id > 0 { return "track:\(id)" }
        return nil
    }

    private func modeName(_ mode: String) -> String {
        switch mode {
        case "loop": return "列表循环"
        case "shuffle": return "随机"
        case "one": return "单曲循环"
        default: return "顺序"
        }
    }

    // MARK: 动作

    private func load() async {
        errorText = nil
        do {
            let snap = try await APIClient.shared.outputSnapshot(id: device.id)
            snapshot = snap
            if let v = snap.playback.volume {
                volume = Double(v)
                hasVolume = true
            }
        } catch {
            errorText = message(of: error)
        }
    }

    private func send(_ action: String, index: Int? = nil, volume: Int? = nil, mode: String? = nil) async {
        isBusy = true
        errorText = nil
        var body = TVCommandBody(action: action)
        body.index = index
        body.volume = volume
        body.mode = mode
        body.revision = snapshot?.playback.revision
        body.entry = snapshot?.playback.entry
        body.waitForConfirmation = true
        do {
            let result = try await APIClient.shared.outputCommand(id: device.id, body)
            if result.confirmed == false {
                errorText = "电视没确认这次操作。"
            }
            await load()
        } catch {
            errorText = message(of: error)
        }
        isBusy = false
    }

    private func handoffHere() async {
        guard let request = player.handoffRequest(to: device) else {
            errorText = "手机上先放起一首歌，再接过来。"
            return
        }
        isHandingOff = true
        errorText = nil
        do {
            let result = try await APIClient.shared.handoff(request)
            if result.confirmed == true {
                player.pause()
                notice = "已接到这台电视。"
            } else {
                notice = "已发给电视，等它确认。"
            }
            await load()
        } catch {
            errorText = message(of: error)
        }
        isHandingOff = false
    }

    private func message(of error: Error) -> String {
        (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
    }
}
