import SwiftUI

/// 搜索页（按 PWA `web/src/pages/Search.tsx` 的逻辑重写）。
///
/// 两段式：输入就防抖 160ms 搜曲库（`/api/library/search`，歌带 `near`）；
/// 按回车 / 点词才问在线音源（`/api/library/online`，带各平台应答、分页与 `more`）。
/// 一级「在线音源 / 曲库」，二级「全部 / 歌手 / 专辑 / 歌曲」胶囊带数量、已知 0 时禁用；
/// 在线时可再按「音源」只看一家（同一首歌可能多家都有，按家分开查、分开摆）。
/// 「全部」里歌手横排 3 张卡（横向滑）、专辑封面墙（可折叠，默认摊开最新 20 张）、歌曲（可折叠，默认收着）。
struct SearchView: View {

    /// 从「找其它版本 / 搜这位歌手」带进来的初始词。
    var initialText: String = ""
    /// 批次 26：带词打开的次数（同一个词再点一次也要重新填进去重搜）。
    var openTurn: Int = 0
    /// 批次 28：搜索页现在是不是露在屏幕上（根视图常驻它、只切可见性）。
    /// 隐藏时不抢键盘、不跑初始搜索、不去问书架。
    var active: Bool = true

    @ObservedObject private var player = AudioPlayerManager.shared
    @ObservedObject private var store = LibraryStore.shared

    @State private var keyword = ""
    @State private var recent: [String] = UserDefaults.standard.stringArray(forKey: SearchView.recentKey) ?? []
    /// 8.2 搜索书签：置顶常用的搜索词。
    @State private var bookmarks: [String] = UserDefaults.standard.stringArray(forKey: SearchView.bookmarkKey) ?? []

    // 曲库（输入即搜，防抖）
    @State private var found: LibraryFound?
    @State private var libraryError: String?

    // 在线（按回车 / 点词才问；`askedTurn` 变了就重搜一次）
    @State private var askedQuery = ""
    @State private var askedTurn = 0
    @State private var online: OnlineSearchPage?
    @State private var onlineFor = ""
    @State private var onlineTurn = 0
    @State private var onlineBusy = false
    @State private var onlinePaging = false
    @State private var onlineError: String?

    // 在线专辑书架（选了某一家音源只问那一家）
    @State private var onlineAlbums: ShelfPage?
    @State private var albumsFor = ""
    @State private var albumsBusy = false
    @State private var albumsMoreBusy = false
    @State private var albumsError: String?

    /// 一级：看在线音源还是看曲库。
    @State private var side: Side = .here
    /// 二级：看全部还是只看一类。
    @State private var kind: Kind = .all
    /// 只看一家在线音源；空串是全部。
    @State private var onlySrc = ""

    /// 「全部」里的折叠分组：专辑默认摊开，歌曲默认收着（和 PWA 一样）。
    @State private var albumsOpen = true
    @State private var songsOpen = false

    /// 没输词时摆的曲库歌手（`/api/library/shelf`）。
    @State private var shelfArtists: [Artist] = []

    // 跳转
    @State private var selectedAlbum: Album?
    @State private var selectedArtist: Artist?
    @State private var selectedOnlineArtist: IdentifiedShelf?
    @State private var selectedOnlineAlbum: IdentifiedShelf?
    @State private var showOutputs = false
    /// 在线歌的「…」菜单与「加入歌单」。
    @State private var menuCandidate: IdentifiedCandidate?
    @State private var pendingAddOnline: OnlineCandidate?
    @State private var addingOnline: IdentifiedCandidate?
    @State private var didAppear = false

    private enum Side: String, CaseIterable {
        case online, here
        var title: String { self == .online ? "在线音源" : "曲库" }
    }

    private enum Kind: String, CaseIterable {
        case all, artist, album, song
        var title: String {
            switch self {
            case .all: return "全部"
            case .artist: return "歌手"
            case .album: return "专辑"
            case .song: return "歌曲"
            }
        }
    }

    private static let recentKey = "tf.recentSearch"
    private static let bookmarkKey = "tf.searchBookmarks"
    private static let recentLimit = 12
    private static let few = 8
    // 批次 32：专辑改成一排 3 张（和曲库的专辑网格一样：缝 14、行距 18）。
    private static let albumColumns = [
        GridItem(.flexible(), spacing: 14, alignment: .top),
        GridItem(.flexible(), spacing: 14, alignment: .top),
        GridItem(.flexible(), spacing: 14, alignment: .top),
    ]
    private static let artistColumns = [
        GridItem(.flexible(), spacing: 10),
        GridItem(.flexible(), spacing: 10),
        GridItem(.flexible(), spacing: 10),
    ]

