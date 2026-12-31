//
//  グラフ画面
//  指定期間の時系列チャート表示、PDF出力、グラフ設定導線をまとめる
//
import SwiftUI
import SwiftData
import Charts

// MARK: - スクロール位置キャプチャ

private final class ScrollCapture: @unchecked Sendable {
    var positions: [GraphKind: Date] = [:]
}
private struct ScrollCaptureKey: EnvironmentKey {
    static let defaultValue = ScrollCapture()
}
extension EnvironmentValues {
    fileprivate var scrollCapture: ScrollCapture {
        get { self[ScrollCaptureKey.self] }
        set { self[ScrollCaptureKey.self] = newValue }
    }
}

private struct ExportScrollDateKey: EnvironmentKey {
    static let defaultValue: Date? = nil
}
extension EnvironmentValues {
    fileprivate var exportScrollDate: Date? {
        get { self[ExportScrollDateKey.self] }
        set { self[ExportScrollDateKey.self] = newValue }
    }
}

// MARK: - 表示期間

enum GraphPeriod: Int, CaseIterable, Identifiable {
    case week        = 7
    case month       = 30
    case threeMonths = 90
    case sixMonths   = 180
    case year        = 365

    var id: Int { rawValue }

    var label: String {
        switch self {
        case .week:        return "period.week"
        case .month:       return "period.month"
        case .threeMonths: return "period.threeMonths"
        case .sixMonths:   return "period.sixMonths"
        case .year:        return "period.year"
        }
    }

    var shortLabel: String {
        switch self {
        case .week:        return "period.week.short"
        case .month:       return "period.month.short"
        case .threeMonths: return "period.threeMonths.short"
        case .sixMonths:   return "period.sixMonths.short"
        case .year:        return "period.year.short"
        }
    }

    var domainSeconds: Int { rawValue * 24 * 3600 }

    var xAxisCount: Int {
        switch self {
        case .week:        return 7
        case .month:       return 6
        case .threeMonths: return 6
        case .sixMonths:   return 6
        case .year:        return 6
        }
    }
}

// MARK: - GraphView

struct GraphView: View {
    /// バックグラウンドでプリフェッチする日数将来 730・1095 等に変更可能
    private static let preloadDays = 365

    @State private var period: GraphPeriod = .month
    @State private var showSettings = false
    @State private var didPrefetchFullRange = false
    /// フェーズ1: デフォルト期間分だけ即クエリ（高速初期表示）
    @State private var cutoffDate = AppDateCalendar.gregorian.date(
        byAdding: .day, value: -GraphPeriod.month.rawValue, to: Date()
    ) ?? Date()

    var body: some View {
        NavigationStack {
            GraphContentView(
                cutoffDate: cutoffDate,
                period: $period,
                isWaitingForPrefetch: !didPrefetchFullRange
            )
                .navigationTitle("tab.graph")
                // 大きいタイトルを使わず、中央固定タイトルだけにする
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .primaryAction) {
                        Button { showSettings = true } label: {
                            Image(systemName: "slider.horizontal.3")
                        }
                    }
                }
                .sheet(isPresented: $showSettings) {
                    let content = NavigationStack {
                        GraphSettingsView(isModal: true)
                    }
                    if AppSettings.shared.fontScale.followsSystem {
                        content
                    } else {
                        content.dynamicTypeSize(AppSettings.shared.fontScale.dynamicTypeSize)
                    }
                }
                // フェーズ2: 初期表示後にプリフェッチ範囲まで拡張（横スクロール対応）
                .task { await prefetchFullRange() }
                .onChange(of: period) { _, newPeriod in
                    AppAnalytics.shared.logFeature(
                        "graph_period_select",
                        parameters: ["period_days": newPeriod.rawValue]
                    )
                    Task { @MainActor in
                        // 子ビューのプログレス描画を先に済ませてから@Query範囲を広げる
                        try? await Task.sleep(for: .milliseconds(80))
                        expandCutoffIfNeeded(days: newPeriod.rawValue)
                    }
                }
        }
    }

    /// 初期レンダリング完了を待ってから cutoffDate を拡張する
    private func prefetchFullRange() async {
        // 初回表示と最初の操作を優先し、広い期間の取得は少し遅らせる
        try? await Task.sleep(for: .milliseconds(900))
        expandCutoffIfNeeded(days: Self.preloadDays)
        didPrefetchFullRange = true
    }

    /// target が現在の cutoffDate より古ければ cutoffDate を更新する
    private func expandCutoffIfNeeded(days: Int) {
        let target = AppDateCalendar.gregorian.date(byAdding: .day, value: -days, to: Date()) ?? Date()
        if target < cutoffDate {
            cutoffDate = target
        }
    }
}

// MARK: - GraphContentView

/// period に応じた日付範囲で @Query を組み立てる内部ビュー
/// cutoffDate が変わると SwiftUI が再初期化し @Query が再実行される
private struct GraphContentView: View {
    private static let initialChartCount = 2
    private static let chartBatchCount = 2
    private static let chartBatchDelayMS = 120

    @Query private var records: [BodyRecord]
    @Binding var period: GraphPeriod
    let isWaitingForPrefetch: Bool

    private var settings: AppSettings { AppSettings.shared }
    @State private var chartWidth: CGFloat = 390
    @State private var isExporting = false
    @State private var isUpdatingPeriod = false
    /// チャートに渡す実表示用 period。period @Binding 変更後、overlay 描画フレームを挟んでから更新する
    @State private var displayedPeriod: GraphPeriod
    @State private var scrollCapture = ScrollCapture()
    @State private var stagedChartCount = GraphContentView.initialChartCount
    /// ドラッグ中だけ使う一時的な追加高さ（リサイズ中に @Observable 更新が連鎖して描画がブレるのを避ける）
    @State private var draftExtraHeights: [Int: CGFloat] = [:]

