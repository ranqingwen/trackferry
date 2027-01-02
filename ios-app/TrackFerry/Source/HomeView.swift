import SwiftUI

/// 「此刻」：首页，也是播放页。
///
/// 版式照安卓原生端 `ui/HomeScreen.kt` 的**手机竖屏**那一套来（用户 PWA 上看到的也是这一版）：
///
/// - **没歌时**：水上的小猫（带倒影）→「从曲库或搜索里选一首」→「在本机上听」→「去找歌」，
///   底下照样摆着播控行和输出行，只是按不动；
/// - **有歌时**：左上 76pt 封面（点一下切大封面模式）+ 右侧歌名 / 歌手专辑 / 音质胶囊与收藏、
///   加歌单；中间是歌词舞台；再往下是小鱼进度条、主播控行、底部输出行。
struct HomeView: View {

    var onFindSongs: () -> Void
    var onOpenSearch: () -> Void
    /// 底下给 Dock 留多少空（此刻页不叠 nowbar，只需 62 高胶囊 + 6 底部间距 + 一点余量）。
    var bottomInset: CGFloat = 82

    @ObservedObject private var player = AudioPlayerManager.shared
    /// 当前「界面形象」：顶部 logo 与进度条上的小形象都跟着它走。
    @ObservedObject private var brand = BrandStore.shared

    /// 大封面模式：点封面切换。
    @State private var largeCover = false
    /// 播放页舞台的横向分页：0 = 封面，1 = 歌词（原作者 iOS 的 TabView 分页）。
    @State private var stagePage = 0
    @State private var showQueue = false
    @State private var showAddToList = false
    @State private var showOutputs = false
    @State private var showComments = false
    /// 批次 13：睡眠定时 / 最近播放 两个面板（PWA 纯听模式的 foot 两颗按钮）。
    @State private var showTimer = false
    @State private var showHistory = false
    @State private var randomBusy = false
    @State private var showMV = false
    /// 这首歌有没有 MV（只对曲库里的歌有意义）。
    @State private var hasMV = false
    @State private var showLyricTools = false
    @State private var showLyricsPicker = false

    /// 歌词字号记在 `PlayerPrefs` 里，播放设置页改了这儿跟着变。
    @ObservedObject private var prefs = PlayerPrefs.shared
    @ObservedObject private var sleepTimer = SleepTimer.shared
    @ObservedObject private var historyStore = HistoryStore.shared

    @State private var favorite = false
    @State private var favoriteBusy = false
    @State private var tech: SongTech?
    @State private var comments: [CommentItem] = []
    /// 8.6 服务端实际按哪一版取的评。
    @State private var commentsMatched: String? = nil
    /// 服务端把热评关掉了就不显示热评按钮（`GET /api/comments` 的 `on` 字段）。
    @State private var commentsOn = true
    @State private var toast: String?

