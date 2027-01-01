import SwiftUI

// MARK: - 音箱/电视深度（批次 7）

// MARK: API

/// 设备管理返回的 ACK（服务端回完整 deviceView，这里只关心成功）。
struct DeviceAck: Decodable {}

/// `GET /api/devices/{id}/queue` 的一条。
struct DeviceQueueItem: Decodable, Identifiable, Hashable {
    let title: String
    let artist: String
    let source: String?

    var id: String { "\(title)|\(artist)|\(source ?? "")" }
}

/// `GET /api/devices/{id}/queue`。
struct DeviceQueueResponse: Decodable {
    let on: Bool?
    let list: String?
    let total: Int?
    let mode: String?
    let wishes: [DeviceQueueItem]?
    let songs: [DeviceQueueItem]?
}

extension APIClient {

    /// 接管方式：off / observe / takeover。
    func setDeviceMode(id: String, mode: String) async throws {
        struct Body: Encodable { let mode: String }
        let _: DeviceAck = try await webPatch("devices/\(encodePathComponent(id))", body: Body(mode: mode))
    }

    /// 静音方式：normal（不静音）/ strong（米家强静音）/ wait（等到歌头再动）。
    func setDeviceHush(id: String, hush: String) async throws {
        struct Body: Encodable { let hush: String }
        let _: DeviceAck = try await webPatch("devices/\(encodePathComponent(id))", body: Body(hush: hush))
    }

    /// 音箱队列。
    func deviceQueue(id: String) async throws -> DeviceQueueResponse {
        try await webGet("devices/\(encodePathComponent(id))/queue")
    }

    /// 接管自检。
    func takeoverTest(id: String) async throws {
        try await webPostVoid("devices/\(encodePathComponent(id))/takeover-test", body: EmptyBody())
    }

    /// 电视重命名（1–20 个字符）。
    func renameTV(id: String, name: String) async throws {
        struct Body: Encodable { let name: String }
        let _: DeviceAck = try await webPatch("tv/devices/\(encodePathComponent(id))", body: Body(name: name))
    }
}

// MARK: 设备详情表单 + 测试

/// 音箱详情：接管方式 / 静音方式 / 无损转 MP3 / 接管自检 / 看队列。
struct DeviceDetailSheet: View {

    let device: OutputDevice

    @Environment(\.dismiss) private var dismiss
    @State private var mp3 = false
    @State private var canMp3 = false
    @State private var mode = "off"
    @State private var hush = "normal"
    @State private var busy = false
    @State private var message: String?
    @State private var testResult: String?

    private let hushChoices = [("normal", "不静音"), ("strong", "米家强静音"), ("wait", "等歌头再动")]

    var body: some View {
        NavigationStack {
            List {
                Section("基本信息") {
                    LabeledContent("名称", value: device.name)
                    LabeledContent("状态", value: device.statusLine)
                    if let kind = device.kind, !kind.isEmpty {
                        LabeledContent("型号", value: kind.uppercased())
                    }
                }

                Section("接管") {
                    Picker("接管方式", selection: $mode) {
                        Text("不管").tag("off")
                        Text("只观察").tag("observe")
                        Text("接管").tag("takeover")
                    }
                    .onChange(of: mode) { _ in Task { await save() } }

                    Button {
                        Task { await test() }
                    } label: {
                        if busy {
                            ProgressView().tint(TF.ink)
                        } else {
                            Text("接管自检")
                        }
                    }
                    if let testResult {
                        Text(testResult)
                            .font(.system(size: 12))
                            .foregroundStyle(TF.ink3)
                    }
                }

                Section("静音与转码") {
                    Picker("静音方式", selection: $hush) {
                        ForEach(hushChoices, id: \.0) { item in
                            Text(item.1).tag(item.0)
                        }
                    }
                    .onChange(of: hush) { _ in Task { await saveHush() } }

                    Toggle("无损歌先转 MP3", isOn: $mp3)
                        .onChange(of: mp3) { _ in Task { await saveMp3() } }
                    if !canMp3 {
                        Text("这台设备所在链路不支持转码。")
                            .font(.system(size: 12))
                            .foregroundStyle(TF.ink3)
                    }
                }

                if let message {
                    Section {
                        Text(message)
                            .font(.system(size: 12))
                            .foregroundStyle(TF.ink2)
                    }
                }
            }
            .navigationTitle(device.name)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button("完成") { dismiss() }
                }
            }
        }
        .tfScheme()
        .task { await load() }
    }

    private func load() async {
        do {
            let devices = try await APIClient.shared.qualityDevices()
            if let mine = devices.first(where: { $0.deviceId == device.id || $0.name == device.name }) {
                mp3 = mine.mp3
                canMp3 = mine.canMp3 || mine.serverMp3
                mode = mine.mode
            }
        } catch {
            message = tfMessage(of: error)
        }
    }

    private func save() async {
        do {
            try await APIClient.shared.setDeviceMode(id: device.id, mode: mode)
            message = "接管方式已改为「\(modeWord)」。"
        } catch {
            message = tfMessage(of: error)
        }
    }

    private var modeWord: String {
        switch mode {
        case "off": return "不管"
        case "observe": return "只观察"
        default: return "接管"
        }
    }

    private func saveHush() async {
        do {
            try await APIClient.shared.setDeviceHush(id: device.id, hush: hush)
            message = "静音方式已保存。"
        } catch {
            message = tfMessage(of: error)
        }
    }

    private func saveMp3() async {
        do {
            _ = try await APIClient.shared.setDeviceMP3(id: device.id, on: mp3)
            message = "转码设置已保存。"
        } catch {
            message = tfMessage(of: error)
        }
    }

    private func test() async {
        busy = true
        defer { busy = false }
        do {
            try await APIClient.shared.takeoverTest(id: device.id)
            testResult = "自检通过：这台音箱可以被接管。"
        } catch {
            testResult = "自检没过：\(tfMessage(of: error))"
        }
    }
}

