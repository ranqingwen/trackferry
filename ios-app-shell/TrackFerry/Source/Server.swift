import Foundation

/**
 * 用户填过一次的服务器地址。整件事只有这一个设置，所以存在偏好里就够了。
 *
 * 与安卓端的 `Server.kt` 一一对应：存的是 base，例如 `http://10.10.1.18:18561`；
 * 网页永远是 `${base}/`。
 */
enum Server {

    private static let key = "server"

    static var base: String? {
        get {
            let raw = UserDefaults.standard.string(forKey: key) ?? ""
            return raw.isEmpty ? nil : raw
        }
        set {
            if let newValue {
                UserDefaults.standard.set(newValue, forKey: key)
            } else {
                UserDefaults.standard.removeObject(forKey: key)
            }
        }
    }

    /**
     * 把用户敲进来的东西理成一个 base：允许只填主机、允许带端口、允许已经粘了整条网址，
     * 也允许漏掉协议——一律补成 http，局域网里没有证书是常态。
     */
    static func normalize(_ raw: String) -> String? {
        var s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if s.isEmpty { return nil }
        if !s.lowercased().hasPrefix("http://") && !s.lowercased().hasPrefix("https://") {
            s = "http://" + s
        }
        guard let url = URL(string: s), let host = url.host, !host.isEmpty else { return nil }
        let port = url.port.map { ":\($0)" } ?? ""
        let scheme = url.scheme ?? "http"
        return "\(scheme)://\(host)\(port)"
    }

    static func page(_ base: String) -> URL {
        let trimmed = base.hasSuffix("/") ? String(base.dropLast()) : base
        return URL(string: trimmed + "/")!
    }

    /// 只问一句「你自己告诉我你是谁」：服务端的 /healthz/live 不需要登录。
    /// 老版本没有这个端点也不要紧：能连上端口就算过。
    static func reachable(_ base: String) async -> Bool {
        if await respondsOK(base + "/healthz/live") { return true }
        return await respondsOK(page(base).absoluteString)
    }

    private static func respondsOK(_ address: String) async -> Bool {
        guard let url = URL(string: address) else { return false }
        var request = URLRequest(url: url)
        request.timeoutInterval = 5
        guard let (_, response) = try? await URLSession.shared.data(for: request) else { return false }
        guard let http = response as? HTTPURLResponse else { return false }
        return (200..<300).contains(http.statusCode)
    }
}
