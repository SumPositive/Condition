import SwiftUI

/// 広告帯とナビゲーションバーが見えるように、シートの上に余白を残す
private struct ScreenHelpDetent: CustomPresentationDetent {
    static func height(in context: Context) -> CGFloat? {
        // 高さが限られる場合も本文用に最大高さの7割を確保する
        max(context.maxDetentValue - 128, context.maxDetentValue * 0.7)
    }
}

/// ヘッダの疑問符から、画面ごとの操作説明を開く
struct ScreenHelpButton<Content: View>: View {
    let title: Text
    @ViewBuilder let content: () -> Content
    @State private var showsHelp = false

    var body: some View {
        Button {
            showsHelp = true
        } label: {
            // ヘルプは疑問符だけを表示し、名称は読み上げに残す
            Image(systemName: "questionmark.circle")
                .frame(minWidth: 34, minHeight: 32)
                .contentShape(Rectangle())
        }
        .accessibilityLabel(Text("button.help"))
        .sheet(isPresented: $showsHelp) {
            List {
                content()
            }
            .contentMargins(.top, 4, for: .scrollContent)
            .navigationTitle(title)
            .helpSheetCloseToolbar()
            // 初期表示では元のヘッダを残し、長い説明は上に引いて広げられるようにする
            .presentationDetents([.custom(ScreenHelpDetent.self), .large])
            .presentationDragIndicator(.visible)
        }
    }
}

/// 説明が折り返してもアイコンの右に本文をそろえる
struct HelpRow: View {
    let symbol: String
    let message: LocalizedStringKey

    init(_ symbol: String, _ message: LocalizedStringKey) {
        self.symbol = symbol
        self.message = message
    }

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Image(systemName: symbol)
                .foregroundStyle(Color.accentColor)
                .frame(width: 28)
                .accessibilityHidden(true)
            Text(message)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.vertical, 4)
    }
}

/// 複数の画面で見出しと情報アイコンを同じ位置に並べる
struct HelpTitle: View {
    let titleKey: LocalizedStringKey
    let helpKey: LocalizedStringKey
    var symbol = "info.circle"

    var body: some View {
        HStack(spacing: 4) {
            Text(titleKey)
            InlineHelpButton(helpKey, title: titleKey, symbol: symbol)
        }
    }
}

/// 項目の横には小さな情報アイコンを置き、短い説明は本文に合わせた高さで開く
struct InlineHelpButton: View {
    let messageKey: LocalizedStringKey
    let tight: Bool
    let title: LocalizedStringKey?
    let symbol: String
    @State private var showsHelp = false
    @State private var sheetContentHeight: CGFloat = 220

    init(_ messageKey: LocalizedStringKey, title: LocalizedStringKey? = nil,
         symbol: String = "info.circle", tight: Bool = false) {
        self.title = title
        self.symbol = symbol
        self.messageKey = messageKey
        self.tight = tight
    }

    var body: some View {
        Button {
            showsHelp = true
        } label: {
            Image(systemName: "info.circle")
                .font(.footnote.weight(.semibold))
                .foregroundStyle(Color.accentColor)
                .padding(tight ? 3 : 5)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text("button.help"))
        .accessibilityValue(title.map { Text($0) } ?? Text(verbatim: ""))
        .sheet(isPresented: $showsHelp) {
            ScrollView {
                HelpRow(symbol, messageKey)
                    .font(.body)
                    .foregroundStyle(Color.primary)
                    .lineLimit(nil)
                    .multilineTextAlignment(.leading)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(20)
                    .onGeometryChange(for: CGFloat.self, of: { $0.size.height }) { height in
                        sheetContentHeight = height
                    }
            }
            // 見出しの大文字化や行数制限をシートに持ち込まない
            .textCase(nil)
            .navigationTitle(Text(title ?? "button.help"))
            .helpSheetCloseToolbar()
            .presentationDetents([.height(min(sheetContentHeight + 128, 620)), .large])
            .presentationDragIndicator(.visible)
        }
    }
}

// MARK: - ヘルプシートの閉じるボタン

/// ヘルプシート左上に閉じるボタンを置く。
/// 環境シートなどと同じ見た目にするため、ナビゲーションバーのツールバーに置く
struct HelpSheetCloseToolbar: ViewModifier {
    @Environment(\.dismiss) private var dismiss

    func body(content: Content) -> some View {
        NavigationStack {
            content
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .topBarLeading) {
                        // 下向き矢印はシートを下へ閉じる操作と向きが一致する
                        Button {
                            dismiss()
                        } label: {
                            Image(systemName: "chevron.down")
                        }
                        .accessibilityLabel(Text("action.close"))
                    }
                }
        }
    }
}

extension View {
    /// ヘルプシートに閉じるボタン付きのナビゲーションバーを付ける
    func helpSheetCloseToolbar() -> some View {
        modifier(HelpSheetCloseToolbar())
    }
}

// MARK: - シートの背景色

extension Color {
    /// 標準のグループ背景へ、指定の色を淡く混ぜた色。
    ///
    /// 記録画面の上にシートが重なると、下の画面と同じ灰色ではどれを操作しているのか
    /// 分からなくなる。色相でシートの種類が分かるようにするために使う。
    /// ライト/ダークそれぞれで解決してから混ぜるのは、固定色を薄く敷くと
    /// ダークモードで白っぽく浮いてしまうため
    static func azTintedSheetBackground(_ tint: UIColor, amount: CGFloat = 0.07) -> Color {
        Color(UIColor { traits in
            let base = UIColor.systemGroupedBackground.resolvedColor(with: traits)
            let top = tint.resolvedColor(with: traits)
            var br: CGFloat = 0, bg: CGFloat = 0, bb: CGFloat = 0, ba: CGFloat = 0
            var tr: CGFloat = 0, tg: CGFloat = 0, tb: CGFloat = 0, ta: CGFloat = 0
            base.getRed(&br, green: &bg, blue: &bb, alpha: &ba)
            top.getRed(&tr, green: &tg, blue: &tb, alpha: &ta)
            return UIColor(
                red: br + (tr - br) * amount,
                green: bg + (tg - bg) * amount,
                blue: bb + (tb - bb) * amount,
                alpha: ba
            )
        })
    }
}