    private var trimmed: String { keyword.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var key: String { trimmed }
    private var here: Bool { side == .here }
    private var fresh: Bool { found?.q == key }
    private var tracks: [Song] { found?.tracks ?? [] }
    private var musicLine: Color { TF.ink.opacity(0.08) }

    // MARK: 键盘与提交

    /// 回车：记住词并问在线；曲库已经搜完且一首都没有时自动切到在线那一栏。
    private func submit() {
        guard !key.isEmpty else { return }
        let wasFresh = fresh
        let hadTracks = !tracks.isEmpty
        ask()
        if wasFresh && !hadTracks { side = .online }
    }

    /// 问在线（同一个词再按一次就是「再搜一次」）。
    private func ask(_ word: String? = nil) {
        let w = (word ?? key).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !w.isEmpty else { return }
        onlySrc = ""
        askedQuery = w
        askedTurn += 1
        rememberWord(w)
    }

    /// 点词：填进搜索框并直接问（最近搜过、书架歌手、搜这位歌手）。
    private func look(_ word: String) {
        keyword = word
        ask(word)
    }

    // MARK: body

    var body: some View {
        NavigationStack {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                header
                searchBox
                if here, let error = libraryError {
                    fieldError(error)
                }
                if key.isEmpty {
                    emptySection
                } else {
                    tabsRow
                    filtersRow
                    if !here && online == nil && !onlineBusy { askOnlineButton }
                    if !here, let error = onlineError { fieldError(error) }
                    resultsArea
                }
            }
            .padding(.horizontal, 16)
            .padding(.top, TFHead.top)
            .padding(.bottom, 150)
        }
        .background(TFBackground())
        // 批次 32：搜索页往上滑时底栏也要收缩（和曲库 / 歌单 / 推入页同一套探针）。
        .background(TFScrollFoldProbe(active: active))
        .tfNavHidden()
        .tfSwipeBack()
        .tfScheme()
        .task(id: key) { await loadLibrary() }
        .task(id: onlineTaskKey) { await loadOnline() }
        .task(id: albumsTaskKey) { await loadOnlineAlbums() }
        .task(id: active) { if active { await loadShelf() } }
        .onAppear {
            guard !didAppear else { return }
            didAppear = true
            if active { applyInitial() }
        }
        .onChange(of: openTurn) { _ in
            if active { applyInitial() }
        }
        .onChange(of: active) { on in
            if on { applyInitial() }
        }
        .tfPushItem($selectedAlbum) { album in
            AlbumSongsView(album: album, songs: store.songs(ofAlbum: album.id), pushed: true, backTitle: "搜索")
        }
        .tfPushItem($selectedArtist) { artist in
            ArtistSongsView(artist: artist, songs: store.songs(ofArtist: artist.name), pushed: true, backTitle: "搜索")
        }
        .tfPushItem($selectedOnlineArtist) { item in
            OnlineArtistView(
                name: item.value.name,
                source: item.value.source,
                // 批次 37：跟搜索卡片的头像保持一致（锁定过的兜底封面优先）。
                fallbackCover: ArtistFaceStore.shared.fallback(name: item.value.name, source: item.value.source, current: item.value.cover) ?? item.value.cover,
                pushed: true
            )
        }
        .tfPushItem($selectedOnlineAlbum) { item in
            OnlineAlbumView(
                name: item.value.name,
                by: item.value.artist ?? "",
                source: item.value.source,
                albumId: item.value.id,
                pushed: true
            )
        }
        .sheet(isPresented: $showOutputs) { OutputPickerSheet() }
        .sheet(item: $menuCandidate, onDismiss: {
            if let next = pendingAddOnline {
                pendingAddOnline = nil
                addingOnline = IdentifiedCandidate(next)
            }
        }) { item in
            onlineMenuSheet(item.value)
        }
        .sheet(item: $addingOnline) { item in
            SearchAddSheet(onlineKey: item.value.key ?? "", title: item.value.title, artist: item.value.artist)
        }
        }
    }

    // MARK: 顶栏与搜索框

    private var header: some View {
        // 批次 32：和曲库 / 歌单 / 更多统一 —— 上行「播放到」胶囊（34pt），下行 30pt「搜索」大标题。
        VStack(alignment: .leading, spacing: TFHead.gap) {
            HStack(spacing: 8) {
                TFPill(icon: "display", label: "播放到", value: "本机") {
                    showOutputs = true
                }
                Spacer(minLength: 0)
            }
            .frame(height: TFHead.bar)

            TFPageTitle(text: "搜索")
        }
    }

    /// 带词打开：PWA 的 `lookFor` —— 填词、直接在线搜、落在在线那一栏。
    private func applyInitial() {
        let text = initialText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        keyword = text
        askedQuery = text
        askedTurn += 1
        side = .online
    }

    private var searchBox: some View {
        HStack(spacing: 10) {
            // 批次 33：打开搜索页默认不弹键盘（不自动聚焦），点输入框再弹。
            TFSearchField(
                placeholder: "歌名、歌手、专辑",
                text: $keyword
            ) {
                submit()
            }
            // 8.2 把当前词收进书签。
            Button {
                toggleBookmark()
            } label: {
                Image(systemName: bookmarks.contains(keyword.trimmingCharacters(in: .whitespaces)) ? "star.fill" : "star")
                    .font(.system(size: 16, weight: .medium))
                    .foregroundStyle(TF.ink2)
                    .frame(width: 36, height: 36)
                    .background(TF.ink.opacity(0.08), in: Circle())
            }
            .buttonStyle(.plain)
            .disabled(keyword.trimmingCharacters(in: .whitespaces).isEmpty)
            .accessibilityLabel("收藏这个搜索词")
        }
    }

    private func fieldError(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 13))
            .foregroundStyle(TF.bad)
    }

    // MARK: 空词：最近搜过 + 书架歌手

    @ViewBuilder
    private var emptySection: some View {
        if !bookmarks.isEmpty {
            sectionHead("书签") {
                Button {
                    bookmarks = []
                    UserDefaults.standard.removeObject(forKey: Self.bookmarkKey)
                } label: {
                    clearLabel("清空")
                }
                .buttonStyle(.plain)
            }
            FlowChips(words: bookmarks) { word in
                look(word)
            } onDelete: { word in
                bookmarks.removeAll { $0 == word }
                UserDefaults.standard.set(bookmarks, forKey: Self.bookmarkKey)
            }
        }

        if !recent.isEmpty {
            sectionHead("最近搜过") {
                Button {
                    recent = []
                    UserDefaults.standard.removeObject(forKey: Self.recentKey)
                } label: {
                    clearLabel("清空")
                }
                .buttonStyle(.plain)
            }
            FlowChips(words: recent) { word in
                look(word)
            } onDelete: { word in
                recent.removeAll { $0 == word }
                UserDefaults.standard.set(recent, forKey: Self.recentKey)
            }
        }

        if !shelfArtists.isEmpty {
            Text("歌手")
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(TF.ink)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(alignment: .top, spacing: 16) {
                    ForEach(Array(shelfArtists.prefix(12))) { artist in
                        Button {
                            look(artist.name)
                        } label: {
                            VStack(spacing: 6) {
                                CoverImage(id: artist.cover, size: .medium, corner: 36)
                                    .frame(width: 72, height: 72)
                                Text(artist.name)
                                    .font(.system(size: 13))
                                    .foregroundStyle(TF.ink)
                                    .lineLimit(1)
                                    .frame(width: 72)
                            }
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 2)
            }
        }

        if recent.isEmpty && bookmarks.isEmpty {
            Text("搜到后点一下就放。")
                .font(.system(size: 14))
                .foregroundStyle(TF.ink2)
        }
    }

    private func sectionHead<Accessory: View>(_ title: String, @ViewBuilder accessory: () -> Accessory) -> some View {
        HStack {
            Text(title)
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(TF.ink)
            Spacer(minLength: 8)
            accessory()
        }
    }

    private func clearLabel(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 13))
            .foregroundStyle(TF.ink3)
            .padding(.vertical, 8)
            .padding(.leading, 14)
            .contentShape(Rectangle())
    }

    // MARK: 一级 / 二级切换

    private var onlineCountLabel: String? {
        guard online != nil else { return nil }
        let more = online?.more == true
        return "\(onlineSongs.count)\(more ? "+" : "")"
    }

    private var libraryCountLabel: String? {
        guard fresh else { return nil }
        return "\(tracks.count)\(tracks.count == 200 ? "+" : "")"
    }

    private var tabsRow: some View {
        // PWA `.search-tabs`：46pt 高、底边一条细分隔线、选中那颗 2.5pt 石色下划线。
        HStack(spacing: 0) {
            tabButton(
                title: Side.online.title,
                selected: side == .online,
                busy: onlineBusy,
                count: onlineCountLabel
            ) {
                switchTo(.online)
            }
            tabButton(
                title: Side.here.title,
                selected: side == .here,
                busy: false,
                count: libraryCountLabel
            ) {
                side = .here
            }
            Spacer(minLength: 0)
        }
        .frame(height: 46)
        .overlay(alignment: .bottom) {
            Rectangle()
                .fill(TF.ink.opacity(0.10))
                .frame(height: 1)
        }
    }

    private func tabButton(title: String, selected: Bool, busy: Bool, count: String?, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 6) {
                Text(title)
                    .font(.system(size: 15.5, weight: selected ? .semibold : .medium))
                if busy {
                    ProgressView()
                        .controlSize(.mini)
                        .tint(TF.ink3)
                } else if let count, !count.isEmpty {
                    Text(count)
                        .font(.system(size: 12.5, weight: .medium))
                        .opacity(0.6)
                }
            }
            .foregroundStyle(selected ? TF.ink : TF.ink.opacity(0.5))
            .padding(.horizontal, 2)
            .frame(height: 46)
            .overlay(alignment: .bottom) {
                if selected {
                    Capsule()
                        .fill(TF.stone)
                        .frame(height: 2.5)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .padding(.trailing, 26)
    }

    private func switchTo(_ target: Side) {
        side = target
        if target == .online && online == nil && !onlineBusy {
            ask()
        }
    }

    /// 在线那一家音源选谁（PWA 搜索页里它和四颗内容胶囊同在一个扁平分段容器里，不是独立胶囊）。
    private var sourceSelect: some View {
        Menu {
            Button {
                onlySrc = ""
            } label: {
                if only.isEmpty { Label("全部音源", systemImage: "checkmark") } else { Text("全部音源") }
            }
            ForEach(answering, id: \.self) { src in
                Button {
                    onlySrc = src
                } label: {
                    if only == src {
                        Label(tfSourceLabel(src), systemImage: "checkmark")
                    } else {
                        Text(tfSourceLabel(src))
                    }
                }
            }
        } label: {
            HStack(spacing: 3) {
                Text(only.isEmpty ? "全部音源" : tfSourceLabel(only))
                    .font(.system(size: 13))
                    .lineLimit(1)
                Image(systemName: "chevron.down")
                    .font(.system(size: 9, weight: .semibold))
                    .foregroundStyle(TF.ink3)
            }
            .foregroundStyle(TF.ink2)
            .padding(.horizontal, 11)
            .frame(height: 32)
            .contentShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        }
        .accessibilityLabel("只看哪个音源")
    }

    private var filtersRow: some View {
        // PWA 手机版 `.search-filters`：一整条浅底圆角容器，四颗内容胶囊 + 「全部音源」下拉同排。
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 0) {
                HStack(spacing: 0) {
                    ForEach(Kind.allCases, id: \.self) { item in
                        kindChip(item)
                    }
                }
                if !here, online != nil, !answering.isEmpty {
                    sourceSelect
                }
            }
            .padding(3)
            .background(TF.ink.opacity(0.08), in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        }
    }

    private func kindNumber(_ item: Kind) -> Int? {
        switch item {
        case .all: return nil
        case .song:
            return here ? tracks.count : pool.count
        case .artist:
            return here ? libSingers.count : onlineSingers.count
        case .album:
            return here ? libAlbums.count : (onlineAlbums?.total ?? 0)
        }
    }

    private func kindKnown(_ item: Kind) -> Bool {
        switch item {
        case .all: return here ? fresh : online != nil
        case .song: return here ? fresh : online != nil
        case .artist: return here ? fresh : online != nil
        case .album: return here ? fresh : onlineAlbums != nil
        }
    }

    private func kindChip(_ item: Kind) -> some View {
        let n = kindNumber(item)
        let known = kindKnown(item)
        let selected = kind == item
        let disabled = !selected && known && (n ?? 0) == 0
        return Button {
            withAnimation(.easeOut(duration: 0.16)) { kind = item }
        } label: {
            // PWA 搜索页隐藏胶囊上的数字（`.shell.at-search ... button small { display:none }`）。
            Text(item.title)
                .font(.system(size: 13, weight: .regular))
                .foregroundStyle(selected ? TF.ink : TF.ink2)
                .padding(.horizontal, 11)
                .frame(height: 32)
                .background(
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .fill(selected ? TF.ink.opacity(0.14) : Color.clear)
                )
                .opacity(disabled ? 0.45 : 1)
                .contentShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        }
        .buttonStyle(.plain)
        .disabled(disabled)
    }

    private func kindCountText(_ item: Kind, _ n: Int) -> String {
        guard item == .song else { return "\(n)" }
        let more = here ? (tracks.count == 200) : (online?.more == true)
        return "\(n)\(more ? "+" : "")"
    }

    private var askOnlineButton: some View {
        Button {
            ask()
        } label: {
            Text(onlineError != nil ? "再搜一次" : "在线搜“\(key)”")
                .font(.system(size: 14, weight: .medium))
                .foregroundStyle(TF.ink)
                .frame(maxWidth: .infinity)
                .frame(height: 44)
                .background(musicLine, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    // MARK: 结果区

    private var loadingNow: Bool {
        here ? (found == nil && libraryError == nil) : onlineBusy
    }

    @ViewBuilder
    private var resultsArea: some View {
        switch kind {
        case .all:
            singerSectionAll
            albumsFold
            songsFold
        case .song:
            songsSection
        case .artist:
            artistSection
        case .album:
            albumSection
        }
        if !here && !onlineBusy && !(online?.downList ?? []).isEmpty {
            downNote
        }
    }

    // MARK: 歌手

    private var allSingers: [SingerCard] {
        if here {
            return libSingers.map { artist in
                SingerCard(
                    id: "here\u{0}" + artist.name,
                    name: artist.name,
                    cover: artist.cover,
                    sub: artist.tracks > 0 ? "歌手 · \(artist.tracks) 首" : "歌手",
                    card: artist.tracks > 0 ? "\(artist.tracks) 首" : "",
                    artist: artist,
                    shelf: nil
                )
            }
        }
        return onlineSingers.map { item in
            let label = tfSourceLabel(item.source)
            let shelf = OnlineShelf(
                kind: "artist",
                id: item.name,
                source: item.source,
                origin: nil,
                name: item.name,
                artist: nil,
                cover: item.cover,
                songs: item.songs,
                albums: nil,
                releasedMs: nil,
                albumType: nil,
                subType: nil
            )
            return SingerCard(
                id: "online\u{0}" + item.source + "\u{0}" + item.name,
                name: item.name,
                cover: item.cover,
                sub: ["歌手", label, "\(item.songs) 首"].filter { !$0.isEmpty }.joined(separator: " · "),
                card: [label, "\(item.songs) 首"].filter { !$0.isEmpty }.joined(separator: " · "),
                artist: nil,
                shelf: shelf
            )
        }
    }

    private var totalArtistCount: Int {
        here ? libSingers.count : onlineSingers.count
    }

    @ViewBuilder
    private var singerSectionAll: some View {
        let cards = allSingers
        if !cards.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                sectionHead("歌手") {
                    if totalArtistCount > 3 {
                        Button {
                            withAnimation(.easeOut(duration: 0.16)) { kind = .artist }
                        } label: {
                            moreLabel("看全部")
                        }
                        .buttonStyle(.plain)
                    }
                }
                // PWA `.hit-artists`：一排横向滑的卡片（每张 96–124pt 宽），不再挤成三列网格。
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(alignment: .top, spacing: 14) {
                        ForEach(Array(cards.prefix(3))) { card in
                            artistCardView(card)
                        }
                    }
                    .padding(.horizontal, 2)
                    .padding(.vertical, 2)
                }
            }
        }
    }

    private func artistCardView(_ card: SingerCard) -> some View {
        Button {
            openSinger(card)
        } label: {
            VStack(spacing: 2) {
                ArtistFaceView(
                    name: card.name,
                    source: card.shelf?.source,
                    fallback: card.cover,
                    size: 76
                )
                .padding(.bottom, 7)
                Text(card.name)
                    .font(.system(size: 14.5, weight: .semibold))
                    .foregroundStyle(TF.ink)
                    .lineLimit(1)
                if !card.card.isEmpty {
                    Text(card.card)
                        .font(.system(size: 11.5))
                        .foregroundStyle(TF.ink3)
                        .lineLimit(2)
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .frame(width: 116)
            .padding(.top, 4)
            .padding(.bottom, 6)
        }
        .buttonStyle(.plain)
    }

    private func artistRow(_ card: SingerCard) -> some View {
        Button {
            openSinger(card)
        } label: {
            HStack(spacing: 14) {
                ArtistFaceView(
                    name: card.name,
                    source: card.shelf?.source,
                    fallback: card.cover,
                    size: 50
                )
                VStack(alignment: .leading, spacing: 2) {
                    Text(card.name)
                        .font(.system(size: 15, weight: .medium))
                        .foregroundStyle(TF.ink)
                        .lineLimit(1)
                    Text(card.sub)
                        .font(.system(size: 12))
                        .foregroundStyle(TF.ink3)
                        .lineLimit(1)
                }
                Spacer(minLength: 8)
                Image(systemName: "chevron.right")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(TF.ink3)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 8)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func openSinger(_ card: SingerCard) {
        if let artist = card.artist {
            tfPushNow($selectedArtist, artist)
        } else if let shelf = card.shelf {
            tfPushNow($selectedOnlineArtist, IdentifiedShelf(shelf))
        }
    }

    private var artistSection: some View {
        let cards = allSingers
        let ready = here ? fresh : checkOnlineReady()
        return VStack(alignment: .leading, spacing: 6) {
            Text("歌手")
                .font(.system(size: 19, weight: .semibold))
                .foregroundStyle(TF.ink)
            if loadingNow {
                loadingView
            } else if ready && cards.isEmpty {
                emptyNote("\(here ? "曲库里" : "在线")没有名字带“\(key)”的歌手。")
            } else {
                LazyVStack(spacing: 0) {
                    ForEach(cards) { card in
                        artistRow(card)
                    }
                }
            }
        }
    }

    private func checkOnlineReady() -> Bool {
        here ? fresh : online != nil
    }

    // MARK: 专辑

    private var allAlbumCards: [AlbumCard] {
        if here {
            return libAlbums.map { album in
                AlbumCard(
                    id: album.id,
                    name: album.name,
                    artist: album.artist,
                    cover: album.cover,
                    source: nil,
                    albumId: nil,
                    releasedMs: nil,
                    year: album.year,
                    songs: album.tracks,
                    online: false,
                    libraryAlbum: album,
                    shelf: nil
                )
            }
        }
        return onlineAlbumItems.map { shelf in
            AlbumCard(
                id: shelf.identity,
                name: shelf.name,
                artist: shelf.artist ?? "",
                cover: shelf.cover,
                source: shelf.source,
                albumId: shelf.id,
                releasedMs: shelf.releasedMs,
                year: nil,
                songs: shelf.songs,
                online: true,
                libraryAlbum: nil,
                shelf: shelf
            )
        }
    }

    /// 在线专辑按「新到旧」摆，没有日子按年份；「全部」只摆最新的 20 张。
    private var albumsNewest: [AlbumCard] {
        allAlbumCards.sorted { a, b in
            let ra = a.releasedMs ?? 0
            let rb = b.releasedMs ?? 0
            if ra != rb { return ra > rb }
            return (a.year ?? 0) > (b.year ?? 0)
        }
    }

    private func albumTile(_ card: AlbumCard) -> some View {
        Button {
            openAlbum(card)
        } label: {
            VStack(alignment: .leading, spacing: 6) {
                CoverImage(id: card.cover ?? card.albumId ?? card.id, size: .medium, corner: 10)
                    .aspectRatio(1, contentMode: .fit)
                    .overlay(alignment: .topTrailing) {
                        // PWA `.tile-src`：黑 55% 圆角 8 的角标、16px 图标、距角 7px。
                        if card.online, let src = card.source {
                            SourceIconView(platform: src, size: 16)
                                .padding(3)
                                .background(Color.black.opacity(0.55), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                                .padding(7)
                        }
                    }
                Text(card.name)
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(TF.ink)
                    .lineLimit(1)
                Text(card.subtitle)
                    .font(.system(size: 12))
                    .foregroundStyle(TF.ink3)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
                    .multilineTextAlignment(.leading)
            }
        }
        .buttonStyle(.plain)
    }

    private func openAlbum(_ card: AlbumCard) {
        if let album = card.libraryAlbum {
            tfPushNow($selectedAlbum, album)
        } else if let shelf = card.shelf {
            tfPushNow($selectedOnlineAlbum, IdentifiedShelf(shelf))
        }
    }

    private func moreLabel(_ text: String) -> some View {
        HStack(spacing: 4) {
            Text(text)
                .font(.system(size: 13))
            Image(systemName: "chevron.right")
                .font(.system(size: 9, weight: .semibold))
        }
        .foregroundStyle(TF.ink3)
        .padding(.vertical, 8)
        .padding(.leading, 14)
        .contentShape(Rectangle())
    }

    /// 专辑这一组的总数：在线的取平台说的总数（`onlineAlbums.total`，含没翻完的页）。
    private var totalAlbumCount: Int {
        here ? libAlbums.count : (onlineAlbums?.total ?? allAlbumCards.count)
    }

    @ViewBuilder
    private var albumsFold: some View {
        let cards = albumsNewest
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 6) {
                TFFoldHead(title: "专辑", count: totalAlbumCount, open: $albumsOpen)
                Spacer(minLength: 8)
                if totalAlbumCount > 0 {
                    Button {
                        withAnimation(.easeOut(duration: 0.16)) { kind = .album }
                    } label: {
                        moreLabel("看全部")
                    }
                    .buttonStyle(.plain)
                }
            }
            if albumsOpen {
                if loadingNow {
                    loadingView
                } else {
                    LazyVGrid(columns: Self.albumColumns, spacing: 18) {
                        ForEach(Array(cards.prefix(20))) { card in
                            albumTile(card)
                        }
                    }
                }
            }
        }
    }

    @ViewBuilder
    private var albumSection: some View {
        let cards = allAlbumCards
        let shelfReady = here ? fresh : (onlineAlbums != nil)
        VStack(alignment: .leading, spacing: 8) {
            Text("专辑")
                .font(.system(size: 19, weight: .semibold))
                .foregroundStyle(TF.ink)
            if !here && albumsBusy && onlineAlbums == nil {
                loadingView
            }
            if !here, let error = albumsError {
                fieldError(error)
            }
            if shelfReady && cards.isEmpty {
                emptyNote("\(here ? "曲库里" : "在线")没有名字带“\(key)”的专辑。")
            }
            LazyVGrid(columns: Self.albumColumns, spacing: 18) {
                ForEach(cards) { card in
                    albumTile(card)
                }
            }
            if !here && onlineAlbums?.more == true {
                Button {
                    Task { await loadMoreAlbums() }
                } label: {
                    HStack(spacing: 6) {
                        if albumsMoreBusy {
                            ProgressView().controlSize(.mini).tint(TF.ink)
                            Text("正在加载")
                                .font(.system(size: 14, weight: .medium))
                        } else {
                            Text("加载更多")
                                .font(.system(size: 14, weight: .medium))
                        }
                    }
                    .foregroundStyle(TF.ink)
                    .frame(maxWidth: .infinity)
                    .frame(height: 44)
                    .background(musicLine, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(albumsMoreBusy)
            }
        }
    }

    // MARK: 歌曲

    private var librarySongCountLabel: String {
        let n = tracks.count
        return (n > 60 || n == 200) ? "60+" : "\(n)"
    }

    private var onlineSongCountLabel: String {
        let n = pool.count
        return (n > 60 || online?.more == true) ? "60+" : "\(n)"
    }

    @ViewBuilder
    private var songsFold: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 6) {
                TFFoldHead(
                    title: "歌曲",
                    count: 0,
                    countLabel: here ? librarySongCountLabel : onlineSongCountLabel,
                    open: $songsOpen
                )
                Spacer(minLength: 8)
                if !(here ? tracks.isEmpty : pool.isEmpty) {
                    Button {
                        withAnimation(.easeOut(duration: 0.16)) { kind = .song }
                    } label: {
                        moreLabel("看全部")
                    }
                    .buttonStyle(.plain)
                }
            }
            if songsOpen {
                if loadingNow {
                    loadingView
                } else if here {
                    librarySongList(Array(tracks.prefix(Self.few)), all: tracks)
                } else {
                    onlineSongList(Array(pool.prefix(Self.few)), all: pool)
                }
            }
        }
    }

    @ViewBuilder
    private var songsSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("歌曲")
                .font(.system(size: 19, weight: .semibold))
                .foregroundStyle(TF.ink)
            if here && fresh && nearHit {
                Text("曲库里没有“\(key)”，下面是差一个字的，看看是不是要找的")
                    .font(.system(size: 13))
                    .foregroundStyle(TF.ink2)
            }
            if loadingNow {
                loadingView
            } else if here {
                if tracks.isEmpty {
                    if fresh {
                        VStack(spacing: 12) {
                            Text("曲库里没有“\(key)”")
                                .font(.system(size: 14))
                                .foregroundStyle(TF.ink2)
                            Button {
                                switchTo(.online)
                            } label: {
                                Text("在线找")
                                    .font(.system(size: 14, weight: .medium))
                                    .foregroundStyle(TF.ink)
                                    .padding(.horizontal, 18)
                                    .frame(height: 40)
                                    .background(musicLine, in: Capsule())
                                    .contentShape(Capsule())
                            }
                            .buttonStyle(.plain)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 24)
                    }
                } else {
                    librarySongList(tracks, all: tracks)
                }
            } else {
                if pool.isEmpty {
                    if online != nil {
                        emptyNote("在线音源也没有找到。")
                    }
                } else {
                    onlineSongList(pool, all: pool)
                }
            }
            if !here, online?.more == true {
                Button {
                    Task { await loadMoreOnline() }
                } label: {
                    HStack(spacing: 6) {
                        if onlinePaging {
                            ProgressView().controlSize(.mini).tint(TF.ink)
                            Text("正在加载")
                                .font(.system(size: 14, weight: .medium))
                        } else {
                            Text("加载更多")
                                .font(.system(size: 14, weight: .medium))
                        }
                    }
                    .foregroundStyle(TF.ink)
                    .frame(maxWidth: .infinity)
                    .frame(height: 44)
                    .background(musicLine, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(onlinePaging)
            }
        }
    }

    private func librarySongList(_ songs: [Song], all: [Song]) -> some View {
        LazyVStack(spacing: 0) {
            ForEach(songs, id: \.id) { song in
                libraryRow(song, all: all)
            }
        }
    }

    private func onlineSongList(_ songs: [OnlineCandidate], all: [OnlineCandidate]) -> some View {
        LazyVStack(spacing: 0) {
            ForEach(songs) { candidate in
                onlineRow(candidate, all: all)
            }
        }
    }

    private func libraryRow(_ song: Song, all: [Song]) -> some View {
        let isCurrent = player.current?.id == song.id && player.currentOnlineKey == nil
        return HStack(spacing: 0) {
            Button {
                playLibrary(song, all: all)
            } label: {
                HStack(spacing: 12) {
                    CoverImage(id: song.cover ?? song.albumId, size: .small, corner: 8, find: (song.title, song.artist))
                        .frame(width: 44, height: 44)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(song.title)
                            .font(.system(size: 15, weight: .medium))
                            .foregroundStyle(isCurrent ? TF.stone : TF.ink)
                            .lineLimit(1)
                        Text(librarySubtitle(song))
                            .font(.system(size: 12))
                            .foregroundStyle(TF.ink3)
                            .lineLimit(1)
                    }
                    Spacer(minLength: 8)
                    if isCurrent {
                        Image(systemName: "waveform")
                            .font(.system(size: 13))
                            .foregroundStyle(TF.stone)
                    }
                }
                .padding(.leading, 16)
                .padding(.vertical, 8)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            if let format = song.format, !format.isEmpty {
                Text(format.uppercased())
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(TF.ink3)
                    .padding(.horizontal, 6)
                    .frame(height: 20)
                    .background(musicLine, in: Capsule())
            }
            SongMenuButton(song: song, inQueue: all)
                .padding(.leading, 2)
                .padding(.trailing, 6)
        }
    }

    private func librarySubtitle(_ song: Song) -> String {
        let artist = tfSearchPeople(song.artist).joined(separator: " / ")
        let artistText = artist.isEmpty ? "没有歌手信息" : artist
        return [artistText, song.album ?? ""].filter { !$0.isEmpty }.joined(separator: "　")
    }

    private func onlineSubtitle(_ candidate: OnlineCandidate) -> String {
        let artist = tfSearchPeople(candidate.artist).joined(separator: " / ")
        let artistText = artist.isEmpty ? "没有歌手信息" : artist
        let note: String
        if candidate.dead != nil {
            note = "放不了"
        } else if candidate.restricted == true {
            note = "要会员"
        } else {
            note = candidate.note ?? ""
        }
        return [artistText, candidate.album ?? "", note].filter { !$0.isEmpty }.joined(separator: "　")
    }

    private func onlineRow(_ candidate: OnlineCandidate, all: [OnlineCandidate]) -> some View {
        let locked = candidate.restricted == true || candidate.dead != nil
        let isCurrent = player.currentOnlineKey != nil && player.currentOnlineKey == candidate.key
        return HStack(spacing: 0) {
            Button {
                playOnline(candidate, all: all)
            } label: {
                HStack(spacing: 12) {
                    Group {
                        if let cover = candidate.cover, !cover.isEmpty {
                            CoverImage(id: cover, size: .small, corner: 8)
                        } else {
                            SourceIconView(platform: candidate.source, size: 26)
                        }
                    }
                    .frame(width: 44, height: 44)
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 2) {
                            Text(candidate.title)
                                .font(.system(size: 15, weight: .medium))
                                .foregroundStyle(isCurrent ? TF.stone : TF.ink)
                                .lineLimit(1)
                            if let also = candidate.also, !also.isEmpty {
                                Text("（\(also)）")
                                    .font(.system(size: 12))
                                    .foregroundStyle(TF.ink3)
                                    .lineLimit(1)
                            }
                        }
                        Text(onlineSubtitle(candidate))
                            .font(.system(size: 12))
                            .foregroundStyle(TF.ink3)
                            .lineLimit(1)
                    }
                    Spacer(minLength: 8)
                    if isCurrent {
                        Image(systemName: "waveform")
                            .font(.system(size: 13))
                            .foregroundStyle(TF.stone)
                    }
                }
                .padding(.leading, 16)
                .padding(.vertical, 8)
                .opacity(locked ? 0.5 : 1)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(locked || (candidate.key ?? "").isEmpty)
            Text(tfSourceLabel(candidate.source))
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(TF.ink3)
                .padding(.horizontal, 6)
                .frame(height: 20)
                .background(musicLine, in: Capsule())
            if !locked {
                Button {
                    menuCandidate = IdentifiedCandidate(candidate)
                } label: {
                    Image(systemName: "ellipsis")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(TF.ink3)
                        .frame(width: 34, height: 34)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .padding(.trailing, 4)
            } else {
                Spacer().frame(width: 12)
            }
        }
    }

    private var loadingView: some View {
        ProgressView()
            .tint(TF.ink)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 32)
    }

    private func emptyNote(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 14))
            .foregroundStyle(TF.ink2)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.vertical, 12)
    }

    private var downNote: some View {
        HStack(spacing: 6) {
            Text("\((online?.downList ?? []).map { tfSourceLabel($0.source) }.joined(separator: "、"))这次没有回应。")
                .font(.system(size: 13))
                .foregroundStyle(TF.ink2)
            Button {
                ask()
            } label: {
                Text("再搜一次")
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(TF.ink)
                    .padding(.vertical, 6)
                    .padding(.horizontal, 8)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            Spacer(minLength: 0)
        }
    }

    // MARK: 在线歌的「…」菜单

    private func onlineMenuSheet(_ candidate: OnlineCandidate) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Capsule()
                .fill(TF.ink.opacity(0.22))
                .frame(width: 38, height: 5)
                .frame(maxWidth: .infinity)
                .padding(.top, 8)

            VStack(alignment: .leading, spacing: 4) {
                Text(candidate.title)
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(TF.ink)
                    .lineLimit(2)
                Text(menuSubtitle(candidate))
                    .font(.system(size: 13))
                    .foregroundStyle(TF.ink2)
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 20)
            .padding(.top, 14)
            .padding(.bottom, 12)

            HStack(spacing: 10) {
                Button {
                    player.play(online: candidate, queue: nil)
                    menuCandidate = nil
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "play.fill")
                            .font(.system(size: 12, weight: .semibold))
                        Text("现在放")
                            .font(.system(size: 15, weight: .semibold))
                    }
                    .foregroundStyle(TF.bg)
                    .frame(maxWidth: .infinity)
                    .frame(height: 50)
                    .background(TF.ink, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                }
                .buttonStyle(.plain)

                Button {
                    player.enqueueNext(.online(candidate))
                    menuCandidate = nil
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "text.line.first.and.arrowtriangle.forward")
                            .font(.system(size: 12, weight: .semibold))
                        Text("下一首放")
                            .font(.system(size: 15, weight: .semibold))
                    }
                    .foregroundStyle(TF.ink)
                    .frame(maxWidth: .infinity)
                    .frame(height: 50)
                    .tfGlass(corner: 18, stroke: 0.2)
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 10)

            ScrollView(showsIndicators: false) {
                VStack(spacing: 0) {
                    menuPickRow(icon: "music.note.list", title: "加入歌单") {
                        pendingAddOnline = candidate
                        menuCandidate = nil
                    }
                    if let albumId = candidate.albumId, !albumId.isEmpty, let name = candidate.album, !name.isEmpty {
                        menuPickRow(icon: "opticaldisc", title: "看专辑", detail: name) {
                            let shelf = OnlineShelf(
                                kind: "album",
                                id: albumId,
                                source: candidate.source,
                                origin: candidate.origin,
                                name: name,
                                artist: candidate.artist,
                                cover: candidate.cover,
                                songs: nil,
                                albums: nil,
                                releasedMs: nil,
                                albumType: nil,
                                subType: nil
                            )
                            menuCandidate = nil
                            selectedOnlineAlbum = IdentifiedShelf(shelf)
                        }
                    }
                    ForEach(tfSearchPeople(candidate.artist), id: \.self) { name in
                        menuPickRow(icon: "person", title: "搜这位歌手", detail: name) {
                            menuCandidate = nil
                            look(name)
                        }
                    }
                }
            }
        }
        .background(TFBackground().ignoresSafeArea())
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.hidden)
    }

    private func menuSubtitle(_ candidate: OnlineCandidate) -> String {
        var parts: [String] = []
        if !candidate.artist.isEmpty { parts.append(candidate.artist) }
        parts.append(tfSourceLabel(candidate.source))
        if let ms = candidate.durationMs, ms > 0 { parts.append(tfClock(Double(ms) / 1000)) }
        return parts.joined(separator: "　")
    }

    private func menuPickRow(icon: String, title: String, detail: String? = nil, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 14) {
                Image(systemName: icon)
                    .font(.system(size: 18, weight: .regular))
                    .foregroundStyle(TF.ink)
                    .frame(width: 26)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(.system(size: 15, weight: .medium))
                        .foregroundStyle(TF.ink)
                    if let detail, !detail.isEmpty {
                        Text(detail)
                            .font(.system(size: 12))
                            .foregroundStyle(TF.ink3)
                            .lineLimit(1)
                    }
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 12)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    // MARK: 搜索过程

    private func loadShelf() async {
        guard shelfArtists.isEmpty else { return }
        if let shelf = try? await APIClient.shared.shelf(), let artists = shelf.artists {
            shelfArtists = artists
        }
    }

    /// 曲库搜索：输入即搜，防抖 160ms；等结果时保留上一次的列表（fresh 为 false，不会挂在新词下面）。
    private func loadLibrary() async {
        let q = key
        libraryError = nil
        guard !q.isEmpty else {
            found = nil
            return
        }
        try? await Task.sleep(nanoseconds: 160_000_000)
        if Task.isCancelled { return }
        do {
            let result = try await APIClient.shared.searchLibrary(q)
            guard key == q else { return }
            found = LibraryFound(
                q: q,
                tracks: result.tracks ?? [],
                artists: result.artists ?? [],
                albums: result.albums ?? []
            )
        } catch {
            guard key == q else { return }
            found = nil
            libraryError = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
        }
    }

    private var onlineTaskKey: String { "\(key)\u{0}\(askedQuery)\u{0}\(askedTurn)" }

    private func loadOnline() async {
        let q = key
        guard !q.isEmpty else {
            online = nil
            onlineFor = ""
            onlineError = nil
            onlineBusy = false
            return
        }
        if onlineFor != q {
            online = nil
            onlineFor = q
            onlineError = nil
            onlineBusy = false
            onlineTurn = 0
            onlinePaging = false
        }
        guard askedQuery == q else { return }
        if online != nil && onlineTurn == askedTurn { return }
        onlineTurn = askedTurn
        online = nil
        onlineBusy = true
        onlineError = nil
        do {
            let result = try await APIClient.shared.searchOnline(q, page: 1)
            guard key == q else { return }
            online = result
        } catch {
            guard key == q else { return }
            online = nil
            onlineError = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
        }
        if key == q { onlineBusy = false }
    }

    private func loadMoreOnline() async {
        guard let current = online, current.more == true, !onlinePaging else { return }
        let q = key
        onlinePaging = true
        defer { onlinePaging = false }
        do {
            let result = try await APIClient.shared.searchOnline(q, page: (current.page ?? 1) + 1)
            guard key == q else { return }
            let seen = Set(current.songList.map(\.id))
            let fresh = result.songList.filter { !seen.contains($0.id) }
            var next = current
            next.songs = current.songList + fresh
            next.page = result.page
            next.more = (result.more == true) && !fresh.isEmpty
            online = next
        } catch {
            onlineError = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
        }
    }

    private var albumsTaskKey: String {
        "\(key)\u{0}\(onlySrc)\u{0}\(side.rawValue)\u{0}\(askedQuery == key ? askedTurn : 0)"
    }

    private func loadOnlineAlbums() async {
        let q = key
        guard !q.isEmpty else {
            onlineAlbums = nil
            albumsFor = ""
            albumsError = nil
            albumsBusy = false
            return
        }
        let src = only
        let cache = "\(q)|\(src)"
        if albumsFor != cache {
            onlineAlbums = nil
            albumsFor = cache
            albumsError = nil
            albumsBusy = false
            albumsMoreBusy = false
        }
        guard side == .online, askedQuery == q else { return }
        if onlineAlbums != nil { return }
        albumsBusy = true
        albumsError = nil
        do {
            let page = try await APIClient.shared.onlineShelves(
                kind: "album",
                query: q,
                page: 1,
                source: src.isEmpty ? nil : src
            )
            guard key == q, only == src else { return }
            onlineAlbums = page
        } catch {
            guard key == q, only == src else { return }
            onlineAlbums = nil
            albumsError = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
        }
        if key == q && only == src { albumsBusy = false }
    }

    private func loadMoreAlbums() async {
        guard let current = onlineAlbums, current.more == true, !albumsMoreBusy else { return }
        let q = key
        let src = only
        albumsMoreBusy = true
        defer { albumsMoreBusy = false }
        do {
            let page = try await APIClient.shared.onlineShelves(
                kind: "album",
                query: q,
                page: (current.page ?? 1) + 1,
                source: src.isEmpty ? nil : src
            )
            guard key == q, only == src else { return }
            let keysOf: (OnlineShelf) -> [String] = { item in
                let lead = String((item.artist ?? "").split(separator: "/").first ?? "")
                let second = "\(item.name)\u{0}\(lead)".lowercased().replacingOccurrences(
                    of: "\\s+",
                    with: "",
                    options: .regularExpression
                )
                return ["\(item.source):\(item.id)", second]
            }
            let seen = Set(current.items.flatMap { keysOf($0) })
            let fresh = page.items.filter { item in keysOf(item).allSatisfy { !seen.contains($0) } }
            let next = ShelfPage(
                items: current.items + fresh,
                total: page.total ?? current.total,
                songs: page.songs ?? current.songs,
                more: page.more,
                page: page.page
            )
            onlineAlbums = next
        } catch {
            albumsError = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
        }
    }

    // MARK: 曲库结果里的歌手 / 专辑（含 near 回退）

    /// `near`：曲库里没有完全对上的，下面几首都是差一个字的。
    private var nearHit: Bool { tracks.contains { $0.near == true } }

    private var libSingers: [Artist] { libraryGroups.singers }
    private var libAlbums: [Album] { libraryGroups.albums }

    /// PWA：歌手和专辑按名字在整个曲库里找；差一个字的结果、或两者都没找到时，
    /// 才退回从这几首歌里拼（歌手的每个 split 都算，专辑名包含搜索词才算）。
    private var libraryGroups: (singers: [Artist], albums: [Album]) {
        var singers = found?.artists ?? []
        var albums = found?.albums ?? []
        guard nearHit || (singers.isEmpty && albums.isEmpty) else { return (singers, albums) }
        let w = tfSearchLow(key)
        let near = nearHit
        var s2: [Artist] = []
        var a2: [Album] = []
        for t in tracks {
            if let aid = t.albumId, !aid.isEmpty, let albumName = t.album, !albumName.isEmpty,
               tfSearchLow(albumName).contains(w), !a2.contains(where: { $0.id == aid }) {
                a2.append(Album(id: aid, name: albumName, artist: t.artist, cover: t.cover, tracks: 0, addedMs: 0, year: t.year))
            }
            for name in tfSearchPeople(t.artist) {
                let lowName = tfSearchLow(name)
                let fits = near || lowName.contains(w)
                if fits && !s2.contains(where: { tfSearchLow($0.name) == lowName }) {
                    s2.append(Artist(name: name, cover: t.cover, tracks: 0, albums: nil))
                }
            }
        }
        if singers.isEmpty { singers = s2 }
        if albums.isEmpty { albums = a2 }
        return (singers, albums)
    }

    // MARK: 在线：答了的音源 / 只看一家 / 歌手归堆 / 专辑过滤

    private var onlineSongs: [OnlineCandidate] { online?.songList ?? [] }

    /// 答了的音源，按答的先后排。
    private var answering: [String] {
        var out: [String] = []
        for song in onlineSongs where !out.contains(song.source) {
            out.append(song.source)
        }
        return out
    }

    /// 只看选中的那一家；选的那家这次没答就当全部。
    private var only: String {
        onlySrc.isEmpty || !answering.contains(onlySrc) ? "" : onlySrc
    }

    private var pool: [OnlineCandidate] {
        only.isEmpty ? onlineSongs : onlineSongs.filter { $0.source == only }
    }

    private struct OnlineSinger: Identifiable {
        let name: String
        let source: String
        var songs: Int
        let cover: String?
        var id: String { source + "\u{0}" + tfSearchLow(name) }
    }

    /// 在线歌手从搜到的歌里按（音源 + 名字）归堆，每家一张卡。
    /// 名字得和搜的词对得上：先要每个词都在名字里，对不上再放宽到有一个词在；
    /// 搜的是歌名（歌手名完全对不上）时退回这些歌的主唱。
    private var onlineSingers: [OnlineSinger] {
        let items = pool
        let terms = key.split(whereSeparator: { $0.isWhitespace }).map { tfSearchLow(String($0)) }.filter { !$0.isEmpty }
        guard !terms.isEmpty else { return [] }

        func collect(_ accept: (OnlineCandidate, String) -> Bool) -> [OnlineSinger] {
            var map: [String: OnlineSinger] = [:]
            var covers: [String: [String: Int]] = [:]
            var order: [String] = []
            for song in items {
                for name in tfSearchPeople(song.artist) {
                    let lowName = tfSearchLow(name)
                    guard !lowName.isEmpty, accept(song, name) else { continue }
                    let k = song.source + "\u{0}" + lowName
                    if map[k] == nil {
                        map[k] = OnlineSinger(name: name, source: song.source, songs: 0, cover: nil)
                        order.append(k)
                    }
                    map[k]?.songs += 1
                    if let cover = song.cover, !cover.isEmpty {
                        covers[k, default: [:]][cover, default: 0] += 1
                    }
                }
            }
            return order.compactMap { k in
                guard let hit = map[k] else { return nil }
                return OnlineSinger(name: hit.name, source: hit.source, songs: hit.songs, cover: commonestCover(covers[k]))
            }
        }

        let strict = collect { _, name in
            let t = tfSearchLow(name)
            return !t.isEmpty && terms.allSatisfy { t.contains($0) }
        }
        if !strict.isEmpty { return strict }
        let loose = collect { _, name in
            let t = tfSearchLow(name)
            return !t.isEmpty && terms.contains { t.contains($0) }
        }
        if !loose.isEmpty { return loose }
        // 搜的是歌名：退回这些歌的主唱。
        var map: [String: OnlineSinger] = [:]
        var covers: [String: [String: Int]] = [:]
        var order: [String] = []
        for song in items {
            guard terms.contains(where: { tfSearchLow(song.title).contains($0) }) else { continue }
            guard let name = tfSearchPeople(song.artist).first else { continue }
            let lowName = tfSearchLow(name)
            guard !lowName.isEmpty else { continue }
            let k = song.source + "\u{0}" + lowName
            if map[k] == nil {
                map[k] = OnlineSinger(name: name, source: song.source, songs: 0, cover: nil)
                order.append(k)
            }
            map[k]?.songs += 1
            if let cover = song.cover, !cover.isEmpty {
                covers[k, default: [:]][cover, default: 0] += 1
            }
        }
        return order.compactMap { k in
            guard let hit = map[k] else { return nil }
            return OnlineSinger(name: hit.name, source: hit.source, songs: hit.songs, cover: commonestCover(covers[k]))
        }
    }

    /// 出现最多的那张封面：一个人的头像该是他自己的专辑，而不是某张合辑的封面。
    private func commonestCover(_ counts: [String: Int]?) -> String? {
        guard let counts else { return nil }
        var best: String?
        var most = 0
        for (cover, n) in counts where n > most {
            best = cover
            most = n
        }
        return best
    }

    /// 在线专辑：按选中的音源过滤，再剔掉拼盘 / 原声 / 翻唱 / 合集 / 对不上号的。
    private var onlineAlbumItems: [OnlineShelf] {
        let items = onlineAlbums?.items ?? []
        return items
            .filter { only.isEmpty || $0.source == only }
            .filter { tfSearchAlbumFits($0, q: key) }
    }

    // MARK: 播放语义（PWA 的 `bare` / `named`）

    /// 搜的就是这首歌（歌名和搜的词对得上）：只放它；否则把这一行排成列表从点的这首放起。
    private func isNamed(_ title: String, also: String?) -> Bool {
        let k = tfSearchBare(key)
        guard !k.isEmpty else { return false }
        let t = tfSearchBare(title)
        if t.contains(k) || (t.count >= 2 && k.contains(t)) { return true }
        if let also, !also.isEmpty {
            let ta = tfSearchBare(also)
            if ta.contains(k) || (ta.count >= 2 && k.contains(ta)) { return true }
        }
        return false
    }

    private func playLibrary(_ song: Song, all: [Song]) {
        if isNamed(song.title, also: nil) {
            player.play(song)
            return
        }
        let base = tfSearchBare(song.title)
        var seen = Set<String>()
        var list: [Song] = []
        for x in all {
            if x.id == song.id {
                list.append(x)
                continue
            }
            let b = tfSearchBare(x.title)
            if b == base || seen.contains(b) { continue }
            seen.insert(b)
            list.append(x)
        }
        let start = list.firstIndex(where: { $0.id == song.id }) ?? 0
        if list.count > 1 {
            player.play(list.map { PlayItem.library($0) }, startAt: start)
        } else {
            player.play(song)
        }
    }

    private func playOnline(_ candidate: OnlineCandidate, all: [OnlineCandidate]) {
        guard let key = candidate.key, !key.isEmpty else { return }
        if isNamed(candidate.title, also: candidate.also) {
            player.play(online: candidate, queue: nil)
            return
        }
        let base = tfSearchBare(candidate.title)
        var seen = Set<String>()
        var list: [OnlineCandidate] = []
        for x in all {
            if x.restricted == true || x.dead != nil { continue }
            if x.key == key {
                list.append(x)
                continue
            }
            let b = tfSearchBare(x.title)
            if b == base || seen.contains(b) { continue }
            seen.insert(b)
            list.append(x)
        }
        let start = list.firstIndex(where: { $0.key == key }) ?? 0
        if list.count > 1 {
            player.play(list.map { PlayItem.online($0) }, startAt: start)
        } else {
            player.play(online: candidate, queue: nil)
        }
    }

    // MARK: 书签 / 最近搜过

    /// 8.2 收藏 / 取消收藏当前搜索词。
    private func toggleBookmark() {
        let word = keyword.trimmingCharacters(in: .whitespaces)
        guard !word.isEmpty else { return }
        if let idx = bookmarks.firstIndex(of: word) {
            bookmarks.remove(at: idx)
        } else {
            bookmarks.insert(word, at: 0)
        }
        UserDefaults.standard.set(bookmarks, forKey: Self.bookmarkKey)
    }

    private func rememberWord(_ word: String) {
        var list = recent.filter { $0 != word }
        list.insert(word, at: 0)
        list = Array(list.prefix(Self.recentLimit))
        recent = list
        UserDefaults.standard.set(list, forKey: Self.recentKey)
    }
}

