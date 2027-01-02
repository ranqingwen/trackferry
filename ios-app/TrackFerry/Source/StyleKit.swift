import SwiftUI

// MARK: - 批次 10 风格统一组件（iOS 16.1 兼容，全部自绘，不用 iOS17 API）

/// 10.1 卡片式玻璃 Sheet 容器：sheet 内容的统一底（水面渐变 + 顶部把手 + 描边卡）。
/// iOS 16 没有 presentationBackground，全部自绘：把内容包在渐变底上，再画一条把手。
struct TFSheetChrome: ViewModifier {
    /// 顶部要不要画把手（有导航条的大 sheet 不用画）。
    var grabber: Bool = false

    func body(content: Content) -> some View {
        ZStack(alignment: .top) {
            LinearGradient(colors: [TF.waterTop, TF.bg], startPoint: .top, endPoint: .bottom)
                .ignoresSafeArea()
            content
            if grabber {
                Capsule()
                    .fill(TF.ink.opacity(0.22))
                    .frame(width: 40, height: 5)
                    .padding(.top, 6)
                    .allowsHitTesting(false)
                // 让把手浮在最上层但不挡手势。
                    .zIndex(2)
            }
        }
    }
}

extension View {
    func tfSheetChrome(grabber: Bool = false) -> some View {
        modifier(TFSheetChrome(grabber: grabber))
    }
}

/// 10.2 设置/列表通用的卡片容器与行组件。
struct TFCard<Content: View>: View {
    var corner: CGFloat = 16
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 0) { content }
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
            .frame(maxWidth: .infinity, alignment: .leading)
            // 卡片也走 PWA 的玻璃配方（白渐变高光 + conic 亮边 + 投影）。
            .tfGlass(corner: corner, stroke: 0.14)
    }
}

extension View {
    /// 把任意视图包进 TFCard。
    func tfCard(corner: CGFloat = 16) -> some View {
        TFCard(corner: corner) { self }
    }
}

/// 一行「图标 + 标题 + 说明」的设置面板行（和「更多」页的行同一套节奏）。
struct TFPanelRow: View {
    let icon: String
    let title: String
    var note: String = ""

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: icon)
                .font(.system(size: 16, weight: .light))
                .foregroundStyle(TF.ink)
                .frame(width: 24)
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.system(size: 15, weight: .medium))
                    .foregroundStyle(TF.ink)
                if !note.isEmpty {
                    Text(note)
                        .font(.system(size: 12))
                        .foregroundStyle(TF.ink3)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(.vertical, 10)
        .contentShape(Rectangle())
    }
}

/// 10.3 自绘吸顶标题条：放在 ScrollView 顶部的小条，滚动时保持可见（ZStack 顶层悬浮）。
/// 这是 iOS16 上最稳的「吸顶」实现：外层 overlay 一个毛玻璃条，随 scroll offset 淡入。
struct TFStickyHeader<Content: View>: View {
    var title: String
    var height: CGFloat = 44
    @ViewBuilder var content: () -> Content

    var body: some View {
        content()
            .safeAreaInset(edge: .top, spacing: 0) {
                HStack(spacing: 8) {
                    Text(title)
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(TF.ink)
                        .lineLimit(1)
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 16)
                .frame(height: height)
                .background(.ultraThinMaterial)
                .overlay(alignment: .bottom) {
                    Rectangle().fill(TF.lineSoft).frame(height: 0.5)
                }
            }
    }
}

/// 10.5 渡船品牌动效：呼吸 + 轻微起伏的 ferry 图标，用于空态和加载态。
struct TFBrandPulse: View {
    var size: CGFloat = 30
    @State private var on = false

    var body: some View {
        Image(systemName: "ferry.fill")
            .font(.system(size: size))
            .foregroundStyle(TF.stone.opacity(0.85))
            .scaleEffect(on ? 1.06 : 0.96)
            .offset(y: on ? -2 : 2)
            .animation(.easeInOut(duration: 1.8).repeatForever(autoreverses: true), value: on)
            .onAppear { on = true }
            .accessibilityHidden(true)
    }
}


// MARK: - 批次 12：对齐 PWA 的按钮 / 排序 / 折叠标题

/// 玻璃胶囊按钮（PWA 的 `.btn.glass-btn`：播放专辑、播放这个歌手…）。
struct TFGlassButton: View {
    let icon: String
    let title: String
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                Image(systemName: icon)
                    .font(.system(size: 12, weight: .semibold))
                Text(title)
                    .font(.system(size: 14, weight: .medium))
            }
            .foregroundStyle(TF.ink)
            .padding(.horizontal, 14)
            .frame(height: 38)
            .tfGlass(corner: 19, stroke: 0.2)
        }
        .buttonStyle(.plain)
    }
}

/// 下拉排序胶囊（PWA 的 SortChips 折叠式：当前排序 + 向下箭头）。
struct TFSortMenu<Content: View>: View {
    let title: String
    @ViewBuilder var menu: () -> Content

    var body: some View {
        Menu {
            menu()
        } label: {
            HStack(spacing: 6) {
                Text(title)
                    .font(.system(size: 14, weight: .medium))
                Image(systemName: "chevron.down")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(TF.ink3)
            }
            .foregroundStyle(TF.ink)
            .padding(.horizontal, 14)
            .frame(height: 36)
            .tfGlass(corner: 18, stroke: 0.18)
        }
    }
}

/// 可折叠的分组标题（PWA 的 `Fold`：箭头 + 标题 + 数量）。
struct TFFoldHead: View {
    let title: String
    let count: Int
    /// 数量文字要写成「60+」这种时直接给；不给就显示 `count`。
    var countLabel: String? = nil
    @Binding var open: Bool

    var body: some View {
        Button {
            withAnimation(.easeInOut(duration: 0.2)) { open.toggle() }
        } label: {
            HStack(spacing: 6) {
                Image(systemName: "chevron.down")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(TF.ink2)
                    .rotationEffect(.degrees(open ? 0 : -90))
                Text(title)
                    .font(.system(size: 19, weight: .semibold))
                    .foregroundStyle(TF.ink)
                Text(countLabel ?? "\(count)")
                    .font(.system(size: 14))
                    .foregroundStyle(TF.ink3)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}
