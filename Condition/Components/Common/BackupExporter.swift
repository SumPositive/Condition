// BackupExporter.swift
// アプリ内のバックアップを、利用者が指定したフォルダへ書き出す

import SwiftUI
import UniformTypeIdentifiers

/// 書き出すバックアップの写し。元のファイルはアプリ内に残す
struct BackupDocument: FileDocument {
    static let readableContentTypes: [UTType] = [.json]
    let data: Data

    init(data: Data) {
        self.data = data
    }

    init(configuration: ReadConfiguration) throws {
        guard let data = configuration.file.regularFileContents else { throw CocoaError(.fileReadCorruptFile) }
        self.data = data
    }

    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: data)
    }
}

private struct BackupExporter: ViewModifier {
    @Binding var url: URL?
    @State private var document: BackupDocument?
    @State private var fileName = ""
    @State private var isExporting = false
    @State private var isCompleted = false
    @State private var errorMessage: String?

    func body(content: Content) -> some View {
        content
            .onChange(of: url) { _, newURL in
                guard let newURL else { return }
                url = nil
                do {
                    document = BackupDocument(data: try Data(contentsOf: newURL))
                    fileName = newURL.deletingPathExtension().lastPathComponent
                    isExporting = true
                } catch {
                    errorMessage = error.localizedDescription
                }
            }
            .fileExporter(
                isPresented: $isExporting, document: document, contentType: .json, defaultFilename: fileName
            ) { result in
                document = nil
                switch result {
                case .success:
                    isCompleted = true
                case .failure(let error):
                    AppAnalytics.shared.record(error: error, name: "backup_file_export_failed")
                    errorMessage = error.localizedDescription
                }
            }
            .alert("export.completed.file", isPresented: $isCompleted) {
                Button("action.ok", role: .cancel) { }
            }
            .alert(
                "export.failed.file",
                isPresented: Binding(get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } })
            ) {
                Button("action.ok", role: .cancel) { }
            } message: {
                Text(verbatim: errorMessage ?? "")
            }
    }
}

extension View {
    /// url に値が入ると、保存先のフォルダを選ぶ画面を開く
    func backupExporter(url: Binding<URL?>) -> some View {
        modifier(BackupExporter(url: url))
    }
}
