// RecordListView.swift
// 記録一覧画面（旧 E2listTVC 相当）

import SwiftUI
import SwiftData
import UIKit

struct RecordListView: View {

    @Environment(\.modelContext) private var context
    @Environment(\.scenePhase) private var scenePhase
    @Query(
        filter: #Predicate<BodyRecord> { $0.dateTime < bodyRecordGoalDate },
        sort: \BodyRecord.dateTime,
        order: .reverse
    )
    private var allRecords: [BodyRecord]

    @Query(sort: \SymptomRecord.startAt, order: .reverse)
    private var allSymptomRecords: [SymptomRecord]

    /// 利用プランで表示できる記録。一覧・絞り込み・書き出しはこちらを使う
    private var records: [BodyRecord] { allRecords.visible(from: UsagePlanStore.shared.cutoff) }
    private var symptomRecords: [SymptomRecord] { allSymptomRecords.visible(from: UsagePlanStore.shared.cutoff) }

    /// プランで隠れている記録の件数
    private var hiddenRecordCount: Int {
        guard UsagePlanStore.shared.cutoff != nil else { return 0 }
        return allRecords.count + allSymptomRecords.count - records.count - symptomRecords.count
    }
    @State private var showUsagePlans = false

    @State private var editTarget: BodyRecord? = nil
    @State private var symptomEditTarget: SymptomRecord? = nil
    @State private var showExportSheet = false
    /// 編集シートに未保存の変更がある場合 true
    @State private var editHasUnsavedChanges = false

    @State private var toastMessage: String? = nil
    @State private var showHKTimeoutAlert = false
    /// 区分フィルター（nil = 全区分表示）
    @State private var categoryFilter: DateOpt? = nil
    /// 症状フィルター（nil = 全症状表示）。症状ID
    @State private var symptomFilter: String? = nil

    private var settings: AppSettings { AppSettings.shared }
    private var hkService: HealthKitService { HealthKitService.shared }

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    /// 一覧の表示幅。列の詰め方を決めるために測る
    @State private var listWidth: CGFloat = 0
    // 横移動で一覧全体の抽出や並べ替えをやり直さないよう、列だけで位置を共有する
    @State private var columnScroll = RecordColumnScroll()
    @State private var today = Date()

    /// 見出し・測定の行・症状の行で共通の列の寸法
    private var columnMetrics: RecordColumnMetrics {
        RecordColumnMetrics(typeSize: dynamicTypeSize, visibleKinds: visibleRecordKinds, listWidth: listWidth)
    }

    /// 表示中の全項目がちょうど収まる幅。
    /// 列は文字サイズに合わせて広がるので、固定値ではなく実際の列幅から毎回組み立てる。
    private var recordTableWidth: CGFloat {
        // 測定項目が少ないと一覧ごと細くなり、症状の行（症状名・程度・経過）まで窮屈になるので、
        // 下限を設ける。iPhone の最大幅に合わせ、iPhone では常に画面幅いっぱいに広がる
        let metrics = RecordColumnMetrics(typeSize: dynamicTypeSize, visibleKinds: visibleRecordKinds, listWidth: 0)
        return max(metrics.fullWidth(of: visibleRecordKinds), Self.minimumRecordTableWidth)
    }

    /// 一覧の最小幅。iPhone の最大の画面幅（Pro Max の 440pt）。iPad ではこの幅で中央に置く
    private static let minimumRecordTableWidth: CGFloat = 440

    // MARK: - 可視フィールドにデータがあるレコードのみ抽出
    /// 区分フィルターのみ適用した記録（可視フィールド有無では絞らない）。
    /// 一覧の絞り込みとエクスポート対象を共通化する。
    private var categoryFilteredRecords: [BodyRecord] {
        categoryFilter.map { filter in records.filter { $0.dateOpt == filter } } ?? records
    }

    private var visibleRecords: [BodyRecord] {
        let kinds = visibleRecordKinds
        // 区分フィルター（選択時のみ該当区分に絞り込む）
        let base = categoryFilteredRecords
        guard !kinds.isEmpty else { return base }
        return base.filter { r in
            kinds.contains { kind in
                switch kind {
                case .bp:       return r.nBpHi_mmHg > 0 || r.nBpLo_mmHg > 0
                case .pulse:    return r.nPulse_bpm > 0
                case .temp:     return r.nTemp_10c > 0
                case .weight:   return r.nWeight_10Kg > 0
                case .bodyFat:  return r.nBodyFat_10p > 0
                case .skMuscle: return r.nSkMuscle_10p > 0
                default:        return false
                }
            }
        }
    }

    /// 測定・症状のどちらも記録が無いか。書き出しボタンの無効判定に使う
    private var hasNoRecords: Bool {
        records.isEmpty && symptomRecords.isEmpty
    }

    /// 既存の利用者か（隠れている記録も数える）。初回だけ決める既定値の判定に使う
    private var isExistingUser: Bool {
        !allRecords.isEmpty || !allSymptomRecords.isEmpty
    }

    // MARK: - 症状記録

    /// 絞り込み後の症状記録。区分フィルターは測定側の概念なので症状には掛けない
    private var visibleSymptomRecords: [SymptomRecord] {
        guard settings.recordDomain.includesSymptom else { return [] }
        guard let symptomFilter else { return symptomRecords }
        return symptomRecords.filter { $0.sSymptomID == symptomFilter }
    }

    /// 絞り込みに出す症状。記録がある症状を件数の多い順に並べる
    private var filterSymptomIDs: [String] {
        let counts = symptomRecords.reduce(into: [String: Int]()) { counts, record in
            guard !record.sSymptomID.isEmpty else { return }
            counts[record.sSymptomID, default: 0] += 1
        }
        return counts.keys.sorted { lhs, rhs in
            let l = counts[lhs, default: 0]
            let r = counts[rhs, default: 0]
            if l != r { return r < l }
            return symptomName(lhs).localizedStandardCompare(symptomName(rhs)) == .orderedAscending
        }
    }

    private func symptomName(_ id: String) -> String {
        (settings.symptomTags.tag(for: id) ?? SymptomTag(id: id)).symptomDisplayName
    }

    /// 測定と症状を1つの時系列へ混ぜた行。
    /// 3月11日を開いたときに「血圧 152/94」と「頭痛・強い」が並ぶことが本機能の価値なので、
    /// 既定（すべて）では分けずに並べる
    private var visibleRows: [RecordListRow] {
        let measurementRows = settings.recordDomain.includesMeasurement
            ? visibleRecords.map { RecordListRow.measurement($0) }
            : []
        let symptomRows = visibleSymptomRecords.map { RecordListRow.symptom($0) }
        return (measurementRows + symptomRows).sorted { $0.sortDate > $1.sortDate }
    }

    // MARK: - セクション分割（年月ごと）
    private var sections: [(yearMonth: Int, rows: [RecordListRow])] {
        var dict: [Int: [RecordListRow]] = [:]
        for row in visibleRows {
            dict[row.yearMonth, default: []].append(row)
        }
        return dict
            .sorted { $0.key > $1.key }
            .map { (yearMonth: $0.key, rows: $0.value) }
    }

