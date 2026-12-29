// RecordEditViewModel.swift
// 記録編集 ViewModel（旧 E2editTVC のビジネスロジック相当）

import Foundation
import SwiftData
import Observation

enum EditMode {
    case addNew
    case edit(BodyRecord)
    case goalEdit
}

/// ダイアル式で複数回測れる項目
enum MeasurementAverageField: CaseIterable, Hashable {
    case bpHi
    case bpLo
    case pulse
    case weight
    case temp
    case bodyFat
    case skMuscle
}

/// ダイアル式の1回分の測定
struct DialTrial: Equatable, Identifiable {
    struct Reading: Equatable {
        var value: Int
        var isEnabled: Bool
    }

    let id = UUID()
    var readings: [MeasurementAverageField: Reading] = [:]
    /// 値かスイッチを変えたか。（＋）で増やしただけの回は前の回の写しなので、平均に含めない
    var isTouched = false
}

/// ダイアル式の複数回測定の計算
enum DialTrialLogic {
    /// 平均に含める回の位置。1回目は常に含め、2回目以降は触った回だけを含める
    static func countedIndices(_ trials: [DialTrial]) -> [Int] {
        trials.indices.filter { $0 == 0 || trials[$0].isTouched }
    }

    /// 平均に含める値（スイッチがオフの項目は、その回だけ除く）
    static func values(for field: MeasurementAverageField, in trials: [DialTrial]) -> [Int] {
        countedIndices(trials).compactMap { index in
            guard let reading = trials[index].readings[field], reading.isEnabled else { return nil }
            return reading.value
        }
    }

    /// 四捨五入した平均。値が無ければ nil
    static func average(_ values: [Int]) -> Int? {
        guard !values.isEmpty else { return nil }
        return (values.reduce(0, +) + values.count / 2) / values.count
    }

    /// 平均と一緒に保存する各回の値。測定した回が1回だけなら、ふつうの記録として扱うので nil
    static func sampleSet(_ trials: [DialTrial]) -> MeasurementSampleSet? {
        let kept = countedIndices(trials).filter { index in
            trials[index].readings.values.contains(where: \.isEnabled)
        }
        guard 1 < kept.count else { return nil }
        func column(_ field: MeasurementAverageField) -> [Int?] {
            kept.map { index in
                guard let reading = trials[index].readings[field], reading.isEnabled else { return nil }
                return reading.value
            }
        }
        return MeasurementSampleSet(
            bpHi: column(.bpHi),
            bpLo: column(.bpLo),
            pulse: column(.pulse),
            weight: column(.weight),
            temp: column(.temp),
            bodyFat: column(.bodyFat),
            skMuscle: column(.skMuscle),
            usesDial: true
        )
    }

    /// 保存済みの各回を戻す。その回に測っていない項目はスイッチをオフにし、値は記録の値から始める。
    /// 各回の平均が記録の値（recorded）と合わないときは nil。以前のダイアル式では、最後の値を追加せずに
    /// 保存するとこうなるので、回に分けて開くと記録の値が変わってしまう
    static func trials(
        from set: MeasurementSampleSet,
        recorded: [MeasurementAverageField: DialTrial.Reading]
    ) -> [DialTrial]? {
        let columns: [MeasurementAverageField: [Int?]] = [
            .bpHi: set.bpHi, .bpLo: set.bpLo, .pulse: set.pulse, .weight: set.weight,
            .temp: set.temp, .bodyFat: set.bodyFat, .skMuscle: set.skMuscle,
        ]
        var result = (0..<min(set.trialCount, MeasurementSampleSet.maxTrials)).map { _ in
            DialTrial(readings: recorded, isTouched: true)
        }
        for (field, reading) in recorded {
            var values = columns[field] ?? []
            // 回を足した後でオンにした項目は各回の値が無いので、1回目に測ったものとして残す
            if reading.isEnabled, !values.contains(where: { $0 != nil }) { values = [reading.value] }
            guard (average(values.compactMap { $0 }) ?? 0) == (reading.isEnabled ? reading.value : 0) else { return nil }
            for index in result.indices {
                let value = index < values.count ? values[index] : nil
                result[index].readings[field] = .init(value: value ?? reading.value, isEnabled: value != nil)
            }
        }
        return result.isEmpty ? nil : result
    }
}

