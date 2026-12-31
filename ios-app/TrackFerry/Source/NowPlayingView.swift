import SwiftUI

/// 全屏播放页：封面 / 歌词、进度条拖拽、播放控制。
///
/// 歌词区跟着 `player.currentLineIndex` 走，唱到哪行就滚到哪行并高亮；
/// 点任意一行可以直接跳到那一刻。
struct NowPlayingView: View {

    @ObservedObject private var player = AudioPlayerManager.shared
    @Environment(\.dismiss) private var dismiss

    /// 中间那块是显示封面还是歌词。点一下封面切过去。
    @State private var showLyrics = false
    /// 正在拖进度条：拖的时候不让播放进度反过来改滑块。
    @State private var isScrubbing = false
    @State private var scrubValue: Double = 0

    var body: some View {
        VStack(spacing: 0) {
            topBar

            Spacer(minLength: 8)

            // 中间这块：封面与歌词二选一。
            Group {
                if showLyrics && !player.lyrics.isEmpty {
                    lyricsView
                } else {
                    artwork
                }
            }
            .frame(maxHeight: .infinity)

            Spacer(minLength: 8)

            titleBlock
                .padding(.top, 12)

            progressBar
                .padding(.top, 18)

            controls
                .padding(.top, 20)
                .padding(.bottom, 28)
        }
        .padding(.horizontal, 24)
        .background(Color(.systemBackground).ignoresSafeArea())
        .onAppear {
            scrubValue = player.position
        }
        .onChange(of: player.position) { newValue in
            // 没在拖的时候，滑块跟着播放走。
            if !isScrubbing { scrubValue = newValue }
        }
        .onChange(of: player.current?.id) { _ in
            // 换歌了，滑块回到 0。
            scrubValue = 0
            isScrubbing = false
        }
    }

    // MARK: - 顶栏

    private var topBar: some View {
        HStack {
            Button {
                dismiss()
            } label: {
                Image(systemName: "chevron.down")
                    .font(.title3.weight(.semibold))
                    .frame(width: 44, height: 44)
            }
            .accessibilityLabel("收起")

            Spacer()

            Button {
                withAnimation(.easeInOut(duration: 0.25)) { showLyrics.toggle() }
            } label: {
                Image(systemName: showLyrics ? "photo" : "quote.bubble")
                    .font(.title3)
                    .frame(width: 44, height: 44)
            }
            .disabled(player.lyrics.isEmpty)
            .accessibilityLabel(showLyrics ? "看封面" : "看歌词")
        }
        .padding(.top, 4)
    }

    // MARK: - 封面

    private var artwork: some View {
        CoverImage(id: player.current?.cover ?? player.current?.albumId, size: .large, corner: 22)
            .aspectRatio(1, contentMode: .fit)
            .shadow(color: .black.opacity(0.25), radius: 24, y: 12)
            .onTapGesture {
                guard !player.lyrics.isEmpty else { return }
                withAnimation(.easeInOut(duration: 0.25)) { showLyrics = true }
            }
            .scaleEffect(player.isPlaying ? 1 : 0.94)
            .animation(.spring(response: 0.5, dampingFraction: 0.8), value: player.isPlaying)
    }

    // MARK: - 歌词