// MARK: - 搜索页里的小类型

/// 曲库一次搜索的结果，带上它是哪个词的（`q == key` 才算新鲜）。
struct LibraryFound {
    let q: String
    let tracks: [Song]
    let artists: [Artist]
    let albums: [Album]
}

/// `.sheet(item:)` 用：包一层让在线候选有稳定 `Identifiable`。
struct IdentifiedCandidate: Identifiable {
    let value: OnlineCandidate
    var id: String { value.id }

    init(_ value: OnlineCandidate) { self.value = value }
}

/// 搜索页的歌手卡（曲库 / 在线两种来源共用一套摆法）。
private struct SingerCard: Identifiable {
    let id: String
    let name: String
    let cover: String?
    /// 歌手列表里的副标题：`歌手 · 网易云 · 30 首` / `歌手 · 3 首`。
    let sub: String
    /// 横排卡上的短副标题（不重复「歌手」两个字）。
    let card: String
    let artist: Artist?
    let shelf: OnlineShelf?
}

/// 搜索页的专辑卡（曲库 / 在线两种来源共用一套摆法）。
private struct AlbumCard: Identifiable {
    let id: String
    let name: String
    let artist: String
    let cover: String?
    let source: String?
    let albumId: String?
    let releasedMs: Int64?
    let year: Int?
    let songs: Int?
    let online: Bool
    let libraryAlbum: Album?
    let shelf: OnlineShelf?