@Observable
@MainActor
final class RecordEditViewModel {

    // MARK: - 編集フィールド
    // didSet で isModified を管理（loadPreviousValues 中は suppressModified で抑制）
    var dateTime: Date                                              // onDateChanged() で個別管理
    var dateOpt: DateOpt          { didSet { markModified() } }
    var bCaution: Bool            { didSet { markModified() } }
    var sNote1: String            { didSet { markModified() } }
    var sNote2: String            { didSet { markModified() } }
    var sEquipment: String        { didSet { markModified() } }
    /// 睡眠（起床時の区分だけで入力・保存する）
    var sleep: SleepEntry = SleepEntry() { didSet { markModified() } }

    var nBpHi_mmHg: Int          { didSet { markMeasured(nBpHi_mmHg != oldValue) } }
    var nBpLo_mmHg: Int          { didSet { markMeasured(nBpLo_mmHg != oldValue) } }
    /// 血圧の測定箇所（左右）
    var bpSide: BpSide           { didSet { markModified() } }
    var nPulse_bpm: Int          { didSet { markMeasured(nPulse_bpm != oldValue) } }
    var nTemp_10c: Int           { didSet { markMeasured(nTemp_10c != oldValue) } }
    var nWeight_10Kg: Int        { didSet { markMeasured(nWeight_10Kg != oldValue) } }
    var nBodyFat_10p: Int        { didSet { markMeasured(nBodyFat_10p != oldValue) } }
    var nSkMuscle_10p: Int       { didSet { markMeasured(nSkMuscle_10p != oldValue) } }

    // MARK: - 入力有効フラグ
    var bpHiEnabled:    Bool     { didSet { markMeasured(bpHiEnabled != oldValue) } }
    var bpLoEnabled:    Bool     { didSet { markMeasured(bpLoEnabled != oldValue) } }
    var pulseEnabled:   Bool     { didSet { markMeasured(pulseEnabled != oldValue) } }
    var weightEnabled:  Bool     { didSet { markMeasured(weightEnabled != oldValue) } }
    var tempEnabled:    Bool     { didSet { markMeasured(tempEnabled != oldValue) } }
    var bodyFatEnabled: Bool     { didSet { markMeasured(bodyFatEnabled != oldValue) } }
    var skMuscleEnabled: Bool    { didSet { markMeasured(skMuscleEnabled != oldValue) } }

    // MARK: - 状態
    var isModified: Bool = false
    /// true の間は didSet による isModified 更新を抑制する（初期ロード用）
    private var suppressModified = false
    var isSaving: Bool = false
    var errorMessage: String?
    var isLoadingFromHK: Bool = false
    var dataSource: RecordDataSource = .appInput
    /// 各回の測定。表示中の回の値は上の編集フィールドが持つので、読むときは currentTrials を使う
    private(set) var trials: [DialTrial] = [DialTrial()]
    /// ダイアルに表示して入力している回の位置
    private(set) var activeTrial = 0
    /// 各回の値を画面に出せない記録の修正中か（loadSavedTrials を参照）
    private var keepsSavedSamples = false
    /// ヘルスケア由来の記録は、日時と値を固定する。
    var isHealthRecord: Bool {
        dataSource == .hkImport || dataSource == .hkModified
    }
    var valuesLocked: Bool { isHealthRecord }

    let mode: EditMode
    private var originalRecord: BodyRecord?

    // MARK: - 初期化

