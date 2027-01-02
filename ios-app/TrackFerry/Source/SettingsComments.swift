import SwiftUI

// MARK: - 模型

/// 热评的开关（服务端 commentsPrefs）。
struct CommentsPrefs: Codable, Hashable {
    var on: Bool
    /// 热评里带不带封面图。
    var covers: Bool
}

private func tfCommentsMessage(of error: Error) -> String {
    (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
}

// MARK: - 歌曲热评

/// 歌曲热评：放歌时要不要把网易云的热评带出来。
struct CommentsSettingsView: View {

    @State private var prefs: CommentsPrefs?
    @State private var busy = false
    @State private var errorText: String?

    var body: some View {
        TFSubPage(title: "歌曲热评") {
            List {
                if let errorText {
                    Text(errorText)
                        .font(.system(size: 13))
                        .foregroundStyle(TF.bad)
                }
                if let prefs {
                    Section {
                        Toggle("显示热评", isOn: Binding(
                            get: { prefs.on },
                            set: { value in Task { await save(CommentsPrefs(on: value, covers: prefs.covers)) } }
                        ))
                        .tint(TF.teal)
                        .disabled(busy)
                    } footer: {
                        Text("打开后，「此刻」页会把这首歌的热评带出来。")
                    }

                    if prefs.on {
                        Section {
                            Toggle("热评带封面", isOn: Binding(
                                get: { prefs.covers },
                                set: { value in Task { await save(CommentsPrefs(on: prefs.on, covers: value)) } }
                            ))
                            .tint(TF.teal)
                            .disabled(busy)
                        } footer: {
                            Text("关掉只留文字，省流量。")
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
            prefs = try await APIClient.shared.commentsSettings()
        } catch {
            errorText = tfCommentsMessage(of: error)
        }
    }

    private func save(_ next: CommentsPrefs) async {
        busy = true
        errorText = nil
        defer { busy = false }
        do {
            prefs = try await APIClient.shared.saveCommentsSettings(next)
        } catch {
            errorText = tfCommentsMessage(of: error)
        }
    }
}
