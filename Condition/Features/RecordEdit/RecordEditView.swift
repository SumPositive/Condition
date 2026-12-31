// RecordEditView.swift
// 記録編集画面（旧 E2editTVC 相当）

import SwiftUI
import SwiftData
import AZDial
import HealthKit

/// 入力シート復帰時に記録日時の確認が必要かを判定する
enum ForegroundRecordDateCheck {
    static let threshold: TimeInterval = 30 * 60

    static func needsConfirmation(recordDate: Date, now: Date = Date()) -> Bool {
        threshold <= abs(now.timeIntervalSince(recordDate))
    }
}

/// 記録シートがフォアグラウンドへ戻ったときに呼ぶ。
///
/// シートの scenePhase だけを見ていると、スリープ（画面ロック）から戻ったときに
/// 日時の更新が行われないことがあった。UIApplication の通知で、
/// バックグラウンドへ入ったか、一定時間以上アクティブでなかったあとに戻ったときを拾う。
/// 通知センターを一瞬引き出しただけのような短い中断では呼ばない
private struct ForegroundReturnModifier: ViewModifier {
    /// 非アクティブがこれ以上続いたら、バックグラウンドへ入らなくても復帰として扱う
    static let inactiveThreshold: TimeInterval = 10

    let action: () -> Void
    @State private var resignedAt: Date?
    @State private var didEnterBackground = false

    func body(content: Content) -> some View {
        content
            .onReceive(NotificationCenter.default.publisher(for: UIApplication.willResignActiveNotification)) { _ in
                if resignedAt == nil { resignedAt = Date() }
            }
            .onReceive(NotificationCenter.default.publisher(for: UIApplication.didEnterBackgroundNotification)) { _ in
                didEnterBackground = true
            }
            .onReceive(NotificationCenter.default.publisher(for: UIApplication.didBecomeActiveNotification)) { _ in
                let wasInactiveLong = resignedAt.map {
                    Self.inactiveThreshold <= Date().timeIntervalSince($0)
                } ?? false
                let shouldNotify = didEnterBackground || wasInactiveLong
                resignedAt = nil
                didEnterBackground = false
                if shouldNotify { action() }
            }
    }
}

extension View {
    /// バックグラウンド（スリープを含む）や長めの中断から戻ったときに action を呼ぶ
    func onForegroundReturn(perform action: @escaping () -> Void) -> some View {
        modifier(ForegroundReturnModifier(action: action))
    }
}

/// 新しい測定の入力方式
enum MeasurementEntryStyle: CaseIterable {
    case table, dial

    var titleKey: LocalizedStringKey {
        switch self {
        case .table: return "records.add.style.table"
        case .dial:  return "records.add.style.dial"
        }
    }
}

/// 新しい測定の入力シート。表形式とダイアル式を、シートを閉じずに入れ替える
struct NewMeasurementSheet: View {
    @State private var usesDial: Bool
    private let onModifiedChanged: ((Bool) -> Void)?

    init(startsWithDial: Bool, onModifiedChanged: ((Bool) -> Void)? = nil) {
        _usesDial = State(initialValue: startsWithDial)
        self.onModifiedChanged = onModifiedChanged
    }

    /// 方式を入れ替え、次に測定を追加するときも同じ方式で開けるよう覚えておく
    private func select(_ style: MeasurementEntryStyle) {
        AppSettings.shared.lastSwitchedToDial = style == .dial
        usesDial = style == .dial
    }

    var body: some View {
        if usesDial {
            RecordEditView(
                mode: .addNew,
                onModifiedChanged: onModifiedChanged,
                onSelectEntryStyle: select
            )
        } else {
            MeasurementAverageView(onSelectEntryStyle: select)
        }
    }
}

/// 測定の入力シートのタイトル。表形式とダイアル式で同じ見た目にする
struct MeasurementSheetTitle: View {
    /// 読み上げでは、どのシートかが分かる名前を伝える
    let accessibilityKey: LocalizedStringKey

    var body: some View {
        // アイコンだけでは何のシートか分からないので用途を文字で添える。
        // Label はツールバー内だとアイコンだけに畳まれることがあるので HStack で並べる
        HStack(spacing: 4) {
            Image(systemName: RecordDomain.measurement.addIcon)
                .foregroundStyle(RecordDomain.measurement.addColor)
            Text("records.toolbar.measurement")
        }
        .font(.headline)
        // 文字は通常のラベル色にし（他のシートと揃える）、アイコンだけ追加ボタンと同じ色にする
        .foregroundStyle(Color.primary)
        .lineLimit(1)
        .fixedSize()
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(accessibilityKey))
    }
}

/// 保存ボタンの位置に出す、入力方式のプルダウン。いまの方式の名前を表示する。
/// 保存より目立たないよう細いグレーにする。確定操作の強調が付かないよう、
/// 置き場所も confirmationAction ではなく topBarTrailing にする
struct EntryStylePicker: View {
    let selected: MeasurementEntryStyle
    let onSelect: (MeasurementEntryStyle) -> Void

    var body: some View {
        Menu {
            Picker("records.add.style", selection: Binding(
                get: { selected },
                set: { onSelect($0) }
            )) {
                ForEach(MeasurementEntryStyle.allCases, id: \.self) { style in
                    Text(style.titleKey).tag(style)
                }
            }
        } label: {
            HStack(spacing: 3) {
                Text(selected.titleKey)
                    .font(.subheadline.weight(.light))
                Image(systemName: "chevron.up.chevron.down")
                    .font(.caption2.weight(.light))
            }
            .foregroundStyle(Color.secondary)
            .lineLimit(1)
        }
        .accessibilityLabel(Text("records.add.style"))
        .accessibilityValue(Text(selected.titleKey))
    }
}

struct RecordEditView: View {

    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @Query(
        filter: #Predicate<BodyRecord> { $0.dateTime < bodyRecordGoalDate },
        sort: \BodyRecord.dateTime,
        order: .reverse
    )
    private var recordsForEquipmentHistory: [BodyRecord]
    /// 測定場所・機器の候補プール。履歴が変わったときだけ作り直す
    @State private var equipmentCandidateStore = EquipmentCandidateStore()

    @State private var vm: RecordEditViewModel
    @State private var showDatePicker = false
    @State private var showDeleteAlert = false
    // 編集で日時を同じ「分」の別記録に重ねようとしたときの警告
    @State private var showSameMinuteAlert = false
    // 削除に失敗したレコード（非nilの間はリトライ/キャンセルのアラートを表示）
    @State private var deleteFailedRecord: BodyRecord? = nil
    @State private var isDateOptExpanded = false
    /// 「測定値」の見出しがスクロールで隠れているか。隠れている間は回数の並びを画面の上端に浮かせる
    @State private var isTrialHeaderHidden = false
    @ScaledMetric(relativeTo: .callout) private var scaledTrialCircleSize: CGFloat = 26
    /// 変更破棄の2回目のタップを待っているか
    @State private var isDiscardArmed = false
    /// 変更破棄の確認状態を一定時間後に戻す
    @State private var discardResetTask: Task<Void, Never>?
    /// メモ欄の自動スクロールを最新の対象だけに限定する
    @State private var memoScrollTask: Task<Void, Never>? = nil
    /// ソフトキーボードが表示中か
    @State private var isKeyboardVisible = false
    @State private var showStaleDateAlert = false
    @State private var showSleepSheet = false
    /// 睡眠の自動取得（日時・区分を続けて変えたら前の取得は捨てる）
    @State private var sleepAutoTask: Task<Void, Never>?
    @FocusState private var focusNote1: Bool
    @FocusState private var focusNote2: Bool
    @FocusState private var focusEquipment: Bool
    /// 候補選択直後にIMEが未確定文字を書き戻すのを防ぐ
    @State private var pendingEquipmentSelection: String?

    /// 候補カプセル1行分の高さ
    @ScaledMetric(relativeTo: .body) private var scaledEquipmentCandidateRowHeight: CGFloat = 34

    private let note1AnchorID = "record-note1-anchor"
    private let note2AnchorID = "record-note2-anchor"
    private let equipmentAnchorID = "record-equipment-anchor"

    private var settings: AppSettings { AppSettings.shared }
    private var hkService: HealthKitService { HealthKitService.shared }

    private var hkDirection: HKSyncDirection {
        HKSyncDirection(rawValue: settings.hkDirection) ?? .writeOnly
    }

    private var isNewRecord: Bool {
        if case .addNew = vm.mode { return true }
        return false
    }

    private var isGoalEdit: Bool {
        if case .goalEdit = vm.mode { return true }
        return false
    }

    /// 測定の追加も isModified に含まれる
    private var hasPendingChanges: Bool { vm.isModified }

    /// 何回も測って平均できるか（目標値と、値を直せないヘルスケア由来の記録では出さない）
    private var allowsMultipleTrials: Bool { !isGoalEdit && !vm.valuesLocked }

    private var dateOptCandidates: [DateOpt] {
        // 新規作成では未使用区分を出さず、編集では過去記録の区分を戻せるよう全件表示する
        // いずれもユーザー設定の表示順で並べる
        if case .edit = vm.mode { return settings.orderedDateOpts }
        return settings.orderedDefinedDateOpts
    }

