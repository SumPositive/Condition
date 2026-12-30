// ConditionTests.swift

import Testing
import Foundation
import SwiftData
import HealthKit
@testable import Condition

// MARK: - 既存テスト

@Suite("ValueFormatter Tests")
struct ValueFormatterTests {

    @Test("週開始曜日を変えても曜日見出しと月初の空欄が揃う")
    func calendarWeekStartLayout() {
        var calendar = AppDateCalendar.gregorian
        let monthStart = calendar.date(from: DateComponents(year: 2026, month: 10, day: 1))!
        // 2026年10月1日は木曜日
        calendar.firstWeekday = 1
        #expect(AppDateCalendar.weekdayIndices(in: calendar) == [0, 1, 2, 3, 4, 5, 6])
        #expect(AppDateCalendar.leadingEmptyDays(for: monthStart, in: calendar) == 4)
        calendar.firstWeekday = 2
        #expect(AppDateCalendar.weekdayIndices(in: calendar) == [1, 2, 3, 4, 5, 6, 0])
        #expect(AppDateCalendar.leadingEmptyDays(for: monthStart, in: calendar) == 3)
        calendar.firstWeekday = 7
        #expect(AppDateCalendar.weekdayIndices(in: calendar) == [6, 0, 1, 2, 3, 4, 5])
        #expect(AppDateCalendar.leadingEmptyDays(for: monthStart, in: calendar) == 5)
    }

    @Test("和暦設定でも日付計算と書き出しの年は西暦")
    func gregorianCalendarAndFormatter() {
        let date = AppDateCalendar.gregorian.date(
            from: DateComponents(year: 2026, month: 10, day: 5)
        )!
        // 和暦8年の日付を記録と書き出しでは2026年として扱う
        #expect(Calendar(identifier: .japanese).component(.year, from: date) == 8)
        #expect(Calendar(identifier: .buddhist).component(.year, from: date) == 2569)
        #expect(AppDateCalendar.gregorian.component(.year, from: date) == 2026)
        for localeID in ["ja_JP", "en_US", "ko_KR", "zh_TW"] {
            let formatter = AppDateCalendar.formatter()
            formatter.locale = Locale(identifier: localeID)
            formatter.calendar = AppDateCalendar.gregorian
            formatter.dateFormat = "yyyyMMdd"
            #expect(formatter.string(from: date) == "20261005")
        }
    }

    @Test("整数値の変換")
    func integerFormat() {
        #expect(ValueFormatter.format(120, decimals: 0) == "120")
        #expect(ValueFormatter.format(0,   decimals: 0) == "")
        #expect(ValueFormatter.format(-1,  decimals: 0) == "")
    }

    @Test("小数1桁の変換")
    func decimal1Format() {
        #expect(ValueFormatter.format(650, decimals: 1) == "65.0")
        #expect(ValueFormatter.format(365, decimals: 1) == "36.5")
        #expect(ValueFormatter.format(235, decimals: 1) == "23.5")
    }

    /// 2026/10/3（土）16:25（端末のタイムゾーン）
    private static let sampleDate: Date = {
        var components = DateComponents(year: 2026, month: 10, day: 3, hour: 16, minute: 25)
        components.calendar = Calendar(identifier: .gregorian)
        return components.date!
    }()

    /// 強弱を付ける範囲の文字列（空白は狭い空白なども普通の空白へ揃える）
    private static func fieldTexts(_ localeID: String) -> (all: String, minor: [String], monthDay: String?, time: String?) {
        let text = DateTimeDisplay.attributedString(for: sampleDate, locale: Locale(identifier: localeID))
        let ranges = DateTimeDisplay.fieldRanges(in: text)
        func plain(_ value: AttributedSubstring) -> String {
            String(String(value.characters).map { $0.isWhitespace ? " " : $0 })
        }
        return (
            plain(text[text.startIndex..<text.endIndex]),
            ranges.minor.map { plain(text[$0]) },
            ranges.monthDay.map { plain(text[$0]) },
            ranges.time.map { plain(text[$0]) }
        )
    }

    @Test("日時の共通表示：並び順は iOS の言語・地域の設定に従い、曜日の前後と先頭の年の後ろは半角スペース、後ろの年の前の / は残す")
    func dateTimeDisplayFollowsSystemOrder() {
        #expect(Self.fieldTexts("ja_JP").all == "2026 10/3 土 16:25")
        #expect(Self.fieldTexts("en_US").all == "Sat 10/3/2026 4:25 PM")
        // 日が先の地域では日/月の順になる
        #expect(Self.fieldTexts("en_GB").all == "Sat 03/10/2026 16:25")
        // 年の後ろの「. 」も半角スペースにし、月/日の間の区切りは iOS の書式のまま残す
        #expect(Self.fieldTexts("ko_KR").all == "2026 10. 3 토 오후 4:25")
        #expect(Self.fieldTexts("ko_KR").minor == ["2026", "토"])
    }

    @Test("日時の共通表示：続いた空白は半角スペース1つにまとめる")
    func dateTimeDisplayCollapsesSpaces() {
        let collapsed = DateTimeDisplay.collapsedSpaces(AttributedString("a  b \u{202F}c d"))
        #expect(String(collapsed.characters) == "a b c d")
    }

    @Test("日時の共通表示：年・曜日（残した年の前の / 込み）、月/日（区切り込み）、時刻（午前午後込み）を分けて強調する")
    func dateTimeDisplayFieldRanges() {
        let ja = Self.fieldTexts("ja_JP")
        #expect(ja.minor == ["2026", "土"])
        #expect(ja.monthDay == "10/3")
        #expect(ja.time == "16:25")

        let en = Self.fieldTexts("en_US")
        #expect(en.minor == ["Sat", "/", "2026"])
        #expect(en.monthDay == "10/3")
        #expect(en.time == "4:25 PM")

        let gb = Self.fieldTexts("en_GB")
        #expect(gb.monthDay == "03/10")
    }

    @Test("日時の共通表示：和暦の設定でも年は西暦で出す")
    func dateTimeDisplayUsesGregorianYear() {
        #expect(Self.fieldTexts("ja_JP@calendar=japanese").minor.first == "2026")
        // 元号の位置に「西暦」を出さない
        #expect(Self.fieldTexts("ja_JP@calendar=japanese").all == "2026 10/3 土 16:25")
    }

    @Test("和暦の設定でも年月の見出しに「西暦」を付けない")
    func monthHeaderOmitsEra() {
        let formatter = DateFormatter()
        formatter.locale = AppDateCalendar.gregorianLocale(Locale(identifier: "ja_JP@calendar=japanese"))
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.timeZone = TimeZone(identifier: "Asia/Tokyo")
        formatter.setLocalizedDateFormatFromTemplate("yMMMM")
        let date = Calendar(identifier: .gregorian).date(from: DateComponents(
            timeZone: TimeZone(identifier: "Asia/Tokyo"), year: 2026, month: 10, day: 5))!
        #expect(formatter.string(from: date) == "2026年10月")
    }
}

// AppSettings.shared.dateOptHourMap（UserDefaults 共有）を退避・復元するため直列化する
@Suite("DateOpt Tests", .serialized)
struct DateOptTests {

    @Test("autoDateOpt: 6時台は dateOptHourMap で設定された区分を返す")
    @MainActor
    func autoDateOptByHourMap() {
        let settings = AppSettings.shared
        // 共有設定（UserDefaults連動）を汚さないよう、テスト後に必ず元へ戻す
        let original = settings.dateOptHourMap
        defer { settings.dateOptHourMap = original }

        // 既存UserDefaultsに依存しないよう、24時間ぶんの既知マップを用意し6時台に cat01（起床時 既定）を割り当てる
        var map = Array(repeating: DateOpt.cat02.rawValue, count: 24)
        map[6] = DateOpt.cat01.rawValue
        settings.dateOptHourMap = map

        let cal = Calendar(identifier: .gregorian)
        var comps = cal.dateComponents([.year, .month, .day], from: Date())
        comps.hour = 6; comps.minute = 30
        let date = cal.date(from: comps)!
        #expect(settings.autoDateOpt(for: date) == .cat01)
    }
}

@Suite("BodyRecord Tests")
struct BodyRecordTests {

    @Test("yearMonth 計算")
    func yearMonth() {
        let cal = Calendar(identifier: .gregorian)
        var comps = DateComponents()
        comps.year = 2024; comps.month = 3; comps.day = 15
        let date = cal.date(from: comps)!
        let record = BodyRecord(dateTime: date)
        #expect(record.yearMonth == 202403)
    }

    @Test("goalDate 判定")
    func goalDateDetection() {
        let normal = BodyRecord(dateTime: Date())
        let goal   = BodyRecord(dateTime: BodyRecord.goalDate)
        #expect(!normal.isGoalRecord)
        #expect(goal.isGoalRecord)
    }
}

// MARK: - 症状分析テスト

@Suite("Symptom Analysis Tests")
struct SymptomAnalysisTests {

    private let calendar = Calendar(identifier: .gregorian)

    private func date(_ day: Int, hour: Int = 0) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: 9, day: day, hour: hour))!
    }

    @Test("継続症状は期間内で重なる日だけ数える")
    func ongoingRecordCountsOverlappingDays() {
        let record = SymptomRecord(startAt: date(1, hour: 12), symptomID: "headache")
        record.severity = .moderate
        record.bOngoing = true
        let range = SymptomAnalysisRange(start: date(3), end: date(6), calendar: calendar)

        #expect(!range.containsStart(record))
        #expect(range.overlaps(record))
        #expect(range.symptomDays([record]) == 3)
    }

    @Test("終息日時不明は開始日のみ数え、なしは症状日へ含めない")
    func unknownEndAndAbsentRecordsStayDistinct() {
        let unknownEnd = SymptomRecord(startAt: date(3, hour: 10), symptomID: "headache")
        unknownEnd.severity = .mild
        let absent = SymptomRecord(startAt: date(4, hour: 10), symptomID: "headache")
        absent.severity = .notPresent
        let range = SymptomAnalysisRange(start: date(3), end: date(6), calendar: calendar)

        #expect(range.symptomDays([unknownEnd, absent]) == 1)
    }
}

// MARK: - 分析ページ配置テスト

@Suite("Analysis Layout Tests")
struct AnalysisLayoutTests {

    @Test("初期配置では血圧・体重・症状の順に全図表を振り分ける")
    func initialAnalysisLayout() {
        let layout = AnalysisLayout.initial
        #expect(layout.title(in: .one) == String(localized: "metric.bloodPressure"))
        #expect(layout.title(in: .two) == String(localized: "metric.weight"))
        #expect(layout.title(in: .three) == String(localized: "analysis.symptoms"))
        #expect(layout.visiblePanels(in: .one) == [
            .statBloodPressureSummary, .graphBloodPressure, .statBloodPressureDistribution,
            .statBloodPressureRatio, .statBloodPressureByCategory, .statBloodPressure24Hours,
            .statBloodPressureLeftRight, .statSleepStartBloodPressure, .statSleepDurationBloodPressure,
            .graphHeartRate, .graphPulsePressure,
        ])
        #expect(layout.visiblePanels(in: .two) == [
            .statWeightSummary, .graphWeight, .graphWeightChange, .graphBMI,
            .statWeightBloodPressure, .statBodyTemperatureSummary, .graphBodyTemperature,
        ])
        #expect(layout.visiblePanels(in: .three) == [
            .symptomOverview, .symptomCalendar, .symptomFrequency, .symptomSummary, .symptomTriggers,
        ])
        #expect(layout.hiddenPanels == [
            .graphBodyFat, .graphSkeletalMuscle, .statBodyTemperature24Hours, .statBodyTemperatureDistribution,
        ])
        // 再読み込み時に不足や重複の補正が発生しないことを確認する
        var normalized = layout
        normalized.normalize()
        #expect(normalized == layout)
    }

    @Test("旧グラフと統計の配置をページ1と2へ移行する")
    func migratesLegacyLayout() {
        let layout = AnalysisLayout.migrated(
            graphOrder: [GraphKind.weight.rawValue, GraphKind.bp.rawValue],
            hiddenGraphs: [GraphKind.bp.rawValue],
            statOrder: [StatSection.weightSummary.rawValue, StatSection.bpSummary.rawValue],
            hiddenStats: [StatSection.bpSummary.rawValue],
            statDays: GraphPeriod.sixMonths.rawValue
        )

        #expect(Array(layout.page1.prefix(2)) == [.graphWeight, .graphBloodPressure])
        #expect(Array(layout.page2.prefix(2)) == [.statWeightSummary, .statBloodPressureSummary])
        #expect(layout.hidden.contains(.graphBloodPressure))
        #expect(layout.hidden.contains(.statBloodPressureSummary))
        // 期間は既定で同期（分析1の値を使う）なので、旧統計の期間は分析2の保存値に引き継がれていることを見る
        #expect(layout.period2 == GraphPeriod.sixMonths.rawValue)
        #expect(layout.period(in: .one) == .month)
        // 分析3は症状の概要を先頭に、症状の図表を初期順で並べる
        #expect(layout.page3 == [
            .symptomOverview, .symptomCalendar, .symptomFrequency, .symptomSummary, .symptomTriggers,
        ])
        let allPanels = layout.page1 + layout.page2 + layout.page3
        #expect(allPanels.count == AnalysisPanelID.allCases.count)
        #expect(Set(allPanels).count == allPanels.count)
    }

    @Test("非表示の図表をページへ移動すると表示する")
    func movingHiddenPanelToPageMakesItVisible() {
        var layout = AnalysisLayout.migrated(
            graphOrder: GraphKind.allCases.map(\.rawValue),
            hiddenGraphs: [GraphKind.bp.rawValue],
            statOrder: StatSection.allCases.map(\.rawValue),
            hiddenStats: [],
            statDays: GraphPeriod.threeMonths.rawValue
        )

        layout.move(.graphBloodPressure, to: .three)

        #expect(!layout.page1.contains(.graphBloodPressure))
        #expect(layout.page3.last == .graphBloodPressure)
        #expect(!layout.hidden.contains(.graphBloodPressure))
    }

    @Test("非表示へ移動すると表示ページから除外する")
    func movingPanelToHiddenRemovesItFromVisiblePanels() {
        var layout = AnalysisLayout.migrated(
            graphOrder: GraphKind.allCases.map(\.rawValue),
            hiddenGraphs: [],
            statOrder: StatSection.allCases.map(\.rawValue),
            hiddenStats: [],
            statDays: GraphPeriod.threeMonths.rawValue
        )

        layout.moveToHidden(.graphBloodPressure)

        #expect(!layout.visiblePanels(in: .one).contains(.graphBloodPressure))
        #expect(layout.hiddenPanels.contains(.graphBloodPressure))
    }
}

// MARK: - 複数回測定テスト

@Suite("Measurement Sample Tests")
struct MeasurementSampleTests {

    @Test("測定値は項目ごとに最大5回へ制限される")
    func samplesAreLimitedToFiveTrials() {
        let record = BodyRecord()
        // 外部データから6回以上渡されても保存上限を超えないことを確認する
        record.measurementSampleSet = MeasurementSampleSet(
            bpHi: [120, 121, 122, 123, 124, 125],
            bpLo: [70, 71, 72, 73, 74, 75],
            pulse: [],
            weight: [],
            temp: [],
            bodyFat: [],
            skMuscle: []
        )

        #expect(record.measurementSampleSet?.bpHi == [120, 121, 122, 123, 124])
        #expect(record.measurementSampleSet?.bpLo == [70, 71, 72, 73, 74])
        #expect(record.measurementSampleSet?.trialCount == 5)
    }

    @Test("測定値が全て空なら通常記録として扱われる")
    func emptySamplesAreNotStored() {
        let record = BodyRecord()
        record.measurementSampleSet = MeasurementSampleSet(
            bpHi: [nil],
            bpLo: [nil],
            pulse: [],
            weight: [],
            temp: [],
            bodyFat: [],
            skMuscle: []
        )

        #expect(record.measurementSampleSet == nil)
        #expect(record.sMeasurementSamples.isEmpty)
    }

    @Test("壊れた測定値JSONは平均記録として扱わない")
    func corruptedSamplesAreIgnored() {
        let record = BodyRecord()
        record.sMeasurementSamples = "{broken-json"

        #expect(record.measurementSampleSet == nil)
    }

    @Test("空セルの初回操作はプレースホルダー値を確定する")
    func firstDialActionAcceptsPlaceholder() {
        let first = MeasurementSampleDialLogic.acceptedValue(
            currentValue: nil,
            placeholder: 120,
            proposedValue: 121,
            hasInputText: false
        )
        let second = MeasurementSampleDialLogic.acceptedValue(
            currentValue: 120,
            placeholder: 120,
            proposedValue: 121,
            hasInputText: false
        )

        #expect(first == 120)
        #expect(second == 121)
    }

    @Test("テンキー入力中とプレースホルダーなしでは操作値を採用する")
    func dialActionUsesProposedValueWithoutApplicablePlaceholder() {
        let typing = MeasurementSampleDialLogic.acceptedValue(
            currentValue: nil,
            placeholder: 120,
            proposedValue: 125,
            hasInputText: true
        )
        let noPlaceholder = MeasurementSampleDialLogic.acceptedValue(
            currentValue: nil,
            placeholder: nil,
            proposedValue: 130,
            hasInputText: false
        )

        #expect(typing == 125)
        #expect(noPlaceholder == 130)
    }

    @Test("「次へ」は項目を順に進み、最後の項目では次の回へ進む")
    func nextCellDestination() {
        func next(_ column: Int, _ trial: Int, trials: Int) -> MeasurementNextCellLogic.Destination {
            MeasurementNextCellLogic.destination(
                columnIndex: column, trial: trial, columnCount: 3, trialCount: trials, maxTrials: 5
            )
        }
        #expect(next(0, 0, trials: 1) == .cell(columnIndex: 1, trial: 0))
        #expect(next(2, 0, trials: 2) == .cell(columnIndex: 0, trial: 1))
        #expect(next(2, 1, trials: 2) == .newTrial)
        // 最大回数まで入れたら先頭へ戻す
        #expect(next(2, 4, trials: 5) == .cell(columnIndex: 0, trial: 0))
    }

    @Test("編集直後は未変更で値や入力に差があると変更済みになる")
    func editChangeDetection() {
        let initial = MeasurementAverageChangeLogic.hasUnsavedChanges(
            isEditing: true,
            hasAnyValue: true,
            hasInputText: false,
            matchesInitialSnapshot: true
        )
        let valueChanged = MeasurementAverageChangeLogic.hasUnsavedChanges(
            isEditing: true,
            hasAnyValue: true,
            hasInputText: false,
            matchesInitialSnapshot: false
        )
        let typing = MeasurementAverageChangeLogic.hasUnsavedChanges(
            isEditing: true,
            hasAnyValue: true,
            hasInputText: true,
            matchesInitialSnapshot: true
        )

        #expect(!initial)
        #expect(valueChanged)
        #expect(typing)
    }

    @Test("保存した測定値セットは空行を含まず往復できる")
    func measurementSampleSetRoundTripsWithoutEmptyRows() {
        let record = BodyRecord()
        // 2行目を空のまま保存したときに相当する、空行を詰めた状態
        record.measurementSampleSet = MeasurementSampleSet(
            bpHi: [120, 124],
            bpLo: [80, 82],
            pulse: [65, nil]
        )

        let restored = record.measurementSampleSet

        #expect(restored?.trialCount == 2)
        #expect(restored?.bpHi == [120, 124])
        // 一部の列だけ空の行は測定として有効なので残る
        #expect(restored?.pulse == [65, nil])
    }

    @Test("ばらつきが大きいとき平均から最も離れた値を主因とする")
    func outlierDetectionPicksFarthestValue() {
        // 血圧上（赤しきい値10）: 120,122,160 → SD約18で赤。主因は160（添字2）
        let indices = MeasurementOutlierLogic.outlierIndices(
            values: [120, 122, 160], redThreshold: 10
        )

        #expect(indices == [2])
    }

    @Test("ばらつきが小さければ主因を示さない")
    func outlierDetectionSkipsSmallVariation() {
        // 120,122,124 → SD約1.6で赤域に届かない
        let indices = MeasurementOutlierLogic.outlierIndices(
            values: [120, 122, 124], redThreshold: 10
        )

        #expect(indices.isEmpty)
    }

    @Test("未入力を飛ばして添字を返し、2件未満では判定しない")
    func outlierDetectionHandlesEmptyCells() {
        // 空セルを挟んでも、元の配列上の位置を返す
        let withGap = MeasurementOutlierLogic.outlierIndices(
            values: [120, nil, 122, 160], redThreshold: 10
        )
        // 1件だけではばらつきを論じられない
        let single = MeasurementOutlierLogic.outlierIndices(
            values: [120, nil, nil], redThreshold: 10
        )

        #expect(withGap == [3])
        #expect(single.isEmpty)
    }

    @Test("同じだけ離れた値が複数あるときは全てを主因とする")
    func outlierDetectionMarksTiedValues() {
        // 2回測定で大きく開いた場合、どちらが誤りとも言えないので両方を示す
        let indices = MeasurementOutlierLogic.outlierIndices(
            values: [110, 150], redThreshold: 10
        )

        #expect(indices == [0, 1])
    }

    @Test("増やしただけで触っていない回は平均にも試行値にも含めない")
    @MainActor
    func untouchedTrialIsIgnored() throws {
        let context = ModelContext(try makeInMemoryContainer())
        let viewModel = RecordEditViewModel(mode: .addNew)
        viewModel.nBpHi_mmHg = 120
        viewModel.addTrial()

        try viewModel.save(context: context)

        let saved = try #require(context.fetch(FetchDescriptor<BodyRecord>()).first)
        #expect(saved.nBpHi_mmHg == 120)
        #expect(saved.measurementSampleSet == nil)
    }

    @Test("前の回に戻って直しても、各回の値が混ざらない")
    @MainActor
    func selectingTrialKeepsReadingsSeparate() {
        let viewModel = RecordEditViewModel(mode: .addNew)
        viewModel.nBpHi_mmHg = 120
        viewModel.addTrial()
        viewModel.nBpHi_mmHg = 130
        viewModel.selectTrial(0)
        #expect(viewModel.nBpHi_mmHg == 120)
        viewModel.nBpHi_mmHg = 124
        viewModel.selectTrial(1)
        #expect(viewModel.nBpHi_mmHg == 130)
        #expect(DialTrialLogic.values(for: .bpHi, in: viewModel.currentTrials) == [124, 130])

        viewModel.removeActiveTrial()
        #expect(viewModel.trials.count == 1)
        #expect(viewModel.nBpHi_mmHg == 124)
    }

    @Test("ダイアル式で保存した複数回の記録は、各回の値をダイアル式で直せる")
    @MainActor
    func dialRecordReopensWithTrials() throws {
        let context = ModelContext(try makeInMemoryContainer())
        let viewModel = RecordEditViewModel(mode: .addNew)
        viewModel.weightEnabled = true
        viewModel.nWeight_10Kg = 675
        viewModel.nBpHi_mmHg = 120
        viewModel.addTrial()
        viewModel.weightEnabled = false
        viewModel.nBpHi_mmHg = 130
        try viewModel.save(context: context)
        let saved = try #require(context.fetch(FetchDescriptor<BodyRecord>()).first)
        #expect(saved.measurementSampleSet?.usesDial == true)

        let editor = RecordEditViewModel(mode: .edit(saved))
        #expect(!editor.isModified)
        #expect(editor.trials.count == 2)
        #expect(editor.nBpHi_mmHg == 120)
        editor.selectTrial(1)
        #expect(editor.nBpHi_mmHg == 130)
        #expect(!editor.weightEnabled)
        editor.nBpHi_mmHg = 124
        try editor.save(context: context)
        #expect(saved.nBpHi_mmHg == 122)
        #expect(saved.nWeight_10Kg == 675)
        #expect(saved.measurementSampleSet?.bpHi == [120, 124])
    }

