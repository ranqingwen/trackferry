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

// MARK: 玻璃配方（对齐 PWA app.css 的 --glass-* 变量）

extension TFPreset {

    /// 白色高光渐变三层（`--glass-bg` 的 linear-gradient）：深色淡、浅色实。
    var glassGloss: (Double, Double, Double) {
        if dark { return (0.13, 0.05, 0.09) }
        return id == "paper" ? (0.30, 0.06, 0.15) : (0.28, 0.05, 0.14)
    }

    /// 玻璃底色：深色深青半透明，浅色白半透明。
    var glassBase: Color {
        dark ? Color(hex: 0x101A1E).opacity(0.24)
            : Color(hex: id == "paper" ? 0xFFFDF8 : 0xFFFFFF).opacity(0.08)
    }

    /// Dock / 迷你播放条的玻璃底（PWA `--dock-blur-bg`）：比内容玻璃透得多 ——
    /// 深色是 `rgb(14 22 26 / .16)`，浅色是白色 22%→8% 的竖渐变，暖宣纸另有一套米白。
    var dockGlassColors: [Color] {
        if dark { return [Color(hex: 0x0E161A).opacity(0.16), Color(hex: 0x0E161A).opacity(0.16)] }
        if id == "paper" { return [Color(hex: 0xFFFDF8).opacity(0.24), Color(hex: 0xFAF5EC).opacity(0.09)] }
        return [.white.opacity(0.22), .white.opacity(0.08)]
    }

    /// conic 描边六段（从 300deg 起）：深色白高光，浅色白/墨交替。
    var glassRimColors: [Color] {
        if dark {
            return [.white.opacity(0.70), .white.opacity(0.10), .white.opacity(0.06),
                    .white.opacity(0.50), .white.opacity(0.08), .white.opacity(0.70)]
        }
        let ink = Color(hex: self.ink)
        return [.white.opacity(1.0), ink.opacity(0.09), .white.opacity(0.20),
                .white.opacity(0.95), ink.opacity(0.08), .white.opacity(1.0)]
    }

    /// conic 描边停靠点。
    var glassRimStops: [Double] { [0, 0.22, 0.42, 0.56, 0.76, 1] }

    /// 玻璃投影色（浅色用墨色淡影，深色用黑色）。
    var glassShadow: Color { dark ? .black : Color(hex: ink) }

    /// 选中项高光（`--lens-rest-bg` / `--lens-rest-shadow`）。
    var lensRestColors: [Color] {
        dark ? [.white.opacity(0.20), .white.opacity(0.11)]
            : [.white.opacity(0.62), .white.opacity(0.34)]
    }
    var lensStroke: Color { dark ? .white.opacity(0.16) : .white.opacity(0.70) }
    var lensShadow: Color { dark ? .clear : Color(hex: ink).opacity(0.12) }

    /// 卡片/内容区玻璃（`--content-glass-bg`）：比 dock 玻璃更轻，只叠渐变。
    var contentGloss: [Color] {
        dark ? [.white.opacity(0.13), .white.opacity(0.06), .white.opacity(0.09)]
            : [.white.opacity(0.34), .white.opacity(0.12), .white.opacity(0.22)]
    }
}

/// 毛玻璃容器：PWA 的 `.glass` 配方 —— 白渐变高光 + 深青/白底 + 模糊 +
/// conic 1pt 亮边 + 双层投影（深色）/ 墨色淡影（浅色）。
struct TFGlass: ViewModifier {
    var corner: CGFloat = 22
    var stroke: Double = 0.14
    /// 批次 27：Dock / 迷你播放条专用玻璃（PWA `.dock-glass`：`--dock-blur-bg`，几乎全透只留一层雾）。
    var dock: Bool = false
    @ObservedObject private var theme = TFTheme.shared

