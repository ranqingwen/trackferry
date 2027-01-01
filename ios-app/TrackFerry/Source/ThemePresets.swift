import SwiftUI

/// 一套界面颜色。数值抄自 PWA 的 `web/src/theme.ts` 与 `web/src/app.css` 里各预设的变量，
/// 原生端和网页放在一起看是同一套配色。
struct TFPreset: Identifiable, Hashable {

    let id: String
    let label: String
    let note: String
    /// 深色还是浅色：决定状态栏、毛玻璃这些系统材质怎么取色。
    let dark: Bool

    let bg: UInt32
    let waterTop: UInt32
    let solid: UInt32
    let elevated: UInt32
    let elevated2: UInt32
    let cardSolid: UInt32
    let sheetSolid: UInt32
    /// 吸顶那几条栏的底色（再压一层透明度）。
    let bar: UInt32

    let ink: UInt32
    let inkBright: UInt32

    let stone: UInt32
    let stoneHi: UInt32
    let stoneDeep: UInt32
    let teal: UInt32
    let peach: UInt32
    let ok: UInt32
    let bad: UInt32
    let heart: UInt32

    /// 预览色块：底色、主墨、强调色。
    var swatches: [UInt32] { [bg, ink, stone] }
}

extension TFPreset {

    /// 夜渡深青（深色，默认）。
    static let night = TFPreset(
        id: "night", label: "夜渡深青", note: "深青夜水与琥珀灯火", dark: true,
        bg: 0x0D1417, waterTop: 0x17323A, solid: 0x11181B,
        elevated: 0x182226, elevated2: 0x1B2A30, cardSolid: 0x141E22, sheetSolid: 0x1A262A,
        bar: 0x0C1215,
        ink: 0xF6F3EC, inkBright: 0xFFFFFF,
        stone: 0xF4C95D, stoneHi: 0xF8D781, stoneDeep: 0xB99342,
        teal: 0x8FD3D6, peach: 0xFFC2A4, ok: 0x9FE0B4, bad: 0xFF8D78, heart: 0xEC6A5C
    )

    /// 玄墨纯黑（深色，OLED 暗室向）。
    static let obsidian = TFPreset(
        id: "obsidian", label: "玄墨纯黑", note: "暗室 OLED 极净黑底", dark: true,
        bg: 0x040506, waterTop: 0x090C0F, solid: 0x080A0C,
        elevated: 0x14171B, elevated2: 0x181C21, cardSolid: 0x101317, sheetSolid: 0x13161A,
        bar: 0x0C1215,
        ink: 0xF2F0EA, inkBright: 0xFFFFFF,
        stone: 0xF0C050, stoneHi: 0xF6D178, stoneDeep: 0xB08A3C,
        teal: 0x8FD3D6, peach: 0xFFC2A4, ok: 0x9FE0B4, bad: 0xFF8D78, heart: 0xEC6A5C
    )

    /// 晨雾青（浅色）。
    static let mist = TFPreset(
        id: "mist", label: "晨雾青", note: "清冷微青与琉璃海青", dark: false,
        bg: 0xEFF4F3, waterTop: 0xE1ECEA, solid: 0xF7FAF9,
        elevated: 0xFFFFFF, elevated2: 0xF1F6F5, cardSolid: 0xFFFFFF, sheetSolid: 0xF4F8F7,
        bar: 0xFFFFFF,
        ink: 0x152328, inkBright: 0x0C171B,
        stone: 0x3C7C86, stoneHi: 0x336E77, stoneDeep: 0x2F6770,
        teal: 0x1B7A85, peach: 0xC46A44, ok: 0x18754B, bad: 0xC8442E, heart: 0xD94C3E
    )