    @Test("印の無い以前の記録も、保存した方式を見分けて開く")
    func opensLegacySamplesInOriginalStyle() {
        // ダイアル式：測らなかった項目は空
        #expect(MeasurementSampleSet(bpHi: [120, 122], bpLo: [80, 82]).opensInDial)
        #expect(MeasurementSampleSet(bpHi: [120, 122], weight: [675]).opensInDial)
        // 表形式：測らなかった項目は回数分の nil
        let empty: [Int?] = [nil, nil]
        #expect(!MeasurementSampleSet(
            bpHi: [120, 122], bpLo: [80, 82], pulse: empty, weight: empty,
            temp: empty, bodyFat: empty, skMuscle: empty
        ).opensInDial)
        // 印があれば、残り方に関係なく従う
        #expect(!MeasurementSampleSet(bpHi: [120, 122], usesDial: false).opensInDial)
        #expect(MeasurementSampleSet(bpHi: [120, nil], usesDial: true).opensInDial)
    }

    @Test("各回の平均と合わない以前の記録は、メモだけ直しても値が変わらない")
    @MainActor
    func legacyMismatchKeepsRecordedValue() throws {
        let context = ModelContext(try makeInMemoryContainer())
        let record = BodyRecord(dateTime: Date(), dateOpt: .cat02)
        // 1回目だけ追加し、2回目の 130 は追加せずに保存した記録
        record.nBpHi_mmHg = 130
        record.measurementSampleSet = MeasurementSampleSet(bpHi: [120])
        context.insert(record)

        let editor = RecordEditViewModel(mode: .edit(record))
        #expect(editor.nBpHi_mmHg == 130)
        editor.sNote1 = "memo"
        try editor.save(context: context)
        #expect(record.nBpHi_mmHg == 130)
        #expect(record.measurementSampleSet?.bpHi == [120])
    }

    @Test("スイッチをオフにした項目は、その回だけ平均から外す")
    @MainActor
    func disabledItemIsExcludedOnlyInThatTrial() {
        let viewModel = RecordEditViewModel(mode: .addNew)
        viewModel.weightEnabled = true
        viewModel.nWeight_10Kg = 675
        viewModel.nBpHi_mmHg = 120
        viewModel.addTrial()
        viewModel.weightEnabled = false
        viewModel.nBpHi_mmHg = 123
        let trials = viewModel.currentTrials
        #expect(DialTrialLogic.values(for: .weight, in: trials) == [675])
        #expect(DialTrialLogic.average(DialTrialLogic.values(for: .bpHi, in: trials)) == 122)
        #expect(DialTrialLogic.sampleSet(trials)?.weight == [675, nil])
    }

    @Test("記録編集ViewModelから平均値と各測定値を保存できる")
    @MainActor
    func recordEditViewModelStoresSamples() throws {
        let container = try makeInMemoryContainer()
        let context = ModelContext(container)
        let viewModel = RecordEditViewModel(mode: .addNew)
        viewModel.nBpHi_mmHg = 120
        viewModel.nBpLo_mmHg = 80
        viewModel.bpHiEnabled = true
        viewModel.bpLoEnabled = true
        viewModel.addTrial()
        // 最後の回は（＋）を押さずに保存しても平均に含める
        viewModel.nBpHi_mmHg = 122
        viewModel.nBpLo_mmHg = 82

        try viewModel.save(context: context)

        let saved = try #require(context.fetch(FetchDescriptor<BodyRecord>()).first)
        #expect(saved.nBpHi_mmHg == 121)
        #expect(saved.nBpLo_mmHg == 81)
        #expect(saved.measurementSampleSet?.bpHi == [120, 122])
        #expect(saved.measurementSampleSet?.bpLo == [80, 82])
    }
}

// MARK: - テスト用ヘルパー

/// インメモリ ModelContainer を生成する。各テストで隔離した SwiftData ストアを得る用途
@MainActor
private func makeInMemoryContainer() throws -> ModelContainer {
    let config = ModelConfiguration(isStoredInMemoryOnly: true)
    return try ModelContainer(for: BodyRecord.self, configurations: config)
}

/// テスト用に固定的なレコードを作って context に挿入し、save まで実行する
@MainActor
@discardableResult
private func seedRecord(
    _ context: ModelContext,
    daysAgo: Int = 0,
    bpHi: Int = 120,
    bpLo: Int = 78,
    pulse: Int = 65,
    weight10kg: Int = 650,
    dateOpt: DateOpt = .cat02,
    bpSide: BpSide = .unknown,
    note1: String = "",
    note2: String = "",
    device: String = ""
) throws -> BodyRecord {
    let cal = AppDateCalendar.gregorian
    let date = cal.date(byAdding: .day, value: -daysAgo, to: Date()) ?? Date()
    let r = BodyRecord(dateTime: date, dateOpt: dateOpt)
    r.nBpHi_mmHg = bpHi
    r.nBpLo_mmHg = bpLo
    r.nPulse_bpm = pulse
    r.nWeight_10Kg = weight10kg
    r.bpSide = bpSide
    r.sNote1 = note1
    r.sNote2 = note2
    r.sEquipment = device
    context.insert(r)
    try context.save()
    return r
}

// MARK: - SwiftData 永続化テスト

@Suite("BodyRecord Persistence Tests")
struct BodyRecordPersistenceTests {

    @Test("挿入と取得：1件のレコードが正しく保存・取得される")
    @MainActor
    func insertAndFetchOne() throws {
        let container = try makeInMemoryContainer()
        let ctx = ModelContext(container)
        let inserted = try seedRecord(ctx, bpHi: 130, bpLo: 85, pulse: 72)

        let fetched = try ctx.fetch(FetchDescriptor<BodyRecord>())
        #expect(fetched.count == 1)
        #expect(fetched.first?.nBpHi_mmHg == 130)
        #expect(fetched.first?.nBpLo_mmHg == 85)
        #expect(fetched.first?.nPulse_bpm == 72)
        #expect(fetched.first?.persistentModelID == inserted.persistentModelID)
    }

    @Test("大量挿入：100件のレコードが個別に保存される")
    @MainActor
    func bulkInsertCountsMatch() throws {
        let container = try makeInMemoryContainer()
        let ctx = ModelContext(container)
        for i in 0..<100 {
            try seedRecord(ctx, daysAgo: i)
        }
        let fetched = try ctx.fetch(FetchDescriptor<BodyRecord>())
        #expect(fetched.count == 100)
    }

    @Test("更新：取得→変更→再取得で反映される")
    @MainActor
    func updateRoundTrip() throws {
        let container = try makeInMemoryContainer()
        let ctx = ModelContext(container)
        try seedRecord(ctx, bpHi: 120)

        let target = try ctx.fetch(FetchDescriptor<BodyRecord>()).first!
        target.nBpHi_mmHg = 140
        try ctx.save()

        let reloaded = try ctx.fetch(FetchDescriptor<BodyRecord>()).first!
        #expect(reloaded.nBpHi_mmHg == 140)
    }

    @Test("削除：個別 delete 後に件数が減る")
    @MainActor
    func deleteOne() throws {
        let container = try makeInMemoryContainer()
        let ctx = ModelContext(container)
        try seedRecord(ctx, daysAgo: 0)
        try seedRecord(ctx, daysAgo: 1)
        try seedRecord(ctx, daysAgo: 2)

        let all = try ctx.fetch(FetchDescriptor<BodyRecord>())
        ctx.delete(all[0])
        try ctx.save()

        #expect(try ctx.fetch(FetchDescriptor<BodyRecord>()).count == 2)
    }

    @Test("Predicate：日時で絞り込みが効く")
    @MainActor
    func predicateByDateRange() throws {
        let container = try makeInMemoryContainer()
        let ctx = ModelContext(container)
        for i in 0..<10 {
            try seedRecord(ctx, daysAgo: i)
        }
        let cutoff = AppDateCalendar.gregorian.date(byAdding: .day, value: -3, to: Date())!
        let desc = FetchDescriptor<BodyRecord>(
            predicate: #Predicate { $0.dateTime >= cutoff }
        )
        let recent = try ctx.fetch(desc)
        #expect(recent.count >= 3 && recent.count <= 4)
    }

    @Test("Predicate：目標値レコードは bodyRecordGoalDate で除外される")
    @MainActor
    func predicateExcludesGoalDate() throws {
        let container = try makeInMemoryContainer()
        let ctx = ModelContext(container)
        try seedRecord(ctx)
        let goal = BodyRecord(dateTime: bodyRecordGoalDate, dateOpt: .cat02)
        ctx.insert(goal)
        try ctx.save()

        let desc = FetchDescriptor<BodyRecord>(
            predicate: #Predicate { $0.dateTime < bodyRecordGoalDate }
        )
        let normal = try ctx.fetch(desc)
        #expect(normal.count == 1)
        #expect(!normal[0].isGoalRecord)
    }

    @Test("ソート：dateTime 降順で並ぶ")
    @MainActor
    func sortByDateDesc() throws {
        let container = try makeInMemoryContainer()
        let ctx = ModelContext(container)
        try seedRecord(ctx, daysAgo: 5)
        try seedRecord(ctx, daysAgo: 1)
        try seedRecord(ctx, daysAgo: 3)

        let desc = FetchDescriptor<BodyRecord>(
            sortBy: [SortDescriptor(\BodyRecord.dateTime, order: .reverse)]
        )
        let sorted = try ctx.fetch(desc)
        #expect(sorted.count == 3)
        #expect(sorted[0].dateTime > sorted[1].dateTime)
        #expect(sorted[1].dateTime > sorted[2].dateTime)
    }

    @Test("yearMonth 集計：同月内のレコードが同じ yearMonth を返す")
    @MainActor
    func yearMonthGrouping() throws {
        let container = try makeInMemoryContainer()
        let ctx = ModelContext(container)
        let cal = Calendar(identifier: .gregorian)
        var comps = DateComponents()
        comps.year = 2026; comps.month = 1
        comps.day = 5;  let d1 = cal.date(from: comps)!
        comps.day = 28; let d2 = cal.date(from: comps)!

        let a = BodyRecord(dateTime: d1); ctx.insert(a)
        let b = BodyRecord(dateTime: d2); ctx.insert(b)
        try ctx.save()

        #expect(a.yearMonth == 202601)
        #expect(b.yearMonth == 202601)
    }
}

// MARK: - JSON ラウンドトリップ

@Suite("RecordsJSONIO Round-Trip Tests")
struct JSONRoundTripTests {

    @Test("単一レコード：エクスポート→インポートで全フィールドが復元される")
    @MainActor
    func singleRecordRoundTrip() throws {
        let container = try makeInMemoryContainer()
        let srcCtx = ModelContext(container)
        let cal = AppDateCalendar.gregorian
        let date = cal.date(byAdding: .day, value: -1, to: Date())!
        let r = BodyRecord(dateTime: date, dateOpt: .cat04)
        r.nBpHi_mmHg = 132
        r.nBpLo_mmHg = 84
        r.nPulse_bpm = 71
        r.nTemp_10c = 365
        r.nWeight_10Kg = 712
        r.nBodyFat_10p = 220
        r.nSkMuscle_10p = 305
        r.sNote1 = "朝の測定"
        r.sNote2 = "やや疲労感"
        r.sEquipment = "Omron Connect"
        r.bCaution = true
        r.bpSide = .left
        srcCtx.insert(r)
        try srcCtx.save()

        let data = try RecordsJSONIO.export(records: [r])
        #expect(!data.isEmpty)

        let destContainer = try makeInMemoryContainer()
        let destCtx = ModelContext(destContainer)
        let result = try RecordsJSONIO.importJSON(data, into: destCtx)
        #expect(result.inserted == 1)
        #expect(result.updated == 0)

        let restored = try destCtx.fetch(FetchDescriptor<BodyRecord>()).first!
        #expect(restored.dateOpt == .cat04)
        #expect(restored.nBpHi_mmHg == 132)
        #expect(restored.nBpLo_mmHg == 84)
        #expect(restored.nPulse_bpm == 71)
        #expect(restored.nTemp_10c == 365)
        #expect(restored.nWeight_10Kg == 712)
        #expect(restored.nBodyFat_10p == 220)
        #expect(restored.nSkMuscle_10p == 305)
        #expect(restored.sNote1 == "朝の測定")
        #expect(restored.sNote2 == "やや疲労感")
        #expect(restored.sEquipment == "Omron Connect")
        #expect(restored.bCaution == true)
        #expect(restored.bpSide == .left)
        #expect(RecordsJSONIO.normalizedSecond(restored.dateTime) ==
                RecordsJSONIO.normalizedSecond(date))
    }

    @Test("複数回測定値：空欄を含む最大5回分が復元される")
    @MainActor
    func measurementSamplesRoundTrip() throws {
        let sourceContainer = try makeInMemoryContainer()
        let sourceContext = ModelContext(sourceContainer)
        let record = BodyRecord(dateTime: Date(), dateOpt: .cat02)
        // 平均値の元になった行構成を空欄も含めて保存する
        record.measurementSampleSet = MeasurementSampleSet(
            bpHi: [120, 122, nil, 121, 119],
            bpLo: [80, 82, nil, 81, 79],
            pulse: [65, 66, nil, 64, 65],
            weight: [],
            temp: [],
            bodyFat: [],
            skMuscle: []
        )
        sourceContext.insert(record)
        try sourceContext.save()

        let data = try RecordsJSONIO.export(records: [record])
        let destinationContainer = try makeInMemoryContainer()
        let destinationContext = ModelContext(destinationContainer)
        try RecordsJSONIO.importJSON(data, into: destinationContext)

        let restored = try #require(
            destinationContext.fetch(FetchDescriptor<BodyRecord>()).first?.measurementSampleSet
        )
        #expect(restored.bpHi == [120, 122, nil, 121, 119])
        #expect(restored.bpLo == [80, 82, nil, 81, 79])
        #expect(restored.pulse == [65, 66, nil, 64, 65])
        #expect(restored.trialCount == 5)
    }

    @Test("複数レコード：エクスポート→インポートで件数と内容が一致する")
    @MainActor
    func multipleRecordsRoundTrip() throws {
        let container = try makeInMemoryContainer()
        let srcCtx = ModelContext(container)
        var inputs: [BodyRecord] = []
        for i in 0..<10 {
            let r = try seedRecord(srcCtx, daysAgo: i, bpHi: 110 + i, bpLo: 70 + i, pulse: 60 + i)
            inputs.append(r)
        }

        let data = try RecordsJSONIO.export(records: inputs)

        let destContainer = try makeInMemoryContainer()
        let destCtx = ModelContext(destContainer)
        let result = try RecordsJSONIO.importJSON(data, into: destCtx)
        #expect(result.inserted == 10)

        let restored = try destCtx.fetch(FetchDescriptor<BodyRecord>(
            sortBy: [SortDescriptor(\BodyRecord.dateTime)]
        ))
        let originals = inputs.sorted { $0.dateTime < $1.dateTime }
        #expect(restored.count == originals.count)
        for (r, o) in zip(restored, originals) {
            #expect(r.nBpHi_mmHg == o.nBpHi_mmHg)
            #expect(r.nBpLo_mmHg == o.nBpLo_mmHg)
            #expect(r.nPulse_bpm == o.nPulse_bpm)
        }
    }

    @Test("空白を省いて書き出し、以前の改行入りの形式も同じ結果で取り込める")
    @MainActor
    func compactPrettyEquivalence() throws {
        let container = try makeInMemoryContainer()
        let ctx = ModelContext(container)
        for i in 0..<5 {
            try seedRecord(ctx, daysAgo: i)
        }
        let records = try ctx.fetch(FetchDescriptor<BodyRecord>())

        let compact = try RecordsJSONIO.export(records: records)
        // 以前は改行と字下げの入った形式も選べた
        let pretty = try JSONSerialization.data(
            withJSONObject: JSONSerialization.jsonObject(with: compact), options: [.prettyPrinted, .sortedKeys]
        )
        #expect(compact.count < pretty.count)

        let c1 = try makeInMemoryContainer(); let cx1 = ModelContext(c1)
        let c2 = try makeInMemoryContainer(); let cx2 = ModelContext(c2)
        _ = try RecordsJSONIO.importJSON(compact, into: cx1)
        _ = try RecordsJSONIO.importJSON(pretty,  into: cx2)
        let fromCompact = try cx1.fetch(FetchDescriptor<BodyRecord>())
        let fromPretty  = try cx2.fetch(FetchDescriptor<BodyRecord>())
        #expect(fromCompact.count == fromPretty.count)
    }

    @Test("envelope に exportDate と records キーが含まれる")
    @MainActor
    func envelopeStructure() throws {
        let container = try makeInMemoryContainer()
        let ctx = ModelContext(container)
        try seedRecord(ctx)
        let records = try ctx.fetch(FetchDescriptor<BodyRecord>())

        let data = try RecordsJSONIO.export(records: records)
        let json = try JSONSerialization.jsonObject(with: data) as? [String: Any]
        #expect(json?["schemaVersion"] as? Int == RecordsJSONIO.currentSchemaVersion)
        #expect(json?["exportDate"] is String)
        #expect(json?["records"] is [[String: Any]])
    }

    @Test("categoryAppearances を指定すると JSON に含まれる")
    @MainActor
    func envelopeIncludesCategoryAppearances() throws {
        let container = try makeInMemoryContainer()
        let ctx = ModelContext(container)
        try seedRecord(ctx)
        let records = try ctx.fetch(FetchDescriptor<BodyRecord>())

        let appearances = DateOpt.allCases.map { $0.defaultAppearance }
        let data = try RecordsJSONIO.export(records: records, categoryAppearances: appearances)
        let json = try JSONSerialization.jsonObject(with: data) as? [String: Any]
        let arr = json?["categoryAppearances"] as? [[String: Any]]
        #expect(arr?.count == DateOpt.allCases.count)
    }

    @Test("区分表示マスタ：8区分の名称・アイコン・色が往復で維持される")
    @MainActor
    func categoryAppearancesRoundTrip() throws {
        let appearances = DateOpt.allCases.map { dateOpt in
            DateOptAppearance(
                dateOptRawValue: dateOpt.rawValue,
                nameJa: dateOpt == .cat08 ? "" : "区分\(dateOpt.rawValue + 1)",
                nameEn: dateOpt == .cat08 ? "" : "Cat\(dateOpt.rawValue + 1)",
                iconName: "\(dateOpt.rawValue + 1).square.fill",
                colorKey: dateOpt == .cat08 ? "gray" : "blue"
            )
        }
        let data = try RecordsJSONIO.export(records: [], categoryAppearances: appearances)
        let container = try makeInMemoryContainer()
        let result = try RecordsJSONIO.importJSON(data, into: ModelContext(container))

        #expect(result.categoryAppearances == appearances)
        #expect(result.categoryAppearances?.count == DateOpt.allCases.count)
    }

    @Test("目標値と入力上限超過レコードはエクスポートされない")
    func specialDatesAreExcludedFromExport() throws {
        let valid = BodyRecord(dateTime: bodyRecordMaxDate)
        let overMax = BodyRecord(dateTime: bodyRecordMaxDate.addingTimeInterval(1))
        let goal = BodyRecord(dateTime: bodyRecordGoalDate)
        let data = try RecordsJSONIO.export(records: [valid, overMax, goal])
        let json = try JSONSerialization.jsonObject(with: data) as? [String: Any]
        let records = json?["records"] as? [[String: Any]]

        #expect(records?.count == 1)
    }
}

// MARK: - JSON インポート堅牢性

@Suite("RecordsJSONIO Robustness Tests")
struct JSONImportRobustnessTests {

    private struct ForcedSaveError: Error {}

    /// テスト用に最小限の JSON を組み立てる
    private static func envelopeJSON(_ records: [[String: Any]]) -> Data {
        let envelope: [String: Any] = [
            "exportDate": "2026-06-20T10:00:00+09:00",
            "records": records,
        ]
        return try! JSONSerialization.data(withJSONObject: envelope)
    }

    private static func isoString(_ date: Date) -> String {
        let iso = ISO8601DateFormatter()
        iso.formatOptions = [.withInternetDateTime, .withDashSeparatorInDate, .withColonSeparatorInTime, .withTimeZone]
        return iso.string(from: date)
    }

    @Test("不正な dateTime のレコードはスキップされる")
    @MainActor
    func malformedDateTimeIsSkipped() throws {
        let container = try makeInMemoryContainer()
        let ctx = ModelContext(container)

        let data = Self.envelopeJSON([
            ["dateTime": "not a date", "bpSystolic": 120],
            ["dateTime": "2026-06-20T09:00:00+09:00", "bpSystolic": 130],
        ])
        let result = try RecordsJSONIO.importJSON(data, into: ctx)
        #expect(result.inserted == 1)
        #expect(result.skipped == 1)
        let fetched = try ctx.fetch(FetchDescriptor<BodyRecord>())
        #expect(fetched.count == 1)
        #expect(fetched.first?.nBpHi_mmHg == 130)
    }

    @Test("範囲外の整数値は spec の min/max にクランプされる")
    @MainActor
    func intOutOfRangeIsClamped() throws {
        let container = try makeInMemoryContainer()
        let ctx = ModelContext(container)

        let data = Self.envelopeJSON([
            [
                "dateTime": "2026-06-20T09:00:00+09:00",
                "bpSystolic": 9999,
                "bpDiastolic": 1,
                "heartRate": 250,
            ]
        ])
        try RecordsJSONIO.importJSON(data, into: ctx)
        let r = try ctx.fetch(FetchDescriptor<BodyRecord>()).first!
        #expect(r.nBpHi_mmHg == MeasureRange.bpHi.max)
        #expect(r.nBpLo_mmHg == MeasureRange.bpLo.min)
        #expect(r.nPulse_bpm == MeasureRange.pulse.max)
    }

    @Test("0 以下の値は 未入力(0) として扱われる")
    @MainActor
    func nonPositiveIsTreatedAsUnset() throws {
        let container = try makeInMemoryContainer()
        let ctx = ModelContext(container)

        let data = Self.envelopeJSON([
            [
                "dateTime": "2026-06-20T09:00:00+09:00",
                "bpSystolic": -10,
                "bpDiastolic": 0,
                "weight": 0.0,
            ]
        ])
        try RecordsJSONIO.importJSON(data, into: ctx)
        let r = try ctx.fetch(FetchDescriptor<BodyRecord>()).first!
        #expect(r.nBpHi_mmHg == 0)
        #expect(r.nBpLo_mmHg == 0)
        #expect(r.nWeight_10Kg == 0)
    }

    @Test("小数測定値は ×10 整数化されつつ range に clamp される")
    @MainActor
    func decimalScaledAndClamped() throws {
        let container = try makeInMemoryContainer()
        let ctx = ModelContext(container)
        let data = Self.envelopeJSON([
            [
                "dateTime": "2026-06-20T09:00:00+09:00",
                "weight": 65.3,
                "bodyTemp": 36.6,
                "bodyFat": 999.9,
            ]
        ])
        try RecordsJSONIO.importJSON(data, into: ctx)
        let r = try ctx.fetch(FetchDescriptor<BodyRecord>()).first!
        #expect(r.nWeight_10Kg == 653)
        #expect(r.nTemp_10c == 366)
        #expect(r.nBodyFat_10p == MeasureRange.bodyFat.max)
    }

    @Test("同一日時（秒丸め）は更新され、二重挿入されない")
    @MainActor
    func sameDateSecondsCausesUpdate() throws {
        let container = try makeInMemoryContainer()
        let ctx = ModelContext(container)
        try seedRecord(ctx, daysAgo: 0, bpHi: 120)
        let original = try ctx.fetch(FetchDescriptor<BodyRecord>()).first!
        let iso = ISO8601DateFormatter()
        iso.formatOptions = [.withInternetDateTime, .withDashSeparatorInDate, .withColonSeparatorInTime, .withTimeZone]
        let date = RecordsJSONIO.normalizedSecond(original.dateTime).addingTimeInterval(0.5)
        let data = Self.envelopeJSON([
            ["dateTime": iso.string(from: date), "bpSystolic": 145],
        ])
        let result = try RecordsJSONIO.importJSON(data, into: ctx)
        #expect(result.inserted == 0)
        #expect(result.updated == 1)
        let after = try ctx.fetch(FetchDescriptor<BodyRecord>())
        #expect(after.count == 1)
        #expect(after.first?.nBpHi_mmHg == 145)
    }

    @Test("未知の conditionRaw は fallback として .cat02 になる")
    @MainActor
    func unknownConditionRawFallsBackToCat02() throws {
        let container = try makeInMemoryContainer()
        let ctx = ModelContext(container)
        let data = Self.envelopeJSON([
            [
                "dateTime": "2026-06-20T09:00:00+09:00",
                "conditionRaw": 999,
                "bpSystolic": 120,
            ]
        ])
        try RecordsJSONIO.importJSON(data, into: ctx)
        let r = try ctx.fetch(FetchDescriptor<BodyRecord>()).first!
        #expect(r.dateOpt == .cat02)
    }

    @Test("レガシー condition キー（category.wake 等）は対応区分にマップされる")
    @MainActor
    func legacyConditionKeyMapsToCategory() throws {
        let container = try makeInMemoryContainer()
        let ctx = ModelContext(container)
        let data = Self.envelopeJSON([
            ["dateTime": "2026-06-20T09:00:00+09:00", "condition": "category.wake"],
            ["dateTime": "2026-06-20T10:00:00+09:00", "condition": "category.bedtime"],
        ])
        try RecordsJSONIO.importJSON(data, into: ctx)
        let sorted = try ctx.fetch(FetchDescriptor<BodyRecord>(
            sortBy: [SortDescriptor(\BodyRecord.dateTime)]
        ))
        #expect(sorted.count == 2)
        #expect(sorted[0].dateOpt == .cat01)
        #expect(sorted[1].dateOpt == .cat04)
    }

