import Foundation

@MainActor
enum PresetFontInstaller {
    private static let overrideDirectory = "/var/mobile/Library/Fonts"
    private static let overrideFileNames = ["SFUI.ttf", "SystemFont.ttf"]
    private static let systemFontCandidates = [
        "/System/Library/Fonts/CoreUI/SFUI.ttf",
        "/System/Library/Fonts/Core/SFUI.ttf",
        "/System/Library/Fonts/LanguageSupport/SystemFont.ttf",
        "/System/Library/Fonts/Core/SystemFont.ttf",
        "/System/Library/Fonts/SystemFont.ttf",
        "/var/jb/System/Library/Fonts/CoreUI/SFUI.ttf",
        "/var/jb/System/Library/Fonts/Core/SFUI.ttf",
        "/var/jb/System/Library/Fonts/LanguageSupport/SystemFont.ttf"
    ]

    static func applyFontFile(at url: URL) -> (ok: Bool, message: String) {
        do {
            let data = try Data(contentsOf: url)
            return apply(data: data)
        } catch {
            return (false, L("Не удалось прочитать файл шрифта: %@", error.localizedDescription))
        }
    }

    static func apply(data rawData: Data) -> (ok: Bool, message: String) {
        guard FontPatcher.canPatch(data: rawData) else {
            return (false, L("Файл шрифта повреждён или не поддерживается."))
        }

        let engine = ExploitEngine.selected
        guard engine.supports(.fonts, sandboxReady: true) else {
            return (false, L("Движок %@ не поддерживает замену системных шрифтов.", engine.rawValue))
        }

        let patchedData = FontPatcher.patch(data: rawData)
        let fm = FileManager.default
        let overridePaths = overrideFileNames.map { "\(overrideDirectory)/\($0)" }
        let existingSystemPaths = systemFontCandidates.filter { fm.fileExists(atPath: $0) }
        var successCount = 0
        var firstError = ""

        if engine == .kfd {
            // KFD: файлы-переопределения
            do {
                try SystemFileAccess.withAccess(engine: .kfd, targetPath: overrideDirectory, createDir: true, requireWritable: true) { accessibleDir in
                    for name in overrideFileNames {
                        let target = (accessibleDir as NSString).appendingPathComponent(name)
                        SafetyNetStore.captureBeforeWrite(
                            targetPath: "\(overrideDirectory)/\(name)",
                            accessPath: target,
                            feature: .fonts,
                            engine: engine.rawValue,
                            title: L("Системный шрифт")
                        )
                        do {
                            try SystemFileAccess.verifiedWrite(data: patchedData, targetPath: target, createIfMissing: true)
                            successCount += 1
                        } catch {
                            if firstError.isEmpty { firstError = "\(target): \(error.localizedDescription)" }
                        }
                    }
                }
            } catch {
                if firstError.isEmpty { firstError = error.localizedDescription }
            }

            // KFD: системные файлы шрифтов
            let grouped = Dictionary(grouping: existingSystemPaths) {
                URL(fileURLWithPath: $0).deletingLastPathComponent().path
            }
            for (directory, paths) in grouped {
                do {
                    try SystemFileAccess.withAccess(engine: .kfd, targetPath: directory, createDir: false, requireWritable: true) { accessibleDir in
                        for path in paths {
                            let name = URL(fileURLWithPath: path).lastPathComponent
                            let target = (accessibleDir as NSString).appendingPathComponent(name)
                            SafetyNetStore.captureBeforeWrite(
                                targetPath: path,
                                accessPath: target,
                                feature: .fonts,
                                engine: engine.rawValue,
                                title: L("Системный шрифт")
                            )
                            do {
                                try SystemFileAccess.verifiedWrite(data: patchedData, targetPath: target, createIfMissing: false)
                                successCount += 1
                            } catch {
                                if firstError.isEmpty { firstError = "\(target): \(error.localizedDescription)" }
                            }
                        }
                    }
                } catch {
                    if firstError.isEmpty { firstError = error.localizedDescription }
                }
            }
        } else if engine == .macDirtyCow {
            for path in existingSystemPaths {
                guard fm.fileExists(atPath: path),
                      let attrs = try? fm.attributesOfItem(atPath: path),
                      let sizeNum = attrs[.size] as? NSNumber else { continue }
                let targetSize = sizeNum.intValue
                guard targetSize > 0 else { continue }
                var payload = patchedData
                if payload.count > targetSize {
                    payload = Data(payload.prefix(targetSize))
                } else if payload.count < targetSize {
                    payload.append(Data(count: targetSize - payload.count))
                }
                SafetyNetStore.captureBeforeWrite(
                    targetPath: path,
                    accessPath: path,
                    feature: .fonts,
                    engine: engine.rawValue,
                    title: L("Системный шрифт")
                )
                do {
                    try MDC.overwriteFile(at: path, with: payload, unlockDataAtEnd: true, multipleIterations: false)
                    successCount += 1
                } catch {
                    if firstError.isEmpty { firstError = "\(path): \(error.localizedDescription)" }
                }
            }
            for path in overridePaths {
                SafetyNetStore.captureBeforeWrite(
                    targetPath: path,
                    accessPath: path,
                    feature: .fonts,
                    engine: engine.rawValue,
                    title: L("Системный шрифт")
                )
                let res = FontJailbreakHelper.writeFontTarget(data: patchedData, to: path, allowCreateIfMissing: true)
                if res.ok {
                    successCount += 1
                } else if firstError.isEmpty {
                    firstError = "\(path): \(res.reason)"
                }
            }
        } else {
            let targets = existingSystemPaths + overridePaths
            for path in targets {
                let isOverride = path.hasPrefix(overrideDirectory + "/")
                SafetyNetStore.captureBeforeWrite(
                    targetPath: path,
                    accessPath: path,
                    feature: .fonts,
                    engine: engine.rawValue,
                    title: L("Системный шрифт")
                )
                let res = FontJailbreakHelper.writeFontTarget(data: patchedData, to: path, allowCreateIfMissing: isOverride)
                if res.ok {
                    successCount += 1
                } else if firstError.isEmpty {
                    firstError = "\(path): \(res.reason)"
                }
            }
        }

        if successCount > 0 {
            return (true, L("Шрифт применён (файлов: %@).", String(successCount)))
        }
        return (false, firstError.isEmpty ? L("Не удалось применить шрифт.") : firstError)
    }
}