    init(mode: EditMode) {
        self.mode = mode

        let settings = AppSettings.shared

        switch mode {
        case .addNew:
            let now = Date()
            dateTime    = now
            dateOpt     = settings.resolvedDateOpt(for: now)
            bCaution    = false
            sNote1      = ""
            sNote2      = ""
            sEquipment  = ""
            nBpHi_mmHg  = MeasureRange.bpHi.initVal
            nBpLo_mmHg  = MeasureRange.bpLo.initVal
            nPulse_bpm  = MeasureRange.pulse.initVal
            nTemp_10c   = MeasureRange.temp.initVal
            nWeight_10Kg = MeasureRange.weight.initVal
            nBodyFat_10p  = MeasureRange.bodyFat.initVal
            nSkMuscle_10p = MeasureRange.skMuscle.initVal
            // 新規記録の左右は常に不明（・）で開始する
            bpSide      = .unknown
            bpHiEnabled      = true
            bpLoEnabled      = true
            pulseEnabled     = false
            weightEnabled    = false
            tempEnabled      = false
            bodyFatEnabled   = false
            skMuscleEnabled  = false

        case .edit(let record):
            originalRecord = record
            dataSource  = record.dataSource
            dateTime    = record.dateTime
            dateOpt     = record.dateOpt
            bCaution    = record.bCaution
            sNote1      = record.sNote1
            sNote2      = record.sNote2
            sEquipment  = record.sEquipment
            sleep       = record.sleepEntry
            nBpHi_mmHg  = record.nBpHi_mmHg  > 0 ? record.nBpHi_mmHg  : MeasureRange.bpHi.initVal
            nBpLo_mmHg  = record.nBpLo_mmHg  > 0 ? record.nBpLo_mmHg  : MeasureRange.bpLo.initVal
            bpSide      = record.bpSide
            nPulse_bpm  = record.nPulse_bpm   > 0 ? record.nPulse_bpm  : MeasureRange.pulse.initVal
            nTemp_10c   = record.nTemp_10c    > 0 ? record.nTemp_10c   : MeasureRange.temp.initVal
            nWeight_10Kg = record.nWeight_10Kg > 0 ? record.nWeight_10Kg : MeasureRange.weight.initVal
            nBodyFat_10p  = record.nBodyFat_10p  > 0 ? record.nBodyFat_10p  : MeasureRange.bodyFat.initVal
            nSkMuscle_10p = record.nSkMuscle_10p > 0 ? record.nSkMuscle_10p : MeasureRange.skMuscle.initVal
            bpHiEnabled      = record.nBpHi_mmHg   > 0
            bpLoEnabled      = record.nBpLo_mmHg   > 0
            pulseEnabled     = record.nPulse_bpm    > 0
            weightEnabled    = record.nWeight_10Kg  > 0
            tempEnabled      = record.nTemp_10c     > 0
            bodyFatEnabled   = record.nBodyFat_10p  > 0
            skMuscleEnabled  = record.nSkMuscle_10p > 0

        case .goalEdit:
            let settings = AppSettings.shared
            dateTime    = BodyRecord.goalDate
            dateOpt     = .cat02
            bCaution    = false
            sNote1      = ""
            sNote2      = ""
            sEquipment  = ""
            nBpHi_mmHg  = settings.goalBpHi
            nBpLo_mmHg  = settings.goalBpLo
            bpSide      = .unknown
            nPulse_bpm  = settings.goalPulse
            nTemp_10c   = settings.goalTemp
            nWeight_10Kg = settings.goalWeight
            nBodyFat_10p  = settings.goalBodyFat
            nSkMuscle_10p = settings.goalSkMuscle
            bpHiEnabled      = true
            bpLoEnabled      = true
            pulseEnabled     = true
            weightEnabled    = true
            tempEnabled      = true
            bodyFatEnabled   = true
            skMuscleEnabled  = true
        }

        loadSavedTrials()
    }

    /// ダイアル式で複数回測った記録の修正では、1回目を表示した状態に戻す。
    /// 値を直せないヘルスケア由来の記録では、平均のまま表示する
    private func loadSavedTrials() {
        guard !isHealthRecord, let set = originalRecord?.measurementSampleSet else { return }
        guard let saved = DialTrialLogic.trials(from: set, recorded: activeReadings) else {
            // 記録の値をそのまま1回分として表示し、測定値を直さない限り各回の値も残す
            keepsSavedSamples = true
            return
        }
        trials = saved
        activeTrial = 0
        loadActiveReadings()
    }

    // MARK: - isModified ヘルパー

    private func markModified() {
        if !suppressModified { isModified = true }
    }

    /// 測定値かスイッチが変わったとき。表示中の回を、測定した回として扱う
    private func markMeasured(_ isChanged: Bool) {
        markModified()
        if isChanged, !suppressModified, !trials[activeTrial].isTouched {
            trials[activeTrial].isTouched = true
        }
    }

