import Foundation

nonisolated enum StatusBarStore {
    enum Operation: Sendable { case apply, reset, inspect, checkBattery }
    private static let operationLock = NSLock()

    static func run(_ operation: Operation, config: StatusBarConfig, engine: ExploitEngine?,
                    progress: @Sendable (String) -> Void) throws -> String {
        try Task.checkCancellation()
        guard operationLock.try() else {
            throw NSError(domain: "StatusBar", code: 8, userInfo: [
                NSLocalizedDescriptionKey: L("Предыдущая операция ещё выполняется. Дождитесь её завершения или перезапустите приложение.")
            ])
        }
        defer { operationLock.unlock() }
        progress(L("Проверка архива"))
        if operation == .checkBattery {
            return try config.batteryReport()
        }
        guard StatusBarConfig.usesArchive, let engine,
              [.hotd0g, .jailbreak, .dopamine].contains(engine) else {
            throw NSError(domain: "StatusBar", code: 7, userInfo: [
                NSLocalizedDescriptionKey: L("Выберите доступный движок для системных файлов в главном меню.")
            ])
        }
        let expected = operation == .reset ? nil : try config.archive()
        try Task.checkCancellation()
        progress(L("Доступ к файлу"))
        let path = StatusBarArchive.path
        return try SystemFileAccess.withAccess(engine: engine, targetPath: path, requireWritable: operation != .inspect) { access in
            try Task.checkCancellation()
            progress(L("Чтение архива"))
            let url = URL(fileURLWithPath: access)
            let fm = FileManager.default
            let exists = fm.fileExists(atPath: access)
            if operation == .inspect {
                guard exists else { throw CocoaError(.fileReadNoSuchFile) }
                let actual = try Data(contentsOf: url)
                guard actual == expected else {
                    return L("Архив на устройстве отличается от выбранных настроек.")
                }
                return L("Архив на устройстве совпадает с выбранными настройками.")
            }
            if operation == .reset && !exists {
                guard fm.isReadableFile(atPath: url.deletingLastPathComponent().path) else {
                    throw CocoaError(.fileReadNoPermission)
                }
                return L("Архив строки состояния уже отсутствует.")
            }
            try Task.checkCancellation()
            progress(L("Сохранение в Safety Net"))
            SafetyNetStore.captureBeforeWrite(targetPath: path, accessPath: access, feature: .system,
                                              engine: engine.rawValue, title: L("Строка состояния"))
            try Task.checkCancellation()
            if let expected {
                progress(L("Запись и сверка архива"))
                try SystemFileAccess.verifiedWrite(data: expected, targetPath: path, accessPath: access,
                                                    createIfMissing: true, engine: engine)
                return L("Архив записан и проверен. Выполните Respring.")
            }
            progress(L("Удаление архива"))
            try fm.removeItem(at: url)
            guard !fm.fileExists(atPath: access) else { throw CocoaError(.fileWriteUnknown) }
            return L("Архив удалён. Выполните Respring.")
        }
    }
}
