import SwiftUI
import UIKit

/// 打包进 app 的品牌插画（`web/src/assets/brand` 里的 webp，原样复用）。
///
/// 这些图不在 asset catalog 里，是当普通资源打进 bundle 的，所以按文件名找。
/// iOS 14+ 的 ImageIO 能直接解 WebP。
enum Brand {
    static func image(_ name: String) -> UIImage? {
        if let path = Bundle.main.path(forResource: name, ofType: "webp"),
           let image = UIImage(contentsOfFile: path) {
            return image
        }
        return UIImage(named: name)
    }
}

struct BrandImage: View {
    let name: String
    var contentMode: ContentMode = .fit

    /// 位置参数写法：`BrandImage("kitten")`。
    init(_ name: String, contentMode: ContentMode = .fit) {
        self.name = name
        self.contentMode = contentMode
    }

    var body: some View {
        if let ui = Brand.image(name) {
            Image(uiImage: ui)
                .resizable()
                .aspectRatio(contentMode: contentMode)
        } else {
            Color.clear
        }
    }
}

/// 当前「界面形象」（服务端 `brandView` 的 `preset`）。
///
/// 进度条上的小形象、顶部 logo 都跟着它走（PWA `.swim` 里的 `brand.mark`）。
/// 打包里的文件名：`koi` 用 `fish-mark`，其余 `<id>-mark`。
final class BrandStore: ObservableObject {

    static let shared = BrandStore()

    @Published private(set) var state: BrandState?

    private var started = false

    private init() {}

    /// 第一次用到时问一次服务端；失败就算了（下次再问）。
    func refresh(force: Bool = false) {
        if started && !force { return }
        started = true
        Task { [weak self] in
            do {
                let value = try await APIClient.shared.brandState()
                await MainActor.run {
                    self?.state = value
                    self?.started = true
                }
            } catch {
                await MainActor.run { self?.started = false }
            }
        }
    }

    /// 设置页里切了形象 / 删了自定义图：直接把新状态写进来。
    func adopt(_ value: BrandState) {
        state = value
        started = true
    }

    /// 当前形象对应的资源名（不带扩展名）。
    var markName: String {
        switch state?.preset ?? "" {
        case "ferry": return "ferry-mark"
        case "vinyl": return "vinyl-mark"
        case "glass_note": return "glass_note-mark"
        case "cassette": return "cassette-mark"
        case "headphones": return "headphones-mark"
        case "soundwave": return "soundwave-mark"
        case "kitten": return "kitten-mark"
        default: return "fish-mark"
        }
    }
}