    @Test("空 records 配列でもエラーにならず 0 件挿入")
    @MainActor
    func emptyRecordsArray() throws {
        let container = try makeInMemoryContainer()
        let ctx = ModelContext(container)
        let data = Self.envelopeJSON([])
        let result = try RecordsJSONIO.importJSON(data, into: ctx)
        #expect(result.inserted == 0)
        #expect(result.updated == 0)
    }

    @Test("壊れた JSON はエラーをスローする")
    @MainActor
    func corruptedJSONThrows() throws {
        let container = try makeInMemoryContainer()
        let ctx = ModelContext(container)
        let data = "this is not json".data(using: .utf8)!
        #expect(throws: (any Error).self) {
            try RecordsJSONIO.importJSON(data, into: ctx)
        }
    }

    @Test("文字列フィールドの前後空白・改行は除去される")
    @MainActor
    func stringTrimming() throws {
        let container = try makeInMemoryContainer()
        let ctx = ModelContext(container)
        let data = Self.envelopeJSON([
            [
                "dateTime": "2026-06-20T09:00:00+09:00",
                "memo1": "  メモ1  \n",
                "memo2": "\n\n メモ2\t",
                "device": "  Omron  ",
            ]
        ])
        try RecordsJSONIO.importJSON(data, into: ctx)
        let r = try ctx.fetch(FetchDescriptor<BodyRecord>()).first!
        #expect(r.sNote1 == "メモ1")
        #expect(r.sNote2 == "メモ2")
        #expect(r.sEquipment == "Omron")
    }

    @Test("入力上限日は受理し、それを超える日付と目標値日はスキップする")
    @MainActor
    func specialImportDatesAreValidated() throws {
        let container = try makeInMemoryContainer()
        let ctx = ModelContext(container)
        let data = Self.envelopeJSON([
            ["dateTime": Self.isoString(bodyRecordMaxDate), "bpSystolic": 120],
            ["dateTime": Self.isoString(bodyRecordMaxDate.addingTimeInterval(1)), "bpSystolic": 130],
            ["dateTime": Self.isoString(bodyRecordGoalDate), "bpSystolic": 140],
        ])

        let result = try RecordsJSONIO.importJSON(data, into: ctx)
        let fetched = try ctx.fetch(FetchDescriptor<BodyRecord>())
        #expect(result.inserted == 1)
        #expect(result.skipped == 2)
        #expect(fetched.count == 1)
        #expect(fetched.first?.dateTime == bodyRecordMaxDate)
    }

    @Test("旧JSONは受理し、未対応の将来schemaVersionは拒否する")
    @MainActor
    func schemaVersionCompatibility() throws {
        let legacyContainer = try makeInMemoryContainer()
        let legacyResult = try RecordsJSONIO.importJSON(
            Self.envelopeJSON([["dateTime": "2026-06-20T09:00:00+09:00"]]),
            into: ModelContext(legacyContainer)
        )
        #expect(legacyResult.inserted == 1)

        let futureJSON = try JSONSerialization.data(withJSONObject: [
            "schemaVersion": RecordsJSONIO.currentSchemaVersion + 1,
            "records": [],
        ])
        let futureContainer = try makeInMemoryContainer()
        do {
            _ = try RecordsJSONIO.importJSON(futureJSON, into: ModelContext(futureContainer))
            Issue.record("未対応のschemaVersionが受理されました")
        } catch let error as RecordsJSONIO.IOError {
            #expect(error == .unsupportedSchemaVersion(RecordsJSONIO.currentSchemaVersion + 1))
        }
    }

    @Test("保存失敗時は挿入と既存更新をまとめてロールバックする")
    @MainActor
    func saveFailureRollsBackAllChanges() throws {
        let container = try makeInMemoryContainer()
        let ctx = ModelContext(container)
        let existing = try seedRecord(ctx, bpHi: 120)
        let existingDate = RecordsJSONIO.normalizedSecond(existing.dateTime)
        let newDate = existingDate.addingTimeInterval(-3_600)
        let data = Self.envelopeJSON([
            ["dateTime": Self.isoString(existingDate), "bpSystolic": 150],
            ["dateTime": Self.isoString(newDate), "bpSystolic": 130],
        ])

        do {
            _ = try RecordsJSONIO.importJSON(data, into: ctx) { _ in
                throw ForcedSaveError()
            }
            Issue.record("保存失敗がスローされませんでした")
        } catch is ForcedSaveError {
            let fetched = try ctx.fetch(FetchDescriptor<BodyRecord>())
            #expect(fetched.count == 1)
            #expect(fetched.first?.nBpHi_mmHg == 120)
        }
    }

    @Test("複数回測定値と環境が無い旧形式を重ねても既存の値を保持する")
    @MainActor
    func legacyImportKeepsSamplesAndEnvironment() throws {
        let container = try makeInMemoryContainer()
        let ctx = ModelContext(container)
        let existing = try seedRecord(ctx, bpHi: 120)
        existing.measurementSampleSet = MeasurementSampleSet(
            bpHi: [120, 122], bpLo: [], pulse: [], weight: [], temp: [], bodyFat: [], skMuscle: []
        )
        var environment = EnvironmentSnapshot()
        environment.devicePressure_10hpa = 10085
        existing.environmentSnapshot = environment
        try ctx.save()

        let date = RecordsJSONIO.normalizedSecond(existing.dateTime)
        let data = Self.envelopeJSON([["dateTime": Self.isoString(date), "bpSystolic": 121]])
        try RecordsJSONIO.importJSON(data, into: ctx)

        let restored = try #require(try ctx.fetch(FetchDescriptor<BodyRecord>()).first)
        #expect(restored.nBpHi_mmHg == 121)
        #expect(restored.measurementSampleSet?.bpHi == [120, 122])
        #expect(restored.environmentSnapshot.devicePressure_10hpa == 10085)
    }

    @Test("複数回測定値と環境が null なら既存の値を空にする")
    @MainActor
    func explicitNullClearsSamplesAndEnvironment() throws {
        let container = try makeInMemoryContainer()
        let ctx = ModelContext(container)
        let existing = try seedRecord(ctx, bpHi: 120)
        existing.measurementSampleSet = MeasurementSampleSet(
            bpHi: [120, 122], bpLo: [], pulse: [], weight: [], temp: [], bodyFat: [], skMuscle: []
        )
        var environment = EnvironmentSnapshot()
        environment.devicePressure_10hpa = 10085
        existing.environmentSnapshot = environment
        try ctx.save()

        // 値の無い記録の書き出しは null になる
        let source = BodyRecord(dateTime: existing.dateTime, dateOpt: .cat02)
        let data = try RecordsJSONIO.export(records: [source])
        let text = String(data: data, encoding: .utf8) ?? ""
        #expect(text.contains("\"measurementSamples\":null"))
        #expect(text.contains("\"environment\":null"))

        try RecordsJSONIO.importJSON(data, into: ctx)
        let restored = try #require(try ctx.fetch(FetchDescriptor<BodyRecord>()).first)
        #expect(restored.measurementSampleSet == nil)
        #expect(!restored.environmentSnapshot.hasAnyValue)
    }

    @Test("×10で無限大になる極端な小数でもクラッシュせず範囲へ収める")
    @MainActor
    func extremeDecimalIsClamped() throws {
        #expect(RecordsJSONIO.clampedDecMeasure(1e308, spec: MeasureRange.weight) == MeasureRange.weight.max)
        #expect(RecordsJSONIO.clampedSignedDec(-1e308, SymptomLimits.tempRange_10c) == SymptomLimits.tempRange_10c.min)
        #expect(RecordsJSONIO.clampedTenths(.nan, SymptomLimits.tempRange_10c) == nil)
        #expect(RecordsJSONIO.clampedTenths(.infinity, SymptomLimits.tempRange_10c) == nil)

        let ctx = ModelContext(try makeInMemoryContainer())
        let data = Self.envelopeJSON([
            ["dateTime": "2026-05-01T09:00:00+09:00", "weight": 1e308, "bodyTemp": 1e308],
        ])
        try RecordsJSONIO.importJSON(data, into: ctx)
        let restored = try #require(try ctx.fetch(FetchDescriptor<BodyRecord>()).first)
        #expect(restored.nWeight_10Kg == MeasureRange.weight.max)
        #expect(restored.nTemp_10c == MeasureRange.temp.max)
    }

    @Test("複数回測定値は項目ごとの範囲へ収め、0以下は未入力にする")
    @MainActor
    func extremeMeasurementSamplesAreClamped() throws {
        let ctx = ModelContext(try makeInMemoryContainer())
        let data = Self.envelopeJSON([[
            "dateTime": "2026-05-01T09:00:00+09:00",
            "bpSystolic": 120,
            "measurementSamples": [
                "bpHi": [Int.max, 0, 120, -5],
                "bpLo": [Int](),
                "pulse": [Int](),
                "weight": [Int.max],
                "temp": [Int](),
                "bodyFat": [Int](),
                "skMuscle": [Int](),
            ] as [String: Any],
        ]])
        try RecordsJSONIO.importJSON(data, into: ctx)
        let restored = try #require(try ctx.fetch(FetchDescriptor<BodyRecord>()).first?.measurementSampleSet)
        #expect(restored.bpHi == [MeasureRange.bpHi.max, nil, 120, nil])
        #expect(restored.weight == [MeasureRange.weight.max])
        // 編集画面と同じ合計でオーバーフローしない
        #expect(restored.bpHi.compactMap { $0 }.reduce(0, +) == MeasureRange.bpHi.max + 120)
    }

    @Test("気圧変化量だけの環境もバックアップで往復する")
    @MainActor
    func pressureDeltaOnlyEnvironmentRoundTrip() throws {
        let sourceContext = ModelContext(try makeInMemoryContainer())
        let record = BodyRecord(dateTime: Date(), dateOpt: .cat02)
        var environment = EnvironmentSnapshot()
        environment.pressureDelta24h_10hpa = 0      // 変化量0も有効値
        environment.isPressureDelta24hSet = true
        record.environmentSnapshot = environment
        sourceContext.insert(record)
        try sourceContext.save()

        let data = try RecordsJSONIO.export(records: [record])
        let destinationContext = ModelContext(try makeInMemoryContainer())
        try RecordsJSONIO.importJSON(data, into: destinationContext)

        let restored = try #require(try destinationContext.fetch(FetchDescriptor<BodyRecord>()).first)
        #expect(restored.environmentSnapshot.isPressureDelta24hSet)
        #expect(restored.environmentSnapshot.pressureDelta24h_10hpa == 0)
    }

    @Test("区分マスタの欠落・重複・範囲外値・不正表示値を正規化する")
    @MainActor
    func invalidCategoryAppearancesAreNormalized() throws {
        let envelope: [String: Any] = [
            "schemaVersion": RecordsJSONIO.currentSchemaVersion,
            "records": [],
            "categoryAppearances": [
                [
                    "dateOptRawValue": DateOpt.cat01.rawValue,
                    "nameJa": "  起床  ",
                    "nameEn": "  Wake  ",
                    "iconName": "invalid.symbol",
                    "colorKey": "invalid-color",
                ],
                [
                    "dateOptRawValue": DateOpt.cat01.rawValue,
                    "nameJa": "重複",
                    "nameEn": "Duplicate",
                    "iconName": "heart.fill",
                    "colorKey": "red",
                ],
                [
                    "dateOptRawValue": 999,
                    "nameJa": "範囲外",
                    "nameEn": "Unknown",
                    "iconName": "heart.fill",
                    "colorKey": "red",
                ],
            ],
        ]
        let data = try JSONSerialization.data(withJSONObject: envelope)
        let container = try makeInMemoryContainer()
        let result = try RecordsJSONIO.importJSON(data, into: ModelContext(container))
        let appearances = try #require(result.categoryAppearances)
        let cat01 = try #require(appearances.first { $0.dateOptRawValue == DateOpt.cat01.rawValue })

        #expect(appearances.count == DateOpt.allCases.count)
        #expect(cat01.nameJa == "起床")
        #expect(cat01.nameEn == "Wake")
        #expect(cat01.iconName == DateOpt.cat01.defaultIcon)
        #expect(cat01.colorKey == DateOpt.cat01.defaultColorKey)
        #expect(appearances[DateOpt.cat02.rawValue] == DateOpt.cat02.defaultAppearance)
    }

    @Test("同一JSON内で同じ秒が重複した場合は最後の値を採用する")
    @MainActor
    func duplicateDatesInPayloadUseLastRecord() throws {
        let container = try makeInMemoryContainer()
        let ctx = ModelContext(container)
        let dateTime = "2026-06-20T09:00:00+09:00"
        let data = Self.envelopeJSON([
            ["dateTime": dateTime, "bpSystolic": 120],
            ["dateTime": dateTime, "bpSystolic": 145],
        ])

        let result = try RecordsJSONIO.importJSON(data, into: ctx)
        let fetched = try ctx.fetch(FetchDescriptor<BodyRecord>())
        #expect(result.inserted == 1)
        #expect(result.updated == 1)
        #expect(fetched.count == 1)
        #expect(fetched.first?.nBpHi_mmHg == 145)
    }
}

// MARK: - パフォーマンス／効率性

@Suite("RecordsJSONIO Performance Tests")
struct JSONImportPerformanceTests {

    @Test("1000件のエクスポート→インポート往復が許容時間内")
    @MainActor
    func bulkRoundTripPerformance() throws {
        let container = try makeInMemoryContainer()
        let ctx = ModelContext(container)
        for i in 0..<1000 {
            try seedRecord(ctx, daysAgo: i, bpHi: 110 + (i % 50), bpLo: 70 + (i % 20))
        }
        let records = try ctx.fetch(FetchDescriptor<BodyRecord>())

        let start = Date()
        let data = try RecordsJSONIO.export(records: records)
        let exportElapsed = Date().timeIntervalSince(start)
        // 1000 件のエクスポートは 2 秒以内
        #expect(exportElapsed < 2.0)

        let destContainer = try makeInMemoryContainer()
        let destCtx = ModelContext(destContainer)
        let importStart = Date()
        let result = try RecordsJSONIO.importJSON(data, into: destCtx)
        let importElapsed = Date().timeIntervalSince(importStart)
        // 1000 件のインポートも 5 秒以内（in-memory ストアで余裕がある想定）
        #expect(importElapsed < 5.0)
        #expect(result.inserted == 1000)
    }

    @Test("同じ JSON を二度インポートしても重複挿入されない（全件 update）")
    @MainActor
    func reimportingIsIdempotent() throws {
        let container = try makeInMemoryContainer()
        let ctx = ModelContext(container)
        for i in 0..<50 {
            try seedRecord(ctx, daysAgo: i)
        }
        let records = try ctx.fetch(FetchDescriptor<BodyRecord>())
        let data = try RecordsJSONIO.export(records: records)

        let destContainer = try makeInMemoryContainer()
        let destCtx = ModelContext(destContainer)
        let first = try RecordsJSONIO.importJSON(data, into: destCtx)
        #expect(first.inserted == 50)
        let second = try RecordsJSONIO.importJSON(data, into: destCtx)
        #expect(second.inserted == 0)
        #expect(second.updated == 50)

        let count = try destCtx.fetch(FetchDescriptor<BodyRecord>()).count
        #expect(count == 50)
    }
}

// MARK: - 血圧の測定箇所（左右）

@Suite("BpSide Tests")
struct BpSideTests {

    @Test("rawValue は保存互換のため固定（不明0/右1/左2）")
    func rawValuesAreStable() {
        #expect(BpSide.unknown.rawValue == 0)
        #expect(BpSide.right.rawValue == 1)
        #expect(BpSide.left.rawValue == 2)
    }

    @Test("allCases の並びは UI 表示順 [左, 不明, 右]")
    func allCasesOrder() {
        #expect(BpSide.allCases == [.left, .unknown, .right])
    }

    @Test("code は全言語共通の L/R（不明は中点）")
    func codeIsFixed() {
        #expect(BpSide.left.code == "L")
        #expect(BpSide.right.code == "R")
        #expect(BpSide.unknown.code == "・")
    }

    @Test("isDefined は不明のみ false")
    func isDefined() {
        #expect(BpSide.left.isDefined)
        #expect(BpSide.right.isDefined)
        #expect(!BpSide.unknown.isDefined)
    }

    @Test("BodyRecord.bpSide アクセサは nBpSide と往復する")
    func accessorRoundTrips() {
        let r = BodyRecord()
        #expect(r.bpSide == .unknown)   // 既定は不明
        r.bpSide = .right
        #expect(r.nBpSide == BpSide.right.rawValue)
        r.nBpSide = BpSide.left.rawValue
        #expect(r.bpSide == .left)
        // 不正な rawValue は不明にフォールバック
        r.nBpSide = 99
        #expect(r.bpSide == .unknown)
    }
}

// MARK: - 左右フラグ JSON 往復・インポート

@Suite("BpSide JSON Tests")
struct BpSideJSONTests {

    private static func envelopeJSON(_ records: [[String: Any]]) -> Data {
        let envelope: [String: Any] = [
            "exportDate": "2026-06-20T10:00:00+09:00",
            "records": records,
        ]
        return try! JSONSerialization.data(withJSONObject: envelope)
    }

    @Test("左右フラグはエクスポート→インポートで往復する", arguments: [BpSide.left, .right, .unknown])
    @MainActor
    func bpSideRoundTrips(_ side: BpSide) throws {
        let container = try makeInMemoryContainer()
        let srcCtx = ModelContext(container)
        let r = try seedRecord(srcCtx, daysAgo: 1, bpSide: side)

        let data = try RecordsJSONIO.export(records: [r])
        let destCtx = ModelContext(try makeInMemoryContainer())
        try RecordsJSONIO.importJSON(data, into: destCtx)

        let restored = try #require(try destCtx.fetch(FetchDescriptor<BodyRecord>()).first)
        #expect(restored.bpSide == side)
    }

    @Test("不明の左右フラグは JSON に bpSide キーを出力しない")
    @MainActor
    func unknownSideOmitsKey() throws {
        let container = try makeInMemoryContainer()
        let ctx = ModelContext(container)
        let r = try seedRecord(ctx, bpSide: .unknown)

        let data = try RecordsJSONIO.export(records: [r])
        let text = String(decoding: data, as: UTF8.self)
        #expect(!text.contains("bpSide"))
    }

    @Test("血圧の無い記録にインポートで left/right が来ても不明に落とす")
    @MainActor
    func bpSideDroppedWhenNoBP() throws {
        let container = try makeInMemoryContainer()
        let ctx = ModelContext(container)

        // 血圧値なし＋ bpSide=left → 血圧固有のため無視して不明
        let data = Self.envelopeJSON([
            [
                "dateTime": "2026-06-20T09:00:00+09:00",
                "heartRate": 70,
                "bpSide": "left",
            ]
        ])
        try RecordsJSONIO.importJSON(data, into: ctx)
        let r = try #require(try ctx.fetch(FetchDescriptor<BodyRecord>()).first)
        #expect(r.nBpHi_mmHg == 0)
        #expect(r.bpSide == .unknown)
    }

    @Test("未知の bpSide 文字列は不明として扱う")
    @MainActor
    func unknownSideStringIsUnknown() throws {
        let container = try makeInMemoryContainer()
        let ctx = ModelContext(container)

        let data = Self.envelopeJSON([
            [
                "dateTime": "2026-06-20T09:00:00+09:00",
                "bpSystolic": 120,
                "bpSide": "middle",   // 未知の値
            ]
        ])
        try RecordsJSONIO.importJSON(data, into: ctx)
        let r = try #require(try ctx.fetch(FetchDescriptor<BodyRecord>()).first)
        #expect(r.bpSide == .unknown)
    }

    @Test("旧JSON（bpSide キー無し）は不明として読み込む")
    @MainActor
    func legacyJSONHasUnknownSide() throws {
        let container = try makeInMemoryContainer()
        let ctx = ModelContext(container)

        let data = Self.envelopeJSON([
            ["dateTime": "2026-06-20T09:00:00+09:00", "bpSystolic": 130, "bpDiastolic": 85]
        ])
        try RecordsJSONIO.importJSON(data, into: ctx)
        let r = try #require(try ctx.fetch(FetchDescriptor<BodyRecord>()).first)
        #expect(r.bpSide == .unknown)
    }
}

// MARK: - 左右フラグ 編集ViewModel

@Suite("BpSide RecordEditViewModel Tests")
struct BpSideViewModelTests {

    @Test("新規追加は常に左右不明（・）で開始する")
    @MainActor
    func addNewStartsUnknown() throws {
        let vm = RecordEditViewModel(mode: .addNew)
        #expect(vm.bpSide == .unknown)
    }

    @Test("血圧ありで保存すると選んだ左右が記録される")
    @MainActor
    func savingWithBPStoresSide() throws {
        let ctx = ModelContext(try makeInMemoryContainer())
        let vm = RecordEditViewModel(mode: .addNew)
        vm.bpHiEnabled = true
        vm.bpLoEnabled = true
        vm.nBpHi_mmHg = 120
        vm.nBpLo_mmHg = 80
        vm.bpSide = .left
        try vm.save(context: ctx)

        let saved = try #require(try ctx.fetch(FetchDescriptor<BodyRecord>()).first)
        #expect(saved.bpSide == .left)
    }

    @Test("血圧を両方OFFで保存すると左右は不明になる")
    @MainActor
    func savingWithoutBPForcesUnknown() throws {
        let ctx = ModelContext(try makeInMemoryContainer())
        let vm = RecordEditViewModel(mode: .addNew)
        vm.bpHiEnabled = false
        vm.bpLoEnabled = false
        vm.pulseEnabled = true
        vm.nPulse_bpm = 66
        vm.bpSide = .left   // 明示しても血圧が無いので無視される
        try vm.save(context: ctx)

        let saved = try #require(try ctx.fetch(FetchDescriptor<BodyRecord>()).first)
        #expect(saved.bpSide == .unknown)
    }

    @Test("既存レコードの編集は保存済みの左右を読み込む")
    @MainActor
    func editingLoadsRecordSide() throws {
        let ctx = ModelContext(try makeInMemoryContainer())
        let r = try seedRecord(ctx, bpSide: .right)
        let vm = RecordEditViewModel(mode: .edit(r))
        #expect(vm.bpSide == .right)
    }
}

// MARK: - HealthKit 変換（純粋ロジック）

@Suite("HealthKitSampleBuilder Tests")
struct HealthKitSampleBuilderTests {

    @Test("全項目0なら空配列")
    func emptyValuesProduceNoSamples() {
        #expect(HealthKitSampleBuilder.samples(from: HealthKitValues(date: Date())).isEmpty)
    }

    @Test("体脂肪率のみでも1件のサンプルになる")
    func bodyFatOnlyProducesSample() throws {
        let samples = HealthKitSampleBuilder.samples(from: HealthKitValues(date: Date(), bodyFat: 235))
        #expect(samples.count == 1)
        let q = try #require(samples.first as? HKQuantitySample)
        #expect(q.quantityType == HKQuantityType(.bodyFatPercentage))
        // ×10 の % (23.5%) → HKUnit.percent() は割合 0.235 で格納
        #expect(abs(q.quantity.doubleValue(for: .percent()) - 0.235) < 1e-9)
    }

    @Test("温度・体重・心拍の単位換算")
    func quantityConversions() throws {
        let samples = HealthKitSampleBuilder.samples(
            from: HealthKitValues(date: Date(), pulse: 72, temp: 365, weight: 650)
        )
        func value(_ id: HKQuantityTypeIdentifier, _ unit: HKUnit) throws -> Double {
            let s = try #require(samples.compactMap { $0 as? HKQuantitySample }
                .first { $0.quantityType == HKQuantityType(id) })
            return s.quantity.doubleValue(for: unit)
        }
        #expect(try value(.heartRate, HKUnit(from: "count/min")) == 72)
        #expect(abs(try value(.bodyTemperature, .degreeCelsius()) - 36.5) < 1e-9)   // ×10 → ℃
        #expect(abs(try value(.bodyMass, .gramUnit(with: .kilo)) - 65.0) < 1e-9)    // ×10 → kg
    }

    @Test("血圧は上下そろって Correlation 1件になる")
    func bloodPressureCorrelation() throws {
        let samples = HealthKitSampleBuilder.samples(from: HealthKitValues(date: Date(), bpHi: 120, bpLo: 80))
        #expect(samples.count == 1)
        let corr = try #require(samples.first as? HKCorrelation)
        let objs = corr.objects.compactMap { $0 as? HKQuantitySample }
        let sys = try #require(objs.first { $0.quantityType == HKQuantityType(.bloodPressureSystolic) })
        let dia = try #require(objs.first { $0.quantityType == HKQuantityType(.bloodPressureDiastolic) })
        #expect(sys.quantity.doubleValue(for: .millimeterOfMercury()) == 120)
        #expect(dia.quantity.doubleValue(for: .millimeterOfMercury()) == 80)
    }

    @Test("血圧は片方だけならサンプルにしない")
    func bloodPressureNeedsBothSides() {
        #expect(HealthKitSampleBuilder.samples(from: HealthKitValues(date: Date(), bpHi: 120)).isEmpty)
        #expect(HealthKitSampleBuilder.samples(from: HealthKitValues(date: Date(), bpLo: 80)).isEmpty)
    }

    @Test("objectUUIDs は Correlation 配下の血圧サンプルも含む")
    func objectUUIDsIncludeCorrelationMembers() throws {
        let samples = HealthKitSampleBuilder.samples(
            from: HealthKitValues(date: Date(), bpHi: 120, bpLo: 80, pulse: 72)
        )
        let corr = try #require(samples.compactMap { $0 as? HKCorrelation }.first)
        let uuids = HealthKitSampleBuilder.objectUUIDs(in: samples)
        // correlation 自身 + systolic + diastolic + heartRate = 4
        #expect(uuids.contains(corr.uuid))
        for obj in corr.objects { #expect(uuids.contains(obj.uuid)) }
        #expect(uuids.count == 4)
    }
}

