import SwiftUI

/// 线上音源一行：封面 + 歌名（带译名）+ 歌手·专辑 + 时长 + 状态。
struct OnlineCandidateRow: View {

    let candidate: OnlineCandidate
    let isCurrent: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 12) {
                CoverImage(id: candidate.cover, size: .small, corner: 8)
                    .frame(width: 44, height: 44)

                VStack(alignment: .leading, spacing: 2) {
                    Text(candidate.title)
                        .font(.system(size: 15, weight: .medium))
                        .foregroundStyle(isCurrent ? TF.stone : TF.ink)
                        .lineLimit(1)
                    Text(subtitle)
                        .font(.system(size: 12))
                        .foregroundStyle(TF.ink3)
                        .lineLimit(1)
                }

                Spacer(minLength: 8)

                if isCurrent {
                    Image(systemName: "waveform")
                        .foregroundStyle(TF.stone)
                        .font(.system(size: 13))
                } else if let note = candidate.unavailableNote {
                    Text(note)
                        .font(.system(size: 11))
                        .foregroundStyle(TF.ink3)
                        .lineLimit(1)
                } else if let ms = candidate.durationMs, ms > 0 {
                    Text(tfClock(Double(ms) / 1000))
                        .font(.system(size: 12))
                        .foregroundStyle(TF.ink3)
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 8)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(candidate.key == nil)
        // 8.4 结果内歌曲操作：插播 / 收藏 / 下载。
        .contextMenu {
            Button {
                action()
                player.play(online: candidate)
            } label: {
                Label("插播", systemImage: "line.3.horizontal.push.pin")
            }
            Button {
                Task { await fav() }
            } label: {
                Label("收藏这首歌", systemImage: "heart")
            }
            if candidate.key != nil {
                Button {
                    OfflineManager.shared.download(online: candidate)
                } label: {
                    Label("下载这首歌", systemImage: "arrow.down.circle")
                }
            }
        }
    }

    @ObservedObject private var player = AudioPlayerManager.shared

    private func fav() async {
        guard let key = candidate.key else { return }
        _ = try? await APIClient.shared.setFavorite(online: key, on: true)
    }

    private var subtitle: String {
        var parts = [candidate.artist]
        if let album = candidate.album, !album.isEmpty { parts.append(album) }
        if let also = candidate.also, !also.isEmpty { parts.append(also) }
        if let why = candidate.why, !why.isEmpty { parts.append(why) }
        return parts.joined(separator: " · ")
    }
}

/// 在线音源页：搜线上曲库，点一下就播。
struct OnlineView: View {

    var pushed: Bool = false
    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var player = AudioPlayerManager.shared

    @State private var keyword = ""
    @State private var results: [OnlineCandidate] = []
    @State private var isSearching = false
    @State private var errorText: String?
    @State private var searched = false

    private var trimmed: String {
        keyword.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    var body: some View {
        TFNavShell(pushed: pushed) {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    VStack(alignment: .leading, spacing: TFHead.gap) {
                        HStack(spacing: 0) {
                            TFBackButton(title: "更多") { dismiss() }
                            Spacer(minLength: 0)
                        }
                        .frame(height: TFHead.bar)
                        TFPageTitle(text: "在线音源")
                    }

                    TFSearchField(placeholder: "搜线上歌名、歌手", text: $keyword) {
                        Task { await run() }
                    }

                    if let errorText {
                        Text(errorText)
                            .font(.system(size: 13))
                            .foregroundStyle(TF.bad)
                    }

                    if isSearching {
                        ProgressView("正在搜索…")
                            .tint(TF.ink)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 40)
                    } else if results.isEmpty {
                        Text(searched ? "线上没有「\(trimmed)」" : "线上音源不用入库也能听。搜到的歌点一下直接播。")
                            .font(.system(size: 14))
                            .foregroundStyle(TF.ink2)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 40)
                    } else {
                        TFSectionHead(title: "线上结果", count: results.count > 60 ? "60+" : "\(results.count)")
                        LazyVStack(spacing: 0) {
                            ForEach(results) { candidate in
                                OnlineCandidateRow(
                                    candidate: candidate,
                                    isCurrent: player.currentOnlineKey == candidate.key
                                ) {
                                    player.play(online: candidate, queue: results)
                                }
                            }
                        }
                    }
                }
                .padding(.horizontal, 16)
                .padding(.top, TFHead.top)
                .padding(.bottom, 40)
            }
            .background(TFBackground())
            .tfNavHidden()
            .tfSwipeBack()
        }
        .tfScheme()
    }

    private func run() async {
        guard !trimmed.isEmpty else { return }
        isSearching = true
        errorText = nil
        searched = true
        do {
            let response = try await APIClient.shared.search(trimmed, scope: .online)
            results = response.online ?? []
        } catch {
            results = []
            errorText = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
        }
        isSearching = false
    }
}