    var body: some View {
        NavigationStack {
            Group {
                if visibleRows.isEmpty {
                    // 空状態は表ではないので、一般的な本文幅で中央に置く
                    ContentUnavailableView(
                        "records.empty.title",
                        systemImage: "heart.text.square",
                        description: Text("records.empty.message")
                    )
                    .azReadableWidth()
                    .safeAreaInset(edge: .bottom) {
                        hiddenRecordsNotice.padding()
                    }
                } else {
                    // iPad などの広い画面で表を全幅に伸ばすと列が散って読みにくいので、
                    // 全項目がちょうど収まる幅に絞って中央に置く。
                    // 幅は文字サイズに追従するので、どの設定でも列が切れない
                    listContent
                        .azReadableWidth(recordTableWidth)
                }
            }
            // 余った左右はグループ背景で埋め、中央の列を一枚の面として見せる
            .background(Color(uiColor: .systemGroupedBackground))
            // ヘッダはタイトルを持たず、中央にアプリ名を控えめに表示する
            .navigationTitle("")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .principal) {
                    // 「記録」の代わりにアプリ名を小さく薄く表示し、その下にヘルプを添える。
                    recordTitle
                }
                ToolbarItemGroup(placement: .topBarLeading) {
                    Button { showExportSheet = true } label: {
                        ToolbarButtonLabel(
                            systemImage: "square.and.arrow.up",
                            captionKey: "records.toolbar.export"
                        )
                        // 他のツールバーボタンと同じアクセント色にそろえる。
                        // 記録が無いときは disabled の灰色を活かしたいので、そのときだけ既定に戻す
                        .foregroundStyle(hasNoRecords ? AnyShapeStyle(.tertiary) : AnyShapeStyle(Color.blue))
                    }
                    // 症状だけを記録している場合も書き出せるよう、両方が空のときだけ無効にする
                    .disabled(hasNoRecords)
                    categoryFilterMenu
                }
                ToolbarItemGroup(placement: .topBarTrailing) {
                    demoButton
                    newSymptomButton
                    newMeasurementButton
                }
            }
            // 日をまたいだときと復帰時に今日の強調を更新する
            .onReceive(NotificationCenter.default.publisher(for: .NSCalendarDayChanged)) { _ in
                today = Date()
            }
            .onChange(of: scenePhase) { _, phase in
                if phase == .active {
                    today = Date()
                    Task { await autoImportFromHealthKitIfNeeded() }
                }
            }
            .onAppear {
                // 重複チェック前に作られた「花粉症」などのユーザー追加タグを辞書へ寄せる（初回のみ）
                SymptomTagMigration.runIfNeeded(context: context)
                // 区分の既定を見直した版で、既存の利用者の区分名が変わらないよう旧既定を固定する（初回のみ）
                settings.freezeLegacyDateOptDefaultsIfNeeded(hasRecords: isExistingUser)
                // 期間の同期を足した版で、既存の利用者の各ページの期間が変わらないよう同期 OFF で始める（初回のみ）
                settings.applyAnalysisPeriodSyncDefaultIfNeeded(hasRecords: isExistingUser)
                // 方式を選ぶまでは、既存の利用者はダイアル式、新規インストールは表形式で始める（初回のみ）
                settings.applyDialRecordEntryDefaultIfNeeded(hasRecords: isExistingUser)
                if hkService.needsAutoImport {
                    hkService.needsAutoImport = false
                    Task { await autoImportFromHealthKitIfNeeded() }
                }
            }
            .sheet(item: $editTarget,
                   onDismiss: { editHasUnsavedChanges = false }) { record in
                editRecordSheet(record: record)
            }
            .sheet(item: $symptomEditTarget) { record in
                SymptomEditView(mode: .edit(record))
            }
            .sheet(isPresented: $showUsagePlans) { UsagePlanSheet() }
            .sheet(isPresented: $showExportSheet) {
                // 書き出しも一覧の絞り込み（種別・区分・症状）どおりにする
                ExportSheetView(
                    records: settings.recordDomain.includesMeasurement ? categoryFilteredRecords : [],
                    symptoms: visibleSymptomRecords,
                    visibleKinds: visibleRecordKinds,
                    domain: settings.recordDomain,
                    categoryName: categoryFilter?.displayName,
                    symptomName: symptomFilter.map { symptomName($0) }
                )
            }
            // 新規の複数回測定（表形式）シートは ConditionApp のルートレベルで
            // settings.showMeasurementAvgSheet により呈示する（起動時アクションと共通）。
            .overlay(alignment: .bottom) {
                if let msg = toastMessage {
                    HKToastView(message: msg)
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                        .padding(.bottom, 24)
                }
            }
            .overlay(alignment: .center) {
                if !hkService.importProgress.isEmpty && hkService.lastAutoImportAt == nil {
                    HKProgressView(message: hkService.importProgress)
                        .transition(.opacity)
                }
            }
            .animation(.easeInOut(duration: 0.3), value: toastMessage)
            .animation(.easeInOut(duration: 0.3), value: hkService.importProgress)
            // 区分の外観変更時だけ一覧を作り直す
            // 症状タグの使用順更新では作り直さず、編集前のスクロール位置を維持する
            .id(settings.dateOptAppearanceRevision)
            .onChange(of: hkService.importTimedOut) { _, timedOut in
                if timedOut { showHKTimeoutAlert = true }
            }
            .alert(
                "health.error.title",
                isPresented: $showHKTimeoutAlert
            ) {
                Button("action.ok") { hkService.importTimedOut = false }
            } message: {
                Text("health.pleaseCheckThatHealthIsFunctioning")
            }
        }
    }

    // MARK: - シートコンテンツ（型検査の負荷分散のため body 外に切り出す）

    private enum NewRecordSheetKind {
        case measurement
        case symptom
        case dial
    }

    /// 測定の入力を始めるボタン。
    /// 測定シートで最後に選んだ方式を直接開く
    private var newMeasurementButton: some View {
        Button {
            presentNewRecordSheet(settings.opensDialFromRecordList ? .dial : .measurement)
        } label: {
            ToolbarButtonLabel(
                systemImage: RecordDomain.measurement.addIcon,
                captionKey: "records.toolbar.measurement"
            )
            .foregroundStyle(RecordDomain.measurement.addColor)
        }
    }

    /// 症状シートを直接開くボタン
    private var newSymptomButton: some View {
        Button {
            presentNewRecordSheet(.symptom)
        } label: {
            ToolbarButtonLabel(
                systemImage: RecordDomain.symptom.addIcon,
                captionKey: "records.toolbar.symptom"
            )
            .foregroundStyle(RecordDomain.symptom.addColor)
        }
    }

    /// 起動時アクションと共通のルートシートを開く
    private func presentNewRecordSheet(_ kind: NewRecordSheetKind) {
        switch kind {
        case .measurement:
            reopenSheetIfNeeded(\.showMeasurementAvgSheet)
        case .symptom:
            reopenSheetIfNeeded(\.showSymptomSheet)
        case .dial:
            reopenSheetIfNeeded(\.showNewRecordSheet)
        }
    }

    /// 状態が残っている場合も一度下ろして確実にシートを開く
    private func reopenSheetIfNeeded(_ keyPath: ReferenceWritableKeyPath<AppSettings, Bool>) {
        if settings[keyPath: keyPath] {
            settings[keyPath: keyPath] = false
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) {
                settings[keyPath: keyPath] = true
            }
        } else {
            settings[keyPath: keyPath] = true
        }
    }

    @ViewBuilder
    private func editRecordSheet(record: BodyRecord) -> some View {
        if let set = record.measurementSampleSet, !set.opensInDial {
            // 表形式で保存した記録は表形式で、ダイアル式で保存した記録はダイアル式で修正する
            MeasurementAverageView(record: record)
        } else {
            RecordEditView(
                mode: .edit(record),
                onModifiedChanged: { editHasUnsavedChanges = $0 }
            )
        }
    }

    // MARK: - 区分フィルター

    /// 種別で絞り込むメニュー。「測定」「症状」は右へ展開するサブメニューにし、
    /// 測定なら区分、症状なら症状名まで1回の操作で選べるようにする。
    /// 選んだ種別と絞り込みは、サブメニュー見出しの2行目にも出す
    @ViewBuilder
    private var categoryFilterMenu: some View {
        Menu {
            // 「すべて」は展開先が無いので、チェックを出せる Toggle で置く
            Toggle(isOn: Binding(
                get: { settings.recordDomain == .all },
                set: { if $0 { selectFilter(domain: .all) } }
            )) {
                Label(
                    NSLocalizedString(RecordDomain.all.labelKey, comment: ""),
                    systemImage: RecordDomain.all.icon
                )
            }

            Menu {
                Picker("filter.category.title", selection: measurementFilterSelection) {
                    Text("filter.category.all").tag(FilterSelection.all)
                    ForEach(settings.orderedDefinedDateOpts, id: \.self) { opt in
                        Label {
                            Text(opt.displayName)
                        } icon: {
                            Image(systemName: opt.icon)
                        }
                        .tag(FilterSelection.item(String(opt.rawValue)))
                    }
                }
            } label: {
                Label {
                    Text(LocalizedStringKey(RecordDomain.measurement.labelKey))
                    if settings.recordDomain == .measurement {
                        Text(categoryFilter?.displayName ?? String(localized: "filter.category.all"))
                    }
                } icon: {
                    RecordDomain.measurement.menuIcon
                }
            }

            Menu {
                Picker("filter.symptom.title", selection: symptomFilterSelection) {
                    Text("filter.symptom.all").tag(FilterSelection.all)
                    ForEach(filterSymptomIDs, id: \.self) { id in
                        Text(symptomName(id)).tag(FilterSelection.item(id))
                    }
                }
            } label: {
                Label {
                    Text(LocalizedStringKey(RecordDomain.symptom.labelKey))
                    if settings.recordDomain == .symptom {
                        Text(symptomFilter.map { symptomName($0) } ?? String(localized: "filter.symptom.all"))
                    }
                } icon: {
                    RecordDomain.symptom.menuIcon
                }
            }
        } label: {
            // フィルター有効時は塗りつぶしアイコンで状態を伝える
            ToolbarButtonLabel(
                systemImage: isFilterActive
                    ? "line.3.horizontal.decrease.circle.fill"
                    : "line.3.horizontal.decrease.circle",
                captionKey: "records.toolbar.filter"
            )
            .foregroundStyle(Color.blue)
        }
    }

    /// サブメニュー内の選択肢。選んでいない種別のサブメニューには
    /// チェックを出さないよう、どの選択肢とも一致しない .none を返す
    private enum FilterSelection: Hashable {
        case none
        case all
        case item(String)
    }

    private var measurementFilterSelection: Binding<FilterSelection> {
        Binding(
            get: {
                guard settings.recordDomain == .measurement else { return .none }
                return categoryFilter.map { .item(String($0.rawValue)) } ?? .all
            },
            set: { selection in
                switch selection {
                case .none: return
                case .all: selectFilter(domain: .measurement)
                case .item(let raw):
                    selectFilter(domain: .measurement, category: Int(raw).flatMap(DateOpt.init(rawValue:)))
                }
            }
        )
    }

    private var symptomFilterSelection: Binding<FilterSelection> {
        Binding(
            get: {
                guard settings.recordDomain == .symptom else { return .none }
                return symptomFilter.map { .item($0) } ?? .all
            },
            set: { selection in
                switch selection {
                case .none: return
                case .all: selectFilter(domain: .symptom)
                case .item(let id): selectFilter(domain: .symptom, symptom: id)
                }
            }
        )
    }

    /// 種別と絞り込みをまとめて切り替える。別の種別の絞り込みは残さない
    private func selectFilter(domain: RecordDomain, category: DateOpt? = nil, symptom: String? = nil) {
        settings.recordDomain = domain
        categoryFilter = category
        symptomFilter = symptom
    }

    /// 絞り込みが効いているか（種別・区分・症状のいずれか）
    private var isFilterActive: Bool {
        categoryFilter != nil || symptomFilter != nil || settings.recordDomain != .all
    }

    // MARK: - リスト

    // 実際のツールバーと同じ記号で記録操作を案内する
    private var recordTitle: some View {
        ScreenTitleWithHelp(
            title: Text("app.name")
                .font(.system(size: 15))
                .foregroundStyle(.secondary),
            helpTitle: Text("tab.records"),
            placesHelpBelow: true
        ) {
            // 見出しはシートのタイトルと重なるので付けない。
            // 説明は画面の左上から右下へ、目に入る順に並べる
            Section {
                HelpRow("square.and.arrow.up", "guide.exportScope")
                HelpRow("line.3.horizontal.decrease.circle", "help.record.filter")
                HelpRow(RecordDomain.symptom.addIcon, "help.record.symptom", color: RecordDomain.symptom.addColor)
                HelpRow(RecordDomain.measurement.addIcon, "help.record.measurement")
                HelpRow("hand.tap", "help.record.rest")
            }
            Section("settings.analysis") {
                ForEach(AnalysisPage.allCases) { page in
                    Label(page.displayTitle(in: settings.analysisLayout), systemImage: page.tabSymbol)
                }
                HelpRow("chart.bar", "analysis.page.help")
            }
        }
    }

    private var visibleRecordKinds: [GraphKind] {
        let hidden = Set(settings.hiddenFields)
        return settings.graphPanelOrder
            .compactMap { GraphKind(rawValue: $0) }
            .filter { $0.isRecordField && !hidden.contains($0.rawValue) }
    }

    /// プランで隠れている記録があるときだけ、一覧の末尾で知らせる
    @ViewBuilder
    private var hiddenRecordsNotice: some View {
        let count = hiddenRecordCount
        if 0 < count {
            HiddenRecordsNotice(count: count) { showUsagePlans = true }
        }
    }

    private var listContent: some View {
        // 行ごとに計算し直さないよう、ここで一度だけ求めて渡す
        let metrics = columnMetrics
        let calendar = AppDateCalendar.gregorian
        return VStack(spacing: 0) {
            RecordColumnHeader(visibleKinds: visibleRecordKinds, metrics: metrics)
                .padding(.horizontal, 16)
                .padding(.vertical, 3)
                .background(.bar)
            Divider()
            List {
                ForEach(sections, id: \.yearMonth) { section in
                    Section(header: RecordSectionHeader(yearMonth: section.yearMonth)
                        // 見出しの上下の既定余白を外し、列見出しのすぐ下から月を出す
                        .listRowInsets(EdgeInsets(top: 0, leading: 16, bottom: 0, trailing: 16))) {
                        // 絞り込み後の測定と症状を通して、同じ日の先頭だけに日付を出す
                        ForEach(Array(section.rows.enumerated()), id: \.element.id) { index, row in
                            let startsDay = index == 0 || !calendar.isDate(
                                row.sortDate, inSameDayAs: section.rows[index - 1].sortDate
                            )
                            listRow(row, metrics: metrics, showsDay: startsDay)
                                .overlay(alignment: .top) {
                                    if startsDay && 0 < index {
                                        Rectangle()
                                            .fill(Color.secondary.opacity(0.4))
                                            .frame(height: 1)
                                            .offset(y: -1)
                                            .allowsHitTesting(false)
                                    }
                                }
                                .listRowInsets(EdgeInsets(top: 1, leading: 16, bottom: 1, trailing: 16))
                        }
                        .onDelete { offsets in
                            deleteRows(in: section.rows, offsets: offsets)
                        }
                    }
                }
                hiddenRecordsNotice
                    .padding(.vertical, 8)
                    .listRowSeparator(.hidden)
            }
            .listStyle(.plain)
            // 列見出しと最初の月見出しの間に空く既定の余白を詰める
            .contentMargins(.top, 0, for: .scrollContent)
            .environment(\.defaultMinListHeaderHeight, 0)
        }
        .environment(columnScroll)
        // 画面幅や表示項目が変わったら、先頭の列から表示し直す
        .onChange(of: metrics) { columnScroll.reset() }
        .onChange(of: visibleRecordKinds) { columnScroll.reset() }
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { listWidth = $0 }
    }

    /// シミュレータ限定のデモデータ投入ボタン。
    /// ツールバーの式に直接置くと型チェックが重くなりすぎるので切り出す
    @ViewBuilder
    private var demoButton: some View {
        // DemoDataGenerator 自体が #if DEBUG なので、条件を揃えておかないと
        // Release のシミュレータ構成でビルドが通らない
        #if DEBUG && targetEnvironment(simulator)
        // fastlane snapshot の撮影中は、App Store のスクリーンショットに写らないよう出さない
        if !SnapshotSeed.isActive,
           !settings.hkDisabledByDemo
            || !allSymptomRecords.contains(where: { $0.sWeatherSourceURL == "vitalin-demo://symptoms" }) {
            Button {
                do {
                    // 旧Demo利用中なら測定記録を作り直さず、症状サンプルだけ補う
                    if settings.hkDisabledByDemo {
                        try DemoDataGenerator.generateSymptoms(in: context)
                        try context.save()
                    } else {
                        try DemoDataGenerator.generate(in: context)
                    }
                    AppSettings.shared.hkDisabledByDemo = true
                    AppSettings.shared.hkEnabled = false
                    toastMessage = String(localized: "demo.addedOneYear")
                } catch {
                    context.rollback()
                    toastMessage = String(localized: "analysis.demoFailed")
                }
                DispatchQueue.main.asyncAfter(deadline: .now() + 3) {
                    toastMessage = nil
                }
            } label: {
                Text("action.demo")
            }
            .tint(.orange)
        }
        #endif
    }

    // MARK: - 行

    @ViewBuilder
    private func listRow(_ row: RecordListRow, metrics: RecordColumnMetrics, showsDay: Bool) -> some View {
        switch row {
        case .measurement(let record):
            RecordRowView(record: record, visibleKinds: visibleRecordKinds, metrics: metrics,
                          showsDay: showsDay, today: today, hkEnabled: settings.hkEnabled)
                .contentShape(Rectangle())
                .onTapGesture { editTarget = record }
        case .symptom(let record):
            SymptomRowView(record: record, metrics: metrics, showsDay: showsDay, today: today) { state in
                setSymptomProgress(record, state: state)
            }
                .contentShape(Rectangle())
                .onTapGesture { symptomEditTarget = record }
        }
    }

    /// 一覧から3種類の症状状態を切り替える
    private func setSymptomProgress(_ record: SymptomRecord, state: SymptomProgressState) {
        record.progressState = state
        if record.dataSource == .appInput { record.dataSource = .appModified }
        do {
            try context.save()
        } catch {
            context.rollback()
            AppAnalytics.shared.record(error: error, name: "symptom_progress_save_failed")
        }
    }

    // MARK: - HealthKit 自動インポート

    private func autoImportFromHealthKitIfNeeded() async {
        guard !hkService.isImporting,
              settings.hkEnabled,
              (HKSyncDirection(rawValue: settings.hkDirection)?.canRead) == true
        else { return }
        hkService.isImporting = true
        defer { hkService.isImporting = false }

        let cal = AppDateCalendar.gregorian
        let now = Date()
        let recentStart = cal.date(byAdding: .day, value: -15, to: now) ?? now.addingTimeInterval(-15 * 24 * 3600)
        let oneYearAgo = cal.date(byAdding: .year, value: -1, to: now) ?? now.addingTimeInterval(-365 * 24 * 3600)
        // 初回または同期時刻クリア後は過去1年、通常復帰では直近15日だけ確認する
        let isMinimalImport = hkService.lastAutoImportAt != nil
        let importStart = isMinimalImport ? recentStart : oneYearAgo

        let hkValues = await hkService.readSamples(
            from: importStart, to: now,
            hiddenFields: Set(settings.hiddenFields)
        )
        // タイムアウトや HealthKit 利用不可の空配列は「正常な0件」ではない。
        // 同期時刻を進めず、次回もう一度同じ範囲を確認する
        guard hkService.isAvailable, !hkService.importTimedOut else { return }
        // 一部の項目だけ読み取りに失敗したときも、取れた分を保存しない。
        // 同じ分の記録が先にできると、次回その分の失敗項目が重複判定で取り込まれなくなるため
        guard !hkService.importReadFailed else { return }
        guard !hkValues.isEmpty else {
            hkService.lastAutoImportAt = now
            return
        }

        let descriptor = FetchDescriptor<BodyRecord>(
            predicate: #Predicate { importStart <= $0.dateTime && $0.dateTime < now }
        )
        func roundToMinute(_ d: Date) -> Date {
            let secs = d.timeIntervalSinceReferenceDate
            return Date(timeIntervalSinceReferenceDate: (secs / 60).rounded(.down) * 60)
        }

        var addedCount = 0
        do {
            // 既存記録を読めないまま進むと、全件を新規とみなして重複記録を作ってしまう
            let existing = try context.fetch(descriptor)
            let existingTimes = Set(existing.map { roundToMinute($0.dateTime) })

            for v in hkValues {
                guard !existingTimes.contains(roundToMinute(v.date)) else { continue }
                let record = BodyRecord(dateTime: v.date, dateOpt: settings.resolvedDateOpt(for: v.date))
                record.dataSource   = .hkImport
                record.nBpHi_mmHg   = v.bpHi
                record.nBpLo_mmHg   = v.bpLo
                record.nPulse_bpm   = v.pulse
                record.nTemp_10c    = v.temp
                record.nWeight_10Kg = v.weight
                record.nBodyFat_10p = v.bodyFat
                context.insert(record)
                addedCount += 1
            }
            if 0 < addedCount {
                try context.save()
            }
        } catch {
            // 途中まで挿入した記録を取り消し、同期時刻は進めない（次回同じ範囲を取り込み直す）
            context.rollback()
            AppAnalytics.shared.record(error: error, name: "healthkit_auto_import_failed")
            return
        }
        // 保存まで成功したときだけ同期時刻を進める
        hkService.lastAutoImportAt = now
        // 直近15日の最小インポート時はトースト不要
        if 0 < addedCount, !isMinimalImport {
            showImportToast(count: addedCount)
        }
    }

    private func showImportToast(count: Int) {
        guard count > 0 else { return }
        toastMessage = String(format: String(localized: "health.importedCount"), count)
        Task {
            try? await Task.sleep(for: .seconds(3))
            toastMessage = nil
        }
    }

    // MARK: - 削除

    /// 統合行の削除。測定と症状で後処理が違うので振り分ける
    private func deleteRows(in rows: [RecordListRow], offsets: IndexSet) {
        let targets = offsets.map { rows[$0] }
        let measurementRecords: [BodyRecord] = targets.compactMap {
            if case .measurement(let record) = $0 { return record }
            return nil
        }
        let symptomTargets: [SymptomRecord] = targets.compactMap {
            if case .symptom(let record) = $0 { return record }
            return nil
        }
        if !measurementRecords.isEmpty {
            deleteRecords(in: measurementRecords, offsets: IndexSet(measurementRecords.indices))
        }
        if !symptomTargets.isEmpty {
            deleteSymptomRecords(symptomTargets)
        }
    }

    private func deleteSymptomRecords(_ targets: [SymptomRecord]) {
        for record in targets { context.delete(record) }
        do {
            try context.save()
        } catch {
            context.rollback()
            AppAnalytics.shared.record(error: error, name: "symptom_delete_save_failed")
        }
    }

    private func deleteRecords(in sectionRecords: [BodyRecord], offsets: IndexSet) {
        // 削除前に「アプリが書いたHK分の日時」を控える（削除後は参照できないため）
        let hkDeleteDates = offsets.compactMap {
            HealthKitService.shared.appWrittenDateForDeletion(of: sectionRecords[$0])
        }
        for index in offsets {
            let record = sectionRecords[index]
            context.delete(record)
        }
        // auto-save に頼らず明示的に保存（クラッシュ・バックグラウンド遷移前の取りこぼし防止）
        do {
            try context.save()
            // 保存成功後にだけ、同日時のアプリ書込分を HealthKit からも削除する（失敗時は永続再試行）
            for date in hkDeleteDates {
                HealthKitService.shared.scheduleDelete(at: date)
            }
        } catch {
            // 保存に失敗したら削除状態をコンテキストから巻き戻す。
            // 放置すると後続の autosave で削除だけ成立し、HealthKit 側の削除予約が漏れる。
            context.rollback()
            AppAnalytics.shared.record(error: error, name: "record_delete_save_failed")
        }
    }
}