    private var title: LocalizedStringKey {
        switch vm.mode {
        case .addNew:    return "record.new.title"
        case .edit:      return "record.edit.title"
        case .goalEdit:  return "goal.values"
        }
    }

    /// キーボード上に表示する候補の行数
    private static let equipmentCandidateRows = 2
    /// 候補カプセルの行間
    private let equipmentCandidateRowSpacing: CGFloat = 6

    /// 候補プールを作り直すべきかの判定材料（測定場所・機器の並び）
    private var equipmentHistorySignature: [String] {
        recordsForEquipmentHistory.map(\.sEquipment)
    }

    /// 入力語へ前方一致する候補を優先し、部分一致を続ける
    /// （候補プールの集計は履歴変更時のみ。equipmentCandidateStore を参照）
    private var shownEquipmentCandidates: [String] {
        equipmentCandidateStore.shownCandidates(matching: vm.sEquipment)
    }

    /// 候補バーを2行分へ抑える
    private var equipmentCandidateBarHeight: CGFloat {
        let rowHeight = min(scaledEquipmentCandidateRowHeight, 48)
        let rows = CGFloat(Self.equipmentCandidateRows)
        return rowHeight * rows + equipmentCandidateRowSpacing * (rows - 1)
    }

    /// 入力欄を切り替えても変化させないキーボード上の確保高さ
    private var memoInputReservedHeight: CGFloat {
        max(180, equipmentCandidateBarHeight + 16)
    }

