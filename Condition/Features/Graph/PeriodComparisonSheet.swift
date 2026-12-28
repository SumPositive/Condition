// PeriodComparisonSheet.swift
// 期間比較（プレミアム）。同じ長さの2つの期間の平均と症状を並べる

import SwiftData
import SwiftUI

struct PeriodComparisonSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Query(filter: #Predicate<BodyRecord> { $0.dateTime < bodyRecordGoalDate })
    private var records: [BodyRecord]
    @Query private var symptoms: [SymptomRecord]
    @AppStorage(UDefKeys.comparisonBasis) private var basis: ComparisonBasis = .previous
    /// 区切りの日（1970年からの秒数）。0 は未設定
    @AppStorage(UDefKeys.comparisonSplitDate) private var splitTime = 0.0
    @State private var period: GraphPeriod
    @State private var comparison: PeriodComparison?
    private let settings = AppSettings.shared

    /// 分析ページで見ていた期間の長さから始める
    init(period: GraphPeriod) {
        _period = State(initialValue: period)
    }

    private struct Condition: Equatable {
        let basis: ComparisonBasis
        let period: GraphPeriod
        let splitDate: Date
    }

    private var splitDate: Date {
        guard 0 < splitTime else {
            return AppDateCalendar.gregorian.date(byAdding: .day, value: -30, to: Date()) ?? Date()
        }
        return min(Date(timeIntervalSince1970: splitTime), Date())
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    conditionPanel
                    if let comparison {
                        periodLabels(comparison)
                        if comparison.isEmpty {
                            ContentUnavailableView("compare.none", systemImage: "calendar")
                        } else {
                            PeriodComparisonTable(comparison: comparison) { id in
                                (settings.symptomTags.tag(for: id) ?? SymptomTag(id: id)).symptomDisplayName
                            }
                        }
                    }
                }
                .padding()
            }
            .background(Color(.systemGroupedBackground))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button {
                        dismiss()
                    } label: {
                        Image(systemName: "chevron.down")
                    }
                    .accessibilityLabel(Text("action.close"))
                }
                ToolbarItem(placement: .principal) {
                    ScreenTitleWithHelp(title: Text("compare.title")) {
                        HelpRow("arrow.left.arrow.right", "guide.compare.purpose")
                        HelpRow("calendar", "guide.compare.basis")
                        HelpRow("plus.forwardslash.minus", "guide.compare.values")
                        HelpRow("bubble", "guide.compare.symptoms")
                    }
                }
            }
            // 記録全体を集計するので、条件が変わったときだけ計算する
            .onChange(
                of: Condition(basis: basis, period: period, splitDate: AppDateCalendar.gregorian.startOfDay(for: splitDate)),
                initial: true
            ) { _, condition in
                comparison = PeriodComparison(
                    records: records, symptoms: symptoms,
                    periods: condition.basis.periods(days: condition.period.rawValue, splitDate: condition.splitDate),
                    goalSystolic: settings.goalBpHi, goalDiastolic: settings.goalBpLo
                )
            }
            .onAppear { AppAnalytics.shared.logFeature("period_comparison_open") }
        }
        .azAppFontScale()
    }

    // MARK: - 条件

    private var conditionPanel: some View {
        VStack(alignment: .leading, spacing: 12) {
            AZRadioPicker(
                options: GraphPeriod.allCases,
                selection: $period,
                minOptionWidth: 0,
                maxOptionWidth: 120,
                horizontalPadding: 12,
                optionSpacing: 4,
                groupPadding: 2,
                wrapsOptions: false,
                fillsWidth: true
            ) { value in
                Text(LocalizedStringKey(value.shortLabel))
            }
            basisRows
            if basis == .split {
                DateButtonRow(
                    "compare.splitDate",
                    date: Binding(get: { splitDate }, set: { splitTime = $0.timeIntervalSince1970 }),
                    in: .distantPast...Date()
                )
                .font(.subheadline)
            }
        }
    }

    /// 比べる相手の選択。訳文が長くても切れないよう縦に並べる
    private var basisRows: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(ComparisonBasis.allCases) { option in
                Button {
                    basis = option
                } label: {
                    HStack(spacing: 10) {
                        Image(systemName: basis == option ? "checkmark.circle.fill" : "circle")
                            .foregroundStyle(basis == option ? Color.accentColor : Color.secondary)
                            .accessibilityHidden(true)
                        Text(LocalizedStringKey(option.titleKey))
                            .font(.subheadline)
                        Spacer(minLength: 0)
                    }
                    .frame(minHeight: 36)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(basis == option ? .isSelected : [])
            }
        }
    }

    private func periodLabels(_ comparison: PeriodComparison) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            periodLabel("compare.before", comparison.before)
            periodLabel("compare.after", comparison.after)
        }
        .font(.subheadline)
    }

    private func periodLabel(_ title: LocalizedStringKey, _ range: ClosedRange<Date>) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Text(title).foregroundStyle(.secondary)
            Text(verbatim: DateButtonRow.text(range.lowerBound) + String(localized: "format.range.separator") + DateButtonRow.text(range.upperBound))
                .monospacedDigit()
                .minimumScaleFactor(0.6)
        }
        // 前と後を見比べやすいよう、それぞれ1行に収める
        .lineLimit(1)
        .accessibilityElement(children: .combine)
    }
}