// MARK: - HK トースト

struct HKToastView: View {
    let message: String

    var body: some View {
        Label(message, systemImage: "checkmark.circle.fill")
            .font(.callout.weight(.medium))
            .foregroundStyle(.white)
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
            .background(Color.black.opacity(0.75), in: Capsule())
    }
}

// MARK: - HK 進捗インジケーター

struct HKProgressView: View {
    let message: String

    var body: some View {
        VStack(spacing: 12) {
            ProgressView()
                .tint(.white)
                .scaleEffect(1.2)
            // HealthKitService は進捗メッセージをローカライズキーで保持する
            Text(LocalizedStringKey(message))
                .font(.callout.weight(.medium))
                .foregroundStyle(.white)
                .multilineTextAlignment(.center)
        }
        .padding(.horizontal, 28)
        .padding(.vertical, 20)
        .background(Color.black.opacity(0.75), in: RoundedRectangle(cornerRadius: 16))
    }
}

// MARK: - セクションヘッダー

struct RecordSectionHeader: View {
    let yearMonth: Int

    private var text: String {
        let year  = yearMonth / 100
        let month = yearMonth % 100
        var comps = DateComponents()
        comps.year = year
        comps.month = month
        guard let date = AppDateCalendar.gregorian.date(from: comps) else {
            return String(format: "%d/%02d", year, month)
        }
        let fmt = AppDateCalendar.formatter()
        // 見出しの年も西暦の暦から地域別の書式を組み立てる
        fmt.setLocalizedDateFormatFromTemplate("yMMMM")
        return fmt.string(from: date)
    }

    var body: some View {
        Text(text)
            .font(.footnote.bold())
            .foregroundStyle(.secondary)
            .dynamicTypeSize(...RecordColumnMetrics.maxTextTypeSize)
            .padding(.vertical, 2)
            .padding(.horizontal, 6)
            .background(Color(UIColor.systemBackground).padding(.top, -20))
            .clipShape(RoundedRectangle(cornerRadius: 4))
    }
}

// MARK: - DEBUGサンプルデータ生成

#if DEBUG
private struct DemoDataGenerator {

    private struct Profile {
        let bpHiBase: Int; let bpHiRange: Int
        let bpLoBase: Int; let bpLoRange: Int
        let pulseBase: Int; let pulseRange: Int
        let weightBase: Int; let weightRange: Int
        let tempBase: Int; let tempRange: Int
        let bodyFatBase: Int; let bodyFatRange: Int
        let skMuscleBase: Int; let skMuscleRange: Int
    }

    private static let jaProfile = Profile(
        bpHiBase: 123, bpHiRange: 18,
        bpLoBase: 76,  bpLoRange: 12,
        pulseBase: 70, pulseRange: 14,
        weightBase: 680, weightRange: 60,
        tempBase: 364,   tempRange: 8,
        bodyFatBase: 220, bodyFatRange: 50,
        skMuscleBase: 340, skMuscleRange: 40
    )

    private static let enProfile = Profile(
        bpHiBase: 128, bpHiRange: 20,
        bpLoBase: 80,  bpLoRange: 12,
        pulseBase: 72, pulseRange: 16,
        weightBase: 900, weightRange: 80,
        tempBase: 366,   tempRange: 8,
        bodyFatBase: 265, bodyFatRange: 60,
        skMuscleBase: 305, skMuscleRange: 40
    )

    /// 症状と環境の図表を全項目で確認できる合成環境データ
    private static func demoEnvironment(dayOffset: Int) -> EnvironmentSnapshot {
        var environment = EnvironmentSnapshot()
        environment.source = .manual
        environment.temp_10c = 150 + dayOffset % 180
        environment.humidity_p = 40 + dayOffset % 40
        environment.pressure_10hpa = 10000 + dayOffset % 240
        environment.pressureDelta24h_10hpa = dayOffset % 161 - 80
        environment.devicePressure_10hpa = 9800 + dayOffset % 180
        environment.indoorTemp_10c = 180 + dayOffset % 100
        environment.indoorHumidity_p = 35 + dayOffset % 35
        environment.isTempSet = true
        environment.isHumiditySet = true
        environment.isPressureDelta24hSet = true
        environment.isIndoorTempSet = true
        environment.isIndoorHumiditySet = true
        environment.isTempEdited = true
        environment.isHumidityEdited = true
        environment.isPressureEdited = true
        return environment
    }