    var subtitle: String {
        var parts: [String] = []
        if !artist.isEmpty { parts.append(artist) }
        if let releasedMs { parts.append(tfSearchDayLabel(releasedMs)) }
        else if let year, year > 0 { parts.append("\(year) 年") }
        if let songs, songs > 0 { parts.append("\(songs) 首") }
        return parts.joined(separator: "　")
    }
}

/// 在线歌「加入歌单」：选一个歌单把这条线上歌加进去（`/api/library/playlists/{id}/tracks`）。
struct SearchAddSheet: View {

    let onlineKey: String
    let title: String
    let artist: String

    @Environment(\.dismiss) private var dismiss
    @State private var lists: [PlaylistInfo] = []
    @State private var errorText: String?
    @State private var busy: String?
    @State private var loaded = false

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
                                ProgressView()
                                    .controlSize(.mini)
                                    .tint(TF.ink3)
                            }
                        }
                    }
                    .buttonStyle(.plain)
                }
                if lists.isEmpty && !loaded && errorText == nil {
                    HStack {
                        Spacer(minLength: 0)
                        ProgressView("正在读歌单…")
                            .tint(TF.ink)
                        Spacer(minLength: 0)
                    }
                }
                if lists.isEmpty && loaded && errorText == nil {
                    Text("还没有能加进去的歌单。")
                        .font(.system(size: 14))
                        .foregroundStyle(TF.ink2)
                }
            }
            .navigationTitle("加入歌单")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button("取消") { dismiss() }
                }
            }
            .task { await load() }
        }
    }

    private func load() async {
        do {
            lists = try await APIClient.shared.playlists()
        } catch {
            errorText = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
        }
        loaded = true
    }

    private func add(to row: PlaylistInfo) async {
        guard !onlineKey.isEmpty else { return }
        busy = row.id
        defer { busy = nil }
        do {
            _ = try await APIClient.shared.addToList(
                id: row.id,
                trackId: nil,
                online: onlineKey,
                title: title,
                artist: artist
            )
            dismiss()
        } catch {
            errorText = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
        }
    }
}