    // MARK: - 複数回の測定

    /// 表示中の回に編集フィールドの値を反映した、すべての回
    var currentTrials: [DialTrial] {
        var result = trials
        result[activeTrial].readings = activeReadings
        return result
    }

    var canAddTrial: Bool {
        !valuesLocked && trials.count < MeasurementSampleSet.maxTrials
    }

    /// 次の回を増やして入力対象にする。値とスイッチは表示中の回から写す
    func addTrial() {
        guard canAddTrial else { return }
        var updated = currentTrials
        // 触らずに（＋）を押したときは、前の回と同じ値だったものとして確定する
        updated[activeTrial].isTouched = true
        updated.append(DialTrial(readings: activeReadings))
        trials = updated
        activeTrial = updated.count - 1
        isModified = true
    }

    /// 別の回を表示して直せるようにする
    func selectTrial(_ index: Int) {
        guard trials.indices.contains(index), index != activeTrial else { return }
        trials = currentTrials
        activeTrial = index
        loadActiveReadings()
    }

    /// 表示中の回を取り消す。1回だけのときは何もしない
    func removeActiveTrial() {
        guard 1 < trials.count else { return }
        var updated = currentTrials
        updated.remove(at: activeTrial)
        activeTrial = min(activeTrial, updated.count - 1)
        trials = updated
        loadActiveReadings()
        isModified = true
    }

    /// 記録に保存する値。複数回なら平均、測定していなければ 0
    private func recordedValue(_ field: MeasurementAverageField) -> Int {
        DialTrialLogic.average(DialTrialLogic.values(for: field, in: currentTrials)) ?? 0
    }

    private var activeReadings: [MeasurementAverageField: DialTrial.Reading] {
        [
            .bpHi: .init(value: nBpHi_mmHg, isEnabled: bpHiEnabled),
            .bpLo: .init(value: nBpLo_mmHg, isEnabled: bpLoEnabled),
            .pulse: .init(value: nPulse_bpm, isEnabled: pulseEnabled),
            .weight: .init(value: nWeight_10Kg, isEnabled: weightEnabled),
            .temp: .init(value: nTemp_10c, isEnabled: tempEnabled),
            .bodyFat: .init(value: nBodyFat_10p, isEnabled: bodyFatEnabled),
            .skMuscle: .init(value: nSkMuscle_10p, isEnabled: skMuscleEnabled),
        ]
    }

    /// 表示中の回の値を編集フィールドへ読み込む（利用者の入力ではないので、触った扱いにしない）
    private func loadActiveReadings() {
        suppressModified = true
        defer { suppressModified = false }
        for (field, reading) in trials[activeTrial].readings {
            switch field {
            case .bpHi:     (nBpHi_mmHg, bpHiEnabled) = (reading.value, reading.isEnabled)
            case .bpLo:     (nBpLo_mmHg, bpLoEnabled) = (reading.value, reading.isEnabled)
            case .pulse:    (nPulse_bpm, pulseEnabled) = (reading.value, reading.isEnabled)
            case .weight:   (nWeight_10Kg, weightEnabled) = (reading.value, reading.isEnabled)
            case .temp:     (nTemp_10c, tempEnabled) = (reading.value, reading.isEnabled)
            case .bodyFat:  (nBodyFat_10p, bodyFatEnabled) = (reading.value, reading.isEnabled)
            case .skMuscle: (nSkMuscle_10p, skMuscleEnabled) = (reading.value, reading.isEnabled)
            }
        }
    }

    // MARK: - 前回値ロード（旧 setE2recordPrev 相当）

