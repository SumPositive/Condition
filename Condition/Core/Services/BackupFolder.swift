// BackupFolder.swift
// バックアップの保存先。アプリ内の非公開のフォルダに保存し、設定の一覧から復元する

import Foundation

enum BackupFolder {
    static let fileExtension = "json"
    static let namePrefix = "Vitalin_"
    /// 古い記録をアプリから削除する前に保存したファイルの目印
    private static let archiveSuffix = "_Archive"

    /// 健康の記録なので、ファイルアプリや他のアプリからは見えない場所に置く。
    /// 端末のバックアップ（iCloud・パソコン）には含まれる
    static var url: URL {
        URL.applicationSupportDirectory.appending(path: "Backups", directoryHint: .isDirectory)
    }

    struct File: Identifiable, Equatable {
        let url: URL
        let modified: Date?
        /// 別の保存先で、中身がまだ端末に届いていないか
        var needsDownload = false
        var id: URL { url }
        var name: String { url.lastPathComponent }
        /// アプリから削除した古い記録が入っているか
        var isArchive: Bool { url.deletingPathExtension().lastPathComponent.hasSuffix(archiveSuffix) }
    }

    /// 新しい順に並べる。JSON だけを対象にする
    static func files(in folder: URL = url) throws -> [File] {
        let fileManager = FileManager.default
        guard fileManager.fileExists(atPath: folder.path) else { return [] }
        return try fileManager.contentsOfDirectory(
            at: folder, includingPropertiesForKeys: [.contentModificationDateKey], options: [.skipsHiddenFiles]
        )
        .filter { $0.pathExtension.lowercased() == fileExtension }
        .map { File(url: $0, modified: try? $0.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) }
        .sorted { ($0.modified ?? .distantPast, $0.name) > ($1.modified ?? .distantPast, $1.name) }
    }

    /// 同じ秒に保存しても既存のファイルを上書きしない
    static func save(_ data: Data, date: Date = Date(), isArchive: Bool = false, in folder: URL = url) throws -> URL {
        let fileManager = FileManager.default
        try fileManager.createDirectory(at: folder, withIntermediateDirectories: true)
        let suffix = isArchive ? archiveSuffix : ""
        let base = fileName(for: date)
        var target = folder.appending(path: base + suffix).appendingPathExtension(fileExtension)
        if fileManager.fileExists(atPath: target.path) {
            target = folder.appending(path: "\(base)_\(UUID().uuidString.prefix(6))\(suffix)")
                .appendingPathExtension(fileExtension)
        }
        try data.write(to: target, options: .atomic)
        return target
    }

    /// アプリ内に残す個数
    static let maxCount = 5

    /// 新しい順に maxCount 個だけ残し、古いものを削除する。「整理前」も区別しない
    /// 端末の時計が戻っていても、保存したばかりの latest は必ず残す
    static func removeOldFiles(keeping latest: URL, in folder: URL = url) throws {
        let others = try files(in: folder).filter { $0.name != latest.lastPathComponent }
        for file in others.dropFirst(maxCount - 1) {
            try FileManager.default.removeItem(at: file.url)
        }
    }

    /// 保存したファイルを読み直し、取り込める形で全件入っているかを確かめる。
    /// 古い記録の削除は取り消せないので、確かめられないときは削除しない
    static func contains(records: Int, symptoms: Int, at url: URL) -> Bool {
        guard let data = try? Data(contentsOf: url),
              let envelope = try? JSONDecoder().decode(RecordImportEnvelope.self, from: data) else { return false }
        return envelope.records.count == records && (envelope.symptoms?.count ?? 0) == symptoms
    }

    /// 外に書き出しても何のアプリのファイルか分かるよう、英語のアプリ名で始める。
    /// 端末の言語・暦の設定に左右されず、西暦の数字で付ける
    static func fileName(for date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.dateFormat = "yyyyMMdd_HHmmss"
        return "\(namePrefix)\(formatter.string(from: date))"
    }
}