/// 词胶囊：按行自动折行，跟 PWA 的「最近搜过」一样。
struct FlowChips: View {

    let words: [String]
    let action: (String) -> Void
    /// 8.1 单条删除（长按胶囊）。
    var onDelete: ((String) -> Void)? = nil

    private var rows: [[String]] {
        var rows: [[String]] = [[]]
        var width: CGFloat = 0
        for word in words {
            // 粗估宽度：13px 字号下，一个汉字约 13pt、其余约 7pt，再加左右 padding。
            let textWidth = word.reduce(0) { acc, character in
                let scalar = character.unicodeScalars.first?.value ?? 0
                return acc + (scalar > 0x2E80 ? 13 : 7)
            }
            let w = CGFloat(textWidth) + 24
            if width + w > 340, !rows[rows.count - 1].isEmpty {
                rows.append([])
                width = 0
            }
            rows[rows.count - 1].append(word)
            width += w + 8
        }
        return rows
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ForEach(rows.indices, id: \.self) { index in
                HStack(spacing: 8) {
                    ForEach(rows[index], id: \.self) { word in
                        Button {
                            action(word)
                        } label: {
                            Text(word)
                                .font(.system(size: 13))
                                .foregroundStyle(TF.ink2)
                                .padding(.horizontal, 12)
                                .frame(height: 32)
                                .background(TF.ink.opacity(0.08), in: Capsule())
                        }
                        .buttonStyle(.plain)
                        .contextMenu {
                            if let onDelete {
                                Button(role: .destructive) {
                                    onDelete(word)
                                } label: {
                                    Label("删除这条", systemImage: "trash")
                                }
                            }
                        }
                    }
                }
            }
        }
    }
}

