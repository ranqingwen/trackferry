import SwiftUI

/// 「更多」页：卡片列表 + 底部的「传声」光球。
///
/// 第一组跟 PWA 手机端一模一样（音箱、电视和投放、怎么说、流转、设置）；
/// 第二组是安卓端「听」那一组里已经接上的几项；第三组放榜单和在线音源。
struct MoreView: View {

    @State private var opened: MoreRoute?
    @State private var showTheme = false
    @ObservedObject private var theme = TFTheme.shared

    /// 第一组：跟 PWA 一致。
    private let mainRows: [MoreRoute] = [.speakers, .tv, .say, .flow, .settings]
    /// 第二组：听歌时用得上的。
    private let listenRows: [MoreRoute] = [.history, .playerSettings, .sound, .about]
    /// 第三组：找歌（批次 28：更多里不要「在线音源」了，只留榜单）。
    private let findRows: [MoreRoute] = [.charts]

    var body: some View {
        NavigationStack {
        FoldedScroll(tab: .more) {
            VStack(alignment: .leading, spacing: 18) {
                TFScrollTopAnchor.anchorView
                HStack(alignment: .center) {
                    TFPageTitle(text: "更多")
                    Spacer(minLength: 0)
                    // 界面颜色：四套预设（两深两浅），和 PWA 的「界面颜色」一样。
                    Button {
                        showTheme = true
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: "circle.lefthalf.filled")
                            Text(theme.preset.label)
                        }
                        .font(.system(size: 13))
                        .foregroundStyle(TF.ink2)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 8)
                        .tfGlass(corner: 16, stroke: 0.18)
                    }
                    .buttonStyle(.plain)
                    .fixedSize()
                    .accessibilityLabel("界面颜色：\(theme.preset.label)")
                }

                group(mainRows)
                group(listenRows)
                group(findRows)

                voiceOrb
                    .frame(maxWidth: .infinity)
                    .padding(.top, 26)
            }
            .padding(.horizontal, 16)
            .padding(.top, 8)
            .padding(.bottom, 150)
        }
        .tfNavHidden()
        .tfSwipeBack()
        .tfPushItem($opened) { route in
            MoreRouteView(route: route)
        }
        .sheet(isPresented: $showTheme) {
            ThemePickerSheet { id in
                TFTheme.shared.pick(id)
            }
        }
        }
    }

    private func group(_ rows: [MoreRoute]) -> some View {
        VStack(spacing: 0) {
            ForEach(Array(rows.enumerated()), id: \.element.id) { index, entry in
                Button {
                    opened = entry
                } label: {
                    HStack(spacing: 14) {
                        Image(systemName: entry.icon)
                            .font(.system(size: 19, weight: .light))
                            .foregroundStyle(TF.ink)
                            .frame(width: 28)
                        VStack(alignment: .leading, spacing: 3) {
                            Text(entry.title)
                                .font(.system(size: 16, weight: .medium))
                                .foregroundStyle(TF.ink)
                            Text(entry.note)
                                .font(.system(size: 13))
                                .foregroundStyle(TF.ink3)
                        }
                        Spacer(minLength: 8)
                        Image(systemName: "chevron.right")
                            .font(.system(size: 13, weight: .medium))
                            .foregroundStyle(TF.ink3)
                    }
                    .padding(.horizontal, 18)
                    .padding(.vertical, 16)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)

                if index < rows.count - 1 {
                    Divider()
                        .overlay(TF.lineSoft)
                        .padding(.leading, 60)
                }
            }
        }
        .background(TF.cardSolid.opacity(0.92), in: RoundedRectangle(cornerRadius: 22, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .strokeBorder(TF.ink.opacity(0.08), lineWidth: 0.5)
        )
    }

    private var voiceOrb: some View {
        Button {
            opened = .announce
        } label: {
            VStack(spacing: 12) {
                ZStack {
                    Circle()
                        .fill(
                            AngularGradient(
                                colors: [TF.teal, TF.stone, TF.heart, TF.teal],
                                center: .center
                            )
                        )
                        .frame(width: 74, height: 74)
                        .blur(radius: 14)
                    Circle()
                        .fill(TF.bg.opacity(0.35))
                        .frame(width: 60, height: 60)
                    Image(systemName: "waveform")
                        .font(.system(size: 22, weight: .medium))
                        .foregroundStyle(TF.ink)
                }
                .frame(width: 96, height: 96)

                Text("传声")
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(TF.ink)
                Text("说一句话，在家里的音箱上播出来")
                    .font(.system(size: 14))
                    .foregroundStyle(TF.ink2)
            }
        }
        .buttonStyle(.plain)
    }
}