// MARK: - DateOptEstimator（区分推定）

// DateOptAppearanceStore（UserDefaults 共有）を退避・復元するため、並列実行での状態競合を避けて直列化する
@Suite("DateOptEstimator Tests", .serialized)
struct DateOptEstimatorTests {

    private func date(_ y: Int, _ mo: Int, _ d: Int, _ h: Int = 12, _ mi: Int = 0) -> Date {
        var c = DateComponents()
        c.year = y; c.month = mo; c.day = d; c.hour = h; c.minute = mi
        return AppDateCalendar.gregorian.date(from: c) ?? Date()
    }
    private func rec(_ opt: DateOpt, _ date: Date) -> BodyRecord {
        BodyRecord(dateTime: date, dateOpt: opt)
    }
    private func hourMap(all opt: DateOpt) -> [Int] {
        Array(repeating: opt.rawValue, count: 24)
    }

    /// 区分マスタ（定義済み/未定義）を明示的に固定してからブロックを実行し、
    /// 端末の UserDefaults 状態に依存せずテストを安定させる。
    /// - definedOnly: 定義済みにしたい区分。ここに無い区分は名称を空にして未定義化する。
    private func withDateOptMaster(
        definedOnly: [DateOpt],
        _ body: () throws -> Void
    ) rethrows {
        let original = DateOptAppearanceStore.appearances()
        defer { DateOptAppearanceStore.save(original) }

        let fixed: [DateOptAppearance] = DateOpt.allCases.map { opt in
            var appearance = opt.defaultAppearance
            if !definedOnly.contains(opt) {
                // 名称を空にして未定義化する（isDefined は名称の有無で判定される）
                appearance.nameJa = ""
                appearance.nameEn = ""
            }
            return appearance
        }
        DateOptAppearanceStore.save(fixed)
        try body()
    }

    @Test("90日より古い履歴は数えない")
    func historyCutoffAt90Days() {
        let reference = date(2026, 6, 15, 12, 0)
        let cal = AppDateCalendar.gregorian
        // どちらも同じ曜日・同じ時刻（12時台）
        let inside  = cal.date(byAdding: .day, value: -84, to: reference) ?? reference
        let outside = cal.date(byAdding: .day, value: -91, to: reference) ?? reference
        let result = DateOptEstimator.estimateResult(
            from: [rec(.cat01, inside), rec(.cat03, outside)],
            targetDate: reference, hourMap: hourMap(all: .cat02), referenceDate: reference
        )
        #expect(result.counts[.cat01] == 1)   // 84日前は数える
        #expect(result.counts[.cat03] == nil) // 91日前は集計対象外
        #expect(result.estimated == .cat01)
    }

    @Test("同じ曜日・同じ時刻で最も多い区分にする")
    func picksMostFrequentAtSameWeekdayAndHour() {
        let reference = date(2026, 6, 15, 7, 40)   // 月曜 7時台
        let records = [
            rec(.cat01, date(2026, 6, 8, 7, 5)),   // 月曜 7時台
            rec(.cat01, date(2026, 6, 1, 7, 55)),  // 月曜 7時台
            rec(.cat02, date(2026, 5, 25, 7, 30)), // 月曜 7時台
            rec(.cat03, date(2026, 6, 9, 7, 30)),  // 火曜は数えない
            rec(.cat03, date(2026, 6, 8, 8, 0)),   // 8時台は数えない
        ]
        let result = DateOptEstimator.estimateResult(
            from: records, targetDate: reference, hourMap: hourMap(all: .cat04), referenceDate: reference
        )
        #expect(result.counts == [.cat01: 2, .cat02: 1])
        #expect(result.selected == .cat01)
    }

    @Test("同数なら最近使った区分にする")
    func tieUsesMostRecent() {
        let reference = date(2026, 6, 15, 9, 0)
        let records = [rec(.cat01, date(2026, 6, 1, 9, 0)), rec(.cat03, date(2026, 6, 8, 9, 0))]
        let selected = DateOptEstimator.estimate(
            from: records, targetDate: reference, hourMap: hourMap(all: .cat02), referenceDate: reference
        )
        #expect(selected == .cat03)
    }

    @Test("該当する記録が無ければ未定で、時間帯マップの区分にする")
    func undecidedFallsBackToHourMap() {
        let reference = date(2026, 6, 15, 9, 0)
        let result = DateOptEstimator.estimateResult(
            from: [rec(.cat01, date(2026, 6, 14, 9, 0))],   // 曜日が違う
            targetDate: reference, hourMap: hourMap(all: .cat02), referenceDate: reference
        )
        #expect(result.estimated == nil)
        #expect(result.selected == .cat02)
    }

    @Test("分布表の一括計算は、時刻ごとの推定と同じ結果になる")
    func weeklyEstimatesMatchPerSlot() {
        let reference = date(2026, 6, 15, 12, 0)
        let records = [
            rec(.cat01, date(2026, 6, 8, 7, 5)), rec(.cat01, date(2026, 6, 1, 7, 55)),
            rec(.cat02, date(2026, 5, 25, 7, 30)), rec(.cat03, date(2026, 6, 9, 22, 10)),
            rec(.cat01, date(2026, 6, 2, 22, 0)), rec(.cat03, date(2026, 3, 1, 9, 0)),
        ]
        let table = DateOptEstimator.weeklyEstimates(from: records, referenceDate: reference)
        let cal = AppDateCalendar.gregorian
        for dayOffset in 0..<7 {
            let day = cal.date(byAdding: .day, value: -dayOffset, to: reference) ?? reference
            let weekday = cal.component(.weekday, from: day)
            for hour in 0..<24 {
                let target = cal.date(bySettingHour: hour, minute: 0, second: 0, of: day) ?? day
                let single = DateOptEstimator.estimateResult(
                    from: records, targetDate: target, hourMap: hourMap(all: .cat02), referenceDate: reference
                ).estimated
                #expect(table[weekday - 1][hour] == single, "weekday=\(weekday) hour=\(hour)")
            }
        }
    }

    @Test("未定義区分の履歴は選ばれない")
    func undefinedDivisionIsNeverSelected() {
        // 端末の区分マスタに依存しないよう cat01〜cat06 のみ定義済みに固定し、cat07 は未定義にする
        withDateOptMaster(definedOnly: [.cat01, .cat02, .cat03, .cat04, .cat05, .cat06]) {
            #expect(!DateOpt.cat07.isDefined, "前提: cat07 は未定義に固定")
            let reference = date(2026, 6, 15, 9, 0)
            let t = date(2026, 6, 14, 9, 0)
            let cal = AppDateCalendar.gregorian
            // cat07 を大量に積んでも、未定義なので選ばれない
            let records = (0..<5).map { rec(.cat07, cal.date(byAdding: .minute, value: -$0, to: t) ?? t) }
            let result = DateOptEstimator.estimateResult(
                from: records, targetDate: reference, hourMap: hourMap(all: .cat02), referenceDate: reference
            )
            #expect(result.selected != .cat07)
            #expect(result.counts[.cat07] == nil)   // 未定義区分は数えない
            #expect(result.selected == .cat02)       // 未定なので時間帯マップの区分になる
        }
    }

    @Test("hourMap が不正でも未定義区分を返さない")
    func invalidHourMapReturnsDefinedOption() {
        withDateOptMaster(definedOnly: [.cat01, .cat02, .cat03, .cat04, .cat05, .cat06]) {
            let target = date(2026, 6, 15, 12, 0)
            let invalidMaps: [[Int]] = [
                [],                                                  // 空
                Array(repeating: 999, count: 24),                   // 範囲外 rawValue
                [0],                                                // 短すぎる
                Array(repeating: DateOpt.cat07.rawValue, count: 24) // 未定義区分を指す
            ]
            for map in invalidMaps {
                let opt = DateOptEstimator.estimate(from: [], targetDate: target, hourMap: map, referenceDate: target)
                #expect(opt.isDefined, "hourMap=\(map.prefix(3)) で未定義区分が返った")
            }
        }
    }
}

// MARK: - 全区分未使用の自動修復（AppSettings の不変条件）

@Suite("ensuringAtLeastOneDefined Tests")
@MainActor
struct EnsuringAtLeastOneDefinedTests {

    /// 指定区分だけ定義済み（既定名）にし、それ以外は名称を空にして未定義化した appearance 群
    private func appearances(definedOnly: [DateOpt]) -> [DateOptAppearance] {
        DateOpt.allCases.map { opt in
            var a = opt.defaultAppearance
            if !definedOnly.contains(opt) { a.nameJa = ""; a.nameEn = "" }
            return a
        }
    }

    @Test("1区分でも定義済みならそのまま返す（修復しない）")
    func keepsWhenAtLeastOneDefined() {
        let input = appearances(definedOnly: [.cat03])
        let result = AppSettings.ensuringAtLeastOneDefined(input, previouslyDefined: input)
        #expect(result == input)
    }

    @Test("全未使用なら直前まで定義済みだった区分を既定へ戻す")
    func restoresPreviouslyDefinedWhenAllUndefined() throws {
        let allUndefined = appearances(definedOnly: [])
        // 直前は cat04 が定義済みだった
        let previous = appearances(definedOnly: [.cat04])

        let result = AppSettings.ensuringAtLeastOneDefined(allUndefined, previouslyDefined: previous)
        // 少なくとも1区分が定義済みに戻る
        #expect(result.contains { $0.isDefined })
        // 戻ったのは cat04（直前に定義済みだった区分）で、既定名になっている
        let restored = try #require(result.first { $0.dateOptRawValue == DateOpt.cat04.rawValue })
        #expect(restored.isDefined)
        #expect(restored.nameJa == DateOpt.cat04.defaultNameJa)
    }

    @Test("直前も全未使用なら cat01 を既定へ戻す")
    func fallsBackToCat01WhenNoPreviousDefined() {
        let allUndefined = appearances(definedOnly: [])
        let result = AppSettings.ensuringAtLeastOneDefined(allUndefined, previouslyDefined: allUndefined)
        #expect(result.contains { $0.isDefined })
        let cat01 = result.first { $0.dateOptRawValue == DateOpt.cat01.rawValue }
        #expect(cat01?.isDefined == true)
    }

    @Test("修復結果は必ず1区分以上が定義済みになる（冪等の前提）")
    func repairedAlwaysHasDefined() {
        let allUndefined = appearances(definedOnly: [])
        let result = AppSettings.ensuringAtLeastOneDefined(allUndefined, previouslyDefined: allUndefined)
        // もう一度通しても定義済みが保たれ、追加修復は起きない（＝didSet の再帰が止まる）
        let again = AppSettings.ensuringAtLeastOneDefined(result, previouslyDefined: result)
        #expect(again == result)
    }
}

// MARK: - MigrationService（旧DB→SwiftData 移行の純粋ロジック）

@Suite("MigrationService 重複判定 Tests")
@MainActor
struct MigrationClassifyRowsTests {

    private func row(_ y: Int, _ mo: Int, _ d: Int, _ h: Int, _ mi: Int, _ s: Int = 0, subsec: Double = 0) -> [String: Any] {
        var c = DateComponents()
        c.year = y; c.month = mo; c.day = d; c.hour = h; c.minute = mi; c.second = s
        let base = Calendar(identifier: .gregorian).date(from: c) ?? Date()
        return ["dateTime": base.addingTimeInterval(subsec)]
    }

    @Test("既存の秒と重複する行はスキップされる")
    func skipsRowsMatchingExistingSeconds() {
        let r = row(2024, 3, 15, 8, 0, 0)
        let existingDate = r["dateTime"] as! Date
        let existing: Set<Date> = [MigrationService.normalizedSecond(existingDate)]

        let result = MigrationService.classifyRows([r], existingSeconds: existing)
        #expect(result.toInsert.isEmpty)
        #expect(result.skipped == 1)
    }

    @Test("移行元内の同一秒重複は1件だけ挿入する（subsecond のズレを吸収）")
    func dedupesWithinSourceBySecond() {
        // 同じ 08:00:00 で subsecond だけ違う3行 → 1件だけ挿入、2件スキップ
        let rows = [
            row(2024, 3, 15, 8, 0, 0, subsec: 0.0),
            row(2024, 3, 15, 8, 0, 0, subsec: 0.4),
            row(2024, 3, 15, 8, 0, 0, subsec: 0.9),
        ]
        let result = MigrationService.classifyRows(rows, existingSeconds: [])
        #expect(result.toInsert.count == 1)
        #expect(result.skipped == 2)
    }

    @Test("異なる秒の行はすべて挿入される")
    func keepsDistinctSeconds() {
        let rows = [
            row(2024, 3, 15, 8, 0, 0),
            row(2024, 3, 15, 8, 0, 1),
            row(2024, 3, 15, 8, 1, 0),
        ]
        let result = MigrationService.classifyRows(rows, existingSeconds: [])
        #expect(result.toInsert.count == 3)
        #expect(result.skipped == 0)
    }

    @Test("目標値レコード（goalDate 以降）は goalRows へ振り分け、重複判定の対象にしない")
    func goalRecordsGoToGoalRows() {
        let goal: [String: Any] = ["dateTime": BodyRecord.goalDate]
        let normal = row(2024, 3, 15, 8, 0, 0)
        let result = MigrationService.classifyRows([goal, normal], existingSeconds: [])
        #expect(result.goalRows.count == 1)
        #expect(result.toInsert.count == 1)
        #expect(result.skipped == 0)
    }

    @Test("dateTime が無い行は無視される")
    func rowsWithoutDateAreIgnored() {
        let bad: [String: Any] = ["nDateOpt": 3]
        let good = row(2024, 3, 15, 8, 0, 0)
        let result = MigrationService.classifyRows([bad, good], existingSeconds: [])
        #expect(result.toInsert.count == 1)
        #expect(result.goalRows.isEmpty)
    }

    @Test("途中保存後の再試行を模した2回目の分類でも既存分は重複扱いになる")
    func retainsIdempotencyAcrossRuns() {
        let rows = [
            row(2024, 3, 15, 8, 0, 0),
            row(2024, 3, 15, 9, 0, 0),
        ]
        // 1回目: 何も存在しない
        let first = MigrationService.classifyRows(rows, existingSeconds: [])
        #expect(first.toInsert.count == 2)

        // 2回目: 1件だけ挿入済み（途中でクラッシュ→再試行）を模す
        let alreadyInserted = MigrationService.normalizedSecond(rows[0]["dateTime"] as! Date)
        let second = MigrationService.classifyRows(rows, existingSeconds: [alreadyInserted])
        #expect(second.toInsert.count == 1)
        #expect(second.skipped == 1)
    }
}

@Suite("MigrationService アーカイブ順序 Tests")
struct MigrationArchiveTests {

    /// 実ファイルは作らず、FileMover を注入して move の呼び出し順序と件数だけを検証する。
    /// テストは @MainActor 上で直列に走るため、共有可変状態は @unchecked Sendable で扱う。
    private final class MoveRecorder: @unchecked Sendable {
        var moves: [(String, String)] = []
        var failMainMove = false
        var existing: Set<String>

        init(existing: Set<String>) { self.existing = existing }

        func mover(mainPath: String) -> MigrationService.FileMover {
            MigrationService.FileMover(
                fileExists: { [self] in existing.contains($0) },
                move: { [self] src, dst in
                    if failMainMove && src.path == mainPath {
                        throw NSError(domain: "test", code: 1)
                    }
                    moves.append((src.lastPathComponent, dst.lastPathComponent))
                }
            )
        }
    }

    @Test("主ファイル移動成功後は補助ファイル(-shm/-wal)も移動する")
    @MainActor
    func movesAuxWhenMainSucceeds() {
        let base = "/tmp/AzBodyNote.sqlite"
        let url = URL(fileURLWithPath: base)
        let rec = MoveRecorder(existing: [base, base + "-shm", base + "-wal"])

        let ok = MigrationService().archiveOldStore(at: url, using: rec.mover(mainPath: base))
        #expect(ok)
        // 主ファイルが最初、その後に -shm/-wal（順不同許容せず定義順）
        #expect(rec.moves.count == 3)
        #expect(rec.moves.first?.0 == "AzBodyNote.sqlite")
        let auxMoved = Set(rec.moves.dropFirst().map(\.0))
        #expect(auxMoved == ["AzBodyNote.sqlite-shm", "AzBodyNote.sqlite-wal"])
    }

    @Test("主ファイル移動失敗時は false を返し WAL/SHM を移動しない")
    @MainActor
    func doesNotMoveAuxWhenMainFails() {
        let base = "/tmp/AzBodyNote.sqlite"
        let url = URL(fileURLWithPath: base)
        let rec = MoveRecorder(existing: [base, base + "-shm", base + "-wal"])
        rec.failMainMove = true

        let ok = MigrationService().archiveOldStore(at: url, using: rec.mover(mainPath: base))
        #expect(!ok)
        // 主ファイル移動が失敗したので、補助ファイルには一切触れない
        #expect(rec.moves.isEmpty)
    }

    @Test("主ファイルが無ければ退避済み扱いで true（補助のみ追従）")
    @MainActor
    func treatsMissingMainAsArchived() {
        let base = "/tmp/AzBodyNote.sqlite"
        let url = URL(fileURLWithPath: base)
        // 主ファイルは既に無く、WAL だけ残っているケース
        let rec = MoveRecorder(existing: [base + "-wal"])

        let ok = MigrationService().archiveOldStore(at: url, using: rec.mover(mainPath: base))
        #expect(ok)
        #expect(rec.moves.map(\.0) == ["AzBodyNote.sqlite-wal"])
    }
}

// MARK: - HealthKit インポート結果の保持フィルタ（純粋ロジック）

@Suite("HealthKit retainedImportValues Tests")
@MainActor
struct HealthKitRetainTests {

    @Test("体脂肪率だけのレコードも保持される")
    func bodyFatOnlyIsRetained() {
        let v = HealthKitValues(date: Date(), bodyFat: 235)
        let result = HealthKitService.retainedImportValues([v], hiddenFields: [])
        #expect(result.count == 1)
        #expect(result.first?.bodyFat == 235)
    }

    @Test("全項目0のレコードは落ちる")
    func emptyRecordIsDropped() {
        let v = HealthKitValues(date: Date())
        #expect(HealthKitService.retainedImportValues([v], hiddenFields: []).isEmpty)
    }

    @Test("体脂肪率が非表示なら体脂肪率だけのレコードは落ちる")
    func hiddenBodyFatDropsBodyFatOnlyRecord() {
        let v = HealthKitValues(date: Date(), bodyFat: 235)
        let result = HealthKitService.retainedImportValues([v], hiddenFields: [GraphKind.bodyFat.rawValue])
        #expect(result.isEmpty)
    }

    @Test("結果は日時昇順に並ぶ")
    func resultsSortedByDate() {
        let cal = AppDateCalendar.gregorian
        let base = Date()
        let later   = HealthKitValues(date: cal.date(byAdding: .minute, value: 10, to: base)!, pulse: 70)
        let earlier = HealthKitValues(date: base, pulse: 72)
        let result = HealthKitService.retainedImportValues([later, earlier], hiddenFields: [])
        #expect(result.map(\.date) == [earlier.date, later.date])
    }

    @Test("削除しきれなかった分のレコードは取り込まない（記録の復活を防ぐ）")
    func excludedMinuteIsNotImported() {
        // 削除保留が残る分と、別の分の正常レコード
        let excludedDate = Date(timeIntervalSince1970: 1_700_000_000)
        let keptDate     = excludedDate.addingTimeInterval(120)   // 2分後 → 別の分
        let excluded = HealthKitValues(date: excludedDate, weight: 650)
        let kept     = HealthKitValues(date: keptDate, weight: 651)

        let result = HealthKitService.retainedImportValues(
            [excluded, kept],
            hiddenFields: [],
            excludingMinuteKeys: [HealthKitService.minuteKey(excludedDate)]
        )
        #expect(result.map(\.date) == [keptDate])
    }

    @Test("同じ分の別秒サンプルと統合され代表日時がズレても除外される（分単位除外）")
    func excludedMinuteMatchesDespiteRepresentativeDateShift() {
        // 削除保留は 10:00:30 の体重。統合後の代表日時は同じ分の別秒（10:00:10 の心拍）へズレている。
        // 代表日時が保留の秒と一致しなくても、同じ「分」なので除外されなければならない。
        let deletedWeightDate = Date(timeIntervalSince1970: 1_700_000_030)   // 10:00:30 相当
        let mergedRepresentative = Date(timeIntervalSince1970: 1_700_000_010) // 10:00:10 相当（統合後の代表）
        // 統合済みレコード（代表日時 10:00:10、心拍と体重が同居）
        let merged = HealthKitValues(date: mergedRepresentative, pulse: 72, weight: 650)

        let result = HealthKitService.retainedImportValues(
            [merged],
            hiddenFields: [],
            excludingMinuteKeys: [HealthKitService.minuteKey(deletedWeightDate)]
        )
        // 同じ分なので、代表日時がズレていても丸ごと除外される（体重の再取り込みを防ぐ）
        #expect(result.isEmpty)
    }
}

// MARK: - 削除保留の再処理が同日時の新しい書込を上書きしない判定

@Suite("deletionRetryShouldYield Tests")
@MainActor
struct DeletionRetryYieldTests {

    @Test("再処理 × 先行がユーザー書込 → 譲る（true）")
    func retryYieldsToUserWrite() {
        // 記録を作り直した（isDeletionRetry: false の書込）直後に削除再試行が来ても、上書きしない
        #expect(HealthKitService.deletionRetryShouldYield(
            isDeletionRetry: true, previousIsDeletionRetry: false))
    }

    @Test("再処理 × 先行も再処理 → 譲らない（false・重複予約でよい）")
    func retryDoesNotYieldToAnotherRetry() {
        #expect(!HealthKitService.deletionRetryShouldYield(
            isDeletionRetry: true, previousIsDeletionRetry: true))
    }

    @Test("再処理 × 先行なし → 譲らない（false）")
    func retryDoesNotYieldWhenNoPrevious() {
        #expect(!HealthKitService.deletionRetryShouldYield(
            isDeletionRetry: true, previousIsDeletionRetry: nil))
    }

    @Test("通常書込（再処理でない）は先行が何であれ譲らない（後勝ち）")
    func normalWriteNeverYields() {
        #expect(!HealthKitService.deletionRetryShouldYield(
            isDeletionRetry: false, previousIsDeletionRetry: false))
        #expect(!HealthKitService.deletionRetryShouldYield(
            isDeletionRetry: false, previousIsDeletionRetry: true))
        #expect(!HealthKitService.deletionRetryShouldYield(
            isDeletionRetry: false, previousIsDeletionRetry: nil))
    }
}

// MARK: - 記録日時の編集で旧 HealthKit 日時を削除する判定（純粋ロジック）

@Suite("staleHealthKitDate Tests")
@MainActor
struct StaleHealthKitDateTests {

    @Test("日時を変更したら旧日時が削除対象になる")
    func changedDateProducesStaleDate() {
        let old = Date(timeIntervalSince1970: 1_000_000)
        let new = Date(timeIntervalSince1970: 2_000_000)
        #expect(RecordEditViewModel.staleHealthKitDate(previousDate: old, newDate: new) == old)
    }

    @Test("日時が変わらなければ削除不要（nil）")
    func unchangedDateProducesNil() {
        let d = Date(timeIntervalSince1970: 1_000_000)
        #expect(RecordEditViewModel.staleHealthKitDate(previousDate: d, newDate: d) == nil)
    }