    init(
        cutoffDate: Date,
        period: Binding<GraphPeriod>,
        isWaitingForPrefetch: Bool
    ) {
        let predicate = #Predicate<BodyRecord> {
            cutoffDate <= $0.dateTime && $0.dateTime < bodyRecordGoalDate
        }
        _records = Query(filter: predicate, sort: \BodyRecord.dateTime, order: .reverse)
        _period = period
        _displayedPeriod = State(initialValue: period.wrappedValue)
        self.isWaitingForPrefetch = isWaitingForPrefetch
    }

    var body: some View {
        Group {
            if records.isEmpty && isWaitingForPrefetch {
                // 初期範囲に記録がない場合は、広い範囲の取得完了まで No Data を出さない
                ProgressView()
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if records.isEmpty {
                ContentUnavailableView(
                    "empty.noData",
                    systemImage: "chart.line.uptrend.xyaxis"
                )
            } else {
                scrollContent
            }
        }
        .overlay { if isExporting { exportingOverlay } }
        .overlay {
            // フェードアニメを使わずスナップ表示。フェード中にメイン占有で
            // 中途半端な半透明で凍結する問題を避ける
            if isUpdatingPeriod { periodUpdatingOverlay.transition(.identity) }
        }
        // ピルアニメ完了後、AZRadioPicker側でプログレス描画時間を確保してから再描画する
        .onChange(of: period) { _, newPeriod in
            // 重い再描画開始
            displayedPeriod = newPeriod
            // 描画完了後に overlay を解除
            Task { @MainActor in
                await Task.yield()
                try? await Task.sleep(for: .milliseconds(30))
                isUpdatingPeriod = false
            }
        }
        // 区分のアイコン・名称・色を変更したらグラフ表示も再生成する
        .id(settings.dateOptAppearanceRevision)
        // グラフ図表は特大以上で凡例や軸が崩れるため、大相当を上限にする
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
        .environment(\.scrollCapture, scrollCapture)
        .toolbar {
            ToolbarItem(placement: .topBarLeading) {
                Button {
                    Task { @MainActor in
                        isExporting = true
                        defer { isExporting = false }
                        try? await Task.sleep(for: .milliseconds(50))
                        doExport()
                    }
                } label: {
                    Image(systemName: "square.and.arrow.up")
                }
                .disabled(records.isEmpty || isExporting)
            }
            // 図表の操作説明は画面名の右から開く
            ToolbarItem(placement: .principal) {
                ScreenTitleWithHelp(title: Text("tab.graph").font(.headline), helpTitle: Text("tab.graph")) {
                    // 左上の出力、右上の設定、その下の図表の順に案内する
                    HelpRow("square.and.arrow.up", "help.graph.export")
                    HelpRow("slider.horizontal.3", "help.graph.settings")
                    HelpRow("chart.xyaxis.line", "help.graph")
                }
            }
        }
    }

    private var exportingOverlay: some View {
        ZStack {
            Color.black.opacity(0.3).ignoresSafeArea()
            VStack(spacing: 14) {
                ProgressView()
                    .progressViewStyle(.circular)
                    .scaleEffect(1.4)
                Text(String(format: String(localized: "export.generating"), "PDF"))
                    .font(.subheadline.weight(.medium))
            }
            .padding(.horizontal, 28)
            .padding(.vertical, 22)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16))
        }
    }

    /// 期間切替中のプログレス
    private var periodUpdatingOverlay: some View {
        ZStack {
            Color.black.opacity(0.25).ignoresSafeArea()
            VStack(spacing: 12) {
                ProgressView()
                    .progressViewStyle(.circular)
                    .scaleEffect(1.4)
                Text("loading.updating")
                    .font(.subheadline.weight(.medium))
            }
            .padding(.horizontal, 28)
            .padding(.vertical, 22)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16))
        }
        .allowsHitTesting(false)
    }

    private var scrollContent: some View {
        ScrollView(.vertical) {
            VStack(spacing: 0) {
                LazyVStack(spacing: 0) {
                    // 対象期間はDynamic Typeで欠けにくいラジオPickerで選ぶ
                    AZRadioPicker(
                        options: GraphPeriod.allCases,
                        selection: $period,
                        minOptionWidth: 0,
                        maxOptionWidth: 120,
                        horizontalPadding: 12,
                        optionSpacing: 4,
                        groupPadding: 2,
                        wrapsOptions: false,
                        fillsWidth: true,
                        onTap: { _ in
                            // ピル完了直後にプログレスを出し、再描画開始までの空白をなくす
                            isUpdatingPeriod = true
                        }
                    ) { p in
                        // 期間ラジオはLargeでも1行に収めるため短縮表記を使う
                        Text(LocalizedStringKey(p.shortLabel))
                    }
                    .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
                    .padding(.bottom, 8)

                    ForEach(stagedGraphKinds, id: \.self) { kind in
                        graphPanel(kind: kind)
                    }
                }
                .padding(.horizontal)
                .padding(.vertical, 12)
            }
            .onGeometryChange(for: CGFloat.self, of: { $0.size.width }) { chartWidth = $0 }
        }
        // グラフ画面では右端のスクロール表示を出さず、チャート表示を優先する
        .scrollIndicators(.hidden)
        .environment(\.chartAvailableWidth, chartWidth)
        .task(id: graphStageID) {
            await revealCharts(total: visibleGraphKinds.count)
        }
    }

    private var visibleGraphKinds: [GraphKind] {
        let hidden = Set(settings.graphHiddenPanels)
        return settings.graphDisplayOrder.compactMap { raw in
            guard !hidden.contains(raw) else { return nil }
            return GraphKind(rawValue: raw)
        }
    }

    private var stagedGraphKinds: [GraphKind] {
        Array(visibleGraphKinds.prefix(min(stagedChartCount, visibleGraphKinds.count)))
    }

    private var graphStageID: String {
        visibleGraphKinds.map { String($0.rawValue) }.joined(separator: "|")
    }

    @MainActor
    private func revealCharts(total: Int) async {
        // 初回は上部に見える分だけ作り、その後に残りを小分けで作る
        stagedChartCount = min(Self.initialChartCount, total)
        while stagedChartCount < total {
            try? await Task.sleep(for: .milliseconds(Self.chartBatchDelayMS))
            stagedChartCount = min(stagedChartCount + Self.chartBatchCount, total)
        }
    }

    // MARK: - グラフ高さ可変ハンドル

    /// グラフ下端にあるリサイズハンドル。
    /// ドラッグ中はローカル `current` を更新し、確定時にだけ AppSettings へ反映する。
    private struct ChartResizeHandle: View {
        let current: CGFloat
        let onDrag: (CGFloat) -> Void
        let onCommit: (CGFloat) -> Void

        @State private var dragStartValue: CGFloat? = nil
        private static let minExtra: CGFloat = -60
        private static let maxExtra: CGFloat = 400

        var body: some View {
            // ハンドルの中心付近だけタップ・ドラッグ判定。両端は反応しない。
            HStack(spacing: 0) {
                Spacer(minLength: 0)
                Capsule()
                    .fill(Color(.tertiaryLabel))
                    .frame(width: 56, height: 5)
                    .padding(.vertical, 8)          // 高さは従来通り（5+8+8 = 21pt の当たり判定）
                    .contentShape(Rectangle())
                    .gesture(
                        // .global にすることで、グラフ伸縮によりハンドル位置が動いても
                        // ドラッグの基準位置がズレず、揺れ戻りが発生しなくなる
                        DragGesture(minimumDistance: 2, coordinateSpace: .global)
                            .onChanged { value in
                                if dragStartValue == nil { dragStartValue = current }
                                let next = min(max((dragStartValue ?? 0) + value.translation.height,
                                                   Self.minExtra), Self.maxExtra)
                                var transaction = Transaction()
                                transaction.disablesAnimations = true
                                withTransaction(transaction) {
                                    onDrag(next)
                                }
                            }
                            .onEnded { _ in
                                onCommit(current)
                                dragStartValue = nil
                            }
                    )
                Spacer(minLength: 0)
            }
                .accessibilityLabel(Text("graph.resizeHandle"))
                .accessibilityAdjustableAction { direction in
                    let step: CGFloat = 24
                    let next: CGFloat
                    switch direction {
                    case .increment: next = min(current + step, Self.maxExtra)
                    case .decrement: next = max(current - step, Self.minExtra)
                    @unknown default: return
                    }
                    onCommit(next)
                }
        }
    }

    @ViewBuilder
    private func graphPanel(kind: GraphKind) -> some View {
        let stored = CGFloat(settings.graphHeightOverrides[kind.rawValue] ?? 0)
        let effective = draftExtraHeights[kind.rawValue] ?? stored
        VStack(spacing: 0) {
            graphContent(kind: kind)
                .environment(\.chartExtraHeight, effective)
            ChartResizeHandle(
                current: effective,
                onDrag: { value in
                    draftExtraHeights[kind.rawValue] = value
                },
                onCommit: { value in
                    draftExtraHeights[kind.rawValue] = nil
                    settings.graphHeightOverrides[kind.rawValue] = Double(value)
                }
            )
        }
    }

    @ViewBuilder
    private func graphContent(kind: GraphKind) -> some View {
        switch kind {
        case .bp:
            BpChartView(records: records, period: displayedPeriod)
        case .bpAvg:
            BpPpChartView(records: records, period: displayedPeriod, goalValue: settings.goalBpPp)
        case .pulse:
            LineChartView(records: records, keyPath: \.nPulse_bpm,
                          title: kind.title, unit: "unit.bpm",
                          goalValue: settings.goalPulse, period: displayedPeriod,
                          tightDomain: true, usesDateOptFilterAndLineMode: true, kind: kind)
        case .temp:
            LineChartView(records: records, keyPath: \.nTemp_10c,
                          title: kind.title, unit: "unit.celsius",
                          goalValue: settings.goalTemp, decimals: 1, period: displayedPeriod,
                          tightDomain: true, kind: kind)
        case .weight:
            LineChartView(records: records, keyPath: \.nWeight_10Kg,
                          title: kind.title, unit: "unit.kg",
                          goalValue: settings.goalWeight, decimals: 1, period: displayedPeriod,
                          tightDomain: true, showMovingAverage: settings.graphWeightMA, kind: kind)
        case .bmi:
            if settings.graphBMITall > 0 {
                BMIChartView(records: records, heightCm: settings.graphBMITall, period: displayedPeriod, goalValue: settings.goalBMI)
            }
        case .weightChange:
            WeightChangeChartView(records: records, period: displayedPeriod)
        case .bodyFat:
            LineChartView(records: records, keyPath: \.nBodyFat_10p,
                          title: kind.title, unit: "%",
                          goalValue: settings.goalBodyFat, decimals: 1, period: displayedPeriod,
                          tightDomain: true, kind: kind)
        case .skMuscle:
            LineChartView(records: records, keyPath: \.nSkMuscle_10p,
                          title: kind.title, unit: "%",
                          goalValue: settings.goalSkMuscle, decimals: 1, period: displayedPeriod,
                          tightDomain: true, kind: kind)
        }
    }

    // MARK: - PDF エクスポート

    private func doExport() {
        let hidden = Set(settings.graphHiddenPanels)
        let visibleKinds = settings.graphDisplayOrder
            .filter { !hidden.contains($0) }
            .compactMap { GraphKind(rawValue: $0) }

        let pdfW = PDFPanelExporter.contentW
        let panels: [AnyView] = visibleKinds.map { kind in
            AnyView(
                graphPanel(kind: kind)
                    .environment(\.chartAvailableWidth, pdfW)
                    .environment(\.exportScrollDate, scrollCapture.positions[kind])
            )
        }

        let df = AppDateCalendar.formatter()
        df.setLocalizedDateFormatFromTemplate("yMd")
        let now = Date()
        let fromDate = AppDateCalendar.gregorian.date(byAdding: .day, value: -period.rawValue, to: now) ?? now
        let localizedPeriod = NSLocalizedString(period.label, comment: "")
        let subtitle = localizedPeriod + "  " + df.string(from: fromDate) + String(localized: "format.range.separator") + df.string(from: now)
        let title = String(localized: "tab.graph")

        let data = PDFPanelExporter.export(panels: panels, title: title, subtitle: subtitle)
        let tabName = String(localized: "tab.graph")
        let dateTag = Self.exportDateTag()
        guard let url = PDFPanelExporter.writeTempFile(name: "\(tabName)_\(dateTag).pdf", data: data) else { return }

        guard let windowScene = UIApplication.shared.connectedScenes
                .compactMap({ $0 as? UIWindowScene })
                .first(where: { $0.activationState == .foregroundActive }),
              let rootVC = windowScene.windows.first(where: { $0.isKeyWindow })?.rootViewController
        else { return }

        var topVC = rootVC
        while let presented = topVC.presentedViewController { topVC = presented }

        let activityVC = UIActivityViewController(activityItems: [url], applicationActivities: nil)
        topVC.present(activityVC, animated: true)
    }

    private static func exportDateTag() -> String {
        let f = AppDateCalendar.formatter()
        f.dateFormat = "yyyyMMdd"
        return f.string(from: Date())
    }
}

// MARK: - パネル共通部品

/// パネル全体のコンテナ
private struct PanelContainer<Content: View>: View {
    @ViewBuilder let content: () -> Content

    var body: some View {
        VStack(spacing: 0) {
            content()
        }
        .background(.background.secondary)
        .clipShape(RoundedRectangle(cornerRadius: 16))
    }
}

/// 統計ラベル（ラベル: 値 の横1行）
private struct StatCell: View {
    let label: LocalizedStringKey
    let value: String

    var body: some View {
        HStack(spacing: 3) {
            Text(label)
                .font(.caption)
                .foregroundStyle(.tertiary)
            Text(value)
                .font(.caption.monospacedDigit())
                .foregroundStyle(.secondary)
        }
    }
}

/// 選択レコードの詳細行（パネル下部）
private struct SelectionDetailRow: View {
    let record: BodyRecord
    // 区分と日時には利用者の区分色を残し、値には測定項目の色を使う
    let detail: Text
    /// 血圧の詳細でのみ、測定箇所（左右）バッジを出す。脈拍・体重など他項目では出さない。
    var showsBpSide: Bool = false

    private var dateText: String {
        let c = AppDateCalendar.gregorian
        let m  = c.component(.month,  from: record.dateTime)
        let d  = c.component(.day,    from: record.dateTime)
        let h  = c.component(.hour,   from: record.dateTime)
        let mn = c.component(.minute, from: record.dateTime)
        let y  = c.component(.year,   from: record.dateTime)
        return String(format: "%d/%d/%d %d:%02d", y, m, d, h, mn)
    }

    /// 血圧の測定箇所（左右）バッジ。血圧の詳細で、左右が指定されているときだけ出す。
    @ViewBuilder
    private var bpSideBadge: some View {
        if showsBpSide, record.bpSide.isDefined {
            Text(record.bpSide.code)
                .font(.caption2.weight(.bold))
                .foregroundStyle(.white)
                .padding(.horizontal, 5)
                .padding(.vertical, 1)
                .background(Capsule().fill(record.bpSide.badgeColor))
        }
    }

    var body: some View {
        ViewThatFits(in: .horizontal) {
            // 通常サイズ: 1行
            HStack(spacing: 6) {
                Image(systemName: record.dateOpt.icon)
                Text(record.dateOpt.displayName)
                Text(dateText).foregroundStyle(record.dateOpt.color.opacity(0.7))
                Spacer()
                bpSideBadge
                detail.bold()
            }
            // 大文字サイズ: 2行（区分+日時 左寄せ / 値+単位 右寄せ）
            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 6) {
                    Image(systemName: record.dateOpt.icon)
                    Text(record.dateOpt.displayName)
                    Text(dateText).foregroundStyle(record.dateOpt.color.opacity(0.7))
                }
                HStack(spacing: 6) {
                    Spacer(minLength: 0)
                    bpSideBadge
                    detail.bold()
                }
            }
        }
        .foregroundStyle(record.dateOpt.color)
        .font(.footnote)
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
    }
}