    static func generate(in context: ModelContext) throws {
        try context.delete(model: BodyRecord.self)

        let isJa = Locale.preferredLanguages.first?.hasPrefix("ja") ?? true
        let profile = isJa ? jaProfile : enProfile
        let cal = AppDateCalendar.gregorian
        let today = cal.startOfDay(for: Date())
        var rng = SystemRandomNumberGenerator()

        func rand(_ base: Int, _ range: Int, step: Int = 1) -> Int {
            let v = base + Int.random(in: 0...range, using: &rng) - range / 2
            return (v / step) * step
        }

        for dayOffset in 0..<365 {
            guard let day = cal.date(byAdding: .day, value: -dayOffset, to: today) else { continue }
            let recordCount = Int.random(in: 0...9, using: &rng) < 3 ? 2 : 1

            for i in 0..<recordCount {
                let dateOpt: DateOpt
                let hour: Int
                if i == 0 {
                    let opts: [(DateOpt, Int)] = [(.cat01, 7), (.cat02, 20), (.cat03, 22)]
                    let picked = opts[Int.random(in: 0..<opts.count, using: &rng)]
                    dateOpt = picked.0; hour = picked.1
                } else {
                    dateOpt = .cat02; hour = Int.random(in: 12...15, using: &rng)
                }
                let minute = Int.random(in: 0...59, using: &rng)
                guard let dt = cal.date(bySettingHour: hour, minute: minute, second: 0, of: day) else { continue }

                let record = BodyRecord(dateTime: dt, dateOpt: dateOpt)
                record.nDataSource   = RecordDataSource.appInput.rawValue
                let hi = max(90,  rand(profile.bpHiBase, profile.bpHiRange, step: 2))
                let lo = max(55,  rand(profile.bpLoBase, profile.bpLoRange, step: 2))
                record.nBpHi_mmHg    = hi
                record.nBpLo_mmHg    = min(lo, hi - 20)
                record.nPulse_bpm    = max(50, rand(profile.pulseBase,    profile.pulseRange))
                record.nWeight_10Kg  = max(300, rand(profile.weightBase,  profile.weightRange, step: 5))
                record.nTemp_10c     = max(355, rand(profile.tempBase,    profile.tempRange))
                record.nBodyFat_10p  = max(100, rand(profile.bodyFatBase, profile.bodyFatRange, step: 5))
                record.nSkMuscle_10p = max(150, rand(profile.skMuscleBase,profile.skMuscleRange, step: 5))
                record.bCaution = record.nBpHi_mmHg >= 140 || record.nBpLo_mmHg >= 90
                record.environmentSnapshot = demoEnvironment(dayOffset: dayOffset)
                // 起床時には睡眠を付ける（遅く寝た日ほど短くなるようにする）
                if dateOpt == SleepEntry.dateOpt {
                    let late = Int.random(in: -60...90, using: &rng)
                    // 前日23時を基準に前後させる
                    record.dSleepStart = cal.date(byAdding: .day, value: -1, to: day)
                        .flatMap { cal.date(bySettingHour: 23, minute: 0, second: 0, of: $0) }
                        .flatMap { cal.date(byAdding: .minute, value: late, to: $0) }
                    record.nSleep_min = 7 * 60 - late / 2 + Int.random(in: -30...30, using: &rng)
                    // 入力画面の選択肢と同じ30分刻みに揃える
                    record.sleepEntry = record.sleepEntry.snapped(recordDate: dt)
                }
                context.insert(record)
            }
        }
        try generateSymptoms(in: context)
        try context.save()
    }

    /// 実記録を維持し、以前追加した症状Demoだけを置き換える
    static func generateSymptoms(in context: ModelContext) throws {
        let previous = try context.fetch(FetchDescriptor<SymptomRecord>(
            predicate: #Predicate { $0.sWeatherSourceURL == "vitalin-demo://symptoms" }
        ))
        for record in previous { context.delete(record) }
        let calendar = AppDateCalendar.gregorian
        let now = Date()
        let today = calendar.startOfDay(for: now)
        let ids = ["headache", "stiffShoulder", "fatigue", "dizziness"]
        for offset in 0..<365 {
            for (index, id) in ids.enumerated() {
                // 頻度・程度・終息の有無が違うサンプルを規則的に作る
                guard offset % (3 + index * 2) == 0 || offset % 17 == index else { continue }
                let day = calendar.date(byAdding: .day, value: -offset, to: today)!
                let planned = calendar.date(bySettingHour: 7 + index * 3, minute: 15, second: 0, of: day)!
                let start = min(planned, now.addingTimeInterval(-Double(index + 1) * 1800))
                let record = SymptomRecord(startAt: start, symptomID: id)
                record.severity = offset % 17 == index ? .notPresent
                    : [SymptomSeverity.mild, .moderate, .severe][(offset + index) % 3]
                if record.severity != .notPresent {
                    if offset == 0 { record.bOngoing = true }
                    else if offset % 11 != 0 {
                        record.endAt = min(now, start.addingTimeInterval(Double(1 + (offset + index) % 30) * 3600))
                    }
                }
                // 測定と同じ合成環境を入れ、分布比較をDemoだけで確認できるようにする
                record.apply(demoEnvironment(dayOffset: offset))
                // メモ欄へ識別子を出さず、画面に表示しない出典URLでDemoを識別する
                record.sWeatherSourceURL = "vitalin-demo://symptoms"
                context.insert(record)
            }
        }
    }

}
#endif

// MARK: - 列の寸法

/// 記録一覧の列の寸法。見出し・測定の行・症状の行で同じ値を使い、縦の位置をそろえる。
///
/// 画面幅は文字ほど広がらないので、文字の拡大は部分ごとに上限を設け、測定値を優先する。
struct RecordColumnMetrics: Equatable {
    /// 日付の列の上限。測定値に幅を譲る
    static let maxDateTypeSize: DynamicTypeSize = .xxLarge
    /// 見出しの上限
    static let maxHeaderTypeSize: DynamicTypeSize = .xxxLarge
    /// 測定値の上限。これより大きいと、画面に血圧の上下すら並ばない
    static let maxValueTypeSize: DynamicTypeSize = .accessibility2
    /// 症状・メモの文章の上限
    static let maxTextTypeSize: DynamicTypeSize = .accessibility3

    /// 種別の間の区切り線と、その左右の間隔
    private static let kindGap: CGFloat = 1 + 8
    /// 値の列の先頭の余白
    private static let valueLeading: CGFloat = 4
    /// 日付の列の右余白と区切り線
    private static let dateTrailing: CGFloat = 4 + 1
    /// List の行の左右の余白
    private static let rowInsets: CGFloat = 16 * 2
    /// あと少しで収まる列のために数字を縮める下限
    private static let minimumFit: CGFloat = 0.87

    /// 日付の列（区分のアイコンを含む）
    let dateColW: CGFloat
    /// 区分のアイコン・症状の状態の列。日付の列の右端に含む
    let catW: CGFloat
    let catIconSize: CGFloat
    let weekdayW: CGFloat
    /// 注意フラグ・ヘルスケア・症状の状態の印
    let markSize: CGFloat
    /// 測定値の文字の大きさ
    let valueFontSize: CGFloat
    /// 血圧の上下の間に確保する幅と左右（L/R）の文字の大きさ
    private static let sideWidth: CGFloat = 12
    let bpSideFontSize: CGFloat
    /// 測定値と、その下のメモの1行の高さ
    let valueLineHeight: CGFloat
    let memoLineHeight: CGFloat
    private let valueScale: CGFloat
    // 回転や画面分割で表示幅だけ変わったときにもスクロール位置を更新する
    private let viewportWidth: CGFloat

    init(typeSize: DynamicTypeSize, visibleKinds: [GraphKind], listWidth: CGFloat) {
        func traits(_ limit: DynamicTypeSize) -> UITraitCollection {
            UITraitCollection(preferredContentSizeCategory: UIContentSizeCategory(min(typeSize, limit)))
        }
        func scale(_ style: UIFont.TextStyle, _ limit: DynamicTypeSize) -> CGFloat {
            UIFontMetrics(forTextStyle: style).scaledValue(for: 100, compatibleWith: traits(limit)) / 100
        }
        let dateScale = scale(.title3, Self.maxDateTypeSize)
        dateColW = 76 * dateScale
        catW = 24 * dateScale
        catIconSize = 16 * dateScale
        weekdayW = 20 * scale(.footnote, Self.maxDateTypeSize)
        markSize = 10 * scale(.caption2, Self.maxDateTypeSize)

        // 途中で切れる列が残らないよう、あと少しで収まるなら全体をわずかに縮める
        // 標準では22pt、拡大時は従来の測定値用の上限を維持する
        let valueFont = UIFont.preferredFont(forTextStyle: .title2, compatibleWith: traits(Self.maxValueTypeSize))
        let fullScale = valueFont.pointSize / 22
        let available = listWidth - Self.rowInsets - dateColW - Self.dateTrailing
        viewportWidth = max(0, available)
        var fit: CGFloat = 1
        if 0 < listWidth {
            for count in stride(from: visibleKinds.count, to: 0, by: -1) {
                // 列間の余白と区切り線は縮まないため、数字に使える幅だけで比率を求める
                let prefix = visibleKinds.prefix(count)
                let fixed = Self.valuesWidth(of: prefix, scale: 0)
                let ratio = (available - fixed) / (Self.valuesWidth(of: prefix, scale: fullScale) - fixed)
                if Self.minimumFit <= ratio {
                    fit = min(1, ratio)
                    break
                }
            }
        }
        valueScale = fullScale * fit
        valueFontSize = valueFont.pointSize * fit
        valueLineHeight = ceil(valueFont.lineHeight * fit)
        bpSideFontSize = Self.sideWidth * valueScale
        memoLineHeight = ceil(
            UIFont.preferredFont(forTextStyle: .caption1, compatibleWith: traits(Self.maxTextTypeSize)).lineHeight
        )
    }

    /// 測定値1つの列幅。血圧は上・下それぞれの幅
    func valueWidth(_ kind: GraphKind) -> CGFloat {
        Self.baseWidth(kind) * valueScale
    }

    /// 全項目を並べたときの、行の余白まで含めた幅
    func fullWidth(of kinds: [GraphKind]) -> CGFloat {
        Self.rowInsets + dateColW + Self.dateTrailing + Self.valuesWidth(of: kinds[...], scale: valueScale)
    }

    /// 標準の文字サイズでの列幅
    private static func baseWidth(_ kind: GraphKind) -> CGFloat {
        switch kind {
        case .bp, .pulse: return 44
        case .weight:     return 64
        default:          return 54
        }
    }

    private static func valuesWidth(of kinds: ArraySlice<GraphKind>, scale: CGFloat) -> CGFloat {
        let cells = kinds.reduce(CGFloat.zero) { width, kind in
            // 血圧は上下の間に左右表示の幅も確保する
            let base = baseWidth(kind)
            return width + (kind == .bp ? 2 * base + sideWidth : base) * scale
        }
        return valueLeading + cells + CGFloat(max(kinds.count - 1, 0)) * kindGap
    }
}

// MARK: - 測定列の横スクロール

/// 操作中の行だけが位置を書き込み、追従する行からの再通知を防ぐ
@Observable
private final class RecordColumnScroll {
    var source: UUID?
    var offset: CGFloat = 0

    func reset() {
        source = nil
        offset = 0
    }
}

/// 日時・区分を固定し、見出しと測定値だけを同じ位置へ移動する
private struct RecordValueScrollView<Content: View>: View {
    @Environment(RecordColumnScroll.self) private var shared
    @State private var id = UUID()
    @State private var position = ScrollPosition(edge: .leading)
    @State private var limit: CGFloat = 0
    @ViewBuilder let content: () -> Content

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            content()
        }
        .scrollPosition($position)
        .scrollBounceBehavior(.basedOnSize, axes: .horizontal)
        .onScrollPhaseChange { _, phase, context in
            switch phase {
            case .interacting:
                shared.source = id
                publish(context.geometry)
            case .idle:
                if shared.source == id {
                    publish(context.geometry)
                    shared.source = nil
                }
            default:
                break
            }
        }
        .onScrollGeometryChange(for: ScrollGeometry.self) { $0 } action: { _, geometry in
            let maximum = max(0, geometry.contentSize.width - geometry.containerSize.width)
            if limit != maximum { limit = maximum }
            // 指を離した後の慣性移動も、端の跳ね返りを除いて反映する
            if shared.source == id { publish(geometry) }
        }
        .onAppear {
            if shared.source != id { position.scrollTo(x: shared.offset) }
        }
        .onChange(of: min(limit, shared.offset)) { _, offset in
            // 縦スクロールで新たに表示された行も同じ列から始める
            if shared.source != id { position.scrollTo(x: offset) }
        }
        .onDisappear {
            if shared.source == id { shared.source = nil }
        }
        .overlay(alignment: .trailing) {
            // 右端に続きがある間だけ薄い影を出す
            if shared.offset + 1 < limit {
                LinearGradient(colors: [.clear, .primary.opacity(0.12)],
                               startPoint: .leading, endPoint: .trailing)
                    .frame(width: 8)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
        }
    }

    private func publish(_ geometry: ScrollGeometry) {
        let maximum = max(0, geometry.contentSize.width - geometry.containerSize.width)
        shared.offset = min(maximum, max(0, geometry.contentOffset.x))
    }
}

// MARK: - カラムヘッダー

struct RecordColumnHeader: View {
    let visibleKinds: [GraphKind]
    let metrics: RecordColumnMetrics