    @Test("旧日時が無い（新規追加）なら削除不要（nil）")
    func noPreviousDateProducesNil() {
        #expect(RecordEditViewModel.staleHealthKitDate(previousDate: nil, newDate: Date()) == nil)
    }
}

// MARK: - 環境データを自動取得できる時間帯の判定

@Suite("EnvironmentAutomaticFetchRange Tests")
@MainActor
struct EnvironmentAutomaticFetchRangeTests {

    private let now = Date(timeIntervalSince1970: 1_000_000)

    @Test("現在との差が3時間未満なら自動取得できる")
    func withinThreeHoursCanFetch() {
        let justInside = now.addingTimeInterval(3 * 60 * 60 - 1)
        #expect(EnvironmentEditViewModel.isWithinAutomaticFetchRange(justInside, now: now))
    }

    @Test("過去方向へ3時間差なら自動取得できない")
    func threeHoursPastCannotFetch() {
        let boundary = now.addingTimeInterval(-3 * 60 * 60)
        #expect(!EnvironmentEditViewModel.isWithinAutomaticFetchRange(boundary, now: now))
    }

    @Test("未来方向へ3時間差なら自動取得できない")
    func threeHoursFutureCannotFetch() {
        let boundary = now.addingTimeInterval(3 * 60 * 60)
        #expect(!EnvironmentEditViewModel.isWithinAutomaticFetchRange(boundary, now: now))
    }
}

// MARK: - HealthKit 削除対象日時の判定（記録削除・再試行の前提）

// AppSettings.shared（UserDefaults 共有）を退避・復元するため直列化する
@Suite("appWrittenDateForDeletion Tests", .serialized)
@MainActor
struct AppWrittenDeletionTests {

    /// HK 設定を退避・復元しつつブロックを実行する
    private func withHKSettings(enabled: Bool, direction: HKSyncDirection, _ body: () -> Void) {
        let s = AppSettings.shared
        let savedEnabled = s.hkEnabled
        let savedDirection = s.hkDirection
        defer { s.hkEnabled = savedEnabled; s.hkDirection = savedDirection }
        s.hkEnabled = enabled
        s.hkDirection = direction.rawValue
        body()
    }

    private func record(source: RecordDataSource, at date: Date = Date()) -> BodyRecord {
        let r = BodyRecord(dateTime: date)
        r.dataSource = source
        return r
    }

    @Test("書込許可あり・アプリ入力レコードは日時を返す")
    func appInputReturnsDate() {
        let date = Date(timeIntervalSince1970: 1_500_000)
        withHKSettings(enabled: true, direction: .both) {
            let r = record(source: .appInput, at: date)
            #expect(HealthKitService.shared.appWrittenDateForDeletion(of: r) == date)
        }
    }

    @Test("HealthKit 由来レコード（hkImport/hkModified）は対象外で nil")
    func healthKitSourcedReturnsNil() {
        withHKSettings(enabled: true, direction: .both) {
            #expect(HealthKitService.shared.appWrittenDateForDeletion(of: record(source: .hkImport)) == nil)
            #expect(HealthKitService.shared.appWrittenDateForDeletion(of: record(source: .hkModified)) == nil)
        }
    }

    @Test("連携OFFなら nil")
    func disabledReturnsNil() {
        withHKSettings(enabled: false, direction: .both) {
            #expect(HealthKitService.shared.appWrittenDateForDeletion(of: record(source: .appInput)) == nil)
        }
    }

    @Test("読み取り専用（書込不可）なら nil")
    func readOnlyReturnsNil() {
        withHKSettings(enabled: true, direction: .readOnly) {
            #expect(HealthKitService.shared.appWrittenDateForDeletion(of: record(source: .appInput)) == nil)
        }
    }
}

// MARK: - 書き出しファイル書込の成否（共有・完了表示へ進むかの前提）

@Suite("ExportFileWriter Tests")
@MainActor
struct ExportFileWriterTests {

    @Test("書込可能なパスなら URL を返す")
    func writableReturnsURL() throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("export-test-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let url = dir.appendingPathComponent("out.json")
        let data = Data("{}".utf8)
        let result = ExportFileWriter.write(to: url, data: data)
        #expect(result == url)
        #expect(FileManager.default.fileExists(atPath: url.path))
    }

    @Test("書込先ディレクトリが存在しなければ nil（共有・完了へ進ませない）")
    func unwritablePathReturnsNil() {
        // 実在しない深い親ディレクトリ配下 → atomic write が失敗する
        let url = URL(fileURLWithPath: "/tmp/does-not-exist-\(UUID().uuidString)/sub/out.json")
        #expect(ExportFileWriter.write(to: url, data: Data("{}".utf8)) == nil)
    }
}

// MARK: - 編集で日時が別記録と同じ「分」になるかの検出

@Suite("hasSameMinuteConflict Tests")
@MainActor
struct SameMinuteConflictTests {

    /// 指定 timeIntervalSinceReferenceDate の日時でレコードを作って挿入する
    private func insert(_ context: ModelContext, at refSecs: Double) -> BodyRecord {
        let r = BodyRecord(dateTime: Date(timeIntervalSinceReferenceDate: refSecs))
        r.nBpHi_mmHg = 120; r.nBpLo_mmHg = 78
        context.insert(r)
        return r
    }

    /// ある分の開始秒（分ちょうど）。100分ちょうど = 6000 秒を基準に使う
    private let minuteBase: Double = 6000   // 分境界（6000/60=100 分ちょうど）

    @Test("別記録と同じ分へ日時変更したら衝突（true）")
    func conflictsWhenMovedIntoAnotherRecordsMinute() throws {
        let container = try makeInMemoryContainer()
        let context = ModelContext(container)
        // 別記録は minuteBase+10 秒（同じ分）に存在
        _ = insert(context, at: minuteBase + 10)
        // 編集対象は別の分（minuteBase+120）にいたのを、その分へ動かす
        let editing = insert(context, at: minuteBase + 120)
        try context.save()

        let result = RecordEditViewModel.hasSameMinuteConflict(
            newDate: Date(timeIntervalSinceReferenceDate: minuteBase + 30), // 同じ分の別秒へ
            previousDate: Date(timeIntervalSinceReferenceDate: minuteBase + 120),
            editing: editing,
            context: context
        )
        #expect(result)
    }

    @Test("同じ分に他の記録が無ければ衝突なし（false）")
    func noConflictWhenMinuteIsEmpty() throws {
        let container = try makeInMemoryContainer()
        let context = ModelContext(container)
        let editing = insert(context, at: minuteBase + 120)
        try context.save()

        let result = RecordEditViewModel.hasSameMinuteConflict(
            newDate: Date(timeIntervalSinceReferenceDate: minuteBase + 30),
            previousDate: Date(timeIntervalSinceReferenceDate: minuteBase + 120),
            editing: editing,
            context: context
        )
        #expect(!result)
    }

    @Test("自分自身は衝突に数えない（移動先の分に自分だけ）")
    func selfDoesNotCountAsConflict() throws {
        let container = try makeInMemoryContainer()
        let context = ModelContext(container)
        // 編集対象は別の分（minuteBase+120）に1件だけ。移動先の分には他の記録が無い
        let editing = insert(context, at: minuteBase + 120)
        try context.save()

        // minuteBase の分へ動かす。分は変わるが、その分にいるのは（移動後の）自分だけ → 衝突なし
        let result = RecordEditViewModel.hasSameMinuteConflict(
            newDate: Date(timeIntervalSinceReferenceDate: minuteBase + 30),
            previousDate: Date(timeIntervalSinceReferenceDate: minuteBase + 120),
            editing: editing,
            context: context
        )
        #expect(!result)
    }

    @Test("分が変わらなければ判定しない（false）")
    func noConflictWhenMinuteUnchanged() throws {
        let container = try makeInMemoryContainer()
        let context = ModelContext(container)
        _ = insert(context, at: minuteBase + 10)   // 同じ分に別記録あり
        let editing = insert(context, at: minuteBase + 20)
        try context.save()

        // previous も new も同じ分（minuteBase）内 → 分は変わっていないので警告しない
        let result = RecordEditViewModel.hasSameMinuteConflict(
            newDate: Date(timeIntervalSinceReferenceDate: minuteBase + 45),
            previousDate: Date(timeIntervalSinceReferenceDate: minuteBase + 20),
            editing: editing,
            context: context
        )
        #expect(!result)
    }

    @Test("隣の分の記録は衝突に数えない（分境界）")
    func adjacentMinuteIsNotConflict() throws {
        let container = try makeInMemoryContainer()
        let context = ModelContext(container)
        // 別記録は次の分（minuteBase+60）に存在
        _ = insert(context, at: minuteBase + 60)
        let editing = insert(context, at: minuteBase + 120)
        try context.save()

        // minuteBase の分へ動かす → 隣の分の記録は数えない
        let result = RecordEditViewModel.hasSameMinuteConflict(
            newDate: Date(timeIntervalSinceReferenceDate: minuteBase + 30),
            previousDate: Date(timeIntervalSinceReferenceDate: minuteBase + 120),
            editing: editing,
            context: context
        )
        #expect(!result)
    }
}

// MARK: - HealthKit 書込キューの統合テスト（取消・直列化・削除保留解除）

/// テスト用の削除保留ストア（UserDefaults を汚さない）
@MainActor
private final class InMemoryPendingDeletionStore: PendingDeletionStore {
    var timestamps: Set<Double> = []
}

/// 注入する save/delete の呼び出しを記録し、失敗やゲート（待機）を仕込める Fake I/O。
///
/// ゲートの使い方（Task.yield に依存しない安定した順序制御）:
///   1. `useSaveGate = true` にしておく。
///   2. `await io.awaitSaveStarted()` で save がゲートに到達するのを**明示的に待つ**。
///   3. その後 `openSaveGate()` でゲートを開ける。
/// `awaitSaveStarted` は「save が既にゲートに入っていれば即座に」「まだなら到達まで」待つので、
/// テストとサービス側の実行順に関わらず停止しない。
@MainActor
private final class FakeHealthKitIO {
    private(set) var saveCount = 0
    private(set) var deleteCount = 0
    private(set) var savedSampleCounts: [Int] = []
    private(set) var deletedDates: [Date] = []
    /// 記録した「操作の順序」（"save" / "delete"）。直列化の検証に使う
    private(set) var operationLog: [String] = []

    /// I/O（save/delete）の現在の同時実行数と、その観測された最大値。
    /// 直列化されていれば最大値は 1 を超えない。
    private(set) var inFlight = 0
    private(set) var maxInFlight = 0

    var saveShouldFail = false
    var deleteShouldFail = false
    var useSaveGate = false

    private func enter() { inFlight += 1; maxInFlight = max(maxInFlight, inFlight) }
    private func leave() { inFlight -= 1 }

    /// save をここで待たせるためのゲート（非nilの間、save はこの継続が resume されるまでブロック）
    private var saveGate: CheckedContinuation<Void, Never>?

    /// save がゲートに到達したことを通知するための待ち合わせ。
    /// - pendingStartSignals: 到達済みだがまだ待ち手がいない回数（取りこぼし防止のバッファ）
    /// - startWaiter: 先に awaitSaveStarted された場合の待ち手
    private var pendingStartSignals = 0
    private var startWaiter: CheckedContinuation<Void, Never>?

    struct FakeError: Error {}

    /// save がゲートに到達するまで待つ。既に到達済みなら即座に返る。
    func awaitSaveStarted() async {
        if pendingStartSignals > 0 {
            pendingStartSignals -= 1
            return
        }
        await withCheckedContinuation { startWaiter = $0 }
    }

    /// ゲートで待っている save を1つ進める。
    func openSaveGate() { saveGate?.resume(); saveGate = nil }

    private func signalSaveStarted() {
        if let waiter = startWaiter {
            startWaiter = nil
            waiter.resume()
        } else {
            // まだ待ち手がいなければ取りこぼさないようバッファに積む
            pendingStartSignals += 1
        }
    }

    func save(_ samples: [HKSample]) async throws {
        operationLog.append("save")
        enter(); defer { leave() }
        // ゲートが要求されていれば、到達を通知してから継続を待つ（直列化・競合の順序を作るため）。
        // ゲート待ちの間も in-flight として数えるので、この間に別の I/O が入れば maxInFlight が 2 以上になる。
        if useSaveGate {
            await withCheckedContinuation { cont in
                saveGate = cont
                signalSaveStarted()   // ゲートに入った＝開始したことをテストへ通知
            }
        }
        saveCount += 1
        savedSampleCounts.append(samples.count)
        if saveShouldFail { throw FakeError() }
    }

    func delete(_ date: Date, _ excluding: Set<UUID>) async throws {
        operationLog.append("delete")
        enter(); defer { leave() }
        deleteCount += 1
        deletedDates.append(date)
        if deleteShouldFail { throw FakeError() }
    }
}

@Suite("HealthKit 書込キュー統合 Tests", .serialized)
@MainActor
struct HealthKitWriteQueueTests {

    private func makeService(
        store: InMemoryPendingDeletionStore,
        io: FakeHealthKitIO
    ) -> HealthKitService {
        HealthKitService(
            pendingDeletionStore: store,
            saveSamples: { try await io.save($0) },
            deleteAppSamples: { try await io.delete($0, $1) }
        )
    }

    private func date(_ refSecs: Double) -> Date { Date(timeIntervalSince1970: refSecs) }

    @Test("削除予約が成功すると削除保留が解除される")
    func scheduleDeleteClearsPendingOnSuccess() async {
        let store = InMemoryPendingDeletionStore()
        let io = FakeHealthKitIO()
        let service = makeService(store: store, io: io)

        // 空値クリア（削除）を予約 → 完了を待つ
        await service.scheduleDelete(at: date(1000)).value

        #expect(io.deleteCount == 1)          // 削除I/Oが1回呼ばれた
        #expect(store.timestamps.isEmpty)     // 成功したので保留は解除
    }

    @Test("削除が失敗すると削除保留が残る")
    func scheduleDeleteKeepsPendingOnFailure() async {
        let store = InMemoryPendingDeletionStore()
        let io = FakeHealthKitIO()
        io.deleteShouldFail = true
        let service = makeService(store: store, io: io)

        await service.scheduleDelete(at: date(1000)).value

        #expect(io.deleteCount == 1)
        #expect(store.timestamps.contains(1000))   // 失敗したので保留は残る
    }

    @Test("非空書込が成功すると同日時の削除保留が解除される")
    func nonEmptyWriteClearsPending() async {
        let store = InMemoryPendingDeletionStore()
        let io = FakeHealthKitIO()
        let service = makeService(store: store, io: io)
        // 事前に削除保留がある状態を作る（過去の削除失敗を模す）
        store.timestamps = [1000]

        // 同日時に記録を作り直す（非空書込）
        await service.scheduleWrite(HealthKitValues(date: date(1000), pulse: 72)).value

        #expect(io.saveCount == 1)              // 保存された
        #expect(store.timestamps.isEmpty)       // 非空書込成功で保留解除（write 内の removePendingDeletion）
    }

    @Test("同日時の書込は直列化され、I/Oの同時実行数が1を超えない")
    func sameDateWritesAreSerialized() async {
        let store = InMemoryPendingDeletionStore()
        let io = FakeHealthKitIO()
        io.useSaveGate = true   // 先行 save をゲートで止め、実行中の状態を作る
        let service = makeService(store: store, io: io)

        // 先行書込を予約 → save がゲートに到達する（＝実行中）まで確実に待つ
        let first = service.scheduleWrite(HealthKitValues(date: date(2000), pulse: 60))
        await io.awaitSaveStarted()

        // 先行が実行中のまま、同日時へ後発を予約する。
        // 直列化されていれば、後発は先行の save→delete が終わるまで開始しない。
        // 以降の I/O をゲートで止めないよう false に戻す（後発はブロックせず走らせる）。
        io.useSaveGate = false
        let second = service.scheduleWrite(HealthKitValues(date: date(2000), pulse: 88))

        // 先行を進ませて全体を完了させる
        io.openSaveGate()
        await first.value
        await second.value

        // 直列化の核心: save/delete の同時実行数の最大値が 1 を超えないこと。
        // 2 以上なら「先行の処理中に後発の I/O が割り込んだ」＝直列化の破れ。
        #expect(io.maxInFlight == 1, "I/O が並行実行された（同時実行数 \(io.maxInFlight)）")

        // 後勝ちで先行はスキップされ得るが、最新の非空書込は必ず保存される
        #expect(io.saveCount >= 1)
        // 各 write は save→delete の順で、delete が save に先行しない
        var sawSave = false
        for op in io.operationLog {
            if op == "save" { sawSave = true }
            if op == "delete" { #expect(sawSave, "delete が save より先に実行された（交錯）") }
        }
    }

    @Test("削除再試行はユーザーの非空書込を上書きしない（記録が消えない）")
    func deletionRetryDoesNotOverrideUserWrite() async {
        let store = InMemoryPendingDeletionStore()
        let io = FakeHealthKitIO()
        io.useSaveGate = true   // ユーザー書込の save を止めて、その間に削除再試行を割り込ませる
        let service = makeService(store: store, io: io)
        store.timestamps = [3000]   // この日時に削除保留がある

        // ユーザーが同日時に記録を作り直す（非空・isDeletionRetry: false）
        let userWrite = service.scheduleWrite(HealthKitValues(date: date(3000), weight: 650))
        // save がゲートに到達する（＝キューに載って処理開始）まで確実に待つ
        await io.awaitSaveStarted()
        // 削除再試行（isDeletionRetry: true）→ ユーザー書込に譲り、予約をスキップして同じタスクを返すはず
        let retry = service.scheduleWrite(HealthKitValues(date: date(3000)), isDeletionRetry: true)
        // ユーザー書込を完了させる
        io.openSaveGate()
        await userWrite.value
        await retry.value

        // ユーザー書込は保存された（削除再試行に潰されていない）。
        // 削除再試行は先行のユーザー書込へ譲り、独立した空値クリアを予約しない。
        // （非空 write 自身は旧サンプル掃除で delete を1回呼ぶが、それは書込成功の一部）
        #expect(io.saveCount == 1)
        #expect(store.timestamps.isEmpty)   // 非空書込成功で保留は解除された
        // save が1回だけ＝削除再試行が別タスクとして走っていない
        #expect(io.savedSampleCounts == [1])   // weight のみ1サンプル
    }
}

// MARK: - 直前の状況テスト

/// 症状記録も扱えるインメモリ ModelContainer
@MainActor
private func makeSymptomInMemoryContainer() throws -> ModelContainer {
    let config = ModelConfiguration(isStoredInMemoryOnly: true)
    return try ModelContainer(for: BodyRecord.self, SymptomRecord.self, configurations: config)
}

@Suite("Symptom Trigger Tests")
struct SymptomTriggerTests {

    private struct ForcedSaveError: Error {}

    @Test("続けて記録は同時発生に共通する項目だけを引き継ぐ")
    @MainActor
    func continuationCarriesSharedValuesOnly() {
        let start = Date(timeIntervalSince1970: 1_780_000_000)
        var environment = EnvironmentSnapshot()
        environment.source = .manual
        environment.temp_10c = 245
        environment.isTempSet = true

        let vm = SymptomEditViewModel(mode: .addNew)
        vm.startAt = start
        vm.endAt = start.addingTimeInterval(3600)
        vm.progressState = .completedKnown
        vm.symptomID = "headache"
        vm.severity = .severe
        vm.note = "強い痛み"
        vm.medicineIDs = ["analgesic"]
        vm.triggerIDs = ["lackOfSleep", "stress"]
        vm.environment = environment

        let next = vm.makeContinuation()

        #expect(next.startAt == start)
        #expect(next.environment == environment)
        #expect(next.triggerIDs == ["lackOfSleep", "stress"])
        #expect(next.symptomID.isEmpty)
        #expect(next.severity == .defaultForNewRecord)
        #expect(next.medicineIDs.isEmpty)
        #expect(next.note.isEmpty)
        #expect(next.progressState == .ongoing)
        #expect(next.endAt == start)
        #expect(!next.isModified)
        #expect(!next.canSave)
    }

    @Test("症状の3状態は終了情報へ正しく対応する")
    func progressStateMapping() {
        let start = Date(timeIntervalSince1970: 1_780_000_000)
        let record = SymptomRecord(startAt: start, symptomID: "headache")

        #expect(record.progressState == .completedUnknown)
        #expect(!record.needsEnding)
        #expect(record.isCompleted)
        #expect(record.endAt == nil)

        record.progressState = .ongoing
        #expect(record.progressState == .ongoing)
        #expect(record.needsEnding)
        #expect(record.endAt == nil)

        record.progressState = .completedKnown
        #expect(record.progressState == .completedKnown)
        #expect(!record.needsEnding)
        #expect(record.isCompleted)
        #expect(record.endAt != nil)

        record.progressState = .completedUnknown
        #expect(record.progressState == .completedUnknown)
        #expect(!record.bOngoing)
        #expect(record.isCompleted)
        #expect(record.endAt == nil)
    }

    @Test("終息スイッチと不明操作で3状態を切り替える")
    @MainActor
    func endSwitchStateChanges() {
        let vm = SymptomEditViewModel(mode: .addNew)

        #expect(!vm.hasEnded)
        #expect(vm.progressState == .ongoing)

        vm.setHasEnded(true)
        #expect(vm.hasEnded)
        #expect(vm.progressState == .completedKnown)

        vm.setEndDateUnknown()
        #expect(vm.hasEnded)
        #expect(vm.progressState == .completedUnknown)

        vm.setHasEnded(false)
        #expect(!vm.hasEnded)
        #expect(vm.progressState == .ongoing)
    }

    @Test("直前の状況IDは JSON で往復し、空や壊れた値は空配列になる")
    func triggerIDsAccessor() {
        let record = SymptomRecord(startAt: Date(), symptomID: "headache")
        #expect(record.triggerIDs.isEmpty)

        record.triggerIDs = ["lackOfSleep", "stress"]
        #expect(record.triggerIDs == ["lackOfSleep", "stress"])
        #expect(!record.sTriggerIDs.isEmpty)

        record.triggerIDs = []
        #expect(record.sTriggerIDs.isEmpty)

        record.sTriggerIDs = "{broken"
        #expect(record.triggerIDs.isEmpty)
    }

    @Test("バックアップの書き出しと取り込みで直前の状況とタグリストが復元される")
    @MainActor
    func jsonRoundTrip() throws {
        let sourceContainer = try makeSymptomInMemoryContainer()
        let sourceContext = ModelContext(sourceContainer)
        let start = Date(timeIntervalSince1970: 1_780_000_000)
        let userTagID = SymptomTag.newUserDefinedID()
        let record = SymptomRecord(startAt: start, symptomID: "headache")
        record.triggerIDs = ["lackOfSleep", userTagID]
        record.medicineIDs = ["analgesic"]
        sourceContext.insert(record)
        try sourceContext.save()

        var triggerTags = SymptomTagList(tags: TriggerCatalog.defaultTagIDs.map { SymptomTag(id: $0) })
        // #expect の中では mutating メソッドを呼べないので、結果を受けてから確かめる
        let added = triggerTags.add(id: userTagID, customName: "長電話")
        #expect(added)

        let data = try RecordsJSONIO.export(records: [], symptoms: [record], triggerTags: triggerTags)
        // 人が読めるよう表示名も出ている
        let text = String(data: data, encoding: .utf8) ?? ""
        #expect(text.contains("\"triggerIds\""))
        #expect(text.contains("長電話"))

        let destinationContainer = try makeSymptomInMemoryContainer()
        let destinationContext = ModelContext(destinationContainer)
        let result = try RecordsJSONIO.importJSON(data, into: destinationContext)
        #expect(result.symptomsInserted == 1)
        #expect(result.triggerTags?.tag(for: userTagID)?.triggerDisplayName == "長電話")

        let restored = try #require(try destinationContext.fetch(FetchDescriptor<SymptomRecord>()).first)
        #expect(restored.triggerIDs == ["lackOfSleep", userTagID])
        #expect(restored.medicineIDs == ["analgesic"])
        #expect(restored.progressState == .completedUnknown)
    }

    @Test("思い当たらないタグはバックアップで復元される")
    @MainActor
    func nothingComesToMindRoundTrip() throws {
        let sourceContainer = try makeSymptomInMemoryContainer()
        let sourceContext = ModelContext(sourceContainer)
        let record = SymptomRecord(
            startAt: Date(timeIntervalSince1970: 1_780_000_000),
            symptomID: "headache"
        )
        record.triggerIDs = [TriggerCatalog.nothingComesToMindID]
        sourceContext.insert(record)
        try sourceContext.save()

        let data = try RecordsJSONIO.export(records: [], symptoms: [record])
        let destinationContainer = try makeSymptomInMemoryContainer()
        let destinationContext = ModelContext(destinationContainer)
        try RecordsJSONIO.importJSON(data, into: destinationContext)

        let restored = try #require(try destinationContext.fetch(FetchDescriptor<SymptomRecord>()).first)
        #expect(restored.triggerIDs == [TriggerCatalog.nothingComesToMindID])
    }

