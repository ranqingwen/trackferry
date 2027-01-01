import SwiftUI
import UniformTypeIdentifiers

// MARK: - 导入导出模型（`internal/lists/transfer.go`）

struct ImportPreview: Decodable {
    let detectedFormat: String?
    let playlists: [PreviewPlaylist]?
}

struct PreviewStats: Decodable {
    let total: Int?
    let matchedLibrary: Int?
    let matchedOnline: Int?
    let fallbackName: Int?
    let unmatched: Int?
}

struct PreviewItem: Decodable, Identifiable {
    let index: Int
    let rawTitle: String
    let rawArtist: String?
    let rawAlbum: String?
    let rawPath: String?
    let durationMs: Int64?
    /// `library` / `online` / `fallback` / `unmatched`
    let status: String
    let matchLevel: String?
    let trackId: Int64?
    let matchedTitle: String?
    let matchedArtist: String?
    let matchedAlbum: String?
    let matchedFormat: String?
    let onlineKey: String?
    let alternatives: [MatchAlt]?

    var id: Int { index }

    /// 预检里这一条最后会写成什么。
    var commit: CommitItem? {
        switch status {
        case "library":
            guard let trackId else { return nil }
            return CommitItem(trackId: trackId, onlineKey: nil, title: nil, artist: nil, album: nil, durationMs: nil, skip: nil)
        case "online":
            guard let onlineKey, !onlineKey.isEmpty else { return nil }
            return CommitItem(
                trackId: nil,
                onlineKey: onlineKey,
                title: matchedTitle ?? rawTitle,
                artist: matchedArtist ?? rawArtist,
                album: matchedAlbum ?? rawAlbum,
                durationMs: durationMs,
                skip: nil
            )
        case "fallback":
            return CommitItem(
                trackId: nil,
                onlineKey: nil,
                title: rawTitle,
                artist: rawArtist,
                album: rawAlbum,
                durationMs: durationMs,
                skip: nil
            )
        default:
            return nil
        }
    }
}

struct MatchAlt: Decodable {
    let trackId: Int64
    let title: String
    let artist: String
    let album: String?
    let format: String?
    let durationMs: Int64?
    let path: String?
}

struct PreviewPlaylist: Decodable, Identifiable {
    let name: String
    let isFavorites: Bool?
    let existingId: String?
    let existingCount: Int?
    let existingHash: String?
    let stats: PreviewStats?
    let items: [PreviewItem]?

    var id: String { name + (existingId ?? "") }
}

struct CommitItem: Encodable {
    let trackId: Int64?
    let onlineKey: String?
    let title: String?
    let artist: String?
    let album: String?
    let durationMs: Int64?
    let skip: Bool?
}

struct CommitPlaylist: Encodable {
    let name: String
    let isFavorites: Bool?
    let expectedId: String?
    let expectedHash: String?
    let items: [CommitItem]
}

struct ImportCommitReq: Encodable {
    /// `merge` / `copy` / `replace`
    let conflict: String
    let includeFallback: Bool
    let playlists: [CommitPlaylist]
}

struct CommittedPlaylist: Decodable {
    let id: String?
    let name: String?
    /// `created` / `merged` / `replaced` / `copied` / `favorites`
    let action: String?
    let added: Int?
    let skipped: Int?
    let total: Int?
    let warning: String?
}

struct ImportCommitResult: Decodable {
    let imported: [CommittedPlaylist]?
}

// MARK: - 导入歌单

/// 两步走：先预检（服务端告诉你每条能不能对上），确认后再落库。
struct ImportPlaylistSheet: View {

    @Environment(\.dismiss) private var dismiss

    @State private var content = ""
    @State private var filename: String?
    @State private var showFile = false
    @State private var preview: ImportPreview?
    @State private var conflict = "merge"
    @State private var includeFallback = false
    @State private var busy = false
    @State private var errorText: String?
    @State private var result: [CommittedPlaylist]?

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