// MARK: - 在线歌手头像（PWA Search.tsx 的 ArtistFace + faceKept 缓存）

/// 在线歌手卡的头像：搜到的只有歌，歌带的是专辑封面；平台自己的歌手条目才有真头像。
/// 先摆歌曲封面，问到了真头像再换；问过的记十分钟，失败 60 秒后再试；一次最多问两张。
final class ArtistFaceStore: ObservableObject {

    static let shared = ArtistFaceStore()

    /// key -> 真头像（只存问到的，空的不存 —— 没问到就继续用歌曲封面）。
    @Published private(set) var faces: [String: String] = [:]

    /// 批次 36：定下来的头像 / 兜底封面锁死（存 UserDefaults，重开 App 也不变）。
    /// 以前 QQ 音乐这类按歌归堆的歌手：兜底封面每次按搜索结果的「最常见封面」重挑，
    /// 排序 / 曲目稍微一变头像就跟着变；问到的真头像也可能被下一次请求覆盖。现在第一张定下就不再变。
    private static let facesUD = "tf.artistFacesLocked"
    private static let fallsUD = "tf.artistFallbackLocked"
    private var lockedFaces: [String: String] = (UserDefaults.standard.dictionary(forKey: facesUD) as? [String: String]) ?? [:]
    private var lockedFalls: [String: String] = (UserDefaults.standard.dictionary(forKey: fallsUD) as? [String: String]) ?? [:]