    @Test("室内値と端末気圧だけの環境もバックアップで往復する")
    @MainActor
    func indoorOnlyEnvironmentRoundTrip() throws {
        let sourceContainer = try makeSymptomInMemoryContainer()
        let sourceContext = ModelContext(sourceContainer)
        let record = SymptomRecord(startAt: Date(timeIntervalSince1970: 1_780_000_000), symptomID: "headache")
        // 屋外の取得元は無し（.none）のまま、室内と端末の値だけを持つ
        record.nIndoorTemp_10c = 0          // 0℃ も有効値
        record.bIndoorTempSet = true
        record.nIndoorHumidity_p = 45
        record.bIndoorHumiditySet = true
        record.nDevicePressure_10hpa = 10085
        sourceContext.insert(record)
        try sourceContext.save()

        let data = try RecordsJSONIO.export(records: [], symptoms: [record])
        let destinationContainer = try makeSymptomInMemoryContainer()
        let destinationContext = ModelContext(destinationContainer)
        try RecordsJSONIO.importJSON(data, into: destinationContext)

        let restored = try #require(try destinationContext.fetch(FetchDescriptor<SymptomRecord>()).first)
        #expect(restored.weatherSource == .none)
        #expect(restored.bIndoorTempSet)
        #expect(restored.nIndoorTemp_10c == 0)
        #expect(restored.bIndoorHumiditySet)
        #expect(restored.nIndoorHumidity_p == 45)
        #expect(restored.nDevicePressure_10hpa == 10085)
        #expect(!restored.bTempSet)
    }

    @Test("0℃の環境は環境シートで開き直して閉じても入力済みのまま残る")
    @MainActor
    func zeroTemperatureSurvivesEnvironmentSheet() {
        var snapshot = EnvironmentSnapshot()
        snapshot.source = .manual
        snapshot.temp_10c = 0
        snapshot.isTempSet = true
        snapshot.indoorTemp_10c = 0
        snapshot.isIndoorTempSet = true

        let vm = EnvironmentEditViewModel(snapshot: snapshot, recordDate: Date())
        #expect(vm.tempText == "0.0")
        #expect(vm.indoorTempText == "0.0")

        let reopened = vm.snapshot()
        #expect(reopened.isTempSet)
        #expect(reopened.temp_10c == 0)
        #expect(reopened.isIndoorTempSet)
        #expect(reopened.indoorTemp_10c == 0)
    }

    @Test("気象データの自動取得は、プレミアムでオンにし、屋外の値が空のときだけ働く")
    @MainActor
    func weatherAutoFetchConditions() {
        guard EnvironmentEditViewModel.isLikelyInJapan else { return }
        let suite = "weatherAutoFetchConditions"
        let planDefaults = UserDefaults(suiteName: suite)!
        planDefaults.removePersistentDomain(forName: suite)
        let original = AppSettings.shared.weatherAutoFetch
        defer {
            planDefaults.removePersistentDomain(forName: suite)
            AppSettings.shared.weatherAutoFetch = original
        }
        let store = UsagePlanStore(defaults: planDefaults)
        let vm = EnvironmentEditViewModel(snapshot: EnvironmentSnapshot(), recordDate: Date(), planStore: store)

        AppSettings.shared.weatherAutoFetch = true
        #expect(!vm.fetchesWeatherAutomatically)
        store.debugPremium = true
        #expect(vm.fetchesWeatherAutomatically)
        // 自動で取得する間はボタンを隠し、失敗したときだけやり直せるように出す
        #expect(!vm.showsWeatherFetchButton)
        vm.errorMessage = "error"
        #expect(vm.showsWeatherFetchButton)
        vm.errorMessage = nil
        vm.tempText = "20.0"
        #expect(!vm.fetchesWeatherAutomatically)
        vm.tempText = ""
        AppSettings.shared.weatherAutoFetch = false
        #expect(!vm.fetchesWeatherAutomatically)
    }

    @Test("室内の気圧は手で入力でき、開き直しても残る")
    @MainActor
    func indoorPressureCanBeTyped() throws {
        let vm = EnvironmentEditViewModel(snapshot: EnvironmentSnapshot(), recordDate: Date())
        vm.indoorPressureText = "1008.5"
        let typed = vm.snapshot()
        #expect(typed.devicePressure_10hpa == 10085)
        #expect(typed.isDevicePressureTyped == true)
        #expect(typed.pressure_10hpa == 0)
        #expect(EnvironmentEditViewModel(snapshot: typed, recordDate: Date()).snapshot() == typed)

        // 端末で測った値は、開いて閉じただけでは変わらない
        var measured = EnvironmentSnapshot()
        measured.devicePressure_10hpa = 10132
        #expect(EnvironmentEditViewModel(snapshot: measured, recordDate: Date()).snapshot() == measured)

        // 手入力の印が無い以前の記録も読める
        let data = try JSONEncoder().encode(measured)
        #expect(!String(decoding: data, as: UTF8.self).contains("isDevicePressureTyped"))
        #expect(try JSONDecoder().decode(EnvironmentSnapshot.self, from: data) == measured)
    }

    @Test("広告を見たあとは、取得に成功するまで再試行に広告を求めない")
    @MainActor
    func adRewardKeepsUntilFetchSucceeds() {
        // 広告は国内の気象データ取得にだけ掛かる。国外と推定される環境（英語の端末など）では対象外
        guard EnvironmentEditViewModel.isLikelyInJapan else { return }
        let key = "UDEF_LastWeatherFetchAt"
        let original = UserDefaults.standard.object(forKey: key)
        defer { UserDefaults.standard.set(original, forKey: key) }
        // 1時間以内に取得済み＝本来は広告が必要な状態にする
        UserDefaults.standard.set(Date(), forKey: key)

        // 端末がプレミアム（検証用の切り替えを含む）でも、広告付きとして確かめる
        let suite = "adRewardKeepsUntilFetchSucceeds"
        let planDefaults = UserDefaults(suiteName: suite)!
        planDefaults.removePersistentDomain(forName: suite)
        defer { planDefaults.removePersistentDomain(forName: suite) }

        let vm = EnvironmentEditViewModel(
            snapshot: EnvironmentSnapshot(),
            recordDate: Date(),
            planStore: UsagePlanStore(defaults: planDefaults)
        )
        #expect(vm.weatherGate == .needsAd)

        vm.grantAdReward()
        // 視聴済みなら、通信失敗後の再試行でも広告経路に入らない
        #expect(vm.weatherGate == .open)
    }

    @Test("直前の状況が無い旧バックアップも取り込め、状況は空になる")
    @MainActor
    func importLegacyBackupWithoutTriggers() throws {
        let json = """
        {
          "schemaVersion": 2,
          "records": [],
          "symptoms": [
            { "startAt": "2026-05-01T09:00:00+09:00", "symptomId": "headache", "medicineIds": ["rest"] }
          ]
        }
        """
        let container = try makeSymptomInMemoryContainer()
        let context = ModelContext(container)
        let result = try RecordsJSONIO.importJSON(Data(json.utf8), into: context)
        #expect(result.symptomsInserted == 1)
        #expect(result.triggerTags == nil)

        let restored = try #require(try context.fetch(FetchDescriptor<SymptomRecord>()).first)
        #expect(restored.triggerIDs.isEmpty)
        #expect(restored.medicineIDs == ["rest"])
    }

    @Test("ID が無く表示名だけの薬・直前の状況は辞書と同梱タグリストから復元する")
    @MainActor
    func importResolvesNamesWithoutIDs() throws {
        let stressName = try #require(TriggerCatalog.entry(for: "stress")).localizedName
        let userTagID = SymptomTag.newUserDefinedID()
        let json = """
        {
          "schemaVersion": 2,
          "records": [],
          "triggerTags": { "tags": [ { "id": "\(userTagID)", "customName": "長電話" } ] },
          "symptoms": [
            { "startAt": "2026-05-01T09:00:00+09:00", "symptomId": "headache",
              "medicines": ["誰も知らない薬"],
              "triggers": ["\(stressName)", "長電話", "\(stressName)"] }
          ]
        }
        """
        let context = ModelContext(try makeSymptomInMemoryContainer())
        try RecordsJSONIO.importJSON(Data(json.utf8), into: context)

        let restored = try #require(try context.fetch(FetchDescriptor<SymptomRecord>()).first)
        #expect(restored.triggerIDs == ["stress", userTagID])
        // 引けない名前は取り込まない
        #expect(restored.medicineIDs.isEmpty)
    }

    @Test("ID が無く表示名だけの症状は辞書と同梱タグリストから復元する")
    @MainActor
    func importResolvesSymptomNameWithoutID() throws {
        let headacheName = try #require(SymptomCatalog.entry(for: "headache")).localizedName
        let userSymptomID = SymptomTag.newUserDefinedID()
        let json = """
        {
          "schemaVersion": 2,
          "records": [],
          "symptomTags": { "tags": [ { "id": "\(userSymptomID)", "customName": "独自の症状" } ] },
          "symptoms": [
            { "startAt": "2026-05-01T09:00:00+09:00", "symptom": "独自の症状" },
            { "startAt": "2026-05-02T09:00:00+09:00", "symptom": " \(headacheName) " },
            { "startAt": "2026-05-03T09:00:00+09:00", "symptom": "誰も知らない症状" }
          ]
        }
        """
        let context = ModelContext(try makeSymptomInMemoryContainer())
        let result = try RecordsJSONIO.importJSON(Data(json.utf8), into: context)
        #expect(result.symptomsInserted == 2)
        #expect(result.symptomsSkipped == 1)

        let restored = try context.fetch(
            FetchDescriptor<SymptomRecord>(sortBy: [SortDescriptor(\.startAt)])
        )
        #expect(restored.map(\.sSymptomID) == [userSymptomID, "headache"])
    }

    @Test("終了が開始より前の症状は終了日時不明として取り込む")
    @MainActor
    func importDropsEndBeforeStart() throws {
        let json = """
        {
          "schemaVersion": 2,
          "records": [],
          "symptoms": [
            { "startAt": "2026-05-01T09:00:00+09:00", "endAt": "2026-05-01T08:00:00+09:00",
              "symptomId": "headache" },
            { "startAt": "2026-05-02T09:00:00+09:00", "endAt": "2026-05-02T10:00:00+09:00",
              "symptomId": "headache" }
          ]
        }
        """
        let context = ModelContext(try makeSymptomInMemoryContainer())
        try RecordsJSONIO.importJSON(Data(json.utf8), into: context)

        let restored = try context.fetch(
            FetchDescriptor<SymptomRecord>(sortBy: [SortDescriptor(\.startAt)])
        )
        #expect(restored.count == 2)
        #expect(restored[0].endAt == nil)
        #expect(!restored[0].bOngoing)
        #expect(restored[1].endAt != nil)
    }

    @Test("環境と直前の状況が無い旧形式を重ねても既存の値を保持する")
    @MainActor
    func legacySymptomImportKeepsWeatherAndTriggers() throws {
        let container = try makeSymptomInMemoryContainer()
        let context = ModelContext(container)
        let start = try #require(ISO8601DateFormatter().date(from: "2026-05-01T00:00:00Z"))
        let existing = SymptomRecord(startAt: start, symptomID: "headache")
        existing.triggerIDs = ["stress"]
        existing.nDevicePressure_10hpa = 10085
        context.insert(existing)
        try context.save()

        let json = """
        {
          "schemaVersion": 2,
          "records": [],
          "symptoms": [
            { "startAt": "2026-05-01T09:00:00+09:00", "symptomId": "headache", "severity": 2 }
          ]
        }
        """
        let result = try RecordsJSONIO.importJSON(Data(json.utf8), into: context)
        #expect(result.symptomsUpdated == 1)

        let restored = try #require(try context.fetch(FetchDescriptor<SymptomRecord>()).first)
        #expect(restored.triggerIDs == ["stress"])
        #expect(restored.nDevicePressure_10hpa == 10085)
    }

    @Test("環境と直前の状況が null や空なら既存の値を空にする")
    @MainActor
    func explicitNullClearsWeatherAndTriggers() throws {
        let container = try makeSymptomInMemoryContainer()
        let context = ModelContext(container)
        let start = try #require(ISO8601DateFormatter().date(from: "2026-05-01T00:00:00Z"))
        let existing = SymptomRecord(startAt: start, symptomID: "headache")
        existing.triggerIDs = ["stress"]
        existing.nDevicePressure_10hpa = 10085
        context.insert(existing)
        try context.save()

        // 値の無い記録の書き出しは weather が null、triggerIds が空配列になる
        let source = SymptomRecord(startAt: start, symptomID: "headache")
        let data = try RecordsJSONIO.export(records: [], symptoms: [source])
        let text = String(data: data, encoding: .utf8) ?? ""
        #expect(text.contains("\"weather\":null"))
        #expect(text.contains("\"triggerIds\":[]"))

        try RecordsJSONIO.importJSON(data, into: context)
        let restored = try #require(try context.fetch(FetchDescriptor<SymptomRecord>()).first)
        #expect(restored.triggerIDs.isEmpty)
        #expect(restored.nDevicePressure_10hpa == 0)
    }

    @Test("取り込み時に1件あたりの直前の状況は上限で切り詰める")
    @MainActor
    func importClampsTriggerCount() throws {
        let ids = (0..<(SymptomLimits.maxTriggersPerRecord + 5)).map { "\"t\($0)\"" }
        let json = """
        {
          "schemaVersion": 2,
          "records": [],
          "symptoms": [
            { "startAt": "2026-05-01T09:00:00+09:00", "symptomId": "headache",
              "triggerIds": [\(ids.joined(separator: ","))] }
          ]
        }
        """
        let container = try makeSymptomInMemoryContainer()
        let context = ModelContext(container)
        try RecordsJSONIO.importJSON(Data(json.utf8), into: context)
        let restored = try #require(try context.fetch(FetchDescriptor<SymptomRecord>()).first)
        #expect(restored.triggerIDs.count == SymptomLimits.maxTriggersPerRecord)
    }

    @Test("保存失敗時は測定記録と症状メモをまとめてロールバックする")
    @MainActor
    func saveFailureRollsBackRecordsAndSymptoms() throws {
        let json = """
        {
          "schemaVersion": 2,
          "records": [
            { "dateTime": "2026-05-01T08:00:00+09:00", "bpSystolic": 130 }
          ],
          "symptoms": [
            { "startAt": "2026-05-01T09:00:00+09:00", "symptomId": "headache" }
          ]
        }
        """
        let container = try makeSymptomInMemoryContainer()
        let context = ModelContext(container)
        var saveCount = 0
        do {
            _ = try RecordsJSONIO.importJSON(Data(json.utf8), into: context) { _ in
                saveCount += 1
                throw ForcedSaveError()
            }
            Issue.record("保存失敗がスローされませんでした")
        } catch is ForcedSaveError {
            // 測定記録だけ先に保存されないよう、保存は1回にまとまっている
            #expect(saveCount == 1)
            #expect(try context.fetch(FetchDescriptor<BodyRecord>()).isEmpty)
            #expect(try context.fetch(FetchDescriptor<SymptomRecord>()).isEmpty)
        }
    }

    @Test("症状メモの保存だけが失敗しても、測定記録も既存の値へ戻る")
    @MainActor
    func symptomOnlySaveFailureRollsBackRecords() throws {
        let container = try makeSymptomInMemoryContainer()
        let context = ModelContext(container)
        let existing = try seedRecord(context, bpHi: 120)
        let date = RecordsJSONIO.normalizedSecond(existing.dateTime)
        let iso = ISO8601DateFormatter()
        let json = """
        {
          "schemaVersion": 2,
          "records": [
            { "dateTime": "\(iso.string(from: date))", "bpSystolic": 150 },
            { "dateTime": "\(iso.string(from: date.addingTimeInterval(-3_600)))", "bpSystolic": 130 }
          ],
          "symptoms": [
            { "startAt": "2026-05-01T09:00:00+09:00", "symptomId": "headache" }
          ]
        }
        """
        do {
            // 症状メモを含む保存だけを失敗させる。測定記録だけなら実際に保存する
            _ = try RecordsJSONIO.importJSON(Data(json.utf8), into: context) { ctx in
                if ctx.insertedModelsArray.contains(where: { $0 is SymptomRecord }) {
                    throw ForcedSaveError()
                }
                try ctx.save()
            }
            Issue.record("保存失敗がスローされませんでした")
        } catch is ForcedSaveError {
            let records = try context.fetch(FetchDescriptor<BodyRecord>())
            #expect(records.count == 1)
            #expect(records.first?.nBpHi_mmHg == 120)
            #expect(try context.fetch(FetchDescriptor<SymptomRecord>()).isEmpty)
        }
    }

    @Test("症状の環境に極端な小数を含む JSON でもクラッシュせず範囲へ収める")
    @MainActor
    func extremeWeatherValuesAreClamped() throws {
        let json = """
        {
          "schemaVersion": 2,
          "records": [],
          "symptoms": [
            { "startAt": "2026-05-01T09:00:00+09:00", "symptomId": "headache",
              "weather": { "source": "jma", "temp": 1e308, "pressure": -1e308,
                           "pressureDelta24h": 1e308, "devicePressure": 1e308,
                           "pressureStationId": "x", "pressureStationDistanceKm": 1e308,
                           "indoorTemp": -1e308, "humidity": \(Int.max) } }
          ]
        }
        """
        let context = ModelContext(try makeSymptomInMemoryContainer())
        try RecordsJSONIO.importJSON(Data(json.utf8), into: context)

        let restored = try #require(try context.fetch(FetchDescriptor<SymptomRecord>()).first)
        #expect(restored.nTemp_10c == SymptomLimits.tempRange_10c.max)
        #expect(restored.nPressure_10hpa == SymptomLimits.pressureRange_10hpa.min)
        #expect(restored.nPressureDelta24h_10hpa == SymptomLimits.pressureDeltaRange_10hpa.max)
        #expect(restored.nDevicePressure_10hpa == SymptomLimits.pressureRange_10hpa.max)
        #expect(restored.nPressureStationDistance_10km == SymptomLimits.pressureStationDistanceRange_10km.max)
        #expect(restored.nIndoorTemp_10c == SymptomLimits.tempRange_10c.min)
        #expect(restored.nHumidity_p == SymptomLimits.humidityRange_p.max)
    }

    @Test("測定記録の環境も症状と同じ範囲・文字列長へ収めて取り込む")
    @MainActor
    func importedBodyEnvironmentIsNormalized() throws {
        let longText = String(repeating: "あ", count: 500)
        let environment: [String: Any] = [
            "temp_10c": Int.max,
            "humidity_p": -5,
            "pressure_10hpa": 0,                // 未取得は下限へ引き上げない
            "pressureDelta24h_10hpa": Int.min,
            "devicePressure_10hpa": Int.max,
            "pressureStationDistance_10km": Int.max,
            "indoorTemp_10c": Int.min,
            "indoorHumidity_p": Int.max,
            "place": longText,
            "weatherSymbol": longText,
            "stationID": longText,
            "pressureStationID": longText,
            "sourceURL": longText,
        ]
        // EnvironmentSnapshot は合成 Codable なので、残りのキーは既定値の書き出しから補う
        var object = try #require(
            try JSONSerialization.jsonObject(with: JSONEncoder().encode(EnvironmentSnapshot())) as? [String: Any]
        )
        object.merge(environment) { _, new in new }
        let json: [String: Any] = [
            "schemaVersion": 2,
            "records": [[
                "dateTime": "2026-05-01T09:00:00+09:00",
                "bpSystolic": 120,
                "environment": object,
            ] as [String: Any]],
        ]
        let context = ModelContext(try makeSymptomInMemoryContainer())
        try RecordsJSONIO.importJSON(try JSONSerialization.data(withJSONObject: json), into: context)

        let restored = try #require(try context.fetch(FetchDescriptor<BodyRecord>()).first).environmentSnapshot
        #expect(restored.temp_10c == SymptomLimits.tempRange_10c.max)
        #expect(restored.humidity_p == SymptomLimits.humidityRange_p.min)
        #expect(restored.pressure_10hpa == 0)
        #expect(restored.pressureDelta24h_10hpa == SymptomLimits.pressureDeltaRange_10hpa.min)
        #expect(restored.devicePressure_10hpa == SymptomLimits.pressureRange_10hpa.max)
        #expect(restored.pressureStationDistance_10km == SymptomLimits.pressureStationDistanceRange_10km.max)
        #expect(restored.indoorTemp_10c == SymptomLimits.tempRange_10c.min)
        #expect(restored.indoorHumidity_p == SymptomLimits.humidityRange_p.max)
        #expect(restored.place.count == SymptomLimits.weatherPlaceMaxLength)
        #expect(restored.weatherSymbol.count == SymptomLimits.weatherSymbolMaxLength)
        #expect(restored.stationID.count == SymptomLimits.stationIDMaxLength)
        #expect(restored.pressureStationID.count == SymptomLimits.stationIDMaxLength)
        #expect(restored.sourceURL.count == SymptomLimits.weatherSourceURLMaxLength)
    }

    @Test("極端な観測所距離を持つ環境でも、環境シートの保存でクラッシュしない")
    @MainActor
    func extremeStationDistanceDoesNotCrashEnvironmentSheet() {
        var snapshot = EnvironmentSnapshot()
        snapshot.source = .jma
        snapshot.pressure_10hpa = 10130
        snapshot.pressureStationID = "x"
        snapshot.pressureStationDistance_10km = Int.max
        let vm = EnvironmentEditViewModel(snapshot: snapshot, recordDate: Date())
        #expect(vm.snapshot().pressureStationDistance_10km == SymptomLimits.pressureStationDistanceRange_10km.max)
    }

    @Test("Int.max の観測所距離を取り込んでから環境シートで保存してもクラッシュしない")
    @MainActor
    func importedExtremeStationDistanceSurvivesEnvironmentSheet() throws {
        var object = try #require(
            try JSONSerialization.jsonObject(with: JSONEncoder().encode(EnvironmentSnapshot())) as? [String: Any]
        )
        object["source"] = SymptomWeatherSource.jma.rawValue
        object["pressure_10hpa"] = 10130
        object["pressureStationID"] = "x"
        object["pressureStationDistance_10km"] = Int.max
        let json: [String: Any] = [
            "schemaVersion": 2,
            "records": [[
                "dateTime": "2026-05-01T09:00:00+09:00",
                "bpSystolic": 120,
                "environment": object,
            ] as [String: Any]],
        ]
        let context = ModelContext(try makeSymptomInMemoryContainer())
        try RecordsJSONIO.importJSON(try JSONSerialization.data(withJSONObject: json), into: context)