/// 「更多」里的入口。文案跟 PWA `components/More.tsx` 和安卓端 `MoreScreen.kt` 对齐。
/// 批次 21：更多里的各个页面改成 push（打开新页面 + 右滑返回），不再弹浮窗。
struct MoreRouteView: View {
    let route: MoreRoute

    var body: some View {
        switch route {
        case .charts: ChartsView(pushed: true)
        case .online: OnlineView(pushed: true)
        case .speakers: SpeakersView(pushed: true)
        case .tv: TvCastView(pushed: true)
        case .say: SayView(pushed: true)
        case .flow: FlowView(pushed: true)
        case .announce: AnnounceView(pushed: true)
        case .settings: SettingsView(pushed: true)
        case .history: HistoryView(pushed: true)
        case .playerSettings: PlayerSettingsView(pushed: true)
        case .sound: SoundSettingsView(pushed: true)
        case .about: AboutView(pushed: true)
        }
    }
}

enum MoreRoute: String, Identifiable, Hashable {
    case charts
    case online
    case speakers
    case tv
    case say
    case flow
    case announce
    case settings
    case history
    case playerSettings
    case sound
    case about

    var id: String { rawValue }

    var title: String {
        switch self {
        case .charts: return "榜单"
        case .online: return "在线音源"
        case .speakers: return "音箱"
        case .tv: return "电视和投放"
        case .say: return "怎么说"
        case .flow: return "流转"
        case .announce: return "传声"
        case .settings: return "设置"
        case .history: return "最近播放"
        case .playerSettings: return "播放设置"
        case .sound: return "音质与音效"
        case .about: return "关于"
        }
    }

    var note: String {
        switch self {
        case .charts: return "网易云、酷我、酷狗、QQ 的榜"
        case .online: return "不用入库也能听的歌"
        case .speakers: return "接管、音量、压住小爱的方式"
        case .tv: return "配对电视，投放给 DLNA、Chromecast"
        case .say: return "能听懂的口令"
        case .flow: return "每一次点歌怎么走的"
        case .announce: return "说一句话，在音箱上播出来"
        case .settings: return "账号、曲库、音源、更新"
        case .history: return "在这台设备上听过的歌"
        case .playerSettings: return "睡眠定时、歌词大小"
        case .sound: return "播放音质"
        case .about: return "TrackFerry"
        }
    }

    var icon: String {
        switch self {
        case .charts: return "list.number"
        case .online: return "cloud"
        case .speakers: return "hifispeaker"
        case .tv: return "tv"
        case .say: return "text.bubble"
        case .flow: return "arrow.triangle.branch"
        case .announce: return "waveform"
        case .settings: return "slider.horizontal.3"
        case .history: return "clock.arrow.circlepath"
        case .playerSettings: return "moon.zzz"
        case .sound: return "waveform.path"
        case .about: return "info.circle"
        }
    }
}

// MARK: - 设置（对齐 PWA Account：顶部分组胶囊 + 分组玻璃卡片）

/// 设置页：顶部「设置」大标题 + 玻璃胶囊分组条（全部 / 曲库 / 播放 / 小爱音箱 / 找歌 / 设备与安全 / 关于），
/// 按 PWA `ADMIN_SETTING_GROUPS` 的分组摆玻璃卡片，一行一个入口。
struct SettingsView: View {

    var pushed: Bool = false
    @Environment(\.dismiss) private var dismiss

    @State private var me: ClientMeResponse?
    @State private var status: LibraryStatusResponse?
    @State private var errorText: String?
    @State private var confirmSignOut = false
    /// 当前分组（「全部」或某个分组名）。
    @State private var group = "全部"

    private var isAdmin: Bool { me?.user.role == "admin" }
    private var mode: String { me?.experience?.mode ?? "" }

