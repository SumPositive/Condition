// BackupPickerSheet.swift
// アプリ内と別の保存先のバックアップを新しい順に並べ、復元・削除をする

import SwiftUI

/// 復元するファイルの場所
enum BackupSource {
    case file(URL)
    /// 別の保存先にあるファイル。フォルダごとの許可が要るので、名前で指定して読む
    case external(name: String, folder: ExternalBackupFolder.Selection)

    var name: String {
        switch self {
        case .file(let url):         return url.lastPathComponent
        case .external(let name, _): return name
        }
    }

    var isExternal: Bool {
        if case .external = self { return true }
        return false
    }
}

struct BackupPickerSheet: View {
    enum Selection {
        case source(BackupSource)
        /// ほかの場所から選ぶ
        case other
    }

    let onSelect: (Selection) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var files: [BackupFolder.File] = []
    @State private var loadError: String?
    @State private var deleting: BackupFolder.File?
    @State private var deleteError: String?
    @AppStorage(UDefKeys.externalBackupFolder) private var storedExternalFolder: Data?
    /// 別の保存先のファイル。読み込みが済むまでは nil
    @State private var externalFiles: Result<[BackupFolder.File], Error>?

    /// 選んである別の保存先
    private var externalFolder: ExternalBackupFolder.Selection? {
        .init(stored: storedExternalFolder)
    }

    private var externalNames: Set<String> {
        guard externalFolder != nil, case .success(let list) = externalFiles else { return [] }
        return Set(list.map(\.name))
    }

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
                } footer: {
                    // 自動で消えることを、一覧を見ている場で伝える
                    if !files.isEmpty { Text("backup.list.note") }
                }
                if let externalFolder { externalSection(externalFolder) }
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
            .task(id: externalFolder) { await loadExternalFiles() }
            .alert(
                "backup.delete.confirm",
                isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }),
                presenting: deleting
            ) { file in
                Button("action.delete", role: .destructive) { delete(file) }
                Button("action.cancel", role: .cancel) { }
            } message: { file in
                // アプリに残っていない記録の控えを、気づかずに消さないようにする
                Text(verbatim: file.isArchive && !externalNames.contains(file.name)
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

    /// 同じファイルを二重に並べないよう、アプリ内に無いものだけを出す。
    /// いざというときの控えなので、ここからは削除できないようにする
    private func externalSection(_ folder: ExternalBackupFolder.Selection) -> some View {
        Section {
            switch externalFiles {
            case nil:
                ProgressView().frame(maxWidth: .infinity)
            case .success(let list):
                let names = Set(files.map(\.name))
                let others = list.filter { !names.contains($0.name) }
                if others.isEmpty {
                    Text("backup.external.none").foregroundStyle(.secondary)
                }
                ForEach(others) { file in
                    selectButton(file, source: .external(name: file.name, folder: folder), isLatest: false)
                        .buttonStyle(.borderless)
                        .foregroundStyle(.primary)
                }
            case .failure(let error):
                VStack(alignment: .leading, spacing: 4) {
                    Text("backup.external.unavailable")
                    Text(verbatim: error.localizedDescription).font(.footnote)
                }
                .foregroundStyle(.secondary)
            }
        } header: {
            Text(verbatim: String(format: String(localized: "backup.external.list"), folder.name))
        }
    }

    private func selectButton(_ file: BackupFolder.File, source: BackupSource, isLatest: Bool) -> some View {
        Button {
            onSelect(.source(source))
            dismiss()
        } label: {
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    if let modified = file.modified {
                        Text(verbatim: Self.dateText(modified))
                            .font(.body.weight(.medium))
                            .monospacedDigit()
                    }
                    // 選ぶと端末へ読み込むので、時間がかかることを印で示す
                    if file.needsDownload {
                        Image(systemName: "icloud.and.arrow.down")
                            .foregroundStyle(.secondary)
                            .accessibilityLabel(Text("backup.external.download"))
                    }
                }
                let isSavedOutside = externalNames.contains(file.name) && !source.isExternal
                if isLatest || file.isArchive || isSavedOutside {
                    HStack(spacing: 8) {
                        if isLatest { mark("backup.latest", .accentColor) }
                        if file.isArchive { mark("backup.archive", .orange) }
                        if isSavedOutside { mark("backup.external.both", .green) }
                    }
                }
                Text(verbatim: file.name)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .truncationMode(.middle)
            }
            .lineLimit(1)
            .minimumScaleFactor(0.6)
            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
            .contentShape(Rectangle())
        }
    }

    private func row(_ file: BackupFolder.File, isLatest: Bool) -> some View {
        HStack(spacing: 8) {
            selectButton(file, source: .file(file.url), isLatest: isLatest)
            // 最新のバックアップは誤って消さないよう、削除アイコンを置かない
            if !isLatest {
                Button {
                    deleting = file
                } label: {
                    Image(systemName: "trash")
                        .foregroundStyle(.red)
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .accessibilityLabel(Text("action.delete"))
            }
        }
        // 同じ行の選択と削除のタップを分ける
        .buttonStyle(.borderless)
        .foregroundStyle(.primary)
    }

    private func mark(_ key: LocalizedStringKey, _ color: Color) -> some View {
        Text(key)
            .font(.caption.weight(.semibold))
            .foregroundStyle(color)
    }

    private static func dateText(_ date: Date) -> String {
        let formatter = AppDateCalendar.formatter()
        formatter.setLocalizedDateFormatFromTemplate("yMdHms")
        return formatter.string(from: date)
    }

    private func loadExternalFiles() async {
        externalFiles = nil
        guard let folder = externalFolder else { return }
        let result = await Task.detached(priority: .userInitiated) {
            Result { try ExternalBackupFolder.files(in: folder) }
        }.value
        guard !Task.isCancelled else { return }
        externalFiles = result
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
