import SwiftUI

// MARK: - 离线缓存页（批次 4）

/// 下载队列 + 已离线的歌 + 缓存明细与清理。
struct OfflineView: View {

    @ObservedObject private var offline = OfflineManager.shared

    @State private var confirmClear = false

    var body: some View {
        TFSubPage(title: "离线缓存") {
            List {
                // 5.3 超上限提示。
                if offline.limitNotice {
                    Section {
                        Text("离线缓存超过了「播放偏好」里设置的上限，新的下载先停了。去清掉一些或调高上限。")
                            .font(.system(size: 13))
                            .foregroundStyle(TF.bad)
                    }
                }

                // 汇总（4.4 缓存明细）。
                Section {
                    LabeledContent("已离线", value: "\(offline.doneCount) 首")
                    LabeledContent("占用空间", value: String(format: "%.1f MB", Double(offline.totalBytes) / 1_048_576))
                }

                // 下载队列（4.1）。
                let queue = offline.tracks.filter { $0.state == "downloading" }
                if !queue.isEmpty {
                    Section("下载队列") {
                        ForEach(queue) { track in
                            HStack(spacing: 12) {
                                CoverImage(id: track.cover, size: .small, corner: 8)
                                    .frame(width: 40, height: 40)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(track.title)
                                        .font(.system(size: 14, weight: .medium))
                                        .foregroundStyle(TF.ink)
                                        .lineLimit(1)
                                    Text(track.artist)
                                        .font(.system(size: 12))
                                        .foregroundStyle(TF.ink3)
                                        .lineLimit(1)
                                    // 瞬时进度条。
                                    GeometryReader { g in
                                        ZStack(alignment: .leading) {
                                            Capsule().fill(TF.ink.opacity(0.12)).frame(height: 3)
                                            Capsule()
                                                .fill(TF.stone)
                                                .frame(width: (offline.progress[track.ref] ?? 0) * g.size.width, height: 3)
                                        }
                                    }
                                    .frame(height: 3)
                                    .padding(.top, 2)
                                }
                                Spacer(minLength: 0)
                                Button("取消") {
                                    offline.cancel(track.ref)
                                }
                                .font(.system(size: 13))
                            }
                            .padding(.vertical, 2)
                        }
                    }
                }

                // 已离线的歌（4.3）。
                let done = offline.tracks.filter { $0.state == "done" }
                if done.isEmpty && queue.isEmpty {
                    Section {
                        Text("还没有离线的歌。在歌曲的「…」菜单里点「下载这首歌」。")
                            .font(.system(size: 13))
                            .foregroundStyle(TF.ink3)
                    }
                } else if !done.isEmpty {
                    Section("已离线") {
                        ForEach(done) { track in
                            HStack(spacing: 12) {
                                CoverImage(id: track.cover, size: .small, corner: 8)
                                    .frame(width: 40, height: 40)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(track.title)
                                        .font(.system(size: 14, weight: .medium))
                                        .foregroundStyle(TF.ink)
                                        .lineLimit(1)
                                    Text("\(track.artist) · \(String(format: "%.1f MB", Double(track.sizeBytes) / 1_048_576))")
                                        .font(.system(size: 12))
                                        .foregroundStyle(TF.ink3)
                                        .lineLimit(1)
                                }
                                Spacer(minLength: 0)
                                Button {
                                    offline.delete(track.ref)
                                } label: {
                                    Image(systemName: "trash")
                                        .font(.system(size: 14))
                                        .foregroundStyle(TF.bad)
                                }
                                .buttonStyle(.plain)
                            }
                            .padding(.vertical, 2)
                        }
                    }
                }

                // 清理（4.4）。
                if offline.doneCount > 0 {
                    Section {
                        Button(role: .destructive) {
                            confirmClear = true
                        } label: {
                            Text("清空全部离线缓存")
                        }
                    }
                }
            }
            .alert("清空全部离线缓存？", isPresented: $confirmClear) {
                Button("清空", role: .destructive) {
                    offline.deleteAll()
                }
                Button("取消", role: .cancel) {}
            } message: {
                Text("会把 \(offline.doneCount) 首离线音频从这台设备上删掉，不影响服务器上的曲库。")
            }
        }
    }
}
