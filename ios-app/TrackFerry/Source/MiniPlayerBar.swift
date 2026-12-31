import SwiftUI

/// 底部悬浮的迷你播放栏：封面 + 歌名歌手 + 播放/暂停 + 下一首。
///
/// 点这一整条会展开全屏播放页（`isExpanded` 交给外面去 `fullScreenCover`）。
/// 按钮自己优先响应，不会被整条的点击带走。
struct MiniPlayerBar: View {

    @Binding var isExpanded: Bool
    @ObservedObject private var player = AudioPlayerManager.shared

    var body: some View {
        VStack(spacing: 0) {
            progressLine

            HStack(spacing: 12) {
                CoverImage(id: player.current?.cover ?? player.current?.albumId, size: .small, corner: 8)
                    .frame(width: 40, height: 40)

                VStack(alignment: .leading, spacing: 1) {
                    Text(player.current?.title ?? "")
                        .font(.subheadline)
                        .lineLimit(1)
                    Text(player.current?.artist ?? "")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }

                Spacer(minLength: 8)

                if player.isBuffering {
                    ProgressView()
                        .controlSize(.small)
                        .frame(width: 36, height: 36)
                } else {
                    Button {
                        player.togglePlayPause()
                    } label: {
                        Image(systemName: player.isPlaying ? "pause.fill" : "play.fill")
                            .font(.title3)
                            .frame(width: 36, height: 36)
                    }
                    .accessibilityLabel(player.isPlaying ? "暂停" : "播放")
                }

                Button {
                    player.next()
                } label: {
                    Image(systemName: "forward.fill")
                        .font(.body)
                        .frame(width: 36, height: 36)
                }
                .disabled(!player.hasNext)
                .accessibilityLabel("下一首")
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
        }
        .background(
            .ultraThinMaterial,
            in: RoundedRectangle(cornerRadius: 18, style: .continuous)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.06))
        )
        .contentShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
        .onTapGesture { isExpanded = true }
        .accessibilityElement(children: .contain)
        .accessibilityAddTraits(.isButton)
    }

    /// 顶上那条细进度线：让用户不展开也能看出放到哪了。
    private var progressLine: some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Color.primary.opacity(0.08)
                Color.accentColor
                    .frame(width: geo.size.width * progress)
            }
        }
        .frame(height: 2)
        .clipShape(Capsule())
    }

    private var progress: Double {
        guard player.duration > 0 else { return 0 }
        return min(max(player.position / player.duration, 0), 1)
    }
}

#Preview {
    MiniPlayerBar(isExpanded: .constant(false))
        .padding()
}
