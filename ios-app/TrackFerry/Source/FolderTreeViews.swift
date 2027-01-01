import SwiftUI

// MARK: - 批次 9 文件夹树（服务端 GET /api/client/folders/tree 与 /api/client/folders/{id}）

/// 服务端文件夹树的一个节点（internal/library.FolderNode）。
struct FolderNodeItem: Decodable, Identifiable, Hashable {
    let id: String
    let parentId: String?
    let name: String
    let sourceName: String?
    let relPath: String?
    let cover: String?
    let previewCovers: [String]?
    let directTracks: Int
    let totalTracks: Int
    let childCount: Int
    let addedMs: Int64?

    enum CodingKeys: String, CodingKey {
        case id, parentId = "parent_id", name, sourceName = "source_name", relPath = "rel_path"
        case cover, previewCovers = "preview_covers", directTracks = "direct_tracks"
        case totalTracks = "total_tracks", childCount = "child_count", addedMs = "added_ms"
    }
}

/// 文件夹树响应。
struct FolderTreeResponse: Decodable {
    let available: Bool
    let rootId: String?
    let nodes: [FolderNodeItem]
    let missingSources: [String]?

    enum CodingKeys: String, CodingKey {
        case available, rootId = "root_id", nodes, missingSources = "missing_sources"
    }
}

/// 面包屑。
struct FolderCrumb: Decodable, Hashable {
    let id: String?
    let name: String?
}

/// 文件夹详情响应。
struct FolderDetailResponse: Decodable {
    let folder: FolderNodeItem
    let breadcrumbs: [FolderCrumb]?
    let children: [FolderNodeItem]?
    let tracks: [Song]?
}

extension APIClient {
    func folderTree() async throws -> FolderTreeResponse {
        try await webGet("folders/tree")
    }

    func folderDetail(id: String) async throws -> FolderDetailResponse {
        let path = id.isEmpty ? "folders/root" : "folders/\(encodePathComponent(id))"
        return try await webGet(path)
    }
}

// MARK: - 树页

