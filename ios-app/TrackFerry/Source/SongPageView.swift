import SwiftUI

// MARK: - 歌曲详情页（批次 3）

/// 歌曲详情：模糊封面背景 + 歌曲概览 + 关联货架。
///
/// 服务端没有 credits 接口（已在 /opt/trackferry-src 全量 grep 确认），
/// 也没有 related/similar 接口，所以「关联」在客户端用本地曲库聚合：
/// 这张专辑的其它歌 / 这位歌手的其它歌。
struct SongPageView: View {

    let song: Song
    var pushed: Bool = false

    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var player = AudioPlayerManager.shared
    @ObservedObject private var store = LibraryStore.shared

    @State private var appeared = false
    @State private var selectedArtist: Artist?
    @State private var selectedAlbum: Album?

    /// 这张专辑里的其它歌（不含自己）。
    private var sameAlbum: [Song] {
        guard let albumId = song.albumId else { return [] }
        return store.songs(ofAlbum: albumId).filter { $0.id != song.id }
    }

    /// 这位歌手的其它歌（不含自己）。
    private var sameArtist: [Song] {
        guard !song.artist.isEmpty else { return [] }
        return store.songs(ofArtist: song.artist).filter { $0.id != song.id }
    }

    private var albumSummary: Album? {
        guard let albumId = song.albumId, let albumName = song.album, !albumName.isEmpty else { return nil }
        let all = store.songs(ofAlbum: albumId)
        let minutes = Int(all.reduce(0) { $0 + $1.durationMs } / 60_000)
        return Album(id: albumId, name: albumName, artist: song.artist, cover: song.cover, tracks: max(all.count, 1), addedMs: nil, year: song.year)
    }

    var body: some View {
        TFNavShell(pushed: pushed) {
            ScrollView(showsIndicators: false) {
                VStack(alignment: .leading, spacing: 18) {
                    // 歌曲概览：大封面 + 歌名歌手。
                    VStack(spacing: 14) {
                        CoverImage(id: song.cover ?? song.albumId, size: .large, corner: 22, find: (song.title, song.artist))
                            .frame(width: 216, height: 216)
                            .shadow(color: .black.opacity(0.4), radius: 22, x: 0, y: 10)

                        VStack(spacing: 4) {
                            Text(song.title)
                                .font(.system(size: 22, weight: .semibold))
                                .foregroundStyle(TF.ink)
                                .multilineTextAlignment(.center)
                                .lineLimit(2)
                            Text(song.artist)
                                .font(.system(size: 15))
                                .foregroundStyle(TF.ink2)
                                .lineLimit(1)
                        }
                    }
                    .frame(maxWidth: .infinity)

                    // 播放与插播。
                    HStack(spacing: 12) {
                        Button {
                            player.play(song, queue: [song])
                        } label: {
                            Label("播放", systemImage: "play.fill")
                                .font(.system(size: 14, weight: .semibold))
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 11)
                                .background(RoundedRectangle(cornerRadius: 16).fill(TF.ink.opacity(0.12)))
                        }
                        .buttonStyle(.plain)

                        Button {
                            player.enqueueNext(.library(song))
                        } label: {
                            Label("插播", systemImage: "text.line.first.and.arrow.forward")
                                .font(.system(size: 14, weight: .semibold))
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 11)
                                .background(RoundedRectangle(cornerRadius: 16).fill(TF.ink.opacity(0.08)))
                        }
                        .buttonStyle(.plain)
                    }

                    // 概览信息格子。
                    overviewGrid

                    // 关联货架。
                    if !sameAlbum.isEmpty {
                        shelf(title: "这张专辑", songs: Array(sameAlbum.prefix(8))) {
                            if let albumSummary { selectedAlbum = albumSummary }
                        }
                    }

                    if !sameArtist.isEmpty {
                        shelf(title: "这位歌手", songs: Array(sameArtist.prefix(8))) {
                            selectedArtist = Artist(name: song.artist, cover: song.cover, tracks: sameArtist.count + 1, albums: nil)
                        }
                    }
                }
                .padding(.horizontal, 18)
                .padding(.top, 10)
                .padding(.bottom, 40)
            }
            .background(blurBackdrop)
            .navigationTitle("歌曲详情")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    TFBackButton(title: "返回") { dismiss() }
                }
            }
            .tfPushItem($selectedAlbum) { album in
                AlbumSongsView(album: album, songs: store.songs(ofAlbum: album.id), pushed: true)
            }
            .tfPushItem($selectedArtist) { artist in
                ArtistSongsView(artist: artist, songs: store.songs(ofArtist: artist.name), pushed: true)
            }
        }
        .tfScheme()
        // 3.5 转场：iOS 16.1 不能自定义 sheet 转场，用出现时的缩放+淡入近似。
        .opacity(appeared ? 1 : 0)
        .scaleEffect(appeared ? 1 : 0.95)
        .onAppear {
            withAnimation(.easeOut(duration: 0.24)) { appeared = true }
        }
    }

    // MARK: 模糊背景

    private var blurBackdrop: some View {
        ZStack {
            TFBackground()
            CoverImage(id: song.cover ?? song.albumId, size: .large, corner: 0)
                .frame(width: 480, height: 480)
                .blur(radius: 90)
                .opacity(0.35)
                .allowsHitTesting(false)
        }
        .ignoresSafeArea()
    }

    // MARK: 概览

    private var overviewGrid: some View {
        let items: [(String, String)] = [
            ("时长", tfClock(Double(song.durationMs) / 1000)),
            ("音质", qualityLine),
            ("大小", song.size.map { String(format: "%.1f MB", Double($0) / 1_048_576) } ?? "—"),
            ("年份", song.year.map { String($0) } ?? "—"),
            ("音轨号", song.trackNo.map { String($0) } ?? "—"),
            ("来源", sourceLabel),
        ]
        return LazyVGrid(columns: [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)], spacing: 10) {
            ForEach(items, id: \.0) { item in
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(item.0)
                        .font(.system(size: 12))
                        .foregroundStyle(TF.ink3)
                    Spacer(minLength: 4)
                    Text(item.1)
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(TF.ink)
                        .lineLimit(1)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 12)
                .tfGlass(corner: 14, stroke: 0.10)
            }
        }
    }

    private var qualityLine: String {
        var parts: [String] = []
        if let format = song.format, !format.isEmpty { parts.append(format.uppercased()) }
        if let bits = song.bits { parts.append("\(bits)bit") }
        if let rate = song.sampleRate { parts.append("\(rate / 1000)k") }
        return parts.isEmpty ? "—" : parts.joined(separator: " · ")
    }

    private var sourceLabel: String {
        switch song.sourceKind {
        case "files": return "本地文件"
        case "feiniu": return "飞牛"
        case "navidrome": return "Navidrome"
        case "jellyfin": return "Jellyfin"
        case "emby": return "Emby"
        default: return song.sourceKind ?? "—"
        }
    }

    // MARK: 关联货架

    private func shelf(title: String, songs: [Song], more: @escaping () -> Void) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            TFSectionHead(title: title, count: "\(songs.count)", more: "看全部", onMore: more)
            LazyVStack(spacing: 0) {
                ForEach(songs) { item in
                    SongRow(song: item, isCurrent: player.current?.id == item.id, showAlbum: false) {
                        player.play(item, queue: songs)
                    }
                }
            }
        }
    }
}
