import SwiftUI

/// 超长文字不截断，改成左右来回滚动（跑马灯）。
///
/// 批次 35：播放页歌名 / 歌手专辑、底部来源胶囊、迷你播放条、列表行、专辑 / 歌手方块里
/// 放不下的长文字都改成这样滚着显示，不再变成省略号。
/// 宽度够时原样静态显示；放不下就从开头匀速滚到末尾，再滚回开头，一直来回。
struct TFMarqueeText: View {

    let text: String
    var font: Font = .system(size: 15, weight: .medium)
    var color: Color = TF.ink
    /// 外层固定高度：GeometryReader 需要确定的宽度，所以由外面给一个行高。
    var height: CGFloat = 20
    /// 滚动速度（pt / 秒）。
    var speed: Double = 26
    /// 放得下时的对齐方式（居中头像下面的歌手名之类）。
    var alignment: Alignment = .leading

    @State private var textW: CGFloat = 0
    @State private var boxW: CGFloat = 0
    @State private var startedKey: String = ""
    @State private var offset: CGFloat = 0

    private var overflow: CGFloat { max(textW - boxW, 0) }

    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width
            Text(text)
                .font(font)
                .foregroundStyle(color)
                .lineLimit(1)
                .fixedSize(horizontal: true, vertical: false)
                .background(
                    GeometryReader { tg in
                        Color.clear
                            .onAppear { textW = tg.size.width }
                            .onChange(of: tg.size.width) { v in textW = v }
                    }
                )
                .offset(x: -offset)
                .frame(width: w, height: height, alignment: overflow > 1 ? .leading : alignment)
                .clipped()
                .onAppear {
                    boxW = w
                    sync()
                }
                .onChange(of: w) { v in
                    boxW = v
                    sync()
                }
                .onChange(of: text) { _ in
                    startedKey = ""
                    offset = 0
                    sync()
                }
                .onChange(of: textW) { _ in
                    sync()
                }
        }
        .frame(height: height)
    }

    private func sync() {
        guard boxW > 0, textW > 0 else { return }
        let key = "\(text)|\(Int(boxW))|\(Int(textW))"
        guard key != startedKey else { return }
        startedKey = key
        let over = overflow
        withAnimation(nil) { offset = 0 }
        guard over > 1 else { return }
        let dur = max(Double(over) / max(speed, 1), 0.5)
        DispatchQueue.main.async {
            withAnimation(.linear(duration: dur).repeatForever(autoreverses: true)) {
                offset = over
            }
        }
    }
}