    func loadPreviousValues(context: ModelContext) {
        guard case .addNew = mode else { return }
        suppressModified = true
        defer { suppressModified = false }

        let now = dateTime

        // 各フィールドを前回値で初期化（0=未入力の場合のみ）
        let descriptor = FetchDescriptor<BodyRecord>(
            predicate: #Predicate { $0.dateTime < now && $0.dateTime < bodyRecordGoalDate },
            sortBy: [SortDescriptor(\BodyRecord.dateTime, order: .reverse)]
        )

        guard let allPrev = try? context.fetch(descriptor) else { return }

        // 値は区分に関係なく、各項目ごとの直近の有効値を引き継ぐ。
        if nBpHi_mmHg == MeasureRange.bpHi.initVal {
            nBpHi_mmHg = allPrev
                .first { 0 < $0.nBpHi_mmHg }
                .map(\.nBpHi_mmHg) ?? MeasureRange.bpHi.initVal
        }
        if nBpLo_mmHg == MeasureRange.bpLo.initVal {
            nBpLo_mmHg = allPrev
                .first { 0 < $0.nBpLo_mmHg }
                .map(\.nBpLo_mmHg) ?? MeasureRange.bpLo.initVal
        }
        if nPulse_bpm == MeasureRange.pulse.initVal {
            nPulse_bpm = allPrev
                .first { 0 < $0.nPulse_bpm }
                .map(\.nPulse_bpm) ?? MeasureRange.pulse.initVal
        }

        // 体重・体温・体脂肪・骨格筋も日時順のみ
        if nWeight_10Kg == MeasureRange.weight.initVal {
            nWeight_10Kg = allPrev.first { $0.nWeight_10Kg > 0 }.map { $0.nWeight_10Kg } ?? MeasureRange.weight.initVal
        }
        if nTemp_10c == MeasureRange.temp.initVal {
            nTemp_10c = allPrev.first { $0.nTemp_10c > 0 }.map { $0.nTemp_10c } ?? MeasureRange.temp.initVal
        }
        if nBodyFat_10p == MeasureRange.bodyFat.initVal {
            nBodyFat_10p = allPrev.first { $0.nBodyFat_10p > 0 }.map { $0.nBodyFat_10p } ?? MeasureRange.bodyFat.initVal
        }
        if nSkMuscle_10p == MeasureRange.skMuscle.initVal {
            nSkMuscle_10p = allPrev.first { $0.nSkMuscle_10p > 0 }.map { $0.nSkMuscle_10p } ?? MeasureRange.skMuscle.initVal
        }

        // 表示スイッチだけは、値の参照元とは分けて直前1件の表示状態を引き継ぐ。
        if let p = allPrev.first {
            bpHiEnabled      = 0 < p.nBpHi_mmHg
            bpLoEnabled      = 0 < p.nBpLo_mmHg
            pulseEnabled     = 0 < p.nPulse_bpm
            weightEnabled    = 0 < p.nWeight_10Kg
            tempEnabled      = 0 < p.nTemp_10c
            bodyFatEnabled   = 0 < p.nBodyFat_10p
            skMuscleEnabled  = 0 < p.nSkMuscle_10p

            dateOpt = AppSettings.shared.resolvedDateOpt(for: now)
        }
    }

    // MARK: - 睡眠の自動取得

    /// 自動取得した睡眠を反映する。新しい記録で未入力のうちは「変更あり」にしない
    func applyAutoFetchedSleep(_ entry: SleepEntry) {
        var keepsUnmodified = false
        if case .addNew = mode { keepsUnmodified = !isModified }
        suppressModified = keepsUnmodified
        sleep = entry
        suppressModified = false
    }

    // MARK: - 日付変更時に DateOpt を自動更新

    func onDateChanged() {
        if case .addNew = mode {
            dateOpt = AppSettings.shared.resolvedDateOpt(for: dateTime)
        }
        isModified = true
    }

    // MARK: - 復帰確認後の日時取り直し

    /// 復帰時の確認で「現在にする」を選んだ未入力の新規記録について、
    /// 日時を現在時刻へ取り直し、区分・前回値も開いた直後と同じ手順で入れ直す
    /// 入力済み（isModified）や新規以外では何もしない（呼び出し側でも弾く）。
    func refreshForForeground(context: ModelContext) {
        guard case .addNew = mode, !isModified else { return }
        // dateTime は didSet を持たないので isModified は立たない。
        // dateOpt は didSet で markModified するため、既定値の設定は suppressModified 下で行う。
        suppressModified = true
        dateTime = Date()
        dateOpt  = AppSettings.shared.resolvedDateOpt(for: dateTime)   // 前回値が無い場合の区分
        suppressModified = false
        // 区分と前回値を新しい時刻基準で取り直す。
        // loadPreviousValues が内部で再度 suppressModified を立てるため isModified は false のまま。
        loadPreviousValues(context: context)
    }