// MARK: - 血圧区分の帯

struct BpZone {
    let min: Int; let max: Int; let color: Color
}

// MARK: - BMI区分（端末のリージョンの基準）

struct BMIZone {
    let min: Double; let max: Double; let color: Color; let swatch: Color; let label: String
}

/// BMI 基準の区分を、グラフの背景帯にする（上限なしの区分は 60 まで）
func bmiZones(for standard: BMIStandard) -> [BMIZone] {
    standard.classes.map { c in
        BMIZone(
            min: c.lower,
            max: c.upper ?? 60,
            color: c.category.color.opacity(0.13),
            swatch: c.category.color,
            label: c.category.name
        )
    }
}

// MARK: - 血圧 分布バー

/// JSH ゾーン背景 + 測定範囲カプセル + 平均マーカーを Canvas で描画する横バー
struct BpDistributionBar: View {
    let label: String
    let color: Color
    let values: [Int]
    let zones: [BpZone]
    let barMin: Int
    let barMax: Int

    @Environment(\.colorScheme) private var colorScheme

    private var minVal: Int? { values.min() }
    private var maxVal: Int? { values.max() }
    private var avgVal: Int? {
        guard !values.isEmpty else { return nil }
        return values.reduce(0, +) / values.count
    }

    var body: some View {
        HStack(spacing: 8) {
            Text(LocalizedStringKey(label))
                .font(.caption.bold())
                .foregroundStyle(color)
                .frame(width: 14, alignment: .center)

            Canvas { ctx, size in
                let w = size.width; let h = size.height
                let span = CGFloat(barMax - barMin)
                func xf(_ v: Int) -> CGFloat { CGFloat(v - barMin) / span * w }

                // カプセル形にクリップ
                ctx.clip(to: Path(roundedRect: CGRect(origin: .zero, size: size), cornerRadius: h / 2))

                // ゾーン背景（ダークモードは opacity を増幅）
                let zoneOpacity: CGFloat = colorScheme == .dark ? 5.0 : 1.0
                for z in zones {
                    let x0 = xf(max(z.min, barMin))
                    let x1 = xf(min(z.max, barMax))
                    guard x1 > x0 else { continue }
                    ctx.fill(Path(CGRect(x: x0, y: 0, width: x1 - x0, height: h)),
                             with: .color(z.color.opacity(zoneOpacity)))
                }

                // 測定範囲カプセル（min〜max）
                if let mn = minVal, let mx = maxVal, mx > mn {
                    let rx = xf(mn); let rw = max(6, xf(mx) - rx)
                    ctx.fill(
                        Path(roundedRect: CGRect(x: rx, y: 2, width: rw, height: h - 4), cornerRadius: (h - 4) / 2),
                        with: .color(color.opacity(0.45))
                    )
                }

                // 平均マーカー（白抜き円）
                if let avg = avgVal {
                    let cx = xf(avg); let cy = h / 2; let r: CGFloat = 5
                    ctx.fill(Path(ellipseIn: CGRect(x: cx - r, y: cy - r, width: r * 2, height: r * 2)),
                             with: .color(.white))
                    ctx.stroke(Path(ellipseIn: CGRect(x: cx - r + 1, y: cy - r + 1,
                                                      width: (r - 1) * 2, height: (r - 1) * 2)),
                               with: .color(color), lineWidth: 1.5)
                }
            }
            .frame(height: 16)
        }
    }
}

// MARK: - 共通 X 軸モディファイア

private extension View {
    /// タップのみで日付を選択／解除する（ドラッグは横スクロールへ通過させる）
    func tapToSelectDay(_ selectedDate: Binding<Date?>, validDays: Set<Date>) -> some View {
        chartGesture { proxy in
            SpatialTapGesture()
                .onEnded { tap in
                    let tapX = tap.location.x
                    let tolerancePx: CGFloat = 44  // タップ許容範囲（ポイント）
                    // タップ位置に最も近い有効日をピクセル距離で探す
                    let nearest = validDays.compactMap { day -> (Date, CGFloat)? in
                        guard let x = proxy.position(forX: day) else { return nil }
                        return (day, abs(x - tapX))
                    }.min(by: { $0.1 < $1.1 })
                    guard let (day, distance) = nearest, distance <= tolerancePx else {
                        selectedDate.wrappedValue = nil   // 許容範囲外 → 選択解除
                        return
                    }
                    if let sel = selectedDate.wrappedValue,
                       AppDateCalendar.gregorian.isDate(sel, inSameDayAs: day) {
                        selectedDate.wrappedValue = nil   // 同じ日を再タップ → 解除
                    } else {
                        selectedDate.wrappedValue = day
                    }
                }
        }
    }

    /// 横スクロール可能なX軸スクロール位置をキャプチャし、エクスポート時に再現する
    func standardXAxis(period: GraphPeriod, scrollPosition: Binding<Date>, kind: GraphKind? = nil, oldestDate: Date? = nil, newestDate: Date? = nil) -> some View {
        modifier(StandardXAxisModifier(period: period, scrollPosition: scrollPosition, kind: kind, oldestDate: oldestDate, newestDate: newestDate))
    }
}

private struct StandardXAxisModifier: ViewModifier {
    let period: GraphPeriod
    @Binding var scrollPosition: Date
    let kind: GraphKind?
    let oldestDate: Date?
    let newestDate: Date?
    @Environment(\.scrollCapture) private var scrollCapture
    @Environment(\.exportScrollDate) private var exportScrollDate

    func body(content: Content) -> some View {
        let domainEnd = (newestDate ?? Date()).addingTimeInterval(1 * 24 * 3600)

        if let exportStart = exportScrollDate {
            // PDF エクスポート: 固定ドメイン（スクロールなし）
            let exportEnd = exportStart.addingTimeInterval(TimeInterval(period.domainSeconds))
            content
                .chartXScale(domain: exportStart...exportEnd)
                .chartXAxis { xAxisMarks }
        } else {
            // 通常表示: スクロール可能
            let maxLookback = domainEnd.addingTimeInterval(-730 * 24 * 3600)
            let rawStart = oldestDate.map { max($0, maxLookback) } ?? domainEnd.addingTimeInterval(-TimeInterval(period.domainSeconds))
            let domainStart = min(rawStart.addingTimeInterval(-2 * 24 * 3600), domainEnd)
            content
                .chartXScale(domain: domainStart...domainEnd)
                .chartScrollableAxes(.horizontal)
                .chartXVisibleDomain(length: period.domainSeconds)
                .chartScrollPosition(x: $scrollPosition)
                .onAppear {
                    scrollPosition = domainEnd.addingTimeInterval(-TimeInterval(period.domainSeconds))
                }
                .onChange(of: scrollPosition) { _, new in
                    if let kind { scrollCapture.positions[kind] = new }
                }
                .onChange(of: period) { _, newPeriod in
                    scrollPosition = domainEnd.addingTimeInterval(-TimeInterval(newPeriod.domainSeconds))
                }
                .chartXAxis { xAxisMarks }
        }
    }

    private var xAxisMarks: some AxisContent {
        AxisMarks(values: .automatic(desiredCount: period.xAxisCount)) { value in
            AxisGridLine().foregroundStyle(.gray.opacity(0.2))
            AxisTick()
            AxisValueLabel {
                if let date = value.as(Date.self) {
                    let m = AppDateCalendar.gregorian.component(.month, from: date)
                    let d = AppDateCalendar.gregorian.component(.day, from: date)
                    Text("\(m)/\(d)").font(.caption)
                }
            }
        }
    }
}

// MARK: - 日次集計ヘルパー構造体

private struct DailyBpAvg: Identifiable {
    let date: Date
    let mean: Double
    let pp: Double
    var id: Date { date }
}

private struct DailyLineValue: Identifiable {
    let date: Date
    let avg: Double
    var id: Date { date }
}

private struct DailyCategoryLineValue: Identifiable {
    let date: Date
    let dateOpt: DateOpt
    let avg: Double
    var id: String { "\(dateOpt.rawValue)-\(date.timeIntervalSince1970)" }
}

// MARK: - 血圧グラフパネル

private struct DailyBp: Identifiable {
    let date: Date   // start of day
    let hi: Double
    let lo: Double
    var map: Double { (hi + 2 * lo) / 3 }
    var pp:  Double { hi - lo }
    var id: Date { date }
}

private struct DailyCategoryBp: Identifiable {
    let date: Date
    let dateOpt: DateOpt
    let hi: Double
    let lo: Double
    var id: String { "\(dateOpt.rawValue)-\(date.timeIntervalSince1970)" }
}

struct BpChartView: View {
    let records: [BodyRecord]
    let period: GraphPeriod

    private let cal = AppDateCalendar.gregorian
    private var settings: AppSettings { AppSettings.shared }
    @State private var selectedDate: Date?
    @State private var scrollPosition: Date = Date()
    @Environment(\.chartAvailableWidth) private var chartWidth
    @Environment(\.chartExtraHeight) private var chartExtraHeight
    @ScaledMetric(relativeTo: .body) private var scaledBase: CGFloat = 150

    private var validRecords: [BodyRecord] {
        records.filter { $0.nBpHi_mmHg > 0 && $0.nBpLo_mmHg > 0 }
            .sorted { $0.dateTime < $1.dateTime }
    }
    private var hiddenDateOptRawValues: Set<Int> {
        Set(settings.graphBpHiddenDateOpts)
    }
    private var visibleRecords: [BodyRecord] {
        let hidden = hiddenDateOptRawValues
        return validRecords.filter { record in
            // 未使用区分は凡例にも出さず、血圧グラフにも描画しない
            guard let dateOpt = DateOpt(rawValue: record.nDateOpt), dateOpt.isDefined else { return false }
            return !hidden.contains(dateOpt.rawValue)
        }
    }
    private var periodStart: Date {
        cal.date(byAdding: .day, value: -period.rawValue, to: Date()) ?? Date()
    }
    private var periodRecords: [BodyRecord] { visibleRecords.filter { periodStart <= $0.dateTime } }

    private func dayStart(_ date: Date) -> Date { cal.startOfDay(for: date) }

    private var dailyAverages: [DailyBp] {
        let grouped = Dictionary(grouping: visibleRecords) { dayStart($0.dateTime) }
        return grouped.map { date, recs in
            let hi = Double(recs.map(\.nBpHi_mmHg).reduce(0, +)) / Double(recs.count)
            let lo = Double(recs.map(\.nBpLo_mmHg).reduce(0, +)) / Double(recs.count)
            return DailyBp(date: date, hi: hi, lo: lo)
        }.sorted { $0.date < $1.date }
    }

