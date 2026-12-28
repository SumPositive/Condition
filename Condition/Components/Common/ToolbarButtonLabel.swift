import SwiftUI

/// ツールバーのアイコンの下に操作名を常に表示する
struct ToolbarButtonLabel: View {
    let systemImage: String
    let captionKey: LocalizedStringKey
    /// プレミアムの機能で、まだ使えないことを印で示す
    var showsPremiumMark = false

    var body: some View {
        // ツールバーの高さに収め、長い操作名は横幅に合わせて縮める
        VStack(spacing: 0) {
            Image(systemName: systemImage)
                .font(.system(size: 15, weight: .medium))
                .overlay(alignment: .topTrailing) {
                    if showsPremiumMark {
                        Image(systemName: PremiumBadge.symbolName)
                            .font(.system(size: 9))
                            .offset(x: 9, y: -2)
                    }
                }
            // 操作名は13pt固定とし、システムの文字サイズには連動させない
            Text(captionKey)
                .font(.system(size: 13, weight: .medium))
                .lineLimit(1)
                .minimumScaleFactor(0.7)
        }
        .frame(minWidth: 34, minHeight: 32)
        .contentShape(Rectangle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(captionKey))
        .accessibilityValue(showsPremiumMark ? Text("plan.plus") : Text(verbatim: ""))
    }
}
