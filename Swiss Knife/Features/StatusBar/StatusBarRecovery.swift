import Foundation

/// Rollback for the iOS 27 status bar archive through Safety Net snapshots.
nonisolated enum StatusBarRecovery {
    static func latestBackup() -> SafetySnapshot? {
        SafetyNetStore.loadSnapshots().first { snapshot in
            snapshot.feature == .system
                && snapshot.files.contains { $0.targetPath == StatusBarArchive.path }
        }
    }

    static func hasBackup() -> Bool {
        latestBackup() != nil
    }

    static func backupDate() -> Date? {
        latestBackup()?.createdAt
    }

    /// True when the latest snapshot did not have an archive before the first
    /// write, so restoring it removes the file and needs a full cache reset.
    static var latestRestoreRemovesArchive: Bool {
        guard let record = latestBackup()?.files.first(where: { $0.targetPath == StatusBarArchive.path }) else {
            return false
        }
        return !record.existedBefore
    }

    static func restoreLatest(engine: ExploitEngine, progress: @Sendable (String) -> Void) throws -> String {
        try Task.checkCancellation()
        guard let snapshot = latestBackup() else {
            throw NSError(domain: "StatusBar", code: 11, userInfo: [
                NSLocalizedDescriptionKey: L("Резервная копия архива строки состояния в Safety Net не найдена.")
            ])
        }
        progress(L("Восстановление из Safety Net"))
        try Task.checkCancellation()
        let report = SafetyNetRestorer.restoreSnapshot(snapshot, engineRaw: engine.rawValue)
        guard report.isSuccess else {
            let details = report.errors.isEmpty ? "" : "\n" + report.errors.joined(separator: "\n")
            throw NSError(domain: "StatusBar", code: 12, userInfo: [
                NSLocalizedDescriptionKey: L("Не удалось восстановить архив строки состояния.") + details
            ])
        }
        progress(L("Проверка восстановления"))
        return L("Архив строки состояния восстановлен из Safety Net.") + "\n" + report.summary
    }
}
