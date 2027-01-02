import SwiftUI

/// 线上专辑：整张曲目，点一首就从那首开始播整张。
struct OnlineAlbumView: View {

    let source: String
    let id: String
    var fallbackName: String?
    var pushed: Bool = false

    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var player = AudioPlayerManager.shared

    @State private var album: OnlineShelf?
    @State private var songs: [OnlineSaved] = []
    @State private var loading = false
    @State private var errorText: String?

    private var candidates: [OnlineCandidate] { songs.map(OnlineCandidate.init(saved:)) }

    var body: some View {
        TFNavShell(pushed: pushed) {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    if loading && songs.isEmpty {
                        ProgressView("正在读这张专辑…")
                            .tint(TF.ink)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 40)
                    } else if let errorText, songs.isEmpty {
                        Text(errorText)
                            .font(.system(size: 14))
                            .foregroundStyle(TF.bad)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 40)
                    } else {
                        header
                        if let errorText {
                            Text(errorText)
                                .font(.system(size: 13))
                                .foregroundStyle(TF.bad)
                        }
                        LazyVStack(spacing: 0) {
                            ForEach(songs, id: \.key) { song in
                                OnlineCandidateRow(
                                    candidate: OnlineCandidate(saved: song),
                                    isCurrent: player.currentOnlineKey == song.key
                                ) {
                                    let index = songs.firstIndex(where: { $0.key == song.key }) ?? 0
                                    player.play(candidates.map { PlayItem.online($0) }, startAt: index)
                                }
                                if song.key != songs.last?.key {
                                    Divider().overlay(TF.lineSoft)
                                }
                            }
                        }
                    }
                }
                .padding(.horizontal, 16)
                .padding(.top, 8)
                .padding(.bottom, 40)
            }
            .background(TFBackground())
            .navigationBarTitleDisplayMode(.inline)
            .navigationTitle(album?.name ?? fallbackName ?? "专辑")
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    TFBackButton(title: "返回") { dismiss() }
                }
            }
            .task { await load() }
        }
        .tfScheme()
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 14) {
                CoverImage(id: album?.cover, size: .medium, corner: 12)
                    .frame(width: 96, height: 96)
                VStack(alignment: .leading, spacing: 4) {
                    Text(album?.name ?? fallbackName ?? "")
                        .font(.system(size: 18, weight: .semibold))
                        .foregroundStyle(TF.ink)
                        .lineLimit(2)
                    if let subtitle = album?.subtitle, !subtitle.isEmpty {
                        Text(subtitle)
                            .font(.system(size: 13))
                            .foregroundStyle(TF.ink2)
                    }
                    Text("\(songs.count) 首")
                        .font(.system(size: 12))
                        .foregroundStyle(TF.ink3)
                }
                Spacer(minLength: 0)
            }

            if !candidates.isEmpty {
                Button {
                    player.play(candidates.map { PlayItem.online($0) })
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "play.fill")
                            .font(.system(size: 13, weight: .semibold))
                        Text("播放全部")
                            .font(.system(size: 15, weight: .medium))
                    }
                    .foregroundStyle(TF.bg)
                    .frame(maxWidth: .infinity)
                    .frame(height: 46)
                    .background(TF.stone, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                }
                .buttonStyle(.plain)
            }
        }
        .padding(16)
        .background(TF.cardSolid.opacity(0.92), in: RoundedRectangle(cornerRadius: 20, style: .continuous))
    }

    private func load() async {
        loading = true
        errorText = nil
        defer { loading = false }
        do {
            let result = try await APIClient.shared.onlineAlbum(source: source, id: id)
            album = result.album
            songs = result.songs
        } catch {
            errorText = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
        }
    }
}

/// 线上歌手：他的专辑，从最早的排起。
struct OnlineArtistView: View {

    let shelf: OnlineShelf
    var pushed: Bool = false

    @Environment(\.dismiss) private var dismiss

    @State private var albums: [OnlineShelf] = []
    @State private var page = 0
    @State private var more = false
    @State private var loading = false
    @State private var errorText: String?
    @State private var selected: IdentifiedShelf?

    private let columns = [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)]

    var body: some View {
        TFNavShell(pushed: pushed) {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    if let errorText {
                        Text(errorText)
                            .font(.system(size: 13))
                            .foregroundStyle(TF.bad)
                    }
                    if albums.isEmpty && loading {
                        ProgressView("正在读这位歌手的专辑…")
                            .tint(TF.ink)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 40)
                    } else if albums.isEmpty {
                        Text("这位歌手在平台上没读到专辑。")
                            .font(.system(size: 14))
                            .foregroundStyle(TF.ink2)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 40)
                    } else {
                        LazyVGrid(columns: columns, spacing: 16) {
                            ForEach(albums, id: \.identity) { album in
                                Button {
                                    selected = IdentifiedShelf(album)
                                } label: {
                                    VStack(alignment: .leading, spacing: 6) {
                                        CoverImage(id: album.cover, size: .medium, corner: 10)
                                            .aspectRatio(1, contentMode: .fit)
                                        Text(album.name)
                                            .font(.system(size: 14))
                                            .foregroundStyle(TF.ink)
                                            .lineLimit(1)
                                        Text(album.subtitle)
                                            .font(.system(size: 12))
                                            .foregroundStyle(TF.ink3)
                                            .lineLimit(1)
                                    }
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }

                    if more {
                        Button {
                            Task { await loadMore() }
                        } label: {
                            Text(loading ? "正在加载…" : "加载更多")
                                .font(.system(size: 14, weight: .medium))
                                .foregroundStyle(TF.ink)
                                .frame(maxWidth: .infinity)
                                .frame(height: 44)
                                .background(TF.ink.opacity(0.08), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                        }
                        .buttonStyle(.plain)
                        .disabled(loading)
                    }
                }
                .padding(.horizontal, 16)
                .padding(.top, 8)
                .padding(.bottom, 40)
            }
            .background(TFBackground())
            .navigationBarTitleDisplayMode(.inline)
            .navigationTitle(shelf.name)
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    TFBackButton(title: "返回") { dismiss() }
                }
            }
            .task { await loadMore() }
            .tfPushItem($selected) { item in
                OnlineAlbumView(source: item.value.source, id: item.value.id, fallbackName: item.value.name, pushed: true)
            }
        }
        .tfScheme()
    }

    private func loadMore() async {
        guard !loading else { return }
        loading = true
        errorText = nil
        defer { loading = false }
        do {
            let result = try await APIClient.shared.onlineArtistAlbums(source: shelf.source, id: shelf.id, page: page + 1)
            page += 1
            let known = Set(albums.map(\.identity))
            albums.append(contentsOf: result.items.filter { !known.contains($0.identity) })
            more = result.more == true
        } catch {
            errorText = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
            more = false
        }
    }
}

/// `.sheet(item:)` 要 `Identifiable`；`OnlineShelf` 的编号在不同平台会撞，包一层。
struct IdentifiedShelf: Identifiable {
    let value: OnlineShelf
    var id: String { value.identity }

    init(_ value: OnlineShelf) { self.value = value }
}