    private var groupNames: [String] {
        var names = ["全部", "曲库", "播放"]
        if mode != "local_player" { names.append("小爱音箱") }
        names.append(contentsOf: ["找歌", "设备与安全", "关于"])
        return names
    }

    private func shows(_ name: String) -> Bool { group == "全部" || group == name }

    var body: some View {
        TFNavShell(pushed: pushed) {
            ScrollView(showsIndicators: false) {
                VStack(alignment: .leading, spacing: 16) {
                    header
                    groupBar

                    if let errorText {
                        Text(errorText)
                            .font(.system(size: 13))
                            .foregroundStyle(TF.bad)
                            .padding(.horizontal, 16)
                    }

                    if shows("曲库") {
                        groupBlock("曲库", info: libraryStatusLines, entries: libraryEntries)
                    }
                    if shows("播放") {
                        groupBlock("播放", entries: playEntries)
                    }
                    if mode != "local_player" && shows("小爱音箱") && !speakerEntries.isEmpty {
                        groupBlock("小爱音箱", entries: speakerEntries)
                    }
                    if shows("找歌") && !findEntries.isEmpty {
                        groupBlock("找歌", entries: findEntries)
                    }
                    if shows("设备与安全") {
                        groupBlock("设备与安全", entries: deviceEntries)
                    }
                    if shows("关于") {
                        groupBlock("关于", info: accountLines, entries: aboutEntries)
                    }

                    if group == "全部" || group == "关于" {
                        Button {
                            confirmSignOut = true
                        } label: {
                            Text("退出登录")
                                .font(.system(size: 15, weight: .medium))
                                .foregroundStyle(TF.bad)
                                .frame(maxWidth: .infinity)
                                .frame(height: 48)
                                .tfGlass(corner: 20, stroke: 0.14)
                        }
                        .buttonStyle(.plain)
                        .padding(.horizontal, 16)
                        .padding(.top, 4)
                    }
                }
                .padding(.top, 6)
                .padding(.bottom, 40)
            }
            .background(
                LinearGradient(colors: [TF.waterTop, TF.bg], startPoint: .top, endPoint: .bottom)
                    .ignoresSafeArea()
            )
            .toolbar(.hidden, for: .navigationBar)
            .tfSwipeBack()
        }
        .tfScheme()
        .task {
            do {
                me = try await APIClient.shared.me()
            } catch {
                errorText = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
            }
            status = try? await APIClient.shared.libraryStatus()
            if !groupNames.contains(group) { group = "全部" }
        }
        .confirmationDialog("退出登录？", isPresented: $confirmSignOut, titleVisibility: .visible) {
            Button("退出登录", role: .destructive) {
                APIClient.shared.logout()
                NotificationCenter.default.post(name: .trackFerrySignedOut, object: nil)
                dismiss()
            }
            Button("取消", role: .cancel) {}
        }
    }

    // MARK: 顶部

    private var header: some View {
        VStack(alignment: .leading, spacing: 10) {
            TFBackButton(title: "更多") { dismiss() }
            Text("设置")
                .font(.system(size: 32, weight: .bold))
                .foregroundStyle(TF.ink)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 16)
        .padding(.top, 12)
    }

