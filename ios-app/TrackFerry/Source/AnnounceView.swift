import AVFoundation
import SwiftUI

/// 录一段话，存成 WAV。服务端 `voice.Prepare` 收 WAV，最长 60 秒。
final class VoiceRecorder: NSObject, ObservableObject, AVAudioRecorderDelegate {

    @Published private(set) var isRecording = false
    @Published private(set) var seconds: Double = 0

    private var recorder: AVAudioRecorder?
    private var timer: Timer?
    private var fileURL: URL?

    /// 麦克风权限。iOS 17 起换了新接口，老系统走老接口。
    static func requestPermission() async -> Bool {
        if #available(iOS 17.0, *) {
            return await AVAudioApplication.requestRecordPermission()
        } else {
            return await withCheckedContinuation { continuation in
                AVAudioSession.sharedInstance().requestRecordPermission { granted in
                    continuation.resume(returning: granted)
                }
            }
        }
    }

    func start() throws {
        let session = AVAudioSession.sharedInstance()
        try session.setCategory(.playAndRecord, mode: .default, options: [.allowBluetooth, .defaultToSpeaker])
        try session.setActive(true)

        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("announce-\(UUID().uuidString).wav")
        let settings: [String: Any] = [
            AVFormatIDKey: Int(kAudioFormatLinearPCM),
            AVSampleRateKey: 44_100,
            AVNumberOfChannelsKey: 1,
            AVLinearPCMBitDepthKey: 16,
            AVLinearPCMIsFloatKey: false,
            AVLinearPCMIsBigEndianKey: false,
            AVLinearPCMIsNonInterleaved: false,
        ]
        let recorder = try AVAudioRecorder(url: url, settings: settings)
        recorder.delegate = self
        guard recorder.record() else {
            throw NSError(domain: "VoiceRecorder", code: 1, userInfo: [NSLocalizedDescriptionKey: "录音没能开始"])
        }

        self.recorder = recorder
        self.fileURL = url
        isRecording = true
        seconds = 0
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: 0.1, repeats: true) { [weak self] _ in
            guard let self, let recorder = self.recorder else { return }
            self.seconds = recorder.currentTime
        }
    }

    /// 停下录音，返回录好的文件。
    @discardableResult
    func stop() -> URL? {
        timer?.invalidate()
        timer = nil
        recorder?.stop()
        recorder = nil
        isRecording = false
        // 录完把音频会话还回去，别让后台播放受影响。
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        return fileURL
    }

    func discard() {
        _ = stop()
        if let fileURL { try? FileManager.default.removeItem(at: fileURL) }
        fileURL = nil
        seconds = 0
    }
}

/// 传声：说一句话，在家里的音箱上播出来。
struct AnnounceView: View {

    var pushed: Bool = false
    @Environment(\.dismiss) private var dismiss

    @StateObject private var recorder = VoiceRecorder()

    @State private var targets: AnnounceTargets?
    @State private var selected: Set<String> = []
    @State private var volume: Double = 0
    @State private var chime = true
    @State private var isLoading = false
    @State private var isSending = false
    @State private var errorText: String?
    @State private var job: AnnounceJob?
    @State private var pollTask: Task<Void, Never>?

    private var speakers: [AnnounceSpeaker] { targets?.speakers ?? [] }
    private var maxSeconds: Int { targets?.maxSeconds ?? 60 }

