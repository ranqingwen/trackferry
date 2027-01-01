import SwiftUI

/// 底部四个标签页。
enum TFDockTab: Int, CaseIterable, Hashable {
    case home, library, playlists, more

    var title: String {
        switch self {
        case .home: return "此刻"
        case .library: return "曲库"
        case .playlists: return "歌单"
        case .more: return "更多"
        }
    }

    var icon: String {
        switch self {
        case .home: return "water.waves"
        case .library: return "books.vertical"
        case .playlists: return "music.note.list"
        case .more: return "square.grid.2x2"
        }
    }
}

/// 底部悬浮 Dock：毛玻璃胶囊里四个 tab，外面单独一个圆形搜索按钮。
///
/// 有歌在播时，胶囊上方多一条迷你播放条（PWA 的 `nowbar`）。
struct DockView: View {

    @Binding var tab: TFDockTab
    var onSearch: () -> Void
    var onOpenPlayer: () -> Void

    @ObservedObject private var player = AudioPlayerManager.shared
    @EnvironmentObject private var fold: FoldCenter

    var body: some View {
        VStack(spacing: 10) {
            if fold.folded {
                foldedDock
            } else {
                expandedDock
            }
        }
        .padding(.horizontal, 16)
    }

    // MARK: 折叠态（列表上滑后）：当前页签图标 + 紧凑播放条 + 搜索 + 返回顶部。

    private var foldedDock: some View {
        HStack(spacing: 12) {
            // 只留当前页签的图标，点一下展开完整 Dock。
            Button {
                fold.backToTop() // 轻点回到顶部并展开
            } label: {
                Image(systemName: tab.icon)
                    .font(.system(size: 18, weight: .medium))
                    .foregroundStyle(TF.stone)
                    .frame(width: 44, height: 44)
                    .tfGlass(corner: 22, stroke: 0.16)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(tab.title)

            // 播放页上滑收起后也带紧凑播放条（2.1 沉浸形态）。
            if player.current != nil {
                DockNowBar(onOpen: onOpenPlayer, compact: true)
            }

            Spacer(minLength: 6)

            if tab != .home {
                Button(action: { fold.backToTop() }) {
                    Image(systemName: "arrow.up")
                        .font(.system(size: 16, weight: .medium))
                        .foregroundStyle(TF.ink)
                        .frame(width: 44, height: 44)
                        .tfGlass(corner: 22, stroke: 0.16)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("返回顶部")
            }

            Button(action: onSearch) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 18, weight: .medium))
                    .foregroundStyle(TF.ink)
                    .frame(width: 44, height: 44)
                    .tfGlass(corner: 22, stroke: 0.16)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("搜索")
        }
    }

    // MARK: 展开态（默认）。

    private var expandedDock: some View {
        VStack(spacing: 10) {
            // 此刻页本身就是播放页（PWA 的 `.scene.player`），那里不再叠一条 nowbar；
            // 只有停在别的页签上才把迷你播放条带过来。
            if player.current != nil && tab != .home {
                DockNowBar(onOpen: onOpenPlayer)
            }

            HStack(spacing: 12) {
                HStack(spacing: 2) {
                    ForEach(TFDockTab.allCases, id: \.self) { item in
                        tabButton(item)
                    }
                }
                .padding(6)
                .tfGlass(corner: 30, stroke: 0.16)

                Button(action: onSearch) {
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: 18, weight: .medium))
                        .foregroundStyle(TF.ink)
                        .frame(width: 54, height: 54)
                        .tfGlass(corner: 27, stroke: 0.16)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("搜索")
            }
        }
        .padding(.horizontal, 16)
    }

    private func tabButton(_ item: TFDockTab) -> some View {
        let active = tab == item
        return Button {
            withAnimation(.easeOut(duration: 0.18)) {
                tab = item
                fold.activate(item)
            }
        } label: {
            VStack(spacing: 3) {
                Image(systemName: item.icon)
                    .font(.system(size: 18, weight: .medium))
                Text(item.title)
                    .font(.system(size: 11, weight: active ? .semibold : .regular))
            }
            .foregroundStyle(active ? TF.stone : TF.ink2)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 8)
            .background(
                RoundedRectangle(cornerRadius: 22, style: .continuous)
                    .fill(active ? TF.ink.opacity(0.10) : Color.clear)
            )
        }
        .buttonStyle(.plain)
    }
}

/// Dock 上方的迷你播放条：有歌在播时才出现。点整条展开全屏播放页。
struct DockNowBar: View {

    var onOpen: () -> Void
    /// Dock 折叠态里的紧凑版（48px 高，只留封面+歌名+播放键）。
    var compact: Bool = false

    @ObservedObject private var player = AudioPlayerManager.shared

    /// 主行：封面 + 歌名 + 播放键。
    private var row: some View {
        HStack(spacing: 10) {
            CoverImage(id: player.current?.cover ?? player.current?.albumId, size: .small, corner: 8)
                .frame(width: 38, height: 38)

            VStack(alignment: .leading, spacing: 1) {
                Text(player.current?.title ?? "")
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(TF.ink)
                    .lineLimit(1)
                if !compact {
                    Text(player.current?.artist ?? "")
                        .font(.system(size: 12))
                        .foregroundStyle(TF.ink2)
                        .lineLimit(1)
                }
            }

            Spacer(minLength: 6)

            Button {
                player.togglePlayPause()
            } label: {
                if player.isBuffering {
                    ProgressView()
                        .tint(TF.ink)
                        .frame(width: 34, height: 34)
                } else {
                    Image(systemName: player.isPlaying ? "pause.fill" : "play.fill")
                        .font(.system(size: 17, weight: .semibold))
                        .foregroundStyle(TF.ink)
                        .frame(width: 34, height: 34)
                }
            }
            .buttonStyle(.plain)
            .accessibilityLabel(player.isPlaying ? "暂停" : "播放")

            Button {
                player.next()
            } label: {
                Image(systemName: "forward.fill")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(player.hasNext ? TF.ink : TF.ink3)
                    .frame(width: 34, height: 34)
            }
            .buttonStyle(.plain)
            .disabled(!player.hasNext)
            .accessibilityLabel("下一首")
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
    }

    private var progressLine: some View {
        GeometryReader { g in
            ZStack(alignment: .leading) {
                Capsule().fill(TF.ink.opacity(0.15)).frame(height: 2)
                Capsule().fill(TF.ink2.opacity(0.85))
                    .frame(width: ratio * g.size.width, height: 2)
            }
        }
        .frame(height: 2)
    }

    private var ratio: CGFloat {
        guard player.duration > 0 else { return 0 }
        return CGFloat(min(max(player.position / player.duration, 0), 1))
    }

    var body: some View {
        VStack(spacing: 7) {
            row
            // 紧凑版底下带一条播放进度线（2.2：Dock 播放进度条）。
            if compact {
                progressLine
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .tfGlass(corner: 20, stroke: 0.16)
        .contentShape(Rectangle())
        .onTapGesture(perform: onOpen)
    }
}
