import SwiftUI

// MARK: - 批量选歌

/// 一轮批量选择的账本：按点选顺序记账，一次最多 2,000 首（跟安卓一致）。
@MainActor
final class TrackBatch: ObservableObject {

    static let limit = 2_000

    /// 点选顺序里的歌，加入歌单时按这个顺序写。
    @Published private(set) var picked: [Song] = []
    @Published private(set) var ids: Set<Int64> = []
    /// 是否超限（超了就拒绝再加，提示先加一批）。
    @Published private(set) var full = false

    var count: Int { picked.count }

    func contains(_ song: Song) -> Bool { ids.contains(song.id) }

    /// 加一首；满了返回 false。
    @discardableResult
    func toggle(_ song: Song) -> Bool {
        if ids.contains(song.id) {
            ids.remove(song.id)
            picked.removeAll { $0.id == song.id }
            full = false
            return true
        }
        guard picked.count < Self.limit else {
            full = true
            return false
        }
        ids.insert(song.id)
        picked.append(song)
        return true
    }

    /// 全选 / 全不选当前列表；全选放不下时返回 false 提示。
    @discardableResult
    func toggleAll(_ songs: [Song]) -> Bool {
        if picked.count == min(songs.count, picked.count) && !songs.isEmpty && songs.allSatisfy({ contains($0) }) {
            clear()
            return true
        }
        let room = Self.limit - picked.count
        guard songs.count <= room else {
            full = true
            return false
        }
        for song in songs where !contains(song) {
            ids.insert(song.id)
            picked.append(song)
        }
        return true
    }

    /// 当前列表是不是已经全选上了。
    func allPicked(_ songs: [Song]) -> Bool {
        !songs.isEmpty && songs.allSatisfy { contains($0) }
    }

    func clear() {
        picked = []
        ids = []
        full = false
    }
}

// MARK: - 选择中的一行

/// SongRow 左边那个圈：没选是空圈，选上是实心勾。
struct BatchCheckCircle: View {

    let on: Bool

    var body: some View {
        ZStack {
            Circle()
                .strokeBorder(on ? TF.stone : TF.ink.opacity(0.4), lineWidth: 1.5)
                .frame(width: 22, height: 22)
            if on {
                Circle()
                    .fill(TF.stone)
                    .frame(width: 22, height: 22)
                Image(systemName: "checkmark")
                    .font(.system(size: 11, weight: .bold))
                    .foregroundStyle(TF.bg)
            }
        }
    }
}

// MARK: - 底部批量操作条

/// 选择模式时浮在底部的操作条：全选 / 已选几首 / 加入歌单 / 取消。
struct BatchBar: View {

    @ObservedObject var batch: TrackBatch
    /// 当前页能全选的歌。
    var page: [Song]
    var onCancel: () -> Void
    var onAdd: () -> Void

    var body: some View {
        HStack(spacing: 10) {
            Button {
                _ = batch.toggleAll(page)
            } label: {
                Text(batch.allPicked(page) ? "全不选" : "全选")
                    .font(.system(size: 14))
                    .foregroundStyle(TF.ink2)
                    .padding(.horizontal, 14)
                    .frame(height: 40)
            }
            .buttonStyle(.plain)
            .disabled(page.isEmpty)

            Spacer(minLength: 8)

            Text("已选 \(batch.count) 首")
                .font(.system(size: 13))
                .foregroundStyle(TF.ink3)

            Button {
                onAdd()
            } label: {
                Text("加入歌单")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(TF.stone)
                    .padding(.horizontal, 16)
                    .frame(height: 40)
                    .background(Capsule().fill(TF.stone.opacity(0.16)))
            }
            .buttonStyle(.plain)
            .disabled(batch.count == 0)

            Button {
                onCancel()
            } label: {
                Text("取消")
                    .font(.system(size: 14))
                    .foregroundStyle(TF.ink2)
                    .padding(.horizontal, 14)
                    .frame(height: 40)
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
        .tfGlass(corner: 28, stroke: 0.16)
    }
}

// MARK: - 批量加入歌单

/// 把选中的一队歌顺序写进一个歌单，带进度；跟安卓的 `BatchAddSheet` 一个意思。
struct BatchAddSheet: View {

    let songs: [Song]
    var onDone: () -> Void

    @Environment(\.dismiss) private var dismiss

    @State private var lists: [PlaylistInfo] = []
    @State private var errorText: String?
    @State private var writing: String?
    @State private var done = 0
    @State private var failed = 0

    var body: some View {
        NavigationStack {
            Group {
                if writing != nil {
                    VStack(spacing: 14) {
                        ProgressView()
                            .tint(TF.ink)
                        Text("正在加入 \(done)/\(songs.count) 首")
                            .font(.system(size: 15))
                            .foregroundStyle(TF.ink)
                        if failed > 0 {
                            Text("有 \(failed) 首没加进去")
                                .font(.system(size: 13))
                                .foregroundStyle(TF.bad)
                        }
                        Button("收起") { onDone(); dismiss() }
                            .font(.system(size: 14))
                            .foregroundStyle(TF.ink2)
                    }
                } else {
                    list
                }
            }
            .navigationTitle("把 \(songs.count) 首歌加入")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button(writing == nil ? "取消" : "关闭") {
                        onDone()
                        dismiss()
                    }
                }
            }
            .task { await load() }
        }
        .tfScheme()
    }

    private var list: some View {
        List {
            if let errorText {
                Text(errorText)
                    .font(.system(size: 13))
                    .foregroundStyle(TF.bad)
            }
            ForEach(lists) { row in
                Button {
                    Task { await add(to: row) }
                } label: {
                    HStack(spacing: 10) {
                        CoverImage(id: row.coverId, size: .small, corner: 8)
                            .frame(width: 40, height: 40)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(row.name)
                                .font(.system(size: 15, weight: .medium))
                                .foregroundStyle(TF.ink)
                                .lineLimit(1)
                            Text("\(row.trackCount) 首")
                                .font(.system(size: 12))
                                .foregroundStyle(TF.ink3)
                        }
                        Spacer(minLength: 0)
                    }
                }
                .buttonStyle(.plain)
            }
        }
        .listStyle(.plain)
    }

    private func load() async {
        do {
            let response = try await APIClient.shared.playlistsWeb()
            // 同步来的和榜单存下来的歌单只能看，不能往里加。
            lists = response.playlists.filter { $0.readOnly != true && $0.kind == nil }
            errorText = nil
        } catch {
            errorText = "歌单没取到：\(error.localizedDescription)"
        }
    }

    private func add(to row: PlaylistInfo) async {
        writing = row.id
        done = 0
        failed = 0
        for song in songs {
            do {
                _ = try await APIClient.shared.addToList(
                    id: row.id,
                    trackId: song.id,
                    online: nil,
                    title: song.title,
                    artist: song.artist
                )
            } catch {
                failed += 1
            }
            done += 1
        }
        writing = nil
        errorText = failed > 0 ? "写完了，有 \(failed) 首没加进去。" : nil
    }
}
