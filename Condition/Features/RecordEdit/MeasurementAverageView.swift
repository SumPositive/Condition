// 複数回測定の平均を記録するための専用シート
// 試行（行）× 計測項目（列）の表＋常時表示テンキー
// 保存時に各項目の平均値と最大5回分の測定値を BodyRecord として登録する

import SwiftUI
import SwiftData
import AZDial

// MARK: - 列モデル

private enum AvgColumn: Hashable, CaseIterable {
    case bpHi, bpLo, pulse, weight, temp, bodyFat, skMuscle

    var spec: MeasureSpec {
        switch self {
        case .bpHi:     return MeasureRange.bpHi
        case .bpLo:     return MeasureRange.bpLo
        case .pulse:    return MeasureRange.pulse
        case .weight:   return MeasureRange.weight
        case .temp:     return MeasureRange.temp
        case .bodyFat:  return MeasureRange.bodyFat
        case .skMuscle: return MeasureRange.skMuscle
        }
    }

    var title: LocalizedStringKey {
        switch self {
        case .bpHi:     return "metric.systolic.short"
        case .bpLo:     return "metric.diastolic.short"
        case .pulse:    return "metric.heartRate"
        case .weight:   return "metric.weight"
        case .temp:     return "metric.bodyTemp"
        case .bodyFat:  return "metric.bodyFat"
        case .skMuscle: return "metric.skeletalMuscle"
        }
    }

    /// 見出しと入力枠は一覧やダイアルと同じ項目色にする
    var color: Color {
        switch self {
        case .bpHi: .bpSystolic
        case .bpLo: .bpDiastolic
        case .pulse: .metricPulse
        case .weight: .metricWeight
        case .temp: .metricTemperature
        case .bodyFat: .metricBodyFat
        case .skMuscle: .metricMuscle
        }
    }

    var hasDecimal: Bool { spec.decimals > 0 }

    /// 拡大した入力値が収まるよう、桁数に合わせて列幅を決める
    var baseWidth: CGFloat {
        switch self {
        case .bpHi, .bpLo, .pulse:       return 60  // 3桁の整数
        case .weight:                    return 80  // 100kg 以上でも小数まで読める幅
        case .temp, .bodyFat, .skMuscle: return 68  // 2桁＋小数1桁
        }
    }

    /// 永続化モデルからこの列の測定値を取得する
    func values(in set: MeasurementSampleSet) -> [Int?] {
        switch self {
        case .bpHi:     return set.bpHi
        case .bpLo:     return set.bpLo
        case .pulse:    return set.pulse
        case .weight:   return set.weight
        case .temp:     return set.temp
        case .bodyFat:  return set.bodyFat
        case .skMuscle: return set.skMuscle
        }
    }

    /// 標準偏差の許容範囲（青=良好以下、赤=注意以上）
    var sdTolerance: (blue: Int, red: Int) {
        switch self {
        case .bpHi, .bpLo, .pulse:
            return (5, 10)
        case .weight:
            return (2, 5)
        case .temp:
            return (1, 3)
        case .bodyFat, .skMuscle:
            return (5, 15)
        }
    }

}

private struct AvgCell: Hashable {
    let column: AvgColumn
    let trial: Int          // 0 始まり
}

/// 編集開始時との比較に使う画面状態
private struct MeasurementAverageSnapshot: Equatable {
    let dateTime: Date
    let dateOpt: DateOpt
    let bpSide: BpSide
    let samples: [AvgColumn: [Int?]]
    let trialCount: Int
    // メモ欄（測定場所・機器／メモ1／メモ2／注意フラグ）
    let equipment: String
    let note1: String
    let note2: String
    let caution: Bool
    // 環境だけの編集も変更として検出する
    let environment: EnvironmentSnapshot
    // 睡眠だけの編集も変更として検出する
    let sleep: SleepEntry
}

/// ばらつき（標準偏差）が「赤」になっている主因の測定値を特定する。
///
/// 標準偏差そのものは「どの値が原因か」を教えてくれないため、
/// 平均から最も離れた値を主因とみなして黄色で知らせ、測り直しや修正を促す。
enum MeasurementOutlierLogic {

    /// 標準偏差（母標準偏差。表示用の計算と揃える）
    static func standardDeviation(_ values: [Int]) -> Double? {
        guard values.count >= 2 else { return nil }
        let mean = Double(values.reduce(0, +)) / Double(values.count)
        let variance = values.reduce(0.0) { partial, v in
            let d = Double(v) - mean
            return partial + d * d
        } / Double(values.count)
        return sqrt(variance)
    }

    /// ばらつきが大きい（＝SDが赤域）ときに、その主因となっている値の位置を返す。
    ///
    /// - SDが赤のしきい値未満なら空（＝警告しない）
    /// - 平均から最も離れた値を主因とする
    /// - 同じだけ離れた値が複数ある（例: 2回測定で上下に開いている）場合は、
    ///   どちらが誤りとも言えないため、その全てを対象にする
    ///
    /// - Parameters:
    ///   - values: 入力済みの測定値（試行順に nil を含む）
    ///   - redThreshold: この標準偏差以上で「赤」とみなすしきい値
    /// - Returns: 主因となる値の添字（values 内の位置）
    static func outlierIndices(values: [Int?], redThreshold: Int) -> Set<Int> {
        let entered = values.enumerated().compactMap { index, value in
            value.map { (index: index, value: $0) }
        }
        // 2件未満ではばらつきを論じられない
        guard entered.count >= 2 else { return [] }
        // 画面に出ている「赤い標準偏差」と一致させるため、表示と同じ丸めで判定する
        guard let sd = standardDeviation(entered.map(\.value)),
              Int(sd.rounded()) >= redThreshold else { return [] }

        let mean = Double(entered.reduce(0) { $0 + $1.value }) / Double(entered.count)
        let distances = entered.map { abs(Double($0.value) - mean) }
        guard let maxDistance = distances.max(), maxDistance > 0 else { return [] }

        // 浮動小数の誤差で取りこぼさないよう、ごく小さい許容差で「最遠」を判定する
        return Set(
            zip(entered, distances)
                .filter { abs($0.1 - maxDistance) < 0.000_001 }
                .map(\.0.index)
        )
    }
}

/// 空セルでダイアルを動かしたときの初回確定値を決める
enum MeasurementSampleDialLogic {
    static func acceptedValue(
        currentValue: Int?,
        placeholder: Int?,
        proposedValue: Int,
        hasInputText: Bool
    ) -> Int {
        // 未入力かつプレースホルダー表示中なら、初回は増減前の値を採用する
        if currentValue == nil, !hasInputText, let placeholder {
            return placeholder
        }
        return proposedValue
    }
}

/// 「次へ」で進む先を決める。ボタンに出す行き先と、実際に進む先を食い違わせないため1か所で決める
enum MeasurementNextCellLogic {
    enum Destination: Equatable {
        case cell(columnIndex: Int, trial: Int)
        /// 回数を1つ増やし、その先頭へ進む
        case newTrial
    }

    static func destination(
        columnIndex: Int, trial: Int, columnCount: Int, trialCount: Int, maxTrials: Int
    ) -> Destination {
        if columnIndex + 1 < columnCount { return .cell(columnIndex: columnIndex + 1, trial: trial) }
        if trial + 1 < trialCount { return .cell(columnIndex: 0, trial: trial + 1) }
        if trialCount < maxTrials { return .newTrial }
        // 末尾なら先頭へ戻す
        return .cell(columnIndex: 0, trial: 0)
    }
}

/// 新規作成と編集で保存前確認の要否を判定する
enum MeasurementAverageChangeLogic {
    static func hasUnsavedChanges(
        isEditing: Bool,
        hasAnyValue: Bool,
        hasInputText: Bool,
        matchesInitialSnapshot: Bool
    ) -> Bool {
        if !isEditing { return hasAnyValue }
        return hasInputText || !matchesInitialSnapshot
    }
}

// MARK: - シート本体

struct MeasurementAverageView: View {

    /// nilは新規作成、値がある場合は保存済み平均記録の修正
    let record: BodyRecord?

    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var systemTypeSize

    @State private var settings = AppSettings.shared

    @State private var dateTime: Date = Date()
    @State private var dateOpt: DateOpt = AppSettings.shared.resolvedDateOpt(for: Date())
    /// 血圧の測定箇所（左右）。新規は常に不明（・）で開始する。
    @State private var bpSide: BpSide = .unknown
    // 環境は親の測定記録を保存するまで編集中の値として保持する
    @State private var environment = EnvironmentSnapshot()
    /// 復元時の日時変更と、ユーザーによる日時変更を区別する
    @State private var environmentRecordDate: Date?
    @State private var showEnvironmentSheet = false
    /// 睡眠（起床時の区分だけで入力・保存する）
    @State private var sleep = SleepEntry()
    @State private var showSleepSheet = false
    /// 睡眠の自動取得（日時・区分を続けて変えたら前の取得は捨てる）
    @State private var sleepAutoTask: Task<Void, Never>?
    /// 自動取得した睡眠。これだけなら新しい記録の「入力あり」に数えない
    @State private var autoFetchedSleep: SleepEntry?
    @State private var showDatePicker = false
    @State private var showDeleteAlert = false
    @State private var isDateOptExpanded = false
    // 編集で日時を同じ「分」の別記録に重ねようとしたときの警告
    @State private var showSameMinuteAlert = false
    @State private var showStaleDateAlert = false
    // 削除に失敗したとき、リトライ／キャンセルを選ばせるためのアラート表示フラグ
    @State private var showDeleteFailedAlert = false

    // メモ欄（ダイアル式の記録編集と同じ項目）。入力は MeasurementMemoSheet で行う
    @State private var equipment: String = ""
    @State private var note1: String = ""
    @State private var note2: String = ""
    @State private var caution: Bool = false
    @State private var showMemoSheet = false
    /// 測定場所・機器の履歴（プリセット含む）を作るための既存記録
    @Query(
        filter: #Predicate<BodyRecord> { $0.dateTime < bodyRecordGoalDate },
        sort: \BodyRecord.dateTime,
        order: .reverse
    )
    private var recordsForEquipmentHistory: [BodyRecord]
    /// 測定場所・機器の候補プール。履歴が変わったときだけ作り直す
    @State private var equipmentCandidateStore = EquipmentCandidateStore()

