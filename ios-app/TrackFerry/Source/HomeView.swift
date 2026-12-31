import SwiftUI

/// 「此刻」：首页，也是播放页。
///
/// 没歌时是那张戴耳机的小猫 + 「从曲库或搜索里选一首 / 在本机上听 / 去找歌」；
/// 有歌时换成封面 + 歌名歌手。下面是传输控制、输出设备与音量/均衡器/定时。
struct HomeView: View {

    var onFindSongs: () -> Void
    var onOpenSearch: () -> Void

    @ObservedObject private var player = AudioPlayerManager.shared
    @State private var showQueue = false

    var body: some View {
        VStack(spacing: 0) {
            header

            Spacer(minLength: 8)

            if let song = player.current {
                playing(song)
            } else {
                idle
            }

            Spacer(minLength: 8)

            controls
                .padding(.top, 18)

            foot
                .padding(.top, 18)
                .padding(.bottom, 132)
        }
        .padding(.horizontal, 24)
        .sheet(isPresented: $showQueue) { QueueSheet() }
    }

    // MARK: 顶栏

    private var header: some View {
        HStack(spacing: 10) {
            BrandImage("kitten-mark")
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

    private var idle: some View {
        VStack(spacing: 0) {
            BrandImage("kitten")
                .frame(width: 240, height: 240)

            Text("从曲库或搜索里选一首")
                .font(.system(size: 14))
                .foregroundStyle(TF.ink2)
                .padding(.top, 18)

            Text("在本机上听")
                .font(.system(size: 32, weight: .bold))
                .foregroundStyle(TF.ink)
                .padding(.top, 6)

            Button(action: onFindSongs) {
                Text("去找歌")
                    .font(.system(size: 15))
                    .foregroundStyle(TF.ink)
                    .padding(.top, 14)
                    .overlay(alignment: .bottom) {
                        Rectangle()
                            .fill(TF.ink.opacity(0.5))
                            .frame(height: 1)
                            .offset(y: 3)
                    }
            }
            .buttonStyle(.plain)
            .padding(.top, 4)
        }
    }

    // MARK: 有歌

    private func playing(_ song: Song) -> some View {
        VStack(spacing: 18) {
            CoverImage(id: song.cover ?? song.albumId, size: .large, corner: 18)
                .frame(width: 280, height: 280)
                .shadow(color: .black.opacity(0.45), radius: 24, x: 0, y: 12)

            VStack(spacing: 6) {
                Text(song.title)
                    .font(.system(size: 20, weight: .semibold))
                    .foregroundStyle(TF.ink)
                    .lineLimit(1)
                Text([song.artist, song.album].compactMap { $0 }.joined(separator: " · "))
                    .font(.system(size: 14))
                    .foregroundStyle(TF.ink2)
                    .lineLimit(1)
            }

            progress
        }
    }

    private var progress: some View {
        VStack(spacing: 6) {
            ProgressView(value: player.duration > 0 ? player.position / player.duration : 0)
                .tint(TF.ink)
            HStack {
                Text(time(player.position))
                Spacer()
                Text(time(player.duration))
            }
            .font(.system(size: 11).monospacedDigit())
            .foregroundStyle(TF.ink3)
        }
    }

    // MARK: 控制

    private var controls: some View {
        HStack(spacing: 0) {
            Spacer()

            Button {
                player.repeatMode = player.repeatMode.next
            } label: {
                Image(systemName: player.repeatMode.icon)
                    .font(.system(size: 18, weight: .medium))
                    .foregroundStyle(player.repeatMode == .order ? TF.ink3 : TF.stone)
                    .frame(width: 44, height: 52)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(player.repeatMode.title)

            Button {
                player.previous()
            } label: {
                Image(systemName: "backward.fill")
                    .font(.system(size: 20, weight: .medium))
                    .foregroundStyle(player.hasPrevious ? TF.ink : TF.ink3)
                    .frame(width: 52, height: 52)
            }
            .buttonStyle(.plain)
            .disabled(!player.hasPrevious)
            .accessibilityLabel("上一首")

            Spacer()

            Button {
                player.togglePlayPause()
            } label: {
                ZStack {
                    if player.isBuffering {
                        ProgressView().tint(TF.ink)
                    } else {
                        Image(systemName: player.isPlaying ? "pause.fill" : "play.fill")
                            .font(.system(size: 28, weight: .medium))
                            .foregroundStyle(TF.ink)
                    }
                }
                .frame(width: 72, height: 72)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(player.isPlaying ? "暂停" : "播放")

            Spacer()

            Button {
                player.next()
            } label: {
                Image(systemName: "forward.fill")
                    .font(.system(size: 20, weight: .medium))
                    .foregroundStyle(player.hasNext ? TF.ink : TF.ink3)
                    .frame(width: 52, height: 52)
            }
            .buttonStyle(.plain)
            .disabled(!player.hasNext)
            .accessibilityLabel("下一首")

            Spacer()

            Button {
                showQueue = true
            } label: {
                Image(systemName: "list.bullet")
                    .font(.system(size: 20, weight: .medium))
                    .foregroundStyle(TF.ink2)
                    .frame(width: 52, height: 52)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("播放队列")

            Spacer()
        }
    }

    private var foot: some View {
        HStack(spacing: 18) {
            TFPill(icon: "display", label: "播放到", value: "本机")
            Spacer(minLength: 0)
            // 音量 / 均衡器 / 定时：先占位，阶段 4 接输出设备与播放设置时再接上。
            Image(systemName: "speaker.wave.2")
            Image(systemName: "slider.horizontal.3")
            Image(systemName: "timer")
        }
        .font(.system(size: 18, weight: .medium))
        .foregroundStyle(TF.ink3)
    }

    private func time(_ seconds: Double) -> String {
        guard seconds.isFinite, seconds >= 0 else { return "0:00" }
        let total = Int(seconds)
        return String(format: "%d:%02d", total / 60, total % 60)
    }
}

/// 播放队列：点一行直接跳过去。
struct QueueSheet: View {

    @ObservedObject private var player = AudioPlayerManager.shared
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                ForEach(player.queue) { song in
                    SongRow(song: song, isCurrent: player.current?.id == song.id) {
                        player.play(song, queue: player.queue)
                    }
                }
            }
            .listStyle(.plain)
            .navigationTitle("播放队列")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button("完成") { dismiss() }
                }
            }
        }
        .preferredColorScheme(.dark)
    }
}
