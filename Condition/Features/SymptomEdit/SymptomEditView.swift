// SymptomEditView.swift
// 症状メモの記録シート（新規・編集）

import SwiftUI
import SwiftData

struct SymptomEditView: View {

    var onModifiedChanged: ((Bool) -> Void)? = nil

    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @State private var vm: SymptomEditViewModel
    @State private var showSymptomPicker = false
    @State private var showMedicinePicker = false
    @State private var showTriggerPicker = false
    /// 変更破棄の2回目のタップを待っているか
    @State private var isDiscardArmed = false
    /// 変更破棄の確認状態を一定時間後に戻す
    @State private var discardResetTask: Task<Void, Never>?
    @State private var showEnvironmentSheet = false
    @State private var showStartPicker = false
    @State private var showEndPicker = false
    @State private var showStaleDateAlert = false
    /// 保存後に同時発生した2件目を記録するかの確認
    @State private var showContinueAlert = false
    @FocusState private var noteFocused: Bool

    private var settings: AppSettings { AppSettings.shared }

    init(mode: SymptomEditViewModel.Mode, onModifiedChanged: ((Bool) -> Void)? = nil) {
        self.onModifiedChanged = onModifiedChanged
        _vm = State(initialValue: SymptomEditViewModel(mode: mode))
    }

