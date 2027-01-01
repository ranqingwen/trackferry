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
    /// 第三组：找歌。
    private let findRows: [MoreRoute] = [.charts, .online]

    var body: some View {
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
        .sheet(item: $opened) { route in
            switch route {
            case .charts: ChartsView()
            case .online: OnlineView()
            case .speakers: SpeakersView()
            case .tv: TvCastView()
            case .say: SayView()
            case .flow: FlowView()
            case .announce: AnnounceView()
            case .settings: SettingsView()
            case .history: HistoryView()
            case .playerSettings: PlayerSettingsView()
            case .sound: SoundSettingsView()
            case .about: AboutView()
            }
        }
        .sheet(isPresented: $showTheme) {
            ThemePickerSheet { id in
                TFTheme.shared.pick(id)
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

/// 设置：服务器、账号、曲库、音源、退出登录。
struct SettingsView: View {

    @Environment(\.dismiss) private var dismiss

    @State private var me: ClientMeResponse?
    @State private var status: LibraryStatusResponse?
    @State private var errorText: String?
    @State private var confirmSignOut = false

    var body: some View {
        NavigationStack {
            List {
                Section("服务器") {
                    LabeledContent("地址", value: APIClient.shared.config?.baseURL ?? "未配置")
                    NavigationLink {
                        ConnectionSettingsView()
                    } label: {
                        Text("连接（在家 / 在外）")
                    }
                    if let me {
                        LabeledContent("账号", value: me.user.username ?? me.user.name)
                        LabeledContent("身份", value: me.user.role == "admin" ? "管理员" : "成员")
                    }
                    if let serverId = me?.serverId {
                        LabeledContent("服务器编号", value: String(serverId.prefix(8)))
                    }
                }

                Section("曲库") {
                    if let library = status?.library {
                        LabeledContent("歌曲", value: "\(library.tracks)")
                        LabeledContent("歌手", value: "\(library.artists)")
                        LabeledContent("正在扫描", value: library.running ? "是" : "否")
                    } else {
                        Text("曲库状态还没取到")
                            .foregroundStyle(TF.ink3)
                    }
                    if let use = status?.use {
                        if let order = use.order, !order.isEmpty {
                            LabeledContent("音源顺序", value: order.joined(separator: " → "))
                        }
                        if let servers = use.servers, !servers.isEmpty {
                            LabeledContent("服务器", value: servers.map(\.name).joined(separator: "、"))
                        }
                    }
                    if let errorText {
                        Text(errorText)
                            .foregroundStyle(TF.bad)
                    }
                }

                Section("播放") {
                    NavigationLink {
                        ExperienceModeView()
                    } label: {
                        Text("使用模式")
                    }
                }

                // 纯听模式下这些都不该出现（服务端也会拒），跟网页端 visibleSettingGroups 一致。
                if me?.experience?.mode != "local_player" {
                    Section("小爱音箱") {
                        NavigationLink {
                            ListeningPrefsView()
                        } label: {
                            Text("听歌识别")
                        }
                        NavigationLink {
                            PlayingPrefsView()
                        } label: {
                            Text("连续播放")
                        }
                        if me?.user.role == "admin" {
                            NavigationLink {
                                XiaomiAccountView()
                            } label: {
                                Text("小米账号")
                            }
                            NavigationLink {
                                VoiceFormatView()
                            } label: {
                                Text("点歌格式")
                            }
                        }
                    }
                }

                Section("账号") {
                    NavigationLink {
                        MyDevicesView()
                    } label: {
                        Text("这台设备")
                    }
                    NavigationLink {
                        PasswordView()
                    } label: {
                        Text("改密码")
                    }
                    if me?.user.role == "admin" {
                        NavigationLink {
                            OnlineSourcesView()
                        } label: {
                            Text("在线音源")
                        }
                        NavigationLink {
                            LogsView()
                        } label: {
                            Text("运行日志")
                        }
                        NavigationLink {
                            UpdateView()
                        } label: {
                            Text("更新")
                        }
                        NavigationLink {
                            ListsSettingsView()
                        } label: {
                            Text("收藏和歌单")
                        }
                        NavigationLink {
                            LibrarySourcesView()
                        } label: {
                            Text("曲库来源")
                        }
                        NavigationLink {
                            LibraryOrderView()
                        } label: {
                            Text("来源顺序")
                        }
                        NavigationLink {
                            MusicFolderSettingsView()
                        } label: {
                            Text("音乐文件夹")
                        }
                        NavigationLink {
                            SubsonicServersView()
                        } label: {
                            Text("曲库服务器")
                        }
                        NavigationLink {
                            NonMusicWordsView()
                        } label: {
                            Text("非音乐放行")
                        }
                        NavigationLink {
                            BackupSettingsView()
                        } label: {
                            Text("备份")
                        }
                        NavigationLink {
                            AcquireSettingsView()
                        } label: {
                            Text("下载转存")
                        }
                        NavigationLink {
                            PublicURLView()
                        } label: {
                            Text("取歌地址")
                        }
                        NavigationLink {
                            StorageSettingsView()
                        } label: {
                            Text("缓存与空间")
                        }
                        NavigationLink {
                            FamilyMembersView()
                        } label: {
                            Text("家庭成员")
                        }
                        NavigationLink {
                            BrandSettingsView()
                        } label: {
                            Text("界面形象")
                        }
                        NavigationLink {
                            HomeAssistantView()
                        } label: {
                            Text("Home Assistant")
                        }
                        NavigationLink {
                            HooksView()
                        } label: {
                            Text("事件推送")
                        }
                        NavigationLink {
                            PushAudioView()
                        } label: {
                            Text("推送音频")
                        }
                        NavigationLink {
                            MVFoldersView()
                        } label: {
                            Text("MV 文件夹")
                        }
                        NavigationLink {
                            QualitySettingsView()
                        } label: {
                            Text("音质")
                        }
                        NavigationLink {
                            OtherAPIsView()
                        } label: {
                            Text("扩展与接口")
                        }
                        NavigationLink {
                            CommentsSettingsView()
                        } label: {
                            Text("歌曲热评")
                        }
                    }
                }

                Section {
                    Button(role: .destructive) {
                        confirmSignOut = true
                    } label: {
                        Text("退出登录")
                    }
                }
            }
            .navigationTitle("设置")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button("完成") { dismiss() }
                }
            }
        }
        .tfScheme()
        .task {
            do {
                me = try await APIClient.shared.me()
            } catch {
                errorText = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
            }
            status = try? await APIClient.shared.libraryStatus()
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
}