    private var dailyCategoryAverages: [DailyCategoryBp] {
        let grouped = Dictionary(grouping: visibleRecords) { record in
            "\(record.nDateOpt)-\(dayStart(record.dateTime).timeIntervalSince1970)"
        }
        return grouped.compactMap { _, recs in
            guard let first = recs.first,
                  let dateOpt = DateOpt(rawValue: first.nDateOpt), dateOpt.isDefined else { return nil }
            let hi = Double(recs.map(\.nBpHi_mmHg).reduce(0, +)) / Double(recs.count)
            let lo = Double(recs.map(\.nBpLo_mmHg).reduce(0, +)) / Double(recs.count)
            return DailyCategoryBp(date: dayStart(first.dateTime), dateOpt: dateOpt, hi: hi, lo: lo)
        }.sorted { lhs, rhs in
            if lhs.date == rhs.date {
                return lhs.dateOpt.rawValue < rhs.dateOpt.rawValue
            }
            return lhs.date < rhs.date
        }
    }

    private var selectedDayRecords: [BodyRecord] {
        guard let date = selectedDate else { return [] }
        let target = dayStart(date)
        return visibleRecords.filter { dayStart($0.dateTime) == target }
    }

    private var avgHi: Int? {
        let v = periodRecords.map(\.nBpHi_mmHg); guard !v.isEmpty else { return nil }
        return Int((Double(v.reduce(0, +)) / Double(v.count)).rounded())
    }
    private var avgLo: Int? {
        let v = periodRecords.map(\.nBpLo_mmHg); guard !v.isEmpty else { return nil }
        return Int((Double(v.reduce(0, +)) / Double(v.count)).rounded())
    }

    private var avgMap: Int? {
        guard let hi = avgHi, let lo = avgLo else { return nil }
        return (hi + 2 * lo) / 3
    }
    private var avgPP: Int? {
        guard let hi = avgHi, let lo = avgLo else { return nil }
        return hi - lo
    }

    // Y軸タイトドメイン用（過去1年の上最大・下最小）
    private var yearRecords: [BodyRecord] {
        let oneYearAgo = cal.date(byAdding: .year, value: -1, to: Date()) ?? Date()
        return visibleRecords.filter { oneYearAgo <= $0.dateTime }
    }
    private var yearMaxHi: Int? { yearRecords.map(\.nBpHi_mmHg).max() }
    private var yearMinLo: Int? { yearRecords.map(\.nBpLo_mmHg).min() }

    private var bpLineMode: Binding<GraphBpLineMode> {
        Binding(
            get: { GraphBpLineMode(rawValue: settings.graphBpLineMode) ?? .average },
            set: { settings.graphBpLineMode = $0.rawValue }
        )
    }

    var body: some View {
        PanelContainer {
            // ヘッダー
            let bpRange: String? = {
                guard let mnHi = periodRecords.map(\.nBpHi_mmHg).min(),
                      let mxHi = periodRecords.map(\.nBpHi_mmHg).max(),
                      let mnLo = periodRecords.map(\.nBpLo_mmHg).min(),
                      let mxLo = periodRecords.map(\.nBpLo_mmHg).max() else { return nil }
                return "\(mnHi)–\(mxHi)／\(mnLo)–\(mxLo)"
            }()
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .firstTextBaseline) {
                    HelpTitle(titleKey: LocalizedStringKey(GraphKind.bp.title), helpKey: "guide.meanBP")
                        .foregroundStyle(Color.bpSystolic)
                        .font(.callout.weight(.semibold))
                    Spacer()
                    if let txt = bpRange { StatCell(label: "text.range", value: txt) }
                    Text("unit.mmHg").font(.callout.weight(.semibold)).foregroundStyle(Color.bpSystolic)
                }
                VStack(alignment: .leading, spacing: 2) {
                    HelpTitle(titleKey: LocalizedStringKey(GraphKind.bp.title), helpKey: "guide.meanBP")
                        .foregroundStyle(Color.bpSystolic)
                        .font(.callout.weight(.semibold))
                    HStack {
                        if let txt = bpRange { StatCell(label: "text.range", value: txt) }
                        Spacer()
                        Text("unit.mmHg").font(.callout.weight(.semibold)).foregroundStyle(Color.bpSystolic)
                    }
                }
            }
            .padding(.horizontal, 16)
            .padding(.top, 14)
            .padding(.bottom, 8)

            // チャート
            Chart {
                if bpLineMode.wrappedValue == .average {
                    // 上〜下の帯（日次平均）
                    ForEach(dailyAverages) { d in
                        AreaMark(
                            x: .value("record.datetime", d.date),
                            yStart: .value("metric.diastolic.short", d.lo),
                            yEnd:   .value("metric.systolic.short", d.hi)
                        )
                        .foregroundStyle(Color.bpSystolic.opacity(0.08))
                        .interpolationMethod(.catmullRom)
                    }
                    // 上ライン（日次平均を経由）
                    ForEach(dailyAverages) { d in
                        LineMark(x: .value("record.datetime", d.date), y: .value("metric.systolic.short", d.hi),
                                 series: .value("chart.series", "metric.systolic.short"))
                            .foregroundStyle(Color.bpSystolic)
                            .lineStyle(StrokeStyle(lineWidth: 2))
                            .interpolationMethod(.catmullRom)
                    }
                    // 下ライン（日次平均を経由）
                    ForEach(dailyAverages) { d in
                        LineMark(x: .value("record.datetime", d.date), y: .value("metric.diastolic.short", d.lo),
                                 series: .value("chart.series", "metric.diastolic.short"))
                            .foregroundStyle(Color.bpDiastolic)
                            .lineStyle(StrokeStyle(lineWidth: 2))
                            .interpolationMethod(.catmullRom)
                    }
                } else {
                    // 区分別モードでは、ON区分ごとの日次平均を区分色で描く
                    ForEach(dailyCategoryAverages) { d in
                        LineMark(
                            x: .value("record.datetime", d.date),
                            y: .value("metric.systolic.short", d.hi),
                            series: .value("chart.series", "\(d.dateOpt.rawValue)-hi")
                        )
                        .foregroundStyle(d.dateOpt.color)
                        .lineStyle(StrokeStyle(lineWidth: 2))
                        .interpolationMethod(.catmullRom)
                    }
                    ForEach(dailyCategoryAverages) { d in
                        LineMark(
                            x: .value("record.datetime", d.date),
                            y: .value("metric.diastolic.short", d.lo),
                            series: .value("chart.series", "\(d.dateOpt.rawValue)-lo")
                        )
                        .foregroundStyle(d.dateOpt.color.opacity(0.72))
                        .lineStyle(StrokeStyle(lineWidth: 1.5, dash: [4, 2]))
                        .interpolationMethod(.catmullRom)
                    }
                }
                // 上ポイント（個別レコード、同日は同X）
                ForEach(visibleRecords) { r in
                    PointMark(x: .value("record.datetime", dayStart(r.dateTime)), y: .value("metric.systolic.short", Double(r.nBpHi_mmHg)))
                        .foregroundStyle(r.dateOpt.color)
                        .symbolSize(18)
                }
                // 下ポイント（個別レコード、同日は同X）
                ForEach(visibleRecords) { r in
                    PointMark(x: .value("record.datetime", dayStart(r.dateTime)), y: .value("metric.diastolic.short", Double(r.nBpLo_mmHg)))
                        .foregroundStyle(r.dateOpt.color)
                        .symbolSize(18)
                }
                // 平均血圧ライン（graphBpMean ON 時のみ）
                if settings.graphBpMean && bpLineMode.wrappedValue == .average {
                    ForEach(dailyAverages) { d in
                        LineMark(x: .value("record.datetime", d.date), y: .value("metric.meanBloodPressure.short", d.map),
                                 series: .value("chart.series", "metric.meanBloodPressure.short"))
                            .foregroundStyle(.purple)
                            .lineStyle(StrokeStyle(lineWidth: 1.5, dash: [4, 2]))
                            .interpolationMethod(.catmullRom)
                    }
                    if let last = dailyAverages.last {
                        PointMark(x: .value("record.datetime", last.date), y: .value("metric.meanBloodPressure.short", last.map))
                            .symbolSize(0)
                            .annotation(position: .trailing, alignment: .center, spacing: 3) {
                                Text("metric.meanBloodPressure.short")
                                    .font(.caption2.weight(.semibold))
                                    .foregroundStyle(.purple)
                            }
                    }
                }
                // 選択ルール
                if let date = selectedDate {
                    RuleMark(x: .value("chart.selected", dayStart(date)))
                        .foregroundStyle(.gray.opacity(0.35))
                        .lineStyle(StrokeStyle(lineWidth: 1, dash: [4]))
                }
                // 目標ライン
                if settings.goalBpHi > 0 {
                    RuleMark(y: .value("chart.goalSystolic", settings.goalBpHi))
                        .foregroundStyle(Color.bpSystolic.opacity(0.7))
                        .lineStyle(StrokeStyle(lineWidth: 1, dash: [4]))
                        .annotation(position: .trailing, alignment: .center, spacing: 3) {
                            Text("goal.title")
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(Color.bpSystolic.opacity(0.7))
                        }
                }
                if settings.goalBpLo > 0 {
                    RuleMark(y: .value("chart.goalDiastolic", settings.goalBpLo))
                        .foregroundStyle(Color.bpDiastolic.opacity(0.7))
                        .lineStyle(StrokeStyle(lineWidth: 1, dash: [4]))
                        .annotation(position: .trailing, alignment: .center, spacing: 3) {
                            Text("goal.title")
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(Color.bpDiastolic.opacity(0.7))
                        }
                }
            }
            .chartYTightDomain(enabled: true, minVal: yearMinLo, maxVal: yearMaxHi,
                               goalValues: [settings.goalBpLo, settings.goalBpHi])
            .chartYAxis {
                AxisMarks(position: .leading) { value in
                    AxisGridLine().foregroundStyle(.gray.opacity(0.2))
                    AxisValueLabel { if let v = value.as(Double.self) { Text(String(Int(v.rounded()))).font(.caption) } }
                }
            }
            .tapToSelectDay($selectedDate, validDays: Set(visibleRecords.map { dayStart($0.dateTime) }))
            .standardXAxis(period: period, scrollPosition: $scrollPosition, kind: .bp, oldestDate: visibleRecords.first?.dateTime, newestDate: visibleRecords.last?.dateTime)
            .frame(height: adaptiveChartHeight(base: scaledBase, width: chartWidth) + chartExtraHeight)
            .padding(.horizontal, 8)
            .padding(.bottom, 4)

            bpCategoryLegend
                .padding(.horizontal, 14)
                .padding(.bottom, 6)

            bpLineModePicker
                .padding(.horizontal, 14)
                .padding(.bottom, 8)

