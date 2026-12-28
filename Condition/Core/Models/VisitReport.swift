// VisitReport.swift
// 通院用レポート（A4 1枚）に載せる値の集計。紙面は VisitReportPage が描く

import Foundation

/// 家庭血圧を分けて見るための時間帯。区分名は利用者が変えられるので、測定時刻で分ける
enum VisitReportSlot: Int, CaseIterable {
    case morning, daytime, evening

    /// 朝 4:00〜11:59、昼 12:00〜17:59、夜 18:00〜翌3:59
    init(hour: Int) {
        switch hour {
        case 4..<12:  self = .morning
        case 12..<18: self = .daytime
        default:      self = .evening
        }
    }

    var titleKey: String {
        switch self {
        case .morning: return "report.slot.morning"
        case .daytime: return "report.slot.daytime"
        case .evening: return "report.slot.evening"
        }
    }
}

struct VisitReport {
    /// 血圧の1行（時間帯ごと、または全体）
    struct PressureRow {
        /// nil は全体
        let slot: VisitReportSlot?
        let count: Int
        let systolic: Int
        let diastolic: Int
        let systolicRange: ClosedRange<Int>
        let diastolicRange: ClosedRange<Int>
        /// 心拍数の記録がなければ nil
        let pulse: Int?
        /// 目標以下だった割合（%）。目標が未設定なら nil
        let goalRate: Int?
    }

    /// グラフの点。日ごと、期間が長いときは7日ごとの平均
    struct PressurePoint {
        let slot: VisitReportSlot
        let index: Int
        let systolic: Double
        let diastolic: Double
    }

    /// 体重・体温などの1行。値は10倍の整数で持つ
    struct TrendRow {
        enum Metric { case weight, bodyTemp, bodyFat, skeletalMuscle }
        let metric: Metric
        let count: Int
        let first: Int
        let latest: Int
        let average: Int
        let range: ClosedRange<Int>
        var change: Int { latest - first }
    }

    struct SymptomRow {
        let symptomID: String
        /// 期間に重なるエピソードの数（期間前から続いているものも含む）
        let count: Int
        let days: Int
        let severe: Int
        let moderate: Int
        let mild: Int
        /// 終息日時が分かるものだけの平均
        let averageDuration: TimeInterval?
        /// 使った回数の多い順
        let medicineIDs: [String]
    }

    static let maxSymptomRows = 5
    /// これより長い期間は、点が重ならないよう7日ごとに平均する
    private static let maxDailyPoints = 93

    let from: Date
    /// 最終日の日の初め
    let to: Date
    let goalSystolic: Int
    let goalDiastolic: Int
    let pressureRows: [PressureRow]
    let points: [PressurePoint]
    /// グラフの横軸に並ぶ点の数と、1点あたりの日数
    let pointCount: Int
    let daysPerPoint: Int
    /// 血圧のない記録も含めた、心拍数の平均と回数
    let pulse: (average: Int, count: Int)?
    let trends: [TrendRow]
    let symptoms: [SymptomRow]
    /// 行数の上限で載せられなかった症状の種類数
    let omittedSymptoms: Int

    var isEmpty: Bool { pressureRows.isEmpty && trends.isEmpty && symptoms.isEmpty }

