import SwiftUI

// MARK: - 模型（`GET /api/ai-mode`，只有管理员能看）

struct AIProvider: Decodable {
    let kind: String?
    let url: String?
    let model: String?
    /// 密钥是否已经存着；密钥本身服务端不会回。
    let hasKey: Bool?
}

struct AIVoice: Decodable {
    let kind: String?
    let url: String?
    let model: String?
    let hasKey: Bool?
    let voice: String?
    let style: String?
}

struct AIDevicePrefs: Decodable {
    let id: String
    let continuous: Bool?
}

struct AIConfig: Decodable {
    let enabled: Bool?
    let phrase: String?
    let triggers: [String]?
    let identity: String?
    let prompt: String?
    let waitCue: Bool?
    let musicSkill: Bool?
    let chat: AIProvider?
    let speech: AIVoice?
    let fallback: String?
    let devices: [AIDevicePrefs]?
}

struct AIEvent: Decodable, Identifiable {
    let at: Int64?
    let device: String?
    let stage: String?
    let note: String?

    var id: String { [String(at ?? 0), device ?? "", stage ?? "", note ?? ""].joined(separator: "|") }
}

struct AIState: Decodable {
    let config: AIConfig?
    let streamReady: Bool?
    let events: [AIEvent]?
    let active: [String]?
}

/// AI 模式：让音箱能回答问题、帮你选歌。
///
/// 现在是只读的：开关、唤醒词、模型、音箱、最近的事件都能看到；
/// 改配置还在网页端改（要连密钥一起存，原生端先不碰）。
struct AIModeView: View {

    @Environment(\.dismiss) private var dismiss

    @State private var state: AIState?
    @State private var errorText: String?
    @State private var showEdit = false

    var body: some View {
        NavigationStack {
            List {
                if let errorText {
                    Section {
                        Text(errorText)
                            .font(.system(size: 13))
                            .foregroundStyle(TF.bad)
                    }
                }

                if let config = state?.config {
                    Section("状态") {
                        LabeledContent("AI 模式", value: config.enabled == true ? "已开启" : "没开")
                        LabeledContent("取流", value: state?.streamReady == true ? "就绪" : "没就绪")
                        if let active = state?.active, !active.isEmpty {
                            LabeledContent("正在问答", value: active.joined(separator: "、"))
                        }
                    }

                    Section("怎么说") {
                        LabeledContent("唤醒词", value: config.phrase ?? "—")
                        if let triggers = config.triggers, !triggers.isEmpty {
                            LabeledContent("触发词", value: triggers.joined(separator: "、"))
                        }
                        LabeledContent("会选歌", value: config.musicSkill == true ? "会" : "不会")
                        LabeledContent("等待提示音", value: config.waitCue == true ? "有" : "没有")
                    }

                    Section("模型") {
                        if let chat = config.chat {
                            LabeledContent("类型", value: chat.kind ?? "—")
                            LabeledContent("地址", value: chat.url ?? "—")
                            LabeledContent("模型", value: chat.model ?? "—")
                            LabeledContent("密钥", value: chat.hasKey == true ? "已存" : "没存")
                        }
                        if let speech = config.speech {
                            LabeledContent("语音", value: [speech.kind, speech.voice].compactMap { $0 }.joined(separator: " · "))
                        }
                    }

                    if let devices = config.devices, !devices.isEmpty {
                        Section("音箱") {
                            ForEach(devices, id: \.id) { device in
                                HStack {
                                    Text(device.id)
                                        .lineLimit(1)
                                    Spacer()
                                    Text(device.continuous == true ? "连续对话" : "单次")
                                        .foregroundStyle(TF.ink3)
                                }
                            }
                        }
                    }
                }

                if let events = state?.events, !events.isEmpty {
                    Section("最近") {
                        ForEach(events.reversed()) { event in
                            VStack(alignment: .leading, spacing: 3) {
                                Text([event.stage, event.note].compactMap { $0 }.joined(separator: " · "))
                                    .font(.system(size: 14))
                                    .foregroundStyle(TF.ink)
                                if let device = event.device, !device.isEmpty {
                                    Text(device)
                                        .font(.system(size: 12))
                                        .foregroundStyle(TF.ink3)
                                }
                            }
                        }
                    }
                }
            }
            .navigationTitle("AI 模式")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button("完成") { dismiss() }
                }
                ToolbarItem(placement: .navigationBarLeading) {
                    if let config = state?.config {
                        Button("编辑") { showEdit = true }
                            .sheet(isPresented: $showEdit) {
                                AIModeEditView(config: config) { saved in
                                    state = saved
                                    errorText = nil
                                }
                            }
                    }
                }
            }
            .task { await load() }
            .refreshable { await load() }
        }
        .preferredColorScheme(.dark)
    }

    private func load() async {
        do {
            state = try await APIClient.shared.aiState()
            errorText = nil
        } catch {
            errorText = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
        }
    }
}
