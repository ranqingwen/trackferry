import SwiftUI
import UIKit

/// 音源图标：`src_<平台>.jpg`，从安卓端 `res/drawable-nodpi` 原样搬过来。
///
/// 安卓和 PWA 用的就是同一批图，所以这里只按平台名找文件。
enum SourceIcon {

    /// 平台 key → 图标文件名（不含扩展名）。没列到的平台回落到 `src_netease` 之外的中性图标。
    static func assetName(for platform: String?) -> String? {
        guard let platform, !platform.isEmpty else { return nil }
        let known: Set<String> = [
            "netease", "kuwo", "kugou", "qq", "qishui", "migu",
            "ytm", "deezer", "qianqian", "bili", "xiaoai", "feiniu"
        ]
        let key = platform.lowercased()
        return known.contains(key) ? "src_" + key : nil
    }

    static func image(for platform: String?) -> UIImage? {
        guard let name = assetName(for: platform) else { return nil }
        if let path = Bundle.main.path(forResource: name, ofType: "jpg"),
           let image = UIImage(contentsOfFile: path) {
            return image
        }
        return UIImage(named: name)
    }

    /// 给人看的平台名。
    static func displayName(for platform: String?) -> String {
        switch platform?.lowercased() {
        case "netease": return "网易云"
        case "kuwo": return "酷我"
        case "kugou": return "酷狗"
        case "qq": return "QQ 音乐"
        case "qishui": return "汽水"
        case "migu": return "咪咕"
        case "ytm": return "YouTube Music"
        case "deezer": return "Deezer"
        case "qianqian": return "千千"
        case "bili": return "哔哩哔哩"
        case "xiaoai": return "小爱"
        case "feiniu": return "飞牛"
        default: return platform ?? "未知音源"
        }
    }
}

/// 圆形音源图标。取不到图就画一个带首字的灰圆，不留空白。
struct SourceIconView: View {

    let platform: String?
    var size: CGFloat = 20

    var body: some View {
        Group {
            if let image = SourceIcon.image(for: platform) {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFill()
            } else {
                Circle()
                    .fill(TF.ink.opacity(0.12))
                    .overlay(
                        Text(String(SourceIcon.displayName(for: platform).prefix(1)))
                            .font(.system(size: size * 0.5, weight: .semibold))
                            .foregroundStyle(TF.ink2)
                    )
            }
        }
        .frame(width: size, height: size)
        .clipShape(Circle())
    }
}
