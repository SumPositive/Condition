// VisitReportPage.swift
// 通院用レポートの紙面（A4縦 1枚）。白黒で印刷しても読み分けられるよう、色だけに頼らない

import SwiftUI

struct VisitReportPage: View {
    static let size = CGSize(width: 595, height: 842)
    private static let margin: CGFloat = 32

    let report: VisitReport
    let patientName: String
    let memo: String
    let createdAt: Date
    let symptomName: (String) -> String
    let medicineName: (String) -> String

    private let ink = Color.black
    private let sub = Color(white: 0.38)

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            header
            Group {
                pressureSection
                trendSection
                symptomSection
            }
            .fixedSize(horizontal: false, vertical: true)
            // 残りの高さは、余白より先に「伝えたいこと」へ渡す
            memoSection.layoutPriority(1)
            Spacer(minLength: 0)
            footer
        }
        .padding(Self.margin)
        .frame(width: Self.size.width, height: Self.size.height, alignment: .topLeading)
        .background(Color.white)
        .foregroundStyle(ink)
        .font(.system(size: 9.5))
        // アプリの文字サイズや外観の設定は、紙面に持ち込まない
        .environment(\.colorScheme, .light)
        .environment(\.dynamicTypeSize, .large)
    }

    /// 文字や線を画像にせず、拡大や印刷でも鮮明なPDFにする
    @MainActor
    func pdfData() -> Data? {
        let data = NSMutableData()
        var box = CGRect(origin: .zero, size: Self.size)
        guard let consumer = CGDataConsumer(data: data),
              let context = CGContext(consumer: consumer, mediaBox: &box, nil) else { return nil }
        let renderer = ImageRenderer(content: self)
        renderer.proposedSize = ProposedViewSize(Self.size)
        // 既定の倍率では位置が1pt単位に丸められ、0.5ptの罫線が消える
        renderer.scale = 4
        context.beginPDFPage(nil)
        renderer.render { _, draw in draw(context) }
        context.endPDFPage()
        context.closePDF()
        return 0 < data.length ? data as Data : nil
    }

    // MARK: - 見出し

    private var header: some View {
        HStack(alignment: .bottom) {
            VStack(alignment: .leading, spacing: 3) {
                Text("report.title").font(.system(size: 18, weight: .bold))
                Text(verbatim: dateText(report.from) + String(localized: "format.range.separator") + dateText(report.to))
                    .font(.system(size: 11, weight: .medium))
            }
            Spacer(minLength: 16)
            VStack(alignment: .trailing, spacing: 3) {
                HStack(alignment: .bottom, spacing: 6) {
                    Text("report.name").foregroundStyle(sub)
                    // 未入力なら、印刷してから手で書ける欄にする
                    Text(verbatim: patientName.isEmpty ? " " : patientName)
                        .font(.system(size: 12, weight: .medium))
                        .lineLimit(1)
                        .frame(width: 150, alignment: .leading)
                        .padding(.bottom, 2)
                        .background(alignment: .bottom) { line(sub, 0.5) }
                }
                Text(verbatim: String(format: String(localized: "report.created"), dateText(createdAt)))
                    .foregroundStyle(sub)
            }
        }
    }

    // MARK: - 血圧

    private var pressureSection: some View {
        section("metric.bloodPressurePulse", note: goalText) {
            if report.pressureRows.isEmpty {
                emptyText
            } else {
                table([
                    Column("report.slot", 70, .leading), Column("report.average", 90, unit: "mmHg"),
                    Column("report.range.systolic", 90, color: .bpSystolic),
                    Column("report.range.diastolic", 90, color: .bpDiastolic),
                    Column("metric.heartRate", 66, unit: "bpm", color: .metricPulse), Column("report.goalRate", 75),
                    Column("report.count", 50),
                ], rows: report.pressureRows.map { row in
                    [
                        String(localized: String.LocalizationValue(row.slot?.titleKey ?? "report.slot.all")),
                        "\(row.systolic) / \(row.diastolic)",
                        "\(row.systolicRange.lowerBound)–\(row.systolicRange.upperBound)",
                        "\(row.diastolicRange.lowerBound)–\(row.diastolicRange.upperBound)",
                        row.pulse.map(String.init) ?? "–",
                        row.goalRate.map { "\($0)%" } ?? "–",
                        "\(row.count)",
                    ]
                }, emphasized: 1, emphasizedSize: 12.5)
                Text("report.slot.note").font(.system(size: 8)).foregroundStyle(sub)
                VisitReportPressureChart(report: report, dateText: shortDateText)
                    .frame(height: 140)
                    .padding(.top, 2)
            }
        }
    }

    private var goalText: String {
        let hi = 0 < report.goalSystolic ? "\(report.goalSystolic)" : "–"
        let lo = 0 < report.goalDiastolic ? "\(report.goalDiastolic)" : "–"
        guard 0 < report.goalSystolic || 0 < report.goalDiastolic else { return String(localized: "report.goal.none") }
        return String(format: String(localized: "report.goal"), "\(hi) / \(lo)")
    }

    // MARK: - 体重・体温など

    @ViewBuilder
    private var trendSection: some View {
        if !report.trends.isEmpty {
            section("report.others") {
                table([
                    Column("report.item", 131, .leading), Column("report.first", 80), Column("report.latest", 80),
                    Column("report.change", 80), Column("report.range", 110), Column("report.count", 50),
                ], rows: report.trends.map { row in
                    [
                        "\(String(localized: row.metric.title)) (\(row.metric.unit))",
                        decimal(row.first), decimal(row.latest),
                        (0 < row.change ? "+" : "") + decimal(row.change),
                        "\(decimal(row.range.lowerBound))–\(decimal(row.range.upperBound))",
                        "\(row.count)",
                    ]
                }, emphasized: 2, labelColors: report.trends.map { $0.metric.metricColor })
            }
        }
    }

    // MARK: - 症状

    private var symptomSection: some View {
        section("report.symptoms") {
            if report.symptoms.isEmpty {
                emptyText
            } else {
                table([
                    Column("report.symptom", 122, .leading), Column("report.count", 36), Column("report.days", 36),
                    Column("symptom.severity.severe", 40), Column("symptom.severity.moderate", 48),
                    Column("symptom.severity.mild", 40), Column("report.duration", 76),
                    Column("report.medicine", 133, .leading),
                ], rows: report.symptoms.map { row in
                    [
                        symptomName(row.symptomID), "\(row.count)", "\(row.days)",
                        "\(row.severe)", "\(row.moderate)", "\(row.mild)",
                        row.averageDuration.map(durationText) ?? "–",
                        row.medicineIDs.isEmpty ? "–" : row.medicineIDs.map(medicineName).joined(separator: ", "),
                    ]
                }, emphasized: 0)
                if 0 < report.omittedSymptoms {
                    Text(verbatim: String(format: String(localized: "report.symptom.more"), report.omittedSymptoms))
                        .font(.system(size: 8)).foregroundStyle(sub)
                }
            }
        }
    }

    // MARK: - 伝えたいこと

    @ViewBuilder
    private var memoSection: some View {
        if !memo.isEmpty {
            section("report.memo") {
                Text(verbatim: memo)
                    .font(.system(size: 10))
                    .lineSpacing(1.5)
                    // 1枚に収めるため、残りの高さを超える分は省く
                    .truncationMode(.tail)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    private var footer: some View {
        HStack {
            Text("report.footer")
            Spacer()
            Text("app.name")
        }
        .font(.system(size: 8))
        .foregroundStyle(sub)
    }

    // MARK: - 部品

    private func section(
        _ title: LocalizedStringKey, note: String? = nil, @ViewBuilder content: () -> some View
    ) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(alignment: .firstTextBaseline) {
                Text(title).font(.system(size: 12, weight: .bold))
                Spacer()
                if let note { Text(verbatim: note) }
            }
            line(ink, 1)
            content()
        }
    }

    private struct Column {
        let title: LocalizedStringKey
        let width: CGFloat
        let alignment: Alignment
        let unit: String?
        // 測定項目の見出しだけに色を付ける
        let color: Color?

        init(_ title: LocalizedStringKey, _ width: CGFloat, _ alignment: Alignment = .trailing, unit: String? = nil, color: Color? = nil) {
            self.title = title
            self.width = width
            self.alignment = alignment
            self.unit = unit
            self.color = color
        }
    }

    /// 列幅を決めた表。幅の合計は紙面の幅（531）に合わせる。
    /// 長い名称が他の列を押し出さないよう、列ごとに1行へ収める
    private func table(
        _ columns: [Column], rows: [[String]], emphasized: Int, emphasizedSize: CGFloat = 9.5,
        labelColors: [Color] = []
    ) -> some View {
        VStack(spacing: 0) {
            HStack(alignment: .bottom, spacing: 0) {
                ForEach(columns.indices, id: \.self) { index in
                    let column = columns[index]
                    HStack(alignment: .firstTextBaseline, spacing: 2) {
                        Text(column.title)
                        if let unit = column.unit { Text(verbatim: unit).font(.system(size: 7)) }
                    }
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                    .foregroundStyle(column.color ?? sub)
                    .padding(column.alignment == .leading && 0 < index ? .leading : .trailing, 6)
                    .frame(width: column.width, alignment: column.alignment)
                }
            }
            .font(.system(size: 8.5))
            .foregroundStyle(sub)
            .padding(.bottom, 3)
            ForEach(rows.indices, id: \.self) { rowIndex in
                line(Color(white: 0.75), 0.5)
                HStack(alignment: .firstTextBaseline, spacing: 0) {
                    ForEach(columns.indices, id: \.self) { index in
                        let column = columns[index]
                        Text(verbatim: rows[rowIndex][index])
                            .foregroundStyle(index == 0 && labelColors.indices.contains(rowIndex) ? labelColors[rowIndex] : ink)
                            .font(index == emphasized ? .system(size: emphasizedSize, weight: .bold) : .system(size: 9.5))
                            .monospacedDigit()
                            .lineLimit(1)
                            .minimumScaleFactor(0.75)
                            .padding(column.alignment == .leading && 0 < index ? .leading : .trailing, 6)
                            .frame(width: column.width, alignment: column.alignment)
                    }
                }
                .padding(.vertical, 2.5)
            }
        }
    }

    private func line(_ color: Color, _ height: CGFloat) -> some View {
        Rectangle().fill(color).frame(height: height)
    }

    private var emptyText: some View {
        Text("report.none").foregroundStyle(sub)
    }

    // MARK: - 書式

    private func dateText(_ date: Date) -> String {
        let formatter = AppDateCalendar.formatter()
        formatter.setLocalizedDateFormatFromTemplate("yMMMd")
        return formatter.string(from: date)
    }

    private func shortDateText(_ date: Date) -> String {
        let formatter = AppDateCalendar.formatter()
        formatter.setLocalizedDateFormatFromTemplate("Md")
        return formatter.string(from: date)
    }

    private func decimal(_ tenfold: Int) -> String {
        String(format: "%.1f", Double(tenfold) / 10)
    }

    private func durationText(_ duration: TimeInterval) -> String {
        let formatter = DateComponentsFormatter()
        formatter.calendar = AppDateCalendar.gregorian
        formatter.unitsStyle = .abbreviated
        formatter.allowedUnits = duration < 3600 ? [.minute] : [.day, .hour, .minute]
        formatter.maximumUnitCount = 2
        return formatter.string(from: max(60, duration)) ?? "–"
    }
}

