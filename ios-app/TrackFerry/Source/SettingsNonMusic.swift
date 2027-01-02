import SwiftUI

// MARK: - 模型

/// `GET /api/intent/non-music`：哪些词不当成点歌，直接放行给小爱。
struct NonMusicWords: Decodable {
    let builtin: [String]
    let custom: [String]
    let max: Int
}

private func tfNonMusicMessage(of error: Error) -> String {
    (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
}

/// 一次能加好几个词：逗号、顿号、分号、换行都算分隔。
private func tfSplitWords(_ raw: String) -> [String] {
    raw.components(separatedBy: CharacterSet(charactersIn: ",\n，、;；"))
        .map { $0.trimmingCharacters(in: .whitespaces) }
        .filter { !$0.isEmpty }
}

// MARK: - 非音乐放行

/// 「非音乐放行」：命中这些词就不接管点歌，直接让小爱自己处理。
struct NonMusicWordsView: View {

    @State private var data: NonMusicWords?
    @State private var draft = ""
    @State private var tryText = ""
    @State private var reading: IntentReading?
    @State private var busy = false
    @State private var errorText: String?
    @State private var okTip: String?
    @State private var showBuiltin = false

    private let suggestions = ["米小圈", "小猪佩奇", "凯叔", "汪汪队", "宝宝巴士", "喜马拉雅"]

    var body: some View {
        TFSubPage(title: "非音乐放行") {
            List {
                if let errorText {
                    Text(errorText)
                        .font(.system(size: 13))
                        .foregroundStyle(TF.bad)
                }

                Section {
                    if let data {
                        if data.custom.isEmpty {
                            Text("只放行内置的词。")
                                .foregroundStyle(TF.ink3)
                        }
                        ForEach(data.custom, id: \.self) { word in
                            HStack {
                                Text(word)
                                    .font(.system(size: 15))
                                    .foregroundStyle(TF.ink)
                                Spacer(minLength: 8)
                                Button {
                                    Task { await remove(word) }
                                } label: {
                                    Image(systemName: "minus.circle")
                                        .foregroundStyle(TF.bad)
                                }
                                .buttonStyle(.plain)
                                .disabled(busy)
                            }
                        }
                    } else {
                        HStack { ProgressView().tint(TF.ink); Text("正在读取…").foregroundStyle(TF.ink3) }
                    }
                } header: {
                    Text("自己加的放行词")
                } footer: {
                    if let data {
                        Text("最多 \(data.max) 个，每个不超过 32 个字。加了立刻生效。")
                    }
                }

                Section("添加") {
                    TextField("多个词用逗号或换行分开", text: $draft)
                    Button {
                        Task { await add(draft) }
                    } label: {
                        Text("添加")
                    }
                    .disabled(busy || draft.trimmingCharacters(in: .whitespaces).isEmpty)

                    ForEach(suggestions, id: \.self) { word in
                        Button {
                            Task { await add(word) }
                        } label: {
                            HStack {
                                Text(word)
                                    .font(.system(size: 14))
                                    .foregroundStyle(TF.ink2)
                                Spacer(minLength: 0)
                                Image(systemName: "plus")
                                    .font(.system(size: 12))
                                    .foregroundStyle(TF.ink3)
                            }
                        }
                        .buttonStyle(.plain)
                        .disabled(busy)
                    }
                }

                Section("试一句") {
                    TextField("比如：讲个米小圈的故事", text: $tryText)
                    Button {
                        Task { await tryIt() }
                    } label: {
                        Text("试试会被怎么理解")
                    }
                    .disabled(busy || tryText.trimmingCharacters(in: .whitespaces).isEmpty)

                    if let reading {
                        Text(readingText(reading))
                            .font(.system(size: 13))
                            .foregroundStyle(reading.why == "not_music" ? TF.ok : TF.ink2)
                    }
                }

                Section {
                    Button {
                        showBuiltin.toggle()
                    } label: {
                        Text(showBuiltin ? "收起内置的词" : "看内置的词")
                    }
                    if showBuiltin, let data {
                        Text(data.builtin.joined(separator: "、"))
                            .font(.system(size: 13))
                            .foregroundStyle(TF.ink3)
                    }
                }
            }
            .tfScheme()
            .task { await load() }
            .overlay(alignment: .top) {
                if let okTip {
                    Text(okTip)
                        .font(.system(size: 13))
                        .foregroundStyle(TF.ink)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 8)
                        .background(TF.ink.opacity(0.12), in: Capsule())
                        .padding(.top, 8)
                }
            }
        }
    }

    private func say(_ text: String) {
        okTip = text
        Task {
            try? await Task.sleep(nanoseconds: 1_800_000_000)
            if okTip == text { okTip = nil }
        }
    }

    private func readingText(_ reading: IntentReading) -> String {
        var text: String
        switch reading.why {
        case "not_music": text = "不当成点歌，放行给小爱。"
        case "song": text = "点歌" + (reading.title.map { "《\($0)》" } ?? "")
        case "artist": text = "听歌手" + (reading.artist.map { "：\($0)" } ?? "")
        case "version": text = "换个版本"
        case "list": text = "连播" + (reading.title.map { "：\($0)" } ?? "")
        case "favorite": text = "收藏"
        case "control": text = "播放控制" + (reading.control.map { "：\($0)" } ?? "")
        case "random": text = "随便放点"
        case "no_verb": text = "没听出要干什么"
        case "empty": text = "这句话是空的"
        default: text = reading.why
        }
        if reading.why != "not_music", let artist = reading.artist, !artist.isEmpty {
            text += "（\(artist)）"
        }
        return text
    }

    // MARK: 动作

    private func load() async {
        do {
            data = try await APIClient.shared.nonMusicWords()
            errorText = nil
        } catch {
            errorText = tfNonMusicMessage(of: error)
        }
    }

    private func add(_ raw: String) async {
        guard let data else { return }
        let incoming = tfSplitWords(raw)
        guard !incoming.isEmpty else { return }
        let builtin = Set(data.builtin.map { $0.lowercased() })
        var merged = data.custom
        var added = 0
        var skipped = 0
        for word in incoming {
            guard word.count <= 32 else { skipped += 1; continue }
            let key = word.lowercased()
            if builtin.contains(key) { skipped += 1; continue }
            if merged.contains(where: { $0.lowercased() == key }) { continue }
            merged.append(word)
            added += 1
        }
        guard added > 0 else {
            say(skipped > 0 ? "这些词已经在放行列表里了" : "已在放行列表中")
            return
        }
        busy = true
        errorText = nil
        defer { busy = false }
        do {
            let saved = try await APIClient.shared.saveNonMusicWords(merged)
            self.data = saved
            draft = ""
            say("已加入 \(added) 个放行词")
        } catch {
            errorText = tfNonMusicMessage(of: error)
        }
    }

    private func remove(_ word: String) async {
        guard let data else { return }
        busy = true
        errorText = nil
        defer { busy = false }
        do {
            self.data = try await APIClient.shared.saveNonMusicWords(data.custom.filter { $0 != word })
            say("已移出「\(word)」")
        } catch {
            errorText = tfNonMusicMessage(of: error)
        }
    }

    private func tryIt() async {
        let text = tryText.trimmingCharacters(in: .whitespaces)
        guard !text.isEmpty else { return }
        busy = true
        errorText = nil
        defer { busy = false }
        do {
            reading = try await APIClient.shared.intentExplain(text)
        } catch {
            reading = nil
            errorText = tfNonMusicMessage(of: error)
        }
    }
}
