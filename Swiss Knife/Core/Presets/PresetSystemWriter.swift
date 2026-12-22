import Foundation
import Darwin

nonisolated enum PresetSystemWriter {
    private static let sharedConfigPath = "/var/containers/Shared/SystemGroup/systemgroup.com.apple.configurationprofiles/Library/ConfigurationProfiles/SharedDeviceConfiguration.plist"
    private static let springBoardPath = "/var/mobile/Library/Preferences/com.apple.springboard.plist"

    static func applyFootnote(text: String, engineRaw: String?) -> (ok: Bool, message: String) {
        let raw = SafetyNetStore.normalizedEngine(engineRaw)
        let engine = ExploitEngine(rawValue: raw) ?? .darkSword
        guard engine.supports(.lockscreenFootnote, sandboxReady: true) else {
            return (false, L("Текст сохранён, но движок %@ не поддерживает запись подписи.", engine.rawValue))
        }

        let useJailbreak = engine == .jailbreak
        let springBoardOnly = engine == .hotd0g || engine == .kfd
        let allowCreate = engine != .escape && engine != .worseQuery && engine != .hotd0g && engine != .kfd
        var sharedOK = springBoardOnly
        var springBoardOK = false
        var firstError = ""

        if !springBoardOnly {
            do {
                try SystemFileAccess.withAccess(engine: engine, targetPath: sharedConfigPath, createDir: false) { accessPath in
                    try writePlist(
                        path: sharedConfigPath,
                        accessPath: accessPath,
                        setValues: ["LockScreenFootnote": text],
                        removeKeys: ["AssetTagInformation"],
                        useJailbreak: useJailbreak,
                        allowCreate: allowCreate,
                        engine: engine
                    )
                    sharedOK = true
                }
            } catch {
                firstError = error.localizedDescription
            }
        }

        do {
            try SystemFileAccess.withAccess(engine: engine, targetPath: springBoardPath, createDir: false) { accessPath in
                try writePlist(
                    path: springBoardPath,
                    accessPath: accessPath,
                    setValues: [
                        "SBCustomLockScreenFootnote": text,
                        "SBDidSetCustomLockScreenFootnote": true,
                        "LockScreenFootnote": text,
                        "SBFootnoteText": text
                    ],
                    removeKeys: [],
                    useJailbreak: useJailbreak,
                    allowCreate: allowCreate,
                    engine: engine
                )
                springBoardOK = true
            }
        } catch {
            if firstError.isEmpty { firstError = error.localizedDescription }
        }

        if sharedOK && springBoardOK {
            killProcess(named: "cfprefsd")
            return (true, L("Подпись экрана блокировки применена."))
        }
        if sharedOK || springBoardOK {
            killProcess(named: "cfprefsd")
            return (false, L("Подпись применена частично. Попробуйте повторить позже."))
        }
        return (false, firstError.isEmpty ? L("Не удалось записать подпись в системные файлы.") : firstError)
    }

    private static func writePlist(
        path: String,
        accessPath: String,
        setValues: [String: Any],
        removeKeys: [String],
        useJailbreak: Bool,
        allowCreate: Bool,
        engine: ExploitEngine
    ) throws {
        let fm = FileManager.default
        let exists = fm.fileExists(atPath: accessPath)
        if !exists && !allowCreate {
            throw NSError(
                domain: "SwissKnife.Preset",
                code: 3,
                userInfo: [NSLocalizedDescriptionKey: L("Файл или каталог не найден.")]
            )
        }

        var dict: [String: Any] = [:]
        if exists {
            let data = try Data(contentsOf: URL(fileURLWithPath: accessPath))
            if let plist = try? PropertyListSerialization.propertyList(from: data, options: [], format: nil),
               let existing = plist as? [String: Any] {
                dict = existing
            }
        }

        for key in removeKeys {
            dict.removeValue(forKey: key)
        }
        for (key, value) in setValues {
            dict[key] = value
        }

        let binaryData = try PropertyListSerialization.data(fromPropertyList: dict, format: .binary, options: 0)
        SafetyNetStore.captureBeforeWrite(
            targetPath: path,
            accessPath: accessPath,
            feature: .footnote,
            engine: nil,
            title: L("Подпись экрана блокировки")
        )

        if useJailbreak {
            if fm.fileExists(atPath: accessPath) {
                try PasscodeThemeManager.replaceExistingFile(data: binaryData, at: accessPath)
            } else {
                let parent = URL(fileURLWithPath: accessPath).deletingLastPathComponent().path
                try fm.createDirectory(atPath: parent, withIntermediateDirectories: true)
                try binaryData.write(to: URL(fileURLWithPath: accessPath), options: [.atomic])
            }
            guard let written = try? Data(contentsOf: URL(fileURLWithPath: accessPath)), written == binaryData else {
                throw NSError(domain: "SwissKnife.Preset", code: 5, userInfo: [NSLocalizedDescriptionKey: L("Ошибка записи")])
            }
            return
        }

        do {
            try SystemFileAccess.verifiedWrite(
                data: binaryData,
                targetPath: path,
                accessPath: accessPath,
                createIfMissing: allowCreate,
                engine: engine
            )
        } catch {
            guard allowCreate else { throw error }
            let result = MainActor.assumeIsolated {
                SwissKnifeManager.shared.overwriteSystemFile(target: path, data: binaryData)
            }
            guard result.ok,
                  let written = try? Data(contentsOf: URL(fileURLWithPath: path)),
                  written == binaryData else {
                throw NSError(domain: "SwissKnife.Preset", code: 6, userInfo: [NSLocalizedDescriptionKey: L("Ошибка записи")])
            }
        }
    }

    private static func killProcess(named name: String) {
        var pid: pid_t = 0
        let args: [UnsafeMutablePointer<CChar>?] = [
            strdup("killall"),
            strdup("-9"),
            strdup(name),
            nil
        ]
        defer {
            for arg in args where arg != nil { free(arg) }
        }
        let spawned = posix_spawn(&pid, "/usr/bin/killall", nil, nil, args, environ) == 0
        if !spawned || pid == 0 {
            _ = SKKillProcessNamed(name, SIGKILL)
        }
    }
}
