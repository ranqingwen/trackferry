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
/// 版式对齐 PWA `web/src/components/Dock.tsx`：
/// - 展开态：62pt 高胶囊（内边距 4、圆角 31）+ 62pt 圆形搜索球；有歌且在别的页签时，
///   上方 8pt 处浮一条 56pt 高的迷你播放条（`nowbar`），此刻页不叠；
/// - 折叠态（内容页往下滚后）：胶囊缩成 48pt 圆只留当前页签图标，搜索球也缩成 48pt，
///   迷你播放条变成夹在两者中间的 48pt 圆角条（只留封面 / 歌名歌手 / 播放键）；
/// - 折叠时轻点圆胶囊只展开，不滚回顶部；展开时再点当前页签才滚回顶部。
struct DockView: View {

    @Binding var tab: TFDockTab
    /// 批次 32：搜索整页打开时，页签不再显示选中高光 = 焦点落在右上角搜索球上（像 PWA 的 `.orb.on`）。
    var searching: Bool = false
    var onSearch: () -> Void
    /// 点迷你播放条：回到「此刻」（此刻页就是播放页，PWA 的 `navigate({ page: 'home' })`）。
    var onOpenPlayer: () -> Void
    /// 批次 26：整页搜索打开时点任意页签都要先离开搜索（包括再点当前页签）。
    var closeSearch: () -> Void = {}

    @ObservedObject private var player = AudioPlayerManager.shared
    @ObservedObject private var theme = TFTheme.shared
    @EnvironmentObject private var fold: FoldCenter

    @Namespace private var lensNS
    @State private var showQueue = false

    var body: some View {
        Group {
            if fold.folded {
                foldedDock
            } else {
                expandedDock
            }
        }
        .padding(.horizontal, 18)
        // 折叠 / 展开做一段柔和的过渡（PWA 胶囊 48↔62、nowbar 48↔56 是 .4s 缓动）。
        .animation(.spring(response: 0.34, dampingFraction: 0.86), value: fold.folded)
        .sheet(isPresented: $showQueue) { QueueSheet() }
    }

    // MARK: 展开态

    private var expandedDock: some View {
        VStack(spacing: 8) {
            // 此刻页本身就是播放页（PWA 的 `.scene.player`），那里不再叠一条 nowbar；
            // 只有停在别的页签上才把迷你播放条带过来。
            if player.current != nil && tab != .home {
                DockNowBar(onOpen: onOpenPlayer, onQueue: { showQueue = true })
            }

            HStack(spacing: 10) {
                HStack(spacing: 0) {
                    ForEach(TFDockTab.allCases, id: \.self) { item in
                        tabButton(item)
                    }
                }
                .padding(4)
                .frame(height: 62)
                .frame(maxWidth: .infinity)
                .tfDockGlass(corner: 31)
                .frame(maxWidth: 290)

                Spacer(minLength: 0)

                searchOrb(size: 62)
            }
            .frame(height: 62)
        }
    }

