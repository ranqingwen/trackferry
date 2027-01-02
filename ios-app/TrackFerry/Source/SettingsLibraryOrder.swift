import SwiftUI

// MARK: - 模型

/// `PUT /api/library/sources` 的返回。
struct LibrarySourcesResponse: Decodable {
    let sources: LibrarySources?
}

private func tfOrderMessage(of error: Error) -> String {
    (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
}

// MARK: - 来源顺序

/// 来源顺序：同一首歌几处都有时，曲库里只显示一份，用排在前面的那份放；它连不上就换下一份。
struct LibraryOrderView: View {

    @State private var use: LibrarySources?
    @State private var busy = false
    @State private var errorText: String?

    private var order: [String] { use?.order ?? [] }

    var body: some View {
        TFSubPage(title: "来源顺序") {
            List {
                if let errorText {
                    Text(errorText)
                        .font(.system(size: 13))
                        .foregroundStyle(TF.bad)
                }
                if use != nil {
                    if order.count > 1 {
                        Section {
                            ForEach(Array(order.enumerated()), id: \.element) { index, kind in
                                HStack(spacing: 12) {
                                    Text("\(index + 1)")
                                        .font(.system(size: 13, weight: .medium))
                                        .foregroundStyle(TF.ink3)
                                        .frame(width: 18)
                                    Text(name(of: kind))
                                        .font(.system(size: 15, weight: .medium))
                                        .foregroundStyle(TF.ink)
                                    Spacer(minLength: 8)
                                    Button {
                                        Task { await move(index, -1) }
                                    } label: {
                                        Image(systemName: "arrow.up")
                                            .font(.system(size: 14, weight: .medium))
                                    }
                                    .buttonStyle(.plain)
                                    .foregroundStyle(index == 0 ? TF.ink3.opacity(0.4) : TF.teal)
                                    .disabled(busy || index == 0)
                                    .accessibilityLabel("把\(name(of: kind))往前挪")

                                    Button {
                                        Task { await move(index, 1) }
                                    } label: {
                                        Image(systemName: "arrow.down")
                                            .font(.system(size: 14, weight: .medium))
                                    }
                                    .buttonStyle(.plain)
                                    .foregroundStyle(index == order.count - 1 ? TF.ink3.opacity(0.4) : TF.teal)
                                    .disabled(busy || index == order.count - 1)
                                    .accessibilityLabel("把\(name(of: kind))往后挪")
                                }
                                .padding(.vertical, 2)
                            }
                        } header: {
                            Text("\(order.count) 个来源")
                        } footer: {
                            Text("同一首歌几处都有时只显示一份，放排在前面的；它连不上就换下一份。")
                        }

                        Section("怎么算") {
                            Text("判断重复：歌名、歌手相同，时长相差 3 秒以内；同一个来源里的两份不算重复。")
                                .font(.system(size: 13))
                                .foregroundStyle(TF.ink2)
                            Text("歌单：往歌单里加歌，加的是排在最前面那个来源上的那份。")
                                .font(.system(size: 13))
                                .foregroundStyle(TF.ink2)
                        }
                    } else {
                        Section {
                            Text(order.isEmpty ? "没有开着的来源。" : "只开了\(name(of: order[0]))，不用排先后。")
                                .font(.system(size: 14))
                                .foregroundStyle(TF.ink2)
                        } footer: {
                            Text("曲库可以同时开多个来源。开了不止一个，就在这里排先后。")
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

    private func name(of kind: String) -> String {
        if kind == "files" { return "音乐文件夹" }
        return use?.servers?.first(where: { $0.kind == kind })?.name ?? kind
    }

    private func load() async {
        do {
            use = try await APIClient.shared.libraryStatus().use
        } catch {
            errorText = tfOrderMessage(of: error)
        }
    }

    private func move(_ index: Int, _ delta: Int) async {
        var next = order
        let target = index + delta
        guard next.indices.contains(index), next.indices.contains(target) else { return }
        next.swapAt(index, target)

        busy = true
        errorText = nil
        defer { busy = false }
        do {
            use = try await APIClient.shared.setLibraryOrder(next)
        } catch {
            errorText = tfOrderMessage(of: error)
            await load()
        }
    }
}
