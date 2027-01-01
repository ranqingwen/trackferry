import AVKit
import SwiftUI

// MARK: - 模型

/// 一支 MV（服务端 mvView）。
struct MVItem: Decodable, Identifiable, Hashable {
    let id: Int64
    let name: String
    /// 容器（mp4 / mkv …）。
    let container: String
    let video: String
    let audio: String
    let width: Int
    let height: Int
    let durationMs: Int64
    let size: Int64
    /// 是服务端自动配上的，还是管理员指定的。
    let auto: Bool

    var durationText: String {
        let total = Int(durationMs / 1000)
        return String(format: "%d:%02d", total / 60, total % 60)
    }

    var sizeText: String {
        let mb = Double(size) / 1024 / 1024
        return mb >= 1024 ? String(format: "%.1f GB", mb / 1024) : String(format: "%.0f MB", mb)
    }

    var specText: String {
        var parts: [String] = []
        if width > 0 && height > 0 { parts.append("\(width)×\(height)") }
        if !video.isEmpty { parts.append(video.uppercased()) }
        if !audio.isEmpty { parts.append(audio.uppercased()) }
        return parts.joined(separator: " · ")
    }
}

struct MVItemsResponse: Decodable {
    let items: [MVItem]
}

/// `GET /mv` —— 哪些歌有 MV。`rev` 变了才需要重取。
struct MVTracksResponse: Decodable {
    let rev: String
    let tracks: [Int64]
}

/// 记一份「哪些歌有 MV」的清单，免得每换一首歌都去问一遍。
@MainActor
final class MVIndex {
    static let shared = MVIndex()

    private var ids: Set<Int64>?
    private var fetchedAt: Date?

    /// 这首歌有没有 MV。清单取回来记 5 分钟。
    func has(_ trackID: Int64) async -> Bool {
        if let ids, let fetchedAt, Date().timeIntervalSince(fetchedAt) < 300 {
            return ids.contains(trackID)
        }
        guard let payload = try? await APIClient.shared.mvTracks() else { return false }
        let fresh = Set(payload.tracks)
        ids = fresh
        fetchedAt = Date()
        return fresh.contains(trackID)
    }

    /// 改了 MV 文件夹之后忘掉旧清单。
    func invalidate() {
        ids = nil
        fetchedAt = nil
    }
}

private func tfMVSheetMessage(of error: Error) -> String {
    (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
}

/// 服务端对「没有 MV」和「曲库里没这首歌」都回 404，这两种都当成「没有」。
private func tfMVIsMissing(_ error: Error) -> Bool {
    guard case APIError.http(let status, let code, _) = error else { return false }
    return status == 404 || code == "no_mv" || code == "no_track"
}

// MARK: - MV

/// 这首歌的 MV：列出来，挑一支放。
struct MVSheet: View {

    let trackID: Int64
    let songTitle: String

    @Environment(\.dismiss) private var dismiss

    @State private var items: [MVItem] = []
    @State private var player: AVPlayer?
    @State private var playing: MVItem?
    @State private var loading = true
    @State private var errorText: String?

    var body: some View {
        NavigationStack {
            VStack(spacing: 12) {
                if let player {
                    VideoPlayer(player: player)
                        .frame(maxWidth: .infinity)
                        .aspectRatio(16.0 / 9.0, contentMode: .fit)
                        .background(Color.black)
                        .onDisappear { player.pause() }
                } else {
                    Rectangle()
                        .fill(Color.black.opacity(0.4))
                        .aspectRatio(16.0 / 9.0, contentMode: .fit)
                        .overlay {
                            if loading {
                                ProgressView().tint(TF.ink)
                            } else {
                                Text(items.isEmpty ? "这首歌没有 MV" : "挑一支放")
                                    .font(.system(size: 14))
                                    .foregroundStyle(TF.ink3)
                            }
                        }
                }

                if let errorText {
                    Text(errorText)
                        .font(.system(size: 13))
                        .foregroundStyle(TF.bad)
                        .padding(.horizontal, 18)
                }

                List(items) { item in
                    Button {
                        play(item)
                    } label: {
                        HStack(spacing: 12) {
                            VStack(alignment: .leading, spacing: 3) {
                                Text(item.name)
                                    .font(.system(size: 15, weight: .medium))
                                    .foregroundStyle(TF.ink)
                                    .lineLimit(2)
                                Text([item.durationText, item.sizeText, item.specText].filter { !$0.isEmpty }.joined(separator: " · "))
                                    .font(.system(size: 12))
                                    .foregroundStyle(TF.ink3)
                                    .lineLimit(1)
                            }
                            Spacer(minLength: 8)
                            Image(systemName: playing?.id == item.id ? "play.circle.fill" : "play.circle")
                                .font(.system(size: 20))
                                .foregroundStyle(playing?.id == item.id ? TF.teal : TF.ink3)
                        }
                        .padding(.vertical, 2)
                    }
                    .buttonStyle(.plain)
                }
                .listStyle(.plain)
            }
            .navigationTitle(songTitle)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button("完成") { dismiss() }
                }
            }
            .preferredColorScheme(.dark)
            .task { await load() }
        }
    }

    private func load() async {
        loading = true
        defer { loading = false }
        do {
            items = try await APIClient.shared.mvOf(trackID: trackID)
            // 只有一支就直接放，省得再点一下。
            if items.count == 1, let only = items.first { play(only) }
        } catch {
            if tfMVIsMissing(error) {
                items = []
            } else {
                errorText = tfMVSheetMessage(of: error)
            }
        }
    }

    private func play(_ item: MVItem) {
        guard let url = try? APIClient.shared.mvStreamURL(trackID: trackID, videoID: item.id) else {
            errorText = "取不到 MV 的地址"
            return
        }
        // 放视频时把正在放的歌停掉，别两个声音叠着。
        AudioPlayerManager.shared.pause()

        let asset = AVURLAsset(url: url, options: ["AVURLAssetHTTPHeaderFieldsKey": APIClient.shared.authHeaders])
        let next = AVPlayer(playerItem: AVPlayerItem(asset: asset))
        player?.pause()
        player = next
        playing = item
        next.play()
    }
}