        let record = try #require(try context.fetch(FetchDescriptor<BodyRecord>()).first)
        // 取り込み時点で範囲へ収まっている
        #expect(record.environmentSnapshot.pressureStationDistance_10km
            == SymptomLimits.pressureStationDistanceRange_10km.max)

        // 環境シートで開いて保存し、記録へ書き戻す
        let vm = EnvironmentEditViewModel(snapshot: record.environmentSnapshot, recordDate: record.dateTime)
        record.environmentSnapshot = vm.snapshot()
        #expect(record.environmentSnapshot.pressureStationDistance_10km
            == SymptomLimits.pressureStationDistanceRange_10km.max)
    }

    @Test("ユーザー追加タグを残したまま、別々のバックアップを続けて統合できる")
    @MainActor
    func mergeSeveralBackupsKeepsUserDefinedTags() throws {
        let localID = SymptomTag.newUserDefinedID()
        var local = SymptomTagList(tags: TriggerCatalog.defaultTagIDs.map { SymptomTag(id: $0) })
        local.add(id: localID, customName: "端末だけ")

        // 実際の書き出し→読み込みを通したタグリストを統合する
        func importedTags(userID: String, name: String) throws -> SymptomTagList {
            var tags = SymptomTagList(tags: [SymptomTag(id: "stress")])
            tags.add(id: userID, customName: name)
            let record = SymptomRecord(startAt: Date(timeIntervalSince1970: 1_780_000_000), symptomID: "headache")
            record.triggerIDs = [userID]
            let data = try RecordsJSONIO.export(records: [], symptoms: [record], triggerTags: tags)
            let result = try RecordsJSONIO.importJSON(data, into: ModelContext(try makeSymptomInMemoryContainer()))
            return try #require(result.triggerTags)
        }
        let firstID = SymptomTag.newUserDefinedID()
        let secondID = SymptomTag.newUserDefinedID()
        local.merge(imported: try importedTags(userID: firstID, name: "1つ目"))
        local.merge(imported: try importedTags(userID: secondID, name: "2つ目"))

        #expect(local.tag(for: localID)?.triggerDisplayName == "端末だけ")
        #expect(local.tag(for: firstID)?.triggerDisplayName == "1つ目")
        #expect(local.tag(for: secondID)?.triggerDisplayName == "2つ目")
        // 両方のバックアップにある辞書タグは重複しない
        #expect(local.tags.filter { $0.id == "stress" }.count == 1)
    }

    @Test("思い当たらないを含む取り込みは単独選択へ整える")
    @MainActor
    func importNormalizesExclusiveTrigger() throws {
        let json = """
        {
          "schemaVersion": 2,
          "records": [],
          "symptoms": [
            { "startAt": "2026-05-01T09:00:00+09:00", "symptomId": "headache",
              "triggerIds": ["stress", "nothingComesToMind"] }
          ]
        }
        """
        let container = try makeSymptomInMemoryContainer()
        let context = ModelContext(container)
        try RecordsJSONIO.importJSON(Data(json.utf8), into: context)

        let restored = try #require(try context.fetch(FetchDescriptor<SymptomRecord>()).first)
        #expect(restored.triggerIDs == [TriggerCatalog.nothingComesToMindID])
    }

    @Test("記録画面の直前の状況はトグルで付け外しでき、上限を超えて増えない")
    @MainActor
    func toggleTrigger() {
        let vm = SymptomEditViewModel(mode: .addNew)
        vm.toggleTrigger("stress")
        vm.toggleTrigger("cold")
        #expect(vm.triggerIDs == ["stress", "cold"])

        vm.toggleTrigger("stress")
        #expect(vm.triggerIDs == ["cold"])
        #expect(vm.isModified)

        vm.toggleTrigger(TriggerCatalog.nothingComesToMindID)
        #expect(vm.triggerIDs == [TriggerCatalog.nothingComesToMindID])

        vm.toggleTrigger("stress")
        #expect(vm.triggerIDs == ["stress"])

        vm.toggleTrigger(TriggerCatalog.nothingComesToMindID)
        vm.toggleTrigger(TriggerCatalog.nothingComesToMindID)
        #expect(vm.triggerIDs.isEmpty)

        let cappedVM = SymptomEditViewModel(mode: .addNew)
        for index in 0..<(SymptomLimits.maxTriggersPerRecord + 3) {
            cappedVM.toggleTrigger("u:\(index)")
        }
        #expect(cappedVM.triggerIDs.count == SymptomLimits.maxTriggersPerRecord)
    }

    @Test("直前の状況の辞書はID重複が無く、既定タグは辞書と一致する")
    func catalogConsistency() {
        let ids = TriggerCatalog.all.map(\.id)
        #expect(Set(ids).count == ids.count)
        #expect(TriggerCatalog.defaultTagIDs == ids)
        #expect(ids.first == TriggerCatalog.nothingComesToMindID)
        #expect(TriggerCatalog.entry(for: "lackOfSleep") != nil)
        #expect(TriggerCatalog.entry(for: TriggerCatalog.nothingComesToMindID) != nil)
        #expect(TriggerCatalog.entry(for: "unknown-id") == nil)

        let fixedTag = SymptomTag(
            id: TriggerCatalog.nothingComesToMindID,
            customName: "変更後の名前"
        )
        #expect(fixedTag.triggerDisplayName != "変更後の名前")
    }

    @Test("辞書と同じ名前で作った自作タグは辞書の状況へ寄せられる")
    func mergeDuplicateTriggerIntoCatalog() {
        let userID = SymptomTag.newUserDefinedID()
        var list = SymptomTagList(tags: [SymptomTag(id: "stress")])
        list.add(id: userID, customName: "stress-dup")
        let replacements = list.mergeDuplicatesIntoCatalog { name in
            name == "stress-dup" ? "stress" : nil
        }
        #expect(replacements == [userID: "stress"])
        #expect(!list.contains(userID))
        #expect(list.contains("stress"))
    }

    @Test("取り込んだタグリストは既存と ID 単位で統合し、バックアップに無いタグも残す")
    func mergeImportedTagListKeepsLocalTags() {
        let localID = SymptomTag.newUserDefinedID()
        var local = SymptomTagList(tags: [SymptomTag(id: "stress")])
        local.add(id: localID, customName: "local")
        local.markUsed(id: "stress", at: Date(timeIntervalSince1970: 2_000))

        let importedID = SymptomTag.newUserDefinedID()
        var importedStress = SymptomTag(id: "stress", customName: "renamed")
        importedStress.lastUsedAt = Date(timeIntervalSince1970: 1_000)
        let imported = SymptomTagList(tags: [importedStress, SymptomTag(id: importedID, customName: "backup")])

        local.merge(imported: imported)
        #expect(local.tags.count == 3)
        #expect(local.tag(for: localID)?.customName == "local")
        #expect(local.tag(for: importedID)?.customName == "backup")
        #expect(local.tag(for: "stress")?.customName == "renamed")
        // 新しい方の最終使用日時が残る
        #expect(local.tag(for: "stress")?.lastUsedAt == Date(timeIntervalSince1970: 2_000))
    }

    @Test("取り込んだタグは名前・色・使用回数を正規化し、使えない ID と重複を除く")
    func mergeNormalizesImportedTags() {
        var badColor = SymptomTag(id: "stress", customName: String(repeating: "長", count: 100))
        badColor.colorKey = "notAColor"
        badColor.useCount = -5
        var goodColor = SymptomTag(id: "cold")
        goodColor.colorKey = "blue"
        let duplicate = SymptomTag(id: "stress", customName: "重複")
        let imported = SymptomTagList(tags: [
            badColor,
            goodColor,
            duplicate,
            SymptomTag(id: ""),
            SymptomTag(id: "   "),
            SymptomTag(id: String(repeating: "x", count: SymptomLimits.tagIDMaxLength + 1)),
        ])

        var list = SymptomTagList()
        list.merge(imported: imported)
        #expect(list.tags.map(\.id) == ["stress", "cold"])
        let stress = list.tag(for: "stress")
        // 同じ ID の重複は1件にまとまり、名前は後のもので上書きされる
        #expect(stress?.customName == "重複")
        #expect(stress?.colorKey == "")
        #expect(stress?.useCount == 0)
        #expect(list.tag(for: "cold")?.colorKey == "blue")

        var single = SymptomTagList()
        single.merge(imported: SymptomTagList(tags: [badColor]))
        #expect(single.tag(for: "stress")?.customName.count == SymptomLimits.tagNameMaxLength)
    }

    @Test("統合の仕様：名前は空でない側、非表示は両方で非表示のときだけ、使用回数は大きい方")
    func mergePrefersDeviceStateForEmptyNameAndVisibility() {
        // 端末側：名前を変えて表示中、よく使っている
        var deviceTag = SymptomTag(id: "stress", customName: "端末の名前")
        deviceTag.useCount = 10
        // 端末側：非表示にしたタグ
        var deviceHidden = SymptomTag(id: "cold", customName: "")
        deviceHidden.isHidden = true
        var device = SymptomTagList(tags: [deviceTag, deviceHidden])

        // バックアップ側：名前は既定（空）で非表示、使用回数は少ない
        var backupTag = SymptomTag(id: "stress", customName: "")
        backupTag.isHidden = true
        backupTag.useCount = 3
        // バックアップ側：名前を付けて表示中
        let backupVisible = SymptomTag(id: "cold", customName: "バックアップの名前")
        device.merge(imported: SymptomTagList(tags: [backupTag, backupVisible]))

        let stress = device.tag(for: "stress")
        // バックアップの名前が空なら端末の名前を残す
        #expect(stress?.customName == "端末の名前")
        // どちらかで表示中なら表示
        #expect(stress?.isHidden == false)
        // 使用回数は置き換えずに大きい方
        #expect(stress?.useCount == 10)

        let cold = device.tag(for: "cold")
        // バックアップに名前があればバックアップを優先
        #expect(cold?.customName == "バックアップの名前")
        // 端末で非表示でも、バックアップで表示中なら表示に戻る
        #expect(cold?.isHidden == false)

        // 両方で非表示のときだけ非表示のまま
        var hiddenBoth = SymptomTag(id: "lackOfSleep")
        hiddenBoth.isHidden = true
        var list = SymptomTagList(tags: [hiddenBoth])
        list.merge(imported: SymptomTagList(tags: [hiddenBoth]))
        #expect(list.tag(for: "lackOfSleep")?.isHidden == true)
    }

    @Test("Int.max の使用回数を取り込んでも、使用時にオーバーフローせず上限で止まる")
    @MainActor
    func importedHugeUseCountDoesNotOverflow() throws {
        let json = """
        {
          "schemaVersion": 2,
          "records": [],
          "triggerTags": { "tags": [ { "id": "stress", "useCount": \(Int.max) } ] }
        }
        """
        let result = try RecordsJSONIO.importJSON(
            Data(json.utf8), into: ModelContext(try makeSymptomInMemoryContainer())
        )
        var list = SymptomTagList()
        list.merge(imported: try #require(result.triggerTags))
        #expect(list.tag(for: "stress")?.useCount == SymptomLimits.tagUseCountMax)

        // 上限に達したタグを使っても増えず、クラッシュしない
        list.markUsed(id: "stress")
        #expect(list.tag(for: "stress")?.useCount == SymptomLimits.tagUseCountMax)

        // 修正前に保存された極端な値でも、使用時の加算で上限へ収まる
        var stored = SymptomTag(id: "cold")
        stored.useCount = Int.max
        var storedList = SymptomTagList(tags: [stored])
        storedList.markUsed(id: "cold")
        #expect(storedList.tag(for: "cold")?.useCount == SymptomLimits.tagUseCountMax)

        // 辞書へ寄せるときの使用回数の引き継ぎもオーバーフローしない
        var duplicate = SymptomTag(id: SymptomTag.newUserDefinedID(), customName: "stress-dup")
        duplicate.useCount = Int.max
        var mergeList = SymptomTagList(tags: [stored, duplicate])
        mergeList.mergeDuplicatesIntoCatalog { $0 == "stress-dup" ? "cold" : nil }
        #expect(mergeList.tag(for: "cold")?.useCount == SymptomLimits.tagUseCountMax)
    }

    @Test("上限調整では記録から参照中のタグを優先して残す")
    func trimToLimitPreservesUsedTags() {
        var list = SymptomTagList(tags: (0..<(SymptomLimits.maxTagsPerList + 1)).map { index in
            var tag = SymptomTag(id: "u:\(index)", customName: "tag\(index)")
            tag.lastUsedAt = Date(timeIntervalSince1970: TimeInterval(10_000 - index))
            return tag
        })
        // 最も古いタグだけが記録から参照されている
        let usedID = "u:\(SymptomLimits.maxTagsPerList)"
        list.trimToLimit(preserving: [usedID])
        #expect(list.tags.count == SymptomLimits.maxTagsPerList)
        #expect(list.contains(usedID))
        #expect(!list.contains("u:\(SymptomLimits.maxTagsPerList - 1)"))
    }

    @Test("参照中のタグだけで上限を超えても、参照中のタグはすべて残す")
    func trimToLimitKeepsAllUsedTagsBeyondLimit() {
        let total = SymptomLimits.maxTagsPerList + 5
        var list = SymptomTagList(tags: (0..<total).map { SymptomTag(id: "u:\($0)", customName: "tag\($0)") })
        let usedIDs = Set((0..<(SymptomLimits.maxTagsPerList + 2)).map { "u:\($0)" })
        list.trimToLimit(preserving: usedIDs)
        #expect(list.tags.count == usedIDs.count)
        #expect(Set(list.tags.map(\.id)) == usedIDs)
    }

    @Test("分析の配置に発症と直前の状況の図表が補われる")
    func analysisLayoutIncludesTriggers() {
        let layout = AnalysisLayout.migrated(
            graphOrder: [], hiddenGraphs: [], statOrder: [], hiddenStats: [], statDays: 90
        )
        #expect(layout.page3.contains(.symptomTriggers))
        #expect(AnalysisPanelID.symptomTriggers.titleKey == "analysis.trigger")
    }
}

// MARK: - 設定のバックアップ

@Suite("Settings Backup Tests")
struct SettingsBackupTests {

    @Test("設定はバックアップの書き出しと取り込みで往復する")
    @MainActor
    func settingsRoundTrip() throws {
        var backup = AppSettingsBackup()
        backup.fontScale = AppFontScale.large.rawValue
        backup.launchAction = LaunchAction.records.rawValue
        backup.useDialRecordEntry = true
        backup.lastSwitchedToDial = false
        backup.dateOptHourMap = Array(repeating: DateOpt.cat02.rawValue, count: 24)
        backup.graphHeightOverrides = ["0": 40]
        backup.graphBMITall = 172
        var layout = AnalysisLayout.migrated(
            graphOrder: [], hiddenGraphs: [], statOrder: [], hiddenStats: [], statDays: 90
        )
        layout.setPageName("血圧", in: .one)
        backup.analysisLayout = layout
        backup.goals = ["bpHi": 125, "weight": 650]

        let data = try RecordsJSONIO.export(records: [], settings: backup)
        let container = try makeSymptomInMemoryContainer()
        let result = try RecordsJSONIO.importJSON(data, into: ModelContext(container))
        #expect(result.settings == backup)
        #expect(result.settings?.analysisLayout?.pageNames?["1"] == "血圧")
    }

    @Test("設定の一部が壊れていても、他の項目と記録は取り込める")
    @MainActor
    func brokenSettingsFieldIsSkipped() throws {
        let json = """
        {
          "schemaVersion": 2,
          "records": [],
          "settings": { "userLevel": 0, "fontScale": "壊れた値", "graphBMITall": 168, "analysisLayout": { "page1": ["unknown.panel"] } }
        }
        """
        let container = try makeSymptomInMemoryContainer()
        let result = try RecordsJSONIO.importJSON(Data(json.utf8), into: ModelContext(container))
        // 旧版のレベル指定があっても、壊れた文字サイズだけを除外する
        #expect(result.settings?.fontScale == nil)
        #expect(result.settings?.graphBMITall == 168)
        #expect(result.settings?.analysisLayout == nil)
    }

    @Test("設定が入っていない旧バックアップでは設定は nil")
    @MainActor
    func legacyBackupHasNoSettings() throws {
        let json = #"{ "schemaVersion": 2, "records": [] }"#
        let container = try makeSymptomInMemoryContainer()
        let result = try RecordsJSONIO.importJSON(Data(json.utf8), into: ModelContext(container))
        #expect(result.settings == nil)
    }
}

// MARK: - 区分の既定（2.9.0 見直し）

@Suite("DateOpt Defaults Tests")
struct DateOptDefaultsTests {

    @Test("新規インストールの既定は 起床時・安静時・就寝前・不調時・運動前 で、6〜8 は未使用")
    func newDefaults() {
        #expect(DateOpt.cat01.defaultNameJa == "起床時")
        #expect(DateOpt.cat02.defaultNameJa == "安静時")
        #expect(DateOpt.cat03.defaultNameJa == "就寝前")
        #expect(DateOpt.cat04.defaultNameJa == "不調時")
        #expect(DateOpt.cat05.defaultNameJa == "運動前")
        for opt in [DateOpt.cat06, .cat07, .cat08] {
            #expect(opt.defaultNameJa.isEmpty)
            #expect(opt.defaultNameEn.isEmpty)
        }
    }

    @Test("既存の利用者を固定する旧既定は 就寝時・運動後 を含む")
    func legacyDefaults() {
        #expect(DateOpt.cat04.legacyDefaultAppearance.nameJa == "就寝時")
        #expect(DateOpt.cat04.legacyDefaultAppearance.nameEn == "Bedtime")
        #expect(DateOpt.cat06.legacyDefaultAppearance.nameJa == "運動後")
        #expect(DateOpt.cat06.legacyDefaultAppearance.nameEn == "PostEx")
        // 見直していない区分は新旧で同じ
        #expect(DateOpt.cat01.legacyDefaultAppearance == DateOpt.cat01.defaultAppearance)
    }

    @Test("出荷時の時刻の割り当ては24時間ぶんで、起床時・安静時・就寝前だけを指す")
    @MainActor
    func factoryHourMap() {
        let map = AppSettings.factoryDefaultHourMap
        #expect(map.count == 24)
        #expect(Set(map).isSubset(of: [DateOpt.cat01.rawValue, DateOpt.cat02.rawValue, DateOpt.cat03.rawValue]))
        #expect(AppSettings.legacyFactoryDefaultHourMap.count == 24)
    }
}

// MARK: - 分析の期間の同期

@Suite("Analysis Period Sync Tests")
struct AnalysisPeriodSyncTests {

    private func makeLayout() -> AnalysisLayout {
        AnalysisLayout.migrated(graphOrder: [], hiddenGraphs: [], statOrder: [], hiddenStats: [], statDays: 90)
    }

    @Test("既定（未保存）は同期 ON で、1ページの変更が全ページに及ぶ")
    func syncedByDefault() {
        var layout = makeLayout()
        #expect(layout.periodSync == nil)
        #expect(layout.isPeriodSynced)
        layout.setPeriod(.year, in: .two)
        for page in AnalysisPage.allCases {
            #expect(layout.period(in: page) == .year)
        }
    }

    @Test("同期 OFF ならページごとに期間を持つ")
    func independentWhenOff() {
        var layout = makeLayout()
        layout.setPeriodSync(false, keeping: .one)
        layout.setPeriod(.week, in: .one)
        layout.setPeriod(.year, in: .three)
        #expect(layout.period(in: .one) == .week)
        #expect(layout.period(in: .three) == .year)
    }

    @Test("同期を ON に戻すと、表示中のページの期間に全ページがそろう")
    func turningOnKeepsCurrentPage() {
        var layout = makeLayout()
        layout.setPeriodSync(false, keeping: .one)
        layout.setPeriod(.week, in: .one)
        layout.setPeriod(.sixMonths, in: .two)
        layout.setPeriodSync(true, keeping: .two)
        for page in AnalysisPage.allCases {
            #expect(layout.period(in: page) == .sixMonths)
        }
    }
}

// MARK: - 取り込んだ設定値の正規化

@Suite("Settings Backup Normalization Tests")
@MainActor
struct SettingsBackupNormalizationTests {

    @Test("表示順は知らない値と重複を除き、足りない項目を末尾に補う")
    func normalizedOrder() {
        let result = AppSettings.normalizedOrder([3, 99, 1, 3, 1], allowed: [0, 1, 2, 3])
        #expect(result == [3, 1, 0, 2])
    }

    @Test("非表示の集合は知らない値と重複を除くだけで補わない")
    func normalizedSubset() {
        #expect(AppSettings.normalizedSubset([2, 2, 99, 0], allowed: [0, 1, 2]) == [2, 0])
    }

    @Test("目標値は 0 か記録できる範囲の値だけ受け付ける")
    func goalRange() {
        #expect(AppSettings.isAcceptableGoal(0, spec: MeasureRange.bpHi))
        #expect(AppSettings.isAcceptableGoal(125, spec: MeasureRange.bpHi))
        #expect(!AppSettings.isAcceptableGoal(999_999, spec: MeasureRange.bpHi))
        #expect(!AppSettings.isAcceptableGoal(-1, spec: MeasureRange.bpHi))
        #expect(!AppSettings.isAcceptableGoal(10, spec: MeasureRange.bpHi))   // 下限 30 未満
        #expect(AppSettings.isAcceptableGoal(365, spec: MeasureRange.temp))
        #expect(!AppSettings.isAcceptableGoal(600, spec: MeasureRange.temp))
    }

    @Test("図表の追加高さは対象の種別だけ残し、非有限値を捨て、範囲へ収める")
    func normalizedHeights() {
        let range = AppSettings.panelExtraHeightRange
        let result = AppSettings.normalizedHeights(
            ["0": -500, "1": 9_999, "2": .nan, "3": .infinity, "4": 80, "x": 10, "99": 10],
            allowed: [0, 1, 2, 3, 4]
        )
        #expect(result == [0: range.lowerBound, 1: range.upperBound, 4: 80])
    }
}

@Suite("Record Field Visibility Tests")
@MainActor
struct RecordFieldVisibilityTests {

    @Test("記録画面の項目がすべて非表示なら、表示順の先頭を表示に戻す")
    func keepsFirstFieldVisible() {
        let fields = GraphKind.allCases.filter(\.isRecordField).map(\.rawValue)
        let order = fields.reversed().map { $0 }
        let result = AppSettings.keepingOneRecordFieldVisible(fields, order: order)
        #expect(!result.contains(order[0]))
        #expect(result.count == fields.count - 1)
    }

    @Test("1つでも表示があれば非表示の一覧はそのまま")
    func leavesPartialHiddenAsIs() {
        let fields = GraphKind.allCases.filter(\.isRecordField).map(\.rawValue)
        let hidden = Array(fields.dropFirst())
        #expect(AppSettings.keepingOneRecordFieldVisible(hidden, order: fields) == hidden)
    }
}

@Suite("Analysis Page Name Normalization Tests")
struct AnalysisPageNameNormalizationTests {

    @Test("取り込んだページ名は有効なページだけ残し、6文字に制限する")
    func normalizesImportedPageNames() {
        var layout = AnalysisLayout.migrated(
            graphOrder: [], hiddenGraphs: [], statOrder: [], hiddenStats: [], statDays: 90
        )
        layout.pageNames = ["1": "とても長いページの名前", "2": "", "9": "存在しない"]
        layout.normalize()
        #expect(layout.pageNames == ["1": "とても長いペ", "2": ""])
    }
}

@Suite("Launch Action Tests")
struct LaunchActionTests {

    @Test("起動時に開くの選択肢から外した値は「何もしない」に戻す")
    func fallsBackToNone() {
        for action in LaunchAction.selectableCases {
            #expect(action.selectableOrNone == action)
        }
        for action in [LaunchAction.newSingle, .graph, .statistics, .analysis3] {
            #expect(action.selectableOrNone == .none)
        }
    }
}

// MARK: - 睡眠テスト

@Suite("Sleep Session Tests")
struct SleepSessionTests {

    /// 固定の記録日時を基準に、そこから何分前かで日時を作る
    private let recordDate = Date(timeIntervalSinceReferenceDate: 813_000_000)
    private func ago(_ minutes: Int) -> Date { recordDate.addingTimeInterval(-TimeInterval(minutes) * 60) }

    @Test("夜中の短い中断はまとめ、中断分は睡眠時間に含めない")
    func mergesShortGaps() {
        let intervals = [
            SleepInterval(start: ago(480), end: ago(300), isAsleep: true),   // 3時間
            SleepInterval(start: ago(280), end: ago(40), isAsleep: true),    // 20分の中断後に4時間
        ]
        let entry = SleepSessionLogic.mainSleep(from: intervals, recordDate: recordDate)
        #expect(entry?.start == ago(480))
        #expect(entry?.minutes == 420)
    }

    @Test("複数の記録元が重なっても二重に数えない")
    func unionOfOverlappingSources() {
        let intervals = [
            SleepInterval(start: ago(480), end: ago(60), isAsleep: true),
            SleepInterval(start: ago(470), end: ago(70), isAsleep: true),
        ]
        let entry = SleepSessionLogic.mainSleep(from: intervals, recordDate: recordDate)
        #expect(entry?.minutes == 420)
    }

    @Test("起床後の昼寝より長い本睡眠を採る")
    func picksLongestSession() {
        let intervals = [
            SleepInterval(start: ago(540), end: ago(120), isAsleep: true),  // 7時間
            SleepInterval(start: ago(50), end: ago(20), isAsleep: true),    // 30分
        ]
        let entry = SleepSessionLogic.mainSleep(from: intervals, recordDate: recordDate)
        #expect(entry?.start == ago(540))
        #expect(entry?.minutes == 420)
    }

    @Test("睡眠が無ければベッドにいた時間で代用し、睡眠があればベッドは使わない")
    func inBedFallback() {
        let inBedOnly = [SleepInterval(start: ago(500), end: ago(20), isAsleep: false)]
        #expect(SleepSessionLogic.mainSleep(from: inBedOnly, recordDate: recordDate)?.minutes == 480)

        let mixed = inBedOnly + [SleepInterval(start: ago(450), end: ago(60), isAsleep: true)]
        #expect(SleepSessionLogic.mainSleep(from: mixed, recordDate: recordDate)?.minutes == 390)
    }

    @Test("記録日時より後と18時間より前は切り捨てる")
    func clipsToWindow() {
        let intervals = [
            SleepInterval(start: ago(20 * 60), end: ago(17 * 60), isAsleep: true),  // 18時間前で切る → 1時間
            SleepInterval(start: ago(30), end: recordDate.addingTimeInterval(3600), isAsleep: true), // 記録後は切る → 30分
        ]
        let entry = SleepSessionLogic.mainSleep(from: intervals, recordDate: recordDate)
        #expect(entry?.start == ago(18 * 60))
        #expect(entry?.minutes == 60)
        #expect(SleepSessionLogic.mainSleep(from: [], recordDate: recordDate) == nil)
    }