    private func tabButton(_ item: TFDockTab) -> some View {
        let active = !searching && tab == item
        return Button {
            closeSearch()
            if active {
                // 再点当前页签：滚回顶部（PWA `if (t.on(place)) scrollTo({ top: 0 })`）。
                fold.backToTop()
            } else {
                withAnimation(.spring(response: 0.38, dampingFraction: 0.82)) {
                    tab = item
                    fold.activate(item)
                }
            }
        } label: {
            VStack(spacing: 1) {
                Image(systemName: item.icon)
                    .font(.system(size: 19, weight: .medium))
                Text(item.title)
                    .font(.system(size: 11, weight: active ? .semibold : .regular))
            }
            .foregroundStyle(active ? TF.stone : TF.ink)
            .frame(maxWidth: .infinity)
            .frame(height: 54)
            .background {
                if active {
                    // 选中高光（PWA 的 `.lens`）：白渐变药丸 + 内描边 + 轻投影，切页时滑动过去。
                    RoundedRectangle(cornerRadius: 27, style: .continuous)
                        .fill(
                            LinearGradient(
                                colors: theme.preset.lensRestColors,
                                startPoint: .top, endPoint: .bottom
                            )
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 27, style: .continuous)
                                .strokeBorder(theme.preset.lensStroke, lineWidth: 0.5)
                        )
                        .overlay(
                            // PWA `--lens-rest-shadow` 的 inset 顶部高光：让透镜看起来是块玻璃。
                            RoundedRectangle(cornerRadius: 27, style: .continuous)
                                .strokeBorder(
                                    LinearGradient(
                                        colors: [.white.opacity(theme.preset.dark ? 0.42 : 0.95), .white.opacity(0.02)],
                                        startPoint: .top, endPoint: .bottom
                                    ),
                                    lineWidth: 1
                                )
                        )
                        .shadow(color: theme.preset.lensShadow, radius: 5, x: 0, y: 2)
                        .matchedGeometryEffect(id: "dock.lens", in: lensNS)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(item.title)
    }

    // MARK: 折叠态

    private var foldedDock: some View {
        HStack(spacing: 16) {
            // 只留当前页签的图标，点一下展开完整 Dock（不滚回顶部）。
            Button {
                fold.expand()
            } label: {
                Image(systemName: searching ? "magnifyingglass" : tab.icon)
                    .font(.system(size: 18, weight: .medium))
                    .foregroundStyle(TF.stone)
                    .frame(width: 48, height: 48)
                    .tfDockGlass(corner: 24)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(searching ? "搜索" : tab.title)

            if player.current != nil {
                DockNowBar(onOpen: onOpenPlayer, onQueue: { showQueue = true }, compact: true)
            } else {
                Spacer(minLength: 0)
            }

            searchOrb(size: 48)
        }
        .frame(height: 62)
    }

    private func searchOrb(size: CGFloat) -> some View {
        Button(action: onSearch) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: size > 50 ? 19 : 18, weight: .medium))
                .foregroundStyle(searching ? TF.stone : TF.ink)
                .frame(width: size, height: size)
                .tfDockGlass(corner: size / 2)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("搜索")
        .accessibilityAddTraits(searching ? .isSelected : [])
    }
}

/// Dock 上方 / 折叠态中间的迷你播放条（PWA 的 `.nowbar`）。
///
/// 展开：56pt 高，封面 40 圆形？不 —— 圆角 11、歌名 + 歌手、播放列表 / 播放 / 下一首；
/// 折叠（`compact`）：48pt 高，封面 36 圆角 18（圆）、只留歌名歌手和播放键（下一首与播放列表隐藏）。
struct DockNowBar: View {

    var onOpen: () -> Void
    var onQueue: () -> Void = {}
    /// Dock 折叠态里的紧凑版（48pt 高，只留封面 + 歌名歌手 + 播放键）。
    var compact: Bool = false

    @ObservedObject private var player = AudioPlayerManager.shared

    var body: some View {
        HStack(spacing: compact ? 10 : 6) {
            Button(action: onOpen) {
                HStack(spacing: 11) {
                    CoverImage(id: player.current?.cover ?? player.current?.albumId, size: .small, corner: compact ? 18 : 11)
                        .frame(width: compact ? 36 : 40, height: compact ? 36 : 40)

                    // 批次 35：超长的歌名 / 歌手改左右滚动。
                    VStack(alignment: .leading, spacing: 0) {
                        TFMarqueeText(
                            text: player.current?.title ?? "",
                            font: .system(size: 15, weight: .medium),
                            color: TF.ink,
                            height: 19
                        )
                        TFMarqueeText(
                            text: subtitle,
                            font: .system(size: 12),
                            color: TF.ink2,
                            height: 16
                        )
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("正在播放 \(player.current?.title ?? "")，打开播放页")

            if !compact {
                Button(action: onQueue) {
                    Image(systemName: "list.bullet")
                        .font(.system(size: 17, weight: .medium))
                        .foregroundStyle(TF.ink)
                        .frame(width: 44, height: 44)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("播放列表")
            }

            Button {
                player.togglePlayPause()
            } label: {
                if player.isBuffering {
                    ProgressView()
                        .tint(TF.ink)
                        .frame(width: 44, height: compact ? 48 : 44)
                } else {
                    Image(systemName: player.isPlaying ? "pause.fill" : "play.fill")
                        .font(.system(size: 18, weight: .semibold))
                        .foregroundStyle(TF.ink)
                        .frame(width: 44, height: compact ? 48 : 44)
                }
            }
            .buttonStyle(.plain)
            .accessibilityLabel(player.isPlaying ? "暂停" : "播放")

            if !compact {
                Button {
                    player.next()
                } label: {
                    Image(systemName: "forward.end.fill")
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(player.hasNext ? TF.ink : TF.ink3)
                        .frame(width: 44, height: 44)
                }
                .buttonStyle(.plain)
                .disabled(!player.hasNext)
                .accessibilityLabel("下一首")
            }
        }
        .padding(.horizontal, compact ? 6 : 8)
        .frame(height: compact ? 48 : 56)
        .frame(maxWidth: .infinity)
        .tfDockGlass(corner: compact ? 24 : 28)
    }

    private var subtitle: String {
        if player.isBuffering { return "正在取流…" }
        let artist = player.current?.artist ?? ""
        return artist.isEmpty ? "本机" : artist
    }
}
