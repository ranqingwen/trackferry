import SwiftUI

/**
 * 第一次打开时问一句服务器在哪，之后就再也不出现。
 *
 * 只有一台自己的服务，没有账号也没有注册，所以这里只做一件事：确认地址通，然后交出去。
 * 与安卓端的 `ConnectActivity.kt` 一致。
 */
struct ConnectView: View {
    @ObservedObject var shell: Shell
    @State private var input = ""
    @State private var checking = false
    @State private var status = ""
    @FocusState private var focused: Bool

    private let failedText = "连不上。确认地址、端口，以及手机和它在同一个网络里。"

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Spacer(minLength: 48)
            Text("连接你的 TrackFerry")
                .font(.system(size: 22, weight: .semibold))
                .foregroundStyle(INK)
            TextField("例如 10.10.1.18:18561", text: $input)
                .font(.system(size: 17))
                .foregroundStyle(INK)
                .keyboardType(.URL)
                .autocorrectionDisabled()
                .textInputAutocapitalization(.never)
                .submitLabel(.go)
                .focused($focused)
                .onSubmit { attempt() }
                .padding(14)
                .background(
                    RoundedRectangle(cornerRadius: 12)
                        .strokeBorder(INK.opacity(0.25), lineWidth: 1)
                )
                .padding(.top, 16)
            Button {
                attempt()
            } label: {
                Text("连接")
                    .font(.system(size: 16, weight: .medium))
                    .foregroundStyle(PAGE)
                    .frame(maxWidth: .infinity, minHeight: 48)
                    .background(INK.clipShape(RoundedRectangle(cornerRadius: 12)))
            }
            .padding(.top, 16)
            .disabled(checking)
            HStack(spacing: 10) {
                if checking {
                    ProgressView().tint(INK)
                }
                Text(status)
                    .font(.system(size: 13))
                    .foregroundStyle(INK.opacity(0.7))
            }
            .padding(.top, 10)
            Spacer()
        }
        .padding(.horizontal, 32)
        .padding(.bottom, 32)
        .background(PAGE.ignoresSafeArea())
        .onAppear { focused = true }
    }

    private func attempt() {
        guard !checking else { return }
        guard let base = Server.normalize(input) else {
            status = failedText
            return
        }
        checking = true
        status = "正在连接…"
        Task { @MainActor in
            let ok = await Server.reachable(base)
            checking = false
            if ok {
                shell.connect(base)
            } else {
                status = failedText
            }
        }
    }
}
