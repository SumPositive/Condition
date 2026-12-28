// BackupPickerSheet.swift
// アプリ内のバックアップを新しい順に並べ、復元・書き出し・削除をする

import SwiftUI

struct BackupPickerSheet: View {
    enum Selection {
        case file(URL)
        /// ほかの場所から選ぶ
        case other
    }

    let onSelect: (Selection) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var files: [BackupFolder.File] = []
    @State private var loadError: String?
    @State private var deleting: BackupFolder.File?
    @State private var deleteError: String?
    /// フォルダを指定して書き出すファイル
    @State private var exportingURL: URL?

    var body: some View {
        NavigationStack {
            List {
                Section {
                    if let loadError {
                        Text(verbatim: loadError).foregroundStyle(.secondary)
                    } else if files.isEmpty {
                        Text("backup.none").foregroundStyle(.secondary)
                    }
                    ForEach(files) { file in
                        row(file, isLatest: file.id == files.first?.id)
                    }
                } header: {
                    Text("backup.list")
                }
                Section {
                    // アプリの外に書き出したファイルや、ほかの端末から受け取ったファイルも選べる
                    Button {
                        onSelect(.other)
                        dismiss()
                    } label: {
                        Label("backup.choose.other", systemImage: "folder")
                    }
                }
            }
            .navigationTitle("backup.choose.title")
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
            }
            .onAppear(perform: reload)
            .backupExporter(url: $exportingURL)
            .alert(
                "backup.delete.confirm",
                isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }),
                presenting: deleting
            ) { file in
                Button("action.delete", role: .destructive) { delete(file) }
                Button("action.cancel", role: .cancel) { }
            } message: { file in
                // アプリに残っていない記録の控えを、気づかずに消さないようにする
                Text(verbatim: file.isArchive
                    ? file.name + "\n\n" + String(localized: "backup.delete.archiveWarning") : file.name)
            }
            .alert(
                "backup.delete.failed",
                isPresented: Binding(get: { deleteError != nil }, set: { if !$0 { deleteError = nil } })
            ) {
                Button("action.ok", role: .cancel) { }
            } message: {
                Text(verbatim: deleteError ?? "")
            }
        }
        .azAppFontScale()
    }

    private func row(_ file: BackupFolder.File, isLatest: Bool) -> some View {
        HStack(spacing: 8) {
            Button {
                onSelect(.file(file.url))
                dismiss()
            } label: {
                VStack(alignment: .leading, spacing: 3) {
                    if let modified = file.modified {
                        Text(verbatim: Self.dateText(modified))
                            .font(.body.weight(.medium))
                            .monospacedDigit()
                    }
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        if isLatest { mark("backup.latest", .accentColor) }
                        if file.isArchive { mark("backup.archive", .orange) }
                        Text(verbatim: file.name)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .truncationMode(.middle)
                    }
                }
                .lineLimit(1)
                .minimumScaleFactor(0.6)
                .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                .contentShape(Rectangle())
            }
            Menu {
                Button {
                    exportingURL = file.url
                } label: {
                    Label("backup.export", systemImage: "folder")
                }
                ShareLink(item: file.url) {
                    Label("backup.share", systemImage: "square.and.arrow.up")
                }
                // 最新のバックアップは誤って消さないよう、削除を出さない
                if !isLatest {
                    Button(role: .destructive) {
                        deleting = file
                    } label: {
                        Label("action.delete", systemImage: "trash")
                    }
                }
            } label: {
                Image(systemName: "ellipsis.circle")
                    .foregroundStyle(Color.accentColor)
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .accessibilityLabel(Text("backup.actions"))
        }
        // 同じ行の選択とメニューのタップを分ける
        .buttonStyle(.borderless)
        .foregroundStyle(.primary)
    }

    private func mark(_ key: LocalizedStringKey, _ color: Color) -> some View {
        Text(key)
            .font(.caption.weight(.semibold))
            .foregroundStyle(color)
            .fixedSize()
    }

    private static func dateText(_ date: Date) -> String {
        let formatter = AppDateCalendar.formatter()
        formatter.setLocalizedDateFormatFromTemplate("yMdHms")
        return formatter.string(from: date)
    }

    private func reload() {
        do {
            files = try BackupFolder.files()
            loadError = nil
        } catch {
            files = []
            loadError = error.localizedDescription
        }
    }

    private func delete(_ file: BackupFolder.File) {
        do {
            try FileManager.default.removeItem(at: file.url)
        } catch {
            deleteError = error.localizedDescription
        }
        reload()
    }
}
