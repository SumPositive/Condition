// SymptomTagRow.swift
// 症状・対処の選択で使う部品（タグの見た目と折り返しレイアウト）。
// 選択そのものは SymptomPickerSheet が担い、記録画面には選択済みだけを出す

import SwiftUI

// MARK: - タグの見た目

/// 選択状態を持つカプセル型のタグ。
/// 症状名・薬名はアイコンでは伝わらないので、文字だけで見せる
struct SymptomTagChip: View {
    let title: String
    let color: Color
    let isSelected: Bool
    /// 未選択時に縁取りだけ色を付ける特別タグ向けの色（塗りと文字は通常のタグと同じ）
    var unselectedBorder: Color? = nil
    /// 長押しの処理。Button の外側に onLongPressGesture を付けても
    /// Button がジェスチャを先に取るため届かないので、ここで受け取る
    var onLongPress: (() -> Void)? = nil
    let action: () -> Void

    /// 長押しが成立したか。離したときにタップを走らせないための目印
    @State private var didLongPress = false

    var body: some View {
        // Button + simultaneousGesture だと、長押しして離したときに
        // Button のアクションも走ってしまう（選択されてシートが閉じる）。
        // タップと長押しを自前で排他にする
        Text(title)
            .font(.callout)
            .fontWeight(isSelected ? .semibold : .regular)
            .foregroundStyle(foreground)
            .modifier(SymptomChipFrame(
                background: background,
                border: isSelected ? nil : unselectedBorder,
                horizontalPadding: 14,
                verticalPadding: 7
            ))
            .onTapGesture {
                // 長押し直後に指を離したときのタップは無視する
                if didLongPress {
                    didLongPress = false
                    return
                }
                action()
            }
            .onLongPressGesture(minimumDuration: 0.5) {
                guard let onLongPress else { return }
                didLongPress = true
                onLongPress()
            }
            .accessibilityAddTraits(.isButton)
    }

    // 選択は塗りつぶし＋白文字で示す。明度が大きく変わるので一目で分かる
    private var background: Color {
        isSelected ? color : Color(.secondarySystemBackground)
    }

    private var foreground: Color {
        isSelected ? .white : .primary
    }
}

/// タグの枠。1行ならカプセル形、行の幅に収まらず折り返したときは同じ丸みの角丸になる
struct SymptomChipFrame: ViewModifier {
    let background: Color
    var border: Color? = nil
    let horizontalPadding: CGFloat
    let verticalPadding: CGFloat

    /// 標準の文字サイズで1行のタグの高さの半分。カプセル形のままだと、
    /// 折り返したときに角の丸みが大きくなりすぎて文字が欠ける
    @ScaledMetric(relativeTo: .callout) private var cornerRadius: CGFloat = 18

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .circular)
        content
            .multilineTextAlignment(.center)
            .padding(.horizontal, horizontalPadding)
            .padding(.vertical, verticalPadding)
            .background(background, in: shape)
            .overlay {
                if let border {
                    shape.strokeBorder(border, lineWidth: 1.5)
                }
            }
            .contentShape(shape)
    }
}

enum SymptomTagKind {
    case symptom
    case trigger
    case medicine
}

/// 種類ごとのタグリストと辞書の引き先。
/// 選択シートや記録画面が種類で分岐せずに済むよう、ここへ集める
@MainActor
extension SymptomTagKind {

    /// 種類に対応するタグリスト。書き込むと AppSettings 経由で保存される
    var tagList: SymptomTagList {
        get {
            switch self {
            case .symptom:  return AppSettings.shared.symptomTags
            case .trigger:  return AppSettings.shared.triggerTags
            case .medicine: return AppSettings.shared.medicineTags
            }
        }
        nonmutating set {
            switch self {
            case .symptom:  AppSettings.shared.symptomTags = newValue
            case .trigger:  AppSettings.shared.triggerTags = newValue
            case .medicine: AppSettings.shared.medicineTags = newValue
            }
        }
    }

    /// 種類ごとの色。記録画面のチップ・選択シートのチップと背景・分析の表示でそろえる。
    /// 症状＝オレンジ系、直前の状況＝紫系、対処＝青系で、並んだ3行を色で見分けられるようにする
    var chipColor: Color {
        switch self {
        case .symptom:  return .orange
        case .trigger:  return .purple
        case .medicine: return .blue
        }
    }

    /// 選択シートの背景に淡く混ぜる色
    var sheetTint: UIColor {
        switch self {
        case .symptom:  return .systemOrange
        case .trigger:  return .systemPurple
        case .medicine: return .systemBlue
        }
    }

    /// 種類に応じた表示名
    func displayName(of tag: SymptomTag) -> String {
        switch self {
        case .symptom:  return tag.symptomDisplayName
        case .trigger:  return tag.triggerDisplayName
        case .medicine: return tag.medicineDisplayName
        }
    }

    /// 辞書の ID（登録順）
    var catalogIDs: [String] {
        switch self {
        case .symptom:  return SymptomCatalog.visibleIDs
        case .trigger:  return TriggerCatalog.all.map(\.id)
        case .medicine: return MedicineCatalog.all.map(\.id)
        }
    }

