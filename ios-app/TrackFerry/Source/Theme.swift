import SwiftUI

/// 主题：颜色、材质、背景。
///
/// 数值对齐 `web/src/app.css` 的 `:root` 变量，原生界面和 PWA 放在一起看是同一套配色。
enum TF {

    // MARK: 底

    static let bg = Color(hex: 0x0D1417)
    static let waterTop = Color(hex: 0x17323A)
    static let solid = Color(hex: 0x11181B)
    static let elevated = Color(hex: 0x182226)
    static let elevated2 = Color(hex: 0x1B2A30)
    static let cardSolid = Color(hex: 0x141E22)
    static let sheetSolid = Color(hex: 0x1A262A)

    // MARK: 字

    static let ink = Color(hex: 0xF6F3EC)
    static let inkBright = Color.white
    static let ink2 = ink.opacity(0.74)
    static let ink3 = ink.opacity(0.5)
    static let line = ink.opacity(0.16)
    static let lineSoft = ink.opacity(0.08)

    // MARK: 强调

    static let stone = Color(hex: 0xF4C95D)
    static let stoneHi = Color(hex: 0xF8D781)
    static let stoneDeep = Color(hex: 0xB99342)
    static let teal = Color(hex: 0x8FD3D6)
    /// 进度条已播段的尾巴颜色（青 → 蜜桃）。
    static let peach = Color(hex: 0xFFC2A4)
    static let ok = Color(hex: 0x9FE0B4)
    static let bad = Color(hex: 0xFF8D78)
    static let heart = Color(hex: 0xEC6A5C)

    // MARK: 浮层

    static let barBg = Color(hex: 0x0C1215).opacity(0.83)
    static let barBgSolid = Color(hex: 0x0C1215).opacity(0.93)
    static let btnBg = ink.opacity(0.12)
    static let btnHover = ink.opacity(0.2)
}

extension Color {
    init(hex: UInt32, alpha: Double = 1) {
        self.init(
            .sRGB,
            red: Double((hex >> 16) & 0xFF) / 255,
            green: Double((hex >> 8) & 0xFF) / 255,
            blue: Double(hex & 0xFF) / 255,
            opacity: alpha
        )
    }
}

/// 毛玻璃容器：PWA 里 dock、胶囊、弹窗都是这一套。
struct TFGlass: ViewModifier {
    var corner: CGFloat = 22
    var stroke: Double = 0.14

    func body(content: Content) -> some View {
        content
            .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: corner, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: corner, style: .continuous)
                    .strokeBorder(TF.ink.opacity(stroke), lineWidth: 0.5)
            )
    }
}

extension View {
    func tfGlass(corner: CGFloat = 22, stroke: Double = 0.14) -> some View {
        modifier(TFGlass(corner: corner, stroke: stroke))
    }
}

/// 页面背景：水面渐变；有封面时再叠一层模糊的封面做氛围（对应 PWA 的动态底色）。
struct TFBackground: View {
    var cover: UIImage?

    var body: some View {
        ZStack {
            LinearGradient(colors: [TF.waterTop, TF.bg], startPoint: .top, endPoint: .bottom)
            if let cover {
                Image(uiImage: cover)
                    .resizable()
                    .scaledToFill()
                    .blur(radius: 60)
                    .opacity(0.5)
            }
        }
        .ignoresSafeArea()
    }
}

/// 「播放到 本机」那种胶囊按钮。
struct TFPill: View {
    let icon: String
    let label: String
    var value: String?
    var action: () -> Void = {}

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                Image(systemName: icon)
                    .font(.system(size: 13))
                Text(label)
                    .font(.system(size: 13))
                    .foregroundStyle(TF.ink2)
                if let value {
                    Text(value)
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(TF.ink)
                }
                Image(systemName: "chevron.down")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(TF.ink3)
            }
            .foregroundStyle(TF.ink)
            .padding(.horizontal, 14)
            .padding(.vertical, 9)
            .tfGlass(corner: 18, stroke: 0.18)
        }
        .buttonStyle(.plain)
    }
}

/// 搜索框：圆角胶囊、灰底、无边框，跟 PWA 一致。
struct TFSearchField: View {
    let placeholder: String
    @Binding var text: String
    /// 进来就弹键盘（搜索页用）。
    var autoFocus: Bool = false
    var onSubmit: () -> Void = {}

    @FocusState private var isFocused: Bool

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 15))
                .foregroundStyle(TF.ink3)
            TextField(placeholder, text: $text)
                .font(.system(size: 15))
                .foregroundStyle(TF.ink)
                .focused($isFocused)
                .submitLabel(.search)
                .onSubmit(onSubmit)
            if !text.isEmpty {
                Button {
                    text = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(TF.ink3)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 14)
        .frame(height: 44)
        .background(TF.ink.opacity(0.10), in: Capsule())
        .onAppear {
            if autoFocus { isFocused = true }
        }
    }
}

/// 分组标题：PWA 的 `.shelf-head` —— 标题 + 数量 + 右侧「看全部」。
struct TFSectionHead: View {
    let title: String
    var count: String?
    var more: String?
    var onMore: (() -> Void)?

    var body: some View {
        HStack(alignment: .center, spacing: 8) {
            Text(title)
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(TF.ink)
            if let count {
                Text(count)
                    .font(.system(size: 13))
                    .foregroundStyle(TF.ink3)
            }
            Spacer(minLength: 8)
            if let more, let onMore {
                Button(action: onMore) {
                    HStack(spacing: 4) {
                        Text(more)
                            .font(.system(size: 13))
                        Image(systemName: "chevron.right")
                            .font(.system(size: 9, weight: .semibold))
                    }
                    .foregroundStyle(TF.ink3)
                    .padding(.vertical, 8)
                    .padding(.leading, 14)
                }
                .buttonStyle(.plain)
            }
        }
    }
}

/// 页面大标题（PWA 的 h1）。
struct TFPageTitle: View {
    let text: String
    var count: String?

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(text)
                .font(.system(size: 30, weight: .bold))
                .foregroundStyle(TF.ink)
            if let count {
                Text(count)
                    .font(.system(size: 15))
                    .foregroundStyle(TF.ink3)
            }
            Spacer(minLength: 0)
        }
    }
}

/// 秒 → `m:ss` / `h:mm:ss`。歌词行、榜单明细、播放页共用。
func tfClock(_ seconds: Double) -> String {
    guard seconds.isFinite, seconds >= 0 else { return "0:00" }
    let total = Int(seconds.rounded())
    let hours = total / 3600
    let minutes = (total % 3600) / 60
    let secs = total % 60
    if hours > 0 {
        return String(format: "%d:%02d:%02d", hours, minutes, secs)
    }
    return String(format: "%d:%02d", minutes, secs)
}
