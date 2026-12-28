// VisitReportSheet.swift
// 通院用レポート（プレミアム）の期間・氏名・伝えたいことを入れて、PDFを作るシート

import SwiftData
import SwiftUI

/// 書き出し画面に置く、通院用レポートの入り口。プレミアムでなければプランの選択へ案内する
struct VisitReportRow: View {
    @State private var showsReport = false
    @State private var showsPlans = false
    private let store = UsagePlanStore.shared

    var body: some View {
        Button {
            if store.plan == .plus { showsReport = true } else { showsPlans = true }
        } label: {
            HStack(spacing: 12) {
                Image(systemName: "stethoscope")
                    .foregroundStyle(Color.accentColor)
                    .frame(width: 28)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text("report.title")
                    Text("report.summary")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 8)
                if store.plan != .plus && !store.isChecking {
                    Text("plan.plus")
                        .font(.caption)
                        .foregroundStyle(Color.accentColor)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(store.isChecking)
        .sheet(isPresented: $showsReport) { VisitReportSheet() }
        .sheet(isPresented: $showsPlans) { UsagePlanSheet() }
    }
}

struct VisitReportSheet: View {
    private static let memoMaxLength = 300
    private static let nameMaxLength = 30

    @Environment(\.dismiss) private var dismiss
    // 一覧の絞り込みには従わず、期間内のすべての記録をまとめる
    @Query(filter: #Predicate<BodyRecord> { $0.dateTime < bodyRecordGoalDate })
    private var records: [BodyRecord]
    @Query private var symptoms: [SymptomRecord]
    @AppStorage(UDefKeys.visitReportName) private var patientName = ""
    @AppStorage(UDefKeys.visitReportMemo) private var memo = ""
    @State private var fromDate = AppDateCalendar.gregorian.date(byAdding: .month, value: -1, to: Date()) ?? Date()
    @State private var toDate = Date()
    @State private var previewFile: PDFPreviewFile?
    @State private var showsEmptyAlert = false
    @State private var showsFailedAlert = false
    private let settings = AppSettings.shared

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    DatePicker("filter.start", selection: $fromDate, in: ...toDate, displayedComponents: .date)
                    DatePicker("filter.end", selection: $toDate, in: fromDate...max(fromDate, Date()), displayedComponents: .date)
                } header: {
                    HelpTitle(titleKey: "filter.period", helpKey: "guide.report.period")
                }
                Section {
                    TextField("report.name", text: $patientName, prompt: Text("report.name.prompt"))
                        .textContentType(.name)
                        .onChange(of: patientName) { _, value in
                            if Self.nameMaxLength < value.count { patientName = String(value.prefix(Self.nameMaxLength)) }
                        }
                } header: {
                    HelpTitle(titleKey: "report.name", helpKey: "guide.report.name")
                }
                Section {
                    TextField("report.memo", text: $memo, prompt: Text("report.memo.prompt"), axis: .vertical)
                        .lineLimit(3...8)
                        .onChange(of: memo) { _, value in
                            if Self.memoMaxLength < value.count { memo = String(value.prefix(Self.memoMaxLength)) }
                        }
                } header: {
                    HelpTitle(titleKey: "report.memo", helpKey: "guide.report.memo")
                }
            }
            .navigationTitle("")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button {
                        dismiss()
                    } label: {
                        Image(systemName: "chevron.down")
                    }
                    .accessibilityLabel(Text("action.close"))
                }
                ToolbarItem(placement: .principal) {
                    ScreenTitleWithHelp(title: Text("report.title")) {
                        HelpRow("doc.text", "guide.report.content")
                        HelpRow("target", "guide.report.goal")
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button { createPDF() } label: { Text("report.create").bold() }
                }
            }
            .sheet(item: $previewFile) { PDFPreviewSheet(file: $0).azAppFontScale() }
            .alert("report.none", isPresented: $showsEmptyAlert) {
                Button("action.ok", role: .cancel) { }
            }
            .alert("export.failed.file", isPresented: $showsFailedAlert) {
                Button("action.ok", role: .cancel) { }
            }
        }
        .azAppFontScale()
    }

    private func createPDF() {
        let report = VisitReport(
            records: records, symptoms: symptoms, from: fromDate, to: toDate,
            goalSystolic: settings.goalBpHi, goalDiastolic: settings.goalBpLo
        )
        guard !report.isEmpty else {
            showsEmptyAlert = true
            return
        }
        let page = VisitReportPage(
            report: report,
            patientName: patientName.trimmingCharacters(in: .whitespacesAndNewlines),
            memo: memo.trimmingCharacters(in: .whitespacesAndNewlines),
            createdAt: Date(),
            symptomName: { (settings.symptomTags.tag(for: $0) ?? SymptomTag(id: $0)).symptomDisplayName },
            medicineName: { (settings.medicineTags.tag(for: $0) ?? SymptomTag(id: $0)).medicineDisplayName }
        )
        let formatter = AppDateCalendar.formatter()
        formatter.dateFormat = "yyyyMMdd"
        let name = "\(String(localized: "report.title"))_\(formatter.string(from: Date())).pdf"
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(name)
        guard let data = page.pdfData(), let file = ExportFileWriter.write(to: url, data: data) else {
            showsFailedAlert = true
            return
        }
        AppAnalytics.shared.logFeature("visit_report_create")
        previewFile = PDFPreviewFile(url: file)
    }
}
