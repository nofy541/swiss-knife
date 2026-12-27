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
        return try perform(operation, config: config, engine: engine, progress: progress)
    }

    static func perform(_ operation: Operation, config: StatusBarConfig, engine: ExploitEngine,
                        progress: @Sendable (String) -> Void) throws -> String {
        let expected: Data?
        switch operation {
        case .apply: expected = try config.archive()
        case .inspect: expected = config.hasOverrides ? try? config.archive() : nil
        case .reset: expected = nil
        case .checkBattery: return try config.batteryReport()
        }
        try Task.checkCancellation()
        progress(L("Доступ к файлу"))
        let path = StatusBarArchive.path
        return try SystemFileAccess.withAccess(engine: engine, targetPath: path, requireWritable: operation != .inspect) { access in
            try Task.checkCancellation()
            progress(L("Чтение архива"))
            let url = URL(fileURLWithPath: access)
            let fm = FileManager.default
            let exists: Bool
            do {
                _ = try fm.attributesOfItem(atPath: access)
                exists = true
            } catch CocoaError.fileReadNoSuchFile {
                exists = false
            } catch CocoaError.fileNoSuchFile {
                exists = false
            }
            if operation == .inspect {
                guard exists else {
                    return L("Архива на устройстве нет. Если старое имя всё ещё видно, полностью перезагрузите iPhone.")
                }
                let actual = try Data(contentsOf: url)
                let comparison = actual == expected
                    ? L("Архив совпадает с выбранными настройками.")
                    : L("Архив отличается от выбранных настроек.")
                let detail = StatusBarArchive.detailedSummary(from: actual).map { "\n" + $0 } ?? ""
                return comparison + "\n" + carrierSummary(actual) + detail
            }
            if operation == .reset && !exists {
                return L("Архив строки состояния уже отсутствует.") + "\n" + restartAdvice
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
                let actual = try Data(contentsOf: url)
                guard actual == expected else { throw CocoaError(.fileWriteUnknown) }
                return L("Архив записан и проверен.") + "\n" + carrierSummary(actual) + "\n" + restartAdvice
            }
            progress(L("Удаление архива"))
            try fm.removeItem(at: url)
            guard !fm.fileExists(atPath: access) else { throw CocoaError(.fileWriteUnknown) }
            return L("Архив удалён.") + "\n" + restartAdvice
        }
    }

    /// Reads the archive currently stored on the device back into editor settings.
    static func loadDeviceConfig(engine: ExploitEngine, progress: @Sendable (String) -> Void = { _ in }) throws -> StatusBarConfig {
        try Task.checkCancellation()
        progress(L("Чтение архива с устройства"))
        let path = StatusBarArchive.path
        return try SystemFileAccess.withAccess(engine: engine, targetPath: path, requireWritable: false) { access in
            let fm = FileManager.default
            guard fm.fileExists(atPath: access) else {
                throw NSError(domain: "StatusBar", code: 9, userInfo: [
                    NSLocalizedDescriptionKey: L("На устройстве нет архива строки состояния. Нечего загружать.")
                ])
            }
            let data = try Data(contentsOf: URL(fileURLWithPath: access))
            guard let config = StatusBarArchive.config(from: data) else {
                throw NSError(domain: "StatusBar", code: 10, userInfo: [
                    NSLocalizedDescriptionKey: L("Не удалось разобрать архив строки состояния на устройстве.")
                ])
            }
            return config
        }
    }

    static var restartAdvice: String {
        L("Полностью выключите и включите iPhone. Не выполняйте Respring — старое имя может вернуться.")
    }

    private static func carrierSummary(_ data: Data) -> String {
        guard let names = StatusBarArchive.carrierNames(from: data) else {
            return L("Не удалось прочитать имена операторов из архива.")
        }
        let empty = L("без замены имени")
        return L("В архиве SIM 1 — %@, SIM 2 — %@.", names.primary ?? empty, names.secondary ?? empty)
    }
}
