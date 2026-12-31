import SwiftUI

/// 「更多」页：卡片列表 + 底部的「传声」光球。
struct MoreView: View {

    @State private var opened: MoreEntry?

    private let entries: [MoreEntry] = [
        MoreEntry(icon: "hifispeaker", title: "音箱", note: "接管、音量、压住小爱的方式", done: false),
        MoreEntry(icon: "tv", title: "电视和投放", note: "配对电视，投放给 DLNA、Chromecast", done: false),
        MoreEntry(icon: "text.bubble", title: "怎么说", note: "能听懂的口令", done: false),
        MoreEntry(icon: "arrow.triangle.branch", title: "流转", note: "每一次点歌怎么走的", done: false),
        MoreEntry(icon: "slider.horizontal.3", title: "设置", note: "账号、曲库、音源、更新", done: true),
    ]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                HStack(alignment: .center) {
                    TFPageTitle(text: "更多")
                    Spacer(minLength: 0)
                    // 主题切换后面接；现在只有「夜渡深青」这一套。
                    HStack(spacing: 6) {
                        Image(systemName: "circle.lefthalf.filled")
                        Text("夜渡深青")
                    }
                    .font(.system(size: 13))
                    .foregroundStyle(TF.ink2)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
                    .tfGlass(corner: 16, stroke: 0.18)
                }

                VStack(spacing: 0) {
                    ForEach(Array(entries.enumerated()), id: \.element.id) { index, entry in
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

                        if index < entries.count - 1 {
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

                voiceOrb
                    .frame(maxWidth: .infinity)
                    .padding(.top, 26)
            }
            .padding(.horizontal, 16)
            .padding(.top, 8)
            .padding(.bottom, 150)
        }
        .sheet(item: $opened) { entry in
            if entry.title == "设置" {
                SettingsView()
            } else {
                MorePlaceholderView(entry: entry)
            }
        }
    }

    private var voiceOrb: some View {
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
}

struct MoreEntry: Identifiable, Hashable {
    let icon: String
    let title: String
    let note: String
    /// 已经做完、能真用的入口。
    let done: Bool

    var id: String { title }
}

/// 还没接上的入口：如实说明，不做假界面。
struct MorePlaceholderView: View {

    let entry: MoreEntry

    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            VStack(spacing: 14) {
                Image(systemName: entry.icon)
                    .font(.system(size: 40, weight: .light))
                    .foregroundStyle(TF.ink2)
                Text(entry.title)
                    .font(.system(size: 20, weight: .semibold))
                    .foregroundStyle(TF.ink)
                Text("这一块还在排期里，等服务端接口对好再上。")
                    .font(.system(size: 14))
                    .foregroundStyle(TF.ink2)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 32)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(TF.bg.ignoresSafeArea())
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button("完成") { dismiss() }
                }
            }
        }
        .preferredColorScheme(.dark)
    }
}

/// 设置：服务器、账号、退出登录。
struct SettingsView: View {

    @Environment(\.dismiss) private var dismiss

    @State private var me: ClientMeResponse?
    @State private var errorText: String?
    @State private var confirmSignOut = false

    var body: some View {
        NavigationStack {
            List {
                Section("服务器") {
                    LabeledContent("地址", value: APIClient.shared.config?.baseURL ?? "未配置")
                    if let me {
                        LabeledContent("账号", value: me.user.username ?? me.user.name)
                        LabeledContent("身份", value: me.user.role == "admin" ? "管理员" : "成员")
                    }
                }

                Section("曲库") {
                    if let serverId = me?.serverId {
                        LabeledContent("服务器编号", value: String(serverId.prefix(8)))
                    }
                    if let errorText {
                        Text(errorText)
                            .foregroundStyle(TF.bad)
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
        .preferredColorScheme(.dark)
        .task {
            do {
                me = try await APIClient.shared.me()
            } catch {
                errorText = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
            }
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