    var body: some View {
        NavigationStack {
            Form {
                dateSection
                symptomSection
                noteSection
                if isEditingRecord {
                    continuationSection
                }
            }
            // これより大きいと、日時やタグが1行に数文字しか入らない
            .dynamicTypeSize(...DynamicTypeSize.accessibility3)
            // 確認中の破棄ボタンは2秒、またはボタン外のタップで通常のキャンセル表示へ戻る。
            // 画面全体の SwiftUI タップ検知は iOS 18 で中のボタン（日時など）を横取りするので、
            // ウィンドウで横取りせずに監視する
            .azOnWindowTap(isActive: isDiscardArmed) { disarmDiscardConfirmation() }
            // メモを打ったあと下へスクロールしたらキーボードを引き下げる。
            // 複数行入力なので、指の動きに追従する .interactively にする
            // （測定シートのメモ欄と同じ扱い）
            .scrollDismissesKeyboard(.interactively)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                if !isDiscardArmed {
                    ToolbarItem(placement: .principal) {
                        // Label はツールバー内だとアイコンだけに畳まれることがあるので、
                        // HStack で並べて必ずアイコンと文字の両方を出す
                        HStack(spacing: 4) {
                            Image(systemName: RecordDomain.symptom.addIcon)
                                .foregroundStyle(RecordDomain.symptom.addColor)
                            Text("symptom.edit.title")
                        }
                        .font(.headline)
                        // 文字は通常のラベル色にし（他のシートと揃える）、アイコンだけ追加ボタンと同じ色にする
                        .foregroundStyle(Color.primary)
                        .lineLimit(1)
                        .fixedSize()
                        // アイコンと文字が別々に読み上げられないよう1つにまとめる
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel(Text("symptom.edit.title"))
                    }
                }
                ToolbarItem(placement: .topBarLeading) {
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
                    ToolbarItem(placement: .topBarTrailing) {
                        Button("action.save") { saveAndDismiss() }
                            .disabled(!vm.canSave)
                            .fontWeight(.semibold)
                    }
                }
            }
            .sheet(isPresented: $showSymptomPicker) {
                SymptomPickerSheet(
                    kind: .symptom,
                    selectedIDs: vm.symptomID.isEmpty ? [] : [vm.symptomID]
                ) { id in
                    addToTagList(id: id, kind: .symptom)
                    vm.symptomID = id
                }
            }
            .sheet(isPresented: $showMedicinePicker) {
                SymptomPickerSheet(
                    kind: .medicine,
                    selectedIDs: Set(vm.medicineIDs)
                ) { id in
                    addToTagList(id: id, kind: .medicine)
                    // シートが唯一の選択場所になったので、もう一度押したら外せるようにする
                    vm.toggleMedicine(id)
                }
            }
            .sheet(isPresented: $showTriggerPicker) {
                SymptomPickerSheet(
                    kind: .trigger,
                    selectedIDs: Set(vm.triggerIDs)
                ) { id in
                    addToTagList(id: id, kind: .trigger)
                    vm.toggleTrigger(id)
                }
            }
            .sheet(isPresented: $showStartPicker) {
                DatePickerSheet(date: Binding(
                    get: { vm.startAt }, set: { vm.startAt = $0 }
                )) {
                    // 開始を遅らせて終了より後になったら終了も合わせる
                    if vm.progressState == .completedKnown, vm.endAt < vm.startAt {
                        vm.endAt = vm.startAt
                    }
                }
            }
            .sheet(isPresented: $showEndPicker) {
                DatePickerSheet(date: Binding(
                    get: { vm.endAt }, set: { vm.endAt = $0 }
                ), onUnknown: {
                    vm.setEndDateUnknown()
                }) {
                    vm.setEndDateKnown()
                }
            }
            .sheet(isPresented: $showEnvironmentSheet) {
                EnvironmentEditView(
                    snapshot: vm.environment,
                    recordDate: vm.startAt
                ) { updated in
                    // 環境シートは閉じるたびに結果を返すので、開いただけでも
                    // ここが呼ばれる。値が変わっていなければ代入しない
                    // （代入すると markModified が走り、キャンセル時に
                    // 変更取り消しの確認が表示されてしまう）
                    if updated != vm.environment { vm.environment = updated }
                }
            }
            .alert("record.datetime.stale.title", isPresented: $showStaleDateAlert) {
                Button("record.datetime.stale.useNow") { useCurrentDateAfterForeground() }
                Button("record.datetime.stale.keep", role: .cancel) {}
            } message: {
                Text("record.datetime.stale.message")
            }
            .alert("symptom.continue.title", isPresented: $showContinueAlert) {
                Button("symptom.continue.addAnother") { prepareContinuation() }
                Button("action.close", role: .cancel) { dismiss() }
            } message: {
                Text("symptom.continue.message")
            }
            // 未保存の変更があるときはスワイプで閉じさせない
            .interactiveDismissDisabled(vm.isModified)
            .onChange(of: vm.isModified) { _, newValue in onModifiedChanged?(newValue) }
            .onDisappear { discardResetTask?.cancel() }
            // 新規シートがバックグラウンドやスリープから戻り、日時が30分以上ずれていれば確認する。
            // 起動時に記録シートを開く設定で未入力なら、確認せず常に現在日時へ取り直す
            .onForegroundReturn {
                guard isNewRecord else { return }
                if AppSettings.shared.launchAction.opensSheet, !vm.isModified {
                    vm.refreshForForeground()
                } else if ForegroundRecordDateCheck.needsConfirmation(recordDate: vm.startAt) {
                    showStaleDateAlert = true
                }
            }
        }
        // .sheet では App の dynamicTypeSize が届かないことがあるため明示する
        .azAppFontScale()
    }

    // MARK: - 日時

    private var isNewRecord: Bool {
        if case .addNew = vm.mode { return true }
        return false
    }

    private var isEditingRecord: Bool {
        if case .edit = vm.mode { return true }
        return false
    }

    /// 発症日時を現在へ更新し、必要なら終息日時も合わせる
    private func useCurrentDateAfterForeground() {
        let now = Date()
        vm.startAt = now
        if vm.progressState == .completedKnown, vm.endAt < now {
            vm.endAt = now
        }
    }

    private var dateSection: some View {
        Section {
            // 大きな文字では日時を次の段へ送り、省略されないようにする
            AZAdaptiveControlRow {
                Text("symptom.startAt")
            } control: {
                // 開いたまま時間が経っても気づけるよう、1分ごとに現在時刻とのずれを見直す
                TimelineView(.periodic(from: .now, by: 60)) { context in
                    // 新しい記録の発症日時が現在から30分以上ずれていたらオレンジで知らせる（測定シートと同じ）
                    let isStale = isNewRecord
                        && ForegroundRecordDateCheck.needsConfirmation(recordDate: vm.startAt, now: context.date)
                    dateButton(date: vm.startAt, isStale: isStale) { showStartPicker = true }
                }
            }

            // 終息の有無を従来どおりスイッチで選び、日時不明はカレンダーから指定する
            if vm.hasEnded {
                AZAdaptiveControlRow {
                    endedToggle
                } control: {
                    endDateButton
                }
            } else {
                endedToggle
            }

            if vm.hasInvalidRange {
                Label("symptom.error.endBeforeStart", systemImage: "exclamationmark.triangle.fill")
                    .font(.footnote)
                    .foregroundStyle(.red)
            }

            environmentRow
        }
    }

    private var endedToggle: some View {
        HStack(spacing: 8) {
            // 終息後も日時不明の指定方法を確認できるようにする
            HelpTitle(titleKey: "symptom.progress.finished", helpKey: "symptom.help.ended")
            Toggle("", isOn: Binding(
                get: { vm.hasEnded },
                set: { vm.setHasEnded($0) }
            ))
            .labelsHidden()
        }
    }

    @ViewBuilder
    private var endDateButton: some View {
        if vm.progressState == .completedUnknown {
            Button { showEndPicker = true } label: {
                HStack(spacing: 4) {
                    Image(systemName: "smallcircle.filled.circle")
                    Text("action.unknown")
                }
            }
        } else {
            dateButton(date: vm.endAt) { showEndPicker = true }
        }
    }

    /// アイコンの幅を日時へ譲り、発症・終息日時を読みやすく表示する
    private func dateButton(date: Date, isStale: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            // 日時は測定シートと同じ共通の並びと強弱で表示する
            DateTimeDisplayText(date: date)
                .font(.body)
                .lineLimit(1)
                .minimumScaleFactor(0.6)
        }
        .tint(isStale ? .orange : .accentColor)
    }


    // MARK: - 症状・程度・対処

    /// 症状とその程度、直前の状況、とった対処は一続きの入力なので1つのセクションに収める。
    /// 見出しは行のラベルと同じ語になってしまうため置かない
    private var symptomSection: some View {
        Section {
            // 選択済みのものだけを出し、選び直しはシートで行う。
            // 記録画面にも候補を並べると、シートと二段構えになって
            // 「どちらで選ぶのか」が分かりにくかった
            selectionRow(
                title: "symptom.section.symptom",
                chips: selectedSymptomChips,
                help: "guide.symptom"
            ) {
                showSymptomPicker = true
            }

            // 程度は症状に付く値なので同じセクションに置く。
            // 既定の minOptionWidth(96) は4択だと折り返すが、実際に要る幅は
            // 最長の「中くらい」でも約92pt なので下げて1行に収める
            AZAdaptiveRadioRow(
                options: SymptomSeverity.selectableCases,
                selection: Binding(
                    get: { vm.severity },
                    set: { vm.severity = $0 }
                ),
                minOptionWidth: 56,
                horizontalPadding: 10,
                optionSpacing: 2
            ) {
                HelpTitle(titleKey: "symptom.severity", helpKey: "guide.severity")
                    .font(.subheadline)
            } label: { level in
                Text(LocalizedStringKey(level.labelKey))
            }

            // 発症の手前にあった状況は、対処より時間的に前なので上に置く
            // 空欄は未選択とし、思い当たらない場合も通常のタグとして選ぶ
            selectionRow(
                title: "symptom.section.trigger",
                chips: selectedTriggerChips,
                emptyKey: "trigger.select.unselected",
                help: "symptom.help.trigger"
            ) {
                showTriggerPicker = true
            }

            selectionRow(
                title: "symptom.section.remedy",
                chips: selectedMedicineChips,
                help: "symptom.help.remedy"
            ) {
                showMedicinePicker = true
            }
        }
    }

    /// 選択中の症状。1件だけなので0個か1個になる。
    /// 症状ごとに色を変えると、程度の色（強い＝赤など）と紛らわしく、他の画面とも合わないので、
    /// 種類の色（症状＝オレンジ系）に統一する（SymptomTagKind.chipColor）
    private var selectedSymptomChips: [(id: String, title: String, color: Color)] {
        guard !vm.symptomID.isEmpty else { return [] }
        let tag = settings.symptomTags.tag(for: vm.symptomID) ?? SymptomTag(id: vm.symptomID)
        return [(tag.id, tag.symptomDisplayName, SymptomTagKind.symptom.chipColor)]
    }

    /// 選択中の対処。記録に入っている順（選んだ順）で出す
    private var selectedMedicineChips: [(id: String, title: String, color: Color)] {
        vm.medicineIDs.map { id in
            let tag = settings.medicineTags.tag(for: id) ?? SymptomTag(id: id)
            return (id, tag.medicineDisplayName, SymptomTagKind.medicine.chipColor)
        }
    }

    /// 選択中の直前の状況。記録に入っている順（選んだ順）で出す。
    /// 症状・対処と見分けられるよう、種類の色（直前の状況＝紫系）にする
    private var selectedTriggerChips: [(id: String, title: String, color: Color)] {
        vm.triggerIDs.map { id in
            let tag = settings.triggerTags.tag(for: id) ?? SymptomTag(id: id)
            // 「思い当たらない」も選んだ後は、他の状況と同じ紫にそろえる
            return (id, tag.triggerDisplayName, SymptomTagKind.trigger.chipColor)
        }
    }

    // MARK: - 選択行

    /// 「見出し ＋ (?) ＋ 選択済みのタグ ＋ ＞」の1セル。タップでシートを開く。
    /// タグは表示専用（解除もシート側で行う）なので、セル全体で開く。
    /// Button で包むと中の (?) のタップが親に吸われるため、環境の行と同じく onTapGesture にする
    private func selectionRow(
        title: LocalizedStringKey,
        chips: [(id: String, title: String, color: Color)],
        emptyKey: LocalizedStringKey = "symptom.select.empty",
        help: LocalizedStringKey,
        action: @escaping () -> Void
    ) -> some View {
        HStack(alignment: .center, spacing: 8) {
            // 一番長いタグが見出しの横に収まらなければ、タグを次の段へ送る
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .center, spacing: 8) {
                    // 1行に置けるときは見出しも「未選択」も折り返さない
                    selectionTitle(title, help: help)
                        .fixedSize()
                    Spacer(minLength: 4)
                    selectionValue(chips: chips, emptyKey: emptyKey)
                        .fixedSize(horizontal: chips.isEmpty, vertical: false)
                }
                VStack(alignment: .leading, spacing: 6) {
                    selectionTitle(title, help: help)
                    selectionValue(chips: chips, emptyKey: emptyKey)
                        .frame(maxWidth: .infinity, alignment: .trailing)
                }
            }
            Image(systemName: "chevron.right")
                .font(.footnote.weight(.semibold))
                .foregroundStyle(.tertiary)
        }
        .contentShape(Rectangle())
        .onTapGesture(perform: action)
        .accessibilityElement(children: .contain)
        .accessibilityAddTraits(.isButton)
        .padding(.vertical, 2)
        .azFullWidthRow()
    }

    private func selectionTitle(_ title: LocalizedStringKey, help: LocalizedStringKey) -> some View {
        HStack(spacing: 8) {
            Text(title)
                .foregroundStyle(Color.primary)
            InlineHelpButton(help, title: title, tight: true)
        }
    }

    @ViewBuilder
    private func selectionValue(
        chips: [(id: String, title: String, color: Color)], emptyKey: LocalizedStringKey
    ) -> some View {
        if chips.isEmpty {
            Text(emptyKey)
                .font(.callout)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.trailing)
        } else {
            // 選択済みは右寄せで折り返す。多いと縦に伸びるが、
            // 省略するより「何を選んだか」が分かるほうを優先する
            FlowLayout(spacing: 6, alignment: .trailing, idealFitsWidestItem: true) {
                ForEach(chips, id: \.id) { chip in
                    Text(chip.title)
                        .font(.callout.weight(.semibold))
                        .foregroundStyle(.white)
                        .modifier(SymptomChipFrame(background: chip.color, horizontalPadding: 12, verticalPadding: 6))
                }
            }
        }
    }

    // MARK: - メモ

    private var noteSection: some View {
        Section {
            AZMemoEditor(
                placeholder: "symptom.note.placeholder",
                // 上限は定数から埋める（文言と実装がずれないようにする）
                placeholderText: String(
                    format: String(localized: "symptom.note.placeholder"),
                    SymptomLimits.noteMaxLength
                ),
                text: Binding(
                    get: { vm.note },
                    // 保存時に黙って切ると打った文と違うものが残るので、入力の時点で止める
                    set: { vm.note = String($0.prefix(SymptomLimits.noteMaxLength)) }
                ),
                isFocused: $noteFocused
            )
            // 上限が近いときだけ残り文字数を出す（常時出すと邪魔になる）
            if vm.note.count >= SymptomLimits.noteMaxLength - 30 {
                Text(String(
                    format: String(localized: "symptom.note.remaining"),
                    SymptomLimits.noteMaxLength - vm.note.count
                ))
                .font(.caption)
                .foregroundStyle(vm.note.count >= SymptomLimits.noteMaxLength ? .orange : .secondary)
                .frame(maxWidth: .infinity, alignment: .trailing)
            }
        } header: {
            Text("symptom.section.note")
        }
    }

    /// 編集中の記録と同時に出た別の症状を追加する導線
    private var continuationSection: some View {
        Section {
            Button {
                saveAndContinue()
            } label: {
                Label("symptom.continue.addAnother", systemImage: "plus.circle")
                    .frame(maxWidth: .infinity, alignment: .center)
            }
            .disabled(!vm.canSave)
        } footer: {
            Text("symptom.continue.editHelp")
        }
    }

    // MARK: - 環境（天候・室内・端末気圧）

    /// 中身は測定記録と共用の環境シートに置く。
    /// 記録画面には現在の要約と、開くためのボタンだけを出す。
    /// 発症・終息と同じ「その時の状況」なので日時セクションに並べる
    private var environmentRow: some View {
        HStack(spacing: 8) {
            // 要約が見出しの横に収まらなければ次の段へ送り、省略せずに見せる
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 8) {
                    // 1行に置けるときは見出しを縮めない（縮むと「…」に省略されることがある）
                    environmentHeading
                        .fixedSize()
                    Spacer(minLength: 4)
                    environmentSummaryText
                        .fixedSize()
                }
                VStack(alignment: .leading, spacing: 4) {
                    environmentHeading
                    environmentSummaryText
                        .multilineTextAlignment(.trailing)
                        .frame(maxWidth: .infinity, alignment: .trailing)
                }
            }
            Image(systemName: "chevron.right")
                .font(.footnote.weight(.semibold))
                .foregroundStyle(.tertiary)
        }
        // ラベルや余白を含めた行全体で開けるようにする。
        // Button で包まず onTapGesture にするのは、中にある (?) の
        // タップを親へ吸わせないため（Button なら (?) が先に受け取る）
        .contentShape(Rectangle())
        .onTapGesture { showEnvironmentSheet = true }
        .azFullWidthRow()
    }

    private var environmentHeading: some View {
        // Label は大きな文字で見出しがアイコンの下へ折り返すので、HStack で並びを固定する
        HStack(spacing: 8) {
            // 測定画面・環境シートと共通のアイコンを添える
            Image(systemName: "thermometer.sun")
                .foregroundStyle(Color.accentColor)
                .accessibilityHidden(true)
            Text("environment.title")
                .lineLimit(1)
                .minimumScaleFactor(0.6)
            // ヘルプは Button の中に入れるとタップが親に吸われるので外に出す
            InlineHelpButton("symptom.help.environment", title: "environment.title", tight: true)
        }
    }

    private var environmentSummaryText: some View {
        Text(environmentSummary)
            .font(.footnote)
            .foregroundStyle(.secondary)
    }

    /// ボタンに出す要約。未入力なら促す文言にする
    private var environmentSummary: String {
        let snapshot = vm.environment
        var parts: [String] = []
        // 0℃は有効値なので、値ではなく入力有無フラグで判定する
        if snapshot.isTempSet {
            parts.append(String(format: "%.1f℃", Double(snapshot.temp_10c) / 10))
        }
        if snapshot.pressure_10hpa > 0 {
            parts.append(String(format: "%.0fhPa", Double(snapshot.pressure_10hpa) / 10))
        }
        if snapshot.isIndoorTempSet {
            parts.append(String(
                format: String(localized: "environment.summary.indoor"),
                Double(snapshot.indoorTemp_10c) / 10
            ))
        }
        return parts.isEmpty ? String(localized: "environment.summary.empty")
            : parts.map(Self.keptTogether).joined(separator: "  ")
    }

    /// 折り返しで「室内」と値の間が分かれないよう、改行しない空白と結合文字でつなぐ
    private static func keptTogether(_ text: String) -> String {
        var result = text.replacingOccurrences(of: " ", with: "\u{00A0}")
        if let index = result.firstIndex(where: \.isNumber), index != result.startIndex {
            result.insert("\u{2060}", at: index)
        }
        return result
    }

    // MARK: - キャンセル

    /// 未変更ならそのまま閉じ、変更がある場合だけ確認する
    private func handleCancelTapped() {
        guard vm.isModified else {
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


    // MARK: - 保存

    private func saveAndDismiss() {
        guard vm.save(in: context) != nil else { return }
        onModifiedChanged?(false)
        // 編集時は従来どおり閉じ、新規時だけ同時に出た症状を追加できるようにする
        if isNewRecord {
            showContinueAlert = true
        } else {
            dismiss()
        }
    }

    /// 編集内容を保存してから、同時発生した症状の入力へ移る
    private func saveAndContinue() {
        guard vm.save(in: context) != nil else { return }
        onModifiedChanged?(false)
        prepareContinuation()
    }

    /// 1件目と同時に出た症状の入力へ切り替える
    private func prepareContinuation() {
        noteFocused = false
        vm = vm.makeContinuation()
        onModifiedChanged?(false)
    }

    /// 辞書から選ばれたタグをタグリストへ入れる
    private func addToTagList(id: String, kind: SymptomTagKind) {
        var list = kind.tagList
        list.add(id: id)
        kind.tagList = list
    }
}
