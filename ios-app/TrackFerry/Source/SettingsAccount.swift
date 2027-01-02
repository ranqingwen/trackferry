import SwiftUI
import UIKit

// MARK: - 模型

/// 我这个账号登过的一台设备（服务端 `userDeviceItem`）。
struct MyDevice: Decodable, Hashable {
    /// `web`（浏览器会话）或 `client`（装在手机/电脑上的客户端）。
    let kind: String
    let id: String
    let name: String
    let platform: String?
    let lastSeenAt: String?
    let lastLink: String?
    let createdAt: String?
    /// 是不是现在正在用的这一台。
    let current: Bool?

    /// 两类设备的编号可能撞车，列表里用这个当身份。
    var key: String { "\(kind)/\(id)" }

    var kindLabel: String { kind == "web" ? "浏览器" : "客户端" }

    /// 只留日期，时间太长。
    var seenText: String {
        let raw = lastSeenAt ?? createdAt ?? ""
        return String(raw.prefix(10))
    }
}

/// 小米账号最近一次同步设备列表的结果。
struct XiaomiSync: Decodable {
    let at: String?
    let outcome: String?
    let count: Int?
    let error: String?
}

/// 小米账号状态（服务端 `xiaomi.AccountStatus`）。
struct XiaomiAccount: Decodable {
    let linked: Bool
    /// 打码过的用户编号。
    let userId: String?
    let linkedAt: String?
    let tokenObtainedAt: String?
    /// 登录失效了，要重新扫码。
    let relinkRequired: Bool
    let lastSync: XiaomiSync?
}

/// 扫码登录的进度（服务端 `xiaomi.QRStatus`）。
struct XiaomiQR: Decodable {
    let id: String
    /// `pending` / `expired` / `failed`，成功时这个接口就不返回了。
    let state: String
    let expiresAt: String?
    let error: String?
    let errorKind: String?
}

struct XiaomiStatus: Decodable {
    let account: XiaomiAccount
    let qr: XiaomiQR?
}

