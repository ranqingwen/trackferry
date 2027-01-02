import SwiftUI

// MARK: - 模型

/// 收藏和歌单放在哪（服务端 `/api/lists`）。
struct ListsHomeState: Decodable {
    /// `local` = 存在这台 NAS 上；`server` = 曲库服务器。
    let home: String
    /// 有没有开着的曲库服务器；没有就不能选「曲库服务器」。
    let feiniu: Bool
    let playlists: [PlaylistInfo]?
    let error: String?
}

/// 把曲库服务器上的收藏和歌单复制一份过来的结果。
struct ListsCopyResult: Decodable {
    let favorites: Int
    let lists: Int
    let songs: Int
}

private func tfListsMessage(of error: Error) -> String {
    (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
}

private func tfListsHomeName(_ home: String) -> String {
    home == "server" ? "曲库服务器" : "TrackFerry"
}

// MARK: - 收藏和歌单

/// 收藏和歌单：新歌单默认建在哪；收藏两边都会记。
struct ListsSettingsView: View {

    @State private var state: ListsHomeState?
    @State private var next: String?
    @State private var busy = false
    @State private var notice: String?
    @State private var errorText: String?

    var body: some View {
        TFSubPage(title: "收藏和歌单") {
            List {
                if let errorText {
                    Text(errorText)
                        .font(.system(size: 13))
                        .foregroundStyle(TF.bad)
                }
                if let notice {
                    Text(notice)
                        .font(.system(size: 13))
                        .foregroundStyle(TF.ink2)
                }
                if let state {
                    Section {
                        ForEach(["local", "server"], id: \.self) { home in
                            Button {
                                next = state.home == home ? nil : home
                            } label: {
                                HStack(alignment: .top, spacing: 12) {
                                    VStack(alignment: .leading, spacing: 3) {
                                        Text(tfListsHomeName(home))
                                            .font(.system(size: 15, weight: .medium))
                                            .foregroundStyle(TF.ink)
                                        Text(note(of: home, state: state))
                                            .font(.system(size: 12))
                                            .foregroundStyle(home == "server" && !state.feiniu ? TF.bad : TF.ink3)
                                    }
                                    Spacer(minLength: 8)
                                    Image(systemName: state.home == home ? "checkmark.circle.fill" : "circle")
                                        .foregroundStyle(state.home == home ? TF.teal : TF.ink3)
                                }
                                .padding(.vertical, 2)
                            }
                            .buttonStyle(.plain)
                            .disabled(busy || (home == "server" && !state.feiniu))
                        }
                    } header: {
                        Text("新歌单默认放在哪")
                    } footer: {
                        Text("收藏总是同时记在 TrackFerry 和有这首歌的曲库里；这里定的是语音点歌单找哪边的歌单，以及榜单存成歌单、导入歌单这些「建一张新的」落在哪。")
                    }

                    if let next {
                        Section("确认") {
                            Text("改成默认用\(tfListsHomeName(next))？两边已有的收藏和歌单都不动，曲库页里照样能按来源看到。")
                                .font(.system(size: 13))
                                .foregroundStyle(TF.ink2)
                            HStack {
                                Button("确认切换") { Task { await save(next) } }
                                    .disabled(busy)
                                Spacer()
                                Button("取消") { self.next = nil }
                                    .disabled(busy)
                            }
                        }
                    }

                    if state.feiniu {
                        Section {
                            Button {
                                Task { await copy() }
                            } label: {
                                Text(busy ? "正在复制…" : "把曲库服务器上的复制一份过来")
                            }
                            .disabled(busy)
                        } footer: {
                            Text("只复制这边还没有的；已有的不动。")
                        }
                    }
                } else {
                    HStack { ProgressView().tint(TF.ink); Text("正在读取…").foregroundStyle(TF.ink3) }
                }
            }
            .tfScheme()
            .task { await load() }
        }
    }

    private func note(of home: String, state: ListsHomeState) -> String {
        if home == "server" && !state.feiniu { return "还没有开着的曲库服务器" }
        return home == "server"
            ? "语音点歌单找服务器上的，只放得进服务器自己有的歌"
            : "存在这台 NAS 上，曲库的歌、在线的歌都能放；榜单存成歌单也用它"
    }

    private func load() async {
        do {
            state = try await APIClient.shared.listsHome()
        } catch {
            errorText = tfListsMessage(of: error)
        }
    }

    private func save(_ home: String) async {
        busy = true
        errorText = nil
        notice = nil
        defer { busy = false }
        do {
            let saved = try await APIClient.shared.setListsHome(home)
            state = try await APIClient.shared.listsHome()
            next = nil
            notice = "已改成默认用\(tfListsHomeName(saved))"
        } catch {
            errorText = tfListsMessage(of: error)
        }
    }

    private func copy() async {
        busy = true
        errorText = nil
        notice = nil
        defer { busy = false }
        do {
            let result = try await APIClient.shared.copyLists()
            if result.favorites + result.lists + result.songs == 0 {
                notice = "没有新的可复制，本地已经都有了"
            } else {
                notice = "复制好了：收藏 \(result.favorites) 首，新歌单 \(result.lists) 张，歌单里的歌 \(result.songs) 首"
            }
        } catch {
            errorText = tfListsMessage(of: error)
        }
    }
}