    /// 分组胶囊条：玻璃胶囊里的滑片，选了哪个就只看哪一组（再点「全部」看全部）。
    private var groupBar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 2) {
                ForEach(groupNames, id: \.self) { name in
                    let active = group == name
                    Button {
                        withAnimation(.easeOut(duration: 0.18)) { group = name }
                    } label: {
                        Text(name)
                            .font(.system(size: 14, weight: active ? .semibold : .regular))
                            .foregroundStyle(active ? TF.ink : TF.ink2)
                            .lineLimit(1)
                            .fixedSize()
                            .padding(.horizontal, 14)
                            .frame(height: 36)
                            .background {
                                if active {
                                    Capsule()
                                        .fill(
                                            LinearGradient(
                                                colors: [.white.opacity(0.24), .white.opacity(0.10)],
                                                startPoint: .top, endPoint: .bottom
                                            )
                                        )
                                        .overlay(
                                            Capsule().strokeBorder(.white.opacity(0.20), lineWidth: 0.5)
                                        )
                                        .shadow(color: .black.opacity(0.12), radius: 4, x: 0, y: 2)
                                }
                            }
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(4)
            .tfGlass(corner: 22, stroke: 0.16)
            .padding(.horizontal, 16)
        }
    }

    // MARK: 分组卡片

    private struct Entry: Identifiable {
        let title: String
        let icon: String
        var note: String = ""
        let view: AnyView
        var id: String { title }
    }

    private func entry(_ title: String, icon: String, note: String = "", _ destination: some View) -> Entry {
        Entry(title: title, icon: icon, note: note, view: AnyView(destination))
    }

    private func groupBlock(_ title: String, info: [(String, String)] = [], entries: [Entry]) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title)
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(TF.ink)
                .padding(.horizontal, 18)
            if !info.isEmpty { infoCard(info) }
            if !entries.isEmpty { entriesCard(entries) }
        }
    }

    private func infoCard(_ lines: [(String, String)]) -> some View {
        VStack(spacing: 0) {
            ForEach(Array(lines.enumerated()), id: \.offset) { index, line in
                HStack(spacing: 12) {
                    Text(line.0)
                        .font(.system(size: 14))
                        .foregroundStyle(TF.ink2)
                    Spacer(minLength: 12)
                    Text(line.1)
                        .font(.system(size: 14))
                        .foregroundStyle(TF.ink)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 11)
                if index < lines.count - 1 {
                    Rectangle()
                        .fill(TF.ink.opacity(0.07))
                        .frame(height: 0.5)
                        .padding(.leading, 16)
                }
            }
        }
        .tfGlass(corner: 20, stroke: 0.14)
        .padding(.horizontal, 16)
    }

    private func entriesCard(_ entries: [Entry]) -> some View {
        VStack(spacing: 0) {
            ForEach(Array(entries.enumerated()), id: \.element.id) { index, item in
                NavigationLink {
                    item.view
                } label: {
                    HStack(spacing: 12) {
                        Image(systemName: item.icon)
                            .font(.system(size: 15, weight: .medium))
                            .foregroundStyle(TF.ink)
                            .frame(width: 34, height: 34)
                            .background(
                                RoundedRectangle(cornerRadius: 10, style: .continuous)
                                    .fill(TF.ink.opacity(0.08))
                            )
                        VStack(alignment: .leading, spacing: 1) {
                            Text(item.title)
                                .font(.system(size: 15, weight: .medium))
                                .foregroundStyle(TF.ink)
                                .lineLimit(1)
                            if !item.note.isEmpty {
                                Text(item.note)
                                    .font(.system(size: 12))
                                    .foregroundStyle(TF.ink3)
                                    .lineLimit(1)
                            }
                        }
                        Spacer(minLength: 8)
                        Image(systemName: "chevron.right")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(TF.ink3)
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 9)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)

                if index < entries.count - 1 {
                    Rectangle()
                        .fill(TF.ink.opacity(0.07))
                        .frame(height: 0.5)
                        .padding(.leading, 60)
                }
            }
        }
        .padding(.vertical, 4)
        .tfGlass(corner: 20, stroke: 0.14)
        .padding(.horizontal, 16)
    }

    // MARK: 各组条目（可见性与旧版一致，仅按 PWA 的分组重新摆放）

    private var libraryStatusLines: [(String, String)] {
        var lines: [(String, String)] = []
        if let library = status?.library {
            lines.append(("歌曲", "\(library.tracks)"))
            lines.append(("歌手", "\(library.artists)"))
            lines.append(("正在扫描", library.running ? "是" : "否"))
        } else {
            lines.append(("曲库状态", "还没取到"))
        }
        if let use = status?.use {
            if let order = use.order, !order.isEmpty {
                lines.append(("音源顺序", order.joined(separator: " → ")))
            }
            if let servers = use.servers, !servers.isEmpty {
                lines.append(("服务器", servers.map(\.name).joined(separator: "、")))
            }
        }
        return lines
    }

    private var accountLines: [(String, String)] {
        var lines: [(String, String)] = []
        lines.append(("地址", APIClient.shared.config?.baseURL ?? "未配置"))
        if let me {
            lines.append(("账号", me.user.username ?? me.user.name))
            lines.append(("身份", me.user.role == "admin" ? "管理员" : "成员"))
        }
        if let serverId = me?.serverId {
            lines.append(("服务器编号", String(serverId.prefix(8))))
        }
        return lines
    }

    private var libraryEntries: [Entry] {
        var list: [Entry] = []
        if isAdmin {
            list.append(entry("曲库来源", icon: "books.vertical", LibrarySourcesView()))
            list.append(entry("来源顺序", icon: "arrow.up.arrow.down", LibraryOrderView()))
            list.append(entry("收藏和歌单", icon: "music.note.list", ListsSettingsView()))
            list.append(entry("音乐文件夹", icon: "folder", MusicFolderSettingsView()))
            list.append(entry("MV 文件夹", icon: "film", MVFoldersView()))
            list.append(entry("非音乐放行", icon: "exclamationmark.triangle", NonMusicWordsView()))
        }
        return list
    }

    private var playEntries: [Entry] {
        var list: [Entry] = []
        list.append(entry("使用模式", icon: "play.circle", ExperienceModeView()))
        if isAdmin {
            list.append(entry("音质", icon: "waveform", note: "按设备设音质", QualitySettingsView()))
        }
        list.append(entry("连接", icon: "network", note: "在家 / 在外", ConnectionSettingsView()))
        list.append(entry("预加载与循环", icon: "slider.horizontal.3", note: "预加载与音质、循环、歌词偏移", ClientPlayPrefsView()))
        return list
    }

    private var speakerEntries: [Entry] {
        var list: [Entry] = []
        if isAdmin {
            list.append(entry("小米账号", icon: "person.crop.circle", XiaomiAccountView()))
            list.append(entry("取歌地址", icon: "link", PublicURLView()))
        }
        list.append(entry("听歌识别", icon: "ear", ListeningPrefsView()))
        list.append(entry("连续播放", icon: "repeat", PlayingPrefsView()))
        if isAdmin {
            list.append(entry("点歌格式", icon: "textformat", VoiceFormatView()))
        }
        return list
    }

    private var findEntries: [Entry] {
        var list: [Entry] = []
        if isAdmin {
            list.append(entry("在线音源", icon: "cloud", OnlineSourcesView()))
            list.append(entry("Subsonic 服务器", icon: "server.rack", SubsonicServersView()))
            list.append(entry("转存", icon: "arrow.down.to.line", note: "下载转存", AcquireSettingsView()))
            list.append(entry("歌曲热评", icon: "bubble.left", CommentsSettingsView()))
            list.append(entry("扩展与接口", icon: "puzzlepiece", OtherAPIsView()))
        }
        return list
    }

    private var deviceEntries: [Entry] {
        var list: [Entry] = []
        list.append(entry("离线缓存", icon: "arrow.down.circle", OfflineView()))
        list.append(entry("这台设备", icon: "iphone", MyDevicesView()))
        if isAdmin {
            list.append(entry("界面形象", icon: "paintpalette", BrandSettingsView()))
            list.append(entry("缓存与空间", icon: "internaldrive", StorageSettingsView()))
            list.append(entry("家庭成员", icon: "person.2", FamilyMembersView()))
            list.append(entry("Home Assistant", icon: "house", HomeAssistantView()))
            list.append(entry("事件推送", icon: "bell.badge", HooksView()))
            list.append(entry("推送音频", icon: "waveform", PushAudioView()))
            list.append(entry("运行日志", icon: "doc.text.magnifyingglass", LogsView()))
            list.append(entry("备份与恢复", icon: "externaldrive", BackupSettingsView()))
        }
        list.append(entry("改密码", icon: "lock", PasswordView()))
        return list
    }

    private var aboutEntries: [Entry] {
        var list: [Entry] = []
        list.append(entry("版本与许可", icon: "info.circle", VersionLicenceView()))
        list.append(entry("关于 TrackFerry", icon: "sailboat", AboutView()))
        if isAdmin {
            list.append(entry("服务端更新", icon: "arrow.triangle.2.circlepath", UpdateOpsView()))
            list.append(entry("诊断包", icon: "stethoscope", DiagnosticsView()))
            list.append(entry("更新", icon: "arrow.down.circle", UpdateView()))
        }
        return list
    }
}
