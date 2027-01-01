import SwiftUI

/// 主题：颜色、材质、背景。
///
/// 数值对齐 `web/src/app.css` 的 `:root` 变量，原生界面和 PWA 放在一起看是同一套配色。
/// 具体是哪一套由 `TFTheme` 决定（设置页右上角的「界面颜色」），这里现算，所以换主题后重画就跟着变。
enum TF {

    private static var p: TFPreset { TFTheme.shared.preset }

    // MARK: 底

    static var bg: Color { Color(hex: p.bg) }
    static var waterTop: Color { Color(hex: p.waterTop) }
    static var solid: Color { Color(hex: p.solid) }
    static var elevated: Color { Color(hex: p.elevated) }
    static var elevated2: Color { Color(hex: p.elevated2) }
    static var cardSolid: Color { Color(hex: p.cardSolid) }
    static var sheetSolid: Color { Color(hex: p.sheetSolid) }

    // MARK: 字

    static var ink: Color { Color(hex: p.ink) }
    static var inkBright: Color { Color(hex: p.inkBright) }
    static var ink2: Color { ink.opacity(0.74) }
    static var ink3: Color { ink.opacity(0.5) }
    static var line: Color { ink.opacity(0.16) }
    static var lineSoft: Color { ink.opacity(0.08) }

    // MARK: 强调

    static var stone: Color { Color(hex: p.stone) }
    static var stoneHi: Color { Color(hex: p.stoneHi) }
    static var stoneDeep: Color { Color(hex: p.stoneDeep) }
    static var teal: Color { Color(hex: p.teal) }
    /// 进度条已播段的尾巴颜色（青 → 蜜桃）。
    static var peach: Color { Color(hex: p.peach) }
    static var ok: Color { Color(hex: p.ok) }
    static var bad: Color { Color(hex: p.bad) }
    static var heart: Color { Color(hex: p.heart) }

    // MARK: 浮层

    static var barBg: Color { Color(hex: p.bar).opacity(0.83) }
    static var barBgSolid: Color { Color(hex: p.bar).opacity(0.93) }
    static var btnBg: Color { ink.opacity(0.12) }
    static var btnHover: Color { ink.opacity(0.2) }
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
