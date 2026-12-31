import SwiftUI

/// 「歌单」页：封面网格 + 来源筛选 + 找歌单。
///
/// 版式跟 PWA 手机端一致：大标题带数量、副标题、筛选胶囊、「找歌单」搜索框、
/// 三列封面网格（名称 + 「N 首 已同步」）。
struct PlaylistsView: View {

    @ObservedObject private var player = AudioPlayerManager.shared

    @State private var lists: [PlaylistInfo] = []
    @State private var isLoading = false
    @State private var errorText: String?
    @State private var filter: PlaylistFilter = .all
    @State private var keyword = ""
    @State private var opened: PlaylistInfo?

    enum PlaylistFilter: String, CaseIterable {
        case all = "全部歌单"
        case netease = "网易云歌单"
        case local = "本地歌单"
    }

    private var visible: [PlaylistInfo] {
        let byFilter = lists.filter { item in
            switch filter {
            case .all: return true
            case .local: return item.local == true
            case .netease: return item.source == "netease"
            }
        }
        let trimmed = keyword.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty else { return byFilter }
        return byFilter.filter { $0.name.localizedCaseInsensitiveContains(trimmed) }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                TFPill(icon: "display", label: "播放到", value: "本机")

                TFPageTitle(text: "歌单", count: lists.isEmpty ? nil : "\(lists.count) 个")

                Text("点开就是它的曲目。")
                    .font(.system(size: 14))
                    .foregroundStyle(TF.ink2)

                filterRow

                TFSearchField(placeholder: "找歌单", text: $keyword)

                if let errorText {
                    Text(errorText)
                        .font(.system(size: 13))
                        .foregroundStyle(TF.bad)
                }

                if isLoading && lists.isEmpty {
                    ProgressView("正在读取歌单…")
                        .tint(TF.ink)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 40)
                } else {
                    grid
                }
            }
            .padding(.horizontal, 16)
            .padding(.top, 8)
            .padding(.bottom, 150)
        }
        .task {
            if lists.isEmpty { await load() }
        }
        .refreshable { await load() }
        .sheet(item: $opened) { item in
            PlaylistDetailView(info: item)
        }
    }

    private var filterRow: some View {
        HStack(spacing: 18) {
            ForEach(PlaylistFilter.allCases, id: \.self) { item in
                Button {
                    filter = item
                } label: {
                    VStack(spacing: 6) {
                        Text(item.rawValue)
                            .font(.system(size: 15, weight: filter == item ? .semibold : .regular))
                            .foregroundStyle(filter == item ? TF.stone : TF.ink2)
                        Rectangle()
                            .fill(filter == item ? TF.stone : Color.clear)
                            .frame(height: 2)
                    }
                }
                .buttonStyle(.plain)
            }

            Spacer(minLength: 0)

            Button {
                Task { await load() }
            } label: {
                Text("刷新")
                    .font(.system(size: 15))
                    .foregroundStyle(TF.ink2)
            }
            .buttonStyle(.plain)
            .disabled(isLoading)
        }
    }

    private var grid: some View {
        LazyVGrid(
            columns: [GridItem(.flexible(), spacing: 14), GridItem(.flexible(), spacing: 14), GridItem(.flexible(), spacing: 14)],
            spacing: 20
        ) {
            ForEach(visible) { item in
                Button {
                    opened = item
                } label: {
                    VStack(alignment: .leading, spacing: 6) {
                        CoverImage(id: item.coverId, size: .medium, corner: 10)
                            .aspectRatio(1, contentMode: .fit)
                        Text(item.name)
                            .font(.system(size: 14, weight: .medium))
                            .foregroundStyle(TF.ink)
                            .lineLimit(1)
                        Text("\(item.trackCount) 首　已同步")
                            .font(.system(size: 12))
                            .foregroundStyle(TF.ink3)
                            .lineLimit(1)
                    }
                }
                .buttonStyle(.plain)
            }
        }
    }

    private func load() async {
        isLoading = true
        errorText = nil
        do {
            lists = try await APIClient.shared.playlists()
        } catch {
            errorText = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
            if let apiError = error as? APIError, case .unauthorized = apiError {
                APIClient.shared.logout()
                NotificationCenter.default.post(name: .trackFerrySignedOut, object: nil)
            }
        }
        isLoading = false
    }
}

/// 歌单详情：按歌单自己的顺序列出来。
///
/// `entries` 保留了顺序，也保留了线上和暂不可播的条目；只有曲库里的能直接播。
struct PlaylistDetailView: View {

    let info: PlaylistInfo

    @ObservedObject private var player = AudioPlayerManager.shared
    @Environment(\.dismiss) private var dismiss

    @State private var detail: PlaylistDetail?
    @State private var errorText: String?

    private var playable: [Song] {
        (detail?.entries ?? []).compactMap { $0.state == "library" ? $0.track : nil }
    }

    var body: some View {
        NavigationStack {
            List {
                if let detail {
                    Section {
                        HStack(spacing: 14) {
                            CoverImage(id: detail.coverId ?? info.coverId, size: .medium, corner: 12)
                                .frame(width: 84, height: 84)
                            VStack(alignment: .leading, spacing: 4) {
                                Text(detail.name)
                                    .font(.system(size: 17, weight: .semibold))
                                    .foregroundStyle(TF.ink)
                                    .lineLimit(2)
                                Text("\(detail.total) 首")
                                    .font(.system(size: 13))
                                    .foregroundStyle(TF.ink3)
                            }
                        }
                        .padding(.vertical, 4)

                        if !playable.isEmpty {
                            Button {
                                player.play(playable[0], queue: playable)
                            } label: {
                                Label("播放全部", systemImage: "play.fill")
                                    .foregroundStyle(TF.stone)
                            }
                        }
                    }

                    Section {
                        ForEach(Array((detail.entries).enumerated()), id: \.offset) { _, entry in
                            row(entry)
                        }
                    }
                } else if let errorText {
                    Text(errorText)
                        .foregroundStyle(TF.bad)
                } else {
                    HStack {
                        Spacer()
                        ProgressView().tint(TF.ink)
                        Spacer()
                    }
                }
            }
            .listStyle(.plain)
            .navigationTitle(info.name)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button("完成") { dismiss() }
                }
            }
        }
        .preferredColorScheme(.dark)
        .task {
            do {
                detail = try await APIClient.shared.playlist(id: info.guid)
            } catch {
                errorText = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
            }
        }
    }

    @ViewBuilder
    private func row(_ entry: PlaylistEntry) -> some View {
        if let song = entry.track, entry.state == "library" {
            SongRow(song: song, isCurrent: player.current?.id == song.id) {
                player.play(song, queue: playable)
            }
        } else {
            HStack(spacing: 12) {
                CoverImage(id: entry.cover, size: .small, corner: 8)
                    .frame(width: 44, height: 44)
                VStack(alignment: .leading, spacing: 2) {
                    Text(entry.title)
                        .font(.system(size: 15))
                        .foregroundStyle(TF.ink3)
                        .lineLimit(1)
                    Text(subtitle(entry))
                        .font(.system(size: 12))
                        .foregroundStyle(TF.ink3)
                        .lineLimit(1)
                }
                Spacer(minLength: 8)
            }
            .padding(.vertical, 8)
        }
    }

    private func subtitle(_ entry: PlaylistEntry) -> String {
        let tail = entry.state == "online" ? "线上音源" : "暂不可播"
        return [entry.artist, tail].filter { !$0.isEmpty }.joined(separator: " · ")
    }
}