    // MARK: - 保存（旧 actionSave 相当）

    func save(context: ModelContext) throws {
        isSaving = true
        defer { isSaving = false }

        // 編集で日時を変えた場合、旧日時のアプリ書込サンプルを HealthKit から消すため、上書き前の日時を控える
        var previousHealthKitDate: Date?

        switch mode {
        case .addNew:
            let record = BodyRecord(dateTime: dateTime, dateOpt: dateOpt)
            record.dataSource = .appInput
            applyFields(to: record)
            context.insert(record)

        case .edit(let record):
            // 上書き前（保存済み）の日時を控える
            previousHealthKitDate = record.dateTime
            if isHealthRecord {
                // ヘルスケア由来は日時と値を固定し、区分・メモなどだけ保存する。
                record.dateTime = originalRecord?.dateTime ?? record.dateTime
            } else {
                record.dateTime = dateTime
            }
            record.dateOpt  = dateOpt
            applyFields(to: record)
            restoreHealthValues(to: record)
            switch record.dataSource {
            case .appInput:  record.dataSource = .appModified
            case .hkImport:  record.dataSource = .hkModified
            default: break
            }

        case .goalEdit:
            let s = AppSettings.shared
            s.goalBpHi      = nBpHi_mmHg
            s.goalBpLo      = nBpLo_mmHg
            s.goalPulse     = nPulse_bpm
            s.goalTemp      = nTemp_10c
            s.goalWeight    = nWeight_10Kg
            s.goalBodyFat   = nBodyFat_10p
            s.goalSkMuscle  = nSkMuscle_10p
        }

        do {
            try context.save()
        } catch {
            // 保存に失敗したら、上書き済みのモデル（record.dateTime など）を巻き戻す。
            // 巻き戻さないと、再保存時に「新日時」が旧日時として取得され、
            // 実際の旧 HealthKit サンプルを削除できなくなる。
            context.rollback()
            throw error
        }
        writeToHealthKitIfAutomatic(previousDate: previousHealthKitDate)
        isModified = false
    }

    private func writeToHealthKitIfAutomatic(previousDate: Date? = nil) {
        if case .goalEdit = mode { return }
        // hkImport / hkModified レコードはヘルスケアへ書き戻さない
        if case .edit(let record) = mode,
           record.dataSource == .hkImport || record.dataSource == .hkModified { return }
        let s = AppSettings.shared
        guard s.hkEnabled,
              HKSyncDirection(rawValue: s.hkDirection)?.canWrite == true else { return }
        // 日時を変更した編集では、旧日時のアプリ書込サンプルを HealthKit から削除する。
        // 放置すると後のインポートで旧日時の記録が復活するため、空値クリアで消す。
        if let staleDate = Self.staleHealthKitDate(previousDate: previousDate, newDate: dateTime) {
            HealthKitService.shared.scheduleDelete(at: staleDate)
        }
        // 連続編集での多重書込を防ぐため scheduleWrite を使う
        HealthKitService.shared.scheduleWrite(currentHealthKitValues())
    }

    /// 日時を変更した編集で、HealthKit から消すべき「旧日時」を返す純粋ロジック。
    /// 旧日時が無い（新規追加）か、日時が変わっていない場合は削除不要で nil。
    static func staleHealthKitDate(previousDate: Date?, newDate: Date) -> Date? {
        guard let previousDate, previousDate != newDate else { return nil }
        return previousDate
    }

    // MARK: - 同一「分」への日時変更チェック