    /// 入力済みの値（nil は未入力）
    @State private var samples: [AvgColumn: [Int?]] = [:]
    /// 1回目セルに薄く表示するプレースホルダー値（同区分・1ヶ月以内の直近記録）
    @State private var firstTrialPlaceholders: [AvgColumn: Int] = [:]
    /// 表示中の試行数（1〜5）
    @State private var trialCount: Int = 1
    /// 現在フォーカス中のセル
    @State private var focused: AvgCell? = nil
    /// 入力中の文字列（フォーカス中セルに対応）
    @State private var inputText: String = ""
    /// onAppearの再実行による入力内容の上書きを防ぐ
    @State private var didLoadInitialValues = false
    /// 編集開始時の状態を保持して未変更か判定する
    @State private var initialSnapshot: MeasurementAverageSnapshot?

    /// 変更破棄の2回目のタップを待っているか
    @State private var isDiscardArmed = false
    /// 変更破棄の確認状態を一定時間後に戻す
    @State private var discardResetTask: Task<Void, Never>?
    /// 赤字の値を残したまま次へ進んだとき、キーボードの背景を赤くして知らせている間 true
    @State private var isKeypadWarning = false
    /// 赤い背景を戻す予約（続けて進んだら延長する）
    @State private var keypadWarningTask: Task<Void, Never>?
    /// 区分の (?) から開く基準一覧
    @State private var standardInfo: StandardInfoKind?

    /// 「次へ」ボタンを左右どちらに置くか（trueで左、falseで右、デフォルト右）
    @AppStorage("measurementAvg.nextOnLeft") private var nextOnLeft: Bool = false

    private let maxTrials = MeasurementSampleSet.maxTrials

    /// 入力方式を選んだときの処理（新しい記録だけが渡す）
    private let onSelectEntryStyle: ((MeasurementEntryStyle) -> Void)?
    /// 自動で決めた日時・区分。利用者が変えたかどうかの比較に使う
    @State private var automaticDateTime: Date?
    @State private var automaticDateOpt: DateOpt?

    init(record: BodyRecord? = nil, onSelectEntryStyle: ((MeasurementEntryStyle) -> Void)? = nil) {
        self.record = record
        self.onSelectEntryStyle = onSelectEntryStyle
    }

    /// 切り替えると入力は引き継がれないので、何も変えていない間だけ切り替えられる
    private var canSelectEntryStyle: Bool {
        record == nil && !hasUnsavedChanges && bpSide == .unknown && isDateAutomatic
    }

    /// 日時・区分が自動で決めたままか（利用者が直していないか）
    private var isDateAutomatic: Bool {
        dateTime == automaticDateTime && dateOpt == automaticDateOpt
    }

    // MARK: 表示する列

    private var columns: [AvgColumn] {
        let hidden = Set(settings.hiddenFields)
        var result: [AvgColumn] = []
        for raw in settings.graphPanelOrder {
            guard let kind = GraphKind(rawValue: raw), kind.isRecordField,
                  !hidden.contains(raw) else { continue }
            switch kind {
            case .bp:       result.append(.bpHi); result.append(.bpLo)
            case .pulse:    result.append(.pulse)
            case .weight:   result.append(.weight)
            case .temp:     result.append(.temp)
            case .bodyFat:  result.append(.bodyFat)
            case .skMuscle: result.append(.skMuscle)
            default:        break
            }
        }
        // 修正時は現在非表示の項目でも保存済み測定値があれば表示する
        for column in AvgColumn.allCases
        where !result.contains(column) && !(samples[column] ?? []).compactMap({ $0 }).isEmpty {
            result.append(column)
        }
        return result
    }

    // 表の有無
    private var hasAnyValue: Bool {
        for (_, arr) in samples where arr.contains(where: { $0 != nil }) { return true }
        return false
    }

    /// 編集開始時から画面内容が変わっているか
    private var hasUnsavedChanges: Bool {
        if record == nil {
            return MeasurementAverageChangeLogic.hasUnsavedChanges(
                isEditing: false,
                // メモだけ書いた状態でも「入力あり」として扱い、誤操作で閉じないようにする
                hasAnyValue: hasAnyValue || hasAnyMemoInput,
                hasInputText: !inputText.isEmpty,
                matchesInitialSnapshot: false
            )
        }
        guard let initialSnapshot else { return false }
        // 入力途中の文字も含めて編集開始時との差を判定する
        return MeasurementAverageChangeLogic.hasUnsavedChanges(
            isEditing: true,
            hasAnyValue: hasAnyValue,
            hasInputText: !inputText.isEmpty,
            matchesInitialSnapshot: initialSnapshot == currentSnapshot
        )
    }

    private var currentSnapshot: MeasurementAverageSnapshot {
        MeasurementAverageSnapshot(
            dateTime: dateTime,
            dateOpt: dateOpt,
            bpSide: bpSide,
            samples: samples,
            trialCount: trialCount,
            equipment: equipment,
            note1: note1,
            note2: note2,
            caution: caution,
            environment: environment,
            sleep: sleep
        )
    }

    /// メモ欄に何か入力されているか（新規シートの「変更あり」判定に使う）
    private var hasAnyMemoInput: Bool {
        !equipment.isEmpty || !note1.isEmpty || !note2.isEmpty || caution || environment.hasAnyValue
            || (sleep.hasAnyValue && sleep != autoFetchedSleep)
    }

