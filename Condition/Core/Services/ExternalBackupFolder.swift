// ExternalBackupFolder.swift
// 外の保存先（プレミアム）。利用者が一度選んだフォルダを覚え、バックアップのたびに同じファイルを保存する

import Foundation

enum ExternalBackupFolder {
    /// 選んだフォルダ。場所の情報はこの端末でしか使えないので、バックアップには含めない
    struct Selection: Codable, Equatable, Sendable {
        var bookmark: Data
        /// 設定に示すフォルダ名
        var name: String

        init(bookmark: Data, name: String) {
            self.bookmark = bookmark
            self.name = name
        }

        /// 設定に保存した値から読む。壊れていたら未選択として扱う
        init?(stored: Data?) {
            guard let stored, let value = try? JSONDecoder().decode(Self.self, from: stored) else { return nil }
            self = value
        }

        var stored: Data? { try? JSONEncoder().encode(self) }
    }

    /// フォルダを選ぶ画面で得た場所を、次の起動でも使える形にする
    static func select(_ url: URL) throws -> Selection {
        try withAccess(to: url) { try makeSelection(for: url) }
    }

    /// ファイルを選んだフォルダにも保存する。フォルダの移動や改名があれば、更新した場所の情報を返す。
    /// ファイルの置き場所によっては待たされるため、メインスレッドでは呼ばない
    /// - Parameter writer: 書き込みの注入点。テストで途中までしか書けない場合を再現する
    static func copy(
        _ file: URL, to selection: Selection, writer: (Data, URL) throws -> Void = writeThrough
    ) throws -> Selection {
        let data = try Data(contentsOf: file)
        let folder = try resolve(selection)
        return try withAccess(to: folder) {
            removeAbandonedPartials(in: folder)
            try write(data, named: file.lastPathComponent, in: folder, writer: writer)
            // 保存は済んでいるので、場所の情報を更新できなくても失敗にしない
            return (try? makeSelection(for: folder)) ?? selection
        }
    }

    /// 選んだフォルダにある、このアプリのバックアップを新しい順に並べる。
    /// 他のアプリのファイルも入る場所なので、名前で絞る。メインスレッドでは呼ばない
    static func files(in selection: Selection) throws -> [BackupFolder.File] {
        let folder = try resolve(selection)
        return try withAccess(to: folder) {
            let keys: Set<URLResourceKey> = [
                .contentModificationDateKey, .isUbiquitousItemKey, .ubiquitousItemDownloadingStatusKey,
            ]
            let urls = try coordinateReading(folder, options: .withoutChanges) {
                try FileManager.default.contentsOfDirectory(at: $0, includingPropertiesForKeys: Array(keys))
            }
            var files: [String: BackupFolder.File] = [:]
            for url in urls {
                let (name, isPlaceholder) = originalName(of: url.lastPathComponent)
                guard name.hasPrefix(BackupFolder.namePrefix),
                      (name as NSString).pathExtension.lowercased() == BackupFolder.fileExtension else { continue }
                let values = try? url.resourceValues(forKeys: keys)
                let isRemote = values?.isUbiquitousItem == true && values?.ubiquitousItemDownloadingStatus == .notDownloaded
                files[name] = BackupFolder.File(
                    url: folder.appending(path: name),
                    modified: values?.contentModificationDate,
                    needsDownload: isPlaceholder || isRemote
                )
            }
            return files.values.sorted {
                ($0.modified ?? .distantPast, $0.name) > ($1.modified ?? .distantPast, $1.name)
            }
        }
    }

    /// 選んだフォルダのファイルを読む。端末に無ければ届くまで待つので、メインスレッドでは呼ばない
    static func read(_ name: String, in selection: Selection) throws -> Data {
        let folder = try resolve(selection)
        return try withAccess(to: folder) {
            try coordinateReading(folder.appending(path: name)) { try Data(contentsOf: $0) }
        }
    }