    var body: some View {
        TFNavShell(pushed: pushed) {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    VStack(alignment: .leading, spacing: TFHead.gap) {
                        HStack(spacing: 0) {
                            TFBackButton(title: "更多") {
                                recorder.discard()
                                dismiss()
                            }
                            Spacer(minLength: 0)
                        }
                        .frame(height: TFHead.bar)
                        TFPageTitle(text: "传声")
                    }
                    if isLoading && targets == nil {
                        ProgressView("正在读音箱…")
                            .tint(TF.ink)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 40)
                    } else if let unavailable = targets?.unavailable, !unavailable.isEmpty {
                        notice(unavailable)
                    } else if speakers.isEmpty {
                        notice("还没有接入的音箱，先在音箱页打开一台。")
                    } else {
                        speakerPicker
                        options
                        recordButton
                    }

                    if let errorText {
                        Text(errorText)
                            .font(.system(size: 13))
                            .foregroundStyle(TF.bad)
                    }

                    if let job {
                        jobView(job)
                    }
                }
                .padding(.horizontal, 16)
                .padding(.top, TFHead.top)
                .padding(.bottom, 40)
            }
            .background(TFBackground())
            .tfNavHidden()
            .tfSwipeBack()
            .task { await load() }
            .onDisappear {
                pollTask?.cancel()
                recorder.discard()
            }
        }
        .tfScheme()
    }

    private func notice(_ text: String) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("现在传不了")
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(TF.ink)
            Text(text)
                .font(.system(size: 14))
                .foregroundStyle(TF.ink2)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .background(TF.cardSolid.opacity(0.92), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
    }

    // MARK: 选音箱

    private var speakerPicker: some View {
        VStack(alignment: .leading, spacing: 10) {
            TFSectionHead(title: "播到哪几台", count: selected.isEmpty ? nil : "已选 \(selected.count)")
            VStack(spacing: 0) {
                ForEach(Array(speakers.enumerated()), id: \.element.id) { index, speaker in
                    Button {
                        if selected.contains(speaker.id) {
                            selected.remove(speaker.id)
                        } else {
                            selected.insert(speaker.id)
                        }
                    } label: {
                        HStack(spacing: 12) {
                            Image(systemName: selected.contains(speaker.id) ? "checkmark.circle.fill" : "circle")
                                .font(.system(size: 20))
                                .foregroundStyle(selected.contains(speaker.id) ? TF.stone : TF.ink3)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(speaker.name)
                                    .font(.system(size: 16, weight: .medium))
                                    .foregroundStyle(TF.ink)
                                Text([speaker.hardware?.uppercased(), speaker.stereo == true ? "立体声组合" : nil, speaker.playing == true ? "正在放歌，传完接着放" : nil]
                                    .compactMap { $0 }
                                    .joined(separator: " · "))
                                    .font(.system(size: 12))
                                    .foregroundStyle(TF.ink3)
                            }
                            Spacer(minLength: 0)
                        }
                        .padding(.vertical, 12)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)

                    if index < speakers.count - 1 {
                        Divider().overlay(TF.lineSoft)
                    }
                }
            }
        }
    }

    // MARK: 选项

    private var options: some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text("这一段的音量")
                        .font(.system(size: 15))
                        .foregroundStyle(TF.ink)
                    Spacer()
                    Text(volume == 0 ? "用音箱自己的" : "\(Int(volume))")
                        .font(.system(size: 13))
                        .foregroundStyle(TF.ink3)
                }
                Slider(value: $volume, in: 0...100, step: 1)
                    .tint(TF.stone)
            }

            Toggle(isOn: $chime) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("播之前先响一声提示音")
                        .font(.system(size: 15))
                        .foregroundStyle(TF.ink)
                    Text("关掉就直接开口。")
                        .font(.system(size: 12))
                        .foregroundStyle(TF.ink3)
                }
            }
            .tint(TF.stone)
        }
        .padding(16)
        .background(TF.cardSolid.opacity(0.92), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
    }

    // MARK: 录音

    private var recordButton: some View {
        VStack(spacing: 12) {
            Button {
                Task { await toggleRecording() }
            } label: {
                ZStack {
                    Circle()
                        .fill(recorder.isRecording ? TF.heart.opacity(0.22) : TF.ink.opacity(0.10))
                        .frame(width: 96, height: 96)
                    RoundedRectangle(cornerRadius: recorder.isRecording ? 8 : 28, style: .continuous)
                        .fill(recorder.isRecording ? TF.heart : TF.stone)
                        .frame(width: recorder.isRecording ? 34 : 56, height: recorder.isRecording ? 34 : 56)
                }
            }
            .buttonStyle(.plain)
            .disabled(isSending || selected.isEmpty)

            if recorder.isRecording {
                Text("\(tfClock(recorder.seconds)) / \(tfClock(Double(maxSeconds)))")
                    .font(.system(size: 15, weight: .medium))
                    .foregroundStyle(TF.ink)
                    .monospacedDigit()
            } else if isSending {
                HStack(spacing: 8) {
                    ProgressView().tint(TF.ink)
                    Text("正在传过去…")
                        .font(.system(size: 14))
                        .foregroundStyle(TF.ink2)
                }
            } else {
                Text(selected.isEmpty ? "先选至少一台音箱" : "点一下开始说，说完再点一下")
                    .font(.system(size: 14))
                    .foregroundStyle(TF.ink2)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 10)
    }

    // MARK: 进度

    private func jobView(_ job: AnnounceJob) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text(job.done ? "传完了" : "正在播")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(TF.ink)
                Spacer()
                if let length = job.lengthMs {
                    Text(tfClock(Double(length) / 1000))
                        .font(.system(size: 13))
                        .foregroundStyle(TF.ink3)
                }
            }

            VStack(spacing: 0) {
                ForEach(Array(job.targets.enumerated()), id: \.element.id) { index, target in
                    HStack(spacing: 12) {
                        Circle()
                            .fill(color(of: target.state))
                            .frame(width: 8, height: 8)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(target.name)
                                .font(.system(size: 15, weight: .medium))
                                .foregroundStyle(TF.ink)
                            Text([target.stateText, target.detail, target.resumed == true ? "原来的歌接着放了" : nil]
                                .compactMap { $0 }
                                .joined(separator: " · "))
                                .font(.system(size: 12))
                                .foregroundStyle(TF.ink3)
                        }
                        Spacer(minLength: 0)
                    }
                    .padding(.vertical, 10)

                    if index < job.targets.count - 1 {
                        Divider().overlay(TF.lineSoft)
                    }
                }
            }

            if !job.done {
                Button {
                    Task { await stopJob(job) }
                } label: {
                    Text("停下")
                        .font(.system(size: 15, weight: .medium))
                        .foregroundStyle(TF.ink)
                        .frame(maxWidth: .infinity)
                        .frame(height: 44)
                        .background(TF.ink.opacity(0.12), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                }
                .buttonStyle(.plain)
            }
        }
        .padding(16)
        .background(TF.cardSolid.opacity(0.92), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
    }

    private func color(of state: String) -> Color {
        switch state {
        case "playing": return TF.stone
        case "done": return TF.ok
        case "failed": return TF.bad
        default: return TF.ink3
        }
    }

    // MARK: 动作

    private func load() async {
        isLoading = true
        errorText = nil
        do {
            let result = try await APIClient.shared.announceTargets()
            targets = result
            // 只有一台音箱时默认选上，省一步。
            if result.speakers.count == 1, selected.isEmpty {
                selected = [result.speakers[0].id]
            }
        } catch {
            errorText = message(of: error)
        }
        isLoading = false
    }

    private func toggleRecording() async {
        if recorder.isRecording {
            guard let url = recorder.stop() else { return }
            await send(url)
            return
        }
        errorText = nil
        guard await VoiceRecorder.requestPermission() else {
            errorText = "没有麦克风权限。到「设置 → TrackFerry」里打开。"
            return
        }
        do {
            try recorder.start()
        } catch {
            errorText = "录音没能开始：\((error as NSError).localizedDescription)"
        }
        // 说到最长就自动停，别让服务端拒收。
        let active = recorder
        let limit = Double(maxSeconds)
        Task {
            while active.isRecording {
                try? await Task.sleep(nanoseconds: 200_000_000)
                if active.isRecording, active.seconds >= limit {
                    if let url = active.stop() { await send(url) }
                }
            }
        }
    }

    private func send(_ url: URL) async {
        isSending = true
        errorText = nil
        defer { isSending = false }
        do {
            let data = try Data(contentsOf: url)
            try? FileManager.default.removeItem(at: url)
            let created = try await APIClient.shared.announce(
                wav: data,
                devices: Array(selected),
                volume: Int(volume),
                chime: chime
            )
            job = created
            poll(jobID: created.id)
        } catch {
            errorText = message(of: error)
        }
    }

    private func poll(jobID: String) {
        pollTask?.cancel()
        pollTask = Task {
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 1_200_000_000)
                guard !Task.isCancelled else { return }
                guard let state = try? await APIClient.shared.announceState(id: jobID) else { continue }
                job = state
                if state.done { return }
            }
        }
    }

    private func stopJob(_ job: AnnounceJob) async {
        do {
            self.job = try await APIClient.shared.announceStop(id: job.id)
        } catch {
            errorText = message(of: error)
        }
    }

    private func message(of error: Error) -> String {
        (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
    }
}
