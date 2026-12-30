// BackupHelpButton.swift
// バックアップの各項目のヘルプ。見出し付きのカードで見せる（Packlin と同じ構成）

import SwiftUI

struct BackupHelpButton: View {
    enum Page {
        case backup
        case prune
        case external
        case restore

        var title: LocalizedStringKey {
            switch self {
            case .backup: "settings.share.exportRecords"
            case .prune: "backup.prune"
            case .external: "backup.external"
            case .restore: "settings.share.importRecords"
            }
        }
    }

    let page: Page

    var body: some View {
        ScreenHelpButton(title: Text(page.title), isInline: true) { topics }
            .buttonStyle(.plain)
            .accessibilityValue(Text(page.title))
    }

    @ViewBuilder private var topics: some View {
        switch page {
        case .backup:
            HelpTopic("settings.help.exportRecords.title") {
                HelpRow("square.and.arrow.up", "settings.help.exportRecords.save")
                HelpRow("list.bullet", "settings.help.exportRecords.list")
                HelpRow("5.circle", "settings.help.exportRecords.limit")
            }
            HelpTopic("backup.export") {
                caution("settings.help.exportRecords.delete")
            }
            HelpTopic("backup.external") {
                HelpRow("folder", "settings.help.exportRecords.external")
            }
            HelpTopic("settings.help.exportRecords.excluded") {
                caution("settings.help.exportRecords.device")
            }
        case .prune:
            HelpTopic("backup.prune") {
                HelpRow("calendar", "backup.prune.help.records")
            }
            HelpTopic("settings.share.importRecords") {
                caution("backup.prune.help.restore")
            }
            HelpTopic("backup.export") {
                caution("backup.prune.help.copy")
            }
        case .external:
            HelpTopic("backup.external.choose") {
                HelpRow("square.and.arrow.up", "backup.external.help.save")
                HelpRow("externaldrive", "backup.external.help.places")
            }
            HelpTopic("backup.external.help.failed") {
                HelpRow("iphone", "backup.external.help.kept")
            }
            HelpTopic("settings.help.importRecords.cleanup") {
                caution("backup.external.help.delete")
            }
        case .restore:
            HelpTopic("backup.choose.title") {
                HelpRow("list.bullet", "settings.help.importRecords.choose")
                HelpRow("externaldrive", "settings.help.importRecords.external")
                HelpRow("folder", "settings.help.importRecords.other")
            }
            HelpTopic("settings.help.importRecords.result") {
                HelpRow("arrow.counterclockwise", "settings.help.importRecords.restored")
                HelpRow("plus.circle", "settings.help.importRecords.later")
                HelpRow("gearshape", "settings.help.importRecords.settings")
            }
            HelpTopic("settings.help.importRecords.cleanup") {
                HelpRow("trash", "settings.help.importRecords.delete")
            }
        }
    }

    /// 見落とすと困る説明は、オレンジの三角で操作の説明と区別する
    private func caution(_ message: LocalizedStringKey) -> some View {
        HelpRow("exclamationmark.triangle.fill", message, color: .orange)
    }
}