            // 選択詳細（同日複数レコードも全表示）
            if !selectedDayRecords.isEmpty {
                Divider()
                ForEach(selectedDayRecords) { r in
                    let map = (r.nBpHi_mmHg + 2 * r.nBpLo_mmHg) / 3
                    let mapStr = settings.graphBpMean ? "  \(String(localized: "stat.avg")) \(map)" : ""
                    // 上下を一緒に表示する詳細欄でも、それぞれの線の色に合わせる
                    let hi = Text(verbatim: String(r.nBpHi_mmHg)).foregroundStyle(Color.bpSystolic)
                    let lo = Text(verbatim: String(r.nBpLo_mmHg)).foregroundStyle(Color.bpDiastolic)
                    let suffix = Text(verbatim: mapStr + " mmHg")
                    SelectionDetailRow(
                        record: r,
                        detail: Text("\(hi)／\(lo)\(suffix)").foregroundStyle(Color.primary),
                        showsBpSide: true
                    )
                }
            }

        }
    }

    private var bpCategoryLegend: some View {
        let cols = [GridItem(.flexible()), GridItem(.flexible()), GridItem(.flexible())]
        return LazyVGrid(columns: cols, alignment: .center, spacing: 8) {
            ForEach(settings.orderedDefinedDateOpts, id: \.self) { opt in
                let isOn = !hiddenDateOptRawValues.contains(opt.rawValue)
                Button {
                    toggleBpDistributionDateOpt(opt)
                } label: {
                    // 区分の色はアイコンだけに付け、チェックと文字は読みやすい通常の文字色にする
                    // （黄色などの淡い区分色だと、文字ごと塗ると読みにくいため）
                    HStack(spacing: 4) {
                        Image(systemName: isOn ? "checkmark.square.fill" : "square")
                            .font(.caption2)
                        Image(systemName: opt.icon)
                            .font(.caption2)
                            .foregroundStyle(opt.color.opacity(isOn ? 1 : 0.4))
                        Text(opt.displayName)
                            .font(.caption)
                    }
                    .foregroundStyle(isOn ? Color.primary : Color.secondary)
                    .padding(.vertical, 4)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
    }

    private var bpLineModePicker: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 8) {
                Text("graph.bpLineMode")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                AZRadioPicker(
                    options: GraphBpLineMode.allCases,
                    selection: bpLineMode,
                    minOptionWidth: 64,
                    maxOptionWidth: 120,
                    horizontalPadding: 10,
                    optionSpacing: 4,
                    groupPadding: 4,
                    wrapsOptions: false,
                    fillsWidth: false
                ) { mode in
                    Text(LocalizedStringKey(mode.titleKey))
                }
                .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
                // グラフ線の補足は、対象コントロールの右に置く
                InlineHelpButton("graph.bpLineMode.appliesToPulse", title: "graph.bpLineMode")
                Spacer(minLength: 0)
            }
        }
    }

    private func toggleBpDistributionDateOpt(_ opt: DateOpt) {
        var hidden = hiddenDateOptRawValues
        if hidden.contains(opt.rawValue) {
            hidden.remove(opt.rawValue)
        } else {
            // グラフ専用のON/OFFとして統計とは独立して保存する
            hidden.insert(opt.rawValue)
        }
        settings.graphBpHiddenDateOpts = hidden.sorted()
    }
}

// MARK: - 脈圧グラフパネル

struct BpPpChartView: View {
    let records: [BodyRecord]
    let period: GraphPeriod
    var goalValue: Int = 0

    private let cal = AppDateCalendar.gregorian
    private var settings: AppSettings { AppSettings.shared }
    @State private var selectedDate: Date?
    @State private var scrollPosition: Date = Date()
    @Environment(\.chartAvailableWidth) private var chartWidth
    @Environment(\.chartExtraHeight) private var chartExtraHeight
    @ScaledMetric(relativeTo: .body) private var scaledBase: CGFloat = 120

    private func dayStart(_ date: Date) -> Date { cal.startOfDay(for: date) }

    private var validRecords: [BodyRecord] {
        records.filter { $0.nBpHi_mmHg > 0 && $0.nBpLo_mmHg > 0 }
            .sorted { $0.dateTime < $1.dateTime }
    }
    private var hiddenDateOptRawValues: Set<Int> {
        Set(settings.graphBpHiddenDateOpts)
    }
    private var visibleRecords: [BodyRecord] {
        let hidden = hiddenDateOptRawValues
        return validRecords.filter { record in
            // 未使用区分は凡例にも出さず、脈圧グラフにも描画しない
            guard let dateOpt = DateOpt(rawValue: record.nDateOpt), dateOpt.isDefined else { return false }
            return !hidden.contains(dateOpt.rawValue)
        }
    }

    private var dailyPP: [DailyBpAvg] {
        let grouped = Dictionary(grouping: visibleRecords) { dayStart($0.dateTime) }
        return grouped.map { date, recs in
            let pp = Double(recs.map { $0.nBpHi_mmHg - $0.nBpLo_mmHg }.reduce(0, +)) / Double(recs.count)
            return DailyBpAvg(date: date, mean: pp, pp: pp)
        }.sorted { $0.date < $1.date }
    }

    private var dailyCategoryPP: [DailyCategoryLineValue] {
        let grouped = Dictionary(grouping: visibleRecords) { record in
            "\(record.nDateOpt)-\(dayStart(record.dateTime).timeIntervalSince1970)"
        }
        return grouped.compactMap { _, recs in
            guard let first = recs.first,
                  let dateOpt = DateOpt(rawValue: first.nDateOpt), dateOpt.isDefined else { return nil }
            let pp = Double(recs.map { $0.nBpHi_mmHg - $0.nBpLo_mmHg }.reduce(0, +)) / Double(recs.count)
            return DailyCategoryLineValue(date: dayStart(first.dateTime), dateOpt: dateOpt, avg: pp)
        }.sorted { lhs, rhs in
            if lhs.date == rhs.date {
                return lhs.dateOpt.rawValue < rhs.dateOpt.rawValue
            }
            return lhs.date < rhs.date
        }
    }

    private var ppValues: [(record: BodyRecord, value: Int)] {
        visibleRecords.map { r in (r, r.nBpHi_mmHg - r.nBpLo_mmHg) }
    }

    private var periodStart: Date {
        cal.date(byAdding: .day, value: -period.rawValue, to: Date()) ?? Date()
    }
    private var periodPPValues: [Int] {
        visibleRecords.filter { periodStart <= $0.dateTime }.map { $0.nBpHi_mmHg - $0.nBpLo_mmHg }
    }
    private var avgPP: Int? {
        guard !periodPPValues.isEmpty else { return nil }
        return Int((Double(periodPPValues.reduce(0, +)) / Double(periodPPValues.count)).rounded())
    }
    private var minPP: Int? { periodPPValues.min() }
    private var maxPP: Int? { periodPPValues.max() }

    private var selectedDayRecords: [BodyRecord] {
        guard let date = selectedDate else { return [] }
        let target = dayStart(date)
        return visibleRecords.filter { dayStart($0.dateTime) == target }
    }

    private var bpLineMode: Binding<GraphBpLineMode> {
        Binding(
            get: { GraphBpLineMode(rawValue: settings.graphBpLineMode) ?? .average },
            set: { settings.graphBpLineMode = $0.rawValue }
        )
    }

    var body: some View {
        PanelContainer {
            // ヘッダー（血圧セクションと同スタイル）
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .firstTextBaseline) {
                    Text("metric.pulsePressure").font(.callout.weight(.semibold)).foregroundStyle(Color.metricPulsePressure)
                    InlineHelpButton("graph.bpAvg.help", title: "metric.pulsePressure")
                    Spacer()
                    if let avg = avgPP { StatCell(label: "stat.avg", value: "\(avg)") }
                    if let mn = minPP, let mx = maxPP { StatCell(label: "text.range", value: "\(mn)–\(mx)") }
                    Text("unit.mmHg").font(.callout.weight(.semibold)).foregroundStyle(Color.metricPulsePressure)
                }
                VStack(alignment: .leading, spacing: 2) {
                    HStack(alignment: .firstTextBaseline) {
                        Text("metric.pulsePressure").font(.callout.weight(.semibold)).foregroundStyle(Color.metricPulsePressure)
                        InlineHelpButton("graph.bpAvg.help", title: "metric.pulsePressure")
                    }
                    HStack {
                        if let avg = avgPP { StatCell(label: "stat.avg", value: "\(avg)") }
                        if let mn = minPP, let mx = maxPP { StatCell(label: "text.range", value: "\(mn)–\(mx)") }
                        Spacer()
                        Text("unit.mmHg").font(.callout.weight(.semibold)).foregroundStyle(Color.metricPulsePressure)
                    }
                }
            }
            .padding(.horizontal, 16)
            .padding(.top, 14)
            .padding(.bottom, 8)

            Chart {
                // 正常範囲帯（40〜50 mmHg）
                RectangleMark(yStart: .value("chart.normalLower", 40), yEnd: .value("chart.normalUpper", 50))
                    .foregroundStyle(Color.green.opacity(0.12))
                // 正常範囲の境界線
                RuleMark(y: .value("chart.normalLower", 40))
                    .foregroundStyle(Color.green.opacity(0.4))
                    .lineStyle(StrokeStyle(lineWidth: 1, dash: [3, 2]))
                RuleMark(y: .value("chart.normalUpper", 50))
                    .foregroundStyle(Color.green.opacity(0.4))
                    .lineStyle(StrokeStyle(lineWidth: 1, dash: [3, 2]))
                if bpLineMode.wrappedValue == .average {
                    // 日次平均ライン
                    ForEach(dailyPP) { d in
                        LineMark(x: .value("record.datetime", d.date), y: .value("metric.pulsePressure", d.pp),
                                 series: .value("type", "pp"))
                            .foregroundStyle(Color.metricPulsePressure)
                            .lineStyle(StrokeStyle(lineWidth: 2))
                            .interpolationMethod(.catmullRom)
                    }
                } else {
                    // 区分別モードでは、ON区分ごとの日次平均を区分色で描く
                    ForEach(dailyCategoryPP) { d in
                        LineMark(
                            x: .value("record.datetime", d.date),
                            y: .value("metric.pulsePressure", d.avg),
                            series: .value("type", "\(d.dateOpt.rawValue)-pp")
                        )
                        .foregroundStyle(d.dateOpt.color)
                        .lineStyle(StrokeStyle(lineWidth: 2))
                        .interpolationMethod(.catmullRom)
                    }
                }
                // 個別ポイント
                ForEach(ppValues, id: \.record.dateTime) { item in
                    PointMark(x: .value("record.datetime", dayStart(item.record.dateTime)),
                              y: .value("metric.pulsePressure", Double(item.value)))
                        .foregroundStyle(item.record.dateOpt.color)
                        .symbolSize(16)
                }
                // 選択ルール
                if let date = selectedDate {
                    RuleMark(x: .value("chart.selected", dayStart(date)))
                        .foregroundStyle(.gray.opacity(0.35))
                        .lineStyle(StrokeStyle(lineWidth: 1, dash: [4]))
                }
                // 目標ライン
                if goalValue > 0 {
                    RuleMark(y: .value("goal.title", goalValue))
                        .foregroundStyle(Color.metricPulsePressure.opacity(0.7))
                        .lineStyle(StrokeStyle(lineWidth: 1, dash: [4]))
                        .annotation(position: .trailing, alignment: .center, spacing: 3) {
                            Text("goal.title")
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(Color.metricPulsePressure.opacity(0.7))
                        }
                }
            }
            .chartYTightDomain(enabled: true, minVal: minPP, maxVal: maxPP,
                               goalValues: [goalValue])
            .chartYAxis {
                AxisMarks(position: .leading) { value in
                    AxisGridLine().foregroundStyle(.gray.opacity(0.2))
                    AxisValueLabel { if let v = value.as(Double.self) { Text(String(Int(v.rounded()))).font(.caption) } }
                }
            }
            .tapToSelectDay($selectedDate, validDays: Set(visibleRecords.map { dayStart($0.dateTime) }))
            .standardXAxis(period: period, scrollPosition: $scrollPosition, kind: .bpAvg, oldestDate: visibleRecords.first?.dateTime, newestDate: visibleRecords.last?.dateTime)
            .frame(height: adaptiveChartHeight(base: scaledBase, width: chartWidth) + chartExtraHeight)
            .padding(.horizontal, 8)
            .padding(.bottom, 4)

