import SwiftUI

// MARK: - 模型

/// `GET /api/library` 里跟音质有关的几项。
struct QualityLibraryState: Decodable {
    /// 在线音源的音质：`lossless` / `high` / `standard`。
    let quality: String?
    /// 有没有 ffmpeg（有就能转码）。
    let ffmpeg: Bool?
    /// 有没有连着能自己转码的曲库服务器。
    let serverMp3: Bool?
    /// 投屏时无损歌是不是先转 MP3。
    let castMp3: Bool?
}

/// 音箱上的一条提示。
struct QualityDeviceNote: Decodable, Hashable {
    let kind: String
}

/// `GET /api/devices` 里的一台音箱（只取音质要用的几项）。
struct QualityDevice: Decodable, Identifiable, Hashable {
    let deviceId: String
    let name: String
    let alias: String?
    let hardware: String?
    let model: String?
    let inAccount: Bool
    let mode: String
    /// 无损歌到它那里先转 MP3。
    let mp3: Bool
    /// 有 ffmpeg，所以能开 mp3。
    let canMp3: Bool
    /// 连着能自己转码的曲库服务器。
    let serverMp3: Bool
    let notes: [QualityDeviceNote]?

    var id: String { deviceId }

    var title: String {
        if let alias, !alias.isEmpty { return alias }
        return name.isEmpty ? "未命名音箱" : name
    }

    /// 这个型号可能放不了无损。
    var noFLAC: Bool { notes?.contains(where: { $0.kind == "flac" }) ?? false }

    /// 转得了、或者已经开着、或者型号放不了无损 —— 只有这几种才值得给开关。
    var worthShowing: Bool { canMp3 || serverMp3 || mp3 || noFLAC }
}

struct QualityDevicesResponse: Decodable {
    let devices: [QualityDevice]
}

private func tfQualityMessage(of error: Error) -> String {
    (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
}

// MARK: - 音质

/// 音质：在线音源、投屏、音箱各用哪一档。本机播放的码率在「音质与音效」里。
struct QualitySettingsView: View {

    @State private var state: QualityLibraryState?
    @State private var devices: [QualityDevice] = []
    @State private var busy = false
    @State private var errorText: String?

    private var speakers: [QualityDevice] {
        devices.filter { $0.inAccount && $0.mode != "off" && $0.worthShowing }
    }

    private var canCast: Bool {
        guard let state else { return false }
        return (state.ffmpeg == true) || (state.serverMp3 == true)
    }

    var body: some View {
        TFSubPage(title: "音质") {
            List {
                if let errorText {
                    Text(errorText)
                        .font(.system(size: 13))
                        .foregroundStyle(TF.bad)
                }
                if let state {
                    Section {
                        Picker("在线音源", selection: Binding(
                            get: { state.quality ?? "high" },
                            set: { value in Task { await pickQuality(value) } }
                        )) {
                            Text("无损").tag("lossless")
                            Text("高品质").tag("high")
                            Text("省流量").tag("standard")
                        }
                        .pickerStyle(.segmented)
                        .disabled(busy)
                    } header: {
                        Text("在线音源")
                    } footer: {
                        Text("线上找来的歌按哪一档取。")
                    }

                    Section {
                        Toggle("投屏先转 MP3", isOn: Binding(
                            get: { state.castMp3 == true },
                            set: { value in Task { await setCast(value) } }
                        ))
                        .tint(TF.teal)
                        .disabled(busy || (!canCast && state.castMp3 != true))
                    } header: {
                        Text("投屏")
                    } footer: {
                        Text("电视或投放设备放不了 FLAC 时打开；无损歌会先转成 320k MP3。")
                    }

                    if !speakers.isEmpty {
                        Section {
                            ForEach(speakers) { device in
                                Toggle(isOn: Binding(
                                    get: { device.mp3 },
                                    set: { value in Task { await setMP3(device, value) } }
                                )) {
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(device.title)
                                            .font(.system(size: 15, weight: .medium))
                                            .foregroundStyle(TF.ink)
                                        Text(device.mp3 ? "无损歌先转成 320k MP3" : (device.noFLAC ? "这个型号可能放不了无损" : "音箱放无损不出声时打开"))
                                            .font(.system(size: 12))
                                            .foregroundStyle(TF.ink3)
                                    }
                                }
                                .tint(TF.teal)
                                .disabled(busy)
                            }
                        } header: {
                            Text("音箱")
                        } footer: {
                            Text("每一台单独开关。")
                        }
                    }

                    Section {
                        Text("这台设备上放歌用原文件还是转码档，在「更多 → 音质与音效」里改。")
                            .font(.system(size: 13))
                            .foregroundStyle(TF.ink3)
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
            state = try await APIClient.shared.qualityState()
        } catch {
            errorText = tfQualityMessage(of: error)
        }
        devices = (try? await APIClient.shared.qualityDevices()) ?? []
    }

    private func pickQuality(_ quality: String) async {
        busy = true
        errorText = nil
        defer { busy = false }
        do {
            _ = try await APIClient.shared.setOnlineQuality(quality)
            state = try await APIClient.shared.qualityState()
        } catch {
            errorText = tfQualityMessage(of: error)
            await load()
        }
    }

    private func setCast(_ on: Bool) async {
        busy = true
        errorText = nil
        defer { busy = false }
        do {
            _ = try await APIClient.shared.setCastMP3(on)
            state = try await APIClient.shared.qualityState()
        } catch {
            errorText = tfQualityMessage(of: error)
            await load()
        }
    }

    private func setMP3(_ device: QualityDevice, _ on: Bool) async {
        busy = true
        errorText = nil
        defer { busy = false }
        do {
            let saved = try await APIClient.shared.setDeviceMP3(id: device.deviceId, on: on)
            devices = devices.map { $0.deviceId == saved.deviceId ? saved : $0 }
        } catch {
            errorText = tfQualityMessage(of: error)
            devices = (try? await APIClient.shared.qualityDevices()) ?? devices
        }
    }
}