    private struct Kept { let at: Date; let cover: String }
    private var kept: [String: Kept] = [:]
    private var asked = Set<String>()
    private var queue: [(key: String, name: String, source: String)] = []
    private var running = 0
    private let maxRunning = 2
    private let ttl: TimeInterval = 600

    static func faceKey(_ name: String, _ source: String) -> String {
        "\(source)\u{0}\(tfSearchLow(name))"
    }

    /// 已经定下来的真头像（有就不再变）；没定下来时看短期缓存。
    func face(name: String, source: String) -> String? {
        let k = Self.faceKey(name, source)
        if let locked = lockedFaces[k], !locked.isEmpty { return locked }
        guard let had = kept[k], Date().timeIntervalSince(had.at) < ttl else { return nil }
        return had.cover.isEmpty ? nil : had.cover
    }

    /// 兜底封面也锁第一张：之后搜索结果换了顺序、换了歌，头像还是这一张。
    func fallback(name: String, source: String, current: String?) -> String? {
        let k = Self.faceKey(name, source)
        if let locked = lockedFalls[k], !locked.isEmpty { return locked }
        return current
    }

    /// 卡片出现时把兜底封面定下来（只记第一次看到的非空值）。
    func lockFallback(name: String, source: String, cover: String?) {
        guard let cover, !cover.isEmpty else { return }
        let k = Self.faceKey(name, source)
        if lockedFalls[k] == nil {
            lockedFalls[k] = cover
            UserDefaults.standard.set(lockedFalls, forKey: Self.fallsUD)
        }
    }