    var body: some View {
        let content = NavigationStack {
            VStack(spacing: 0) {
                topMetaBar
                Divider()
                tableScroll
                Divider()
                keypadArea
            }
            // iOS 18でポップオーバー終了後に親シート背景が透明化しても背後を透かさない
            .background(Color(.systemBackground))
            // 確認中の破棄ボタンは2秒、またはボタン外のタップで通常のキャンセル表示へ戻る。
            // 画面全体の SwiftUI タップ検知は iOS 18 で中のボタン（日時など）を横取りするので、
            // ウィンドウで横取りせずに監視する
            .azOnWindowTap(isActive: isDiscardArmed) { disarmDiscardConfirmation() }
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                if !isDiscardArmed {
                    ToolbarItem(placement: .principal) {
                        // 表の入力方法は測定タイトルの右から確認できるようにする
                        HStack(spacing: 4) {
                            MeasurementSheetTitle(accessibilityKey: "record.measurementAvg.title")
                            // 記録一覧と同じ形式で、操作ごとに説明を分ける
                            ScreenHelpButton(title: Text("records.toolbar.measurement"), isInline: true, tight: true) {
                                // 個別ヘルプのある項目を除き、保存からテンキーまで順に案内する
                                HelpRow("checkmark.circle", "record.measurementAvg.help.save")
                                HelpRow("plus.circle", "record.measurementAvg.help.add")
                                HelpRow("minus.circle", "record.measurementAvg.help.edit", color: .red)
                                HelpRow("arrow.right.circle.fill", "record.measurementAvg.help.next")
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
                ToolbarItem(placement: .cancellationAction) {
                    Button {
                        handleCancelTapped()
                    } label: {
                        Text(LocalizedStringKey(isDiscardArmed ? "action.discard" : "action.cancel"))
                            .lineLimit(1)
                            .minimumScaleFactor(0.7)
                            // 長い確認文がボタンの縁で欠けないよう確認中だけ余白を足す
                            .padding(.horizontal, isDiscardArmed ? 16 : 0)
                    }
                    .tint(isDiscardArmed ? .red : .accentColor)
                }
                if !isDiscardArmed {
                    // 新しい記録で何も入力していない間は、保存の代わりに入力方式の選択を出す
                    if let onSelectEntryStyle, canSelectEntryStyle {
                        ToolbarItem(placement: .topBarTrailing) {
                            EntryStylePicker(selected: .table, onSelect: onSelectEntryStyle)
                        }
                    } else {
                        ToolbarItem(placement: .confirmationAction) {
                            Button("action.save") { saveAndDismiss() }
                                .disabled(!hasAnyValue || (record != nil && !hasUnsavedChanges))
                                .bold()
                        }
                    }
                }
                // 削除は「次へ」ボタンの真上に赤背景で配置（sideNextButtonWithToggle）
            }
            .sheet(isPresented: $showDatePicker) {
                DatePickerSheet(date: $dateTime) {
                    dateOpt = settings.resolvedDateOpt(for: dateTime)
                }
            }
            .sheet(isPresented: $showEnvironmentSheet) {
                EnvironmentEditView(snapshot: environment, recordDate: dateTime) { updated in
                    if updated != environment { environment = updated }
                    environmentRecordDate = dateTime
                }
            }
            .sheet(isPresented: $showSleepSheet) {
                SleepEditSheet(entry: sleep, recordDate: dateTime) { updated in
                    if updated != sleep { sleep = updated }
                }
            }
            .sheet(isPresented: $showMemoSheet) {
                MeasurementMemoSheet(memo: memo, candidateStore: equipmentCandidateStore) { updated in
                    if updated != memo { memo = updated }
                }
            }
            // 端末で測った気圧は、日時を変えたらその日時の実測値として残さない（手で入力した値は残す）
            .onChange(of: dateTime) { _, newDate in
                if let environmentRecordDate, environmentRecordDate != newDate,
                   environment.isDevicePressureTyped != true {
                    environment.devicePressure_10hpa = 0
                }
            }
            .interactiveDismissDisabled(hasUnsavedChanges)
            .alert("record.delete.confirm", isPresented: $showDeleteAlert) {
                Button("action.delete", role: .destructive) {
                    deleteRecord()
                }
                Button("action.cancel", role: .cancel) {}
            }
            .alert("record.sameMinute.title", isPresented: $showSameMinuteAlert) {
                Button("action.ok", role: .cancel) { }
            } message: {
                Text("record.sameMinute.message")
            }
            .alert("record.datetime.stale.title", isPresented: $showStaleDateAlert) {
                Button("record.datetime.stale.useNow") { useCurrentDateAfterForeground() }
                Button("record.datetime.stale.keep", role: .cancel) {}
            } message: {
                Text("record.datetime.stale.message")
            }
            .alert(
                "record.delete.failed.title",
                isPresented: $showDeleteFailedAlert
            ) {
                Button("action.retry") {
                    // アラートを一度確実に閉じてから再削除する。
                    // true→true のままだと SwiftUI が再表示をトリガーせず、
                    // 再失敗時にアラートが出ないため、フラグをクリアして次サイクルで実行する。
                    showDeleteFailedAlert = false
                    Task { @MainActor in deleteRecord() }
                }
                Button("action.cancel", role: .cancel) { showDeleteFailedAlert = false }
            } message: {
                Text("record.delete.failed.message")
            }
            .onAppear {
                equipmentCandidateStore.refresh(with: recordsForEquipmentHistory)
                guard !didLoadInitialValues else { return }
                didLoadInitialValues = true
                if let record {
                    loadSavedRecord(record)
                } else {
                    ensureSamplesArrays()
                    loadInitialDateOpt()
                    // 新しい記録を開いたときに区分1なら睡眠を自動取得する
                    autoFetchSleepIfNeeded()
                }
                if columns.isEmpty { return }
                if focused == nil, let first = columns.first {
                    focused = AvgCell(column: first, trial: 0)
                }
            }
            .onChange(of: dateOpt) { _, newValue in
                // 区分を切り替えた直後でまだ入力していなければ、新しい区分の直近値で初期化し直す
                loadFirstTrialDefaultsFromRecent()
                // 区分1になったら睡眠を自動取得する（修正を開いたときの復元は除く）
                if newValue == SleepEntry.dateOpt, !isRestoredState { autoFetchSleepIfNeeded() }
            }
            // 区分1で日時を変えたら、その日時の睡眠を自動取得し直す（修正を開いたときの復元は除く）
            .onChange(of: dateTime) { _, _ in
                if !isRestoredState { autoFetchSleepIfNeeded() }
            }
            // 履歴が変わったときだけ候補プールを作り直す（入力のたびの再集計を避ける）。
            // @Model は同一性で比較されるため、既存記録の測定場所を書き換えただけでは
            // 配列自体は変化しない。中身の並びを見て判定する。
            .onChange(of: equipmentHistorySignature) { _, _ in
                equipmentCandidateStore.refresh(with: recordsForEquipmentHistory)
            }
            // 新規シートがバックグラウンドやスリープから戻り、日時が30分以上ずれていれば確認する。
            // 起動時に記録シートを開く設定で、未入力かつ日時・区分も直していなければ、確認せず現在日時へ取り直す
            .onForegroundReturn {
                guard record == nil else { return }
                if settings.launchAction.opensSheet, !hasUnsavedChanges, isDateAutomatic {
                    refreshDateForForeground()
                } else if ForegroundRecordDateCheck.needsConfirmation(recordDate: dateTime) {
                    showStaleDateAlert = true
                }
            }
            .onDisappear {
                discardResetTask?.cancel()
                sleepAutoTask?.cancel()
                keypadWarningTask?.cancel()
            }
        }
        if settings.fontScale.followsSystem {
            content
        } else {
            content.dynamicTypeSize(settings.fontScale.dynamicTypeSize)
        }
    }

    // MARK: 上部メタ情報（日時・区分）

    private var topMetaBar: some View {
        HStack(spacing: 8) {
            // 開いたまま時間が経っても気づけるよう、1分ごとに現在時刻とのずれを見直す
            TimelineView(.periodic(from: .now, by: 60)) { context in
                let isStale = record == nil
                    && ForegroundRecordDateCheck.needsConfirmation(recordDate: dateTime, now: context.date)
                Button {
                    showDatePicker = true
                } label: {
                    // アイコンの幅を日時へ譲り、症状入力と同じ大きさで表示する
                    // 日時は共通の並びと強弱で表示する
                    DateTimeDisplayText(date: dateTime)
                        .font(.body)
                        .lineLimit(1)
                        .minimumScaleFactor(0.6)
                }
                // 新しい記録の日時が現在から30分以上ずれていたらオレンジで知らせる
                .tint(isStale ? .orange : .accentColor)
            }
            Spacer(minLength: 8)
            dateOptPicker
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
        .dynamicTypeSize(...Self.maxMetaTypeSize)
        .background(Color(.secondarySystemBackground))
    }

    private var dateOptPicker: some View {
        var style = AZPickerStyle.form
        style.preservesLabelForegroundStyle = true
        return AZDropdownPicker(
            options: settings.orderedDefinedDateOpts,
            selection: $dateOpt,
            isExpanded: $isDateOptExpanded,
            minWidth: 150,
            style: style,
            // UI テストで区分ポップオーバーの開閉と選択を確かめるため
            accessibilityID: "measurement.dateOptPicker"
        ) { opt in
            HStack(spacing: 6) {
                Image(systemName: opt.icon)
                    .foregroundStyle(opt.color)
                // 色はアイコンだけに付け、名前は読みやすい通常の文字色にする
                Text(opt.isDefined ? opt.displayName : opt.placeholderName)
                    .foregroundStyle(.primary)
            }
            .font(.callout)
        }
    }

    // MARK: 血圧の測定箇所（左右）

    /// 血圧の列が表示されているときだけ左右セグメントを出す
    private var showsBpSide: Bool {
        columns.contains(.bpHi) || columns.contains(.bpLo)
    }

    /// 血圧部位のラベルを最初の入力列にそろえる
    private var bpSideRow: some View {
        HStack(spacing: columnSpacing) {
            Color.clear.frame(width: trialLabelWidth, height: 1)
            Text("record.measurementAvg.bpSideLabel")
                .font(.footnote)
                .foregroundStyle(AvgColumn.bpHi.color.opacity(0.7))
                .fixedSize()
            // 左右の指定と解除は選択欄の横で説明する
            InlineHelpButton("guide.arm", title: "record.measurementAvg.bpSideLabel", tight: true, symbol: "heart.fill")
            bpSideSegment
                .fixedSize()
        }
        .lineLimit(1)
        // 入力行と同じ高さにそろえ、表の行間を一定に見せる
        .frame(height: cellHeight)
    }

    /// 入力済みの値だけをまとめ、環境シートと同じく室内・屋外の順に出す
    private var environmentSummary: String {
        var groups: [String] = []
        var indoor: [String] = []
        if environment.isIndoorTempSet {
            indoor.append(String(format: "%.1f℃", Double(environment.indoorTemp_10c) / 10))
        }
        if environment.isIndoorHumiditySet { indoor.append("\(environment.indoorHumidity_p)%") }
        if 0 < environment.devicePressure_10hpa {
            indoor.append(String(format: "%.1fhPa", Double(environment.devicePressure_10hpa) / 10))
        }
        if !indoor.isEmpty {
            groups.append(String(localized: "environment.summary.indoorLabel") + " " + indoor.joined(separator: " "))
        }
        var outdoor: [String] = []
        if environment.isTempSet {
            outdoor.append(String(format: "%.1f℃", Double(environment.temp_10c) / 10))
        }
        if environment.isHumiditySet { outdoor.append("\(environment.humidity_p)%") }
        if 0 < environment.pressure_10hpa {
            outdoor.append(String(format: "%.1fhPa", Double(environment.pressure_10hpa) / 10))
        }
        if !outdoor.isEmpty {
            groups.append(String(localized: "environment.summary.outdoorLabel") + " " + outdoor.joined(separator: " "))
        }
        return groups.joined(separator: "  /  ")
    }

    private var bpSideSegment: some View {
        // 外枠込みで入力行の高さに収める
        BpSideToggle(selection: $bpSide, height: max(cellHeight - 4, 20))
    }

    // MARK: 表

    private var tableScroll: some View {
        ScrollViewReader { proxy in
            // 縦スクロールは画面全体、横スクロールは表だけに限定する。
            // 環境・睡眠・メモの行は画面幅で読めるよう、横スクロールの外側に置く。
            ScrollView(.vertical) {
                VStack(alignment: .leading, spacing: 4) {
                    ScrollView(.horizontal) {
                        VStack(alignment: .leading, spacing: tableRowSpacing) {
                            headerRow
                            ForEach(0..<trialCount, id: \.self) { trial in
                                trialRow(trial: trial)
                            }
                            // 血圧列がない場合は部位の行を空けない
                            if showsBpSide {
                                bpSideRow
                                    .padding(.top, 2)
                            }
                            // 1回だけの測定では平均もばらつきも意味を持たないので、2回目を足したときに出す
                            if 2 <= trialCount {
                                Divider().padding(.vertical, 4)
                                summaryRow(metric: .average)
                                summaryRow(metric: .standardDeviation)
                            }
                            // 平均値が当てはまる血圧・BMI の区分（表示言語の国の基準）
                            standardCategoryRow
                        }
                        .padding(.horizontal, tableInset)
                        .padding(.vertical, tableVerticalInset)
                        .dynamicTypeSize(...Self.maxTableTypeSize)
                    }
                    .background(alignment: .top) { trialRowMarkers }
                    // 回転や画面分割後も表の表示幅に合わせる
                    .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width in
                        tableWidth = width
                    }
                    // 右に続きの項目があることに気づけるよう、開いたときに目印を一度見せる
                    .scrollIndicators(.visible)
                    .scrollIndicatorsFlash(onAppear: true)
                    // 標準偏差の下に、環境・睡眠・メモの行を置く
                    memoSection
                        .padding(.horizontal, 12)
                        .padding(.bottom, 10)
                }
            }
            .scrollIndicators(.hidden)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .onChange(of: focused) { _, newValue in
                // フォーカス移動先が見切れているときだけ最小限の横スクロールで寄せる
                guard let cell = newValue else { return }
                Task { @MainActor in
                    // 回数を足した直後は新しい行がまだ並んでいないので、配置を待ってから寄せる
                    try? await Task.sleep(for: .milliseconds(50))
                    guard focused == cell else { return }
                    withAnimation(.easeOut(duration: 0.18)) {
                        proxy.scrollTo(cell, anchor: nil)
                        // セルへの移動は内側の横スクロールにしか効かないので、縦は行の目印で寄せる
                        proxy.scrollTo(TrialRowMarker(trial: cell.trial), anchor: nil)
                    }
                }
            }
        }
    }

    /// 縦スクロールの移動先にする、各回の行の目印
    private struct TrialRowMarker: Hashable {
        let trial: Int
    }

    /// 横スクロールの外側に、各回の行と同じ位置で並べる見えない目印
    private var trialRowMarkers: some View {
        VStack(spacing: tableRowSpacing) {
            Color.clear.frame(height: headerHeight)
            ForEach(0..<trialCount, id: \.self) { trial in
                Color.clear
                    .frame(height: cellHeight)
                    .id(TrialRowMarker(trial: trial))
            }
        }
        .padding(.top, tableVerticalInset)
        .accessibilityHidden(true)
    }

    // 表の余白と列間隔は幅の計算にも使う
    @State private var tableWidth: CGFloat = 0
    private let tableInset: CGFloat = 12
    private let columnSpacing: CGFloat = 5
    // 行間と上下の余白は行の目印の位置にも使う
    private let tableRowSpacing: CGFloat = 4
    private let tableVerticalInset: CGFloat = 10
    /// 右端の取消ボタンの列幅
    private let removeColumnWidth: CGFloat = 24

    // アプリの文字サイズ設定は body の内側で掛けるので @ScaledMetric には届かない。
    // 枠の寸法も文字と同じ設定から求め、文字だけが大きくなって崩れるのを防ぐ
    private var typeSize: DynamicTypeSize {
        settings.fontScale.followsSystem ? systemTypeSize : settings.fontScale.dynamicTypeSize
    }
    /// 表の文字の上限。これより大きいと数行しか見えず、測定値を見比べられない
    private static let maxTableTypeSize: DynamicTypeSize = .accessibility3
    /// 左端・右端の細い列の上限。測定値の列幅を優先する
    private static let maxSideTypeSize: DynamicTypeSize = .xxxLarge
    /// 日時・区分の行の上限。これより大きいと区分に幅を取られ、日時が縮小・省略される
    private static let maxMetaTypeSize: DynamicTypeSize = .xxxLarge
    /// テンキーの文字の上限。高さが決まったキーからはみ出さない大きさにする
    private static let maxKeypadTypeSize: DynamicTypeSize = .accessibility1

    /// 標準の文字サイズでの寸法を、文字の拡大率に合わせて広げる
    private func scaled(
        _ base: CGFloat, for style: UIFont.TextStyle, upTo limit: DynamicTypeSize = maxTableTypeSize
    ) -> CGFloat {
        let category = UIContentSizeCategory(min(typeSize, limit))
        return UIFontMetrics(forTextStyle: style).scaledValue(
            for: base, compatibleWith: UITraitCollection(preferredContentSizeCategory: category)
        )
    }

    private var trialLabelWidth: CGFloat { scaled(20, for: .footnote, upTo: Self.maxSideTypeSize) }
    private var addTrialIconSize: CGFloat { scaled(16, for: .footnote, upTo: Self.maxSideTypeSize) }
    private var headerHeight: CGFloat { scaled(24, for: .caption1) }
    // 測定値と同じ書体（.title）に合わせ、大きな数字の上下に余白を確保する
    private var cellHeight: CGFloat { scaled(38, for: .title1) }

    private func cellWidth(_ column: AvgColumn) -> CGFloat {
        let valueScale = scaled(100, for: .title1) / 100
        guard 0 < tableWidth, !columns.isEmpty else { return column.baseWidth * valueScale }
        // 先頭4項目と両端のボタンを収め、残りは横スクロールで表示する。
        // 数字を大きく縮めないと収まらない文字サイズでは、収める項目を3、2と減らす
        var fitScale: CGFloat = 0
        for count in [4, 3, 2] {
            let visible = columns.prefix(count)
            let gaps = columnSpacing * CGFloat(visible.count + 1)
            let available = tableWidth - 2 * tableInset - trialLabelWidth - removeColumnWidth - gaps
            fitScale = available / visible.reduce(CGFloat.zero) { $0 + $1.baseWidth }
            if valueScale * 0.85 <= fitScale { break }
        }
        // 画面幅に余裕があるときだけ、各入力欄を最大10％広げる
        let scale = min(valueScale * 1.1, max(valueScale * 0.8, fitScale))
        return floor(column.baseWidth * scale)
    }

    private var headerRow: some View {
        HStack(spacing: columnSpacing) {
            // 上限に達しても見出しと入力欄の位置をそろえる
            if trialCount < maxTrials {
                addTrialButton
            } else {
                Color.clear.frame(width: trialLabelWidth, height: headerHeight)
            }
            ForEach(columns, id: \.self) { col in
                Text(col.title)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(col.color)
                    .lineLimit(1)
                    .minimumScaleFactor(0.5)
                    .frame(width: cellWidth(col), height: headerHeight)
            }
            Color.clear.frame(width: removeColumnWidth)
        }
    }

    private func trialRow(trial: Int) -> some View {
        HStack(spacing: columnSpacing) {
            Text("\(trial + 1)")
                .font(.footnote.bold().monospacedDigit())
                .foregroundStyle(.secondary)
                .dynamicTypeSize(...Self.maxSideTypeSize)
                .frame(width: trialLabelWidth)
            ForEach(columns, id: \.self) { col in
                cellButton(column: col, trial: trial)
            }
            Button {
                removeTrial(at: trial)
            } label: {
                Image(systemName: "minus.circle")
                    .font(.callout)
                    .foregroundStyle(canRemoveTrial(at: trial) ? .red : Color(.tertiaryLabel))
                    .dynamicTypeSize(...Self.maxSideTypeSize)
            }
            .buttonStyle(.plain)
            .frame(width: removeColumnWidth, height: cellHeight)
            .disabled(!canRemoveTrial(at: trial))
        }
    }

    @ViewBuilder
    private func cellButton(column: AvgColumn, trial: Int) -> some View {
        let cell = AvgCell(column: column, trial: trial)
        let isFocused = (focused == cell)
        // 入力済み（入力中を含む）か、参考値を見せているだけか
        let hasValue = samples[column]?[trial] != nil || (isFocused && !inputText.isEmpty)
        Button {
            focus(cell)
        } label: {
            ZStack {
                // 入力済みの枠には列の色を薄く敷き、参考値だけの灰色の枠と見分けられるようにする
                RoundedRectangle(cornerRadius: 8)
                    .fill(isFocused ? column.color.opacity(0.12)
                          : hasValue ? column.color.opacity(0.08)
                          : Color(.systemGray6))
                RoundedRectangle(cornerRadius: 8)
                    .strokeBorder(isFocused ? column.color
                                  : hasValue ? column.color.opacity(0.45)
                                  : Color(.separator),
                                  lineWidth: isFocused ? 1.5 : 0.5)
                Text(cellDisplayText(column: column, trial: trial, focused: isFocused))
                    // 参考値も少し大きくし、入力値はさらに大きな太字で区別する
                    .font(hasValue ? .title.bold().monospacedDigit() : .title3.monospacedDigit())
                    .foregroundStyle(cellDisplayColor(column: column, trial: trial, focused: isFocused))
                    .lineLimit(1)
                    .minimumScaleFactor(0.5)
                    // 幅を詰めても数字ができるだけ大きく残るようにする
                    .padding(.horizontal, 2)
            }
            .frame(width: cellWidth(column), height: cellHeight)
        }
        .buttonStyle(.plain)
        .id(cell)
    }

    private func cellDisplayText(column: AvgColumn, trial: Int, focused: Bool) -> String {
        if focused, !inputText.isEmpty {
            return inputText
        }
        if let v = samples[column]?[trial] {
            return ValueFormatter.format(v, decimals: column.spec.decimals)
        }
        if let placeholder = effectivePlaceholder(for: column, trial: trial) {
            return ValueFormatter.format(placeholder, decimals: column.spec.decimals)
        }
        return "–"
    }

    /// 直近で参照できるプレースホルダーを返す。
    /// 1回目: 同区分1ヶ月以内の直近記録
    /// 2回目以降: 上の行に入力済みの値の平均、なければ1回目のプレースホルダー
    private func effectivePlaceholder(for column: AvgColumn, trial: Int) -> Int? {
        if trial == 0 { return firstTrialPlaceholders[column] }
        // 上の行だけを対象にし、下の行の入力は平均に含めない
        let upperValues = (samples[column] ?? []).prefix(trial).compactMap { $0 }
        if let avg = averageValue(upperValues) { return avg }
        return firstTrialPlaceholders[column]
    }

    /// inputText / 確定値 / プレースホルダー / spec.initVal の順でダイアル初期値を決める
    private func dialBinding(for cell: AvgCell) -> Binding<Int> {
        Binding(
            get: {
                if !inputText.isEmpty, let parsed = parsedInputText(for: cell.column) {
                    return parsed
                }
                if let v = samples[cell.column]?[cell.trial] { return v }
                if let p = effectivePlaceholder(for: cell.column, trial: cell.trial) { return p }
                return cell.column.spec.initVal
            },
            set: { newValue in
                // ダイアル操作は入力バッファをクリアして直接セルへ書く
                let currentValue = samples[cell.column]?[cell.trial]
                let placeholder = effectivePlaceholder(for: cell.column, trial: cell.trial)
                let acceptedValue = MeasurementSampleDialLogic.acceptedValue(
                    currentValue: currentValue,
                    placeholder: placeholder,
                    proposedValue: newValue,
                    hasInputText: !inputText.isEmpty
                )
                inputText = ""
                var arr = samples[cell.column] ?? Array(repeating: nil, count: trialCount)
                if arr.isEmpty { arr = Array(repeating: nil, count: trialCount) }
                // 空セルの初回操作は増減せず、表示中のプレースホルダー値を確定する
                arr[cell.trial] = min(max(acceptedValue, cell.column.spec.min), cell.column.spec.max)
                samples[cell.column] = arr
            }
        )
    }

    private func parsedInputText(for column: AvgColumn) -> Int? {
        guard !inputText.isEmpty else { return nil }
        let normalized = inputText.hasSuffix(".") ? inputText + "0" : inputText
        let decimals = column.spec.decimals
        if decimals == 0 {
            return Int(normalized)
        }
        return Double(normalized).map {
            Int(($0 * pow(10.0, Double(decimals))).rounded())
        }
    }

    private func cellDisplayColor(column: AvgColumn, trial: Int, focused: Bool) -> Color {
        // ばらつき（±SD）が赤い主因の値は、その数値だけを赤くして知らせる
        if isOutlierCell(column: column, trial: trial) { return .red }
        if focused, !inputText.isEmpty { return .primary }
        if samples[column]?[trial] != nil { return .primary }
        // 参考値の数字だけを不透明度45％で表示する
        if effectivePlaceholder(for: column, trial: trial) != nil {
            return .primary.opacity(0.45)
        }
        return Color(.tertiaryLabel)
    }

    /// 標準偏差が赤くなっている主因の値かどうか。
    /// 該当セルを黄色で示し、どの測定値がばらつきを生んでいるかを分かるようにする。
    private func isOutlierCell(column: AvgColumn, trial: Int) -> Bool {
        outlierTrials(for: column).contains(trial)
    }

    /// その列で、ばらつきの主因になっている試行の位置。
    /// 入力途中の文字列も反映して、確定前から色が追従するようにする。
    private func outlierTrials(for column: AvgColumn) -> Set<Int> {
        var values = samples[column] ?? []
        // 入力中のセルは、まだ確定していない値を使って判定する
        if let cell = focused, cell.column == column, !inputText.isEmpty,
           cell.trial < values.count {
            values[cell.trial] = parsedInputText(for: column)
        }
        return MeasurementOutlierLogic.outlierIndices(
            values: values,
            redThreshold: column.sdTolerance.red
        )
    }

    private func canRemoveTrial(at trial: Int) -> Bool {
        if trialCount > 1 { return true }
        // 1行しかないときは、値が入っているときだけ削除（クリア）できる
        return columns.contains { samples[$0]?[trial] != nil }
    }

    private func trialTitle(_ trial: Int) -> String {
        String(format: String(localized: "record.trial.format"), trial + 1)
    }

    private var addTrialButton: some View {
        Button {
            addTrial()
        } label: {
            // 列幅を詰めた分だけ左右のタップ範囲を補う
            Image(systemName: "plus.circle")
                .font(.system(size: addTrialIconSize))
                .frame(width: trialLabelWidth + 6, height: headerHeight)
                .contentShape(Rectangle().inset(by: -6))
                .frame(width: trialLabelWidth)
        }
        .buttonStyle(.borderless)
        .accessibilityLabel(Text("record.measurementAvg.addTrial"))
        .disabled(maxTrials <= trialCount)
    }

    // MARK: 平均・標準偏差 行

    private enum SummaryMetric { case average, standardDeviation }

    private func summaryRow(metric: SummaryMetric) -> some View {
        HStack(spacing: columnSpacing) {
            Group {
                switch metric {
                case .average:           Text("stat.average.short")
                case .standardDeviation: Text("stat.standardDeviation.short")
                }
            }
            .font(.footnote.weight(.semibold))
            .foregroundStyle(.secondary)
            .lineLimit(1)
            .minimumScaleFactor(0.5)
            .dynamicTypeSize(...Self.maxSideTypeSize)
            .frame(width: trialLabelWidth)
            ForEach(columns, id: \.self) { col in
                summaryCell(column: col, metric: metric)
            }
            // 取消列の空きに置いて測定値の列幅を保つ
            ScreenHelpButton(
                title: metric == .average ? Text("stat.avg") : Text("stat.standardDeviation.short"),
                isInline: true, tight: true, fitsContent: true
            ) {
                switch metric {
                case .average:
                    HelpRow("sum", "guide.average")
                case .standardDeviation:
                    // 色の意味と赤字の測定値の説明は標準偏差の横にまとめる
                    HelpRow("chart.bar", "guide.deviation")
                    HelpRow("exclamationmark.circle", "record.measurementAvg.help.outlier", color: .red)
                }
            }
            .buttonStyle(.plain)
            .dynamicTypeSize(...Self.maxSideTypeSize)
            .frame(width: removeColumnWidth)
        }
    }

    @ViewBuilder
    private func summaryCell(column: AvgColumn, metric: SummaryMetric) -> some View {
        let values = enteredValues(for: column)
        Group {
            switch metric {
            case .average:
                if let avg = averageValue(values) {
                    Text(ValueFormatter.format(avg, decimals: column.spec.decimals))
                        .font(.title3.bold().monospacedDigit())
                        .foregroundStyle(column.color)
                } else {
                    Text("–")
                        .font(.title3.bold().monospacedDigit())
                        .foregroundStyle(Color(.tertiaryLabel))
                }
            case .standardDeviation:
                if values.count >= 2, let sd = standardDeviation(values) {
                    // 0 は未入力と同じ空文字に整形されるので、ばらつきなしの 0 は自分で書く
                    Text(verbatim: sd == 0 ? "0" : ValueFormatter.format(sd, decimals: column.spec.decimals))
                        .font(.callout.monospacedDigit())
                        .foregroundStyle(sdColor(sd, column: column))
                } else {
                    Text(" ")
                        .font(.callout.monospacedDigit())
                        .foregroundStyle(Color(.tertiaryLabel))
                }
            }
        }
        .lineLimit(1)
        .minimumScaleFactor(0.5)
        .frame(width: cellWidth(column), height: metric == .average ? scaled(30, for: .title3) : scaled(24, for: .callout))
    }

    // MARK: 基準の区分 行

    /// 区分行のセル。血圧は上下の2列をまとめて1つの区分を出す
    private struct CategorySlot: Hashable {
        let column: AvgColumn
        let spansBpLo: Bool
    }

    private var categorySlots: [CategorySlot] {
        let cols = columns
        var result: [CategorySlot] = []
        var index = 0
        while index < cols.count {
            let col = cols[index]
            let spans = col == .bpHi && index + 1 < cols.count && cols[index + 1] == .bpLo
            result.append(CategorySlot(column: col, spansBpLo: spans))
            index += spans ? 2 : 1
        }
        return result
    }

    /// 基準一覧シートの種類
    private enum StandardInfoKind: String, Identifiable {
        case bloodPressure, bmi
        var id: String { rawValue }
    }

    /// 血圧（上下の平均）が当てはまる区分
    private var bloodPressureCategory: HealthCategory? {
        guard let hi = averageValue(enteredValues(for: .bpHi)),
              let lo = averageValue(enteredValues(for: .bpLo)) else { return nil }
        return HealthStandardRegion.current.bloodPressure.classify(systolic: hi, diastolic: lo)
    }

    /// 体重の平均と設定の身長から求めた BMI の区分
    private var bmiCategory: HealthCategory? {
        guard let weight = averageValue(enteredValues(for: .weight)) else { return nil }
        return HealthStandardRegion.current.bmi.classify(weight10Kg: weight, heightCm: settings.graphBMITall)
    }

    @ViewBuilder
    private var standardCategoryRow: some View {
        let bp = bloodPressureCategory
        let bmi = bmiCategory
        // どちらも出せないときは行ごと省き、表を間延びさせない
        if bp != nil || bmi != nil {
            let region = HealthStandardRegion.current
            HStack(spacing: columnSpacing) {
                Text("standard.rowLabel")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.5)
                    .dynamicTypeSize(...Self.maxSideTypeSize)
                    .frame(width: trialLabelWidth)
                ForEach(categorySlots, id: \.self) { slot in
                    let category: HealthCategory? = switch slot.column {
                    case .bpHi where slot.spansBpLo: bp
                    case .weight: bmi
                    default: nil
                    }
                    let standardName = slot.column == .weight
                        ? region.bmi.shortName
                        : region.bloodPressure.shortName
                    HStack(spacing: 2) {
                        if let category {
                            Text(verbatim: category.name)
                                .font(.footnote.weight(.semibold))
                                .foregroundStyle(category.color)
                                .multilineTextAlignment(.center)
                                .lineLimit(2)
                                .minimumScaleFactor(0.6)
                                .accessibilityLabel(Text(verbatim: "\(standardName) \(category.name)"))
                            // 区分名の右に置き、押すと当てはめた基準の一覧を開く
                            Button {
                                standardInfo = slot.column == .weight ? .bmi : .bloodPressure
                            } label: {
                                HelpIcon()
                                    .dynamicTypeSize(...Self.maxSideTypeSize)
                                    .padding(4)
                                    .contentShape(Circle())
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel(Text("button.help"))
                        }
                    }
                    .frame(
                        width: slot.spansBpLo
                            ? cellWidth(.bpHi) + columnSpacing + cellWidth(.bpLo) : cellWidth(slot.column),
                        height: scaled(34, for: .footnote)
                    )
                }
                Color.clear.frame(width: removeColumnWidth)
            }
            .sheet(item: $standardInfo) { kind in
                switch kind {
                case .bloodPressure:
                    BloodPressureStandardsPopover(standard: region.bloodPressure)
                case .bmi:
                    BMIStandardsPopover(
                        standard: region.bmi,
                        heightCm: settings.graphBMITall,
                        weight10Kg: averageValue(enteredValues(for: .weight))
                    )
                }
            }
        }
    }

    private func enteredValues(for column: AvgColumn) -> [Int] {
        (samples[column] ?? []).compactMap { $0 }
    }

    private func averageValue(_ values: [Int]) -> Int? {
        guard !values.isEmpty else { return nil }
        let sum = values.reduce(0, +)
        return (sum + values.count / 2) / values.count
    }

    private func standardDeviation(_ values: [Int]) -> Int? {
        guard values.count >= 2 else { return nil }
        let mean = Double(values.reduce(0, +)) / Double(values.count)
        let variance = values.reduce(0.0) { partial, v in
            let d = Double(v) - mean
            return partial + d * d
        } / Double(values.count)
        return Int(sqrt(variance).rounded())
    }

    private func sdColor(_ value: Int, column: AvgColumn) -> Color {
        let t = column.sdTolerance
        if value <= t.blue { return .blue }
        if value >= t.red { return .red }
        let p = Double(value - t.blue) / Double(t.red - t.blue)
        return Color(red: p, green: 0.48 * (1 - p), blue: (1 - p))
    }

    // MARK: メモ欄

    /// 候補プールを作り直すべきかの判定材料（測定場所・機器の並び）
    private var equipmentHistorySignature: [String] {
        recordsForEquipmentHistory.map(\.sEquipment)
    }

    /// メモ欄の値をまとめて受け渡す
    private var memo: MeasurementMemo {
        get { MeasurementMemo(equipment: equipment, note1: note1, note2: note2, caution: caution) }
        nonmutating set {
            equipment = newValue.equipment
            note1 = newValue.note1
            note2 = newValue.note2
            caution = newValue.caution
        }
    }

    /// 標準偏差の下に置く、環境・睡眠・メモ。縦の場所を取らないよう等幅で横に並べる
    private var memoSection: some View {
        // 文字がとても大きい設定では3等分に収まらないので、縦に並べる
        let layout = typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(spacing: 8))
            : AnyLayout(HStackLayout(alignment: .top, spacing: 8))
        return VStack(alignment: .leading, spacing: 8) {
            Divider()
            layout {
                RecordAuxRow(
                    titleKey: "environment.title",
                    systemImage: "thermometer.sun",
                    summary: environmentSummary.isEmpty ? String(localized: "sleep.notEntered") : environmentSummary,
                    hasValue: !environmentSummary.isEmpty,
                    helpKey: "record.environment.help",
                    isTile: true
                ) {
                    commitInputText()
                    showEnvironmentSheet = true
                }
                // 睡眠は起床時の区分だけで入力する
                if dateOpt == SleepEntry.dateOpt {
                    SleepEntryRow(entry: sleep, isTile: true) {
                        commitInputText()
                        showSleepSheet = true
                    }
                }
                // 入力はシートで行う
                MeasurementMemoRow(memo: memo, isTile: true) {
                    commitInputText()
                    showMemoSheet = true
                }
            }
            // 値の行数が違っても、枠の高さは一番高いものにそろえる
            .fixedSize(horizontal: false, vertical: true)
        }
    }

    // MARK: テンキー

    private var keypadArea: some View {
        GeometryReader { proxy in
            // 全幅を4列等分（テンキー3列＋次へ1列）、間隔は keypadSpacing × 3
            let cellW = max(40, (proxy.size.width - 3 * keypadSpacing) / 4)
            VStack(spacing: 16) {
                // ダイアル行：テンキーと同じ横幅範囲に配置（サイド列ぶんの空白を反対側に）
                HStack(spacing: keypadSpacing) {
                    if nextOnLeft { Color.clear.frame(width: cellW) }
                    dialRow
                        .frame(maxWidth: .infinity)
                    if !nextOnLeft { Color.clear.frame(width: cellW) }
                }
                // テンキー行：テンキー＋「次へ」（トグルは「次へ」の真上に overlay）
                HStack(spacing: keypadSpacing) {
                    if nextOnLeft { sideNextButtonWithToggle(width: cellW) }
                    keypad
                    if !nextOnLeft { sideNextButtonWithToggle(width: cellW) }
                }
            }
        }
        .dynamicTypeSize(...Self.maxKeypadTypeSize)
        .frame(height: dialRowHeight + 16 + keypadHeight)
        .padding(.top, 8)
        .padding(.leading, 8)
        .padding(.trailing, 8)
        .padding(.bottom, 8)
        // 赤字の値を残したまま進んだときだけ、背景を短く赤くする
        .background(isKeypadWarning ? Color.red.opacity(0.6) : Color(.systemBackground))
        .clipped()
    }

    /// キーボードの背景を0.6秒だけ赤くする
    private func flashKeypadWarning() {
        keypadWarningTask?.cancel()
        isKeypadWarning = true
        keypadWarningTask = Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(600))
            guard !Task.isCancelled else { return }
            isKeypadWarning = false
        }
    }