private func tfAccountMessage(of error: Error) -> String {
    (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
}

// MARK: - 这台设备

/// 这台设备：我这个账号在哪些地方登着，可以把别的踢掉。
struct MyDevicesView: View {

    @State private var devices: [MyDevice] = []
    @State private var busy: String?
    @State private var errorText: String?

    var body: some View {
        TFSubPage(title: "这台设备") {
            List {
                if let errorText {
                    Text(errorText)
                        .font(.system(size: 13))
                        .foregroundStyle(TF.bad)
                }
                ForEach(devices, id: \.key) { device in
                    HStack(spacing: 12) {
                        VStack(alignment: .leading, spacing: 2) {
                            HStack(spacing: 6) {
                                Text(device.name)
                                    .font(.system(size: 15, weight: .medium))
                                    .foregroundStyle(TF.ink)
                                if device.current == true {
                                    Text("这台")
                                        .font(.system(size: 11))
                                        .foregroundStyle(TF.ink3)
                                        .padding(.horizontal, 6)
                                        .padding(.vertical, 2)
                                        .background(Capsule().strokeBorder(TF.ink.opacity(0.2), lineWidth: 0.5))
                                }
                            }
                            Text("\(device.kindLabel) · \(device.seenText)")
                                .font(.system(size: 12))
                                .foregroundStyle(TF.ink3)
                        }
                        Spacer(minLength: 8)
                        if busy == device.key {
                            ProgressView().tint(TF.ink).scaleEffect(0.7)
                        } else if device.current != true {
                            Button("踢下线", role: .destructive) {
                                Task { await kick(device) }
                            }
                            .font(.system(size: 13))
                            .buttonStyle(.borderless)
                        }
                    }
                    .padding(.vertical, 2)
                }
            }
            .tfScheme()
            .task { await load() }
        }
    }

    private func load() async {
        do {
            devices = try await APIClient.shared.myDevices()
        } catch {
            errorText = tfAccountMessage(of: error)
        }
    }

    private func kick(_ device: MyDevice) async {
        busy = device.key
        errorText = nil
        defer { busy = nil }
        do {
            try await APIClient.shared.kickMyDevice(kind: device.kind, id: device.id)
            await load()
        } catch {
            errorText = tfAccountMessage(of: error)
        }
    }
}

// MARK: - 小米账号

/// 小米账号：音箱是从这个账号下同步出来的。
struct XiaomiAccountView: View {

    @State private var status: XiaomiStatus?
    @State private var qrImage: UIImage?
    @State private var qrState: String?
    @State private var busy = false
    @State private var errorText: String?
    @State private var confirmUnlink = false

    var body: some View {
        TFSubPage(title: "小米账号") {
            List {
                if let errorText {
                    Text(errorText)
                        .font(.system(size: 13))
                        .foregroundStyle(TF.bad)
                }
                if let status {
                    Section {
                        LabeledContent("状态", value: status.account.linked ? "已关联" : "没关联")
                        if let userId = status.account.userId, !userId.isEmpty {
                            LabeledContent("账号", value: userId)
                        }
                        if let at = status.account.linkedAt, !at.isEmpty {
                            LabeledContent("关联于", value: String(at.prefix(10)))
                        }
                        if status.account.relinkRequired {
                            Text("登录已失效，要重新扫码。")
                                .font(.system(size: 13))
                                .foregroundStyle(TF.bad)
                        }
                        if let sync = status.account.lastSync {
                            if let error = sync.error, !error.isEmpty {
                                Text("上次同步失败：\(error)")
                                    .font(.system(size: 12))
                                    .foregroundStyle(TF.bad)
                            } else {
                                LabeledContent("上次同步", value: "\(sync.count ?? 0) 台音箱")
                            }
                        }
                    }

                    Section("扫码登录") {
                        if let qrImage {
                            Image(uiImage: qrImage)
                                .interpolation(.none)
                                .resizable()
                                .frame(width: 200, height: 200)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 8)
                            Text(qrHint)
                                .font(.system(size: 13))
                                .foregroundStyle(TF.ink2)
                            Button("取消扫码") {
                                Task { await cancelQR() }
                            }
                            .disabled(busy)
                        } else {
                            Button {
                                Task { await startQR() }
                            } label: {
                                Text(busy ? "正在取二维码…" : "开始扫码登录")
                            }
                            .disabled(busy)
                        }
                    }

                    if status.account.linked {
                        Section {
                            Button(role: .destructive) {
                                confirmUnlink = true
                            } label: {
                                Text("解除关联")
                            }
                            .disabled(busy)
                        }
                    }
                } else {
                    HStack { ProgressView().tint(TF.ink); Text("正在读取…").foregroundStyle(TF.ink3) }
                }
            }
            .tfScheme()
            .task { await load() }
            .task(id: qrState) {
                // 二维码挂出来之后每两秒问一次进度；扫成功或过期就停。
                guard qrImage != nil else { return }
                while !Task.isCancelled {
                    try? await Task.sleep(nanoseconds: 2_000_000_000)
                    guard !Task.isCancelled else { return }
                    await pollQR()
                    if qrImage == nil { return }
                }
            }
            .confirmationDialog("解除后音箱要重新扫码才能同步。", isPresented: $confirmUnlink, titleVisibility: .visible) {
                Button("解除关联", role: .destructive) {
                    Task { await unlink() }
                }
                Button("取消", role: .cancel) {}
            }
        }
    }

    private var qrHint: String {
        switch qrState {
        case "expired": return "二维码过期了，重新取一个。"
        case "failed": return "扫码失败，再试一次。"
        default: return "用米家 App 扫这个码，在手机上确认登录。"
        }
    }

    private func load() async {
        do {
            status = try await APIClient.shared.xiaomiStatus()
            if let qr = status?.qr, qr.state == "pending" {
                qrState = qr.state
                if let raw = try? await APIClient.shared.xiaomiQRImage() { qrImage = UIImage(data: raw) }
            }
        } catch {
            errorText = tfAccountMessage(of: error)
        }
    }

    private func startQR() async {
        busy = true
        errorText = nil
        defer { busy = false }
        do {
            let qr = try await APIClient.shared.startXiaomiQR()
            qrState = qr.state
            if let raw = try? await APIClient.shared.xiaomiQRImage() { qrImage = UIImage(data: raw) }
        } catch {
            errorText = tfAccountMessage(of: error)
        }
    }

    private func pollQR() async {
        do {
            let qr = try await APIClient.shared.xiaomiQR()
            qrState = qr.state
            if qr.state != "pending" {
                // 过期或失败：把码收掉，让用户重取。
                if qr.state == "expired" || qr.state == "failed" {
                    qrImage = nil
                    errorText = qr.error
                } else {
                    qrImage = nil
                    status = try? await APIClient.shared.xiaomiStatus()
                }
            }
        } catch {
            // 没有进行中的扫码了（多半是扫成功了）。
            qrImage = nil
            status = try? await APIClient.shared.xiaomiStatus()
        }
    }

    private func cancelQR() async {
        busy = true
        defer { busy = false }
        try? await APIClient.shared.cancelXiaomiQR()
        qrImage = nil
        qrState = nil
    }

    private func unlink() async {
        busy = true
        errorText = nil
        defer { busy = false }
        do {
            status = try await APIClient.shared.unlinkXiaomi()
        } catch {
            errorText = tfAccountMessage(of: error)
        }
    }
}