    /// 卡片出现时问一次：定下来了 / 记着没过期就不问；正在问 / 排队也不重复问。
    func ensure(name: String, source: String) {
        let k = Self.faceKey(name, source)
        if let locked = lockedFaces[k], !locked.isEmpty { return }
        if let had = kept[k] {
            if Date().timeIntervalSince(had.at) < ttl { return }
            kept.removeValue(forKey: k)
        }
        guard !asked.contains(k) else { return }
        asked.insert(k)
        queue.append((k, name, source))
        pump()
    }

    private func pump() {
        while running < maxRunning, !queue.isEmpty {
            let job = queue.removeFirst()
            running += 1
            Task { [weak self] in
                guard let self else { return }
                var cover = ""
                var ok = false
                do {
                    let page = try await APIClient.shared.onlineShelves(
                        kind: "artist",
                        query: job.name,
                        page: 1,
                        source: job.source
                    )
                    let low = tfSearchLow(job.name)
                    let fit = page.items.first { tfSearchLow($0.name) == low }
                        ?? page.items.first {
                            tfSearchLow($0.name).contains(low) || low.contains(tfSearchLow($0.name))
                        }
                    cover = fit?.cover ?? ""
                    ok = true
                } catch {
                    ok = false
                }
                await MainActor.run {
                    self.finish(job, ok: ok, cover: cover)
                }
            }
        }
    }

    private func finish(_ job: (key: String, name: String, source: String), ok: Bool, cover: String) {
        if ok {
            kept[job.key] = Kept(at: Date(), cover: cover)
            if !cover.isEmpty {
                lockedFaces[job.key] = cover
                UserDefaults.standard.set(lockedFaces, forKey: Self.facesUD)
                faces[job.key] = cover
            }
        } else {
            // 问不到就先用着封面，60 秒之后再试（PWA 记成 now - (TTL - 60s)）。
            kept[job.key] = Kept(at: Date().addingTimeInterval(-(ttl - 60)), cover: "")
        }
        asked.remove(job.key)
        running -= 1
        pump()
    }
}

/// 在线歌手的圆头像：有平台真头像用真头像，没有就先用 fallback（歌曲封面）。
struct ArtistFaceView: View {

    let name: String
    var source: String? = nil
    var fallback: String? = nil
    var size: CGFloat = 44

    @ObservedObject private var store = ArtistFaceStore.shared

    var body: some View {
        let src = source ?? ""
        // 批次 36：兜底封面锁定第一次看到的那张，头像不再随搜索结果变来变去。
        let stableFall = store.fallback(name: name, source: src, current: fallback)
        Group {
            if !src.isEmpty, let face = store.face(name: name, source: src) {
                CoverImage(id: face, size: size > 70 ? .medium : .small, corner: size / 2)
            } else {
                CoverImage(id: stableFall, size: size > 70 ? .medium : .small, corner: size / 2)
            }
        }
        .frame(width: size, height: size)
        .clipShape(Circle())
        .task(id: "\(source ?? "")\u{0}\(name)") {
            if let src = source, !src.isEmpty {
                store.lockFallback(name: name, source: src, cover: fallback)
                store.ensure(name: name, source: src)
            }
        }
    }
}