    private let dialRowHeight: CGFloat = 44
    private let keypadButtonH: CGFloat = 48
    private let keypadSpacing: CGFloat = 8
    private var keypadHeight: CGFloat { 4 * keypadButtonH + 3 * keypadSpacing }

    /// 「次へ」ボタン本体の真上に、修正時は削除ボタン（淡い赤の小さな円形）、新規追加時は左右切り替えトグルを配置。
    private func sideNextButtonWithToggle(width: CGFloat) -> some View {
        sideNextButton(width: width)
            .overlay(alignment: .top) {
                if record != nil {
                    // 修正時：削除ボタン。目立って誤って押されないよう、小さく淡い円にする（押せる範囲は広く保つ）
                    Button(role: .destructive) {
                        showDeleteAlert = true
                    } label: {
                        Image(systemName: "trash")
                            .font(.system(size: 13))
                            .foregroundStyle(Color.red)
                            .frame(width: 28, height: 28)
                            .background(Circle().fill(Color.red.opacity(0.1)))
                            .frame(width: deleteButtonSize, height: deleteButtonSize)
                            .contentShape(Circle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(Text("record.delete.button"))
                    // ダイアル行（keypad の 16pt 上・高さ dialRowHeight）の中央に合わせる
                    .offset(y: -(16 + dialRowHeight / 2 + deleteButtonSize / 2))
                } else {
                    // 新規追加時：削除が無いので左右切り替えトグルを表示
                    Button {
                        nextOnLeft.toggle()
                    } label: {
                        // iOS 26 では inset 系の見栄えの良いシンボル、未収録 OS では矢印へフォールバック。
                        // 小さいと意味が読み取りにくいので、押しやすい大きさにする
                        Image(systemNameResolving: nextOnLeft
                              ? "inset.filled.righthalf.arrow.right.rectangle"
                              : "inset.filled.lefthalf.arrow.left.rectangle",
                              "arrow.left.and.right")
                            .font(.title3.weight(.semibold))
                            .frame(width: width, height: toggleButtonHeight)
                            .foregroundStyle(Color.accentColor)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(Text("record.measurementAvg.nextSideToggle"))
                    .offset(y: -(toggleButtonHeight + 4))
                }
            }
    }

    /// 削除ボタンの押せる範囲の直径。ダイアル行の高さに収める。
    private var deleteButtonSize: CGFloat { dialRowHeight - 6 }
    /// 左右切り替えトグルの高さ（ダイアル行の高さ＋間隔に収める）
    private let toggleButtonHeight: CGFloat = 34

    /// 縦長「次へ」ボタン本体（テンキーと同じ高さ）
    private func sideNextButton(width: CGFloat) -> some View {
        let enabled = (focused != nil)
        return Button {
            advanceFocus()
        } label: {
            VStack(spacing: 6) {
                Image(systemName: "arrow.right.circle.fill")
                    .font(.title2)
                Text("record.measurementAvg.next")
                    .font(.caption.weight(.semibold))
                    // どの言語も1語なので、語の途中で折らずに縮めて収める
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
                // 測定回が変わるときだけ次の回数を表示する
                if let nextTrialText {
                    nextTrialText
                        .font(.caption2)
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                }
            }
            .padding(.horizontal, 4)
            .frame(width: width, height: keypadHeight)
            .foregroundStyle(enabled ? Color.accentColor : Color(.tertiaryLabel))
            .background(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill((enabled ? Color.accentColor : Color.gray).opacity(0.12))
            )
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
    }

    @ViewBuilder
    private var dialRow: some View {
        if let cell = focused {
            GeometryReader { proxy in
                // 94pt はステッパー幅、12pt は AZDialView 内部のステッパー〜ダイアル間スペース
                let dialW = max(80, min(220, proxy.size.width - 94 - 12))
                HStack {
                    Spacer(minLength: 0)
                    AZDialView(
                        value: dialBinding(for: cell),
                        min: cell.column.spec.min,
                        max: cell.column.spec.max,
                        step: 1,
                        stepperStep: 1,
                        decimals: cell.column.spec.decimals,
                        style: DialStyle.builtin(id: settings.dialStyle) ?? .shape,
                        dialWidth: dialW,
                        tuning: settings.dialTuning
                    )
                    .id(cell)
                    Spacer(minLength: 0)
                }
            }
            .frame(height: dialRowHeight)
        } else {
            Color.clear.frame(height: dialRowHeight)
        }
    }

    private var keypad: some View {
        let cols = focused?.column
        let hasDecimal = cols?.hasDecimal ?? false
        let buttonH: CGFloat = keypadButtonH
        let spacing: CGFloat = keypadSpacing
        return VStack(spacing: spacing) {
            ForEach([[7, 8, 9], [4, 5, 6], [1, 2, 3]], id: \.self) { row in
                HStack(spacing: spacing) {
                    ForEach(row, id: \.self) { d in
                        digitKey(label: "\(d)", height: buttonH) { tapDigit(d) }
                    }
                }
            }
            GeometryReader { proxy in
                let cellW = (proxy.size.width - 2 * spacing) / 3
                HStack(spacing: spacing) {
                    if hasDecimal {
                        digitKey(label: "0", height: buttonH) { tapDigit(0) }
                            .frame(width: cellW)
                        digitKey(label: ".", height: buttonH) { tapDecimal() }
                            .frame(width: cellW)
                    } else {
                        // 整数項目では「0」を「.」の位置まで広げて押しやすくする
                        digitKey(label: "0", height: buttonH) { tapDigit(0) }
                            .frame(width: cellW * 2 + spacing)
                    }
                    deleteKey(height: buttonH) { tapDelete() }
                        .frame(width: cellW)
                }
            }
            .frame(height: buttonH)
        }
        .frame(height: keypadHeight)
        .disabled(focused == nil)
        .opacity(focused == nil ? 0.5 : 1)
    }

    private func digitKey(label: String, height: CGFloat, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(label)
                .font(.title.weight(.medium))
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(Color(.systemGray5))
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
        .buttonStyle(.plain)
        .frame(height: height)
    }

    private func deleteKey(height: CGFloat, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: "delete.left")
                .font(.title2)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(Color(.systemGray4))
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
        .buttonStyle(.plain)
        .frame(height: height)
    }

    // MARK: 入力ハンドリング

    /// 修正中の記録で、日時・区分が保存済みのまま（＝開いたときの復元）か
    private var isRestoredState: Bool {
        guard let record else { return false }
        return dateTime == record.dateTime && dateOpt == record.dateOpt
    }

    /// 設定が ON で区分1なら、記録日時の直前の睡眠をヘルスケアから取得して入れる。
    /// 見つからない・失敗したときは何も表示せず、入力中の値を残す
    private func autoFetchSleepIfNeeded() {
        guard settings.sleepAutoFetch, dateOpt == SleepEntry.dateOpt,
              HealthKitService.shared.isAvailable else { return }
        sleepAutoTask?.cancel()
        let target = dateTime
        sleepAutoTask = Task { @MainActor in
            let result = await HealthKitService.shared.readSleep(before: target)
            // 取得中に日時・区分が変わっていたら反映しない
            guard !Task.isCancelled, target == dateTime, dateOpt == SleepEntry.dateOpt,
                  case .found(let entry) = result else { return }
            let fetched = entry.normalized(recordDate: target)
            autoFetchedSleep = fetched
            sleep = fetched
        }
    }

    /// 保存済みの平均記録と各試行値を修正画面へ復元する
    private func loadSavedRecord(_ record: BodyRecord) {
        dateTime = record.dateTime
        dateOpt = record.dateOpt
        bpSide = record.bpSide
        equipment = record.sEquipment
        note1 = record.sNote1
        note2 = record.sNote2
        caution = record.bCaution
        environment = record.environmentSnapshot
        environmentRecordDate = record.dateTime
        sleep = record.sleepEntry
        guard let set = record.measurementSampleSet else {
            ensureSamplesArrays()
            initialSnapshot = currentSnapshot
            return
        }
        trialCount = max(1, min(maxTrials, set.trialCount))
        var loadedSamples: [AvgColumn: [Int?]] = [:]
        for column in AvgColumn.allCases {
            var values = column.values(in: set)
            if values.count < trialCount {
                values.append(contentsOf: Array(repeating: nil, count: trialCount - values.count))
            }
            loadedSamples[column] = Array(values.prefix(trialCount))
        }
        samples = loadedSamples
        // 復元完了後の状態を未変更の基準にする
        initialSnapshot = MeasurementAverageSnapshot(
            dateTime: record.dateTime,
            dateOpt: record.dateOpt,
            bpSide: record.bpSide,
            samples: loadedSamples,
            trialCount: trialCount,
            equipment: record.sEquipment,
            note1: record.sNote1,
            note2: record.sNote2,
            caution: record.bCaution,
            environment: environment,
            sleep: sleep
        )
    }

    /// 復帰時の確認で「現在にする」を選んだ未入力の新規測定について日時と区分を取り直す
    private func refreshDateForForeground() {
        guard record == nil, !hasAnyValue, !hasAnyMemoInput, inputText.isEmpty else { return }
        dateTime = Date()
        // 開いた直後と同じ手順で区分を取り直し、参考値も更新する
        loadInitialDateOpt()
    }

    /// 入力済みの測定値を保ったまま記録日時を現在へ更新する
    private func useCurrentDateAfterForeground() {
        if !hasAnyValue, !hasAnyMemoInput, inputText.isEmpty {
            refreshDateForForeground()
            return
        }
        dateTime = Date()
        dateOpt = settings.resolvedDateOpt(for: dateTime)
    }

    /// 区分の初期値を共通の区分判定で決める。
    /// 続いて、決定した区分で1ヶ月以内の直近記録があれば1回目の初期値として読み込む。
    private func loadInitialDateOpt() {
        // 「記録をまとめる」はダイアル式だけの設定なので、直前の記録の区分は引き継がない
        dateOpt = settings.resolvedDateOpt(for: dateTime)
        automaticDateTime = dateTime
        automaticDateOpt = dateOpt
        loadFirstTrialDefaultsFromRecent()
    }

    /// 同じ区分で1ヶ月以内の直近記録を、1回目セルのプレースホルダーとして読み込む
    /// （実際の値としては保存せず、淡色の参考表示にとどめる）
    private func loadFirstTrialDefaultsFromRecent(allPrev: [BodyRecord]? = nil) {
        firstTrialPlaceholders = [:]
        guard !columns.isEmpty else { return }

        let now = dateTime
        let cal = AppDateCalendar.gregorian
        guard let oneMonthAgo = cal.date(byAdding: .month, value: -1, to: now) else { return }

        let records: [BodyRecord]
        if let allPrev {
            records = allPrev
        } else {
            // 参考値は1ヶ月以内の記録からだけ探すので、その範囲だけを読む
            let descriptor = FetchDescriptor<BodyRecord>(
                predicate: #Predicate<BodyRecord> {
                    oneMonthAgo <= $0.dateTime && $0.dateTime < now && $0.dateTime < bodyRecordGoalDate
                },
                sortBy: [SortDescriptor(\BodyRecord.dateTime, order: .reverse)]
            )
            records = (try? context.fetch(descriptor)) ?? []
        }

        let targetRaw = dateOpt.rawValue
        guard let recent = records.first(where: {
            $0.nDateOpt == targetRaw && $0.dateTime >= oneMonthAgo
        }) else { return }

        for col in columns {
            let v: Int = {
                switch col {
                case .bpHi:     return recent.nBpHi_mmHg
                case .bpLo:     return recent.nBpLo_mmHg
                case .pulse:    return recent.nPulse_bpm
                case .weight:   return recent.nWeight_10Kg
                case .temp:     return recent.nTemp_10c
                case .bodyFat:  return recent.nBodyFat_10p
                case .skMuscle: return recent.nSkMuscle_10p
                }
            }()
            guard v > 0 else { continue }
            firstTrialPlaceholders[col] = v
        }
    }

    private func ensureSamplesArrays() {
        for col in columns where samples[col] == nil {
            samples[col] = Array(repeating: nil, count: trialCount)
        }
        for col in columns {
            var arr = samples[col] ?? []
            if arr.count < trialCount {
                arr.append(contentsOf: Array(repeating: nil, count: trialCount - arr.count))
            }
            samples[col] = arr
        }
    }

    private func focus(_ cell: AvgCell) {
        commitInputText()
        focused = cell
        inputText = ""
    }

    private func tapDigit(_ d: Int) {
        guard let cell = focused else { return }
        let decimals = cell.column.spec.decimals
        if inputText.contains(".") {
            let typed = decimalPlacesTyped()
            if typed >= decimals { return }
        }
        if inputText == "0" && d != 0 {
            inputText = String(d)
        } else {
            inputText += String(d)
        }
        // 有効範囲から整数部が確定できたら小数点を補う
        if cell.column.spec.shouldAutoInsertDecimal(after: inputText) {
            inputText += "."
        }
        autoCompleteIfNeeded(cell.column)
    }

    private func tapDecimal() {
        guard let cell = focused, cell.column.hasDecimal else { return }
        guard !inputText.contains(".") else { return }
        inputText = inputText.isEmpty ? "0." : inputText + "."
    }

    /// 桁入力後、これ以上入力が不要と判定できたら値を確定して次のセルへ進む
    private func autoCompleteIfNeeded(_ column: AvgColumn) {
        guard column.spec.shouldAutoComplete(after: inputText) else { return }
        advanceFocus()
    }

    private func tapDelete() {
        guard let cell = focused else { return }
        if !inputText.isEmpty {
            inputText.removeLast()
            return
        }
        // 入力中バッファが空なら確定済みの値を消す
        if var arr = samples[cell.column] {
            arr[cell.trial] = nil
            samples[cell.column] = arr
        }
    }

    private func decimalPlacesTyped() -> Int {
        guard let dot = inputText.firstIndex(of: ".") else { return 0 }
        return inputText.distance(from: inputText.index(after: dot), to: inputText.endIndex)
    }

    /// 現在の inputText を、フォーカス中セルに反映する
    private func commitInputText() {
        guard let cell = focused, !inputText.isEmpty else { return }
        let normalized = inputText.hasSuffix(".") ? inputText + "0" : inputText
        let decimals = cell.column.spec.decimals
        let parsed: Int?
        if decimals == 0 {
            parsed = Int(normalized)
        } else {
            parsed = Double(normalized).map {
                Int(($0 * pow(10.0, Double(decimals))).rounded())
            }
        }
        guard let v = parsed else { return }
        let clamped = min(max(v, cell.column.spec.min), cell.column.spec.max)
        if var arr = samples[cell.column] {
            arr[cell.trial] = clamped
            samples[cell.column] = arr
        }
    }

    private func addTrial() {
        commitInputText()
        guard trialCount < maxTrials else { return }
        trialCount += 1
        for col in columns {
            var arr = samples[col] ?? []
            arr.append(nil)
            samples[col] = arr
        }
        // 新しい試行の先頭列にフォーカスを移す
        if let first = columns.first {
            focused = AvgCell(column: first, trial: trialCount - 1)
            inputText = ""
        }
    }

    private func removeTrial(at trial: Int) {
        commitInputText()
        if trialCount > 1 {
            trialCount -= 1
            for col in columns {
                var arr = samples[col] ?? []
                if trial < arr.count {
                    arr.remove(at: trial)
                }
                samples[col] = arr
            }
            // フォーカス位置を調整する
            if let cell = focused {
                if cell.trial == trial {
                    let newTrial = min(trial, trialCount - 1)
                    focused = AvgCell(column: cell.column, trial: newTrial)
                } else if cell.trial > trial {
                    focused = AvgCell(column: cell.column, trial: cell.trial - 1)
                }
            }
            inputText = ""
        } else {
            // 1試行目だけのとき：その行の値をクリアする（行は残す）
            for col in columns {
                var arr = samples[col] ?? []
                if trial < arr.count {
                    arr[trial] = nil
                }
                samples[col] = arr
            }
            inputText = ""
        }
    }

    private func advanceFocus() {
        commitInputText()
        guard let cell = focused,
              let idx = columns.firstIndex(of: cell.column) else { return }
        // 離れる列に赤字（ばらつきの主因）の値が残ったまま進むときは、測り直しや入力ミスに気づけるようキーボードを赤くして知らせる。
        // 2回目の入力で1回目が赤くなる場合もあるので、離れるセルだけでなく列で見る
        if !outlierTrials(for: cell.column).isEmpty {
            flashKeypadWarning()
        }
        switch nextDestination(columnIndex: idx, trial: cell.trial) {
        case .cell(let columnIndex, let trial):
            focused = AvgCell(column: columns[columnIndex], trial: trial)
        case .newTrial:
            addTrial()
            return
        }
        inputText = ""
    }

    private func nextDestination(columnIndex: Int, trial: Int) -> MeasurementNextCellLogic.Destination {
        MeasurementNextCellLogic.destination(
            columnIndex: columnIndex, trial: trial,
            columnCount: columns.count, trialCount: trialCount, maxTrials: maxTrials
        )
    }

    /// 同じ測定回の項目名は省略する
    private var nextTrialText: Text? {
        guard let cell = focused, let index = columns.firstIndex(of: cell.column) else { return nil }
        switch nextDestination(columnIndex: index, trial: cell.trial) {
        case .cell(_, let trial):
            return trial == cell.trial ? nil : Text(verbatim: trialTitle(trial))
        case .newTrial:
            return Text(verbatim: trialTitle(trialCount))
        }
    }

    // MARK: キャンセル

    private func handleCancelTapped() {
        guard hasUnsavedChanges else {
            dismiss()
            return
        }
        if isDiscardArmed {
            discardResetTask?.cancel()
            dismiss()
            return
        }
        armDiscardConfirmation()
    }

    /// 2秒間だけ変更破棄の2回目のタップを受け付ける
    private func armDiscardConfirmation() {
        discardResetTask?.cancel()
        withAnimation(.easeInOut(duration: 0.15)) { isDiscardArmed = true }
        discardResetTask = Task { @MainActor in
            try? await Task.sleep(for: .seconds(2))
            guard !Task.isCancelled else { return }
            withAnimation(.easeInOut(duration: 0.15)) { isDiscardArmed = false }
        }
    }

    /// 確認中にボタン外がタップされたら、待たずに通常のキャンセル表示へ戻す
    private func disarmDiscardConfirmation() {
        guard isDiscardArmed else { return }
        discardResetTask?.cancel()
        withAnimation(.easeInOut(duration: 0.15)) { isDiscardArmed = false }
    }


    // MARK: 保存

    /// 修正中の平均記録を削除する
    private func deleteRecord() {
        guard let record else { return }
        // 削除前に「アプリが書いたHK分の日時」を控える（削除後は参照できないため）
        let hkDeleteDate = HealthKitService.shared.appWrittenDateForDeletion(of: record)
        context.delete(record)
        do {
            try context.save()
            // 保存成功後にだけ、同日時のアプリ書込分を HealthKit からも削除する（失敗時は永続再試行）
            if let hkDeleteDate {
                HealthKitService.shared.scheduleDelete(at: hkDeleteDate)
            }
            showDeleteFailedAlert = false
            dismiss()
        } catch {
            // 失敗時は閉じずにエラーを提示し、リトライ／キャンセルを選べるようにする。
            // context はロールバック済みなので、リトライで再削除できる。
            // 技術的な詳細は Analytics のみに送り、画面にはローカライズ済みの案内文だけを見せる。
            context.rollback()
            AppAnalytics.shared.record(error: error, name: "measurement_average_sheet_delete_failed")
            showDeleteFailedAlert = true
        }
    }

    /// 保存対象として残す試行の位置（どこか1列でも値がある行）を、元の順序で返す
    private func nonEmptyTrialIndices() -> [Int] {
        (0..<trialCount).filter { trial in
            AvgColumn.allCases.contains { column in
                guard let arr = samples[column], trial < arr.count else { return false }
                return arr[trial] != nil
            }
        }
    }

    /// 空行を取り除いた、その列の測定値配列を作る
    private func compactedSamples(for column: AvgColumn, keeping trials: [Int]) -> [Int?] {
        let arr = samples[column] ?? []
        return trials.map { $0 < arr.count ? arr[$0] : nil }
    }

    private func saveAndDismiss() {
        commitInputText()
        guard hasAnyValue else { return }

        // 編集で日時を同じ「分」の別記録へ重ねようとしたら、保存せず警告して分をズラすよう促す。
        // 対象はアプリが HealthKit へ書き戻す記録のみ（HK由来は書き戻さないので除外）。
        if let editing = record,
           editing.dataSource != .hkImport, editing.dataSource != .hkModified,
           RecordEditViewModel.hasSameMinuteConflict(
               newDate: dateTime,
               previousDate: editing.dateTime,
               editing: editing,
               context: context
           ) {
            showSameMinuteAlert = true
            return
        }

        // 修正時は同じレコードを更新し、新規時だけレコードを作成する
        let target = record ?? BodyRecord(dateTime: dateTime, dateOpt: dateOpt)
        // 日時を変えた編集では、旧日時のアプリ書込サンプルを HealthKit から消すため、上書き前の日時を控える
        let previousHealthKitDate: Date? = record?.dateTime
        target.dateTime = dateTime
        target.dateOpt = dateOpt
        target.dataSource = record == nil ? .appInput : .appModified

        target.nBpHi_mmHg = 0
        target.nBpLo_mmHg = 0
        target.nPulse_bpm = 0
        target.nWeight_10Kg = 0
        target.nTemp_10c = 0
        target.nBodyFat_10p = 0
        target.nSkMuscle_10p = 0

        for col in AvgColumn.allCases {
            guard let avg = averageValue(enteredValues(for: col)) else { continue }
            switch col {
            case .bpHi:     target.nBpHi_mmHg    = avg
            case .bpLo:     target.nBpLo_mmHg    = avg
            case .pulse:    target.nPulse_bpm    = avg
            case .weight:   target.nWeight_10Kg  = avg
            case .temp:     target.nTemp_10c     = avg
            case .bodyFat:  target.nBodyFat_10p  = avg
            case .skMuscle: target.nSkMuscle_10p = avg
            }
        }

        // 左右は血圧固有。血圧が無い記録には付けない。
        target.bpSide = (target.nBpHi_mmHg > 0 || target.nBpLo_mmHg > 0) ? bpSide : .unknown

        // メモ欄（ダイアル式の記録編集と同じく前後の改行を落として保存する）
        target.sEquipment = equipment.trimmingCharacters(in: .newlines)
        target.sNote1 = note1.trimmingCharacters(in: .newlines)
        target.sNote2 = note2.trimmingCharacters(in: .newlines)
        target.bCaution = caution
        // 身体測定の平均値とは独立した付帯情報として保存する
        target.environmentSnapshot = environment
        // 睡眠は起床時の区分だけに残す
        target.sleepEntry = dateOpt == SleepEntry.dateOpt
            ? sleep.normalized(recordDate: dateTime)
            : SleepEntry()

        // 全列が空の行（＝入力せずに残った試行）は詰めて保存する。
        // 残しても平均には影響しないが、修正時に空行として復元されて紛らわしいため。
        // 一部の列だけ空の行は測定として有効なので残す。
        let keptTrials = nonEmptyTrialIndices()
        target.measurementSampleSet = MeasurementSampleSet(
            bpHi: compactedSamples(for: .bpHi, keeping: keptTrials),
            bpLo: compactedSamples(for: .bpLo, keeping: keptTrials),
            pulse: compactedSamples(for: .pulse, keeping: keptTrials),
            weight: compactedSamples(for: .weight, keeping: keptTrials),
            temp: compactedSamples(for: .temp, keeping: keptTrials),
            bodyFat: compactedSamples(for: .bodyFat, keeping: keptTrials),
            skMuscle: compactedSamples(for: .skMuscle, keeping: keptTrials),
            usesDial: false
        )

        if record == nil {
            context.insert(target)
        }
        do {
            try context.save()
            AppAnalytics.shared.logOperation(
                "measurement_average_sheet_save",
                // 画面上の行数ではなく、実際に測定値が入っていた行数を記録する
                parameters: ["trial_count": keptTrials.count]
            )
            if record == nil { AppAnalytics.shared.logMeasurementAdd(usesDial: false) }
            // 通常記録と同じく HealthKit へ書き戻す（設定が有効な場合）
            if settings.hkEnabled,
               HKSyncDirection(rawValue: settings.hkDirection)?.canWrite == true {
                // 日時を変更した編集では、旧日時のアプリ書込サンプルを HealthKit から削除する。
                // 放置すると後のインポートで旧日時の記録が復活するため、空値クリアで消す。
                if let staleDate = RecordEditViewModel.staleHealthKitDate(
                    previousDate: previousHealthKitDate, newDate: target.dateTime
                ) {
                    HealthKitService.shared.scheduleDelete(at: staleDate)
                }
                HealthKitService.shared.scheduleWrite(
                    HealthKitValues(
                        date: target.dateTime,
                        bpHi: target.nBpHi_mmHg,
                        bpLo: target.nBpLo_mmHg,
                        pulse: target.nPulse_bpm,
                        temp: target.nTemp_10c,
                        weight: target.nWeight_10Kg,
                        bodyFat: target.nBodyFat_10p
                    )
                )
            }
            dismiss()
        } catch {
            // 保存に失敗したら、上書き済みのモデル（target.dateTime など）を巻き戻す。
            // 巻き戻さないと、再保存時に「新日時」が旧日時として取得され、
            // 実際の旧 HealthKit サンプルを削除できなくなる（新規時は挿入も取り消される）。
            context.rollback()
            AppAnalytics.shared.record(
                error: error,
                name: "measurement_average_sheet_save_failed",
                parameters: ["trial_count": trialCount]
            )
        }
    }
}

// MARK: - 血圧の部位（左右）

/// 血圧を測った腕を L・R の2つで選ぶ。
/// 選ばれていない状態が「未指定」。選択中をもう一度押すと解除して未指定へ戻す。
/// 未指定を表す第3の選択肢（旧「・」）は意味が伝わりにくいので置かない
struct BpSideToggle: View {
    @Binding var selection: BpSide
    /// 外枠込みの高さ
    var height: CGFloat = 28
    var isDisabled: Bool = false

    private let style = AZPickerStyle.form

    var body: some View {
        HStack(spacing: 4) {
            option(.left)
            option(.right)
        }
        .padding(2)
        .frame(height: height)
        .background(
            RoundedRectangle(cornerRadius: style.cornerRadius, style: .continuous)
                .fill(style.radioPanelBackground)
        )
        .overlay(
            RoundedRectangle(cornerRadius: style.cornerRadius, style: .continuous)
                .strokeBorder(Color.secondary.opacity(0.12), lineWidth: 1)
        )
        .sensoryFeedback(.selection, trigger: selection)
        .opacity(isDisabled ? 0.5 : 1)
        .disabled(isDisabled)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(Text("record.measurementAvg.bpSideLabel"))
    }

    private func option(_ side: BpSide) -> some View {
        let isSelected = selection == side
        return Button {
            withAnimation(.spring(response: 0.22, dampingFraction: 0.82)) {
                selection = isSelected ? .unknown : side
            }
        } label: {
            Text(side.code)
                // 未選択の文字は不透明度を45％に抑える
                .font(.title3.weight(isSelected ? .heavy : .bold))
                .foregroundStyle(side.badgeColor.opacity(isSelected ? 1 : 0.45))
                .lineLimit(1)
                .minimumScaleFactor(0.6)
                .frame(minWidth: 52, maxHeight: .infinity)
                .background {
                    if isSelected {
                        Capsule(style: .continuous)
                            .fill(side.badgeColor.opacity(0.14))
                            .overlay(
                                Capsule(style: .continuous)
                                    .strokeBorder(side.badgeColor.opacity(0.55), lineWidth: 1)
                            )
                    }
                }
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text(LocalizedStringKey(side == .left ? "bp.side.left" : "bp.side.right")))
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}