    var body: some View {
        GeometryReader { geo in
            VStack(spacing: 0) {
                header

                if let song = player.current {
                    playing(song)
                } else {
                    idle(size: geo.size)
                }
            }
            .padding(.horizontal, 18)
            // 底下给 Dock 让位。
            .padding(.bottom, bottomInset)
        }
        .task(id: player.current?.id) {
            BrandStore.shared.refresh()
            await refreshMeta()
        }
        .onChange(of: player.current?.id) { _ in
            if let song = player.current { HistoryStore.shared.record(song) }
            // 换歌回到封面页。
            stagePage = 0
        }
        .sheet(isPresented: $showQueue) { QueueSheet() }
        .sheet(isPresented: $showAddToList) { AddToPlaylistSheet() }
        .sheet(isPresented: $showOutputs) { OutputPickerSheet() }
        .sheet(isPresented: $showComments) { CommentsSheet(items: comments, matched: commentsMatched) }
        .sheet(isPresented: $showMV) {
            if let song = player.current {
                MVSheet(trackID: song.id, songTitle: song.title)
            }
        }
        .sheet(isPresented: $showLyricsPicker) {
            if let song = player.current {
                LyricsPickerSheet(trackID: song.id, songTitle: song.title) {
                    player.reloadLyrics()
                }
            }
        }
        .sheet(isPresented: $showTimer) { SleepTimerSheet() }
        .sheet(isPresented: $showHistory) { RecentHistorySheet() }
        .overlay(alignment: .top) {
            if let toast {
                Text(toast)
                    .font(.system(size: 13))
                    .foregroundStyle(TF.ink)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 9)
                    .tfGlass(corner: 18, stroke: 0.18)
                    .padding(.top, 56)
                    .transition(.opacity)
            }
        }
    }

    // MARK: 顶栏

    private var header: some View {
        HStack(spacing: 10) {
            BrandImage(brand.markName)
                .frame(width: 30, height: 30)
                .clipShape(Circle())
            Text("TrackFerry")
                .font(.system(size: 18, weight: .semibold))
                .foregroundStyle(TF.ink)
            Spacer(minLength: 0)
        }
        .padding(.top, 8)
    }

    // MARK: 没歌

    private func idle(size: CGSize) -> some View {
        // 小鱼取 62vw 和 27svh 里小的，矮屏再小一号（安卓 `HomeScreen` 空态那段）。
        let low = size.height <= 720
        let raft = min(size.width * (low ? 0.50 : 0.62), size.height * (low ? 0.20 : 0.27), 247)

        return VStack(spacing: 0) {
            Spacer(minLength: 8)

            HeroOnWater(size: raft)

            Spacer().frame(height: low ? 14 : 22)

            Text("从曲库或搜索里选一首")
                .font(.system(size: 15))
                .foregroundStyle(TF.ink2)

            Spacer().frame(height: 8)

            Text("在本机上听")
                .font(.system(size: 38, weight: .medium))
                .foregroundStyle(TF.inkBright)

            Spacer().frame(height: 16)

            HStack(spacing: 20) {
                Button(action: onFindSongs) {
                    Text("去找歌")
                        .font(.system(size: 17))
                        .foregroundStyle(TF.ink2)
                        .underline()
                        .padding(.vertical, 4)
                }
                .buttonStyle(.plain)

                // PWA 纯听模式空态的第二条链接：随机播放（`RandomButton idle`）。
                Button {
                    playRandom()
                } label: {
                    Text(randomBusy ? "正在准备…" : "随机播放")
                        .font(.system(size: 17))
                        .foregroundStyle(TF.ink2)
                        .underline()
                        .padding(.vertical, 4)
                }
                .buttonStyle(.plain)
                .disabled(randomBusy)
            }

            Spacer(minLength: 8)

            transport
                .padding(.top, 10)
            foot
                .padding(.top, 6)
        }
    }

    // MARK: 有歌

    private func playing(_ song: Song) -> some View {
        VStack(spacing: 0) {
            stage(song)
                .frame(maxHeight: .infinity)
                .padding(.top, 4)

            // 热评气泡（原作者 iOS）：取最热的一条，点开看全部。
            if commentsOn, let hot = comments.first, !hot.text.isEmpty {
                Button {
                    showComments = true
                } label: {
                    HStack(spacing: 6) {
                        Text(hot.text)
                            .font(.system(size: 12))
                            .foregroundStyle(TF.ink2)
                            .lineLimit(1)
                        Image(systemName: "chevron.right")
                            .font(.system(size: 9, weight: .semibold))
                            .foregroundStyle(TF.ink3)
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 7)
                    .tfGlass(corner: 16, stroke: 0.12)
                }
                .buttonStyle(.plain)
                .padding(.horizontal, 16)
                .padding(.bottom, 4)
            }

            FishProgressBar(
                position: player.position,
                duration: player.duration,
                isWaiting: player.isBuffering
            ) { seconds in
                player.seek(to: seconds)
            }
            .padding(.top, 4)

            transport
                .padding(.top, 5)

            foot
                .padding(.top, 6)
        }
        // 批次 28：播放页不要后面的背景框和波浪（原来这里垫了 TFWaterBackdrop 光球 + 水波）。
    }

    /// 左上 76pt 封面 + 歌名 / 歌手专辑 / 音质胶囊；收藏、加歌单、MV、找歌词在右边竖着排一列。
    ///
    /// 跟 PWA 手机播放页 `.player .title` 一样：文字块高 76pt、垂直居中，
    /// 右边留出 52pt 给那列按钮（`.player .acts { position: absolute; right: -10px; top: -6px; flex-direction: column }`）。
    private func head(_ song: Song) -> some View {
        HStack(alignment: .top, spacing: 16) {
            ReflectedCover(
                id: song.cover ?? song.albumId,
                find: (song.title, song.artist),
                size: 76
            )
            .onTapGesture {
                withAnimation(.easeInOut(duration: 0.24)) {
                    largeCover.toggle()
                }
            }

            VStack(alignment: .leading, spacing: 3) {
                Text(song.title)
                    .font(.system(size: 22, weight: .medium))
                    .foregroundStyle(TF.inkBright)
                    .lineLimit(1)

                Text(artistAlbum(song))
                    .font(.system(size: 15))
                    .foregroundStyle(TF.ink2)
                    .lineLimit(1)

                if hasTech {
                    techPill
                        .padding(.top, 3)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .frame(minHeight: 76, alignment: .center)
            .padding(.trailing, 46)
            .overlay(alignment: .topTrailing) {
                acts
                    .offset(x: 10, y: -6)
            }
        }
    }

    private var hasTech: Bool {
        !sourceLabel.isEmpty || !(tech?.shortText ?? "").isEmpty
    }

    /// 右边那一列：收藏、加歌单、MV（曲库里有 MV 时）、找歌词（还没歌词时）。
    private var acts: some View {
        VStack(spacing: 0) {
            Button {
                Task { await toggleFavorite() }
            } label: {
                Image(systemName: favorite ? "heart.fill" : "heart")
                    .font(.system(size: 19, weight: .medium))
                    .foregroundStyle(favorite ? TF.heart : TF.ink2)
                    .frame(width: 40, height: 40)
            }
            .buttonStyle(.plain)
            .disabled(favoriteBusy)
            .accessibilityLabel(favorite ? "取消收藏" : "收藏")

            Button {
                showAddToList = true
            } label: {
                Image(systemName: "text.badge.plus")
                    .font(.system(size: 19, weight: .medium))
                    .foregroundStyle(TF.ink2)
                    .frame(width: 40, height: 40)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("加入歌单")

            if hasMV {
                Button {
                    showMV = true
                } label: {
                    Text("MV")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(TF.ink2)
                        .frame(width: 34, height: 18)
                        .overlay(
                            RoundedRectangle(cornerRadius: 5, style: .continuous)
                                .strokeBorder(TF.ink.opacity(0.3), lineWidth: 1)
                        )
                        .frame(width: 40, height: 32)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("看 MV")
            }

            if player.lyrics.isEmpty && player.currentOnlineKey == nil {
                Button {
                    showLyricsPicker = true
                } label: {
                    Image(systemName: "quote.bubble")
                        .font(.system(size: 17, weight: .medium))
                        .foregroundStyle(TF.ink2)
                        .frame(width: 40, height: 40)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("找歌词")
            }
        }
    }

    /// 来源徽标 | 竖分隔线 | 音质文字。
    private var techPill: some View {
        let from = sourceLabel
        let text = tech?.shortText ?? ""
        return HStack(spacing: 6) {
            if !from.isEmpty {
                SourceIconView(platform: sourcePlatform, size: 14)
                Text(from)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(TF.ink2)
                    .lineLimit(1)
            }
            if !from.isEmpty && !text.isEmpty {
                Rectangle()
                    .fill(TF.ink.opacity(0.16))
                    .frame(width: 1, height: 10)
            }
            if !text.isEmpty {
                Text(text)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(TF.ink2)
                    .lineLimit(1)
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
        .background(
            Capsule().fill(
                (tech?.isLossless == true ? TF.stone : TF.ink).opacity(tech?.isLossless == true ? 0.14 : 0.08)
            )
        )
    }

    // MARK: 中间舞台：歌词 ↔ 大封面

    private func stage(_ song: Song) -> some View {
        // 点封面放大：只剩封面那一页（歌词/封面本来就能左右滑切换，不再另设开关）。
        if largeCover {
            return AnyView(coverPage(song).frame(maxWidth: .infinity, maxHeight: .infinity))
        }
        // 横向分页：左封面右歌词，底下两个分页点（原作者 iOS）。
        return AnyView(
            VStack(spacing: 8) {
                TabView(selection: $stagePage) {
                    coverPage(song).tag(0)
                    lyricPage(song).tag(1)
                }
                .tabViewStyle(.page(indexDisplayMode: .never))

                HStack(spacing: 6) {
                    ForEach(0..<2, id: \.self) { i in
                        Capsule()
                            .fill(stagePage == i ? TF.ink : TF.ink3.opacity(0.45))
                            .frame(width: stagePage == i ? 16 : 6, height: 6)
                            .animation(.easeOut(duration: 0.18), value: stagePage)
                    }
                }
            }
        )
    }

    /// 分页 0：大封面 + 当前句（双语时原文 / 译文两排）。
    private func coverPage(_ song: Song) -> some View {
        GeometryReader { geo in
            // 批次 30：封面放大，圆角改回和专辑页一样（10）；歌词往下挪一点。
            let side = min(max(geo.size.width - 24, 190), min(geo.size.height * 0.76, 430))
            VStack(spacing: 0) {
                CoverImage(
                    id: song.cover ?? song.albumId,
                    size: .large,
                    corner: 10,
                    find: (song.title, song.artist)
                )
                .frame(width: side, height: side)
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                .shadow(color: .black.opacity(0.38), radius: 20, x: 0, y: 10)
                .overlay(alignment: .topTrailing) {
                    acts
                        .padding(6)
                }

                // 假频谱（原作者 iOS 的跳动小条，纯动画不接音频）。
                if player.isPlaying {
                    TFSpectrum(on: player.isPlaying)
                        .padding(.top, 14)
                }

                lyricRows(song)
                    .frame(maxWidth: .infinity)
                    .frame(minHeight: 50, alignment: .top)
                    .padding(.top, 22)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .contentShape(Rectangle())
        .onTapGesture {
            withAnimation(.easeInOut(duration: 0.24)) {
                largeCover.toggle()
            }
        }
    }

    /// 大封面下的小歌词：双语时原文 + 译文两排，单语一排；占位高度一致，看起来不跳。
    @ViewBuilder
    private func lyricRows(_ song: Song) -> some View {
        let rows = tfLockLyricRows(in: player.lyrics, at: player.currentLineIndex)
        VStack(spacing: 4) {
            if rows.isEmpty {
                Text(player.lyrics.isEmpty ? "纯音乐 · 静心聆听" : currentLine(song))
                    .font(.system(size: 17, weight: .medium))
                    .foregroundStyle(TF.ink)
                    .multilineTextAlignment(.center)
                    .lineLimit(2)
            } else {
                let bilingual = rows.count >= 2
                ForEach(Array(rows.prefix(2).enumerated()), id: \.offset) { i, line in
                    // 批次 25：两排同字号；原文（第一排）灰色，译文（第二排）更显著（颜色对调）。
                    Text(line)
                        .font(.system(size: 17, weight: .medium))
                        .foregroundStyle(bilingual && i == 0 ? TF.ink3 : TF.ink)
                        .multilineTextAlignment(.center)
                        .lineLimit(2)
                }
            }
        }
    }

    /// 分页 1：纯歌词页——顶部恢复小封面/歌名歌手/来源音质胶囊/心与队列（批次 25），下面滚歌词。
    private func lyricPage(_ song: Song) -> some View {
        ZStack(alignment: .bottomTrailing) {
            VStack(spacing: 0) {
                head(song)
                    .padding(.top, 4)
                    .padding(.bottom, 6)

                if player.lyrics.isEmpty {
                    VStack(spacing: 8) {
                        Text("这首歌还没有歌词")
                            .font(.system(size: 15))
                            .foregroundStyle(TF.ink3)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    LyricsStage(
                        lyrics: player.lyrics,
                        active: player.currentLineIndex,
                        font: prefs.lyricFont
                    ) { line in
                        player.seek(to: Double(line.at) / 1000)
                    }
                }
            }

            lyricTools
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    /// 右下角「调整歌词」：展开后是字号 小 / 中 / 大，以及「换歌词 / 调偏移」。
    private var lyricTools: some View {
        VStack(alignment: .trailing, spacing: 8) {
            if showLyricTools {
                VStack(alignment: .trailing, spacing: 8) {
                    HStack(spacing: 2) {
                        ForEach(PlayerPrefs.sizes, id: \.self) { size in
                            Button {
                                prefs.lyricFont = size
                            } label: {
                                Text(PlayerPrefs.label(size))
                                    .font(.system(size: 13, weight: .medium))
                                    .foregroundStyle(prefs.lyricFont == size ? TF.ink : TF.ink2)
                                    .frame(width: 40, height: 32)
                                    .background(
                                        RoundedRectangle(cornerRadius: 16, style: .continuous)
                                            .fill(prefs.lyricFont == size ? TF.ink.opacity(0.16) : Color.clear)
                                    )
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(2)
                    .tfGlass(corner: 18, stroke: 0.16)

                    if player.current != nil, player.currentOnlineKey == nil {
                        Button {
                            showLyricsPicker = true
                        } label: {
                            HStack(spacing: 6) {
                                Image(systemName: "quote.bubble")
                                    .font(.system(size: 13))
                                Text("换歌词 / 调偏移")
                                    .font(.system(size: 13, weight: .medium))
                            }
                            .foregroundStyle(TF.ink)
                            .padding(.horizontal, 12)
                            .frame(height: 36)
                            .tfGlass(corner: 18, stroke: 0.16)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .transition(.opacity)
            }

            Button {
                withAnimation(.easeOut(duration: 0.18)) { showLyricTools.toggle() }
            } label: {
                Image(systemName: showLyricTools ? "xmark" : "slider.horizontal.3")
                    .font(.system(size: 17, weight: .medium))
                    .foregroundStyle(TF.ink2)
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("调整歌词")
        }
    }

    // MARK: 主播控行

    private var transport: some View {
        HStack(spacing: 0) {
            Button {
                player.repeatMode = player.repeatMode.next
            } label: {
                Image(systemName: player.repeatMode.icon)
                    .font(.system(size: 20, weight: .medium))
                    .foregroundStyle(player.repeatMode == .order ? TF.ink3 : TF.stone)
                    .frame(width: 48, height: 48)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("播放方式：\(player.repeatMode.title)")

            Spacer(minLength: 0)

            Button {
                player.previous()
            } label: {
                Image(systemName: "backward.fill")
                    .font(.system(size: 22, weight: .medium))
                    .foregroundStyle(player.hasPrevious ? TF.ink : TF.ink3)
                    .frame(width: 48, height: 48)
            }
            .buttonStyle(.plain)
            .disabled(!player.hasPrevious)
            .accessibilityLabel("上一首")

            Spacer(minLength: 0)

            Button {
                player.togglePlayPause()
            } label: {
                ZStack {
                    Circle().fill(TF.ink.opacity(0.12))
                    if player.isBuffering {
                        ProgressView().tint(TF.ink)
                    } else {
                        Image(systemName: player.isPlaying ? "pause.fill" : "play.fill")
                            .font(.system(size: 26, weight: .medium))
                            .foregroundStyle(TF.ink)
                    }
                }
                .frame(width: 60, height: 60)
            }
            .buttonStyle(.plain)
            .disabled(player.queue.isEmpty)
            .opacity(player.queue.isEmpty ? 0.5 : 1)
            .accessibilityLabel(player.isPlaying ? "暂停" : "播放")

            Spacer(minLength: 0)

            Button {
                player.next()
            } label: {
                Image(systemName: "forward.fill")
                    .font(.system(size: 22, weight: .medium))
                    .foregroundStyle(player.hasNext ? TF.ink : TF.ink3)
                    .frame(width: 48, height: 48)
            }
            .buttonStyle(.plain)
            .disabled(!player.hasNext)
            .accessibilityLabel("下一首")

            Spacer(minLength: 0)

            Button {
                showQueue = true
            } label: {
                ZStack(alignment: .topTrailing) {
                    Image(systemName: "list.bullet")
                        .font(.system(size: 20, weight: .medium))
                        .foregroundStyle(TF.ink2)
                        .frame(width: 48, height: 48)

                    if player.queue.count > 1 {
                        Text(player.queue.count > 999 ? "999+" : String(player.queue.count))
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(TF.ink)
                            .padding(.horizontal, 5)
                            .padding(.vertical, 1)
                            .background(TF.elevated2, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                            .padding(.top, 4)
                            .padding(.trailing, 2)
                    }
                }
            }
            .buttonStyle(.plain)
            .accessibilityLabel(player.queue.isEmpty ? "播放列表" : "播放列表，\(player.queue.count) 首")
        }
    }

    // MARK: 底部操作行

    private var foot: some View {
        HStack(spacing: 4) {
            // PWA 纯听模式的智能来源胶囊（`SourceChip`）：有来源列就回来源，
            // 否则落到专辑 / 歌手 / 搜这首，空态是「随机听听」。
            sourceChip

            Spacer(minLength: 8)

            if player.current != nil {
                Button {
                    showOutputs = true
                } label: {
                    Image(systemName: "airplayaudio")
                        .font(.system(size: 18, weight: .medium))
                        .foregroundStyle(TF.ink2)
                        .frame(width: 44, height: 44)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("切换输出")

                // 服务端关了热评（设置 → 歌曲热评）就整颗不显示。
                if commentsOn {
                    Button {
                        showComments = true
                    } label: {
                        Image(systemName: "bubble.left")
                            .font(.system(size: 18, weight: .medium))
                            .foregroundStyle(comments.isEmpty ? TF.ink3 : TF.ink2)
                            .frame(width: 44, height: 44)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(comments.isEmpty ? "这首歌暂无热评" : "热评，\(comments.count) 条")
                }

                // 睡眠定时（PWA 纯听模式 foot 的 TimerButton）。
                Button {
                    showTimer = true
                } label: {
                    Image(systemName: "timer")
                        .font(.system(size: 18, weight: .medium))
                        .foregroundStyle(sleepTimer.isOn ? TF.stone : TF.ink2)
                        .frame(width: 44, height: 44)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(sleepTimer.isOn ? "睡眠定时，已开启" : "睡眠定时")

                // 最近播放（PWA 纯听模式 foot 的 HistoryButton）。
                Button {
                    showHistory = true
                } label: {
                    Image(systemName: "clock.arrow.circlepath")
                        .font(.system(size: 18, weight: .medium))
                        .foregroundStyle(TF.ink2)
                        .frame(width: 44, height: 44)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("最近播放")

            }
        }
    }

    // MARK: 来源胶囊（PWA `SourceChip` + `resolveSourceAction`）

    private enum SourceAction {
        case album(Album)
        case artist(Artist)
        case search(String)
        case random
    }

    private var sourceAction: SourceAction {
        guard let song = player.current else { return .random }
        let albumName = (song.album ?? "").trimmingCharacters(in: .whitespaces)
        let artistName = song.artist.trimmingCharacters(in: .whitespaces)
        if isOnline {
            if !artistName.isEmpty { return .search(artistName) }
            if !albumName.isEmpty { return .search(albumName) }
            return .random
        }
        if let aid = song.albumId, !aid.isEmpty, !albumName.isEmpty {
            return .album(Album(id: aid, name: albumName, artist: song.artist, cover: song.cover, tracks: 0, addedMs: nil, year: song.year))
        }
        if !artistName.isEmpty {
            return .artist(Artist(name: artistName, cover: nil, tracks: 0, albums: nil))
        }
        if !albumName.isEmpty { return .search(albumName) }
        return .random
    }

    private var sourceChipTitle: String {
        switch sourceAction {
        case .album(let album): return album.name
        case .artist(let artist): return artist.name
        case .search(let query): return query
        case .random: return randomBusy ? "正在准备…" : "随机听听"
        }
    }

    private var sourceChipIcon: String {
        switch sourceAction {
        case .album: return "opticaldisc"
        case .artist: return "music.mic"
        case .search: return "magnifyingglass"
        case .random: return "shuffle"
        }
    }

    private var sourceChip: some View {
        Button {
            switch sourceAction {
            case .album(let album):
                onFindSongs()
                NotificationCenter.default.post(name: .trackFerryOpenAlbum, object: album)
            case .artist(let artist):
                onFindSongs()
                NotificationCenter.default.post(name: .trackFerryOpenArtist, object: artist)
            case .search(let query):
                NotificationCenter.default.post(name: .trackFerryOpenSearch, object: query)
            case .random:
                playRandom()
            }
        } label: {
            HStack(spacing: 7) {
                Image(systemName: sourceChipIcon)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(TF.ink2)
                Text(sourceChipTitle)
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(TF.ink2)
                    .lineLimit(1)
                    .truncationMode(.tail)
            }
            .frame(height: 44)
        }
        .buttonStyle(.plain)
        .disabled(randomBusy)
        .accessibilityLabel("播放来源：\(sourceChipTitle)")
    }

    /// 「随机听听」：取曲库曲目（最多 4 页）打乱后整队播放。
    private func playRandom() {
        guard !randomBusy else { return }
        randomBusy = true
        Task {
            do {
                let first = try await APIClient.shared.catalogTracks(page: 1, sort: .added)
                var songs = first.items
                var page = 2
                while page <= min(first.pages, 4) {
                    if let next = try? await APIClient.shared.catalogTracks(page: page, sort: .added) {
                        songs.append(contentsOf: next.items)
                    }
                    page += 1
                }
                songs.shuffle()
                await MainActor.run {
                    randomBusy = false
                    if let lead = songs.first {
                        player.play(lead, queue: songs)
                    } else {
                        say("曲库里还没有歌")
                    }
                }
            } catch {
                await MainActor.run {
                    randomBusy = false
                    say("随机播放没成功：\(error.localizedDescription)")
                }
            }
        }
    }

    // MARK: 数据

    /// 换歌之后把音质、收藏、热评都重新问一遍。
    private func refreshMeta() async {
        tech = nil
        favorite = false
        comments = []
        hasMV = false
        showLyricTools = false
        guard let song = player.current else { return }

        let key = player.currentOnlineKey

        if let key {
            favorite = (try? await APIClient.shared.isFavorite(online: key)) ?? false
        } else {
            favorite = (try? await APIClient.shared.isFavorite(trackID: song.id)) ?? false
        }

        let kbps: Int? = (key == nil && player.quality != .original) ? Int(player.quality.rawValue) : nil
        tech = try? await APIClient.shared.tech(trackID: key == nil ? song.id : nil, online: key, kbps: kbps)

        if let page = try? await APIClient.shared.comments(title: song.title, artist: song.artist, online: key) {
            comments = page.items ?? []
            commentsOn = page.on ?? true
            commentsMatched = page.matched
        } else {
            commentsOn = true
        }

        // MV 只认曲库里的歌。
        if key == nil {
            hasMV = await MVIndex.shared.has(song.id)
        }
    }

    private func toggleFavorite() async {
        guard let song = player.current, !favoriteBusy else { return }
        favoriteBusy = true
        defer { favoriteBusy = false }
        let want = !favorite
        do {
            if let key = player.currentOnlineKey {
                favorite = try await APIClient.shared.setFavorite(online: key, on: want)
            } else {
                favorite = try await APIClient.shared.setFavorite(trackID: song.id, on: want)
            }
            say(favorite ? "已收藏" : "已取消收藏")
        } catch {
            say("收藏没成功：\(error.localizedDescription)")
        }
    }

    private func say(_ text: String) {
        withAnimation(.easeOut(duration: 0.18)) { toast = text }
        Task {
            try? await Task.sleep(nanoseconds: 2_200_000_000)
            if toast == text {
                withAnimation(.easeIn(duration: 0.18)) { toast = nil }
            }
        }
    }

    // MARK: 小工具

    private var isOnline: Bool { player.currentOnlineKey != nil }

    /// 线上歌的 key 形如 `netease:123`，冒号前就是平台。
    private var sourcePlatform: String? {
        guard let key = player.currentOnlineKey else { return nil }
        let head = key.split(separator: ":").first.map(String.init) ?? key
        return head.isEmpty ? nil : head
    }

    private var sourceLabel: String {
        if isOnline {
            if let played = tech?.source, !played.isEmpty {
                return SourceIcon.displayName(for: played)
            }
            return SourceIcon.displayName(for: sourcePlatform)
        }
        if let name = tech?.originName, !name.isEmpty { return name }
        if tech?.origin == "folder" { return "音乐文件夹" }
        return "曲库"
    }

    private func artistAlbum(_ song: Song) -> String {
        guard let album = song.album, !album.isEmpty else { return song.artist }
        return "\(song.artist)\u{3000}\(album)"
    }

    private func currentLine(_ song: Song) -> String {
        if player.lyrics.isEmpty { return "纯音乐 · 静心聆听" }
        if let index = player.currentLineIndex, player.lyrics.indices.contains(index) {
            let text = player.lyrics[index].text
            if !text.isEmpty { return text }
        }
        return song.title
    }
}

// MARK: - 水上的小猫

/// 品牌主图 + 水面倒影（倒影是同一张图上下翻转、压到 20% 透明度）。
private struct HeroOnWater: View {
    let size: CGFloat

    var body: some View {
        VStack(spacing: 0) {
            BrandImage("kitten")
                .frame(width: size, height: size)

            BrandImage("kitten")
                .frame(width: size, height: size)
                .scaleEffect(y: -1)
                .frame(width: size, height: size * 0.5, alignment: .top)
                .clipped()
                .opacity(0.2)
                .mask(
                    LinearGradient(
                        colors: [.black, .clear],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                )
        }
    }
}

/// 播放页左上角的小封面，也带一点水面倒影。
private struct ReflectedCover: View {
    let id: String?
    let find: (title: String, artist: String)
    let size: CGFloat

    var body: some View {
        VStack(spacing: 0) {
            CoverImage(id: id, size: .medium, corner: 10, find: find)
                .frame(width: size, height: size)
                .shadow(color: .black.opacity(0.35), radius: 14, x: 0, y: 8)

            CoverImage(id: id, size: .medium, corner: 10, find: find)
                .frame(width: size, height: size)
                .scaleEffect(y: -1)
                .blur(radius: 1.5)
                .frame(width: size, height: size * 0.34, alignment: .top)
                .clipped()
                .opacity(0.35)
                .mask(
                    LinearGradient(
                        stops: [
                            .init(color: .black, location: 0),
                            .init(color: .black.opacity(0.45), location: 0.35),
                            .init(color: .clear, location: 1),
                        ],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                )
        }
    }
}

// MARK: - 歌词舞台

/// 滚动歌词：当前行高亮，点哪一行就跳到哪一行。
///
/// 跟 PWA 手机播放页的 `.sheet-words` 一样：
/// - 当前行加粗、其余按离当前行的远近一点点变淡（`opacity: calc(.74 - var(--d) * .11)`，`--d` 最多算到 5）；
/// - 非当前行缩到 94%（`transform: scale(.94)`，左边对齐）；
/// - 上下两头渐隐，底下留 45% 的空白，让最后几行也能滚到中间；
/// - 当前行停在框内 42% 的高度（`el.offsetTop + el.offsetHeight / 2 - clientHeight * .42`）。
private struct LyricsStage: View {

    let lyrics: [LyricLine]
    let active: Int?
    let font: CGFloat
    let onTap: (LyricLine) -> Void

    var body: some View {
        GeometryReader { geo in
            ScrollViewReader { proxy in
                ScrollView(showsIndicators: false) {
                    VStack(alignment: .leading, spacing: font * 0.6) {
                        ForEach(lyrics) { line in
                            let isNow = line.id == active
                            let distance = active.map { min(5, abs(line.id - $0)) } ?? 0
                            Text(line.text.isEmpty ? " " : line.text)
                                .font(.system(size: font, weight: isNow ? .bold : .medium))
                                .foregroundStyle(isNow ? TF.inkBright : TF.ink.opacity(fade(distance)))
                                .scaleEffect(isNow ? 1 : 0.94, anchor: .leading)
                                // 扫光：当前句上周期性扫过一道亮带（iOS 16 兼容，用 TimelineView 驱动）。
                                .overlay(alignment: .leading) {
                                    if isNow {
                                        TimelineView(.animation(minimumInterval: 0.06)) { timeline in
                                            let t = timeline.date.timeIntervalSinceReferenceDate
                                            let p = t.truncatingRemainder(dividingBy: 2.8) / 2.8
                                            GeometryReader { g in
                                                LinearGradient(
                                                    colors: [Color.clear, TF.stone.opacity(0.85), Color.clear],
                                                    startPoint: .leading,
                                                    endPoint: .trailing
                                                )
                                                .frame(width: g.size.width * 0.32)
                                                .offset(x: p * g.size.width * 1.7 - g.size.width * 0.32)
                                            }
                                            .mask(
                                                Text(line.text.isEmpty ? " " : line.text)
                                                    .font(.system(size: font, weight: .bold))
                                            )
                                        }
                                        .allowsHitTesting(false)
                                    }
                                }
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .contentShape(Rectangle())
                                .onTapGesture { onTap(line) }
                                .id(line.id)
                        }
                    }
                    .padding(.top, 20)
                    .padding(.bottom, max(60, geo.size.height * 0.45))
                }
                .mask(
                    LinearGradient(
                        stops: [
                            .init(color: .clear, location: 0),
                            .init(color: .black, location: 0.1),
                            .init(color: .black, location: 0.8),
                            .init(color: .clear, location: 1)
                        ],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                )
                .onChange(of: active) { index in
                    guard let index else { return }
                    withAnimation(.easeOut(duration: 0.3)) {
                        proxy.scrollTo(index, anchor: UnitPoint(x: 0.5, y: 0.42))
                    }
                }
            }
        }
    }

    /// 浅色主题下 PWA 用的是 `.86 - var(--d) * .13`。
    private func fade(_ distance: Int) -> Double {
        let base = TFTheme.shared.preset.dark ? 0.74 : 0.86
        let step = TFTheme.shared.preset.dark ? 0.11 : 0.13
        return max(0.16, base - Double(distance) * step)
    }
}

// MARK: - 进度条形象

/// 进度条头上的品牌形象：跟着「界面形象」当前选的 preset 走（PWA `.swim` 里的 `brand.mark`），
/// 按当前界面颜色重新着色（青→蜜桃渐变），换主题 / 换形象时跟着变。
private struct BrandTrackMark: View {
    @ObservedObject private var brand = BrandStore.shared

    var body: some View {
        let gradient = LinearGradient(colors: [TF.teal, TF.peach], startPoint: .leading, endPoint: .trailing)
        Group {
            if let ui = Brand.image(brand.markName) {
                Image(uiImage: ui)
                    .renderingMode(.template)
                    .resizable()
                    .scaledToFit()
                    .foregroundStyle(gradient)
            } else {
                Image(systemName: "fish.fill")
                    .resizable()
                    .scaledToFit()
                    .foregroundStyle(gradient)
            }
        }
    }
}

/// 左右各 36pt 时间，中间 3pt 细轨道 + 青→蜜桃已播段，头上顶一条小鱼。
private struct FishProgressBar: View {

    let position: Double
    let duration: Double
    let isWaiting: Bool
    let onSeek: (Double) -> Void

    /// 正在拖的时候用手指位置算比例，松手才真正跳。
    @State private var dragFraction: Double?

    private var fraction: Double {
        if let dragFraction { return dragFraction }
        guard duration > 0 else { return 0 }
        return min(max(position / duration, 0), 1)
    }

    private var shownPosition: Double {
        if let dragFraction, duration > 0 { return dragFraction * duration }
        return position
    }

    var body: some View {
        HStack(spacing: 8) {
            Text(clock(shownPosition))
                .font(.system(size: 13).monospacedDigit())
                .foregroundStyle(TF.ink2)
                .frame(width: 36, alignment: .leading)

            GeometryReader { geo in
                let width = max(geo.size.width, 1)
                ZStack(alignment: .leading) {
                    Capsule()
                        .fill(TF.line)
                        .frame(height: 3)

                    Capsule()
                        .fill(
                            LinearGradient(
                                colors: [TF.teal, TF.peach],
                                startPoint: .leading,
                                endPoint: .trailing
                            )
                        )
                        .frame(width: width * fraction, height: 3)

                    // 进度条的滑块：和其他按钮一致的素净圆点（不再顶个卡通形象）。
                    Circle()
                        .fill(
                            LinearGradient(
                                colors: [TF.teal, TF.peach],
                                startPoint: .leading,
                                endPoint: .trailing
                            )
                        )
                        .overlay(Circle().strokeBorder(TF.ink.opacity(0.35), lineWidth: 1))
                        .frame(width: 13, height: 13)
                        .opacity(isWaiting ? 0.55 : 1)
                        .offset(x: max(0, width * fraction - 6.5))
                }
                .frame(height: 30)
                .contentShape(Rectangle())
                .gesture(
                    DragGesture(minimumDistance: 0)
                        .onChanged { value in
                            dragFraction = min(max(value.location.x / width, 0), 1)
                        }
                        .onEnded { value in
                            let target = min(max(value.location.x / width, 0), 1)
                            dragFraction = nil
                            guard duration > 0 else { return }
                            onSeek(target * duration)
                        }
                )
            }
            .frame(height: 30)

            Text(clock(duration))
                .font(.system(size: 13).monospacedDigit())
                .foregroundStyle(TF.ink2)
                .frame(width: 36, alignment: .trailing)
        }
    }

    private func clock(_ seconds: Double) -> String {
        guard seconds.isFinite, seconds >= 0 else { return "0:00" }
        let total = Int(seconds)
        return String(format: "%d:%02d", total / 60, total % 60)
    }
}

// MARK: - 输出设备行的小动画

/// 播放中那三根小水波；暂停时停在矮矮的一排。
private struct MiniWave: View {
    @State private var up = false

    var body: some View {
        HStack(alignment: .bottom, spacing: 2.4) {
            Capsule()
                .frame(width: 2.2, height: 13)
                .scaleEffect(y: up ? 1 : 0.35, anchor: .bottom)
            Capsule()
                .frame(width: 2.2, height: 13)
                .scaleEffect(y: up ? 0.25 : 0.85, anchor: .bottom)
            Capsule()
                .frame(width: 2.2, height: 13)
                .scaleEffect(y: up ? 0.95 : 0.45, anchor: .bottom)
        }
        .foregroundStyle(TF.ink2)
        .frame(width: 14, height: 13)
        .onAppear {
            withAnimation(.easeInOut(duration: 0.5).repeatForever(autoreverses: true)) {
                up = true
            }
        }
    }
}

// MARK: - 播放列表（队列面板）

/// 播放列表：对齐 PWA `components/Queue.tsx`。
///
/// 顶部「播放列表」+ 右上圆形 ×；一行「在哪儿点的 / 播放方式　N 首」；
/// 可展开的「怎么来的」；操作胶囊（调整顺序 / 仅保留当前曲目 / 保存当前播放列表）；
/// 当前曲一行（封面 + 频谱 + 歌名歌手 + × 移除）；「接下来」紧凑列表（封面 44、
/// 歌名 / 「歌手　时长」同一行、右侧 ×）；底部「停止播放」。
struct QueueSheet: View {

    @ObservedObject private var player = AudioPlayerManager.shared
    @Environment(\.dismiss) private var dismiss

    /// 调整顺序模式：每行右侧换成上 / 下箭头。
    @State private var editing = false
    /// 「仅保留当前曲目」前记住的整队，给「原来的列表」用。
    @State private var original: [Song]?
    @State private var showSave = false
    /// 「怎么来的」展开。
    @State private var aboutOpen = false

    private var nowSong: Song? {
        guard let current = player.current,
              player.queue.contains(where: { $0.id == current.id }) else { return nil }
        return current
    }

    private var upcoming: [Song] {
        guard let current = player.current,
              let at = player.queue.firstIndex(where: { $0.id == current.id }) else {
            return player.queue
        }
        return Array(player.queue[(at + 1)...])
    }

    private var listName: String {
        guard let now = player.current else { return "" }
        let album = (now.album ?? "").trimmingCharacters(in: .whitespaces)
        return album.isEmpty ? "" : "专辑“\(album)”"
    }

    private var modeHow: String {
        switch player.repeatMode {
        case .order: return "顺序播放：放完最后一首就停"
        case .shuffle: return "随机播放"
        case .loop: return "顺序循环：放完从头再来"
        case .one: return "单曲循环"
        }
    }

    private var aboutPoints: [String] {
        var points: [String] = []
        if !listName.isEmpty { points.append("出自\(listName)") }
        points.append("现在是\(modeHow)，点播放方式按钮能换")
        points.append("只在这台设备上放，不影响音箱和别的设备")
        return points
    }

    var body: some View {
        VStack(spacing: 0) {
            Capsule()
                .fill(TF.ink.opacity(0.22))
                .frame(width: 40, height: 5)
                .padding(.top, 10)

            HStack(spacing: 12) {
                Text("播放列表")
                    .font(.system(size: 20, weight: .semibold))
                    .foregroundStyle(TF.ink)
                Spacer(minLength: 0)
                Button {
                    dismiss()
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(TF.ink)
                        .frame(width: 34, height: 34)
                        .background(Circle().fill(TF.ink.opacity(0.12)))
                        .overlay(Circle().strokeBorder(TF.ink.opacity(0.12), lineWidth: 0.5))
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("关闭")
            }
            .padding(.horizontal, 20)
            .padding(.top, 10)
            .padding(.bottom, 10)

            ScrollView(showsIndicators: false) {
                VStack(alignment: .leading, spacing: 10) {
                    qOf

                    if let now = nowSong {
                        nowRow(now)
                    }

                    if upcoming.isEmpty {
                        Text(player.current == nil ? "没有在放的歌" : "后面没有歌了")
                            .font(.system(size: 13))
                            .foregroundStyle(TF.ink2)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 24)
                    } else {
                        Text("接下来")
                            .font(.system(size: 13, weight: .medium))
                            .foregroundStyle(TF.ink2)
                            .padding(.horizontal, 14)
                            .padding(.top, 2)
                        LazyVStack(spacing: 0) {
                            ForEach(Array(upcoming.enumerated()), id: \.element.id) { index, song in
                                songRow(song, at: index)
                            }
                        }
                    }

                    if nowSong != nil || !upcoming.isEmpty {
                        Text("移出只影响这次播放，不会动歌单和曲库。")
                            .font(.system(size: 12.5))
                            .foregroundStyle(TF.ink2)
                            .frame(maxWidth: .infinity)
                            .multilineTextAlignment(.center)
                            .padding(.horizontal, 14)
                            .padding(.top, 8)
                    }
                }
                .padding(.horizontal, 10)
                .padding(.bottom, 12)
            }

            if nowSong != nil || !upcoming.isEmpty {
                Button {
                    player.stop()
                    dismiss()
                } label: {
                    HStack(spacing: 8) {
                        Image(systemName: "stop.fill")
                            .font(.system(size: 14, weight: .semibold))
                        Text("停止播放")
                            .font(.system(size: 16, weight: .semibold))
                    }
                    .foregroundStyle(TF.ink)
                    .frame(maxWidth: .infinity)
                    .frame(height: 50)
                    .tfGlass(corner: 20, stroke: 0.18)
                }
                .buttonStyle(.plain)
                .padding(.horizontal, 16)
                .padding(.top, 4)
                .padding(.bottom, 14)
            }
        }
        .tfSheetChrome(grabber: false)
        .sheet(isPresented: $showSave) { SaveQueueSheet() }
        .tfScheme()
    }

    // MARK: 顶部两行

    private var qOf: some View {
        HStack(spacing: 16) {
            Text(["本机", listName].filter { !$0.isEmpty }.joined(separator: "　"))
                .font(.system(size: 14))
                .foregroundStyle(TF.ink2)
                .lineLimit(1)
                .truncationMode(.tail)
            Spacer(minLength: 0)
            Text("\(player.repeatMode.title)　\(player.queue.count) 首")
                .font(.system(size: 14))
                .foregroundStyle(TF.ink2)
                .lineLimit(1)
                .fixedSize()
        }
        .padding(.horizontal, 14)
    }

    private var about: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Text("在本机点的")
                    .font(.system(size: 13))
                    .foregroundStyle(TF.ink2)
                Button {
                    withAnimation(.easeOut(duration: 0.18)) { aboutOpen.toggle() }
                } label: {
                    HStack(spacing: 3) {
                        Text("怎么来的")
                            .font(.system(size: 13, weight: .medium))
                        Image(systemName: "chevron.down")
                            .font(.system(size: 9, weight: .semibold))
                            .rotationEffect(.degrees(aboutOpen ? 180 : 0))
                    }
                    .foregroundStyle(TF.stone)
                    .padding(.vertical, 2)
                }
                .buttonStyle(.plain)
                Spacer(minLength: 0)
            }
            if aboutOpen {
                VStack(alignment: .leading, spacing: 4) {
                    ForEach(aboutPoints, id: \.self) { point in
                        Text("· \(point)")
                            .font(.system(size: 12.5))
                            .foregroundStyle(TF.ink2)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .padding(.leading, 2)
            }
        }
        .padding(.horizontal, 14)
    }

    private var tools: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                if let original {
                    chip("原来的列表", icon: "arrow.counterclockwise") {
                        player.replaceQueue(original)
                        self.original = nil
                    }
                }
                chip(editing ? "完成调整" : "调整顺序", icon: editing ? "checkmark" : "arrow.up.arrow.down") {
                    withAnimation(.easeOut(duration: 0.18)) { editing.toggle() }
                }
                chip("仅保留当前曲目", icon: "arrow.down.forward") {
                    if let now = player.current, player.queue.count > 1 {
                        original = player.queue
                        player.replaceQueue([now])
                        editing = false
                    }
                }
                chip("保存当前播放列表", icon: "square.and.arrow.down") {
                    showSave = true
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 2)
        }
    }

    private func chip(_ title: String, icon: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 5) {
                Image(systemName: icon)
                    .font(.system(size: 12, weight: .medium))
                Text(title)
                    .font(.system(size: 13))
                    .lineLimit(1)
            }
            .foregroundStyle(TF.ink)
            .padding(.horizontal, 11)
            .frame(height: 32)
            .background(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(TF.ink.opacity(0.07))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .strokeBorder(TF.ink.opacity(0.14), lineWidth: 0.5)
            )
        }
        .buttonStyle(.plain)
    }

    // MARK: 曲目行

    private func nowRow(_ song: Song) -> some View {
        HStack(spacing: 0) {
            HStack(spacing: 13) {
                ZStack {
                    CoverImage(id: song.cover ?? song.albumId, size: .small, corner: 9)
                        .frame(width: 44, height: 44)
                    if player.isPlaying {
                        TFSpectrum(on: true)
                            .scaleEffect(0.5)
                    }
                }
                VStack(alignment: .leading, spacing: 1) {
                    Text(song.title)
                        .font(.system(size: 16, weight: .medium))
                        .foregroundStyle(TF.stone)
                        .lineLimit(1)
                    Text(song.artist.isEmpty ? "本机" : song.artist)
                        .font(.system(size: 13))
                        .foregroundStyle(TF.ink2)
                        .lineLimit(1)
                }
                Spacer(minLength: 0)
            }
            .frame(minHeight: 60)
            .padding(.leading, 12)
            .contentShape(Rectangle())

            Button {
                player.removeFromQueue(song)
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(TF.ink2)
                    .frame(width: 46, height: 52)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("移出\(song.title)")
        }
        .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(TF.ink.opacity(0.12)))
    }

    private func songRow(_ song: Song, at index: Int) -> some View {
        HStack(spacing: 0) {
            Button {
                guard !editing else { return }
                player.play(song, queue: player.queue)
            } label: {
                HStack(spacing: 13) {
                    CoverImage(id: song.cover ?? song.albumId, size: .small, corner: 9)
                        .frame(width: 44, height: 44)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(song.title)
                            .font(.system(size: 16, weight: .medium))
                            .foregroundStyle(TF.ink)
                            .lineLimit(1)
                        Text(subline(song))
                            .font(.system(size: 13))
                            .foregroundStyle(TF.ink2)
                            .lineLimit(1)
                    }
                    Spacer(minLength: 0)
                }
                .frame(minHeight: 60)
                .padding(.leading, 12)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            if editing {
                orderButton("chevron.up", enabled: index > 0) { move(song, by: -1) }
                orderButton("chevron.down", enabled: index + 1 < upcoming.count) { move(song, by: 1) }
            }

            Button {
                player.removeFromQueue(song)
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(TF.ink2)
                    .frame(width: 46, height: 52)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("移出\(song.title)")
        }
    }

    private func orderButton(_ icon: String, enabled: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(TF.ink2)
                .frame(width: 30, height: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .opacity(enabled ? 1 : 0.3)
    }

    private func subline(_ song: Song) -> String {
        let artist = song.artist.trimmingCharacters(in: .whitespaces)
        let length = tfClock(Double(song.durationMs) / 1000)
        return artist.isEmpty ? length : "\(artist)　\(length)"
    }

    private func move(_ song: Song, by delta: Int) {
        guard let from = player.queue.firstIndex(where: { $0.id == song.id }) else { return }
        let to = from + delta
        guard player.queue.indices.contains(to) else { return }
        withAnimation(.easeOut(duration: 0.18)) {
            player.moveInQueue(IndexSet(integer: from), to: to)
        }
    }
}

/// 把整条队列存成一份歌单。
struct SaveQueueSheet: View {

    @ObservedObject private var player = AudioPlayerManager.shared
    @Environment(\.dismiss) private var dismiss

    @State private var lists: [PlaylistInfo] = []
    @State private var busy: String?
    @State private var errorText: String?

    var body: some View {
        NavigationStack {
            List {
                if let errorText {
                    Text(errorText)
                        .font(.system(size: 13))
                        .foregroundStyle(TF.bad)
                }
                ForEach(lists) { row in
                    Button { Task { await addAll(to: row) } } label: {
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
                            if busy == row.id {
                                ProgressView().tint(TF.ink)
                            }
                        }
                    }
                    .buttonStyle(.plain)
                    .disabled(busy != nil)
                }
            }
            .listStyle(.plain)
            .navigationTitle("保存当前播放列表")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button("取消") { dismiss() }
                }
            }
            .task { await load() }
        }
        .tfScheme()
    }

    private func load() async {
        do {
            let response = try await APIClient.shared.playlistsWeb()
            lists = response.playlists.filter { $0.readOnly != true && $0.kind == nil }
            errorText = nil
        } catch {
            errorText = "歌单没取到：\(error.localizedDescription)"
        }
    }

    private func addAll(to row: PlaylistInfo) async {
        busy = row.id
        defer { busy = nil }
        var failed = 0
        for song in player.queue {
            do {
                let online = player.onlineKey(for: song)
                _ = try await APIClient.shared.addToList(
                    id: row.id,
                    trackId: online == nil ? song.id : nil,
                    online: online,
                    title: song.title,
                    artist: song.artist
                )
            } catch {
                failed += 1
            }
        }
        if failed == 0 {
            dismiss()
        } else {
            errorText = "有 \(failed) 首没加进去"
        }
    }
}

// MARK: - 加入歌单

/// 挑一张能写的歌单，把正在放的这首加进去。
struct AddToPlaylistSheet: View {

    /// 要加的歌；不传就是「正在放的这首」。
    var songs: [Song]? = nil

    @ObservedObject private var player = AudioPlayerManager.shared
    @Environment(\.dismiss) private var dismiss

    @State private var lists: [PlaylistInfo] = []
    @State private var errorText: String?
    @State private var busy: String?

    var body: some View {
        NavigationStack {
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
                            if busy == row.id {
                                ProgressView().tint(TF.ink)
                            }
                        }
                    }
                    .buttonStyle(.plain)
                    .disabled(busy != nil)
                }
            }
            .listStyle(.plain)
            .navigationTitle("加入歌单")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button("取消") { dismiss() }
                }
            }
            .task { await load() }
        }
        .tfScheme()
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
        let targets = songs ?? [player.current].compactMap { $0 }
        guard !targets.isEmpty else { return }
        busy = row.id
        defer { busy = nil }
        var failed = 0
        for song in targets {
            do {
                let online = songs != nil ? player.onlineKey(for: song) : player.currentOnlineKey
                _ = try await APIClient.shared.addToList(
                    id: row.id,
                    trackId: online == nil ? song.id : nil,
                    online: online,
                    title: song.title,
                    artist: song.artist
                )
            } catch {
                failed += 1
            }
        }
        if failed == 0 {
            dismiss()
        } else {
            errorText = "有 \(failed) 首没加进去"
        }
    }
}

// MARK: - 切换输出

/// 把正在放的这一队交给一台音箱或电视接着放。
struct OutputPickerSheet: View {

    @ObservedObject private var player = AudioPlayerManager.shared
    @Environment(\.dismiss) private var dismiss

    @State private var devices: [OutputDevice] = []
    @State private var errorText: String?
    @State private var busy: String?
    /// 设备列表问过没有：没问之前不显示「还没有找到」。
    @State private var loaded = false

    var body: some View {
        NavigationStack {
            List {
                if let errorText {
                    Text(errorText)
                        .font(.system(size: 13))
                        .foregroundStyle(TF.bad)
                }

                Button {
                    dismiss()
                } label: {
                    HStack(spacing: 10) {
                        Image(systemName: "iphone")
                            .font(.system(size: 17, weight: .medium))
                            .foregroundStyle(TF.stone)
                            .frame(width: 28)
                        VStack(alignment: .leading, spacing: 2) {
                            Text("本机")
                                .font(.system(size: 15, weight: .medium))
                                .foregroundStyle(TF.ink)
                            Text("现在就在这台设备上放")
                                .font(.system(size: 12))
                                .foregroundStyle(TF.ink3)
                        }
                        Spacer(minLength: 0)
                        Image(systemName: "checkmark")
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(TF.stone)
                    }
                }
                .buttonStyle(.plain)

                if player.current == nil {
                    Text("先放一首歌，再把它交给音箱或电视接着放。")
                        .font(.system(size: 13))
                        .foregroundStyle(TF.ink3)
                }

                ForEach(devices) { device in
                    Button {
                        Task { await hand(to: device) }
                    } label: {
                        HStack(spacing: 10) {
                            Image(systemName: device.isSpeaker ? "hifispeaker" : "tv")
                                .font(.system(size: 17, weight: .medium))
                                .foregroundStyle(device.online ? TF.ink2 : TF.ink3)
                                .frame(width: 28)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(device.name)
                                    .font(.system(size: 15, weight: .medium))
                                    .foregroundStyle(device.online ? TF.ink : TF.ink3)
                                    .lineLimit(1)
                                Text(device.nowPlayingLine ?? device.statusLine)
                                    .font(.system(size: 12))
                                    .foregroundStyle(TF.ink3)
                                    .lineLimit(1)
                            }
                            Spacer(minLength: 0)
                            if busy == device.id {
                                ProgressView().tint(TF.ink)
                            }
                        }
                    }
                    .buttonStyle(.plain)
                    .disabled(busy != nil || !device.online || player.current == nil)
                }

                if loaded && devices.isEmpty && errorText == nil {
                    Text("还没有找到音箱或电视。")
                        .font(.system(size: 13))
                        .foregroundStyle(TF.ink3)
                }
            }
            .listStyle(.plain)
            .navigationTitle("播放到")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button("完成") { dismiss() }
                }
            }
            .task { await load() }
        }
        .tfScheme()
    }

    private func load() async {
        do {
            devices = try await APIClient.shared.outputs().all
            errorText = nil
        } catch {
            errorText = "设备没取到：\(error.localizedDescription)"
        }
        loaded = true
    }

    private func hand(to device: OutputDevice) async {
        guard let body = player.handoffRequest(to: device) else {
            errorText = "现在没有歌可以交过去"
            return
        }
        busy = device.id
        defer { busy = nil }
        do {
            _ = try await APIClient.shared.handoff(body)
            dismiss()
        } catch {
            errorText = "没交过去：\(error.localizedDescription)"
        }
    }
}

// MARK: - 热评

/// 这首歌的热评。取不到就是空页，不算错误。
struct CommentsSheet: View {

    let items: [CommentItem]
    /// 8.6 服务端实际按哪首翻唱/哪一版取的评（`GET /api/comments` 的 matched/by）。
    var matched: String? = nil
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                if let matched, !matched.isEmpty {
                    Text("评论来源：\(matched)")
                        .font(.system(size: 12))
                        .foregroundStyle(TF.ink3)
                }
                if items.isEmpty {
                    Text("这首歌暂无热评")
                        .font(.system(size: 14))
                        .foregroundStyle(TF.ink3)
                }
                ForEach(items) { item in
                    VStack(alignment: .leading, spacing: 6) {
                        Text(item.text)
                            .font(.system(size: 15))
                            .foregroundStyle(TF.ink)
                        HStack(spacing: 8) {
                            Text(item.user)
                                .font(.system(size: 12))
                                .foregroundStyle(TF.ink3)
                            if let likes = item.likes, likes > 0 {
                                Text("赞 \(likes)")
                                    .font(.system(size: 12))
                                    .foregroundStyle(TF.ink3)
                            }
                        }
                    }
                    .padding(.vertical, 2)
                }
            }
            .listStyle(.plain)
            .navigationTitle("热评")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button("完成") { dismiss() }
                }
            }
        }
        .tfScheme()
    }
}

/// 队列面板里的一行：歌行 + 逐条移除。
struct QueueRow: View {

    let song: Song
    let isCurrent: Bool
    let action: () -> Void
    let onRemove: () -> Void

    var body: some View {
        HStack(spacing: 8) {
            SongRow(song: song, isCurrent: isCurrent, action: action)
            Button(action: onRemove) {
                Image(systemName: "xmark.circle.fill")
                    .font(.system(size: 16))
                    .foregroundStyle(TF.ink3)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("移除")
        }
    }
}


/// 五根跳动的小频谱条（假频谱：纯时间驱动的动画，不接音频数据）。
struct TFSpectrum: View {
    var on: Bool

    var body: some View {
        TimelineView(.animation(minimumInterval: 0.08, paused: !on)) { timeline in
            let t = timeline.date.timeIntervalSinceReferenceDate
            HStack(spacing: 3) {
                ForEach(0..<5, id: \.self) { i in
                    let phase = t * (1.3 + Double(i) * 0.37) + Double(i) * 0.9
                    let h = 5 + abs(sin(phase)) * 15
                    Capsule()
                        .fill(TF.stone.opacity(0.85))
                        .frame(width: 3, height: CGFloat(h))
                }
            }
            .frame(height: 22, alignment: .bottom)
        }
        .frame(height: 22)
    }
}


/// 播放页的水波 + 光球氛围背景：Canvas 画两条缓动水波和一个漂移的柔光球。
struct TFWaterBackdrop: View {
    var on: Bool

    var body: some View {
        TimelineView(.animation(minimumInterval: 0.12, paused: !on)) { timeline in
            Canvas { ctx, size in
                let t = timeline.date.timeIntervalSinceReferenceDate

                // 光球：在中上部缓慢漂移的柔光。
                let ox = size.width * 0.5 + CGFloat(sin(t * 0.22)) * size.width * 0.16
                let oy = size.height * 0.30 + CGFloat(cos(t * 0.18)) * size.height * 0.07
                let orbRect = CGRect(x: ox - 190, y: oy - 190, width: 380, height: 380)
                let orb = GraphicsContext.Shading.radialGradient(
                    Gradient(colors: [TF.ink.opacity(0.10), Color.clear]),
                    center: CGPoint(x: ox, y: oy),
                    startRadius: 10,
                    endRadius: 190
                )
                ctx.fill(Path(ellipseIn: orbRect), with: orb)

                // 两条水波：不同振幅和速度的正弦带。
                let bands: [(CGFloat, CGFloat, Double)] = [(0.62, 9, 0.7), (0.72, 12, 0.45)]
                for (band, amp, speed) in bands {
                    let y0 = size.height * band
                    var p = Path()
                    p.move(to: CGPoint(x: 0, y: y0))
                    var x: CGFloat = 0
                    while x <= size.width {
                        let y = y0 + CGFloat(sin(t * speed + Double(x) * 0.018 + Double(band))) * amp
                        p.addLine(to: CGPoint(x: x, y: y))
                        x += 8
                    }
                    p.addLine(to: CGPoint(x: size.width, y: size.height))
                    p.addLine(to: CGPoint(x: 0, y: size.height))
                    p.closeSubpath()
                    ctx.fill(p, with: .color(TF.ink.opacity(0.045)))
                }
            }
        }
        .ignoresSafeArea()
    }
}


// MARK: - 批次 13：睡眠定时 / 最近播放面板（对齐 PWA 纯听模式的 `Timer` / `Recent`）

private struct SleepTimerSheet: View {

    @ObservedObject private var timer = SleepTimer.shared
    @Environment(\.dismiss) private var dismiss
    private let tick = Timer.publish(every: 1, on: .main, in: .common).autoconnect()
    @State private var now = Date()

    private var minutesLeft: Int {
        guard let until = timer.until else { return 0 }
        return max(1, Int(ceil(until.timeIntervalSince(now) / 60)))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("睡眠定时")
                .font(.system(size: 19, weight: .semibold))
                .foregroundStyle(TF.ink)

            VStack(spacing: 0) {
                if timer.isOn {
                    row(title: "取消定时", detail: "还剩 \(minutesLeft) 分钟") {
                        timer.cancel()
                        dismiss()
                    }
                    Divider().overlay(TF.lineSoft)
                }
                ForEach([15, 30, 45, 60], id: \.self) { minutes in
                    row(title: "\(minutes) 分钟后暂停", detail: nil) {
                        timer.start(minutes: minutes)
                        dismiss()
                    }
                    if minutes != 60 { Divider().overlay(TF.lineSoft) }
                }
            }
            .tfCard(corner: 16)

            Spacer(minLength: 0)
        }
        .padding(20)
        .padding(.top, 16)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .tfSheetChrome()
        .onReceive(tick) { now = $0 }
    }

    private func row(title: String, detail: String?, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 8) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(.system(size: 15, weight: .medium))
                        .foregroundStyle(TF.ink)
                    if let detail {
                        Text(detail)
                            .font(.system(size: 12))
                            .foregroundStyle(TF.ink3)
                    }
                }
                Spacer(minLength: 0)
            }
            .padding(.vertical, 13)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

private struct RecentHistorySheet: View {

    @ObservedObject private var store = HistoryStore.shared
    @ObservedObject private var player = AudioPlayerManager.shared
    @Environment(\.dismiss) private var dismiss
    @State private var confirmClear = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("最近播放")
                    .font(.system(size: 19, weight: .semibold))
                    .foregroundStyle(TF.ink)
                Spacer()
                if !store.items.isEmpty {
                    Button("清空") { confirmClear = true }
                        .font(.system(size: 14))
                        .foregroundStyle(TF.ink2)
                }
            }
            .padding(.horizontal, 20)
            .padding(.top, 24)

            if store.items.isEmpty {
                VStack(spacing: 6) {
                    Text("还没有播放记录")
                        .font(.system(size: 15, weight: .medium))
                        .foregroundStyle(TF.ink)
                    Text("在这台设备上听过的歌会留在这里")
                        .font(.system(size: 13))
                        .foregroundStyle(TF.ink3)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    LazyVStack(spacing: 0) {
                        ForEach(store.items) { entry in
                            SongRow(song: entry.song, isCurrent: player.current?.id == entry.song.id) {
                                player.play(entry.song, queue: store.items.map(\.song))
                                dismiss()
                            }
                        }
                    }
                    .padding(.vertical, 6)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .tfSheetChrome()
        .confirmationDialog("清空最近播放？", isPresented: $confirmClear, titleVisibility: .visible) {
            Button("清空", role: .destructive) { store.clear() }
            Button("取消", role: .cancel) {}
        }
    }
}