    /// キーボード直上へ測定場所・機器の候補をカプセル表示する
    @ViewBuilder private var equipmentCandidateBar: some View {
        GeometryReader { geometry in
            ScrollView(.vertical) {
                AZFlowLayout(
                    spacing: 8,
                    rowSpacing: equipmentCandidateRowSpacing,
                    alignment: .leading,
                    packToFill: true
                ) {
                    ForEach(shownEquipmentCandidates, id: \.self) { candidate in
                        Button {
                            selectEquipmentCandidate(candidate)
                        } label: {
                            equipmentCandidateLabel(
                                candidate,
                                maximumCapsuleWidth: max(0, geometry.size.width - 4)
                            )
                        }
                        .buttonStyle(.plain)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 2)
            }
            .scrollIndicators(.hidden)
            .scrollBounceBehavior(.basedOnSize)
            // 3行目以降をスクロールしてもキーボードを閉じない
            .scrollDismissesKeyboard(.never)
        }
        .frame(height: equipmentCandidateBarHeight)
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(.bar)
        .overlay(alignment: .top) { Divider() }
        // 候補の選択やスクロールでキーボードを閉じない
        .azKeyboardDismissExcluded()
    }

    /// IMEを閉じてから候補値を確定する
    private func selectEquipmentCandidate(_ candidate: String) {
        pendingEquipmentSelection = candidate
        focusEquipment = false
        DispatchQueue.main.async {
            vm.sEquipment = candidate
        }
    }

    /// 入力語へ一致した候補部分を強調する
    private func equipmentCandidateText(_ candidate: String) -> Text {
        let displayCandidate = nonbreakingEquipmentCandidate(candidate)
        let keyword = nonbreakingEquipmentCandidate(
            vm.sEquipment.trimmingCharacters(in: .whitespacesAndNewlines)
        )
        guard !keyword.isEmpty,
              let range = displayCandidate.range(of: keyword, options: .caseInsensitive) else {
            return Text(displayCandidate).foregroundStyle(.primary)
        }
        return Text(displayCandidate[displayCandidate.startIndex..<range.lowerBound]).foregroundStyle(.secondary)
            + Text(displayCandidate[range]).foregroundStyle(.primary).bold()
            + Text(displayCandidate[range.upperBound...]).foregroundStyle(.secondary)
    }

    /// 候補内の空白を改行されない空白へ置き換える
    private func nonbreakingEquipmentCandidate(_ candidate: String) -> String {
        candidate.map { $0.isWhitespace ? "\u{00A0}" : String($0) }.joined()
    }

    /// 自然幅を優先し、画面幅を超える候補だけ末尾を省略する
    private func equipmentCandidateLabel(
        _ candidate: String,
        maximumCapsuleWidth: CGFloat
    ) -> some View {
        // 空白を含む文字列もUIFontで実測して早すぎる省略を防ぐ
        let font = UIFont.systemFont(ofSize: equipmentCandidateFontSize, weight: .bold)
        let displayCandidate = nonbreakingEquipmentCandidate(candidate)
        let textWidth = ceil((displayCandidate as NSString).size(withAttributes: [.font: font]).width)
        let capsuleWidth = min(maximumCapsuleWidth, textWidth + 24)
        return equipmentCandidateText(candidate)
            .lineLimit(1)
            .truncationMode(.tail)
            .frame(width: max(0, capsuleWidth - 24), alignment: .leading)
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
            .background(Capsule().fill(Color(.tertiarySystemFill)))
    }

    /// アプリの文字サイズ設定に対応する候補計測用フォントサイズ
    private var equipmentCandidateFontSize: CGFloat {
        if settings.fontScale.followsSystem {
            return UIFont.preferredFont(forTextStyle: .body).pointSize
        }
        switch settings.fontScale {
        case .system:   return UIFont.preferredFont(forTextStyle: .body).pointSize
        case .standard: return 17
        case .large:    return 23
        case .xLarge:   return 33
        }
    }

    private let onHKImported: ((Int) -> Void)?
    /// 変更状態が変わるたびに呼ばれるコールバック（true=変更あり / false=変更なし or シート消滅）
    private let onModifiedChanged: ((Bool) -> Void)?
    /// 表形式へ切り替える処理（新しい記録のシートだけが渡す）
    private let onSelectEntryStyle: ((MeasurementEntryStyle) -> Void)?
    init(mode: EditMode,
         onHKImported: ((Int) -> Void)? = nil,
         onModifiedChanged: ((Bool) -> Void)? = nil,
         onSelectEntryStyle: ((MeasurementEntryStyle) -> Void)? = nil) {
        _vm = State(initialValue: RecordEditViewModel(mode: mode))
        self.onHKImported = onHKImported
        self.onModifiedChanged = onModifiedChanged
        self.onSelectEntryStyle = onSelectEntryStyle
    }

    /// 記録フォーム本体。body の式が長くなり型チェックが時間内に終わらなくなるため切り出す
    private var recordFormContent: some View {
        Form {
            hkImportSection
            dateSection
            // 各測定項目（体重・血圧・脈拍…）を独立したカード（Section）として並べ、
            // 項目ごとに1セルに見えるようにする。見出しと回数の並びは先頭カードに載せる。
            ForEach(Array(orderedRecordFields.enumerated()), id: \.element.rawValue) { index, kind in
                Section {
                    fieldRow(for: kind)
                } header: {
                    if index == 0 {
                        measurementHeader
                    }
                }
            }
            healthKitSection

            // メモセクション
            Section("record.memo.section") {
                // 測定場所・機器をメモ入力より先に配置する
                // 候補は入力欄ではなくキーボード直上へ表示する
                HStack(spacing: 8) {
                    TextField("record.device", text: $vm.sEquipment)
                        .id(equipmentAnchorID)
                        .focused($focusEquipment)
                        .onChange(of: focusEquipment) { _, isFocused in
                            // 再入力時は候補選択の保留値を解除する
                            if isFocused { pendingEquipmentSelection = nil }
                        }
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .submitLabel(.done)
                        .onSubmit { focusEquipment = false }
                        .onChange(of: vm.sEquipment) { _, newValue in
                            // IMEの遅延書き戻しより候補選択を優先する
                            if let pending = pendingEquipmentSelection {
                                if newValue == pending {
                                    pendingEquipmentSelection = nil
                                } else {
                                    vm.sEquipment = pending
                                }
                                return
                            }
                            // 測定場所・機器は最大100文字へ制限する
                            if 100 < newValue.count {
                                vm.sEquipment = String(newValue.prefix(100))
                                return
                            }
                            // 末尾改行を除去
                            let trimmed = newValue.replacingOccurrences(
                                of: "\n+$", with: "", options: .regularExpression
                            )
                            if trimmed != newValue { vm.sEquipment = trimmed }
                        }

                    // 入力中だけ内容をまとめて消せるようにする
                    if !vm.sEquipment.isEmpty {
                        Button {
                            pendingEquipmentSelection = nil
                            vm.sEquipment = ""
                            focusEquipment = true
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                                .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
                                .foregroundStyle(.secondary)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(Text("action.clear"))
                    }
                }
                AZMemoEditor(placeholder: "record.memo1", text: $vm.sNote1, isFocused: $focusNote1)
                    .id(note1AnchorID)
                AZMemoEditor(placeholder: "record.memo2", text: $vm.sNote2, isFocused: $focusNote2)
                    .id(note2AnchorID)
                Toggle(isOn: $vm.bCaution) {
                    HStack(spacing: 6) {
                        if vm.bCaution {
                            Image(systemName: "flag.fill")
                                .foregroundStyle(.orange)
                        }
                        Text("record.cautionFlag")
                    }
                }
            }

            // 削除ボタン（編集時のみ）
            if case .edit(let record) = vm.mode {
                Section {
                    Button(role: .destructive) {
                        showDeleteAlert = true
                    } label: {
                        Label(
                            "record.delete.button",
                            systemImage: "trash"
                        )
                        .frame(maxWidth: .infinity)
                    }
                }
                .alert(
                    "record.delete.confirm",
                    isPresented: $showDeleteAlert
                ) {
                    Button("action.delete", role: .destructive) {
                        deleteRecord(record)
                    }
                    Button("action.cancel", role: .cancel) {}
                }
            }
        }
    }

    /// フォームと、フォーム全体に掛けるタップ・余白の設定
    private var recordForm: some View {
        recordFormContent
            // 測定項目カード（Section）どうしの間隔を区切り線程度まで詰め、セルが密に並んで見えるようにする
            .listSectionSpacing(2)
            .coordinateSpace(.named(Self.formSpace))
            // 2回目以降は、見出しが隠れるまでスクロールしても回を選べるように上端へ浮かせる
            .overlay(alignment: .top) {
                if isTrialHeaderHidden, allowsMultipleTrials, 1 < vm.trials.count {
                    trialSelector
                        .padding(.horizontal, 12)
                        .padding(.vertical, 4)
                        .background {
                            Capsule()
                                .fill(.regularMaterial)
                                .shadow(color: .black.opacity(0.14), radius: 10, y: 4)
                        }
                        .padding(.top, 4)
                }
            }
            // スクロールでの終了は標準の挙動に任せる（指の動きに追従して閉じる）
            .scrollDismissesKeyboard(.interactively)
            // メモ欄（AZMemoEditor）外のタップは AZMemoEditor 側のウィンドウ監視が閉じる。
            // ここは UITextView を持たない測定場所欄のための保険。
            // 画面全体のタップ検知は、iOS 18 では中のボタン（日時など）のタップを横取りするので、
            // 測定場所欄の入力中だけ有効にする（それ以外は子のジェスチャだけを通す）
            .contentShape(Rectangle())
            .gesture(
                TapGesture().onEnded { dismissMemoFocus() },
                including: focusEquipment ? .all : .subviews
            )
            // 確認中の破棄ボタンは2秒、またはボタン外のタップで通常のキャンセル表示へ戻る。
            // 画面全体の SwiftUI タップ検知は iOS 18 で中のボタン（日時など）を横取りするので、
            // ウィンドウで横取りせずに監視する
            .azOnWindowTap(isActive: isDiscardArmed) { disarmDiscardConfirmation() }
    }

    /// メモ・測定場所の入力中の自動スクロールとキーボード余白。body から切り出して式を分ける
    private func memoInputBehavior<Content: View>(_ content: Content, proxy: ScrollViewProxy) -> some View {
        content
            .onChange(of: vm.sNote1) { _, _ in scrollFocusedMemoIntoView(proxy) }
            .onChange(of: vm.sNote2) { _, _ in scrollFocusedMemoIntoView(proxy) }
            .onChange(of: vm.sEquipment) { _, _ in scrollFocusedMemoIntoView(proxy) }
            .onChange(of: focusNote1) { _, isFocused in if isFocused { scrollMemoIntoView(note1AnchorID, proxy: proxy) } }
            .onChange(of: focusNote2) { _, isFocused in if isFocused { scrollMemoIntoView(note2AnchorID, proxy: proxy) } }
            .onChange(of: focusEquipment) { _, isFocused in
                if isFocused { scrollMemoIntoView(equipmentAnchorID, proxy: proxy, anchor: .top) }
            }
            .safeAreaInset(edge: .bottom) {
                if isKeyboardVisible || isMemoFocused {
                    ZStack(alignment: .bottom) {
                        Color.clear
                        if focusEquipment && !shownEquipmentCandidates.isEmpty {
                            // 確保領域の下端に候補バーを表示する
                            equipmentCandidateBar
                        }
                    }
                    .frame(height: memoInputReservedHeight)
                }
            }
            .onReceive(
                NotificationCenter.default.publisher(for: UIResponder.keyboardWillShowNotification)
            ) { _ in
                isKeyboardVisible = true
            }
            .onReceive(
                NotificationCenter.default.publisher(for: UIResponder.keyboardWillHideNotification)
            ) { _ in
                isKeyboardVisible = false
                // スクロールでの終了は UIKit 側が閉じるため @FocusState が残る。
                // 確保していた下端余白を戻すために、ここで揃える。
                if isMemoFocused { dismissMemoFocus() }
            }
    }

    var body: some View {
        let navContent = NavigationStack {
            ScrollViewReader { proxy in
                memoInputBehavior(recordForm, proxy: proxy)
            }
            // 測定では共通のタイトルを出す。破棄の確認中は表形式と同じくタイトルを隠すので、文字は渡さない
            .navigationTitle(isGoalEdit ? title : "")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                // 表形式と同じタイトルにする（目標値の編集は測定ではないので文字のタイトルのまま）
                if !isDiscardArmed, !isGoalEdit {
                    ToolbarItem(placement: .principal) {
                        // 表形式と同じく測定タイトルの右に画面ヘルプを置く
                        HStack(spacing: 4) {
                            MeasurementSheetTitle(accessibilityKey: title)
                            dialScreenHelp
                        }
                    }
                }
                if !isDiscardArmed {
                    // 新しい記録で何も入力していない間は、保存の代わりに入力方式の選択を出す。
                    // 前回値のまま誤って保存しないよう、同じ値でも一度は操作してもらう（意図した仕様）
                    if let onSelectEntryStyle, !hasPendingChanges {
                        ToolbarItem(placement: .topBarTrailing) {
                            EntryStylePicker(selected: .dial, onSelect: onSelectEntryStyle)
                        }
                    } else {
                        ToolbarItem(placement: .confirmationAction) {
                            Button("action.save") {
                                saveAndDismiss()
                            }
                            .disabled(!vm.isModified && !isNewRecord)
                            .bold()
                            .tint(vm.isModified ? .accentColor : Color(.secondaryLabel))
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
            }
            .sheet(isPresented: $showDatePicker) {
                DatePickerSheet(date: $vm.dateTime) {
                    vm.onDateChanged()
                }
            }
            .sheet(isPresented: $showSleepSheet) {
                SleepEditSheet(entry: vm.sleep, recordDate: vm.dateTime) { updated in
                    if updated != vm.sleep { vm.sleep = updated }
                }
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
                isPresented: Binding(
                    get: { deleteFailedRecord != nil },
                    set: { if !$0 { deleteFailedRecord = nil } }
                ),
                presenting: deleteFailedRecord
            ) { record in
                Button("action.retry") {
                    // アラートを一度確実に閉じてから再削除する。
                    // 非nil→非nil のままだと SwiftUI が再表示をトリガーせず、
                    // 再失敗時にアラートが出ないため、状態をクリアして次サイクルで実行する。
                    deleteFailedRecord = nil
                    Task { @MainActor in deleteRecord(record) }
                }
                Button("action.cancel", role: .cancel) { deleteFailedRecord = nil }
            } message: { _ in
                Text("record.delete.failed.message")
            }
            .onAppear {
                if isNewRecord {
                    vm.loadPreviousValues(context: context)
                    // 新しい記録を開いたときに区分1なら睡眠を自動取得する
                    autoFetchSleepIfNeeded()
                }
                equipmentCandidateStore.refresh(with: recordsForEquipmentHistory)
            }
            // 履歴が変わったときだけ候補プールを作り直す（入力のたびの再集計を避ける）。
            // @Model は同一性で比較されるため、既存記録の測定場所を書き換えただけでは
            // 配列自体は変化しない。中身の並びを見て判定する。
            .onChange(of: equipmentHistorySignature) { _, _ in
                equipmentCandidateStore.refresh(with: recordsForEquipmentHistory)
            }
            // 新規シートがバックグラウンドやスリープから戻り、日時が30分以上ずれていれば確認する。
            // 起動時に記録シートを開く設定で未入力なら、確認せず常に現在日時へ取り直す
            .onForegroundReturn {
                guard isNewRecord else { return }
                if AppSettings.shared.launchAction.opensSheet, !hasPendingChanges {
                    vm.refreshForForeground(context: context)
                } else if ForegroundRecordDateCheck.needsConfirmation(recordDate: vm.dateTime) {
                    showStaleDateAlert = true
                }
            }
            // 区分1になったら、または区分1で日時を変えたら睡眠を自動取得する
            .onChange(of: vm.dateOpt) { _, newValue in
                if newValue == SleepEntry.dateOpt { autoFetchSleepIfNeeded() }
            }
            .onChange(of: vm.dateTime) { _, _ in autoFetchSleepIfNeeded() }
            // isModified は ViewModel の didSet で管理（View 側 onChange 不要）
            .onChange(of: vm.isModified) { _, newValue in onModifiedChanged?(newValue) }
            // 未保存の編集がある間は下スワイプで閉じられないようにする
            .interactiveDismissDisabled(hasPendingChanges)
            .onDisappear {
                memoScrollTask?.cancel()
                discardResetTask?.cancel()
                sleepAutoTask?.cancel()
            }
        }
        // .sheet で提示されるため、AppのdynamicTypeSize環境値が引き継がれないことがある
        // AppSettings から直接フォントスケールを適用して確実に連動させる
        if settings.fontScale.followsSystem {
            navContent
        } else {
            navContent.dynamicTypeSize(settings.fontScale.dynamicTypeSize)
        }
    }

    // MARK: - セクション分割ヘルパー

    private func handleCancelTapped() {
        guard hasPendingChanges else {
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


    /// 設定の順序と非表示設定に従った表示フィールド一覧
    private var orderedRecordFields: [GraphKind] {
        let hidden = Set(settings.hiddenFields)
        return settings.graphPanelOrder
            .compactMap { GraphKind(rawValue: $0) }
            .filter { $0.isRecordField && !hidden.contains($0.rawValue) }
    }

    @ViewBuilder
    // 血圧の上下以外はグラフと同じ項目色を使う
    private func fieldRow(for kind: GraphKind) -> some View {
        switch kind {
        case .bp:
            // 「血圧」を上位グループ見出しにまとめ、その右に測定部位セグメントを置く。
            // 部位（左右）は上下（収縮期・拡張期）共通の属性なので、どちらか一方の
            // 見出しに同居させず、グループ見出し側に載せて「上下共通」を明示する。
            if showsBpSideSegment {
                HStack {
                    // ダイアル式でも測定した腕の選び方を確認できる
                    HelpTitle(titleKey: "metric.bloodPressure.long", helpKey: "guide.arm", symbol: "heart.fill")
                        .font(.callout)
                    Spacer(minLength: 8)
                    bpSideSegment
                }
                .padding(.top, 4)
            }
            dialRow(averageField: .bpHi, title: "metric.systolic.long", value: $vm.nBpHi_mmHg, enabled: $vm.bpHiEnabled, spec: MeasureRange.bpHi, unitKey: "unit.mmHg", stepperStep: 1, color: .bpSystolic, locked: vm.valuesLocked)
            dialRow(averageField: .bpLo, title: "metric.diastolic.long", value: $vm.nBpLo_mmHg, enabled: $vm.bpLoEnabled, spec: MeasureRange.bpLo, unitKey: "unit.mmHg", stepperStep: 1, color: .bpDiastolic, locked: vm.valuesLocked)
        case .pulse:
            dialRow(averageField: .pulse, title: "metric.heartRate", value: $vm.nPulse_bpm, enabled: $vm.pulseEnabled, spec: MeasureRange.pulse, unitKey: "unit.bpm", stepperStep: 1, color: kind.metricColor, locked: vm.valuesLocked)
        case .weight:
            dialRow(averageField: .weight, title: "metric.weight", value: $vm.nWeight_10Kg, enabled: $vm.weightEnabled, spec: MeasureRange.weight, unitKey: "unit.kg", stepperStep: 1, decimals: 1, color: kind.metricColor, locked: vm.valuesLocked)
        case .temp:
            dialRow(averageField: .temp, title: "metric.bodyTemp", value: $vm.nTemp_10c, enabled: $vm.tempEnabled, spec: MeasureRange.temp, unitKey: "unit.celsius", stepperStep: 1, decimals: 1, color: kind.metricColor, locked: vm.valuesLocked)
        case .bodyFat:
            dialRow(averageField: .bodyFat, title: "metric.bodyFat", value: $vm.nBodyFat_10p, enabled: $vm.bodyFatEnabled, spec: MeasureRange.bodyFat, unitKey: "%", stepperStep: 1, decimals: 1, color: kind.metricColor, locked: vm.valuesLocked)
        case .skMuscle:
            dialRow(averageField: .skMuscle, title: "metric.skeletalMuscle", value: $vm.nSkMuscle_10p, enabled: $vm.skMuscleEnabled, spec: MeasureRange.skMuscle, unitKey: "%", stepperStep: 1, decimals: 1, color: kind.metricColor, locked: vm.valuesLocked)
        case .bpAvg, .bmi, .weightChange:
            EmptyView()
        }
    }

    @ViewBuilder
    private var dateSection: some View {
        if case .goalEdit = vm.mode { } else {
            if case .edit = vm.mode, settings.hkEnabled {
                Section {
                    HStack(spacing: 8) {
                        Image(systemName: vm.dataSource.icon)
                            .foregroundStyle(vm.dataSource.color)
                        Text(LocalizedStringKey(vm.dataSource.label))
                            .font(.callout)
                            .foregroundStyle(.secondary)
                    }
                }
            }
            Section {
                dateRow
                    .disabled(vm.isHealthRecord)
                dateOptRow
                // 睡眠は起床時の区分だけで入力する
                if vm.dateOpt == SleepEntry.dateOpt {
                    SleepEntryRow(entry: vm.sleep) { showSleepSheet = true }
                }
            }
        }
    }

    // MARK: - HealthKit 取得ボタン（常に自動連携のため非表示）

    @ViewBuilder
    private var hkImportSection: some View {
        EmptyView()
    }

    private func bulkImportFromHealthKit() {
        vm.isLoadingFromHK = true
        Task {
            defer { vm.isLoadingFromHK = false }
            let cal = AppDateCalendar.gregorian
            let now = Date()
            let oneYearAgo = cal.date(byAdding: .year, value: -1, to: now) ?? now.addingTimeInterval(-365 * 24 * 3600)

            let appSettings = AppSettings.shared
            let hkValues = await HealthKitService.shared.readSamples(
                from: oneYearAgo, to: now,
                hiddenFields: Set(appSettings.hiddenFields)
            )

            // 既存レコードの時刻セット（過去1年、分単位）
            let descriptor = FetchDescriptor<BodyRecord>(
                predicate: #Predicate { $0.dateTime >= oneYearAgo && $0.dateTime < now }
            )
            let existing = (try? context.fetch(descriptor)) ?? []
            func roundToMinute(_ d: Date) -> Date {
                let secs = d.timeIntervalSinceReferenceDate
                return Date(timeIntervalSinceReferenceDate: (secs / 60).rounded(.down) * 60)
            }
            let existingTimes = Set(existing.map { roundToMinute($0.dateTime) })
            var addedCount = 0
            for v in hkValues {
                guard !existingTimes.contains(roundToMinute(v.date)) else { continue }
                let record = BodyRecord(dateTime: v.date, dateOpt: appSettings.resolvedDateOpt(for: v.date))
                record.nBpHi_mmHg   = v.bpHi
                record.nBpLo_mmHg   = v.bpLo
                record.nPulse_bpm   = v.pulse
                record.nTemp_10c    = v.temp
                record.nWeight_10Kg = v.weight
                record.nBodyFat_10p = v.bodyFat
                context.insert(record)
                addedCount += 1
            }
            try? context.save()
            let count = addedCount
            dismiss()
            onHKImported?(count)
        }
    }

    // MARK: - HealthKit セクション（常に自動連携のため非表示）

    @ViewBuilder
    private var healthKitSection: some View {
        EmptyView()
    }

    // MARK: - 日時行

    private var dateRow: some View {
        Button {
            showDatePicker = true
        } label: {
            HStack {
                Text("record.datetime")
                    .foregroundStyle(.primary)
                Spacer()
                // 日時は共通の並びと強弱で表示する
                DateTimeDisplayText(date: vm.dateTime)
                    .foregroundStyle(.primary)
            }
        }
    }

    /// 設定が ON で区分1なら、記録日時の直前の睡眠をヘルスケアから取得して入れる。
    /// 見つからない・失敗したときは何も表示せず、入力中の値を残す
    private func autoFetchSleepIfNeeded() {
        guard settings.sleepAutoFetch, vm.dateOpt == SleepEntry.dateOpt,
              HealthKitService.shared.isAvailable else { return }
        if case .goalEdit = vm.mode { return }
        sleepAutoTask?.cancel()
        let target = vm.dateTime
        sleepAutoTask = Task { @MainActor in
            let result = await HealthKitService.shared.readSleep(before: target)
            // 取得中に日時・区分が変わっていたら反映しない
            guard !Task.isCancelled, target == vm.dateTime, vm.dateOpt == SleepEntry.dateOpt,
                  case .found(let entry) = result else { return }
            vm.applyAutoFetchedSleep(entry.normalized(recordDate: target))
        }
    }

    /// 入力内容を保ったまま記録日時だけを現在へ更新する
    private func useCurrentDateAfterForeground() {
        if !vm.isModified {
            vm.refreshForForeground(context: context)
            return
        }
        vm.dateTime = Date()
        vm.onDateChanged()
    }

    private var dateOptRow: some View {
        ViewThatFits(in: .horizontal) {
            // 1行：ラベル＋ピッカー
            HStack {
                Text("record.category")
                Spacer()
                dateOptPicker
            }
            // 2行：ラベル行 ＋ ピッカー右寄せ行
            VStack(alignment: .leading, spacing: 0) {
                Text("record.category")
                dateOptPicker
                    .frame(maxWidth: .infinity, alignment: .trailing)
            }
        }
    }

    private var dateOptPicker: some View {
        // 区分はメニューではなく共通のドロップダウンPickerで選ぶ
        AZDropdownPicker(
            options: dateOptCandidates,
            selection: $vm.dateOpt,
            isExpanded: $isDateOptExpanded,
            minWidth: 150,
            style: dateOptPickerStyle
        ) { opt in
            HStack(spacing: 6) {
                Image(systemName: opt.icon)
                    .foregroundStyle(opt.color)
                // 色はアイコンだけに付け、名前は読みやすい通常の文字色にする
                Text(opt.isDefined ? opt.displayName : opt.placeholderName)
                    .foregroundStyle(.primary)
            }
        }
    }

    private var dateOptPickerStyle: AZPickerStyle {
        var style = AZPickerStyle.form
        // 区分候補は各区分のカスタム色をそのまま表示する
        style.preservesLabelForegroundStyle = true
        return style
    }

    // MARK: - 血圧の測定箇所（左右）

    /// 左右セグメントを収縮期血圧の見出し右に出すか（目標値編集や血圧OFF時は非表示）
    private var showsBpSideSegment: Bool {
        if case .goalEdit = vm.mode { return false }
        return vm.bpHiEnabled || vm.bpLoEnabled
    }

    /// 収縮期血圧の見出し右に置く [L, R] の切り替え（どちらも選ばなければ未指定）
    private var bpSideSegment: some View {
        BpSideToggle(selection: $vm.bpSide, height: 32, isDisabled: vm.valuesLocked)
    }

    // MARK: - ダイアル行

    // 単一の VStack を返すため @ViewBuilder は付けない（明示 return と併用できないため）
    private func dialRow<TitleAccessory: View>(
        averageField: MeasurementAverageField,
        title: LocalizedStringKey,
        value: Binding<Int>,
        enabled: Binding<Bool>,
        spec: MeasureSpec,
        unitKey: String,
        stepperStep: Int,
        decimals: Int = 0,
        color: Color = .primary,
        locked: Bool = false,
        hasTitleAccessory: Bool = false,
        @ViewBuilder titleAccessory: () -> TitleAccessory = { EmptyView() }
    ) -> some View {
        let accessory = titleAccessory()
        return VStack(alignment: .leading, spacing: 4) {
            if hasTitleAccessory {
                // 見出しの右にアクセサ（血圧測定部位セグメント）を右寄せ配置する行
                VStack(alignment: .leading, spacing: 2) {
                    HStack {
                        Text(title).font(.callout)
                        Spacer(minLength: 8)
                        accessory
                    }
                    rowControls(value: value, enabled: enabled, spec: spec,
                                unit: LocalizedStringKey(unitKey), decimals: decimals, color: color, locked: locked)
                        .frame(maxWidth: .infinity, alignment: .trailing)
                }
            } else {
                ViewThatFits(in: .horizontal) {
                    // 1行：見出し＋値＋単位＋スイッチ
                    HStack {
                        Text(title).font(.callout)
                        Spacer()
                        rowControls(value: value, enabled: enabled, spec: spec,
                                    unit: LocalizedStringKey(unitKey), decimals: decimals, color: color, locked: locked)
                    }
                    // 2行：見出し（左寄せ） ／ 値＋単位＋スイッチ（右寄せ）
                    VStack(alignment: .leading, spacing: 2) {
                        Text(title).font(.callout)
                        rowControls(value: value, enabled: enabled, spec: spec,
                                    unit: LocalizedStringKey(unitKey), decimals: decimals, color: color, locked: locked)
                            .frame(maxWidth: .infinity, alignment: .trailing)
                    }
                }
            }
            if enabled.wrappedValue {
                AZDialView(
                    value: value,
                    min: spec.min,
                    max: spec.max,
                    step: 1,
                    stepperStep: stepperStep,
                    decimals: decimals,
                    style: DialStyle.builtin(id: AppSettings.shared.dialStyle) ?? .shape,
                    tuning: AppSettings.shared.dialTuning
                )
                .disabled(locked)
                // 回ごとに作り直し、前の回で回したダイアルの惰性が別の回の値を変えないようにする
                .id(vm.trials[vm.activeTrial].id)
            }
            if 1 < vm.trials.count {
                averageStatusRow(for: averageField, decimals: decimals, color: color)
            }
        }
        .disabled(locked)
        .padding(.vertical, 4)
    }

    /// ほかの回の値と、入力中の回も含めた平均
    @ViewBuilder
    private func averageStatusRow(
        for field: MeasurementAverageField,
        decimals: Int,
        color: Color
    ) -> some View {
        let trials = vm.currentTrials
        let others = DialTrialLogic.countedIndices(trials).compactMap { index -> (index: Int, value: Int)? in
            guard index != vm.activeTrial,
                  let reading = trials[index].readings[field], reading.isEnabled else { return nil }
            return (index, reading.value)
        }
        let values = DialTrialLogic.values(for: field, in: trials)
        if !others.isEmpty {
            HStack(alignment: .top, spacing: 12) {
                AZFlowLayout(spacing: 12, rowSpacing: 4, alignment: .leading) {
                    ForEach(others, id: \.index) { other in
                        HStack(spacing: 4) {
                            Image(systemName: sampleIconName(other.index + 1))
                            Text(formattedMeasurement(other.value, decimals: decimals))
                        }
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel(Text(trialName(other.index)))
                        .accessibilityValue(Text(formattedMeasurement(other.value, decimals: decimals)))
                    }
                }
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
                // 平均に含める値が2つ以上そろってから出す
                if 2 <= values.count, let average = DialTrialLogic.average(values) {
                    VStack(alignment: .trailing, spacing: 2) {
                        Text(
                            String(
                                format: String(localized: "record.average.resultFormat"),
                                formattedMeasurement(average, decimals: decimals)
                            )
                        )
                        // 平均値は項目色、標準偏差はばらつきの色で表示する
                        .fontWeight(.semibold)
                        .foregroundStyle(color)
                        if 3 <= values.count {
                            HStack(alignment: .firstTextBaseline, spacing: 4) {
                                Text("stat.standardDeviation.short")
                                    .font(.caption)
                                Text(formattedMeasurement(standardDeviation(values), decimals: decimals))
                            }
                            .foregroundStyle(standardDeviationColor(standardDeviation(values), for: field))
                        }
                    }
                    .fixedSize(horizontal: true, vertical: false)
                }
            }
            .font(.callout)
            .monospacedDigit()
            .lineLimit(1)
            .padding(.top, 4)
        }
    }

    /// 値・単位・トグルをまとめた横並びコントロール
    private func rowControls(
        value: Binding<Int>,
        enabled: Binding<Bool>,
        spec: MeasureSpec,
        unit: LocalizedStringKey,
        decimals: Int,
        color: Color,
        locked: Bool
    ) -> some View {
        HStack(spacing: 4) {
            if enabled.wrappedValue {
                // 数値と単位を同じボタン内に入れてタップ領域を拡大
                NumpadValueText(value: value, min: spec.min, max: spec.max,
                                decimals: decimals, color: color, unit: unit,
                                autoCompleteFirstDigit: spec.autoCompleteFirstDigit)
            } else {
                Text("placeholder.none")
                    .font(.title)
                    .foregroundStyle(.tertiary)
            }
            Toggle("", isOn: enabled)
                .labelsHidden()
        }
    }

    // MARK: - 複数回の測定

    nonisolated private static let formSpace = "recordForm"

    /// 文字が大きい設定で5回分を並べても、1行に収まる大きさまでにする
    private var trialCircleSize: CGFloat { min(scaledTrialCircleSize, 32) }

    private func trialName(_ index: Int) -> String {
        String(format: String(localized: "record.trial.format"), index + 1)
    }

    /// 個別ヘルプのある項目を除き、画面上部から順に操作を案内する
    private var dialScreenHelp: some View {
        ScreenHelpButton(title: Text("records.toolbar.measurement"), isInline: true, tight: true) {
            HelpRow("checkmark.circle", "record.dial.help.save")
            if !vm.isHealthRecord {
                HelpRow("calendar", "record.dial.help.date")
            }
            HelpRow("tag", "record.dial.help.category")
            // ヘルスケア由来の記録では変更できない操作を省く
            if !vm.valuesLocked {
                HelpRow("number", "record.dial.help.keypad")
                HelpRow("switch.2", "record.dial.help.toggle")
                HelpRow("dial.medium", "record.dial.help.adjust")
            }
        }
        .buttonStyle(.plain)
    }

    /// 回数の選択と平均の計算方法は「もう1回測る」の右から確認する
    private var trialHelp: some View {
        ScreenHelpButton(title: Text("record.trial.addAnother"), isInline: true, tight: true) {
            // 目的を先に伝え、毎回使う追加と保存を修正や取消より先に案内する
            HelpRow("list.number", "record.trial.help.purpose")
            HelpRow("plus.circle", "record.trial.help.add")
            HelpRow("checkmark.circle", "record.trial.help.save")
            HelpRow("1.circle", "record.trial.help.select")
            HelpRow("trash", "record.trial.help.remove", color: .red)
            HelpRow("chart.bar", "record.trial.help.deviation")
        }
        .buttonStyle(.plain)
    }

    /// 「測定値」の見出しと、回数の並び
    private var measurementHeader: some View {
        HStack(spacing: 4) {
            Text("record.measurements")
            if allowsMultipleTrials {
                Spacer(minLength: 4)
                trialSelector
            }
        }
        .lineLimit(1)
        .minimumScaleFactor(0.7)
        .textCase(nil)
        .onGeometryChange(for: Bool.self) { proxy in
            proxy.frame(in: .named(Self.formSpace)).maxY < 8
        } action: { isHidden in
            withAnimation(.easeInOut(duration: 0.15)) { isTrialHeaderHidden = isHidden }
        }
    }

    /// 測った回の数字と（＋）。数字を押すとその回を直せる
    private var trialSelector: some View {
        HStack(spacing: 4) {
            if 1 < vm.trials.count {
                removeTrialButton
                    .padding(.trailing, 4)
                ForEach(vm.trials.indices, id: \.self) { index in
                    trialButton(index)
                }
            }
            if vm.canAddTrial {
                addTrialButton
            }
            // 上限に達して追加ボタンが消えても回数欄の右に残す
            trialHelp
        }
        // リストの見出しやカプセルの中で、並びごと1つのボタンとして扱われないようにする
        .buttonStyle(.borderless)
    }

    private func trialButton(_ index: Int) -> some View {
        let isActive = index == vm.activeTrial
        return Button {
            vm.selectTrial(index)
        } label: {
            Text(verbatim: "\(index + 1)")
                .font(.system(size: trialCircleSize * 0.55, weight: isActive ? .semibold : .regular))
                .foregroundStyle(isActive ? Color.white : Color.accentColor)
                .frame(width: trialCircleSize, height: trialCircleSize)
                .background {
                    if isActive {
                        Circle().fill(Color.accentColor)
                    } else {
                        Circle().strokeBorder(Color.accentColor.opacity(0.5), lineWidth: 1)
                    }
                }
                .padding(.vertical, 6)
                .contentShape(Rectangle())
        }
        .accessibilityLabel(Text(trialName(index)))
        .accessibilityAddTraits(isActive ? .isSelected : [])
    }

    private var addTrialButton: some View {
        Button {
            withAnimation(.easeInOut(duration: 0.15)) { vm.addTrial() }
            AppAnalytics.shared.logOperation(
                "measurement_average_add",
                parameters: ["next_count": vm.trials.count]
            )
        } label: {
            HStack(spacing: 4) {
                Image(systemName: "plus.circle")
                    .font(.system(size: trialCircleSize * 0.8, weight: .light))
                    .frame(width: trialCircleSize, height: trialCircleSize)
                // 数字が並ぶ2回目以降は（＋）だけで分かるので、文字は1回目だけ添える
                if vm.trials.count == 1 {
                    Text("record.trial.addAnother")
                        .font(.callout)
                }
            }
            .foregroundStyle(Color.accentColor)
            .padding(.vertical, 6)
            .contentShape(Rectangle())
        }
        .accessibilityLabel(Text("record.trial.addAnother"))
    }

    /// 表示中の回を取り消す。誤って押さないよう、（＋）と反対の端に小さく淡く置く
    private var removeTrialButton: some View {
        Button(role: .destructive) {
            withAnimation(.easeInOut(duration: 0.15)) { vm.removeActiveTrial() }
            AppAnalytics.shared.logOperation(
                "measurement_average_undo",
                parameters: ["remaining_count": vm.trials.count]
            )
        } label: {
            Image(systemName: "trash")
                .font(.system(size: trialCircleSize * 0.46))
                .foregroundStyle(Color.red)
                .frame(width: trialCircleSize, height: trialCircleSize)
                .background(Circle().fill(Color.red.opacity(0.1)))
                .padding(.vertical, 6)
                .contentShape(Rectangle())
        }
        .accessibilityLabel(Text("record.trial.remove"))
        .accessibilityValue(Text(trialName(vm.activeTrial)))
    }

    private func sampleIconName(_ index: Int) -> String {
        "\(min(max(index, 1), 5)).circle"
    }

    private func standardDeviation(_ samples: [Int]) -> Int {
        if samples.count < 2 {
            return 0
        }
        let mean = Double(samples.reduce(0, +)) / Double(samples.count)
        let variance = samples.reduce(0.0) { partial, value in
            let diff = Double(value) - mean
            return partial + diff * diff
        } / Double(samples.count)
        return Int(sqrt(variance).rounded())
    }

    private func standardDeviationTolerance(for field: MeasurementAverageField) -> (blue: Int, red: Int) {
        switch field {
        case .bpHi, .bpLo:
            return (blue: 5, red: 10)
        case .pulse:
            return (blue: 5, red: 10)
        case .weight:
            return (blue: 2, red: 5)
        case .temp:
            return (blue: 1, red: 3)
        case .bodyFat, .skMuscle:
            return (blue: 5, red: 15)
        }
    }

    private func standardDeviationColor(_ value: Int, for field: MeasurementAverageField) -> Color {
        let tolerance = standardDeviationTolerance(for: field)
        if value <= tolerance.blue {
            return .blue
        }
        if tolerance.red <= value {
            return .red
        }
        let progress = Double(value - tolerance.blue) / Double(tolerance.red - tolerance.blue)
        return Color(
            red: 0.0 + 1.0 * progress,
            green: 0.48 * (1.0 - progress),
            blue: 1.0 * (1.0 - progress)
        )
    }

    private func formattedMeasurement(_ value: Int, decimals: Int) -> String {
        if decimals == 0 {
            return "\(value)"
        } else {
            let scale = pow(10.0, Double(decimals))
            return String(format: "%.\(decimals)f", Double(value) / scale)
        }
    }

    // MARK: - メモ行スクロール

    private var isMemoFocused: Bool {
        focusNote1 || focusNote2 || focusEquipment
    }

    /// メモ欄のフォーカスとソフトキーボードを閉じる
    private func dismissMemoFocus() {
        memoScrollTask?.cancel()
        focusEquipment = false
        focusNote1 = false
        focusNote2 = false
        UIApplication.shared.sendAction(
            #selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil
        )
    }

    private func scrollFocusedMemoIntoView(_ proxy: ScrollViewProxy) {
        if focusNote1 {
            scrollMemoIntoView(note1AnchorID, proxy: proxy)
        } else if focusNote2 {
            scrollMemoIntoView(note2AnchorID, proxy: proxy)
        } else if focusEquipment {
            scrollMemoIntoView(equipmentAnchorID, proxy: proxy, anchor: .top)
        }
    }

    private func scrollMemoIntoView(_ anchorID: String, proxy: ScrollViewProxy, anchor: UnitPoint = .bottom) {
        memoScrollTask?.cancel()
        // キーボードのレイアウト確定後に最新の入力欄へ1度だけ寄せる
        memoScrollTask = Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(140))
            guard !Task.isCancelled, isFocusedMemoAnchor(anchorID) else { return }
            withAnimation(.easeInOut(duration: 0.18)) {
                proxy.scrollTo(anchorID, anchor: anchor)
            }
        }
    }

    /// 遅延中にフォーカス先が変わっていないか確認する
    private func isFocusedMemoAnchor(_ anchorID: String) -> Bool {
        switch anchorID {
        case equipmentAnchorID: focusEquipment
        case note1AnchorID: focusNote1
        case note2AnchorID: focusNote2
        default: false
        }
    }

    // MARK: - 保存

    private func deleteRecord(_ record: BodyRecord) {
        do {
            try vm.delete(record: record, context: context)
            AppAnalytics.shared.logOperation("record_delete", parameters: ["mode": vm.mode.analyticsName])
            deleteFailedRecord = nil
            dismiss()
        } catch {
            // 失敗時は閉じずにエラーを提示し、リトライ／キャンセルを選べるようにする。
            // ViewModel 側で context はロールバック済みなので、リトライで再削除できる。
            // 技術的な詳細は Analytics のみに送り、画面にはローカライズ済みの案内文だけを見せる。
            AppAnalytics.shared.record(error: error, name: "record_delete_failed", parameters: ["mode": vm.mode.analyticsName])
            deleteFailedRecord = record
        }
    }

    private func saveAndDismiss() {
        // 編集で日時を同じ「分」の別記録へ重ねようとしたら、保存せず警告して分をズラすよう促す
        if vm.hasSameMinuteConflict(context: context) {
            showSameMinuteAlert = true
            return
        }
        do {
            try vm.save(context: context)
            AppAnalytics.shared.logOperation("record_save", parameters: ["mode": vm.mode.analyticsName])
            if isNewRecord { AppAnalytics.shared.logMeasurementAdd(usesDial: true) }
            dismiss()
        } catch {
            AppAnalytics.shared.record(error: error, name: "record_save_failed", parameters: ["mode": vm.mode.analyticsName])
            vm.errorMessage = error.localizedDescription
        }
    }

}

private extension EditMode {
    var analyticsName: String {
        switch self {
        case .addNew: return "add_new"
        case .edit: return "edit"
        case .goalEdit: return "goal_edit"
        }
    }
}

// MARK: - 日付ピッカーシート

struct DatePickerSheet: View {
    @Binding var date: Date
    /// 日時を持たない状態を選べる画面だけが指定する
    let onUnknown: (() -> Void)?
    let onChanged: () -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var contentHeight: CGFloat = 500

    init(
        date: Binding<Date>,
        onUnknown: (() -> Void)? = nil,
        onChanged: @escaping () -> Void
    ) {
        _date = date
        self.onUnknown = onUnknown
        self.onChanged = onChanged
    }

    var body: some View {
        NavigationStack {
            DatePicker(
                "",
                selection: $date,
                in: ...BodyRecord.maxInputDate,
                displayedComponents: [.date, .hourAndMinute]
            )
            .datePickerStyle(.graphical)
            .labelsHidden()
            .padding()
            .onGeometryChange(for: CGFloat.self, of: { $0.size.height }) { h in
                // ナビゲーションバー高さ（inline: 約44）＋セーフエリアを加算
                let safeArea = (UIApplication.shared.connectedScenes
                    .compactMap { ($0 as? UIWindowScene)?.windows.first(where: { $0.isKeyWindow }) }
                    .first?.safeAreaInsets.bottom ?? 0)
                contentHeight = h + 44 + safeArea
            }
            .navigationTitle("record.datetime.select")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItemGroup(placement: .topBarLeading) {
                    // グラフィカルDatePickerの時刻行は安全に組み替えられないため左上へ置く
                    Button("action.now") {
                        date = Date()
                    }
                    if let onUnknown {
                        Button {
                            onUnknown()
                            dismiss()
                        } label: {
                            HStack(spacing: 4) {
                                Image(systemName: "smallcircle.filled.circle")
                                Text("action.unknown")
                            }
                        }
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("action.done") {
                        onChanged()
                        dismiss()
                    }
                }
            }
        }
        .presentationDetents([.height(contentHeight)])
        .presentationDragIndicator(.visible)
        .presentationBackground(Color(.systemBackground))
    }
}

// MARK: - 睡眠（起床時の記録に付ける補助データ）

/// 記録画面に置く補助データ（環境・睡眠）の行。タップで入力シートを開く。
/// 見出しの右の (?) は、入れると何ができるかを説明するヘルプシートを開く
struct RecordAuxRow: View {
    let titleKey: LocalizedStringKey
    let systemImage: String
    let summary: String
    let hasValue: Bool
    let helpKey: LocalizedStringKey
    /// 値の最大行数（環境は項目が多いので2行、睡眠は1行）
    var summaryLineLimit: Int = 2
    /// 値の前に添えるアイコン（メモの注意フラグなど）
    var summarySymbol: String? = nil
    var summarySymbolColor: Color = .secondary
    /// 横に並べる枠として、見出しの下に値を置く形にする（表形式の測定シート）
    var isTile = false
    let action: () -> Void

    var body: some View {
        if isTile { tile } else { row }
    }

    private var tile: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 4) {
                    Image(systemName: systemImage)
                    Text(titleKey)
                        .lineLimit(1)
                        .minimumScaleFactor(0.6)
                }
                .font(.subheadline)
                .foregroundStyle(Color.primary)
                // 右上に重ねるヘルプの分を空ける
                .padding(.trailing, 20)
                HStack(alignment: .firstTextBaseline, spacing: 4) {
                    if let summarySymbol {
                        Image(systemName: summarySymbol)
                            .foregroundStyle(summarySymbolColor)
                    }
                    Text(summary)
                        .foregroundStyle(hasValue ? Color.primary : Color.secondary)
                        .lineLimit(3)
                        .minimumScaleFactor(0.7)
                        .multilineTextAlignment(.leading)
                }
                .font(.caption)
            }
            .padding(8)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background(Color(.secondarySystemBackground))
            .clipShape(RoundedRectangle(cornerRadius: 10))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        // ヘルプのボタンを入力シートのボタンに入れ子にしないよう、上に重ねる
        .overlay(alignment: .topTrailing) {
            InlineHelpButton(helpKey, title: titleKey, symbol: systemImage)
                .padding(2)
        }
    }

    private var row: some View {
        // ヘルプのボタンを入力シートのボタンに入れ子にしないよう、見出しと値を別のボタンにする
        HStack(spacing: 8) {
            Button(action: action) {
                Label(titleKey, systemImage: systemImage)
                    .foregroundStyle(.primary)
                    .fixedSize()
            }
            .buttonStyle(.plain)
            // 入力項目の説明はヘルプの疑問符から開く
            InlineHelpButton(helpKey, title: titleKey, symbol: systemImage)
            Button(action: action) {
                HStack(spacing: 8) {
                    Spacer(minLength: 8)
                    if let summarySymbol {
                        Image(systemName: summarySymbol)
                            .foregroundStyle(summarySymbolColor)
                    }
                    // 指定の行数まで折り返して右端にそろえ、収まらなければ縮小する
                    Text(summary)
                        .foregroundStyle(hasValue ? .primary : .secondary)
                        .font(hasValue ? .callout : .body)
                        .lineLimit(summaryLineLimit)
                        .minimumScaleFactor(summaryLineLimit == 1 ? 0.5 : 0.7)
                        .multilineTextAlignment(.trailing)
                    Image(systemName: "chevron.right")
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(.tertiary)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
    }
}

/// 記録画面に置く睡眠の行
struct SleepEntryRow: View {
    let entry: SleepEntry
    var isTile = false
    let action: () -> Void

    var body: some View {
        RecordAuxRow(
            titleKey: "sleep.title",
            systemImage: "bed.double",
            summary: Self.summary(entry),
            hasValue: entry.hasAnyValue,
            helpKey: "sleep.help",
            // 開始と時間を1行に収め、長いときは縮小する
            summaryLineLimit: 1,
            isTile: isTile,
            action: action
        )
    }

    /// 入力済みの値だけを並べる（例: 22:30〜  7時間30分）
    static func summary(_ entry: SleepEntry) -> String {
        guard entry.hasAnyValue else { return String(localized: "sleep.notEntered") }
        var parts: [String] = []
        if let start = entry.start {
            parts.append(String(format: String(localized: "sleep.startFormat"), SleepEntry.startText(start)))
        }
        if entry.minutes != 0 {
            parts.append(SleepEntry.durationText(entry.minutes))
        }
        return parts.joined(separator: "  ")
    }
}

/// 入眠時刻の選択肢（nil = 未入力）
private struct SleepStartOption: Hashable, Identifiable {
    let date: Date?
    var id: Double { date?.timeIntervalSinceReferenceDate ?? -.infinity }
}

/// 睡眠時間の選択肢（0 = 未入力）
private struct SleepDurationOption: Hashable, Identifiable {
    let minutes: Int
    var id: Int { minutes }
}

/// 入眠時刻と睡眠時間を、30分刻みのプルダウンまたはヘルスケアから入力するシート。
/// 環境シートと同じく、閉じた時点で入力を反映する（破棄は呼び出し元の記録シートで行う）
struct SleepEditSheet: View {
    let recordDate: Date
    let onDone: (SleepEntry) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var draft: SleepEntry
    @State private var isStartExpanded = false
    @State private var isDurationExpanded = false
    @State private var isLoading = false
    /// 取得結果の案内（nil = 未取得）
    @State private var fetchResult: HealthKitService.SleepReadResult?
    /// 内容に合わせたシートの高さ（ナビバーと下部セーフエリアを含む）
    @State private var sheetHeight: CGFloat = 360

    init(entry: SleepEntry, recordDate: Date, onDone: @escaping (SleepEntry) -> Void) {
        self.recordDate = recordDate
        self.onDone = onDone
        // ヘルスケアから取得した刻み外の値はそのまま開き、選択肢に足して表示する
        _draft = State(initialValue: entry.normalized(recordDate: recordDate))
    }

    // 未入力を先頭に置き、選び直しで消せるようにする。
    // ヘルスケアから取得した刻み外の値は、時刻順の位置へ足して選択中として見せる
    private var startOptions: [SleepStartOption] {
        var dates = SleepEntry.startOptions(recordDate: recordDate)
        if let start = draft.start, !dates.contains(start) {
            dates.append(start)
            dates.sort()
        }
        return [SleepStartOption(date: nil)] + dates.map { SleepStartOption(date: $0) }
    }

    private var durationOptions: [SleepDurationOption] {
        var values = SleepEntry.durationOptions
        if draft.minutes != 0, !values.contains(draft.minutes) {
            // 並びは 10時間超 → 長い順 → 不眠。取得値は長さの順の位置へ入れる
            let index = values.firstIndex { $0 != SleepEntry.overMaxMinutes && $0 < draft.minutes }
                ?? values.count
            values.insert(draft.minutes, at: index)
        }
        return [SleepDurationOption(minutes: 0)] + values.map { SleepDurationOption(minutes: $0) }
    }

    private var startSelection: Binding<SleepStartOption> {
        Binding(
            get: { SleepStartOption(date: draft.start) },
            set: { draft.start = $0.date }
        )
    }

    private var durationSelection: Binding<SleepDurationOption> {
        Binding(
            get: { SleepDurationOption(minutes: draft.minutes) },
            set: { draft.minutes = $0.minutes }
        )
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    fetchCell
                    // 1行に収まらない文字サイズでは、値を次の段へ送る
                    AZAdaptiveControlRow {
                        Text("sleep.start")
                    } control: {
                        startPicker
                    }
                    AZAdaptiveControlRow {
                        Text("sleep.duration")
                    } control: {
                        durationPicker
                    }
                }
            }
            // 中身の高さ＋上下の余白（ナビバー・セーフエリア）をシートの高さにする。
            // 取得結果の案内文で行数が変わっても追従する
            .onScrollGeometryChange(for: CGFloat.self) { geometry in
                // 中身が並ぶ前の余白だけの高さは使わない。使うと、本来の高さが初期値と同じとき低いまま戻らない
                guard 0 < geometry.contentSize.height else { return 0 }
                return geometry.contentSize.height + geometry.contentInsets.top + geometry.contentInsets.bottom
            } action: { _, height in
                if 0 < height { sheetHeight = height }
            }
            // これより大きいと1行に数文字しか入らず、かえって読みにくい（環境シートと同じ上限）
            .dynamicTypeSize(...DynamicTypeSize.accessibility3)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .principal) {
                    HStack(spacing: 2) {
                        HStack(spacing: 4) {
                            // 記録画面の睡眠行と共通のアイコンで表示する
                            Image(systemName: "bed.double")
                            Text("sleep.title")
                        }
                        .font(.headline)
                        // シートのタイトルは通常のラベル色にする（他のシートと揃える）
                        .foregroundStyle(Color.primary)
                        .lineLimit(1)
                        .fixedSize()
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel(Text("sleep.title"))
                        InlineHelpButton("sleep.help", title: "sleep.title", symbol: "bed.double")
                    }
                }
                ToolbarItem(placement: .topBarLeading) {
                    // 環境シートと同じ下向き矢印で閉じる。反映は onDisappear に任せ、スワイプで閉じた場合と揃える
                    Button {
                        dismiss()
                    } label: {
                        Image(systemName: "chevron.down")
                    }
                    .accessibilityLabel(Text("action.close"))
                }
            }
        }
        // 中身に合わせた高さで開く（文字が大きく収まらないときは画面の高さまで）
        .presentationDetents([.height(sheetHeight)])
        .presentationDragIndicator(.visible)
        // 下の記録画面と区別できるよう、夜の藍色を淡く混ぜる
        .presentationBackground(Color.azTintedSheetBackground(.systemIndigo))
        // 閉じ方によらず入力を反映する（閉じるボタン・スワイプのどちらでも同じ）
        .onDisappear { onDone(draft.normalized(recordDate: recordDate)) }
        // .sheet では App の dynamicTypeSize が届かないことがあるため明示する
        .azAppFontScale()
    }

    /// 自動取得の設定。ON にしたときは、その場でも取得して許可の確認と結果を見せる
    private var autoFetchBinding: Binding<Bool> {
        Binding(
            get: { AppSettings.shared.sleepAutoFetch },
            set: { isOn in
                AppSettings.shared.sleepAutoFetch = isOn
                if isOn { fetchFromHealthKit() }
            }
        )
    }

    // MARK: プルダウン

    /// 候補一覧の文字も、シート本体と同じ上限で止める
    private static let pickerStyle: AZPickerStyle = {
        var style = AZPickerStyle.form
        style.dropdownPopoverDynamicTypeRange = .xSmall ... .accessibility3
        return style
    }()

    private var startPicker: some View {
        AZDropdownPicker(
            options: startOptions,
            selection: startSelection,
            isExpanded: $isStartExpanded,
            minWidth: 130,
            style: Self.pickerStyle,
            accessibilityID: "sleep.startPicker",
            // 未入力のときは8時間前を中央に見せる
            initialScrollID: draft.start == nil
                ? SleepStartOption(date: SleepEntry.startFocus(recordDate: recordDate)).id
                : nil
        ) { option in
            Text(option.date.map(startLabel) ?? String(localized: "sleep.notEntered"))
                .monospacedDigit()
        }
    }

    /// 日付の変わり目だけ「前日 23:30」「今日 0:00」と添え、どちらの日か分かるようにする
    private func startLabel(_ date: Date) -> String {
        let time = SleepEntry.startText(date)
        let todayStart = AppDateCalendar.gregorian.startOfDay(for: recordDate)
        if date == todayStart {
            return String(format: String(localized: "sleep.start.todayFormat"), time)
        }
        if date == todayStart.addingTimeInterval(-TimeInterval(SleepEntry.stepMinutes * 60)) {
            return String(format: String(localized: "sleep.start.previousDayFormat"), time)
        }
        return time
    }

    private var durationPicker: some View {
        AZDropdownPicker(
            options: durationOptions,
            selection: durationSelection,
            isExpanded: $isDurationExpanded,
            minWidth: 130,
            style: Self.pickerStyle,
            accessibilityID: "sleep.durationPicker",
            // 未入力のときは6時間を中央に見せる
            initialScrollID: draft.minutes == 0 ? SleepEntry.durationFocusMinutes : nil
        ) { option in
            Text(SleepEntry.durationText(option.minutes))
                .monospacedDigit()
        }
    }

    // MARK: ヘルスケアから取得

    /// 取得結果の案内（取得する前は出さない。説明はヘルプで読める）
    private var fetchMessageKey: LocalizedStringKey? {
        switch fetchResult {
        case .found:    return "sleep.fetch.found"
        case .notFound: return "sleep.fetch.notFound"
        case .failed:   return "sleep.fetch.failed"
        case nil:       return nil
        }
    }

    /// 最後の取得で睡眠データを得られなかったか
    private var didFailToFetch: Bool {
        switch fetchResult {
        case .notFound, .failed: return true
        default:                 return false
        }
    }

    /// 取得ボタンを出すか。自動取得がオンで値も入っていれば要らない。
    /// 自動取得は新しい記録でだけ働くので、値が空のときや取得できなかったときは出す
    private var showsFetchButton: Bool {
        !AppSettings.shared.sleepAutoFetch || didFailToFetch
            || draft.start == nil || draft.minutes == 0
    }

    /// 取得ボタンと自動取得のスイッチ。環境シートの屋外と同じく、値の先頭に1つのセルとして置く
    private var fetchCell: some View {
        VStack(alignment: .leading, spacing: 6) {
            if showsFetchButton {
                fetchButton
            }
            if let fetchMessageKey {
                Text(fetchMessageKey)
                    .font(.footnote)
                    .foregroundStyle(didFailToFetch ? .orange : .secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 6) {
                    autoFetchProgress
                    Spacer(minLength: 8)
                    // ボタンに添える設定なので、見出しとスイッチを右端に寄せる
                    Toggle("environment.autoFetch", isOn: autoFetchBinding)
                        .fixedSize()
                }
                // 1行に収まらないときは、見出しを折り返してスイッチを行の中に残す
                HStack(spacing: 6) {
                    autoFetchProgress
                    Toggle("environment.autoFetch", isOn: autoFetchBinding)
                }
            }
            .disabled(!HealthKitService.shared.isAvailable)
            .font(.subheadline)
            .padding(.top, showsFetchButton ? 4 : 0)
        }
        .padding(.vertical, 4)
    }

    /// ボタンを隠している間は、取得中であることをスイッチの行で示す
    @ViewBuilder
    private var autoFetchProgress: some View {
        if isLoading, !showsFetchButton { ProgressView() }
    }

    private var fetchButton: some View {
        Button {
            fetchFromHealthKit()
        } label: {
            HStack(spacing: 8) {
                if isLoading {
                    ProgressView().tint(.white)
                } else {
                    Image(systemName: "heart.text.square")
                }
                Text("sleep.fetch")
                    .fontWeight(.semibold)
            }
            // 環境シートの取得ボタンと同じく、収まらない文字は折り返す
            .multilineTextAlignment(.center)
            .fixedSize(horizontal: false, vertical: true)
            .dynamicTypeSize(...DynamicTypeSize.accessibility1)
            .foregroundStyle(.white)
            .padding(.vertical, 11)
            .padding(.horizontal, 12)
            .frame(maxWidth: .infinity)
            .background(HealthKitService.shared.isAvailable ? Color.accentColor : .gray)
            // 1行ならカプセルに見え、折り返しても角が文字に掛からない丸み
            .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
        }
        .buttonStyle(.plain)
        .disabled(isLoading || !HealthKitService.shared.isAvailable)
    }

    private func fetchFromHealthKit() {
        isLoading = true
        Task { @MainActor in
            defer { isLoading = false }
            let result = await HealthKitService.shared.readSleep(before: recordDate)
            fetchResult = result
            // 見つかったときだけ取得値のまま置き換え（30分刻みにしない）、見つからなければ入力中の値を残す
            var found = 0
            if case .found(let entry) = result {
                draft = entry.normalized(recordDate: recordDate)
                found = 1
            }
            AppAnalytics.shared.logOperation("sleep_fetch", parameters: ["found": found])
        }
    }
}
