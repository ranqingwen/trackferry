import SwiftUI
import UIKit

/// 连接页：先填服务器地址探活，再输密码换设备令牌。
///
/// 两步走是因为 `ping` 不需要任何凭据 —— 先确认「地址对不对、是不是同一台机器」，
/// 再让用户输密码；服务端有家庭成员时（`multi_user`）登录页才显示用户名框。
struct ConnectView: View {

    /// 登录成功后的回调，交给入口去切到曲库。
    let onConnected: () -> Void

    private enum Step { case address, login }

    @State private var step: Step = .address
    @State private var address = ""
    @State private var username = ""
    @State private var password = ""
    /// 服务端已添加家庭成员，登录必须带用户名。
    @State private var needsUsername = false
    @State private var serverName = ""
    @State private var serverVersion = ""
    @State private var isWorking = false
    @State private var errorText: String?

    var body: some View {
        NavigationStack {
            VStack(spacing: 24) {
                header

                if step == .address {
                    addressForm
                } else {
                    loginForm
                }

                if let errorText {
                    Text(errorText)
                        .font(.footnote)
                        .foregroundStyle(.red)
                        .multilineTextAlignment(.center)
                }

                Spacer()
            }
            .padding(24)
            .navigationBarTitleDisplayMode(.inline)
        }
    }

    // MARK: - 组件

    private var header: some View {
        VStack(spacing: 8) {
            Image(systemName: "ferry.fill")
                .font(.system(size: 44))
                .foregroundStyle(Color.accentColor)
            Text("TrackFerry")
                .font(.title2.weight(.semibold))
            Text(step == .address ? "先告诉它你的服务器在哪" : serverName)
                .font(.subheadline)
                .foregroundStyle(.secondary)
        }
        .padding(.top, 32)
    }

    private var addressForm: some View {
        VStack(spacing: 16) {
            TextField("10.10.1.18:18561", text: $address)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .keyboardType(.URL)
                .textContentType(.URL)
                .padding(14)
                .background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 14, style: .continuous))

            Button {
                Task { await probe() }
            } label: {
                if isWorking {
                    ProgressView().frame(maxWidth: .infinity)
                } else {
                    Text("下一步").frame(maxWidth: .infinity)
                }
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
            .disabled(address.trimmingCharacters(in: .whitespaces).isEmpty || isWorking)
        }
    }

    private var loginForm: some View {
        VStack(spacing: 16) {
            if needsUsername {
                TextField("用户名", text: $username)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .textContentType(.username)
                    .padding(14)
                    .background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            }

            SecureField("密码", text: $password)
                .textContentType(.password)
                .padding(14)
                .background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 14, style: .continuous))

            Button {
                Task { await signIn() }
            } label: {
                if isWorking {
                    ProgressView().frame(maxWidth: .infinity)
                } else {
                    Text("登录").frame(maxWidth: .infinity)
                }
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
            .disabled(password.isEmpty || isWorking)

            Button("换个地址") {
                step = .address
                password = ""
                errorText = nil
            }
            .font(.footnote)

            if !serverVersion.isEmpty {
                Text("服务端 \(serverVersion)")
                    .font(.caption)
                    .foregroundStyle(.tertiary)
            }
        }
    }

    // MARK: - 动作

    /// 第一步：规整地址 → 探活。
    private func probe() async {
        isWorking = true
        errorText = nil
        do {
            try APIClient.shared.setBaseURL(address)
            let ping = try await APIClient.shared.ping()
            serverName = ping.name
            serverVersion = ping.version
            needsUsername = ping.multiUser == true
            // 已有令牌且还是同一台机器：不用再输密码。
            if APIClient.shared.isAuthenticated {
                isWorking = false
                onConnected()
                return
            }
            step = .login
        } catch {
            errorText = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
        }
        isWorking = false
    }

    /// 第二步：用户名密码换设备令牌。
    private func signIn() async {
        isWorking = true
        errorText = nil
        do {
            try await APIClient.shared.login(
                username: needsUsername ? username : nil,
                password: password,
                deviceName: UIDevice.current.name,
                osVersion: "iOS \(UIDevice.current.systemVersion)",
                appVersion: Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String
            )
            password = ""
            onConnected()
        } catch {
            errorText = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
        }
        isWorking = false
    }
}

#Preview {
    ConnectView(onConnected: {})
}
