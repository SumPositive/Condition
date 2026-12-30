// ExternalBackupRow.swift
// 別の保存先を選ぶ行

import SwiftUI
import UniformTypeIdentifiers

struct ExternalBackupRow: View {
    @AppStorage(UDefKeys.externalBackupFolder) private var stored: Data?
    @State private var showsPicker = false
    @State private var errorMessage: String?

    private var selection: ExternalBackupFolder.Selection? { .init(stored: stored) }

    var body: some View {
        HStack(spacing: 8) {
            Spacer(minLength: 0)
            HStack(spacing: 4) {
                Text("backup.external")
                BackupHelpButton(page: .external)
            }
            control
                .buttonStyle(.borderless)
        }
        .font(.subheadline)
        .fileImporter(isPresented: $showsPicker, allowedContentTypes: [.folder]) { result in
            do {
                stored = try ExternalBackupFolder.select(try result.get()).stored
                AppAnalytics.shared.logFeature("external_backup_select")
            } catch {
                AppAnalytics.shared.record(error: error, name: "external_backup_select_failed")
                errorMessage = error.localizedDescription
            }
        }
        .alert(
            "settings.share.errorTitle",
            isPresented: Binding(get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } })
        ) {
            Button("action.ok", role: .cancel) { }
        } message: {
            Text(verbatim: errorMessage ?? "")
        }
    }

    @ViewBuilder
    private var control: some View {
        if let selection {
            Menu {
                Button { showsPicker = true } label: { Label("backup.external.change", systemImage: "folder") }
                Button(role: .destructive) {
                    stored = nil
                } label: {
                    Label("backup.external.stop", systemImage: "xmark")
                }
            } label: {
                Text(verbatim: selection.name)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
        } else {
            Button("backup.external.choose") { showsPicker = true }
        }
    }
}
