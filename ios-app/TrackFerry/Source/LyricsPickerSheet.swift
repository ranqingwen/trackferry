import SwiftUI

/// 歌词工具：整体提前 / 延后，以及换一条歌词（内置或在线候选）。
struct LyricsPickerSheet: View {

    let trackID: Int64
    let songTitle: String
    var onChanged: () -> Void

    @Environment(\.dismiss) private var dismiss

    @State private var payload: LyricsPayload?
    @State private var candidates: [LyricCandidate] = []
    @State private var selectedID: String?
    @State private var query = ""
    @State private var loading = false
    @State private var searching = false
    @State private var offsetMs = 0
    @State private var busy = false
    @State private var errorText: String?
    @State private var notice: String?

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    currentCard
                    offsetCard
                    candidatesCard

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
                }
                .padding(.horizontal, 16)
                .padding(.top, 8)
                .padding(.bottom, 40)
            }
            .background(TFBackground())
            .navigationBarTitleDisplayMode(.inline)
            .navigationTitle("歌词")
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button("完成") { dismiss() }
                }
            }
            .task { await load() }
        }
        .preferredColorScheme(.dark)
    }

    // MARK: 当前歌词

    private var currentCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(songTitle)
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(TF.ink)
                .lineLimit(1)
            if loading {
                HStack(spacing: 8) {
                    ProgressView().tint(TF.ink).scaleEffect(0.7)
                    Text("正在读歌词…")
                        .font(.system(size: 13))
                        .foregroundStyle(TF.ink3)
                }
            } else if let payload {
                let empty = payload.lyrics.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                Text(empty ? "这首歌现在没有歌词。" : "当前来源：" + sourceText(payload))
                    .font(.system(size: 13))
                    .foregroundStyle(TF.ink2)
                if !empty {
                    Text(payload.lyrics.split(separator: "\n").prefix(4).joined(separator: "\n"))
                        .font(.system(size: 12))
                        .foregroundStyle(TF.ink3)
                        .lineLimit(4)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .lyricsCard()
    }

    private func sourceText(_ payload: LyricsPayload) -> String {
        switch payload.origin {
        case "online": return "在线 · \(payload.from ?? "未知来源")"
        case "builtin": return "内置"
        default: return "自动"
        }
    }

    // MARK: 偏移

    private var offsetCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("歌词时间偏移")
                .font(.system(size: 13))
                .foregroundStyle(TF.ink3)
            Text(offsetText)
                .font(.system(size: 15, weight: .medium))
                .foregroundStyle(TF.ink)
            HStack(spacing: 8) {
                offsetButton("-1 秒") { offsetMs -= 1000 }
                offsetButton("-0.5 秒") { offsetMs -= 500 }
                offsetButton("归零") { offsetMs = 0 }
                offsetButton("+0.5 秒") { offsetMs += 500 }
                offsetButton("+1 秒") { offsetMs += 1000 }
            }
            Text("歌词比歌声早出现就往负的方向调，晚出现就往正的方向调。最多 ±60 秒。")
                .font(.system(size: 12))
                .foregroundStyle(TF.ink3)
            Button {
                Task { await saveOffset() }
            } label: {
                Text(busy ? "正在保存…" : "保存偏移")
                    .font(.system(size: 15, weight: .medium))
                    .foregroundStyle(TF.ink)
                    .frame(maxWidth: .infinity)
                    .frame(height: 44)
                    .background(TF.ink.opacity(0.10), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            }
            .buttonStyle(.plain)
            .disabled(busy)
        }
        .padding(16)
        .lyricsCard()
    }

    private var offsetText: String {
        if offsetMs == 0 { return "不偏移" }
        let seconds = Double(offsetMs) / 1000
        return String(format: "%.1f 秒（%@）", abs(seconds), offsetMs < 0 ? "提前" : "延后")
    }

    private func offsetButton(_ label: String, action: @escaping () -> Void) -> some View {
        Button {
            offsetMs = max(-60_000, min(60_000, offsetMs))
            action()
            offsetMs = max(-60_000, min(60_000, offsetMs))
        } label: {
            Text(label)
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(TF.ink)
                .frame(maxWidth: .infinity)
                .frame(height: 36)
                .background(TF.ink.opacity(0.08), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        }
        .buttonStyle(.plain)
        .disabled(busy)
    }

    // MARK: 候选

    private var candidatesCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("换一条歌词")
                .font(.system(size: 13))
                .foregroundStyle(TF.ink3)

            HStack(spacing: 8) {
                TextField("换关键词再搜一次", text: $query)
                    .font(.system(size: 15))
                    .foregroundStyle(TF.ink)
                    .submitLabel(.search)
                    .onSubmit { Task { await search() } }
                    .padding(.horizontal, 12)
                    .frame(height: 44)
                    .background(TF.ink.opacity(0.08), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                Button {
                    Task { await search() }
                } label: {
                    Text(searching ? "搜索中…" : "搜索")
                        .font(.system(size: 14, weight: .medium))
                        .foregroundStyle(TF.ink)
                        .padding(.horizontal, 14)
                        .frame(height: 44)
                        .background(TF.ink.opacity(0.12), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                }
                .buttonStyle(.plain)
                .disabled(searching || busy)
            }

            Button {
                Task { await choose(mode: "auto", candidate: nil) }
            } label: {
                Text("恢复自动（内置优先，没有再在线补）")
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(TF.ink2)
                    .frame(maxWidth: .infinity)
                    .frame(height: 40)
                    .background(TF.ink.opacity(0.06), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            }
            .buttonStyle(.plain)
            .disabled(busy)

            if candidates.isEmpty {
                Text(searching ? "正在找候选…" : "没有候选。换个关键词再搜一次。")
                    .font(.system(size: 13))
                    .foregroundStyle(TF.ink3)
            } else {
                VStack(spacing: 0) {
                    ForEach(Array(candidates.enumerated()), id: \.element.id) { index, candidate in
                        candidateRow(candidate)
                        if index < candidates.count - 1 {
                            Divider().overlay(TF.lineSoft)
                        }
                    }
                }
            }
        }
        .padding(16)
        .lyricsCard()
    }

    private func candidateRow(_ candidate: LyricCandidate) -> some View {
        let picked = candidate.selected == true || candidate.id == selectedID
        return Button {
            Task { await choose(mode: candidate.origin == "builtin" ? "builtin" : "online", candidate: candidate) }
        } label: {
            HStack(alignment: .top, spacing: 10) {
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 6) {
                        Text(candidate.sourceLabel.isEmpty ? candidate.source : candidate.sourceLabel)
                            .font(.system(size: 15, weight: picked ? .semibold : .regular))
                            .foregroundStyle(TF.ink)
                        Text(candidate.formatLabel)
                            .font(.system(size: 11))
                            .foregroundStyle(TF.ink3)
                        if candidate.hasTranslation == true {
                            Text("含翻译")
                                .font(.system(size: 11))
                                .foregroundStyle(TF.ink3)
                        }
                    }
                    Text("\(candidate.lineCount) 行" + (candidate.preview.map { " · \($0)" } ?? ""))
                        .font(.system(size: 12))
                        .foregroundStyle(TF.ink3)
                        .lineLimit(2)
                }
                Spacer(minLength: 8)
                Text(picked ? "已选用" : "选用")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(picked ? TF.bg : TF.ink2)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(picked ? TF.stone : TF.ink.opacity(0.10), in: Capsule())
            }
            .padding(.vertical, 10)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(busy)
    }

    // MARK: 动作

    private func load() async {
        loading = true
        errorText = nil
        defer { loading = false }
        if let result = try? await APIClient.shared.lyricsPayload(trackID: trackID) {
            payload = result
            offsetMs = result.offsetMs ?? 0
            selectedID = result.choice
        }
        await search()
    }

    private func search() async {
        searching = true
        errorText = nil
        defer { searching = false }
        do {
            let result = try await APIClient.shared.lyricCandidates(trackID: trackID, query: query)
            candidates = result.candidates
            selectedID = result.selected
        } catch {
            errorText = message(of: error)
        }
    }

    private func choose(mode: String, candidate: LyricCandidate?) async {
        busy = true
        errorText = nil
        notice = nil
        defer { busy = false }
        do {
            let result = try await APIClient.shared.saveLyricChoice(trackID: trackID, mode: mode, candidate: candidate)
            payload = result
            selectedID = result.choice
            notice = mode == "auto" ? "已恢复自动。" : "已换用这条歌词。"
            onChanged()
            await search()
        } catch {
            errorText = message(of: error)
        }
    }

    private func saveOffset() async {
        busy = true
        errorText = nil
        notice = nil
        defer { busy = false }
        do {
            let saved = try await APIClient.shared.setLyricsOffset(trackID: trackID, offsetMs: offsetMs)
            offsetMs = saved
            notice = "偏移已保存。"
            onChanged()
        } catch {
            errorText = message(of: error)
        }
    }

    private func message(of error: Error) -> String {
        (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
    }
}

private extension View {
    func lyricsCard() -> some View {
        background(TF.cardSolid.opacity(0.92), in: RoundedRectangle(cornerRadius: 20, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 20, style: .continuous)
                    .strokeBorder(TF.ink.opacity(0.08), lineWidth: 0.5)
            )
    }
}