/// 期間比較の表でも使う
extension VisitReport.TrendRow.Metric {
    // 通院用レポートと期間比較で同じ項目色を使う
    var metricColor: Color {
        switch self {
        case .weight: .metricWeight
        case .bodyTemp: .metricTemperature
        case .bodyFat: .metricBodyFat
        case .skeletalMuscle: .metricMuscle
        }
    }

    var title: LocalizedStringResource {
        switch self {
        case .weight:         return "metric.weight"
        case .bodyTemp:       return "metric.bodyTemp"
        case .bodyFat:        return "metric.bodyFat"
        case .skeletalMuscle: return "metric.skeletalMuscle"
        }
    }

    var unit: String {
        switch self {
        case .weight:   return "kg"
        case .bodyTemp: return "℃"
        case .bodyFat, .skeletalMuscle: return "%"
        }
    }
}

// MARK: - 血圧のグラフ

/// 時間帯ごとの上・下血圧の推移。
/// Swift Charts は画面の外で描くと軸が欠けることがあるため、図形で直接描く
private struct VisitReportPressureChart: View {
    let report: VisitReport
    let dateText: (Date) -> String

    private let axisW: CGFloat = 24
    private let labelH: CGFloat = 12
    private let legendH: CGFloat = 14
    private let sub = Color(white: 0.38)

