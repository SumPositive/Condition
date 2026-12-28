// PeriodComparison.swift
// 期間比較（プレミアム）の期間の決め方と、2つの期間を並べた行

import Foundation

/// 何と比べるか。どれを選んでも、2つの期間は同じ長さにそろえる
enum ComparisonBasis: String, CaseIterable, Identifiable {
    /// 今日までの期間と、その直前
    case previous
    /// 今日までの期間と、前の年の同じ時期
    case lastYear
    /// 薬を変えた日など、選んだ日の前と、その日から後
    case split

    var id: String { rawValue }

    var titleKey: String {
        switch self {
        case .previous: return "compare.basis.previous"
        case .lastYear: return "compare.basis.lastYear"
        case .split:    return "compare.basis.split"
        }
    }

    /// 比べる2つの期間。どちらも最初と最後の日を含む
    func periods(
        days: Int, splitDate: Date, now: Date = Date(), calendar: Calendar = AppDateCalendar.gregorian
    ) -> (before: ClosedRange<Date>, after: ClosedRange<Date>) {
        let today = calendar.startOfDay(for: now)
        func day(_ offset: Int, from date: Date) -> Date {
            calendar.date(byAdding: .day, value: offset, to: date) ?? date
        }
        let length = max(1, days)
        let recent = day(1 - length, from: today)...today
        switch self {
        case .previous:
            return (day(-length, from: recent.lowerBound)...day(-1, from: recent.lowerBound), recent)
        case .lastYear:
            // うるう日をまたいでも長さが変わらないよう、最後の日から数え直す
            let last = calendar.date(byAdding: .year, value: -1, to: today) ?? today
            return (day(1 - length, from: last)...last, recent)
        case .split:
            let start = min(calendar.startOfDay(for: splitDate), today)
            // 区切りの日からまだ日が浅ければ、前の期間も同じ長さまで縮める
            let elapsed = (calendar.dateComponents([.day], from: start, to: today).day ?? 0) + 1
            let actual = min(length, elapsed)
            return (day(-actual, from: start)...day(-1, from: start), start...day(actual - 1, from: start))
        }
    }
}

struct PeriodComparison {
    struct Cell: Equatable {
        /// 血圧は上・下の2つ、ほかは1つ
        let values: [Int]
        let count: Int
    }

    struct Row: Identifiable {
        enum Kind: Hashable {
            /// nil は全体
            case pressure(VisitReportSlot?)
            case goalRate
            case pulse
            case trend(VisitReport.TrendRow.Metric)
            /// 値は症状のあった日数、count は回数
            case symptom(String)
        }
        let kind: Kind
        /// 記録がなければ nil
        let before: Cell?
        let after: Cell?

        var id: Kind { kind }
        /// 後の期間 − 前の期間。表に出る値どうしの差にする
        var difference: [Int]? {
            guard let before, let after else { return nil }
            return zip(after.values, before.values).map { $0 - $1 }
        }
        /// 値を10倍の整数で持つか
        var isTenfold: Bool {
            if case .trend = kind { return true }
            return false
        }
    }

    let before: ClosedRange<Date>
    let after: ClosedRange<Date>
    let pressureRows: [Row]
    let otherRows: [Row]
    let symptomRows: [Row]

    var isEmpty: Bool { pressureRows.isEmpty && otherRows.isEmpty && symptomRows.isEmpty }

    init(
        records: [BodyRecord],
        symptoms: [SymptomRecord],
        periods: (before: ClosedRange<Date>, after: ClosedRange<Date>),
        goalSystolic: Int,
        goalDiastolic: Int,
        now: Date = Date(),
        calendar: Calendar = AppDateCalendar.gregorian
    ) {
        before = periods.before
        after = periods.after
        func summary(_ range: ClosedRange<Date>) -> VisitReport {
            VisitReport(
                records: records, symptoms: symptoms, from: range.lowerBound, to: range.upperBound,
                goalSystolic: goalSystolic, goalDiastolic: goalDiastolic,
                symptomLimit: .max, now: now, calendar: calendar
            )
        }
        let old = summary(periods.before), new = summary(periods.after)

        func row(_ kind: Row.Kind, _ cell: (VisitReport) -> Cell?) -> Row? {
            let result = Row(kind: kind, before: cell(old), after: cell(new))
            return result.before == nil && result.after == nil ? nil : result
        }
        func pressure(_ report: VisitReport, _ slot: VisitReportSlot?) -> VisitReport.PressureRow? {
            report.pressureRows.first { $0.slot == slot }
        }

        let slots: [VisitReportSlot?] = [nil] + VisitReportSlot.allCases
        pressureRows = slots.compactMap { slot in
            row(.pressure(slot)) { report in
                pressure(report, slot).map { Cell(values: [$0.systolic, $0.diastolic], count: $0.count) }
            }
        } + [
            row(.goalRate) { report in
                pressure(report, nil).flatMap { all in all.goalRate.map { Cell(values: [$0], count: all.count) } }
            }
        ].compactMap { $0 }

        let metrics: [VisitReport.TrendRow.Metric] = [.weight, .bodyTemp, .bodyFat, .skeletalMuscle]
        otherRows = [
            row(.pulse) { report in report.pulse.map { Cell(values: [$0.average], count: $0.count) } }
        ].compactMap { $0 } + metrics.compactMap { metric in
            row(.trend(metric)) { report in
                report.trends.first { $0.metric == metric }.map { Cell(values: [$0.average], count: $0.count) }
            }
        }

        // 使い始める前の期間は「症状なし」と区別し、0日ではなく記録なしとして扱う
        let firstDate = (records.map(\.dateTime) + symptoms.map(\.startAt)).min()
        func isCovered(_ range: ClosedRange<Date>) -> Bool {
            guard let firstDate else { return false }
            return calendar.startOfDay(for: firstDate) <= range.upperBound
        }
        func symptomCell(_ report: VisitReport, _ range: ClosedRange<Date>, _ id: String) -> Cell? {
            guard isCovered(range) else { return nil }
            let found = report.symptoms.first { $0.symptomID == id }
            return Cell(values: [found?.days ?? 0], count: found?.count ?? 0)
        }
        let ids = Set((old.symptoms + new.symptoms).map(\.symptomID))
        let beforeRange = periods.before, afterRange = periods.after
        symptomRows = ids.map { id in
            Row(
                kind: .symptom(id),
                before: symptomCell(old, beforeRange, id),
                after: symptomCell(new, afterRange, id)
            )
        }
        .sorted { lhs, rhs in
            // どちらかの期間で長く続いた症状を上に置く
            func key(_ row: Row) -> Int { max(row.before?.values.first ?? 0, row.after?.values.first ?? 0) }
            func name(_ row: Row) -> String {
                if case .symptom(let id) = row.kind { return id }
                return ""
            }
            return (key(rhs), name(lhs)) < (key(lhs), name(rhs))
        }
    }
}