            if !selectedDayRecords.isEmpty {
                Divider()
                ForEach(selectedDayRecords) { r in
                    SelectionDetailRow(record: r,
                                       detail: Text(verbatim: "\(String(localized: "metric.pulsePressure")) \(r.nBpHi_mmHg - r.nBpLo_mmHg) \(String(localized: "unit.mmHg"))").foregroundStyle(Color.metricPulsePressure))
                }
            }
        }
    }

}

// MARK: - 汎用折れ線グラフパネル

private extension View {
    @ViewBuilder
    func chartYTightDomain(enabled: Bool, minVal: Int?, maxVal: Int?, goalValues: [Int] = []) -> some View {
        let goals = goalValues.filter { $0 > 0 }
        let lo = ([minVal].compactMap { $0 } + goals).min()
        let hi = ([maxVal].compactMap { $0 } + goals).max()
        if enabled, let lo, let hi, lo < hi {
            let pad = Swift.max(Double(hi - lo) * 0.15, 5.0)
            self.chartYScale(domain: (Double(lo) - pad)...(Double(hi) + pad))
        } else {
            self.chartYScale(domain: .automatic(includesZero: false))
        }
    }

    @ViewBuilder
    func chartYTightDomain(minVal: Double?, maxVal: Double?, goalValues: [Double] = []) -> some View {
        let goals = goalValues.filter { $0 > 0 }
        let lo = ([minVal].compactMap { $0 } + goals).min()
        let hi = ([maxVal].compactMap { $0 } + goals).max()
        if let lo, let hi, lo < hi {
            let pad = Swift.max((hi - lo) * 0.15, 0.5)
            self.chartYScale(domain: (lo - pad)...(hi + pad))
        } else {
            self.chartYScale(domain: .automatic(includesZero: false))
        }
    }
}

struct LineChartView: View {
    let records: [BodyRecord]
    let keyPath: KeyPath<BodyRecord, Int>
    let title: String
    let unit: String
    // グラフと分析で配色がずれないよう、項目から色を決める
    private var color: Color { kind.metricColor }
    let goalValue: Int
    var decimals: Int = 0
    let period: GraphPeriod
    var tightDomain: Bool = false
    var showMovingAverage: Bool = false
    var showAsBar: Bool = false
    var usesDateOptFilterAndLineMode: Bool = false
    let kind: GraphKind

    private let cal = AppDateCalendar.gregorian
    private var settings: AppSettings { AppSettings.shared }
    @State private var selectedDate: Date?
    @State private var scrollPosition: Date = Date()
    @Environment(\.chartAvailableWidth) private var chartWidth
    @Environment(\.chartExtraHeight) private var chartExtraHeight
    @ScaledMetric(relativeTo: .body) private var scaledBase: CGFloat = 120

    private func dayStart(_ date: Date) -> Date { cal.startOfDay(for: date) }

    private var validRecords: [BodyRecord] {
        records.filter { $0[keyPath: keyPath] > 0 }
            .sorted { $0.dateTime < $1.dateTime }
    }
    private var hiddenDateOptRawValues: Set<Int> {
        Set(settings.graphBpHiddenDateOpts)
    }
    private var visibleRecords: [BodyRecord] {
        guard usesDateOptFilterAndLineMode else { return validRecords }
        let hidden = hiddenDateOptRawValues
        return validRecords.filter { record in
            // 心拍数グラフも血圧と同じ区分ON/OFF条件で描画する
            guard let dateOpt = DateOpt(rawValue: record.nDateOpt), dateOpt.isDefined else { return false }
            return !hidden.contains(dateOpt.rawValue)
        }
    }
    private var periodStart: Date {
        cal.date(byAdding: .day, value: -period.rawValue, to: Date()) ?? Date()
    }
    private var periodRecords: [BodyRecord] { visibleRecords.filter { periodStart <= $0.dateTime } }

    private var dailyValues: [DailyLineValue] {
        let grouped = Dictionary(grouping: visibleRecords) { dayStart($0.dateTime) }
        return grouped.map { date, recs in
            let avg = Double(recs.map { $0[keyPath: keyPath] }.reduce(0, +)) / Double(recs.count)
            return DailyLineValue(date: date, avg: avg)
        }.sorted { $0.date < $1.date }
    }

    private var dailyCategoryValues: [DailyCategoryLineValue] {
        let grouped = Dictionary(grouping: visibleRecords) { record in
            "\(record.nDateOpt)-\(dayStart(record.dateTime).timeIntervalSince1970)"
        }
        return grouped.compactMap { _, recs in
            guard let first = recs.first,
                  let dateOpt = DateOpt(rawValue: first.nDateOpt), dateOpt.isDefined else { return nil }
            let avg = Double(recs.map { $0[keyPath: keyPath] }.reduce(0, +)) / Double(recs.count)
            return DailyCategoryLineValue(date: dayStart(first.dateTime), dateOpt: dateOpt, avg: avg)
        }.sorted { lhs, rhs in
            if lhs.date == rhs.date {
                return lhs.dateOpt.rawValue < rhs.dateOpt.rawValue
            }
            return lhs.date < rhs.date
        }
    }

    private var selectedDayRecords: [BodyRecord] {
        guard let date = selectedDate else { return [] }
        let target = dayStart(date)
        return visibleRecords.filter { dayStart($0.dateTime) == target }
    }

    private var avgValue: Int? {
        let v = periodRecords.map { $0[keyPath: keyPath] }
        guard !v.isEmpty else { return nil }
        return Int((Double(v.reduce(0, +)) / Double(v.count)).rounded())
    }
    private var minValue: Int? { periodRecords.map { $0[keyPath: keyPath] }.min() }
    private var maxValue: Int? { periodRecords.map { $0[keyPath: keyPath] }.max() }

    // Y軸タイトドメイン用（過去1年全体の最大最小）
    private var yearRecords: [BodyRecord] {
        let oneYearAgo = cal.date(byAdding: .year, value: -1, to: Date()) ?? Date()
        return visibleRecords.filter { oneYearAgo <= $0.dateTime }
    }
    private var yearMinValue: Int? { yearRecords.map { $0[keyPath: keyPath] }.min() }
    private var yearMaxValue: Int? { yearRecords.map { $0[keyPath: keyPath] }.max() }

    // 直近7件の移動平均（dailyValues の各インデックスで最大7件遡って平均）
    private var movingAverageValues: [DailyLineValue] {
        guard showMovingAverage else { return [] }
        let sorted = dailyValues
        return sorted.indices.map { i in
            let start = max(0, i - 6)
            let window = sorted[start...i]
            let avg = window.map { $0.avg }.reduce(0, +) / Double(window.count)
            return DailyLineValue(date: sorted[i].date, avg: avg)
        }
    }

    private var bpLineMode: Binding<GraphBpLineMode> {
        Binding(
            get: { GraphBpLineMode(rawValue: settings.graphBpLineMode) ?? .average },
            set: { settings.graphBpLineMode = $0.rawValue }
        )
    }

    private func fmt(_ v: Int) -> String { ValueFormatter.format(v, decimals: decimals) }

    var body: some View {
        PanelContainer {
            // ヘッダー
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .firstTextBaseline) {
                    Text(LocalizedStringKey(title)).font(.callout.weight(.semibold)).foregroundStyle(color)
                    if kind == .pulse {
                        InlineHelpButton("graph.pulse.help", title: LocalizedStringKey(title))
                    } else if kind == .weight {
                        InlineHelpButton("guide.weight", title: "metric.weight")
                    }
                    Spacer()
                    if let avg = avgValue { StatCell(label: "stat.avg", value: "\(fmt(avg))") }
                    if let mn = minValue, let mx = maxValue { StatCell(label: "text.range", value: "\(fmt(mn))–\(fmt(mx))") }
                    Text(LocalizedStringKey(unit)).font(.callout.weight(.semibold)).foregroundStyle(color)
                }
                VStack(alignment: .leading, spacing: 2) {
                    HStack(alignment: .firstTextBaseline) {
                        Text(LocalizedStringKey(title)).font(.callout.weight(.semibold)).foregroundStyle(color)
                        if kind == .pulse {
                            InlineHelpButton("graph.pulse.help", title: LocalizedStringKey(title))
                        } else if kind == .weight {
                            InlineHelpButton("guide.weight", title: "metric.weight")
                        }
                    }
                    HStack {
                        if let avg = avgValue { StatCell(label: "stat.avg", value: "\(fmt(avg))") }
                        if let mn = minValue, let mx = maxValue { StatCell(label: "text.range", value: "\(fmt(mn))–\(fmt(mx))") }
                        Spacer()
                        Text(LocalizedStringKey(unit)).font(.callout.weight(.semibold)).foregroundStyle(color)
                    }
                }
            }
            .padding(.horizontal, 16)
            .padding(.top, 14)
            .padding(.bottom, 8)