    /// 暖宣纸（浅色）。
    static let paper = TFPreset(
        id: "paper", label: "暖宣纸", note: "温润纸色与朱砂锦鲤橘", dark: false,
        bg: 0xF7F3EB, waterTop: 0xEDE6D9, solid: 0xFBF8F2,
        elevated: 0xFFFDF8, elevated2: 0xF4EFE4, cardSolid: 0xFFFDF8, sheetSolid: 0xF8F4EC,
        bar: 0xFDFAF4,
        ink: 0x26211C, inkBright: 0x181410,
        stone: 0xA8613A, stoneHi: 0x965430, stoneDeep: 0x8B4D2B,
        teal: 0x2A7672, peach: 0xC46A44, ok: 0x2B7347, bad: 0xC8442E, heart: 0xD94C3E
    )
}

/// 当前用的是哪一套界面颜色。
///
/// 颜色本身在 `TF` 里按这套预设现算；换预设时 `revision` 加一，根视图拿它当 `id`，
/// 整棵界面重画一遍，页面里那些已经算好的颜色才跟着变。
final class TFTheme: ObservableObject {

    static let shared = TFTheme()

    /// 四套预设：两深两浅。
    static let all: [TFPreset] = [.night, .obsidian, .mist, .paper]

    @Published private(set) var presetID: String
    @Published private(set) var revision = 0

    private static let key = "tf.theme.preset"

    private init() {
        let saved = UserDefaults.standard.string(forKey: Self.key)
        presetID = Self.all.contains { $0.id == saved } ? saved! : TFPreset.night.id
    }

    var preset: TFPreset {
        Self.all.first { $0.id == presetID } ?? .night
    }

    /// 系统材质、状态栏跟着走的明暗。
    var colorScheme: ColorScheme { preset.dark ? .dark : .light }

    func pick(_ id: String) {
        guard Self.all.contains(where: { $0.id == id }) else { return }
        UserDefaults.standard.set(id, forKey: Self.key)
        presetID = id
        revision += 1
    }
}

/// 跟主题走明暗：原来各处写死的 `.tfScheme()` 都换成它。
private struct TFSchemeModifier: ViewModifier {
    @ObservedObject var theme = TFTheme.shared

    func body(content: Content) -> some View {
        content.preferredColorScheme(theme.colorScheme)
    }
}

extension View {
    func tfScheme() -> some View { modifier(TFSchemeModifier()) }
}

/// 「界面颜色」选择面板：四套预设，各带三个色块。
struct ThemePickerSheet: View {

    @ObservedObject private var theme = TFTheme.shared
    @Environment(\.dismiss) private var dismiss

    /// 选中后先记着，面板收起时再真正换上 —— 根视图重画会把还开着的面板一起收掉。
    @State private var pending: String = TFTheme.shared.presetID
    var onPick: (String) -> Void

    var body: some View {
        NavigationStack {
            List {
                ForEach(TFTheme.all) { preset in
                    Button {
                        pending = preset.id
                    } label: {
                        HStack(spacing: 14) {
                            HStack(spacing: 0) {
                                ForEach(Array(preset.swatches.enumerated()), id: \.offset) { _, hex in
                                    Color(hex: hex)
                                        .frame(width: 22, height: 34)
                                }
                            }
                            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                            .overlay(
                                RoundedRectangle(cornerRadius: 8, style: .continuous)
                                    .strokeBorder(TF.ink.opacity(0.18), lineWidth: 0.5)
                            )

                            VStack(alignment: .leading, spacing: 3) {
                                Text(preset.label)
                                    .font(.system(size: 16, weight: .medium))
                                    .foregroundStyle(TF.ink)
                                Text(preset.note)
                                    .font(.system(size: 13))
                                    .foregroundStyle(TF.ink3)
                            }
                            Spacer(minLength: 8)
                            if pending == preset.id {
                                Image(systemName: "checkmark")
                                    .font(.system(size: 15, weight: .semibold))
                                    .foregroundStyle(TF.stone)
                            }
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
            .listStyle(.plain)
            .navigationTitle("界面颜色")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button("完成") { dismiss() }
                }
            }
        }
        .tfScheme()
        .onDisappear {
            if pending != theme.presetID { onPick(pending) }
        }
    }
}
