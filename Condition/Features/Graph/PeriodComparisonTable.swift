// PeriodComparisonTable.swift
// 期間比較の表。前の期間・後の期間・差を横に並べる

import SwiftUI

struct PeriodComparisonTable: View {
    let comparison: PeriodComparison
    let symptomName: (String) -> String

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            section("compare.pressure", comparison.pressureRows)
            section("compare.others", comparison.otherRows)
            section("compare.symptoms", comparison.symptomRows)
        }
        // 4列を横に並べるため、これより大きい文字では数値が途中で切れる
        .dynamicTypeSize(...DynamicTypeSize.accessibility1)
    }

    @ViewBuilder
    private func section(_ title: LocalizedStringKey, _ rows: [PeriodComparison.Row]) -> some View {
        if !rows.isEmpty {
            VStack(alignment: .leading, spacing: 0) {
                HStack(alignment: .bottom, spacing: 4) {
                    Text(title)
                        .font(.headline)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    Group {
                        Text("compare.before")
                        Text("compare.after")
                        Text("compare.difference")
                    }
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .modifier(ValueColumn())
                }
                .padding(.bottom, 6)
                ForEach(rows) { row in
                    Divider()
                    rowView(row)
                }
            }
            .padding()
            .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16))
        }
    }

    private func rowView(_ row: PeriodComparison.Row) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 4) {
            Text(verbatim: title(row))
                .foregroundStyle(labelColor(row))
                .font(.subheadline)
                .lineLimit(2)
                .minimumScaleFactor(0.7)
                .frame(maxWidth: .infinity, alignment: .leading)
            cell(row.before, row)
            cell(row.after, row)
            Text(verbatim: row.difference.map { text($0, row, signed: true) } ?? "–")
                .font(.subheadline.bold())
                .modifier(ValueColumn())
        }
        .padding(.vertical, 7)
        .accessibilityElement(children: .combine)
    }

    private func cell(_ cell: PeriodComparison.Cell?, _ row: PeriodComparison.Row) -> some View {
        VStack(alignment: .trailing, spacing: 1) {
            Text(verbatim: cell.map { text($0.values, row, signed: false) } ?? "–")
                .font(.subheadline)
            // 少ない回数の平均どうしを比べていないか、見て分かるようにする
            if let cell {
                Text(verbatim: String(format: String(localized: "compare.count"), cell.count))
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
        }
        .modifier(ValueColumn())
    }

    /// 数値の列。3列の幅をそろえ、長い値は縮めて1行に収める
    private struct ValueColumn: ViewModifier {
        func body(content: Content) -> some View {
            content
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.6)
                .frame(width: 68, alignment: .trailing)
        }
    }

    // MARK: - 書式

    // 項目名だけを色分けし、期間や症状の表示は変えない
    private func labelColor(_ row: PeriodComparison.Row) -> Color {
        switch row.kind {
        case .pulse: .metricPulse
        case .trend(let metric): metric.metricColor
        default: .primary
        }
    }

    private func title(_ row: PeriodComparison.Row) -> String {
        switch row.kind {
        case .pressure(let slot):
            return String(localized: String.LocalizationValue(slot?.titleKey ?? "report.slot.all"))
        case .goalRate:
            return String(localized: "report.goalRate") + " (%)"
        case .pulse:
            return String(localized: "metric.heartRate") + " (bpm)"
        case .trend(let metric):
            return "\(String(localized: metric.title)) (\(metric.unit))"
        case .symptom(let id):
            return symptomName(id)
        }
    }

    private func text(_ values: [Int], _ row: PeriodComparison.Row, signed: Bool) -> String {
        values.map { value in
            let number = row.isTenfold ? String(format: "%.1f", Double(value) / 10) : "\(value)"
            return signed && 0 < value ? "+" + number : number
        }
        .joined(separator: "/")
    }
}