    var body: some View {
        RecordColumnHeaderContent(visibleKinds: visibleKinds, metrics: metrics)
            .dynamicTypeSize(...RecordColumnMetrics.maxHeaderTypeSize)
    }
}

/// 見出しの中身。文字の上限が区切り線の高さにも効くよう、上限を掛けるビューと分ける
private struct RecordColumnHeaderContent: View {
    let visibleKinds: [GraphKind]
    let metrics: RecordColumnMetrics

    // セパレータの高さを footnote 基準でスケール
    @ScaledMetric(relativeTo: .footnote) private var sepH: CGFloat = 16

    var body: some View {
        HStack(spacing: 0) {
            HStack(spacing: 0) {
                Text("record.datetime")
                    .font(.caption)
                    .lineLimit(1)
                    .minimumScaleFactor(0.5)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Text("record.category")
                    .minimumScaleFactor(0.5)
                    .lineLimit(1)
                    .frame(width: metrics.catW, alignment: .center)
            }
            .dynamicTypeSize(...RecordColumnMetrics.maxDateTypeSize)
            .frame(width: metrics.dateColW, alignment: .leading)
            .padding(.trailing, 4)
            Rectangle()
                .frame(width: 1, height: sepH)
                .foregroundStyle(.separator)
            RecordValueScrollView {
                HStack(spacing: 4) {
                    ForEach(Array(visibleKinds.enumerated()), id: \.element.id) { idx, kind in
                        kindHeaderItems(kind, isFirst: idx == 0)
                    }
                }
                .padding(.leading, 4)
            }
        }
        .font(.footnote)
        .foregroundStyle(.secondary)
    }

    @ViewBuilder
    private func kindHeaderItems(_ kind: GraphKind, isFirst: Bool) -> some View {
        if !isFirst {
            Rectangle().frame(width: 1, height: sepH).foregroundStyle(.separator)
        }
        // 項目の違いは見出しの色で示し、値は標準の文字色でそろえる
        kindHeaderCells(kind)
            .fontWeight(.semibold)
            .foregroundStyle(headerColor(kind))
    }

    // 隣り合う心拍数と体温は色相を分け、暗い背景では明るくする
    private static let pulseHeaderColor = Color(uiColor: UIColor { traits in
        traits.userInterfaceStyle == .dark
            ? UIColor(red: 1, green: 0.46, blue: 0.54, alpha: 1)
            : UIColor(red: 0.73, green: 0.09, blue: 0.23, alpha: 1)
    })
    private static let temperatureHeaderColor = Color(uiColor: UIColor { traits in
        traits.userInterfaceStyle == .dark
            ? UIColor(red: 0.25, green: 0.85, blue: 0.67, alpha: 1)
            : UIColor(red: 0, green: 0.45, blue: 0.34, alpha: 1)
    })

    private func headerColor(_ kind: GraphKind) -> Color {
        switch kind {
        case .bp: .bpSystolic
        case .pulse: Self.pulseHeaderColor
        case .weight: .indigo
        case .temp: Self.temperatureHeaderColor
        case .bodyFat: .teal
        case .skMuscle: .blue
        default: .secondary
        }
    }

    @ViewBuilder
    private func kindHeaderCells(_ kind: GraphKind) -> some View {
        switch kind {
        case .bp:
            // 左右表示の有無にかかわらず測定行と同じ列間隔にする
            HStack(spacing: metrics.bpSideFontSize) {
                Text("metric.systolic.short").minimumScaleFactor(0.5).lineLimit(1).frame(width: metrics.valueWidth(.bp))
                Text("metric.diastolic.short").minimumScaleFactor(0.5).lineLimit(1).frame(width: metrics.valueWidth(.bp))
            }
        case .pulse:
            Text("metric.heartRate").minimumScaleFactor(0.5).lineLimit(1).frame(width: metrics.valueWidth(.pulse))
        case .weight:
            Text("metric.weight").minimumScaleFactor(0.5).lineLimit(1).frame(width: metrics.valueWidth(.weight))
        case .temp:
            Text("metric.bodyTemp").minimumScaleFactor(0.5).lineLimit(1).frame(width: metrics.valueWidth(kind))
        case .bodyFat:
            Text("metric.bodyFat.short").minimumScaleFactor(0.5).lineLimit(1).frame(width: metrics.valueWidth(kind))
        case .skMuscle:
            Text("metric.skeletalMuscle.short").minimumScaleFactor(0.5).lineLimit(1).frame(width: metrics.valueWidth(kind))
        default:
            EmptyView()
        }
    }
}

// MARK: - 行ビュー

/// 測定と症状で日付の省略、曜日の色、時刻の位置をそろえる
struct RecordDateLabel: View {
    let date: Date
    let showsDay: Bool
    let today: Date
    let metrics: RecordColumnMetrics

    private static let dateFormatter: DateFormatter = {
        let f = AppDateCalendar.formatter()
        f.dateFormat = "d"
        return f
    }()
    private static let timeFormatter: DateFormatter = {
        let f = AppDateCalendar.formatter()
        f.dateFormat = "HH:mm"
        return f
    }()
    private static let weekdayFormatter: DateFormatter = {
        let f = AppDateCalendar.formatter()
        f.dateFormat = "E"
        return f
    }()

    private var dayString: String {
        let s = Self.dateFormatter.string(from: date)
        return s.count == 1 ? "\u{2007}\(s)" : s
    }

    private var weekdayColor: Color {
        switch AppDateCalendar.gregorian.component(.weekday, from: date) {
        case 1: .red
        case 7: .blue
        default: .secondary
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if showsDay {
                HStack(alignment: .firstTextBaseline, spacing: 2) {
                    Text(dayString)
                        .font(.title3.bold().monospacedDigit())
                        .foregroundStyle(AppDateCalendar.gregorian.isDate(date, inSameDayAs: today)
                                         ? Color.accentColor : Color.primary)
                    Text(Self.weekdayFormatter.string(from: date))
                        .font(.footnote)
                        .foregroundStyle(weekdayColor)
                        .minimumScaleFactor(0.6)
                        .frame(width: metrics.weekdayW, alignment: .leading)
                }
            }
            Text(Self.timeFormatter.string(from: date))
                .font(.subheadline.monospacedDigit())
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: true, vertical: false)
        }
        .lineLimit(1)
        .frame(maxWidth: .infinity)
        // 日付を省略した行も単独で読み上げられるようにする
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: date.formatted(date: .long, time: .shortened)))
    }
}

struct RecordRowView: View {
    let record: BodyRecord
    let visibleKinds: [GraphKind]
    let metrics: RecordColumnMetrics
    let showsDay: Bool
    let today: Date
    var hkEnabled: Bool = false

    /// 値行とメモ行の間隔
    private let memoGap: CGFloat = 0
    private var flagIconSz: CGFloat { min(metrics.markSize, 16) }
    private var hkIconSz:   CGFloat { min(metrics.markSize, 14) }

    var body: some View {
        let notes = [record.sNote1, record.sNote2]
            .compactMap { $0.components(separatedBy: .newlines).first(where: { !$0.isEmpty }) }
            .joined(separator: "  ")
        let equipment = record.sEquipment
            .components(separatedBy: .newlines)
            .first(where: { !$0.isEmpty }) ?? ""
        let hasMemoLine = !notes.isEmpty || !equipment.isEmpty
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 0) {
                // 日付＋区分
                // spacing: 0 ＋ 日付VStackに maxWidth: .infinity で
                // dateColW を (dateColW - catW) と catW に正確に分割する
                HStack(alignment: .center, spacing: 0) {
                    RecordDateLabel(date: record.dateTime, showsDay: showsDay, today: today, metrics: metrics)
                        .padding(.vertical, 3)
                    // 右：フラグ・同期マーク（上）＋区分アイコン（下）を縦積み（catW を占有）
                    VStack(spacing: 2) {
                        if record.bCaution {
                            Image(systemName: "flag.fill")
                                .font(.system(size: flagIconSz))
                                .foregroundStyle(.orange)
                        }
                        if hkEnabled {
                            Image(systemName: record.dataSource.icon)
                                .font(.system(size: hkIconSz))
                                .foregroundStyle(record.dataSource.color)
                        }
                        Image(systemName: record.dateOpt.icon)
                            .font(.system(size: metrics.catIconSize))
                            // 区分アイコンはカスタム色を反映する
                            .foregroundStyle(record.dateOpt.color)
                    }
                    .frame(width: metrics.catW, alignment: .center)
                }
                .dynamicTypeSize(...RecordColumnMetrics.maxDateTypeSize)
                .frame(width: metrics.dateColW, alignment: .leading)
                .clipped()
                .padding(.trailing, 4)

                // 最初の縦線の幅を確保（実線は overlay で描画）
                Color.clear.frame(width: 1)

                // 測定列は見出しと連動し、長いメモはほかの行を動かさずに読めるようにする
                GeometryReader { proxy in
                    let memoHeight = hasMemoLine ? metrics.memoLineHeight + memoGap : 0
                    let valueHeight = max(metrics.valueLineHeight, proxy.size.height - memoHeight)
                    VStack(alignment: .leading, spacing: memoGap) {
                        RecordValueScrollView {
                            HStack(spacing: 4) {
                                ForEach(Array(visibleKinds.enumerated()), id: \.element.id) { idx, kind in
                                    kindValueItems(kind, isFirst: idx == 0, cellH: valueHeight)
                                }
                            }
                            .padding(.leading, 4)
                        }
                        .frame(height: valueHeight)
                        if hasMemoLine {
                            ScrollView(.horizontal, showsIndicators: false) {
                                HStack(spacing: 8) {
                                    if !equipment.isEmpty { Text(equipment) }
                                    if !notes.isEmpty { Text(notes) }
                                }
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .fixedSize(horizontal: true, vertical: false)
                                .padding(.leading, 4)
                            }
                            .scrollBounceBehavior(.basedOnSize, axes: .horizontal)
                            .frame(height: metrics.memoLineHeight)
                        }
                    }
                }
                // 行の高さは日付の列で決まるので、値とメモのほうが高くなる文字サイズではそちらに合わせる
                .frame(minHeight: metrics.valueLineHeight + memoGap + (hasMemoLine ? metrics.memoLineHeight : 0))
            }
            .fixedSize(horizontal: false, vertical: true)
        }
        // 最初の縦線のみ VStack 全高（メモ行含む）に渡って描画
        .overlay(alignment: .leading) {
            HStack(spacing: 0) {
                Color.clear.frame(width: metrics.dateColW + 4)
                Divider()
                    .padding(.vertical, 8)
                Spacer()
            }
        }
        .font(.footnote)
        .dynamicTypeSize(...RecordColumnMetrics.maxTextTypeSize)
        .padding(.vertical, 1)
    }

    @ViewBuilder
    private func kindValueItems(_ kind: GraphKind, isFirst: Bool, cellH: CGFloat) -> some View {
        if !isFirst {
            // 見出しと同じ1ptに固定し、横に移動しても罫線の位置をそろえる
            Rectangle().fill(Color(uiColor: .separator)).frame(width: 1, height: max(0, cellH - 16))
        }
        kindValueCells(kind, cellH: cellH)
    }

    @ViewBuilder
    private func kindValueCells(_ kind: GraphKind, cellH: CGFloat) -> some View {
        switch kind {
        case .bp:
            // どちらも3桁のときも左右の文字が数字に重ならないようにする
            HStack(spacing: metrics.bpSideFontSize) {
                valueCell(record.displayBpHi, width: metrics.valueWidth(kind), height: cellH)
                valueCell(record.displayBpLo, width: metrics.valueWidth(kind), height: cellH)
            }
            .overlay { bpSideBadge }
        case .pulse:
            valueCell(record.displayPulse,    width: metrics.valueWidth(kind), height: cellH)
        case .weight:
            valueCell(record.displayWeight,   width: metrics.valueWidth(kind), height: cellH)
        case .temp:
            valueCell(record.displayTemp,     width: metrics.valueWidth(kind), height: cellH)
        case .bodyFat:
            valueCell(record.displayBodyFat,  width: metrics.valueWidth(kind), height: cellH)
        case .skMuscle:
            valueCell(record.displaySkMuscle, width: metrics.valueWidth(kind), height: cellH)
        default:
            EmptyView()
        }
    }

    /// 左右を指定した記録だけ上下の数値の間に表示する
    @ViewBuilder
    private var bpSideBadge: some View {
        if record.bpSide.isDefined {
            Text(record.bpSide.code)
                .font(.system(size: metrics.bpSideFontSize, weight: .regular))
                .foregroundStyle(record.bpSide.badgeColor)
                .fixedSize()
                .accessibilityLabel(Text(LocalizedStringKey(record.bpSide == .left ? "bp.side.left" : "bp.side.right")))
        }
    }

    private func valueCell(_ value: String, width: CGFloat, height: CGFloat) -> some View {
        Text(value.isEmpty ? "-" : value)
            .font(.system(size: metrics.valueFontSize, weight: .semibold).monospacedDigit())
            .minimumScaleFactor(0.6)
            .lineLimit(1)
            .foregroundStyle(value.isEmpty ? Color.secondary.opacity(0.32) : .primary)
            .frame(width: width, height: height)
    }
}