            // チャート
            Chart {
                if showAsBar {
                    // 棒グラフ（日次平均）
                    ForEach(dailyValues) { d in
                        BarMark(
                            x: .value("record.datetime", d.date),
                            y: .value(unit, d.avg)
                        )
                        .foregroundStyle(color.opacity(0.75))
                    }
                } else {
                    // 移動平均ライン（直近7件）― エリア・ライン・ドットより背面になるよう先頭に描画
                    ForEach(movingAverageValues) { d in
                        LineMark(
                            x: .value("record.datetime", d.date),
                            y: .value("chart.movingAverage", d.avg),
                            series: .value("series", "ma")
                        )
                        .foregroundStyle(color.opacity(0.55))
                        .lineStyle(StrokeStyle(lineWidth: 2, dash: [5, 3]))
                        .interpolationMethod(.catmullRom)
                    }
                    if !usesDateOptFilterAndLineMode || bpLineMode.wrappedValue == .average {
                        // エリア（日次平均）
                        ForEach(dailyValues) { d in
                            AreaMark(
                                x: .value("record.datetime", d.date),
                                y: .value(unit, d.avg)
                            )
                            .foregroundStyle(
                                LinearGradient(colors: [color.opacity(0.25), color.opacity(0.0)],
                                               startPoint: .top, endPoint: .bottom)
                            )
                            .interpolationMethod(.catmullRom)
                        }
                        // ライン（日次平均を経由）
                        ForEach(dailyValues) { d in
                            LineMark(
                                x: .value("record.datetime", d.date),
                                y: .value(unit, d.avg)
                            )
                            .foregroundStyle(color)
                            .lineStyle(StrokeStyle(lineWidth: 2))
                            .interpolationMethod(.catmullRom)
                        }
                    } else {
                        // 区分別モードでは、ON区分ごとの日次平均を区分色で描く
                        ForEach(dailyCategoryValues) { d in
                            LineMark(
                                x: .value("record.datetime", d.date),
                                y: .value(unit, d.avg),
                                series: .value("series", "\(d.dateOpt.rawValue)-line")
                            )
                            .foregroundStyle(d.dateOpt.color)
                            .lineStyle(StrokeStyle(lineWidth: 2))
                            .interpolationMethod(.catmullRom)
                        }
                    }
                    // ポイント（個別レコード、同日は同X）
                    ForEach(visibleRecords) { r in
                        PointMark(
                            x: .value("record.datetime", dayStart(r.dateTime)),
                            y: .value(unit, Double(r[keyPath: keyPath]))
                        )
                        .foregroundStyle(r.dateOpt.color)
                        .symbolSize(16)
                    }
                }
                // 選択ルール
                if let date = selectedDate {
                    RuleMark(x: .value("chart.selected", dayStart(date)))
                        .foregroundStyle(.gray.opacity(0.35))
                        .lineStyle(StrokeStyle(lineWidth: 1, dash: [4]))
                }
                // 目標ライン
                if goalValue > 0 {
                    RuleMark(y: .value("goal.title", goalValue))
                        .foregroundStyle(color.opacity(0.7))
                        .lineStyle(StrokeStyle(lineWidth: 1, dash: [4]))
                        .annotation(position: .trailing, alignment: .center, spacing: 3) {
                            Text("goal.title")
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(color.opacity(0.7))
                        }
                }
            }
            .chartYTightDomain(enabled: tightDomain && !showAsBar, minVal: yearMinValue, maxVal: yearMaxValue,
                               goalValues: [goalValue])
            .chartYAxis {
                AxisMarks(position: .leading) { value in
                    AxisGridLine().foregroundStyle(.gray.opacity(0.2))
                    AxisValueLabel {
                        if let v = value.as(Double.self) {
                            Text(fmt(Int(v.rounded()))).font(.caption)
                        }
                    }
                }
            }
            .tapToSelectDay($selectedDate, validDays: Set(visibleRecords.map { dayStart($0.dateTime) }))
            .standardXAxis(period: period, scrollPosition: $scrollPosition, kind: kind, oldestDate: visibleRecords.first?.dateTime, newestDate: visibleRecords.last?.dateTime)
            .frame(height: adaptiveChartHeight(base: scaledBase, width: chartWidth) + chartExtraHeight)
            .padding(.horizontal, 8)
            .padding(.bottom, 4)

            // 選択詳細（同日複数レコードも全表示）
            if !selectedDayRecords.isEmpty {
                Divider()
                ForEach(selectedDayRecords) { r in
                    SelectionDetailRow(
                        record: r,
                        detail: Text(verbatim: "\(fmt(r[keyPath: keyPath])) \(NSLocalizedString(unit, comment: ""))").foregroundStyle(color)
                    )
                }
            }
        }
    }

}

// MARK: - BMIグラフパネル

struct BMIChartView: View {
    let records: [BodyRecord]
    let heightCm: Int
    let period: GraphPeriod
    var goalValue: Int = 0  // ×10 スケール（例: 220 = 22.0）

    private let cal = AppDateCalendar.gregorian
    @State private var selectedDate: Date?
    @State private var scrollPosition: Date = Date()
    @State private var showBMIInfo = false
    /// 端末のリージョンに合わせた BMI の基準
    private var bmiStandard: BMIStandard { HealthStandardRegion.current.bmi }
    @Environment(\.chartAvailableWidth) private var chartWidth
    @Environment(\.chartExtraHeight) private var chartExtraHeight
    @Environment(\.colorScheme) private var colorScheme
    @ScaledMetric(relativeTo: .body) private var scaledBase: CGFloat = 120

    private func dayStart(_ date: Date) -> Date { cal.startOfDay(for: date) }

    private func bmi(for record: BodyRecord) -> Double? {
        guard record.nWeight_10Kg > 0 else { return nil }
        let hm = Double(heightCm) / 100.0
        return (Double(record.nWeight_10Kg) / 10.0) / (hm * hm)
    }

    private var validRecords: [BodyRecord] {
        records.filter { bmi(for: $0) != nil }
            .sorted { $0.dateTime < $1.dateTime }
    }

    private var periodStart: Date {
        cal.date(byAdding: .day, value: -period.rawValue, to: Date()) ?? Date()
    }
    private var periodRecords: [BodyRecord] { validRecords.filter { $0.dateTime >= periodStart } }

    private var dailyValues: [DailyLineValue] {
        let grouped = Dictionary(grouping: validRecords) { dayStart($0.dateTime) }
        return grouped.map { date, recs in
            let vals = recs.compactMap { bmi(for: $0) }
            let avg = vals.reduce(0.0, +) / Double(vals.count)
            return DailyLineValue(date: date, avg: avg)
        }.sorted { $0.date < $1.date }
    }

    private var selectedDayRecords: [BodyRecord] {
        guard let date = selectedDate else { return [] }
        let target = dayStart(date)
        return validRecords.filter { dayStart($0.dateTime) == target }
    }

    private var avgValue: Double? {
        let v = periodRecords.compactMap { bmi(for: $0) }
        guard !v.isEmpty else { return nil }
        return v.reduce(0.0, +) / Double(v.count)
    }
    private var minValue: Double? { periodRecords.compactMap { bmi(for: $0) }.min() }
    private var maxValue: Double? { periodRecords.compactMap { bmi(for: $0) }.max() }

    private var yearMinBMI: Double? {
        let oneYearAgo = cal.date(byAdding: .year, value: -1, to: Date()) ?? Date()
        return validRecords.filter { $0.dateTime >= oneYearAgo }.compactMap { bmi(for: $0) }.min()
    }
    private var yearMaxBMI: Double? {
        let oneYearAgo = cal.date(byAdding: .year, value: -1, to: Date()) ?? Date()
        return validRecords.filter { $0.dateTime >= oneYearAgo }.compactMap { bmi(for: $0) }.max()
    }

    private func fmt(_ v: Double) -> String { String(format: "%.1f", v) }

    var body: some View {
        PanelContainer {
            // ヘッダー（タイトル行 + 統計行の2段構成）
            VStack(alignment: .leading, spacing: 2) {
                HStack {
                    Text("metric.bmi").font(.callout.weight(.semibold)).foregroundStyle(Color.metricBMI)
                    Button {
                        showBMIInfo = true
                    } label: {
                        HStack(spacing: 4) {
                            HelpIcon()
                            Text(verbatim: bmiStandard.shortName)
                                .font(.footnote)
                        }
                        .foregroundStyle(.secondary)
                        .padding(.vertical, 6)
                        .padding(.horizontal, 4)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .sheet(isPresented: $showBMIInfo) {
                        BMIStandardsPopover(standard: bmiStandard, heightCm: heightCm)
                    }
                    Spacer()
                }
                if avgValue != nil || (minValue != nil && maxValue != nil) {
                    HStack {
                        if let avg = avgValue { StatCell(label: "stat.avg", value: fmt(avg)) }
                        if let mn = minValue, let mx = maxValue { StatCell(label: "text.range", value: "\(fmt(mn))–\(fmt(mx))") }
                        Spacer()
                    }
                }
            }
            .padding(.horizontal, 16)
            .padding(.top, 14)
            .padding(.bottom, 8)

            // チャート
            Chart {
                // BMI 区分の背景帯
                let zones = bmiZones(for: bmiStandard)
                ForEach(zones, id: \.label) { z in
                    RectangleMark(
                        yStart: .value("chart.lowerBound", z.min),
                        yEnd:   .value("chart.upperBound", z.max)
                    )
                    .foregroundStyle(z.swatch.opacity(colorScheme == .dark ? 0.22 : 0.16))
                }
                // ゾーン境界ライン＋ゾーン名ラベル
                ForEach(zones.dropFirst(), id: \.label) { z in
                    RuleMark(y: .value("chart.boundary", z.min))
                        .foregroundStyle(z.swatch.opacity(colorScheme == .dark ? 0.55 : 0.40))
                        .lineStyle(StrokeStyle(lineWidth: 0.5, dash: [3, 2]))
                        .annotation(position: .overlay, alignment: .topLeading) {
                            Text(verbatim: z.label)
                                .font(.system(size: 8, weight: .medium))
                                .foregroundStyle(z.swatch.opacity(colorScheme == .dark ? 0.90 : 0.75))
                                .padding(.leading, 2)
                                .padding(.top, 1)
                        }
                }

                ForEach(dailyValues) { d in
                    AreaMark(
                        x: .value("record.datetime", d.date),
                        y: .value("metric.bmi", d.avg)
                    )
                    .foregroundStyle(
                        LinearGradient(colors: [Color.metricBMI.opacity(0.25), Color.metricBMI.opacity(0.0)],
                                       startPoint: .top, endPoint: .bottom)
                    )
                    .interpolationMethod(.catmullRom)
                }
                ForEach(dailyValues) { d in
                    LineMark(
                        x: .value("record.datetime", d.date),
                        y: .value("metric.bmi", d.avg)
                    )
                    .foregroundStyle(Color.metricBMI)
                    .lineStyle(StrokeStyle(lineWidth: 2))
                    .interpolationMethod(.catmullRom)
                }
                ForEach(validRecords) { r in
                    if let b = bmi(for: r) {
                        PointMark(
                            x: .value("record.datetime", dayStart(r.dateTime)),
                            y: .value("metric.bmi", b)
                        )
                        .foregroundStyle(r.dateOpt.color)
                        .symbolSize(16)
                    }
                }
                if let date = selectedDate {
                    RuleMark(x: .value("chart.selected", dayStart(date)))
                        .foregroundStyle(.gray.opacity(0.35))
                        .lineStyle(StrokeStyle(lineWidth: 1, dash: [4]))
                }
                // 目標ライン
                if goalValue > 0 {
                    let goalBMIDouble = Double(goalValue) / 10.0
                    RuleMark(y: .value("goal.title", goalBMIDouble))
                        .foregroundStyle(Color.metricBMI.opacity(0.7))
                        .lineStyle(StrokeStyle(lineWidth: 1, dash: [4]))
                        .annotation(position: .trailing, alignment: .center, spacing: 3) {
                            Text("goal.title")
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(Color.metricBMI.opacity(0.7))
                        }
                }
            }
            .chartYTightDomain(minVal: yearMinBMI, maxVal: yearMaxBMI,
                               goalValues: [goalValue > 0 ? Double(goalValue) / 10.0 : 0])
            .chartYAxis {
                AxisMarks(position: .leading) { value in
                    AxisGridLine().foregroundStyle(.gray.opacity(0.2))
                    AxisValueLabel {
                        if let v = value.as(Double.self) {
                            Text(fmt(v)).font(.caption)
                        }
                    }
                }
            }
            .tapToSelectDay($selectedDate, validDays: Set(validRecords.map { dayStart($0.dateTime) }))
            .standardXAxis(period: period, scrollPosition: $scrollPosition, kind: .bmi, oldestDate: validRecords.first?.dateTime, newestDate: validRecords.last?.dateTime)
            .frame(height: adaptiveChartHeight(base: scaledBase, width: chartWidth) + chartExtraHeight)
            .padding(.horizontal, 8)
            .padding(.bottom, 4)

            // 選択詳細
            if !selectedDayRecords.isEmpty {
                Divider()
                ForEach(selectedDayRecords) { r in
                    if let b = bmi(for: r) {
                        SelectionDetailRow(
                            record: r,
                            detail: Text(verbatim: "BMI \(fmt(b))").foregroundStyle(Color.metricBMI)
                        )
                    }
                }
            }
        }
    }
}

// MARK: - 体重変化量グラフ

private struct DailyWeightChange: Identifiable {
    let id: Date
    let date: Date
    let change: Double  // kg（正 = 増加、負 = 減少）
}

struct WeightChangeChartView: View {
    let records: [BodyRecord]
    let period: GraphPeriod