    init(
        records: [BodyRecord],
        symptoms allSymptoms: [SymptomRecord],
        from fromDate: Date,
        to toDate: Date,
        goalSystolic: Int,
        goalDiastolic: Int,
        symptomLimit: Int = VisitReport.maxSymptomRows,
        now: Date = Date(),
        calendar: Calendar = AppDateCalendar.gregorian
    ) {
        let start = calendar.startOfDay(for: min(fromDate, toDate))
        let lastDay = calendar.startOfDay(for: max(fromDate, toDate))
        let end = calendar.date(byAdding: .day, value: 1, to: lastDay) ?? lastDay
        from = start
        to = lastDay
        self.goalSystolic = goalSystolic
        self.goalDiastolic = goalDiastolic

        let target = records
            .filter { start <= $0.dateTime && $0.dateTime < end }
            .sorted { $0.dateTime < $1.dateTime }

        // MARK: 血圧
        let pressures = target
            .filter { 0 < $0.nBpHi_mmHg && 0 < $0.nBpLo_mmHg }
            .map { (record: $0, slot: VisitReportSlot(hour: calendar.component(.hour, from: $0.dateTime))) }

        func row(_ slot: VisitReportSlot?) -> PressureRow? {
            let list = pressures.filter { slot == nil || $0.slot == slot }.map(\.record)
            let hi = list.map(\.nBpHi_mmHg), lo = list.map(\.nBpLo_mmHg)
            guard let hiMin = hi.min(), let hiMax = hi.max(), let loMin = lo.min(), let loMax = lo.max() else {
                return nil
            }
            let pulses = list.map(\.nPulse_bpm).filter { 0 < $0 }
            var goalRate: Int?
            if 0 < goalSystolic || 0 < goalDiastolic {
                // 片方だけ目標があるときは、その片方で判定する
                let met = list.filter {
                    (goalSystolic <= 0 || $0.nBpHi_mmHg <= goalSystolic)
                        && (goalDiastolic <= 0 || $0.nBpLo_mmHg <= goalDiastolic)
                }
                goalRate = Self.rounded(Double(met.count) * 100 / Double(list.count))
            }
            return PressureRow(
                slot: slot, count: list.count,
                systolic: Self.average(hi), diastolic: Self.average(lo),
                systolicRange: hiMin...hiMax, diastolicRange: loMin...loMax,
                pulse: pulses.isEmpty ? nil : Self.average(pulses),
                goalRate: goalRate
            )
        }
        let slotRows = VisitReportSlot.allCases.compactMap { row($0) }
        pressureRows = slotRows + (row(nil).map { [$0] } ?? [])

        // MARK: グラフ
        let dayCount = (calendar.dateComponents([.day], from: start, to: lastDay).day ?? 0) + 1
        let step = dayCount <= Self.maxDailyPoints ? 1 : 7
        daysPerPoint = step
        pointCount = (dayCount + step - 1) / step
        var buckets: [Int: [BodyRecord]] = [:]
        for item in pressures {
            var day = calendar.dateComponents(
                [.day], from: start, to: calendar.startOfDay(for: item.record.dateTime)
            ).day ?? 0
            // 日付が変わった後の夜の測定は、前の日の夜として扱う
            if item.slot == .evening, calendar.component(.hour, from: item.record.dateTime) < 4 {
                day = max(0, day - 1)
            }
            buckets[day / step * VisitReportSlot.allCases.count + item.slot.rawValue, default: []].append(item.record)
        }
        points = buckets.keys.sorted().compactMap { key in
            guard let list = buckets[key],
                  let slot = VisitReportSlot(rawValue: key % VisitReportSlot.allCases.count) else { return nil }
            return PressurePoint(
                slot: slot, index: key / VisitReportSlot.allCases.count,
                systolic: Double(list.reduce(0) { $0 + $1.nBpHi_mmHg }) / Double(list.count),
                diastolic: Double(list.reduce(0) { $0 + $1.nBpLo_mmHg }) / Double(list.count)
            )
        }

        // MARK: 体重・体温など
        let pulses = target.map(\.nPulse_bpm).filter { 0 < $0 }
        pulse = pulses.isEmpty ? nil : (Self.average(pulses), pulses.count)
        func trend(_ metric: TrendRow.Metric, _ value: (BodyRecord) -> Int) -> TrendRow? {
            let values = target.map(value).filter { 0 < $0 }
            guard let first = values.first, let latest = values.last,
                  let low = values.min(), let high = values.max() else { return nil }
            return TrendRow(metric: metric, count: values.count, first: first, latest: latest,
                            average: Self.average(values), range: low...high)
        }
        trends = [
            trend(.weight) { $0.nWeight_10Kg },
            trend(.bodyTemp) { $0.nTemp_10c },
            trend(.bodyFat) { $0.nBodyFat_10p },
            trend(.skeletalMuscle) { $0.nSkMuscle_10p },
        ].compactMap { $0 }

        // MARK: 症状
        // 継続中の症状を先の日付まで数えないよう、今より後は含めない
        let range = SymptomAnalysisRange(start: start, end: min(end, now), calendar: calendar)
        let present = allSymptoms.filter {
            SymptomSeverity.notPresent.rawValue < $0.nSeverity && range.overlaps($0)
        }
        let rows = Dictionary(grouping: present, by: \.sSymptomID).map { id, list in
            func count(_ severity: SymptomSeverity) -> Int {
                list.filter { $0.nSeverity == severity.rawValue }.count
            }
            let durations = list.compactMap(\.completedDuration).filter { 0 < $0 }
            let medicines = Dictionary(grouping: list.flatMap { Set($0.medicineIDs) }, by: { $0 })
            return SymptomRow(
                symptomID: id, count: list.count, days: range.symptomDays(list),
                severe: count(.severe), moderate: count(.moderate), mild: count(.mild),
                averageDuration: durations.isEmpty ? nil : durations.reduce(0, +) / Double(durations.count),
                medicineIDs: medicines
                    .sorted { ($1.value.count, $0.key) < ($0.value.count, $1.key) }
                    .map(\.key)
            )
        }
        .sorted { ($1.days, $1.count, $0.symptomID) < ($0.days, $0.count, $1.symptomID) }
        symptoms = Array(rows.prefix(symptomLimit))
        omittedSymptoms = max(0, rows.count - symptomLimit)
    }

    private static func rounded(_ value: Double) -> Int { Int(value.rounded()) }
    private static func average(_ values: [Int]) -> Int {
        rounded(Double(values.reduce(0, +)) / Double(max(1, values.count)))
    }
}