    /// 辞書にある ID か
    func isCatalogID(_ id: String) -> Bool {
        switch self {
        case .symptom:  return SymptomCatalog.entry(for: id) != nil
        case .trigger:  return TriggerCatalog.entry(for: id) != nil
        case .medicine: return MedicineCatalog.entry(for: id) != nil
        }
    }

    /// 辞書のローカライズ名
    func catalogName(for id: String) -> String? {
        switch self {
        case .symptom:  return SymptomCatalog.entry(for: id)?.localizedName
        case .trigger:  return TriggerCatalog.entry(for: id)?.localizedName
        case .medicine: return MedicineCatalog.entry(for: id)?.localizedName
        }
    }

    /// 入力された名前に完全一致する辞書の ID
    func catalogMatchingID(forName name: String) -> String? {
        switch self {
        case .symptom:  return SymptomCatalog.matchingID(forName: name)
        case .trigger:  return TriggerCatalog.matchingID(forName: name)
        case .medicine: return MedicineCatalog.matchingID(forName: name)
        }
    }

    /// 入力中の文字に似た辞書の ID
    func catalogSuggestionIDs(forInput input: String) -> [String] {
        switch self {
        case .symptom:  return SymptomCatalog.suggestions(forInput: input).map(\.id)
        case .trigger:  return TriggerCatalog.suggestions(forInput: input).map(\.id)
        case .medicine: return MedicineCatalog.suggestions(forInput: input).map(\.id)
        }
    }
}

// MARK: - 折り返しレイアウト

/// 幅に収まらなくなったら次の行へ送る単純なレイアウト。
/// タグ名の長さは言語で大きく変わるので、固定の列数では破綻する
struct FlowLayout: Layout {
    var spacing: CGFloat = 8
    /// 行内の寄せ方。選択済みタグを右の「＞」に揃えたい場面で .trailing を使う
    var alignment: HorizontalAlignment = .leading
    /// 幅の指定なしで測られたとき、全項目を1行に並べた幅ではなく一番長い項目の幅を返すか。
    /// ViewThatFits で「折り返せば横に置けるか」を判定したい場面で使う
    var idealFitsWidestItem: Bool = false

    /// 項目の大きさ。行の幅より長い項目は、行の幅の中で折り返した大きさにする
    private func itemSize(_ subview: LayoutSubview, maxWidth: CGFloat) -> CGSize {
        let size = subview.sizeThatFits(.unspecified)
        guard maxWidth < size.width else { return size }
        return subview.sizeThatFits(ProposedViewSize(width: maxWidth, height: nil))
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let widest = idealFitsWidestItem
            ? subviews.map { $0.sizeThatFits(.unspecified).width }.max() : nil
        let maxWidth = proposal.width ?? widest ?? .infinity
        let rows = arrange(subviews: subviews, maxWidth: maxWidth)
        let height = rows.reduce(CGFloat.zero) { $0 + $1.height } +
            spacing * CGFloat(max(rows.count - 1, 0))
        let width = rows.map(\.width).max() ?? 0
        return CGSize(width: min(width, maxWidth), height: height)
    }

    func placeSubviews(
        in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()
    ) {
        let rows = arrange(subviews: subviews, maxWidth: bounds.width)
        var y = bounds.minY
        for row in rows {
            // 右寄せのときは、その行の余りぶんだけ開始位置をずらす
            var x = alignment == .trailing
                ? bounds.maxX - row.width
                : bounds.minX
            for index in row.indices {
                let size = itemSize(subviews[index], maxWidth: bounds.width)
                subviews[index].place(
                    at: CGPoint(x: x, y: y + (row.height - size.height) / 2),
                    proposal: ProposedViewSize(size)
                )
                x += size.width + spacing
            }
            y += row.height + spacing
        }
    }

    private struct Row {
        var indices: [Int] = []
        var width: CGFloat = 0
        var height: CGFloat = 0
    }

    private func arrange(subviews: Subviews, maxWidth: CGFloat) -> [Row] {
        var rows: [Row] = []
        var current = Row()
        for index in subviews.indices {
            let size = itemSize(subviews[index], maxWidth: maxWidth)
            let needed = current.indices.isEmpty ? size.width : current.width + spacing + size.width
            if !current.indices.isEmpty, maxWidth < needed {
                rows.append(current)
                current = Row()
                current.indices = [index]
                current.width = size.width
                current.height = size.height
            } else {
                current.indices.append(index)
                current.width = needed
                current.height = max(current.height, size.height)
            }
        }
        if !current.indices.isEmpty { rows.append(current) }
        return rows
    }
}

// MARK: - 行の当たり判定

extension View {
    /// Form のセル全体をタップ領域にする。
    /// 既定の行インセットを消して自分で余白を持ち、行いっぱいに広がるようにしないと、
    /// 中身の幅までしか反応せず「ラベルを押しても開かない」状態になる
    func azFullWidthRow() -> some View {
        frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
            .listRowInsets(EdgeInsets(top: 8, leading: 16, bottom: 8, trailing: 16))
    }
}