    private let cal = AppDateCalendar.gregorian
    @State private var selectedDate: Date?
    @State private var scrollPosition: Date = Date()
    @Environment(\.chartAvailableWidth) private var chartWidth
    @Environment(\.chartExtraHeight) private var chartExtraHeight
    @ScaledMetric(relativeTo: .body) private var scaledBase: CGFloat = 100

    private func dayStart(_ date: Date) -> Date { cal.startOfDay(for: date) }

    private var validRecords: [BodyRecord] {
        records.filter { $0.nWeight_10Kg > 0 }.sorted { $0.dateTime < $1.dateTime }
    }

    private var dailyAvg: [(date: Date, avg: Double)] {
        let grouped = Dictionary(grouping: validRecords) { dayStart($0.dateTime) }
        return grouped.map { date, recs in
            let avg = Double(recs.map { $0.nWeight_10Kg }.reduce(0, +)) / Double(recs.count) / 10.0
            return (date: date, avg: avg)
        }.sorted { $0.date < $1.date }
    }

    private var changeValues: [DailyWeightChange] {
        let avgs = dailyAvg
        guard avgs.count > 1 else { return [] }
        var result: [DailyWeightChange] = []
        for i in 1..<avgs.count {
            let change = avgs[i].avg - avgs[i - 1].avg
            result.append(DailyWeightChange(id: avgs[i].date, date: avgs[i].date, change: change))
        }
        return result
    }

    private var selectedChange: DailyWeightChange? {
        guard let date = selectedDate else { return nil }
        return changeValues.first { $0.date == dayStart(date) }
    }

    private var validDays: Set<Date> { Set(changeValues.map { $0.date }) }

    private var allChanges: [Double] { changeValues.map { $0.change } }
    private var minChange: Double? { allChanges.min() }
    private var maxChange: Double? { allChanges.max() }

    var body: some View {
        PanelContainer {
            HStack(alignment: .firstTextBaseline) {
                Text("metric.weightChange").font(.callout.weight(.semibold)).foregroundStyle(Color.metricWeight)
                Spacer()
                Text("unit.kg").font(.callout.weight(.semibold)).foregroundStyle(Color.metricWeight)
            }
            .padding(.horizontal, 16)
            .padding(.top, 14)
            .padding(.bottom, 8)

            Chart {
                RuleMark(y: .value("chart.zero", 0))
                    .foregroundStyle(.gray.opacity(0.4))
                    .lineStyle(StrokeStyle(lineWidth: 1))
                ForEach(changeValues) { d in
                    BarMark(
                        x: .value("record.datetime", d.date),
                        y: .value("metric.changeAmount", d.change)
                    )
                    .foregroundStyle(Color.metricWeight.opacity(0 <= d.change ? 0.9 : 0.6))
                }
                if let date = selectedDate {
                    RuleMark(x: .value("chart.selected", dayStart(date)))
                        .foregroundStyle(.gray.opacity(0.35))
                        .lineStyle(StrokeStyle(lineWidth: 1, dash: [4]))
                }
            }
            .chartYTightDomain(minVal: minChange, maxVal: maxChange)
            .chartYAxis {
                AxisMarks(position: .leading) { value in
                    AxisGridLine().foregroundStyle(.gray.opacity(0.2))
                    AxisValueLabel {
                        if let v = value.as(Double.self) {
                            Text(String(format: "%+.1f", v)).font(.caption)
                        }
                    }
                }
            }
            .tapToSelectDay($selectedDate, validDays: validDays)
            .standardXAxis(period: period, scrollPosition: $scrollPosition, kind: .weightChange, oldestDate: changeValues.first?.date, newestDate: changeValues.last?.date)
            .frame(height: adaptiveChartHeight(base: scaledBase, width: chartWidth) + chartExtraHeight)
            .padding(.horizontal, 8)
            .padding(.bottom, 4)

            if let ch = selectedChange {
                Divider()
                HStack(spacing: 6) {
                    Image(systemName: ch.change >= 0 ? "arrow.up" : "arrow.down")
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(Color.metricWeight)
                    Text(String(format: "%+.1f kg", ch.change))
                        .font(.body.monospacedDigit())
                        .foregroundStyle(Color.metricWeight)
                    Spacer()
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 6)
            }
        }
    }
}

// MARK: - BMI基準シート

private func graphInfoSheetHeight(_ contentHeight: CGFloat) -> CGFloat {
    // 内容実測値にナビゲーションバー（閉じるボタン）と下部余白を足し、シートを必要最小に寄せる
    return contentHeight + 44 + 20
}

struct BMIStandardsPopover: View {
    let standard: BMIStandard
    /// 計算式に入れる身長（設定値, cm）。0 以下なら式だけ出す
    var heightCm: Int = 0
    /// 計算式に入れる体重（0.1kg 単位）。nil なら身長だけ出す
    var weight10Kg: Int? = nil
    @State private var contentHeight: CGFloat = 300
    /// 身長を変える詳細設定シート
    @State private var showHeightSettings = false

    /// 体重と身長がそろっているときの BMI（小数1桁に丸める）
    private var bmiValue: Double? {
        guard let weight10Kg, 0 < weight10Kg, 0 < heightCm else { return nil }
        let m = Double(heightCm) / 100
        return ((Double(weight10Kg) / 10) / (m * m) * 10).rounded() / 10
    }

    /// 当てはまる区分（一覧で目立たせる）
    private var currentCategory: HealthCategory? {
        bmiValue.flatMap { standard.classify(bmi: $0) }
    }

    /// 重い区分から順に並べる
    private var rows: [BMIClass] { standard.classes.reversed() }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                Text(LocalizedStringKey(standard.titleKey))
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 16)
                    .padding(.top, 8)
                    .padding(.bottom, 8)
                Divider()
                ForEach(rows, id: \.category.nameKey) { row in
                    HStack(spacing: 10) {
                        RoundedRectangle(cornerRadius: 3)
                            .fill(row.category.color.opacity(0.75))
                            .overlay(
                                RoundedRectangle(cornerRadius: 3)
                                    .strokeBorder(.secondary.opacity(0.3), lineWidth: 0.5)
                            )
                            .frame(width: 18, height: 18)
                        Text(verbatim: row.category.name)
                            .font(.callout)
                        Spacer()
                        Text(verbatim: BMIStandard.rangeText(row))
                            .font(.callout.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 8)
                    // 今の BMI が当てはまる区分を色で示す
                    .background(row.category == currentCategory ? row.category.color.opacity(0.14) : .clear)
                    Divider().padding(.leading, 44)
                }
                formulaSection
                    .padding(.horizontal, 16)
                    .padding(.top, 12)
                Spacer(minLength: 14)
            }
            .onGeometryChange(for: CGFloat.self, of: { $0.size.height }) { h in
                contentHeight = h
            }
        }
        // グラフ内の説明シートもスクロール表示を隠す
        .scrollIndicators(.hidden)
        .frame(minWidth: 260)
        .presentationCompactAdaptation(.sheet)
        .navigationTitle(Text(verbatim: standard.shortName))
        .helpSheetCloseToolbar()
        .presentationDetents([.height(graphInfoSheetHeight(contentHeight)), .large])
        .presentationDragIndicator(.visible)
        .presentationBackground(Color(.systemBackground))
    }

    /// 計算式。体重と身長がそろっていれば値を入れた式も出す
    private var formulaSection: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("bmiFormula.general")
                .font(.callout)
            if let bmiValue, let weight10Kg {
                let m = Double(heightCm) / 100
                Text(verbatim: "= \(String(format: "%.1f", Double(weight10Kg) / 10)) ÷ \(String(format: "%.2f", m))² = \(String(format: "%.1f", bmiValue))")
                    .font(.callout.monospacedDigit().weight(.semibold))
                    .foregroundStyle(currentCategory?.color ?? .primary)
            }
            if 0 < heightCm {
                HStack(spacing: 12) {
                    Text(String(format: String(localized: "bmiFormula.heightSetting"), "\(heightCm)"))
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                    // 身長は図表の詳細設定にあるので、そこを直接開く
                    Button {
                        showHeightSettings = true
                    } label: {
                        Label("bmiFormula.editHeight", systemImage: "pencil")
                            .font(.footnote.weight(.semibold))
                    }
                    .buttonStyle(.borderless)
                }
            }
        }
        .sheet(isPresented: $showHeightSettings) {
            let content = NavigationStack {
                GraphSettingsView(isModal: true, showsLayout: false)
            }
            if AppSettings.shared.fontScale.followsSystem {
                content
            } else {
                content.dynamicTypeSize(AppSettings.shared.fontScale.dynamicTypeSize)
            }
        }
    }
}