    /// 記録と目標が収まる20刻みの範囲
    private var bounds: ClosedRange<Double> {
        var values = report.points.flatMap { [$0.systolic, $0.diastolic] }
        values += [report.goalSystolic, report.goalDiastolic].filter { 0 < $0 }.map(Double.init)
        let low = ((values.min() ?? 60) / 20).rounded(.down) * 20
        let high = ((values.max() ?? 160) / 20).rounded(.up) * 20
        return low...max(high, low + 40)
    }

    var body: some View {
        VStack(spacing: 0) {
            legend.frame(height: legendH)
            GeometryReader { geo in
                let plot = CGRect(
                    x: axisW, y: 4, width: geo.size.width - axisW - 4, height: geo.size.height - labelH - 8
                )
                ZStack(alignment: .topLeading) {
                    grid(plot)
                    goals(plot)
                    ForEach(VisitReportSlot.allCases, id: \.self) { slot in series(slot, plot) }
                    dateLabels(plot)
                }
            }
        }
    }

    private func x(_ index: Int, _ plot: CGRect) -> CGFloat {
        // 点が端の線に重ならないよう、1点ぶんの幅の中央に置く
        plot.minX + plot.width * (CGFloat(index) + 0.5) / CGFloat(max(1, report.pointCount))
    }