// MARK: - エクスポートシート

private enum ExportFormat: String, CaseIterable, Identifiable {
    case pdf = "export.format.pdf"
    case csv = "export.format.csv"
    case json = "export.format.json"
    var id: String { rawValue }
    var shortLabel: String {
        switch self {
        case .pdf:  return "PDF"
        case .csv:  return "CSV"
        case .json: return "JSON"
        }
    }
}

private struct ExportSortOption: Hashable, Identifiable {
    let id: Bool
    let titleKey: String
}

private struct ExportSheetView: View {
    let records: [BodyRecord]
    let symptoms: [SymptomRecord]
    let visibleKinds: [GraphKind]
    /// 一覧の種別の絞り込み（すべて／測定／症状）
    let domain: RecordDomain
    /// 一覧で絞り込んでいる区分名。nil は全区分
    let categoryName: String?
    /// 一覧で絞り込んでいる症状名。nil は全症状
    let symptomName: String?
    @Environment(\.dismiss) private var dismiss
    private let cal = AppDateCalendar.gregorian
    private var settings: AppSettings { AppSettings.shared }
    private static let sortOptions = [
        ExportSortOption(id: false, titleKey: "sort.descendingNewest"),
        ExportSortOption(id: true, titleKey: "sort.ascendingOldest"),
    ]

    @State private var fromDate: Date
    @State private var toDate: Date = Date()
    @State private var format: ExportFormat = .pdf
    @State private var ascending: Bool = false
    @State private var isGenerating = false
    @State private var previewFile: PDFPreviewFile?
    @State private var showExportCompletedAlert = false
    @State private var showExportFailedAlert = false

    init(
        records: [BodyRecord],
        symptoms: [SymptomRecord],
        visibleKinds: [GraphKind],
        domain: RecordDomain,
        categoryName: String?,
        symptomName: String?
    ) {
        self.records = records
        self.symptoms = symptoms
        self.visibleKinds = visibleKinds
        self.domain = domain
        self.categoryName = categoryName
        self.symptomName = symptomName
        _fromDate = State(initialValue: AppDateCalendar.gregorian.date(byAdding: .month, value: -1, to: Date()) ?? Date())
    }

    private var periodRange: Range<Date> {
        let start = cal.startOfDay(for: fromDate)
        let end   = cal.date(byAdding: .day, value: 1, to: cal.startOfDay(for: toDate)) ?? toDate
        return start..<max(start, end)
    }

    private var targetRecords: [BodyRecord] {
        let range = periodRange
        return records.filter { range.contains($0.dateTime) }
                      .sorted { ascending ? $0.dateTime < $1.dateTime : $0.dateTime > $1.dateTime }
    }

    /// 期間内に発症した症状。測定と同じ並び順にする
    private var targetSymptoms: [SymptomRecord] {
        let range = periodRange
        return symptoms.filter { range.contains($0.startAt) }
                       .sorted { ascending ? $0.startAt < $1.startAt : $0.startAt > $1.startAt }
    }

    /// PDF で測定と症状を1つの時系列に混ぜた行（一覧と同じ見せ方）
    private var targetRows: [RecordListRow] {
        let rows = targetRecords.map { RecordListRow.measurement($0) }
            + targetSymptoms.map { RecordListRow.symptom($0) }
        return rows.sorted { ascending ? $0.sortDate < $1.sortDate : $0.sortDate > $1.sortDate }
    }

    private var isEmptyTarget: Bool { targetRecords.isEmpty && targetSymptoms.isEmpty }

    /// 対象件数の表示。種別が両方なら内訳を出す
    private var targetCountText: String {
        switch domain {
        case .all:
            return String(
                format: String(localized: "export.targetCount.both"),
                targetRecords.count, targetSymptoms.count
            )
        case .measurement:
            return String(format: String(localized: "format.recordCount"), targetRecords.count)
        case .symptom:
            return String(format: String(localized: "format.recordCount"), targetSymptoms.count)
        }
    }

    private var sortSelectionBinding: Binding<ExportSortOption> {
        Binding(
            get: {
                // 保存対象のBool値をAZPicker用の選択肢へ変換する
                Self.sortOptions.first { $0.id == ascending } ?? Self.sortOptions[0]
            },
            set: { ascending = $0.id }
        )
    }