    /// 中身がまだ端末に無いファイルは「.元の名前.icloud」と見えることがあるので、元の名前に戻す
    static func originalName(of name: String) -> (name: String, isPlaceholder: Bool) {
        guard name.hasPrefix("."), name.hasSuffix(".icloud") else { return (name, false) }
        return (String(name.dropFirst().dropLast(".icloud".count)), true)
    }

    private static func resolve(_ selection: Selection) throws -> URL {
        var isStale = false
        return try URL(resolvingBookmarkData: selection.bookmark, bookmarkDataIsStale: &isStale)
    }

    private static func coordinateReading<T>(
        _ url: URL, options: NSFileCoordinator.ReadingOptions = [], _ body: (URL) throws -> T
    ) throws -> T {
        var coordinationError: NSError?
        var result: Result<T, Error>?
        NSFileCoordinator().coordinate(readingItemAt: url, options: options, error: &coordinationError) { url in
            result = Result { try body(url) }
        }
        if let coordinationError { throw coordinationError }
        guard let result else { throw CocoaError(.fileReadUnknown) }
        return try result.get()
    }

    private static func withAccess<T>(to url: URL, _ body: () throws -> T) throws -> T {
        let isAccessing = url.startAccessingSecurityScopedResource()
        defer { if isAccessing { url.stopAccessingSecurityScopedResource() } }
        return try body()
    }

    private static func makeSelection(for url: URL) throws -> Selection {
        let name = (try? url.resourceValues(forKeys: [.localizedNameKey]))?.localizedName ?? url.lastPathComponent
        return Selection(bookmark: try url.bookmarkData(), name: name)
    }

    /// 書きかけのファイルの拡張子。JSON ではないので、復元の一覧には出ない
    private static let partialExtension = "partial"

    /// USB ドライブなどは直後に抜かれることがあるので、装置に書き終わるまで待つ
    static func writeThrough(_ data: Data, to url: URL) throws {
        try data.write(to: url, options: .withoutOverwriting)
        let handle = try FileHandle(forUpdating: url)
        defer { try? handle.close() }
        try handle.synchronize()
    }

    /// 保存中に抜かれて残った書きかけを片付ける。別の端末が保存中のものは消さないよう、1時間以上前のものに限る
    private static func removeAbandonedPartials(in folder: URL, now: Date = Date()) {
        let urls = (try? FileManager.default.contentsOfDirectory(
            at: folder, includingPropertiesForKeys: [.contentModificationDateKey]
        )) ?? []
        for url in urls where url.lastPathComponent.hasPrefix(BackupFolder.namePrefix)
            && url.pathExtension == partialExtension {
            guard let modified = try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate,
                  modified < now.addingTimeInterval(-3600) else { continue }
            try? FileManager.default.removeItem(at: url)
        }
    }

    /// 仮の名前で書いて読み直し、全部入っていると確かめてから本来の名前にする。
    /// 途中で失敗しても、使えないファイルがバックアップとして残らないようにする
    private static func write(
        _ data: Data, named name: String, in folder: URL, writer: (Data, URL) throws -> Void
    ) throws {
        var target = folder.appending(path: name)
        if FileManager.default.fileExists(atPath: target.path) {
            // 別の端末が同じ名前で保存していても上書きしない
            let base = target.deletingPathExtension().lastPathComponent
            target = folder.appending(path: "\(base)_\(UUID().uuidString.prefix(6))")
                .appendingPathExtension(target.pathExtension)
        }
        var coordinationError: NSError?
        var writeError: Error?
        NSFileCoordinator().coordinate(writingItemAt: target, options: [], error: &coordinationError) { url in
            let partial = url.appendingPathExtension("\(UUID().uuidString.prefix(6)).\(partialExtension)")
            do {
                try writer(data, partial)
                guard try Data(contentsOf: partial, options: .uncached) == data else {
                    throw CocoaError(.fileWriteUnknown)
                }
                // 同じ名前のファイルがあれば失敗し、上書きしない
                try FileManager.default.moveItem(at: partial, to: url)
            } catch {
                try? FileManager.default.removeItem(at: partial)
                writeError = error
            }
        }
        if let error = coordinationError ?? writeError { throw error }
    }
}