    private func y(_ value: Double, _ plot: CGRect) -> CGFloat {
        plot.maxY - plot.height * (value - bounds.lowerBound) / (bounds.upperBound - bounds.lowerBound)
    }

    private func grid(_ plot: CGRect) -> some View {
        ForEach(Array(stride(from: bounds.lowerBound, through: bounds.upperBound, by: 20)), id: \.self) { value in
            Path { path in
                path.move(to: CGPoint(x: plot.minX, y: y(value, plot)))
                path.addLine(to: CGPoint(x: plot.maxX, y: y(value, plot)))
            }
            .stroke(Color(white: 0.85), lineWidth: 0.5)
            Text(verbatim: "\(Int(value))")
                .font(.system(size: 7)).monospacedDigit().foregroundStyle(sub)
                .frame(width: axisW - 4, alignment: .trailing)
                .position(x: (axisW - 4) / 2, y: y(value, plot))
        }
    }

    private func goals(_ plot: CGRect) -> some View {
        ForEach([report.goalSystolic, report.goalDiastolic].filter { 0 < $0 }, id: \.self) { goal in
            Path { path in
                path.move(to: CGPoint(x: plot.minX, y: y(Double(goal), plot)))
                path.addLine(to: CGPoint(x: plot.maxX, y: y(Double(goal), plot)))
            }
            .stroke(Color(red: 0.1, green: 0.55, blue: 0.25), style: StrokeStyle(lineWidth: 0.8, dash: [4, 3]))
        }
    }