    var body: some View {
        let content = NavigationStack {
            Form {
                Section { VisitReportRow() }
                // 出力対象は一覧の絞り込みに従うので、期間より先に条件を示す
                Section {
                    if domain.includesMeasurement {
                        LabeledContent("filter.domain.measurement") {
                            Text(categoryName ?? String(localized: "filter.category.all"))
                        }
                    }
                    if domain.includesSymptom {
                        LabeledContent("filter.domain.symptom") {
                            Text(symptomName ?? String(localized: "filter.symptom.all"))
                        }
                    }
                } header: {
                    HelpTitle(titleKey: "export.filterCondition", helpKey: "guide.exportScope")
                }
                Section {
                    DateButtonRow("filter.start", date: $fromDate, in: .distantPast...toDate)
                    DateButtonRow("filter.end", date: $toDate, in: fromDate...(.distantFuture))
                } header: {
                    HelpTitle(titleKey: "filter.period", helpKey: "guide.exportPeriod")
                }
                Section {
                    // 出力形式は同じ幅のラジオPickerで選ぶ
                    AZRadioPicker(
                        options: ExportFormat.allCases,
                        selection: $format,
                        minOptionWidth: 0,
                        maxOptionWidth: 120,
                        horizontalPadding: 12,
                        optionSpacing: 4,
                        groupPadding: 2,
                        wrapsOptions: false,
                        fillsWidth: true
                    ) { f in
                        Text(LocalizedStringKey(f.rawValue))
                    }
                    .listRowInsets(EdgeInsets(top: 8, leading: 16, bottom: 8, trailing: 16))
                    AZAdaptiveRadioRow(
                        options: Self.sortOptions,
                        selection: sortSelectionBinding,
                        minOptionWidth: 0,
                        maxOptionWidth: 180,
                        horizontalPadding: 12,
                        optionSpacing: 4,
                        groupPadding: 2,
                    ) {
                        Text("sort.title")
                            .font(.subheadline)
                    } label: { option in
                        Text(LocalizedStringKey(option.titleKey))
                    }
                } header: {
                    HelpTitle(titleKey: "export.format", helpKey: "guide.exportFormat")
                }
                Section {
                    HStack {
                        Text("export.targetCount")
                        Spacer()
                        Text(targetCountText)
                            .foregroundStyle(.secondary)
                    }
                }
            }
            .navigationTitle("")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .principal) {
                    Text("export.title")
                        .font(.headline)
                        .lineLimit(1)
                        .minimumScaleFactor(0.5)
                }
                ToolbarItem(placement: .cancellationAction) {
                    Button("action.cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button {
                        Task { await generateAndShare() }
                    } label: {
                        if isGenerating {
                            ProgressView()
                        } else {
                            Text("action.export").bold()
                        }
                    }
                    .disabled(isEmptyTarget || isGenerating)
                }
            }
            .overlay { if isGenerating { exportingOverlay } }
            .sheet(item: $previewFile) { file in
                if settings.fontScale.followsSystem {
                    PDFPreviewSheet(file: file)
                } else {
                    PDFPreviewSheet(file: file)
                        .dynamicTypeSize(settings.fontScale.dynamicTypeSize)
                }
            }
            .alert(
                "export.completed.file",
                isPresented: $showExportCompletedAlert
            ) {
                Button("action.ok", role: .cancel) { }
            }
            .alert(
                "export.failed.file",
                isPresented: $showExportFailedAlert
            ) {
                Button("action.ok", role: .cancel) { }
            }
        }
        if settings.fontScale.followsSystem {
            content
        } else {
            content.dynamicTypeSize(settings.fontScale.dynamicTypeSize)
        }
    }

    private var exportingOverlay: some View {
        ZStack {
            Color.black.opacity(0.3).ignoresSafeArea()
            VStack(spacing: 14) {
                ProgressView()
                    .progressViewStyle(.circular)
                    .scaleEffect(1.4)
                Text(String(format: String(localized: "export.generating"), format.shortLabel))
                    .font(.subheadline.weight(.medium))
            }
            .padding(.horizontal, 28)
            .padding(.vertical, 22)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16))
        }
    }

    @MainActor
    private func generateAndShare() async {
        isGenerating = true
        try? await Task.sleep(for: .milliseconds(50))
        let items = buildShareItems()
        // ファイル作成に失敗（容量不足・権限等）したら共有せず、失敗を知らせる
        guard !items.isEmpty else {
            isGenerating = false
            showExportFailedAlert = true
            return
        }
        // PDF は仕上がりを確認してから共有・印刷できるよう、プレビューを開く
        if format == .pdf, let url = items.first as? URL {
            isGenerating = false
            previewFile = PDFPreviewFile(url: url)
            return
        }

        guard let windowScene = UIApplication.shared.connectedScenes
                .compactMap({ $0 as? UIWindowScene })
                .first(where: { $0.activationState == .foregroundActive }),
              let rootVC = windowScene.windows.first(where: { $0.isKeyWindow })?.rootViewController
        else { isGenerating = false; return }

        var topVC = rootVC
        while let presented = topVC.presentedViewController { topVC = presented }

        let activityVC = UIActivityViewController(activityItems: items, applicationActivities: nil)
        activityVC.completionWithItemsHandler = { _, completed, _, _ in
            guard completed else { return }
            Task { @MainActor in
                // 共有シートから条件シートへ戻ってから完了を知らせる
                try? await Task.sleep(for: .milliseconds(350))
                showExportCompletedAlert = true
            }
        }
        isGenerating = false
        topVC.present(activityVC, animated: true)
    }

    @MainActor
    private func buildShareItems() -> [Any] {
        let appName = String(localized: "app.name")
        let f = AppDateCalendar.formatter(); f.dateFormat = "yyyyMMdd"
        let dateTag = f.string(from: Date())
        switch format {
        case .json:
            let json = generateJSON()
            if let url = tempFile(name: "\(appName)_\(dateTag).json", data: json) { return [url] }
            return []
        case .csv:
            let csv = generateCSV()
            if let data = csv.data(using: .utf8),
               let url = tempFile(name: "\(appName)_\(dateTag).csv", data: data) { return [url] }
            return []
        case .pdf:
            let pdfData = generatePDF()
            if let url = tempFile(name: "\(appName)_\(dateTag).pdf", data: pdfData) { return [url] }
            return []
        }
    }

    private func tempFile(name: String, data: Data) -> URL? {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(name)
        return ExportFileWriter.write(to: url, data: data)
    }

    // MARK: - JSON（表示項目のみ）

    private func generateJSON() -> Data {
        let iso = ISO8601DateFormatter()
        iso.formatOptions = [.withInternetDateTime, .withDashSeparatorInDate,
                             .withColonSeparatorInTime, .withTimeZone]

        var result: [[String: Any]] = []
        for r in targetRecords {
            var obj: [String: Any] = [
                "dateTime":  iso.string(from: r.dateTime),
                "condition": r.dateOpt.displayName,
                "conditionRaw": r.nDateOpt,
            ]
            for kind in visibleKinds {
                switch kind {
                case .bp:
                    if r.nBpHi_mmHg > 0 { obj["bpSystolic"]  = r.nBpHi_mmHg }
                    if r.nBpLo_mmHg > 0 { obj["bpDiastolic"] = r.nBpLo_mmHg }
                    if r.bpSide.isDefined { obj["bpSide"] = r.bpSide == .left ? "left" : "right" }
                case .pulse:
                    if r.nPulse_bpm > 0 { obj["heartRate"] = r.nPulse_bpm }
                case .temp:
                    if 0 < r.nTemp_10c { obj["bodyTemp"] = decimalNumber(r.nTemp_10c, scale: 1) }
                case .weight:
                    if 0 < r.nWeight_10Kg { obj["weight"] = decimalNumber(r.nWeight_10Kg, scale: 1) }
                case .bodyFat:
                    if 0 < r.nBodyFat_10p { obj["bodyFat"] = decimalNumber(r.nBodyFat_10p, scale: 1) }
                case .skMuscle:
                    if 0 < r.nSkMuscle_10p { obj["skeletalMuscle"] = decimalNumber(r.nSkMuscle_10p, scale: 1) }
                default: break
                }
            }
            // 睡眠（起床時の記録だけに付く）
            if let start = r.dSleepStart { obj["sleepStart"] = iso.string(from: start) }
            switch r.nSleep_min {
            case 0: break
            case SleepEntry.sleeplessMinutes: obj["sleepMinutes"] = 0          // 不眠
            case SleepEntry.overMaxMinutes: obj["sleepOver10Hours"] = true    // 10時間超
            default: obj["sleepMinutes"] = r.nSleep_min
            }
            if r.bCaution         { obj["cautionFlag"] = true }
            if !r.sNote1.isEmpty  { obj["memo1"]  = r.sNote1 }
            if !r.sNote2.isEmpty  { obj["memo2"]  = r.sNote2 }
            if !r.sEquipment.isEmpty { obj["device"] = r.sEquipment }
            result.append(obj)
        }
        let df = ISO8601DateFormatter()
        df.formatOptions = [.withFullDate, .withDashSeparatorInDate]
        var envelope: [String: Any] = [
            "exportDate": df.string(from: Date()),
            "records": result,
        ]
        // 症状はバックアップと同じ形で出す（表示名と ID の両方）
        if !targetSymptoms.isEmpty {
            envelope["symptoms"] = targetSymptoms.map {
                RecordsJSONIO.symptomObject(
                    $0, iso: iso,
                    symptomTags: settings.symptomTags,
                    medicineTags: settings.medicineTags,
                    triggerTags: settings.triggerTags
                )
            }
        }
        return (try? JSONSerialization.data(withJSONObject: envelope,
                                           options: [.prettyPrinted, .sortedKeys])) ?? Data()
    }

    private func decimalNumber(_ value: Int, scale: Int) -> NSDecimalNumber {
        // JSON出力でDoubleの2進小数誤差が長く出ないよう、10進数として出力する
        NSDecimalNumber(value: value).dividing(by: NSDecimalNumber(mantissa: 1, exponent: Int16(scale), isNegative: false))
    }

    // MARK: - CSV（Excel 互換・UTF-8 BOM付き）

    private func generateCSV() -> String {
        func escape(_ s: String) -> String {
            guard s.contains(",") || s.contains("\"") || s.contains("\n") || s.contains("\r") else { return s }
            return "\"" + s.replacingOccurrences(of: "\"", with: "\"\"") + "\""
        }

        let L = { NSLocalizedString($0, comment: "") }
        var headers = [
            escape(L("record.datetime")),
            escape(L("record.category")),
        ]
        for kind in visibleKinds {
            switch kind {
            case .bp:
                headers.append(escape(L("metric.systolic.mmHg")))
                headers.append(escape(L("metric.diastolic.mmHg")))
                headers.append(escape(L("bp.side.title")))
            case .pulse:    headers.append(escape(L("metric.heartRate.bpm")))
            case .temp:     headers.append(escape(L("metric.bodyTemp.celsius")))
            case .weight:   headers.append(escape(L("metric.weight.kg")))
            case .bodyFat:  headers.append(escape(L("metric.bodyFat.percent")))
            case .skMuscle: headers.append(escape(L("metric.skeletalMuscle.percent")))
            default: break
            }
        }
        // 睡眠の列は、対象に睡眠の入力がある場合だけ足す
        let includesSleep = targetRecords.contains { $0.sleepEntry.hasAnyValue }
        if includesSleep {
            headers.append(escape(L("sleep.start")))
            headers.append(escape(L("sleep.duration")))
        }
        headers += [
            escape(L("record.cautionFlag")),
            escape(L("record.memo1")),
            escape(L("record.memo2")),
            escape(L("record.device")),
        ]

        let df = AppDateCalendar.formatter()
        df.setLocalizedDateFormatFromTemplate("yMdEEEEEHmm")

        var rows: [String] = []
        // 測定の表。症状だけを書き出すときは出さない
        let includesMeasurementTable = domain.includesMeasurement
            && (!targetRecords.isEmpty || targetSymptoms.isEmpty)
        if includesMeasurementTable { rows.append(headers.joined(separator: ",")) }
        for r in targetRecords {
            var fields = [escape(df.string(from: r.dateTime)), escape(r.dateOpt.displayName)]
            for kind in visibleKinds {
                switch kind {
                case .bp:
                    fields.append(r.nBpHi_mmHg > 0 ? "\(r.nBpHi_mmHg)" : "")
                    fields.append(r.nBpLo_mmHg > 0 ? "\(r.nBpLo_mmHg)" : "")
                    fields.append(r.bpSide.isDefined ? escape(r.bpSide.code) : "")
                case .pulse:
                    fields.append(r.nPulse_bpm > 0 ? "\(r.nPulse_bpm)" : "")
                case .temp:
                    fields.append(r.nTemp_10c > 0 ? String(format: "%.1f", Double(r.nTemp_10c) / 10.0) : "")
                case .weight:
                    fields.append(r.nWeight_10Kg > 0 ? String(format: "%.1f", Double(r.nWeight_10Kg) / 10.0) : "")
                case .bodyFat:
                    fields.append(r.nBodyFat_10p > 0 ? String(format: "%.1f", Double(r.nBodyFat_10p) / 10.0) : "")
                case .skMuscle:
                    fields.append(r.nSkMuscle_10p > 0 ? String(format: "%.1f", Double(r.nSkMuscle_10p) / 10.0) : "")
                default: break
                }
            }
            if includesSleep {
                fields.append(r.dSleepStart.map { escape(df.string(from: $0)) } ?? "")
                // 不眠・10時間超も読めるよう、画面と同じ表記で出す
                fields.append(r.nSleep_min != 0 ? escape(SleepEntry.durationText(r.nSleep_min)) : "")
            }
            fields += [r.bCaution ? "1" : "", escape(r.sNote1), escape(r.sNote2), escape(r.sEquipment)]
            rows.append(fields.joined(separator: ","))
        }

        // 症状の表。列が測定と違うので、空行を挟んで別の表として続ける
        if !targetSymptoms.isEmpty {
            if !rows.isEmpty { rows.append("") }
            rows.append(symptomCSVHeaders().map(escape).joined(separator: ","))
            for record in targetSymptoms {
                rows.append(symptomCSVFields(record, dateFormatter: df).map(escape).joined(separator: ","))
            }
        }

        // UTF-8 BOM を先頭に付加することで Excel が文字化けなく開ける
        return "\u{FEFF}" + rows.joined(separator: "\r\n")
    }

    private func symptomCSVHeaders() -> [String] {
        let L = { NSLocalizedString($0, comment: "") }
        let metric = { (key: String, unit: String) in "\(L(key)) (\(unit))" }
        return [
            L("symptom.startAt"),
            L("symptom.endAt"),
            L("symptom.section.symptom"),
            L("symptom.severity"),
            L("export.symptom.duration"),
            L("symptom.section.trigger"),
            L("symptom.section.remedy"),
            metric("analysis.environment.metric.outdoorTemp", "℃"),
            metric("analysis.environment.metric.outdoorHumidity", "%"),
            metric("analysis.environment.metric.stationPressure", "hPa"),
            metric("analysis.environment.metric.pressureDelta", "hPa"),
            metric("analysis.environment.metric.indoorTemp", "℃"),
            metric("analysis.environment.metric.indoorHumidity", "%"),
            metric("analysis.environment.metric.devicePressure", "hPa"),
            L("symptom.section.note"),
        ]
    }

    /// 症状1件の CSV の値。0℃・0%は有効値なので入力有無フラグで出し分ける
    private func symptomCSVFields(_ r: SymptomRecord, dateFormatter df: DateFormatter) -> [String] {
        let decimal = { (value: Int) in String(format: "%.1f", Double(value) / 10.0) }
        let end: String
        if let endAt = r.endAt {
            end = df.string(from: endAt)
        } else {
            end = r.bOngoing
                ? String(localized: "analysis.ongoing")
                : String(localized: "symptom.progress.finishedUnknown")
        }
        return [
            df.string(from: r.startAt),
            end,
            SymptomExportText.symptomName(r),
            NSLocalizedString(r.severity.labelKey, comment: ""),
            SymptomExportText.duration(r) ?? "",
            SymptomExportText.triggerNames(r).joined(separator: "・"),
            SymptomExportText.remedyNames(r).joined(separator: "・"),
            r.bTempSet ? decimal(r.nTemp_10c) : "",
            r.bHumiditySet ? "\(r.nHumidity_p)" : "",
            r.nPressure_10hpa != 0 ? decimal(r.nPressure_10hpa) : "",
            r.bPressureDelta24hSet ? decimal(r.nPressureDelta24h_10hpa) : "",
            r.bIndoorTempSet ? decimal(r.nIndoorTemp_10c) : "",
            r.bIndoorHumiditySet ? "\(r.nIndoorHumidity_p)" : "",
            r.nDevicePressure_10hpa != 0 ? decimal(r.nDevicePressure_10hpa) : "",
            r.sNote,
        ]
    }

    // MARK: - PDF（A4 改ページ対応）

    @MainActor
    private func generatePDF() -> Data {
        let pages = paginateRows(targetRows)
        var mediaBox = CGRect(x: 0, y: 0, width: PDFLayout.pageW, height: PDFLayout.pageH)
        let pdfData = NSMutableData()
        guard let consumer = CGDataConsumer(data: pdfData),
              let ctx = CGContext(consumer: consumer, mediaBox: &mediaBox, nil) else { return Data() }

        for (i, pageRecords) in pages.enumerated() {
            let view = ExportPDFPageView(
                rows: pageRecords,
                // 症状だけを書き出すときは、測定の列を出さない
                visibleKinds: domain.includesMeasurement ? visibleKinds : [],
                symptomOnly: domain == .symptom,
                fromDate: fromDate, toDate: toDate,
                pageNumber: i + 1, totalPages: pages.count, isFirstPage: i == 0
            )
            let renderer = ImageRenderer(content: view)
            renderer.proposedSize = ProposedViewSize(width: PDFLayout.pageW, height: PDFLayout.pageH)
            ctx.beginPDFPage(nil)
            renderer.render { _, renderFn in renderFn(ctx) }
            ctx.endPDFPage()
        }
        ctx.closePDF()
        return pdfData as Data
    }

    private func paginateRows(_ rows: [RecordListRow]) -> [[RecordListRow]] {
        var pages: [[RecordListRow]] = []
        var current: [RecordListRow] = []
        var remaining = PDFLayout.usableH(isFirst: true)

        for r in rows {
            let h = PDFLayout.estimatedRowH(r)
            if current.isEmpty || remaining >= h {
                current.append(r)
                remaining -= h
            } else {
                pages.append(current)
                current = [r]
                remaining = PDFLayout.usableH(isFirst: false) - h
            }
        }
        if !current.isEmpty { pages.append(current) }
        return pages.isEmpty ? [[]] : pages
    }
}

// MARK: - PDF レイアウト定数

private enum PDFLayout {
    static let pageW:     CGFloat = 595
    static let pageH:     CGFloat = 842
    static let margin:    CGFloat = 16
    static let contentW:  CGFloat = pageW - margin * 2   // 563
    static let dateColW:  CGFloat = 128
    // 区分名は全角4文字または半角8文字まで欠けない幅を確保する
    static let optColW:   CGFloat = 64
    static let notesW:    CGFloat = contentW - dateColW  // 435
    static let rowH:      CGFloat = 22
    static let memoLineH: CGFloat = 14
    static let divH:      CGFloat = 1
    static let titleH:    CGFloat = 46
    static let colHeadH:  CGFloat = 22
    static let footerH:   CGFloat = 18