    /// 編集で日時を変更した結果、同じ「分」に別の記録が生じるかを判定する。
    ///
    /// HealthKit 連携ではインポートが分単位で1レコードに統合し、削除除外も分単位で行うため、
    /// 同じ分に複数記録があると「書込の潰し合い（同一秒）」や「削除除外の巻き込み（同一分）」が起こり得る。
    /// これを避けるため、保存前に警告して分をズラすよう促す。
    ///
    /// 対象は「アプリが HealthKit へ書き戻す記録（appInput/appModified）を、日時変更して保存する編集」のみ。
    /// HK由来（hkImport/hkModified）や日時未変更、新規追加は対象外。
    /// - Returns: 同じ分に別レコードがあれば true。
    func hasSameMinuteConflict(context: ModelContext) -> Bool {
        // 編集モードで、日時を実際に変更したときだけ判定する
        guard case .edit = mode, let originalRecord else { return false }
        guard !isHealthRecord else { return false }
        return Self.hasSameMinuteConflict(
            newDate: dateTime,
            previousDate: originalRecord.dateTime,
            editing: originalRecord,
            context: context
        )
    }

    /// 同一「分」への日時変更チェックの本体（画面をまたいで共有できる静的版）。
    /// - Parameters:
    ///   - newDate: 保存しようとしている新しい日時。
    ///   - previousDate: 変更前の日時。newDate と同じなら（分内で秒だけ変えた場合も含め）衝突なし。
    ///   - editing: 編集中のレコード（自分自身を衝突判定から除外するため）。
    /// - Returns: 同じ分に自分以外の記録があれば true。
    static func hasSameMinuteConflict(
        newDate: Date,
        previousDate: Date,
        editing: BodyRecord,
        context: ModelContext
    ) -> Bool {
        // 分が変わっていなければ、同じ分の別記録は元から存在しない（＝新たな衝突は生じない）
        guard minuteStart(of: previousDate) != minuteStart(of: newDate) else { return false }

        // newDate が属する「分」の範囲 [分開始, 分開始+60)
        let start = minuteStart(of: newDate)
        let end   = start.addingTimeInterval(60)

        // 目標値レコード（特殊日時）は対象外。同じ分の記録を取得する
        let descriptor = FetchDescriptor<BodyRecord>(
            predicate: #Predicate { record in
                record.dateTime >= start &&
                record.dateTime < end &&
                record.dateTime < bodyRecordGoalDate
            }
        )
        let sameMinute = (try? context.fetch(descriptor)) ?? []
        // 編集中の自分自身を除外し、別レコードが残れば衝突
        let editingID = editing.persistentModelID
        return sameMinute.contains { $0.persistentModelID != editingID }
    }

    /// 指定日時が属する「分」の開始時刻（インポート統合・削除除外と同じ分粒度）
    private static func minuteStart(of date: Date) -> Date {
        let secs = date.timeIntervalSinceReferenceDate
        return Date(timeIntervalSinceReferenceDate: (secs / 60).rounded(.down) * 60)
    }

    // MARK: - 削除

    func delete(record: BodyRecord, context: ModelContext) throws {
        // 削除前に「アプリが書いたHK分の日時」を控える（削除後は参照できないため）
        let hkDeleteDate = HealthKitService.shared.appWrittenDateForDeletion(of: record)
        context.delete(record)
        do {
            try context.save()
        } catch {
            // 保存に失敗したら削除状態をコンテキストから巻き戻す。
            // 放置すると後続の autosave で削除だけ成立し、HealthKit 側の削除予約が漏れる。
            context.rollback()
            throw error
        }
        // 保存成功後にだけ、同日時のアプリ書込分を HealthKit からも削除する（失敗時は永続再試行）
        if let hkDeleteDate {
            HealthKitService.shared.scheduleDelete(at: hkDeleteDate)
        }
    }

    // MARK: - フィールド適用

    private func applyFields(to record: BodyRecord) {
        record.bCaution      = bCaution
        record.sNote1        = sNote1.trimmingCharacters(in: .newlines)
        record.sNote2        = sNote2.trimmingCharacters(in: .newlines)
        record.sEquipment    = sEquipment.trimmingCharacters(in: .newlines)
        record.nBpHi_mmHg    = recordedValue(.bpHi)
        record.nBpLo_mmHg    = recordedValue(.bpLo)
        // 左右は血圧固有。血圧を両方測っていない記録には付けない。
        record.bpSide = (0 < record.nBpHi_mmHg || 0 < record.nBpLo_mmHg) ? bpSide : .unknown
        record.nPulse_bpm    = recordedValue(.pulse)
        record.nTemp_10c     = recordedValue(.temp)
        record.nWeight_10Kg  = recordedValue(.weight)
        record.nBodyFat_10p  = recordedValue(.bodyFat)
        record.nSkMuscle_10p = recordedValue(.skMuscle)
        // 複数回測定時だけ元の試行値を平均値と一緒に保存する
        // （ヘルスケア由来の記録は値を固定するので、残っている各回の値にも触れない）
        let leavesSamples = keepsSavedSamples && trials.count == 1 && !trials[0].isTouched
        if !isHealthRecord, !leavesSamples {
            record.measurementSampleSet = DialTrialLogic.sampleSet(currentTrials)
        }
        // 睡眠は起床時の区分だけに残す
        record.sleepEntry = dateOpt == SleepEntry.dateOpt
            ? sleep.normalized(recordDate: record.dateTime)
            : SleepEntry()
    }

    private func restoreHealthValues(to record: BodyRecord) {
        guard isHealthRecord, let originalRecord else { return }
        // 項目単位の取得元は保持していないため、ヘルスケア由来の値は全て元値へ戻す。
        record.nBpHi_mmHg = originalRecord.nBpHi_mmHg
        record.nBpLo_mmHg = originalRecord.nBpLo_mmHg
        record.nBpSide = originalRecord.nBpSide
        record.nPulse_bpm = originalRecord.nPulse_bpm
        record.nTemp_10c = originalRecord.nTemp_10c
        record.nWeight_10Kg = originalRecord.nWeight_10Kg
        record.nBodyFat_10p = originalRecord.nBodyFat_10p
        record.nSkMuscle_10p = originalRecord.nSkMuscle_10p
    }

    // MARK: - HealthKit 連携

    /// HealthKit から最新値を読み込んでフォームに反映
    func loadFromHealthKit() async {
        guard case .addNew = mode else { return }
        isLoadingFromHK = true
        defer { isLoadingFromHK = false }

        let values = await HealthKitService.shared.readLatest(
            before: dateTime,
            hiddenFields: Set(AppSettings.shared.hiddenFields)
        )
        applyHealthKitValues(values)
    }

    /// HealthKit へ現在のフォーム値を書き込み
    func writeToHealthKit() {
        // hkImport / hkModified レコードはヘルスケアへ書き戻さない
        if case .edit(let record) = mode,
           record.dataSource == .hkImport || record.dataSource == .hkModified { return }
        let s = AppSettings.shared
        guard s.hkEnabled, HKSyncDirection(rawValue: s.hkDirection)?.canWrite == true else { return }
        HealthKitService.shared.scheduleWrite(currentHealthKitValues())
    }

    private func currentHealthKitValues() -> HealthKitValues {
        let hidden = Set(AppSettings.shared.hiddenFields)
        func active(_ kind: GraphKind, _ field: MeasurementAverageField) -> Int {
            hidden.contains(kind.rawValue) ? 0 : recordedValue(field)
        }
        return HealthKitValues(
            date:    dateTime,
            bpHi:    active(.bp, .bpHi),
            bpLo:    active(.bp, .bpLo),
            pulse:   active(.pulse, .pulse),
            temp:    active(.temp, .temp),
            weight:  active(.weight, .weight),
            bodyFat: active(.bodyFat, .bodyFat)
        )
    }

    private func applyHealthKitValues(_ v: HealthKitValues) {
        if v.bpHi > 0    { nBpHi_mmHg   = v.bpHi;    bpHiEnabled      = true }
        if v.bpLo > 0    { nBpLo_mmHg   = v.bpLo;    bpLoEnabled      = true }
        if v.pulse > 0   { nPulse_bpm   = v.pulse;   pulseEnabled     = true }
        if v.temp > 0    { nTemp_10c    = v.temp;    tempEnabled      = true }
        if v.weight > 0  { nWeight_10Kg  = v.weight;  weightEnabled    = true }
        if v.bodyFat > 0 { nBodyFat_10p  = v.bodyFat; bodyFatEnabled   = true }
        if v.bpHi > 0 || v.bpLo > 0 || v.pulse > 0 || v.temp > 0
            || v.weight > 0 || v.bodyFat > 0 {
            isModified = true
        }
    }

}