    func body(content: Content) -> some View {
        let p = theme.preset
        let g = p.glassGloss
        let shape = RoundedRectangle(cornerRadius: corner, style: .continuous)
        content
            .background {
                ZStack {
                    shape.fill(.ultraThinMaterial)
                    if dock {
                        // 对齐 PWA：只压一层很薄的底色（深色 16% 深青 / 浅色白渐变），不再叠白色高光与厚底。
                        shape.fill(
                            LinearGradient(
                                colors: p.dockGlassColors,
                                startPoint: .top, endPoint: .bottom
                            )
                        )
                    } else {
                        shape.fill(
                            LinearGradient(
                                stops: [
                                    .init(color: .white.opacity(g.0 * 1.35), location: 0),
                                    .init(color: .white.opacity(g.1 * 1.2), location: 0.46),
                                    .init(color: .white.opacity(g.2 * 1.3), location: 1)
                                ],
                                startPoint: .top, endPoint: .bottom
                            )
                        )
                        shape.fill(p.glassBase)
                    }
                }
                .compositingGroup()
                .saturation(dock ? 1.55 : 1.45)
                .shadow(color: p.glassShadow.opacity(p.dark ? 0.32 : 0.15), radius: p.dark ? 17 : 14, x: 0, y: p.dark ? 10 : 8)
                .shadow(color: p.glassShadow.opacity(p.dark ? 0.18 : 0.05), radius: 3, x: 0, y: p.dark ? 2 : 1)
            }
            .overlay {
                shape.strokeBorder(
                    AngularGradient(
                        gradient: Gradient(stops: zip(p.glassRimStops, p.glassRimColors).map { .init(color: $0.1, location: $0.0) }),
                        center: .center,
                        startAngle: .degrees(300),
                        endAngle: .degrees(660)
                    ),
                    lineWidth: 1
                )
            }
            .overlay {
                // PWA `--glass-rim`（158deg 白高光）：左上与右下回亮，和 conic 描边叠出玻璃的亮边。
                shape.strokeBorder(
                    LinearGradient(
                        stops: [
                            .init(color: .white.opacity(p.dark ? 0.58 : 0.95), location: 0),
                            .init(color: .white.opacity(p.dark ? 0.30 : 0.68), location: 0.14),
                            .init(color: .white.opacity(p.dark ? 0.12 : 0.16), location: 0.36),
                            .init(color: .white.opacity(0.06), location: 0.56),
                            .init(color: .white.opacity(p.dark ? 0.14 : 0.55), location: 0.78),
                            .init(color: .white.opacity(p.dark ? 0.40 : 0.95), location: 1)
                        ],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    ),
                    lineWidth: 0.9
                )
            }
            .overlay {
                // 顶部内侧白边（PWA `--glass-shadow` 的 inset 0 1px 0 white）
                shape.strokeBorder(
                    LinearGradient(colors: [.white.opacity(p.dark ? 0.26 : 0.9), .clear], startPoint: .top, endPoint: .bottom),
                    lineWidth: 0.8
                )
            }
    }
}

extension View {
    func tfGlass(corner: CGFloat = 22, stroke: Double = 0.14) -> some View {
        modifier(TFGlass(corner: corner, stroke: stroke))
    }
}

extension View {
    /// 底部 Dock / 迷你播放条玻璃：和 PWA 的 `.dock-glass` 一样透（背景只是被看不清，不是被盖住）。
    func tfDockGlass(corner: CGFloat, stroke: Double = 0.16) -> some View {
        modifier(TFGlass(corner: corner, stroke: stroke, dock: true))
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
            .frame(height: TFHead.bar)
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
        // 批次 28：隐藏的搜索页（常驻根视图、只切可见性）不能抢焦点，不然一打开 App 键盘就弹出来。
        // 只在 autoFocus 变成 true（搜索页可见且该弹键盘）时聚焦；离开搜索页时收起键盘。
        .onAppear {
            if autoFocus { isFocused = true }
        }
        .onChange(of: autoFocus) { on in
            // 批次 32：从 Dock 搜索球进来时按钮还占着第一响应者，同步设焦点会被抢回去 ——
            // 下一轮主线程 + 稍后再各设一次，确保键盘弹到搜索框（打开搜索页焦点就在输入框）。
            if on {
                DispatchQueue.main.async { isFocused = true }
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.12) {
                    if autoFocus { isFocused = true }
                }
            } else {
                isFocused = false
            }
        }
        .onDisappear { isFocused = false }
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

/// 页面顶部统一的垂直节奏（批次 32）：页签根页、推入详情页、设置子页共用 ——
/// 左上角胶囊（「播放到」/ 返回）同一高度（34pt，离安全区 5pt，与系统导航栏里「‹ 曲库」胶囊同高同位），
/// 下面隔 12pt 是 24pt 大标题（批次 33：由 30 改 24；曲库「N 首歌」单独保持 30pt）。
/// 之前曲库 / 歌单的锚点占了 VStack 间距（16 / 14）、更多页标题直接顶在最上面、
/// 设置页标题 32pt、搜索页 34pt，各页上下不齐、字号也不统一。
enum TFHead {
    static let top: CGFloat = 5
    static let bar: CGFloat = 34
    static let gap: CGFloat = 12
    static let title: CGFloat = 24
}

/// 页面大标题（PWA 的 h1）。
struct TFPageTitle: View {
    let text: String
    var count: String?
    /// 标题字号，默认跟随 `TFHead.title`（24pt）；曲库「N 首歌」单独传 30 保持不变。
    var size: CGFloat = TFHead.title

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(text)
                .font(.system(size: size, weight: .bold))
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