    @Test("範囲外の値だけを外し、ヘルスケアの値は30分刻みにしない")
    func normalizesEntry() {
        let late = SleepEntry(start: recordDate.addingTimeInterval(60), minutes: 99_999)
            .normalized(recordDate: recordDate)
        #expect(late.start == nil)
        #expect(late.minutes == 24 * 60)

        // 取得値（刻み外）はそのまま残す
        let exact = SleepEntry(start: ago(437), minutes: 412).normalized(recordDate: recordDate)
        #expect(exact.start == ago(437))
        #expect(exact.minutes == 412)
        #expect(SleepEntry(minutes: SleepEntry.sleeplessMinutes).normalized(recordDate: recordDate).minutes
                == SleepEntry.sleeplessMinutes)

        #expect(SleepEntry.snappedMinutes(432) == 420)
        #expect(SleepEntry.snappedMinutes(10) == SleepEntry.sleeplessMinutes)
        #expect(SleepEntry.snappedMinutes(600) == 600)
        #expect(SleepEntry.snappedMinutes(0) == 0)
        #expect(SleepEntry.snappedMinutes(SleepEntry.sleeplessMinutes) == SleepEntry.sleeplessMinutes)
    }

    @Test("入眠時刻の選択肢は18時間前〜記録日時の30分刻みで、サンプル用の寄せは最も近い刻みにする")
    func startOptionsAndSnap() {
        let options = SleepEntry.startOptions(recordDate: recordDate)
        #expect(options.allSatisfy { $0 <= recordDate })
        #expect(recordDate.addingTimeInterval(-18 * 3600) <= options[0])
        #expect(zip(options, options.dropFirst()).allSatisfy { $1.timeIntervalSince($0) == 1800 })
        let snapped = SleepEntry(start: options[10].addingTimeInterval(7 * 60))
            .snapped(recordDate: recordDate)
        #expect(snapped.start == options[10])
    }

    @Test("睡眠時間の選択肢は10時間超から不眠まで")
    func durationOptions() {
        let options = SleepEntry.durationOptions
        #expect(options.first == SleepEntry.overMaxMinutes)
        #expect(options.last == SleepEntry.sleeplessMinutes)
        #expect(options.contains(SleepEntry.durationFocusMinutes))
        #expect(options.count == 22)
    }
}

// MARK: - 測定時刻の通知テスト

@Suite("Measurement Reminder Tests")
struct MeasurementReminderTests {

    /// 全曜日が未定の表（nil = 未定）
    private var emptyWeek: [[DateOpt?]] {
        Array(repeating: Array(repeating: nil, count: 24), count: 7)
    }

    @Test("曜日ごとに、その区分が最初に現れる時刻で1回だけ通知する")
    func notifiesAtFirstHourOfDay() {
        var weekly = emptyWeek
        for day in 0..<7 {
            // 起床時は 6〜7時、就寝前は 22時
            weekly[day][6] = .cat01
            weekly[day][7] = .cat01
            weekly[day][22] = .cat03
        }
        // 日曜だけ起床時が遅い（8時）
        weekly[0][6] = nil
        weekly[0][7] = nil
        weekly[0][8] = .cat01
        let slots = MeasurementReminder.firstSlots(table: weekly, targets: [.cat01, .cat03])
        let wake = slots.filter { $0.dateOpt == .cat01 }
        #expect(wake.count == 7)
        #expect(wake.first { $0.weekday == 1 }?.hour == 8)
        #expect(wake.filter { $0.weekday != 1 }.allSatisfy { $0.hour == 6 })
        #expect(slots.filter { $0.dateOpt == .cat03 }.allSatisfy { $0.hour == 22 })
    }

    @Test("推定が未定の曜日は通知しない")
    func skipsUndecidedWeekday() {
        var weekly = emptyWeek
        // 月曜だけ 7時が起床時
        weekly[1][7] = .cat01
        let slots = MeasurementReminder.firstSlots(table: weekly, targets: [.cat01, .cat02])
        #expect(slots == [MeasurementReminder.Slot(dateOpt: .cat01, weekday: 2, hour: 7)])
    }
}

// MARK: - 利用プラン

@Suite("Usage Plan Tests")
@MainActor
struct UsagePlanTests {

    private func makeDefaults() -> UserDefaults {
        let name = "UsagePlanTests.\(UUID().uuidString)"
        return UserDefaults(suiteName: name)!
    }

    private func date(_ day: Int, month: Int = 6, hour: Int = 12) -> Date {
        AppDateCalendar.gregorian.date(from: DateComponents(year: 2026, month: month, day: day, hour: hour))!
    }

    @Test("広告なしは30日前の日の初めから表示し、ほかのプランは制限しない")
    func cutoffByPlan() {
        let now = date(30)
        let cutoff = UsagePlan.free.cutoff(now: now)
        #expect(cutoff == AppDateCalendar.gregorian.startOfDay(for: date(31, month: 5)))
        #expect(UsagePlan.advertising.cutoff(now: now) == nil)
        #expect(UsagePlan.plus.cutoff(now: now) == nil)
        #expect(RecordVisibility.shows(measurementAt: cutoff!, cutoff: cutoff))
        #expect(!RecordVisibility.shows(measurementAt: cutoff!.addingTimeInterval(-1), cutoff: cutoff))
        #expect(RecordVisibility.shows(measurementAt: .distantPast, cutoff: nil))
    }

    @Test("古い症状でも、継続中か期間内に終息していれば表示する")
    func symptomVisibility() {
        let cutoff = date(1)
        let old = date(1, month: 3)
        #expect(RecordVisibility.shows(symptomFrom: old, endAt: nil, isOngoing: true, cutoff: cutoff))
        #expect(RecordVisibility.shows(symptomFrom: old, endAt: date(2), isOngoing: false, cutoff: cutoff))
        #expect(!RecordVisibility.shows(symptomFrom: old, endAt: date(2, month: 3), isOngoing: false, cutoff: cutoff))
        #expect(!RecordVisibility.shows(symptomFrom: old, endAt: nil, isOngoing: false, cutoff: cutoff))
        #expect(RecordVisibility.shows(symptomFrom: date(2), endAt: nil, isOngoing: false, cutoff: cutoff))
    }

    @Test("既存の利用者は広告付き、新しい利用者は広告なしで始め、選んだ後は変えない")
    func initialPlan() {
        let existing = makeDefaults()
        UsagePlanStore(defaults: existing).setInitialPlanIfNeeded(hasRecords: true, isMigrationDone: true)
        #expect(existing.string(forKey: UDefKeys.usagePlanChoice) == UsagePlan.advertising.rawValue)

        let new = makeDefaults()
        let store = UsagePlanStore(defaults: new)
        store.setInitialPlanIfNeeded(hasRecords: false, isMigrationDone: true)
        #expect(store.plan == .free)
        store.setInitialPlanIfNeeded(hasRecords: true, isMigrationDone: true)
        #expect(store.plan == .free)
        #expect(UsagePlanStore(defaults: new).plan == .free)
    }

    @Test("旧データの移行が済むまでは、広告付きとして扱い保存しない")
    func initialPlanWaitsForMigration() {
        let defaults = makeDefaults()
        let store = UsagePlanStore(defaults: defaults)
        store.setInitialPlanIfNeeded(hasRecords: false, isMigrationDone: false)
        #expect(store.plan == .advertising)
        #expect(defaults.object(forKey: UDefKeys.usagePlanChoice) == nil)
    }

    @Test("購入の確認が済むまでは、広告も期間の制限も出さない")
    func checkingState() {
        let defaults = makeDefaults()
        defaults.set(UsagePlan.free.rawValue, forKey: UDefKeys.usagePlanChoice)
        let store = UsagePlanStore(defaults: defaults)
        #expect(store.isChecking)
        #expect(!store.showsAds)
        #expect(store.cutoff == nil)
        #expect(store.allows(.year))
    }

    @Test("気象データの再取得は、広告付きなら広告、広告なしなら1時間待ち、プレミアムは制限なし")
    func weatherGateByPlan() {
        let last = date(1)
        let within = last.addingTimeInterval(1800)
        let after = last.addingTimeInterval(3600)
        typealias VM = EnvironmentEditViewModel
        #expect(VM.weatherGate(plan: .advertising, lastFetchAt: last, now: within) == .needsAd)
        #expect(VM.weatherGate(plan: .free, lastFetchAt: last, now: within) == .waiting(until: after))
        #expect(VM.weatherGate(plan: .plus, lastFetchAt: last, now: within) == .open)
        #expect(VM.weatherGate(plan: .free, lastFetchAt: last, now: after) == .open)
        #expect(VM.weatherGate(plan: .free, lastFetchAt: nil, now: within) == .open)
    }
}

// MARK: - 通院用レポート

@MainActor
@Suite("通院用レポート")
struct VisitReportTests {
    private func date(_ day: Int, hour: Int = 12, minute: Int = 0) -> Date {
        AppDateCalendar.gregorian.date(
            from: DateComponents(year: 2026, month: 6, day: day, hour: hour, minute: minute)
        )!
    }

    private func pressure(_ day: Int, _ hour: Int, _ hi: Int, _ lo: Int, pulse: Int = 0) -> BodyRecord {
        let record = BodyRecord(dateTime: date(day, hour: hour))
        record.nBpHi_mmHg = hi
        record.nBpLo_mmHg = lo
        record.nPulse_bpm = pulse
        return record
    }

    private func symptom(_ id: String, from start: Date, to end: Date?, severity: SymptomSeverity) -> SymptomRecord {
        let record = SymptomRecord()
        record.sSymptomID = id
        record.startAt = start
        record.endAt = end
        record.nSeverity = severity.rawValue
        return record
    }

    private func report(
        _ records: [BodyRecord], _ symptoms: [SymptomRecord] = [], from: Int = 1, to: Int = 10,
        goal: (Int, Int) = (135, 85)
    ) -> VisitReport {
        VisitReport(
            records: records, symptoms: symptoms, from: date(from), to: date(to),
            goalSystolic: goal.0, goalDiastolic: goal.1, now: date(20)
        )
    }

    @Test("時間帯は4時・12時・18時で分かれる")
    func slotBoundaries() {
        #expect(VisitReportSlot(hour: 3) == .evening)
        #expect(VisitReportSlot(hour: 4) == .morning)
        #expect(VisitReportSlot(hour: 11) == .morning)
        #expect(VisitReportSlot(hour: 12) == .daytime)
        #expect(VisitReportSlot(hour: 17) == .daytime)
        #expect(VisitReportSlot(hour: 18) == .evening)
    }

    @Test("血圧を時間帯ごとと全体で集計し、目標は上下とも以下のときだけ達成とする")
    func pressureRows() {
        let result = report([
            pressure(1, 7, 135, 85, pulse: 60),
            pressure(2, 7, 130, 90, pulse: 70),
            pressure(2, 22, 120, 80),
            pressure(11, 7, 200, 120),
        ])
        #expect(result.pressureRows.map(\.slot) == [.morning, .evening, nil])
        let morning = result.pressureRows[0]
        #expect(morning.count == 2)
        #expect(morning.systolic == 133)
        #expect(morning.systolicRange == 130...135)
        #expect(morning.pulse == 65)
        #expect(morning.goalRate == 50)
        #expect(result.pressureRows[1].pulse == nil)
        #expect(result.pressureRows[2].goalRate == 67)
        #expect(report([pressure(1, 7, 135, 85)], goal: (0, 0)).pressureRows[0].goalRate == nil)
    }

    @Test("日付が変わった後の夜の測定は、前の日の点になる")
    func lateNightPoint() {
        let result = report([pressure(3, 1, 120, 80), pressure(2, 23, 130, 90)])
        #expect(result.points.count == 1)
        #expect(result.points[0].index == 1)
        #expect(result.points[0].systolic == 125)
    }

    @Test("長い期間は7日ごとにまとめ、点が横軸からはみ出さない")
    func weeklyPoints() {
        let from = AppDateCalendar.gregorian.date(byAdding: .day, value: -120, to: date(10))!
        let result = VisitReport(
            records: [pressure(10, 7, 120, 80)], symptoms: [], from: from, to: date(10),
            goalSystolic: 0, goalDiastolic: 0, now: date(20)
        )
        #expect(result.daysPerPoint == 7)
        #expect(result.points.allSatisfy { $0.index < result.pointCount })
    }

    @Test("症状は期間に重なるものを数え、「なし」と未指定は除く")
    func symptomRows() {
        let result = report([], [
            symptom("a", from: date(4), to: date(5, hour: 13), severity: .severe),
            symptom("a", from: date(8), to: nil, severity: .mild),
            symptom("b", from: date(6), to: date(6, hour: 14), severity: .moderate),
            symptom("c", from: date(6), to: nil, severity: .notPresent),
            symptom("d", from: date(6), to: nil, severity: .unspecified),
            symptom("e", from: date(15), to: nil, severity: .severe),
        ], from: 5)
        #expect(result.symptoms.map(\.symptomID) == ["a", "b"])
        #expect(result.symptoms[0].count == 2)
        #expect(result.symptoms[0].days == 2)
        #expect(result.symptoms[0].averageDuration == TimeInterval(25 * 3600))
        #expect(result.omittedSymptoms == 0)
    }
}

// MARK: - 期間比較

@MainActor
@Suite("期間比較")
struct PeriodComparisonTests {
    private func date(_ year: Int, _ month: Int, _ day: Int, hour: Int = 0) -> Date {
        AppDateCalendar.gregorian.date(from: DateComponents(year: year, month: month, day: day, hour: hour))!
    }

    private func pressure(_ at: Date, _ hi: Int, _ lo: Int) -> BodyRecord {
        let record = BodyRecord(dateTime: at)
        record.nBpHi_mmHg = hi
        record.nBpLo_mmHg = lo
        return record
    }

    private func symptom(_ id: String, _ start: Date, hours: Double) -> SymptomRecord {
        let record = SymptomRecord()
        record.sSymptomID = id
        record.startAt = start
        record.endAt = start.addingTimeInterval(hours * 3600)
        record.nSeverity = SymptomSeverity.moderate.rawValue
        return record
    }

    @Test("直前の期間は、重ならず同じ長さで隣り合う")
    func previousPeriods() {
        let result = ComparisonBasis.previous.periods(
            days: 7, splitDate: date(2026, 1, 1), now: date(2026, 6, 30, hour: 21)
        )
        #expect(result.after == date(2026, 6, 24)...date(2026, 6, 30))
        #expect(result.before == date(2026, 6, 17)...date(2026, 6, 23))
    }

    @Test("前年の同じ時期は、うるう日をまたいでも同じ長さになる")
    func lastYearPeriods() {
        let result = ComparisonBasis.lastYear.periods(
            days: 30, splitDate: date(2026, 1, 1), now: date(2028, 3, 10, hour: 9)
        )
        #expect(result.after == date(2028, 2, 10)...date(2028, 3, 10))
        #expect(result.before == date(2027, 2, 9)...date(2027, 3, 10))
    }

    @Test("区切りの日は後の期間に入り、日が浅ければ前の期間も縮める")
    func splitPeriods() {
        let now = date(2026, 6, 30, hour: 21)
        let long = ComparisonBasis.split.periods(days: 7, splitDate: date(2026, 6, 10, hour: 15), now: now)
        #expect(long.before == date(2026, 6, 3)...date(2026, 6, 9))
        #expect(long.after == date(2026, 6, 10)...date(2026, 6, 16))
        let short = ComparisonBasis.split.periods(days: 30, splitDate: date(2026, 6, 28), now: now)
        #expect(short.before == date(2026, 6, 25)...date(2026, 6, 27))
        #expect(short.after == date(2026, 6, 28)...date(2026, 6, 30))
    }

    @Test("差は後から前を引き、片方に記録がなければ出さない")
    func differences() {
        let now = date(2026, 6, 30, hour: 21)
        let result = PeriodComparison(
            records: [
                pressure(date(2026, 6, 20, hour: 7), 140, 90),
                pressure(date(2026, 6, 27, hour: 7), 130, 85),
                pressure(date(2026, 6, 28, hour: 20), 120, 81),
            ],
            symptoms: [
                symptom("a", date(2026, 6, 18, hour: 10), hours: 30),
                symptom("b", date(2026, 6, 26, hour: 10), hours: 1),
            ],
            periods: ComparisonBasis.previous.periods(days: 7, splitDate: now, now: now),
            goalSystolic: 135, goalDiastolic: 85, now: now
        )
        #expect(result.pressureRows.map(\.kind) == [
            .pressure(nil), .pressure(.morning), .pressure(.evening), .goalRate,
        ])
        #expect(result.pressureRows[0].difference == [-15, -7])
        #expect(result.pressureRows[2].before == nil)
        #expect(result.pressureRows[2].difference == nil)
        #expect(result.pressureRows[3].difference == [100])
        #expect(result.symptomRows.map(\.kind) == [.symptom("a"), .symptom("b")])
        #expect(result.symptomRows.map(\.difference) == [[-2], [1]])
    }

    @Test("使い始める前の期間は、症状0日ではなく記録なしとして扱う")
    func beforeFirstRecord() {
        let now = date(2026, 6, 30, hour: 21)
        let result = PeriodComparison(
            records: [], symptoms: [symptom("a", date(2026, 6, 26, hour: 10), hours: 1)],
            periods: ComparisonBasis.previous.periods(days: 7, splitDate: now, now: now),
            goalSystolic: 0, goalDiastolic: 0, now: now
        )
        #expect(result.symptomRows.count == 1)
        #expect(result.symptomRows[0].before == nil)
        #expect(result.symptomRows[0].difference == nil)
    }
}

// MARK: - バックアップの保存先

@MainActor
@Suite("バックアップの保存先")
struct BackupFolderTests {
    private func makeFolder() -> URL {
        FileManager.default.temporaryDirectory
            .appending(path: "BackupFolderTests-\(UUID().uuidString)", directoryHint: .isDirectory)
    }

    @Test("同じ秒に保存しても上書きせず、整理前の目印を見分け、JSON だけを並べる")
    func saveAndList() throws {
        let folder = makeFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        #expect(try BackupFolder.files(in: folder).isEmpty)
        let date = AppDateCalendar.gregorian.date(
            from: DateComponents(year: 2026, month: 12, day: 26, hour: 9, minute: 5, second: 7)
        )!
        let first = try BackupFolder.save(Data("1".utf8), date: date, in: folder)
        let second = try BackupFolder.save(Data("2".utf8), date: date, in: folder)
        let archive = try BackupFolder.save(Data("3".utf8), date: date, isArchive: true, in: folder)
        try Data("x".utf8).write(to: folder.appending(path: "memo.txt"))
        #expect(first.lastPathComponent == "Vitalin_20261226_090507.json")
        #expect(first != second)
        #expect(try Data(contentsOf: first) == Data("1".utf8))
        let files = try BackupFolder.files(in: folder)
        #expect(files.count == 3)
        #expect(files.filter(\.isArchive).map(\.name) == [archive.lastPathComponent])
    }

    @Test("新しい5個だけ残し、保存したばかりのファイルは時計が戻っていても消さない")
    func removesOldFiles() throws {
        let folder = makeFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let date = Date(timeIntervalSince1970: 1_800_000_000)
        var saved: [URL] = []
        for index in 0..<7 {
            let url = try BackupFolder.save(Data(), date: date + Double(index), isArchive: index == 0, in: folder)
            try FileManager.default.setAttributes([.modificationDate: date + Double(index)], ofItemAtPath: url.path)
            saved.append(url)
        }
        try Data().write(to: folder.appending(path: "memo.txt"))
        try BackupFolder.removeOldFiles(keeping: saved[6], in: folder)
        #expect(try BackupFolder.files(in: folder).map(\.name) == saved[2...].reversed().map(\.lastPathComponent))
        #expect(FileManager.default.fileExists(atPath: folder.appending(path: "memo.txt").path))

        let latest = try BackupFolder.save(Data(), date: date - 60, in: folder)
        try FileManager.default.setAttributes([.modificationDate: date - 60], ofItemAtPath: latest.path)
        try BackupFolder.removeOldFiles(keeping: latest, in: folder)
        let names = try BackupFolder.files(in: folder).map(\.name)
        #expect(names.count == 5)
        #expect(names.contains(latest.lastPathComponent))
    }

    @Test("保存したファイルに全件入っているときだけ、確かめられたとする")
    func verifiesSavedFile() throws {
        let folder = makeFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let record = BodyRecord(dateTime: Date(timeIntervalSince1970: 1_700_000_000))
        record.nBpHi_mmHg = 120
        let symptom = SymptomRecord()
        symptom.sSymptomID = "headache"
        let data = try RecordsJSONIO.export(records: [record], symptoms: [symptom])
        let url = try BackupFolder.save(data, in: folder)
        #expect(BackupFolder.contains(records: 1, symptoms: 1, at: url))
        #expect(!BackupFolder.contains(records: 2, symptoms: 1, at: url))
        #expect(!BackupFolder.contains(records: 1, symptoms: 0, at: url))
        let broken = try BackupFolder.save(data.dropLast(10), in: folder)
        #expect(!BackupFolder.contains(records: 1, symptoms: 1, at: broken))
        #expect(!BackupFolder.contains(records: 0, symptoms: 0, at: folder.appending(path: "none.json")))
    }

    @Test("別の保存先にも同じ内容を保存し、同じ名前があっても上書きしない")
    func externalFolder() throws {
        let folder = makeFolder()
        let outside = makeFolder()
        defer {
            try? FileManager.default.removeItem(at: folder)
            try? FileManager.default.removeItem(at: outside)
        }
        try FileManager.default.createDirectory(at: outside, withIntermediateDirectories: true)
        let file = try BackupFolder.save(Data("1".utf8), in: folder)
        let selection = try ExternalBackupFolder.select(outside)
        #expect(selection.name == outside.lastPathComponent)
        #expect(ExternalBackupFolder.Selection(stored: selection.stored) == selection)
        #expect(ExternalBackupFolder.Selection(stored: Data("x".utf8)) == nil)

        _ = try ExternalBackupFolder.copy(file, to: selection)
        let copied = outside.appending(path: file.lastPathComponent)
        #expect(try Data(contentsOf: copied) == Data("1".utf8))
        try Data("other".utf8).write(to: copied)
        _ = try ExternalBackupFolder.copy(file, to: selection)
        #expect(try Data(contentsOf: copied) == Data("other".utf8))
        #expect(try BackupFolder.files(in: outside).count == 2)

        // 途中までしか書けなければ失敗とし、書きかけを残さない
        let before = Set(try FileManager.default.contentsOfDirectory(atPath: outside.path))
        #expect((try? ExternalBackupFolder.copy(file, to: selection) { _, url in
            try Data().write(to: url)
        }) == nil)
        #expect(Set(try FileManager.default.contentsOfDirectory(atPath: outside.path)) == before)

        // 保存中に抜かれて残った古い書きかけは、次の保存で片付ける。新しいものは別の端末が使っているかもしれないので残す
        let abandoned = outside.appending(path: "Vitalin_1.json.AAAAAA.partial")
        let active = outside.appending(path: "Vitalin_2.json.BBBBBB.partial")
        try Data().write(to: abandoned)
        try Data().write(to: active)
        try FileManager.default.setAttributes(
            [.modificationDate: Date(timeIntervalSinceNow: -7200)], ofItemAtPath: abandoned.path
        )
        let another = try BackupFolder.save(
            Data("2".utf8), date: Date(timeIntervalSince1970: 1_700_000_000), in: folder
        )
        _ = try ExternalBackupFolder.copy(another, to: selection)
        #expect(!FileManager.default.fileExists(atPath: abandoned.path))
        #expect(FileManager.default.fileExists(atPath: active.path))

        // 一覧には、このアプリのバックアップだけを出す
        try Data().write(to: outside.appending(path: "Packlin_20261226_090507.json"))
        let waiting = "Vitalin_20261225_090507.json"
        try Data().write(to: outside.appending(path: ".\(waiting).icloud"))
        let listed = try ExternalBackupFolder.files(in: selection)
        #expect(listed.count == 4)
        #expect(listed.filter(\.needsDownload).map(\.name) == [waiting])
        #expect(try ExternalBackupFolder.read(file.lastPathComponent, in: selection) == Data("other".utf8))

        // 保存先が無くなっていたら失敗を伝え、アプリ内のファイルには触れない
        try FileManager.default.removeItem(at: outside)
        #expect((try? ExternalBackupFolder.copy(file, to: selection)) == nil)
        #expect((try? ExternalBackupFolder.files(in: selection)) == nil)
        #expect(try Data(contentsOf: file) == Data("1".utf8))
    }
}
