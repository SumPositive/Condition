import SwiftUI

/// 広告帯とナビゲーションバーが見えるように、シートの上に余白を残す
private struct ScreenHelpDetent: CustomPresentationDetent {
    static func height(in context: Context) -> CGFloat? {
        // 高さが限られる場合も本文用に最大高さの7割を確保する
        max(context.maxDetentValue - 128, context.maxDetentValue * 0.7)
    }
}

/// ヘルプを開くボタンに共通の疑問符。
/// 本文より目立たないよう、小さく細いグレーの線にそろえる
struct HelpIcon: View {
    var font: Font = .caption

    var body: some View {
        Image(systemName: "questionmark.circle")
            .font(font.weight(.light))
            // .secondary だと親もグレーのとき二重に薄くなるので、色で指定する
            .foregroundStyle(Color.secondary)
    }
}

/// ヘッダの疑問符から、画面ごとの操作説明を開く
struct ScreenHelpButton<Content: View>: View {
    let title: Text
    /// 画面名の下に置くとき、高さを詰める
    var isCompact = false
    /// 項目の横に置くとき、InlineHelpButton と同じ小さな疑問符にする
    var isInline = false
    // 項目横のヘルプではボタンの余白とシートの高さを調整する
    var tight = false
    var fitsContent = false
    @ViewBuilder let content: () -> Content
    @State private var sheetContentHeight: CGFloat = 220
    @State private var showsHelp = false

    var body: some View {
        Button {
            showsHelp = true
        } label: {
            // ヘルプは疑問符だけを表示し、名称は読み上げに残す
            if isInline {
                HelpIcon()
                    .padding(tight ? 4 : 6)
                    .contentShape(Rectangle())
            } else {
                HelpIcon(font: .system(size: 14))
                    // 画面名の下では高さを詰めるぶん、押しやすいよう横幅を広めにとる
                    .frame(minWidth: isCompact ? 60 : 34, minHeight: isCompact ? 22 : 32)
                    .contentShape(Rectangle())
            }
        }
        .accessibilityLabel(Text("button.help"))
        .accessibilityValue(isInline ? title : Text(""))
        .sheet(isPresented: $showsHelp) {
            List {
                content()
            }
            // 見出しやボタンから引き継いだ文字の制限を解除する
            .font(.body)
            .foregroundStyle(Color.primary)
            .textCase(nil)
            .lineLimit(nil)
            .multilineTextAlignment(.leading)
            .contentMargins(.top, 4, for: .scrollContent)
            .onScrollGeometryChange(for: CGFloat.self) { [fitsContent] geometry in
                fitsContent ? geometry.contentSize.height : 0
            } action: { _, height in
                if 0 < height { sheetContentHeight = height }
            }
            .navigationTitle(title)
            .helpSheetCloseToolbar()
            // 初期表示では元のヘッダを残し、長い説明は上に引いて広げられるようにする
            .presentationDetents(fitsContent
                ? [.height(min(sheetContentHeight + 128, 620)), .large]
                : [.custom(ScreenHelpDetent.self), .large])
            .presentationDragIndicator(.visible)
        }
    }
}

/// ナビゲーションバー中央に置く、画面名とヘルプ。
/// ヘルプは画面名の右に置き、左右のボタンで幅が足りない画面だけ下に置く
struct ScreenTitleWithHelp<Content: View>: View {
    /// 書体を指定した Text を渡すと、標準のタイトル書体より優先される
    let title: Text
    /// ヘルプシートの見出し。省略時は画面名と同じ
    var helpTitle: Text? = nil
    var placesHelpBelow = false
    @ViewBuilder let content: () -> Content

    var body: some View {
        let layout = placesHelpBelow
            ? AnyLayout(VStackLayout(spacing: 0))
            : AnyLayout(HStackLayout(spacing: 0))
        layout {
            title
                // ナビゲーションバー標準のタイトルと同じ大きさ
                .font(.system(size: 17, weight: .semibold))
                .lineLimit(1)
                .minimumScaleFactor(0.5)
                .accessibilityAddTraits(.isHeader)
            ScreenHelpButton(title: helpTitle ?? title, isCompact: placesHelpBelow, content: content)
                .buttonStyle(.borderless)
        }
    }
}

/// 同じ画面に個別ヘルプがある項目は画面全体の説明から省く
/// 画面要素の説明は上から下へ、同じ行では左から右へ並べる
/// 説明が折り返してもアイコンの右に本文をそろえる
struct HelpRow: View {
    let symbol: String
    let message: LocalizedStringKey
    let color: Color
    /// プレミアムの機能の説明には、本文の上にバッジを付ける
    let isPremium: Bool

    /// color は、画面のボタンが青以外のときに同じ色を渡す
    init(_ symbol: String, _ message: LocalizedStringKey, color: Color = .accentColor, isPremium: Bool = false) {
        self.symbol = symbol
        self.message = message
        self.color = color
        self.isPremium = isPremium
    }

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Image(systemName: symbol)
                .foregroundStyle(color)
                .frame(width: 28)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                if isPremium { PremiumBadge() }
                Text(message)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.vertical, 4)
    }
}

/// 見出しと説明の行を1枚のカードにまとめる。説明が多いヘルプを目的ごとに分けるときに使う
struct HelpTopic<Content: View>: View {
    let title: LocalizedStringKey
    @ViewBuilder let content: Content

    init(_ title: LocalizedStringKey, @ViewBuilder content: () -> Content) {
        self.title = title
        self.content = content()
    }

    var body: some View {
        Section {
            VStack(alignment: .leading, spacing: 8) {
                Text(title)
                    .font(.headline)
                    .accessibilityAddTraits(.isHeader)
                content
                    .font(.subheadline)
            }
            .padding(.vertical, 6)
        }
        .listSectionSpacing(12)
    }
}

/// 複数の画面で見出しとヘルプの疑問符を同じ位置に並べる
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

/// 項目の横には小さな疑問符を置き、短い説明は本文に合わせた高さで開く
struct InlineHelpButton: View {
    let messageKey: LocalizedStringKey
    let tight: Bool
    /// シートのタイトル。何の説明か分かるよう、項目名を渡す
    let title: LocalizedStringKey
    let symbol: String

    init(_ messageKey: LocalizedStringKey, title: LocalizedStringKey, tight: Bool = false,
         symbol: String = "info.circle") {
        self.title = title
        self.messageKey = messageKey
        self.tight = tight
        self.symbol = symbol
    }

    var body: some View {
        // 短い説明も画面ヘルプと同じアイコン付きの行で表示する
        ScreenHelpButton(title: Text(title), isInline: true, tight: tight, fitsContent: true) {
            HelpRow(symbol, messageKey)
        }
        .buttonStyle(.plain)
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
