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