                if let result {
                    Section("导入结果") {
                        ForEach(Array(result.enumerated()), id: \.offset) { _, row in
                            VStack(alignment: .leading, spacing: 3) {
                                Text(row.name ?? "歌单")
                                    .font(.system(size: 15, weight: .medium))
                                    .foregroundStyle(TF.ink)
                                Text("新增 \(row.added ?? 0) 首，跳过 \(row.skipped ?? 0) 首，共 \(row.total ?? 0) 首")
                                    .font(.system(size: 12))
                                    .foregroundStyle(TF.ink3)
                                if let warning = row.warning, !warning.isEmpty {
                                    Text(warning)
                                        .font(.system(size: 12))
                                        .foregroundStyle(TF.bad)
                                }
                            }
                        }
                    }
                } else if let preview, let lists = preview.playlists, !lists.isEmpty {
                    Section("预检") {
                        ForEach(lists) { list in
                            VStack(alignment: .leading, spacing: 4) {
                                Text(list.name)
                                    .font(.system(size: 15, weight: .medium))
                                    .foregroundStyle(TF.ink)
                                Text(statsLine(list))
                                    .font(.system(size: 12))
                                    .foregroundStyle(TF.ink3)
                                if let count = list.existingCount {
                                    Text("已经有一张同名的，\(count) 首")
                                        .font(.system(size: 12))
                                        .foregroundStyle(TF.stone)
                                }
                            }
                        }
                    }

                    if lists.contains(where: { $0.existingId?.isEmpty == false }) {
                        Section("同名的怎么办") {
                            Picker("同名处理", selection: $conflict) {
                                Text("合并进去").tag("merge")
                                Text("另存一张副本").tag("copy")
                                Text("覆盖替换").tag("replace")
                            }
                            .pickerStyle(.segmented)
                        }
                    }

                    Section {
                        Toggle("把只能按歌名对上的也导进来", isOn: $includeFallback)
                    }

                    Section {
                        Button {
                            Task { await commit() }
                        } label: {
                            if busy {
                                ProgressView().tint(TF.ink)
                            } else {
                                Text("导入")
                            }
                        }
                        .disabled(busy)
                    }
                } else {
                    Section("内容") {
                        TextEditor(text: $content)
                            .frame(minHeight: 180)
                            .font(.system(size: 14))
                        if let filename {
                            Text("文件：\(filename)")
                                .font(.system(size: 12))
                                .foregroundStyle(TF.ink3)
                        }
                        Button("选文件…") { showFile = true }
                    }

                    Section {
                        Button {
                            Task { await ask() }
                        } label: {
                            if busy {
                                ProgressView().tint(TF.ink)
                            } else {
                                Text("预检")
                            }
                        }
                        .disabled(busy || content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    } footer: {
                        Text("支持 M3U8、TrackFerry 的 JSON、CSV，或者一行一首「歌名 - 歌手」的文本。")
                    }
                }
            }
            .navigationTitle("导入歌单")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button("完成") { dismiss() }
                }
            }
            .fileImporter(
                isPresented: $showFile,
                allowedContentTypes: [.data, .plainText, .item]
            ) { picked in
                guard case .success(let url) = picked else { return }
                let scoped = url.startAccessingSecurityScopedResource()
                defer { if scoped { url.stopAccessingSecurityScopedResource() } }
                if let text = try? String(contentsOf: url, encoding: .utf8) {
                    content = text
                    filename = url.lastPathComponent
                } else {
                    errorText = "这个文件读不出来"
                }
            }
        }
        .preferredColorScheme(.dark)
    }

    private func statsLine(_ list: PreviewPlaylist) -> String {
        guard let stats = list.stats else { return "" }
        var parts = ["共 \(stats.total ?? 0) 条"]
        parts.append("曲库 \(stats.matchedLibrary ?? 0)")
        parts.append("在线 \(stats.matchedOnline ?? 0)")
        if let fallback = stats.fallbackName, fallback > 0 { parts.append("按歌名 \(fallback)") }
        if let unmatched = stats.unmatched, unmatched > 0 { parts.append("对不上 \(unmatched)") }
        return parts.joined(separator: " · ")
    }

    private func ask() async {
        busy = true
        defer { busy = false }
        do {
            preview = try await APIClient.shared.importPreview(content: content, filename: filename)
            errorText = nil
        } catch {
            errorText = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
        }
    }

    private func commit() async {
        guard let lists = preview?.playlists else { return }
        let payloads: [CommitPlaylist] = lists.compactMap { list in
            let items = (list.items ?? []).compactMap { item -> CommitItem? in
                if item.status == "fallback" && !includeFallback { return nil }
                return item.commit
            }
            guard !items.isEmpty else { return nil }
            return CommitPlaylist(
                name: list.name,
                isFavorites: list.isFavorites,
                expectedId: list.existingId,
                expectedHash: list.existingHash,
                items: items
            )
        }
        guard !payloads.isEmpty else {
            errorText = "没有能导进去的歌"
            return
        }
        busy = true
        defer { busy = false }
        do {
            let done = try await APIClient.shared.importCommit(
                ImportCommitReq(conflict: conflict, includeFallback: includeFallback, playlists: payloads)
            )
            result = done.imported ?? []
            errorText = nil
        } catch {
            errorText = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
        }
    }
}

// MARK: - 分享

/// 系统分享面板：导出下来的文件用它发出去。
struct ShareSheet: UIViewControllerRepresentable {

    let items: [Any]

    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: items, applicationActivities: nil)
    }

    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}

/// 导出的文件：拿地址包一层，好让 `.sheet(item:)` 用。
struct ExportedFile: Identifiable {
    let url: URL
    var id: String { url.path }
}
