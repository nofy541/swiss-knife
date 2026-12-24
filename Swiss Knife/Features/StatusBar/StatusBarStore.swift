import Foundation

nonisolated enum StatusBarStore {
    enum Operation: Sendable { case apply, reset, inspect }

    static func run(_ operation: Operation, config: StatusBarConfig, engine: ExploitEngine?) throws -> String {
        guard StatusBarConfig.usesArchive, let engine,
              [.hotd0g, .jailbreak, .dopamine].contains(engine) else {
            throw NSError(domain: "StatusBar", code: 7, userInfo: [
                NSLocalizedDescriptionKey: L("Выберите доступный движок для системных файлов в главном меню.")
            ])
        }
        let expected = operation == .reset ? nil : try config.archive()
        let path = StatusBarArchive.path
        return try SystemFileAccess.withAccess(engine: engine, targetPath: path, requireWritable: operation != .inspect) { access in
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
            SafetyNetStore.captureBeforeWrite(targetPath: path, accessPath: access, feature: .system,
                                              engine: engine.rawValue, title: L("Строка состояния"))
            if let expected {
                try SystemFileAccess.verifiedWrite(data: expected, targetPath: path, accessPath: access,
                                                    createIfMissing: true, engine: engine)
                return L("Архив записан и проверен. Выполните Respring.")
            }
            try fm.removeItem(at: url)
            guard !fm.fileExists(atPath: access) else { throw CocoaError(.fileWriteUnknown) }
            return L("Архив удалён. Выполните Respring.")
        }
    }
}