// MARK: 音箱/电视队列

/// 这台设备当前的队列（ wishes 是点歌愿望，songs 是排好的歌）。
struct DeviceQueueSheet: View {

    let device: OutputDevice

    @Environment(\.dismiss) private var dismiss
    @State private var response: DeviceQueueResponse?
    @State private var errorText: String?

    var body: some View {
        NavigationStack {
            Group {
                if let errorText {
                    Text(errorText)
                        .font(.system(size: 13))
                        .foregroundStyle(TF.bad)
                        .padding()
                } else if let response {
                    List {
                        Section("队列状态") {
                            LabeledContent("在放我们的歌", value: response.on == true ? "是" : "不是")
                            if let list = response.list, !list.isEmpty {
                                LabeledContent("来源", value: list)
                            }
                            if let total = response.total {
                                LabeledContent("队列长度", value: "\(total) 首")
                            }
                            if let mode = response.mode, !mode.isEmpty {
                                LabeledContent("播放方式", value: mode)
                            }
                        }
                        if let wishes = response.wishes, !wishes.isEmpty {
                            Section("点歌愿望") {
                                ForEach(wishes) { item in
                                    row(item)
                                }
                            }
                        }
                        if let songs = response.songs, !songs.isEmpty {
                            Section("接下来放") {
                                ForEach(songs) { item in
                                    row(item)
                                }
                            }
                        }
                    }
                } else {
                    ProgressView("正在读队列…")
                        .tint(TF.ink)
                }
            }
            .navigationTitle("\(device.name) 的队列")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button("完成") { dismiss() }
                }
            }
        }
        .tfScheme()
        .task { await load() }
    }

    private func row(_ item: DeviceQueueItem) -> some View {
        HStack(spacing: 10) {
            CoverImage(id: nil, size: .small, corner: 8)
                .frame(width: 36, height: 36)
            VStack(alignment: .leading, spacing: 2) {
                Text(item.title)
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(TF.ink)
                    .lineLimit(1)
                Text(item.artist)
                    .font(.system(size: 12))
                    .foregroundStyle(TF.ink3)
                    .lineLimit(1)
            }
        }
        .padding(.vertical, 2)
    }

    private func load() async {
        do {
            response = try await APIClient.shared.deviceQueue(id: device.id)
        } catch {
            errorText = tfMessage(of: error)
        }
    }
}

// MARK: 玩法指南

/// 音箱玩法指南：静态说明页。
struct SpeakerGuideView: View {
    var body: some View {
        List {
            Section("对小爱说什么") {
                guide("「播放xxx」", "用歌名点歌，找到就放到音箱上放")
                guide("「下一首」", "切到队列里的下一首")
                guide("「暂停 / 继续」", "停一停，再接着放")
                guide("「音量大一点 / 小一点」", "调音箱音量")
            }
            Section("接管说明") {
                guide("只观察", "音箱放的东西会在 App 里同步显示，但不参与调度")
                guide("接管", "队列、进度、点歌全由 TrackFerry 说了算")
                guide("不管", "跟 TrackFerry 没有任何互动")
            }
            Section("小技巧") {
                guide("音乐闹钟", "在「音乐闹钟」页签里给音箱定时放歌")
                guide("立体声组合", "两台同型号音箱可以组一对左右声道")
                guide("离线听", "手机上下载的歌不走音箱，直接本机放")
            }
        }
        .navigationTitle("玩法指南")
        .navigationBarTitleDisplayMode(.inline)
        .tfScheme()
    }

    private func guide(_ cmd: String, _ desc: String) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(cmd)
                .font(.system(size: 15, weight: .medium))
                .foregroundStyle(TF.ink)
            Text(desc)
                .font(.system(size: 13))
                .foregroundStyle(TF.ink3)
        }
        .padding(.vertical, 2)
    }
}
