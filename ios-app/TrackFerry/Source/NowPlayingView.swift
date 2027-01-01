import SwiftUI

/// 全屏播放页：从 Dock 上方那条迷你播放条点进来的。
///
/// PWA 里这和「此刻」是同一套版式（封面 / 歌词、进度、播控、输出），
/// 所以这里直接复用 `HomeView`，只在外面加一个「收起」和水面背景。
struct NowPlayingView: View {

    @Environment(\.dismiss) private var dismiss

    var body: some View {
        ZStack(alignment: .topTrailing) {
            TFBackground()

            HomeView(
                onFindSongs: {},
                onOpenSearch: {},
                bottomInset: 24
            )

            Button {
                dismiss()
            } label: {
                Image(systemName: "chevron.down")
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(TF.ink2)
                    .frame(width: 44, height: 44)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("收起")
            .padding(.top, 6)
            .padding(.trailing, 10)
        }
        .preferredColorScheme(.dark)
    }
}