struct FoldersView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var tree: FolderTreeResponse?
    @State private var errorText: String?
    @State private var isLoading = false

    var body: some View {
        NavigationStack {
            Group {
                if let tree {
                    if !tree.available {
                        empty("文件夹视图未开启或音乐文件夹还没扫描完。")
                    } else if tree.nodes.isEmpty {
                        empty("还没有可浏览的文件夹。")
                    } else {
                        treeList
                    }
                } else if isLoading {
                    ProgressView("正在读取文件夹…")
                        .tint(TF.ink)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else if let errorText {
                    VStack(spacing: 12) {
                        Text(errorText)
                            .font(.system(size: 13))
                            .foregroundStyle(TF.bad)
                        Button("重试") { Task { await load() } }
                            .buttonStyle(.plain)
                            .font(.system(size: 14, weight: .medium))
                            .foregroundStyle(TF.stone)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
            .navigationTitle("文件夹")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    Button("完成") { dismiss() }
                }
            }
        }
        .task { await load() }
    }

    /// 根层级：parent 为空的节点平铺；子层用详情页看（树接口只给一层轻量节点，前端按 parent_id 分层）。
    private var treeList: some View {
        ScrollView {
            VStack(spacing: 8) {
                if let missing = tree?.missingSources, !missing.isEmpty {
                    Text("缺源：\(missing.joined(separator: "、"))")
                        .font(.system(size: 12))
                        .foregroundStyle(TF.bad)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.bottom, 4)
                }
                ForEach(roots) { node in
                    NavigationLink(value: node) {
                        FolderNodeRow(node: node)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
        }
        .navigationDestination(for: FolderNodeItem.self) { node in
            FolderDetailView(node: node)
        }
    }

    private var roots: [FolderNodeItem] {
        guard let tree else { return [] }
        let allIDs = Set(tree.nodes.map(\.id))
        return tree.nodes.filter { node in
            guard let parent = node.parentId, !parent.isEmpty else { return true }
            return !allIDs.contains(parent)
        }
    }

    private func empty(_ text: String) -> some View {
        VStack(spacing: 10) {
            Image(systemName: "folder")
                .font(.system(size: 30))
                .foregroundStyle(TF.ink3)
            Text(text)
                .font(.system(size: 13))
                .foregroundStyle(TF.ink3)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func load() async {
        isLoading = true
        errorText = nil
        do {
            tree = try await APIClient.shared.folderTree()
        } catch {
            errorText = ((error as? LocalizedError)?.errorDescription ?? error.localizedDescription)
        }
        isLoading = false
    }
}

/// 一行文件夹：预览封面拼图 + 名字 + 歌数。
struct FolderNodeRow: View {
    let node: FolderNodeItem

    var body: some View {
        HStack(spacing: 12) {
            FolderPreviewCovers(covers: node.previewCovers ?? [], cover: node.cover)
                .frame(width: 44, height: 44)

            VStack(alignment: .leading, spacing: 2) {
                Text(node.name)
                    .font(.system(size: 15, weight: .medium))
                    .foregroundStyle(TF.ink)
                    .lineLimit(1)
                HStack(spacing: 6) {
                    if let src = node.sourceName, !src.isEmpty {
                        Text(src)
                            .foregroundStyle(TF.ink3)
                    }
                    if node.childCount > 0 {
                        Text("\(tfCount(node.childCount)) 个子目录")
                            .foregroundStyle(TF.ink3)
                    }
                    Text("\(tfCount(node.totalTracks)) 首")
                        .foregroundStyle(TF.ink3)
                }
                .font(.system(size: 12))
                .lineLimit(1)
            }

            Spacer(minLength: 8)
            Image(systemName: "chevron.right")
                .font(.system(size: 12))
                .foregroundStyle(TF.ink3)
        }
        .padding(12)
        .background(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(.ultraThinMaterial.opacity(0.35))
        )
        .contentShape(Rectangle())
    }
}

/// 文件夹预览封面：1 张居中，2-4 张田字，没有就文件夹图标。
struct FolderPreviewCovers: View {
    let covers: [String]
    let cover: String?

    var body: some View {
        Group {
            if covers.count > 1 {
                LazyVGrid(columns: [GridItem(.flexible(), spacing: 1), GridItem(.flexible(), spacing: 1)], spacing: 1) {
                    ForEach(covers.prefix(4), id: \.self) { c in
                        CoverImage(id: c, size: .small, corner: 2, find: nil)
                    }
                }
            } else if let first = covers.first ?? cover {
                CoverImage(id: first, size: .small, corner: 8, find: nil)
            } else {
                Image(systemName: "folder.fill")
                    .font(.system(size: 18))
                    .foregroundStyle(TF.ink3)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .fill(.ultraThinMaterial.opacity(0.3))
                    )
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
    }
}

// MARK: - 文件夹详情

struct FolderDetailView: View {
    let node: FolderNodeItem

    @ObservedObject private var player = AudioPlayerManager.shared
    @State private var detail: FolderDetailResponse?
    @State private var errorText: String?
    @State private var isLoading = false

    var body: some View {
        Group {
            if let detail {
                List {
                    if let crumbs = detail.breadcrumbs, crumbs.count > 1 {
                        Section {
                            ScrollView(.horizontal, showsIndicators: false) {
                                HStack(spacing: 6) {
                                    ForEach(Array(crumbs.enumerated()), id: \.offset) { _, crumb in
                                        Text(crumb.name ?? "")
                                            .font(.system(size: 12))
                                            .foregroundStyle(TF.ink3)
                                        if crumb.id != crumbs.last?.id {
                                            Image(systemName: "chevron.right")
                                                .font(.system(size: 9))
                                                .foregroundStyle(TF.ink3)
                                        }
                                    }
                                }
                            }
                            .listRowInsets(EdgeInsets(top: 6, leading: 16, bottom: 6, trailing: 16))
                            .listRowBackground(Color.clear)
                        }
                    }

                    if let children = detail.children, !children.isEmpty {
                        Section("子目录") {
                            ForEach(children) { child in
                                NavigationLink(value: child) {
                                    FolderNodeRow(node: child)
                                }
                                .buttonStyle(.plain)
                                .listRowInsets(EdgeInsets(top: 4, leading: 8, bottom: 4, trailing: 8))
                                .listRowBackground(Color.clear)
                            }
                        }
                    }

                    if let tracks = detail.tracks {
                        Section("歌曲 · \(tfCount(tracks.count))") {
                            ForEach(Array(tracks.enumerated()), id: \.element.id) { idx, song in
                                SongRow(
                                    song: song,
                                    isCurrent: player.current?.id == song.id,
                                    number: nil,
                                    showAlbum: true,
                                    tech: nil
                                ) {
                                    player.play(song, queue: tracks)
                                }
                                .listRowInsets(EdgeInsets(top: 4, leading: 8, bottom: 4, trailing: 8))
                                .listRowBackground(Color.clear)
                            }
                        }
                    }
                }
                .listStyle(.insetGrouped)
                .scrollContentBackground(.hidden)
            } else if isLoading {
                ProgressView("正在读取文件夹…")
                    .tint(TF.ink)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if let errorText {
                VStack {
                    Text(errorText)
                        .font(.system(size: 13))
                        .foregroundStyle(TF.bad)
                    Button("重试") { Task { await load() } }
                        .font(.system(size: 14, weight: .medium))
                        .foregroundStyle(TF.stone)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .navigationTitle(node.name)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if let tracks = detail?.tracks, !tracks.isEmpty {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button {
                        player.play(tracks)
                    } label: {
                        Image(systemName: "play.circle.fill")
                            .font(.system(size: 20))
                    }
                }
            }
        }
        .navigationDestination(for: FolderNodeItem.self) { child in
            FolderDetailView(node: child)
        }
        .task { await load() }
    }

    private func load() async {
        isLoading = true
        errorText = nil
        do {
            detail = try await APIClient.shared.folderDetail(id: node.id)
        } catch {
            errorText = ((error as? LocalizedError)?.errorDescription ?? error.localizedDescription)
        }
        isLoading = false
    }
}