    private func series(_ slot: VisitReportSlot, _ plot: CGRect) -> some View {
        let points = report.points.filter { $0.slot == slot }
        // 点が多い期間は、重ならない大きさまで小さくする
        let size = min(4.5, max(2.2, plot.width / CGFloat(max(1, report.pointCount)) * 0.7))
        return ForEach([\VisitReport.PressurePoint.systolic, \.diastolic], id: \.self) { key in
            let positions = points.map { CGPoint(x: x($0.index, plot), y: y($0[keyPath: key], plot)) }
            // 線は血圧の上下で色分けし、点の形と色で時間帯を区別する
            let color: Color = key == \VisitReport.PressurePoint.systolic ? .bpSystolic : .bpDiastolic
            Path { path in path.addLines(positions) }
                .stroke(color.opacity(0.75), lineWidth: 0.7)
            slot.marks(at: positions, size: size)
        }
    }

    private func dateLabels(_ plot: CGRect) -> some View {
        let last = report.pointCount - 1
        let count = min(5, report.pointCount)
        let indices = count < 2 ? [0] : (0..<count).map { last * $0 / (count - 1) }
        return ForEach(indices, id: \.self) { index in
            let date = AppDateCalendar.gregorian.date(
                byAdding: .day, value: index * report.daysPerPoint, to: report.from
            ) ?? report.from
            Text(verbatim: dateText(date))
                .font(.system(size: 7)).monospacedDigit().foregroundStyle(sub)
                .fixedSize()
                .position(x: x(index, plot), y: plot.maxY + labelH / 2 + 2)
        }
    }

    private var legend: some View {
        HStack(spacing: 12) {
            Text(report.daysPerPoint == 1 ? "report.chart.daily" : "report.chart.weekly")
            Spacer()
            ForEach(VisitReportSlot.allCases.filter { slot in report.points.contains { $0.slot == slot } }, id: \.self) { slot in
                HStack(spacing: 3) {
                    slot.marks(at: [CGPoint(x: 4, y: 4)], size: 5).frame(width: 8, height: 8)
                    Text(LocalizedStringKey(slot.titleKey))
                }
            }
            if 0 < report.goalSystolic || 0 < report.goalDiastolic {
                HStack(spacing: 3) {
                    Path { path in
                        path.move(to: CGPoint(x: 0, y: 4))
                        path.addLine(to: CGPoint(x: 14, y: 4))
                    }
                    .stroke(Color(red: 0.1, green: 0.55, blue: 0.25), style: StrokeStyle(lineWidth: 0.8, dash: [4, 3]))
                    .frame(width: 14, height: 8)
                    Text("report.goalLine")
                }
            }
        }
        .font(.system(size: 8))
        .foregroundStyle(sub)
    }
}

private extension VisitReportSlot {
    var color: Color {
        switch self {
        case .morning: return Color(red: 0.85, green: 0.35, blue: 0.0)
        case .daytime: return Color(white: 0.45)
        case .evening: return Color(red: 0.1, green: 0.3, blue: 0.75)
        }
    }

    /// 白黒でも見分けられるよう、朝は塗りの丸、昼は塗りの四角、夜は白抜きの丸にする
    @ViewBuilder
    func marks(at positions: [CGPoint], size: CGFloat) -> some View {
        let path = Path { path in
            for point in positions {
                let rect = CGRect(x: point.x - size / 2, y: point.y - size / 2, width: size, height: size)
                if self == .daytime { path.addRect(rect) } else { path.addEllipse(in: rect) }
            }
        }
        if self == .evening {
            path.fill(Color.white)
            path.stroke(color, lineWidth: 0.9)
        } else {
            path.fill(color)
        }
    }
}