    private var lyricsView: some View {
        ScrollViewReader { proxy in
            ScrollView(showsIndicators: false) {
                VStack(alignment: .center, spacing: 16) {
                    ForEach(player.lyrics) { line in
                        Text(line.text.isEmpty ? "♪" : line.text)
                            .font(isCurrent(line) ? .title3.weight(.semibold) : .body)
                            .foregroundStyle(isCurrent(line) ? .primary : .secondary)
                            .multilineTextAlignment(.center)
                            .frame(maxWidth: .infinity)
                            .id(line.id)
                            .contentShape(Rectangle())
                            .onTapGesture {
                                // 点一行直接跳到那一刻。
                                player.seek(to: Double(line.at) / 1000)
                            }
                    }
                }
                .padding(.vertical, 24)
            }
            .onChange(of: player.currentLineIndex) { newValue in
                guard let newValue, player.lyrics.indices.contains(newValue) else { return }
                withAnimation(.easeOut(duration: 0.3)) {
                    proxy.scrollTo(player.lyrics[newValue].id, anchor: .center)
                }
            }
            .onAppear {
                // 刚展开歌词时先滚到当前这一行。
                if let index = player.currentLineIndex, player.lyrics.indices.contains(index) {
                    proxy.scrollTo(player.lyrics[index].id, anchor: .center)
                }
            }
        }
        .mask(
            // 上下边缘淡出，像网页版那样。
            LinearGradient(
                stops: [
                    .init(color: .clear, location: 0),
                    .init(color: .black, location: 0.12),
                    .init(color: .black, location: 0.88),
                    .init(color: .clear, location: 1),
                ],
                startPoint: .top,
                endPoint: .bottom
            )
        )
    }

    private func isCurrent(_ line: LyricLine) -> Bool {
        guard let index = player.currentLineIndex, player.lyrics.indices.contains(index) else { return false }
        return player.lyrics[index].id == line.id
    }

    // MARK: - 标题

    private var titleBlock: some View {
        VStack(spacing: 4) {
            Text(player.current?.title ?? "没在放歌")
                .font(.title3.weight(.semibold))
                .lineLimit(2)
                .multilineTextAlignment(.center)
            Text(subtitle)
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .lineLimit(1)
        }
        .frame(maxWidth: .infinity)
    }

    private var subtitle: String {
        [player.current?.artist, player.current?.album].compactMap { $0 }.joined(separator: " · ")
    }

    // MARK: - 进度条

    private var progressBar: some View {
        VStack(spacing: 4) {
            Slider(
                value: $scrubValue,
                in: 0...max(player.duration, 1),
                onEditingChanged: { editing in
                    isScrubbing = editing
                    // 松手才真正跳，拖的时候只是预览。
                    if !editing { player.seek(to: scrubValue) }
                }
            )
            .disabled(player.current == nil)

            HStack {
                Text(time(isScrubbing ? scrubValue : player.position))
                Spacer()
                Text(time(player.duration))
            }
            .font(.caption.monospacedDigit())
            .foregroundStyle(.secondary)
        }
    }

    private func time(_ seconds: Double) -> String {
        guard seconds.isFinite, seconds >= 0 else { return "0:00" }
        let total = Int(seconds)
        return String(format: "%d:%02d", total / 60, total % 60)
    }

    // MARK: - 控制

    private var controls: some View {
        HStack(spacing: 40) {
            Button {
                player.previous()
            } label: {
                Image(systemName: "backward.fill")
                    .font(.title2)
                    .frame(width: 56, height: 56)
            }
            .disabled(!player.hasPrevious && player.position <= 3)
            .accessibilityLabel("上一首")

            Button {
                player.togglePlayPause()
            } label: {
                ZStack {
                    Circle()
                        .fill(Color.primary)
                        .frame(width: 76, height: 76)
                    if player.isBuffering {
                        ProgressView()
                            .tint(Color(.systemBackground))
                    } else {
                        Image(systemName: player.isPlaying ? "pause.fill" : "play.fill")
                            .font(.system(size: 30, weight: .bold))
                            .foregroundStyle(Color(.systemBackground))
                            .offset(x: player.isPlaying ? 0 : 2)
                    }
                }
            }
            .accessibilityLabel(player.isPlaying ? "暂停" : "播放")

            Button {
                player.next()
            } label: {
                Image(systemName: "forward.fill")
                    .font(.title2)
                    .frame(width: 56, height: 56)
            }
            .disabled(!player.hasNext)
            .accessibilityLabel("下一首")
        }
    }
}

#Preview {
    NowPlayingView()
}