    static func usableH(isFirst: Bool) -> CGFloat {
        pageH - margin * 2
            - (isFirst ? titleH : 0)
            - colHeadH - divH - footerH
    }

    @MainActor
    static func estimatedRowH(_ row: RecordListRow) -> CGFloat {
        switch row {
        case .measurement(let r):
            // 測定場所・メモは記録セルと同じく1行だけ表示する
            let memoLine = PDFMemoLineBuilder.line(for: r)
            guard !memoLine.isEmpty else { return rowH + divH }
            return rowH + memoLineH + 3 + divH
        case .symptom(let r):
            // 直前の状況・対処・環境・メモは最大2行まで出すので、2行分を見込む
            guard !SymptomExportText.detailLine(r).isEmpty else { return rowH + divH }
            return rowH + memoLineH * 2 + 3 + divH
        }
    }
}

private enum PDFMemoLineBuilder {
    static func line(for record: BodyRecord) -> String {
        [record.sEquipment, record.sNote1, record.sNote2]
            .compactMap(firstNonEmptyLine)
            .joined(separator: "  ")
    }

    private static func firstNonEmptyLine(_ text: String) -> String? {
        text.components(separatedBy: .newlines).first { !$0.isEmpty }
    }
}

// MARK: - PDF ページビュー

private struct ExportPDFPageView: View {
    let rows: [RecordListRow]
    let visibleKinds: [GraphKind]
    /// 症状だけの書き出し。区分列の見出しを程度にする
    let symptomOnly: Bool
    let fromDate: Date
    let toDate: Date
    let pageNumber: Int
    let totalPages: Int
    let isFirstPage: Bool

    private static let dtdf: DateFormatter = {
        let f = AppDateCalendar.formatter()
        f.setLocalizedDateFormatFromTemplate("yMdEEEEEHmm")
        return f
    }()
    private static let datedf: DateFormatter = {
        let f = AppDateCalendar.formatter()
        f.dateStyle = .short
        f.timeStyle = .none
        return f
    }()
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if isFirstPage {
                HStack(alignment: .top) {
                    Text("app.name")
                        .font(.title2.bold())
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 8)
                    VStack(alignment: .trailing, spacing: 1) {
                        Text(Self.datedf.string(from: fromDate)
                             + String(localized: "format.range.separator")
                             + Self.datedf.string(from: toDate))
                        Text(NSLocalizedString("export.created", comment: "")
                             + " " + Self.datedf.string(from: Date()))
                    }
                    .font(.caption)
                    .foregroundStyle(.secondary)
                }
                .padding(.bottom, 8)
            }
            pdfHeaderRow
            Divider().background(Color.gray)
            ForEach(rows) { row in
                switch row {
                case .measurement(let record): pdfDataRow(record)
                case .symptom(let record):     pdfSymptomRow(record)
                }
                Divider()
            }
            Spacer(minLength: 0)
            HStack {
                Spacer()
                Text("\(pageNumber) / \(totalPages)")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(PDFLayout.margin)
        .frame(width: PDFLayout.pageW, height: PDFLayout.pageH, alignment: .topLeading)
        .background(Color.white)
    }

    private var pdfHeaderRow: some View {
        HStack(spacing: 0) {
            Text("record.datetime")
                .frame(width: PDFLayout.dateColW, alignment: .leading).padding(3)
            Text(LocalizedStringKey(symptomOnly ? "symptom.severity" : "record.category"))
                .frame(width: PDFLayout.optColW, alignment: .center).padding(3)
            ForEach(visibleKinds, id: \.rawValue) { kind in
                ForEach(Array(pdfColumnHeaders(kind).enumerated()), id: \.offset) { _, header in
                    Text(header)
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(width: pdfCellWidth(kind), alignment: .center)
                        .padding(3)
                }
            }
        }
        .font(.caption.bold())
        .background(Color(UIColor.systemGray5))
    }

    private func pdfDataRow(_ r: BodyRecord) -> some View {
        let memoLine = PDFMemoLineBuilder.line(for: r)
        return VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 0) {
                Text(Self.dtdf.string(from: r.dateTime))
                    .lineLimit(1)
                    .frame(width: PDFLayout.dateColW, alignment: .leading).padding(3)
                Text(r.dateOpt.displayName)
                    .lineLimit(1)
                    .allowsTightening(true)
                    .minimumScaleFactor(0.6)
                    .frame(width: PDFLayout.optColW, alignment: .center).padding(3)
                ForEach(visibleKinds, id: \.rawValue) { kind in
                    ForEach(Array(pdfCellValues(r, kind).enumerated()), id: \.offset) { _, value in
                        Text(value.isEmpty ? "-" : value)
                            .frame(width: pdfCellWidth(kind), alignment: .trailing)
                            .padding(3)
                            .foregroundStyle(value.isEmpty ? Color.secondary.opacity(0.4) : .primary)
                    }
                }
            }
            if !memoLine.isEmpty {
                // 測定場所・メモ1・メモ2は記録セルと同じ順序で1行表示する
                Text(memoLine)
                    .lineLimit(1)
                    .foregroundStyle(.secondary)
                    .frame(width: PDFLayout.notesW - 6, alignment: .leading)
                    .clipped()
                    .padding(.leading, PDFLayout.dateColW + 3)
                    .padding(.trailing, 3)
                    .padding(.bottom, 3)
            }
        }
        .font(.caption)
    }

    /// 症状の行。区分の列に程度を置き、残りの幅に症状名と持続時間、
    /// 2行目に直前の状況・対処・環境・メモをまとめる
    private func pdfSymptomRow(_ r: SymptomRecord) -> some View {
        let detail = SymptomExportText.detailLine(r)
        return VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 0) {
                Text(Self.dtdf.string(from: r.startAt))
                    .lineLimit(1)
                    .frame(width: PDFLayout.dateColW, alignment: .leading).padding(3)
                Text(LocalizedStringKey(r.severity.labelKey))
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
                    .frame(width: PDFLayout.optColW, alignment: .center).padding(3)
                (Text(SymptomExportText.symptomName(r)).bold()
                    + Text(verbatim: SymptomExportText.duration(r).map { "  \($0)" } ?? ""))
                    .lineLimit(1)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(3)
            }
            if !detail.isEmpty {
                Text(detail)
                    .lineLimit(2)
                    .foregroundStyle(.secondary)
                    .frame(width: PDFLayout.notesW - 6, alignment: .leading)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.leading, PDFLayout.dateColW + 3)
                    .padding(.trailing, 3)
                    .padding(.bottom, 3)
            }
        }
        .font(.caption)
    }

    private func pdfColumnHeaders(_ kind: GraphKind) -> [String] {
        switch kind {
        case .bp:
            return [NSLocalizedString("metric.systolic.mmHg.short", comment: ""),
                    NSLocalizedString("metric.diastolic.mmHg.short", comment: "")]
        case .pulse:    return [NSLocalizedString("metric.heartRate.bpm.short", comment: "")]
        case .temp:     return [NSLocalizedString("metric.bodyTemp.celsius", comment: "")]
        case .weight:   return [NSLocalizedString("metric.weight.kg", comment: "")]
        case .bodyFat:  return [NSLocalizedString("metric.bodyFat.percent.short", comment: "")]
        case .skMuscle: return [NSLocalizedString("metric.skeletalMuscle.percent.short", comment: "")]
        default:        return []
        }
    }

    private func pdfCellValues(_ r: BodyRecord, _ kind: GraphKind) -> [String] {
        switch kind {
        case .bp:       return [r.displayBpHi, r.displayBpLo]
        case .pulse:    return [r.displayPulse]
        case .temp:     return [r.displayTemp]
        case .weight:   return [r.displayWeight]
        case .bodyFat:  return [r.displayBodyFat]
        case .skMuscle: return [r.displaySkMuscle]
        default:        return []
        }
    }

    private func pdfCellWidth(_ kind: GraphKind) -> CGFloat {
        switch kind {
        case .bp:       return 46
        case .pulse:    return 44
        case .temp:     return 44
        case .weight:   return 48
        case .bodyFat:  return 50
        case .skMuscle: return 50
        default:        return 0
        }
    }
}

// MARK: - 症状の書き出し用テキスト

/// PDF・CSV で使う症状の表示文字列。タグ名は利用者が付けた名前を優先する
@MainActor
private enum SymptomExportText {
    private static var settings: AppSettings { AppSettings.shared }

    static func symptomName(_ r: SymptomRecord) -> String {
        (settings.symptomTags.tag(for: r.sSymptomID) ?? SymptomTag(id: r.sSymptomID)).symptomDisplayName
    }

    static func triggerNames(_ r: SymptomRecord) -> [String] {
        let names = r.triggerIDs.map {
            (settings.triggerTags.tag(for: $0) ?? SymptomTag(id: $0)).triggerDisplayName
        }
        return names.isEmpty ? [String(localized: "trigger.select.unselected")] : names
    }

    static func remedyNames(_ r: SymptomRecord) -> [String] {
        r.medicineIDs.map { (settings.medicineTags.tag(for: $0) ?? SymptomTag(id: $0)).medicineDisplayName }
    }

    /// 持続時間。継続中は「〜経過」の表記にする
    static func duration(_ r: SymptomRecord) -> String? {
        guard let duration = r.duration else { return nil }
        let text = SymptomDurationFormatter.string(from: duration)
        guard r.needsEnding else { return text }
        return String(format: NSLocalizedString("symptom.duration.ongoing", comment: ""), text)
    }

    /// 環境の要約。0℃・0%は有効値なので入力有無フラグで出し分ける
    static func environmentSummary(_ r: SymptomRecord) -> String {
        let decimal = { (value: Int) in String(format: "%.1f", Double(value) / 10.0) }
        var parts: [String] = []
        if r.bTempSet { parts.append("\(decimal(r.nTemp_10c))℃") }
        if r.bHumiditySet { parts.append("\(r.nHumidity_p)%") }
        if r.nPressure_10hpa != 0 { parts.append("\(decimal(r.nPressure_10hpa))hPa") }
        if r.bPressureDelta24hSet {
            let sign = r.nPressureDelta24h_10hpa > 0 ? "+" : ""
            parts.append("24h \(sign)\(decimal(r.nPressureDelta24h_10hpa))hPa")
        }
        var indoor: [String] = []
        if r.bIndoorTempSet { indoor.append("\(decimal(r.nIndoorTemp_10c))℃") }
        if r.bIndoorHumiditySet { indoor.append("\(r.nIndoorHumidity_p)%") }
        if r.nDevicePressure_10hpa != 0 { indoor.append("\(decimal(r.nDevicePressure_10hpa))hPa") }
        if !indoor.isEmpty {
            parts.append(String(localized: "environment.summary.indoorLabel") + " " + indoor.joined(separator: " "))
        }
        return parts.joined(separator: " ")
    }

    /// PDF の2行目。空の項目は出さない
    static func detailLine(_ r: SymptomRecord) -> String {
        var parts: [String] = []
        let triggers = triggerNames(r)
        if !triggers.isEmpty {
            parts.append(String(localized: "symptom.section.trigger") + ": " + triggers.joined(separator: "・"))
        }
        let remedies = remedyNames(r)
        if !remedies.isEmpty {
            parts.append(String(localized: "symptom.section.remedy") + ": " + remedies.joined(separator: "・"))
        }
        let environment = environmentSummary(r)
        if !environment.isEmpty {
            parts.append(String(localized: "environment.title") + ": " + environment)
        }
        if let note = r.sNote.components(separatedBy: .newlines).first(where: { !$0.isEmpty }) {
            parts.append(note)
        }
        return parts.joined(separator: "  ")
    }
}

// MARK: - 書き出しファイル書込（テスト可能な純粋 I/O）

/// 書き出しデータを指定 URL へ書き込むユーティリティ。
/// 成功したら URL、失敗（容量不足・権限・書込先ディレクトリ不在など）なら nil を返す。
/// nil のとき呼び出し側は共有シートや完了表示へ進まない。
enum ExportFileWriter {
    @MainActor
    static func write(to url: URL, data: Data) -> URL? {
        do {
            try data.write(to: url, options: .atomic)
            return url
        } catch {
            AppAnalytics.shared.record(error: error, name: "export_file_write_failed")
            return nil
        }
    }
}
