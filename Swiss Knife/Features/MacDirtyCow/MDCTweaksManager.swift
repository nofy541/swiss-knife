import Foundation
import SwiftUI

/// SpringBoard material tweaks that Cowabunga applies through MacDirtyCow.
/// Only tweaks with matching original backups in `OverwriteFiles/SpringboardFiles/BackupFiles`
/// are exposed, so every toggle can be safely reverted in place.
nonisolated enum MDCTweak: String, CaseIterable, Identifiable {
    case dockHidden
    case ccModuleBackgroundHidden
    case libraryPodBackgroundHidden
    case notificationBackgroundHidden

    var id: String { rawValue }

    var title: String {
        switch self {
        case .dockHidden: return L("Скрыть Dock")
        case .ccModuleBackgroundHidden: return L("Фон модулей Пункта управления")
        case .libraryPodBackgroundHidden: return L("Фон подборок «Медиатека»")
        case .notificationBackgroundHidden: return L("Фон баннеров уведомлений")
        }
    }

    var subtitle: String {
        switch self {
        case .dockHidden: return L("Убирает подложку Dock на домашнем экране")
        case .ccModuleBackgroundHidden: return L("Прозрачный фон плиток Пункта управления")
        case .libraryPodBackgroundHidden: return L("Убирает фон карточек в Медиатеке приложений")
        case .notificationBackgroundHidden: return L("Прозрачная подложка баннеров уведомлений")
        }
    }

    var systemImage: String {
        switch self {
        case .dockHidden: return "dock.rectangle"
        case .ccModuleBackgroundHidden: return "switch.2"
        case .libraryPodBackgroundHidden: return "square.stack.3d.up.fill"
        case .notificationBackgroundHidden: return "platter.filled.top.iphone"
        }
    }

    var tint: Color {
        switch self {
        case .dockHidden: return .blue
        case .ccModuleBackgroundHidden: return .teal
        case .libraryPodBackgroundHidden: return .indigo
        case .notificationBackgroundHidden: return .orange
        }
    }

    /// (system path relative to /System/Library/PrivateFrameworks, backup relative to BackupFiles)
    var files: [(path: String, backup: String)] {
        switch self {
        case .dockHidden:
            return [
                ("CoreMaterial.framework/dockDark.materialrecipe", "Dock/dockDark.materialrecipe"),
                ("CoreMaterial.framework/dockLight.materialrecipe", "Dock/dockLight.materialrecipe")
            ]
        case .ccModuleBackgroundHidden:
            return [
                ("CoreMaterial.framework/modules.materialrecipe", "Module/modules.materialrecipe")
            ]
        case .libraryPodBackgroundHidden:
            return [
                ("SpringBoardHome.framework/podBackgroundViewLight.visualstyleset", "LibraryFolder/podBackgroundViewLight.visualstyleset"),
                ("SpringBoardHome.framework/podBackgroundViewDark.visualstyleset", "LibraryFolder/podBackgroundViewDark.visualstyleset")
            ]
        case .notificationBackgroundHidden:
            return [
                ("CoreMaterial.framework/platters.materialrecipe", "Notif/platters.materialrecipe"),
                ("CoreMaterial.framework/plattersDark.materialrecipe", "Notif/plattersDark.materialrecipe")
            ]
        }
    }

    var defaultsKey: String { "swissknife.mdc.tweak.\(rawValue)" }
}

nonisolated enum MDCTweaksManager {
    private static let frameworksRoot = "/System/Library/PrivateFrameworks"

    static func backupRoot() -> String {
        Bundle.main.bundlePath + "/OverwriteFiles/SpringboardFiles/BackupFiles"
    }

    static func isDisabled(_ tweak: MDCTweak) -> Bool {
        UserDefaults.standard.bool(forKey: tweak.defaultsKey)
    }

    /// Applies ("disabled = true") or reverts a tweak. Reverting restores the
    /// exact original bytes saved in the bundled OverwriteFiles backups.
    static func apply(_ tweak: MDCTweak, disabled: Bool) throws {
        let fm = FileManager.default
        let backupRoot = backupRoot()
        for item in tweak.files {
            let target = (frameworksRoot as NSString).appendingPathComponent(item.path)
            guard fm.fileExists(atPath: target) else {
                throw NSError(domain: "MDCTweaks", code: 1, userInfo: [
                    NSLocalizedDescriptionKey: L("Файл не найден на этой версии iOS: %@", item.path)
                ])
            }

            let backup = (backupRoot as NSString).appendingPathComponent(item.backup)
            guard let backupData = try? Data(contentsOf: URL(fileURLWithPath: backup)), !backupData.isEmpty else {
                throw NSError(domain: "MDCTweaks", code: 2, userInfo: [
                    NSLocalizedDescriptionKey: L("Не найден оригинальный файл для восстановления: %@", item.backup)
                ])
            }

            let data: Data
            if disabled {
                let originalSize = (try? Data(contentsOf: URL(fileURLWithPath: target)).count) ?? backupData.count
                if item.path.hasSuffix(".visualstyleset") {
                    // Matches Cowabunga's ColorSwapManager path for visual style sets.
                    data = try makeTransparentVisualStyle(from: backupData, targetSize: originalSize)
                } else {
                    // Matches Cowabunga's transparent material recipe template.
                    data = try makeTransparentMaterial(
                        targetSize: originalSize,
                        isModule: tweak == .ccModuleBackgroundHidden
                    )
                }
            } else {
                data = backupData
            }
            guard data.count > 0, data.count <= (try? Data(contentsOf: URL(fileURLWithPath: target)).count) ?? data.count else {
                throw NSError(domain: "MDCTweaks", code: 3, userInfo: [
                    NSLocalizedDescriptionKey: L("Размер замены больше оригинала: %@", item.path)
                ])
            }
            try MDC.overwriteFile(at: target, with: data)
        }
        UserDefaults.standard.set(disabled, forKey: tweak.defaultsKey)
        ExploitLog.success("MacDirtyCow", "\(tweak.title): \(disabled ? "выключено" : "восстановлено").")
    }

    // MARK: - Transparent material generation (ported from Cowabunga)

    private static func makeTransparentMaterial(targetSize: Int, isModule: Bool) throws -> Data {
        let templatePath = Bundle.main.bundlePath + "/OverwriteFiles/SpringboardFiles/replacement.materialrecipe"
        guard let template = try? Data(contentsOf: URL(fileURLWithPath: templatePath)),
              var plist = try PropertyListSerialization.propertyList(from: template, options: [], format: nil) as? [String: Any],
              var base = plist["baseMaterial"] as? [String: Any] else {
            throw NSError(domain: "MDCTweaks", code: 4, userInfo: [
                NSLocalizedDescriptionKey: L("В сборке отсутствует шаблон replacement.materialrecipe.")
            ])
        }

        var filtering = (base["materialFiltering"] as? [String: Any]) ?? [:]
        filtering["blurRadius"] = 0
        base["materialFiltering"] = filtering

        var tinting = (base["tinting"] as? [String: Any]) ?? [:]
        tinting["tintAlpha"] = 0
        tinting["tintColor"] = ["red": 0.5, "green": 0.5, "blue": 0.5, "alpha": 1.0]
        base["tinting"] = tinting
        plist["baseMaterial"] = base

        if isModule {
            plist["styles"] = ["fill": "moduleFill", "stroke": "moduleStroke"]
            plist["materialSettingsVersion"] = 2
        }
        return try addEmptyData(matchingSize: targetSize, to: plist)
    }

    private static func makeTransparentVisualStyle(from backupData: Data, targetSize: Int) throws -> Data {
        guard var changed = try PropertyListSerialization.propertyList(from: backupData, options: [], format: nil) as? [String: Any] else {
            throw NSError(domain: "MDCTweaks", code: 5, userInfo: [
                NSLocalizedDescriptionKey: L("Не удалось прочитать visualstyleset.")
            ])
        }

        func changeValue(
            dict: [String: Any],
            keyName: String,
            newName: String,
            replacement: Any
        ) -> [String: Any] {
            var newDict = dict
            for (key, value) in dict {
                if key == keyName {
                    newDict[key] = nil
                    newDict[newName] = replacement
                } else if let subdict = value as? [String: Any] {
                    newDict[key] = changeValue(dict: subdict, keyName: keyName, newName: newName, replacement: replacement)
                }
            }
            return newDict
        }

        changed["materialSettingsVersion"] = nil
        changed["visualStyleSetVersion"] = nil
        changed["MdC"] = nil

        let tintColor: [String: Double] = ["alpha": 0.0, "red": 0.5, "green": 0.5, "blue": 0.5]
        let tinting: [String: Any] = ["tintAlpha": 0.0, "tintColor": tintColor]
        let newMaterialFiltering: [String: Any] = ["blurRadius": 0, "tinting": tinting]

        changed = changeValue(dict: changed, keyName: "blurRadius", newName: "blurRadius", replacement: 0)
        changed = changeValue(dict: changed, keyName: "materialFiltering", newName: "materialFiltering", replacement: newMaterialFiltering)
        changed = changeValue(dict: changed, keyName: "filtering", newName: "tinting", replacement: tinting)
        return try addEmptyData(matchingSize: targetSize, to: changed)
    }

    private static func addEmptyData(matchingSize: Int, to plist: [String: Any]) throws -> Data {
        var newPlist = plist
        guard var newData = try? PropertyListSerialization.data(fromPropertyList: newPlist, format: .binary, options: 0) else {
            throw NSError(domain: "MDCTweaks", code: 6, userInfo: [
                NSLocalizedDescriptionKey: L("Не удалось сериализовать модифицированный файл.")
            ])
        }
        if newData.count == matchingSize { return newData }

        var newDataSize = newData.count
        var added = matchingSize - newDataSize
        if added < 0 { added = 1 }
        var count = 0
        while newDataSize != matchingSize && count < 200 {
            count += 1
            if added < 0 { break }
            newPlist.updateValue(String(repeating: "#", count: added), forKey: "MdC")
            guard let data = try? PropertyListSerialization.data(fromPropertyList: newPlist, format: .binary, options: 0) else {
                break
            }
            newData = data
            newDataSize = newData.count
            if count < 5 {
                added += matchingSize - newDataSize
            } else if newDataSize > matchingSize {
                added -= 1
            } else if newDataSize < matchingSize {
                added += 1
            }
        }
        guard newData.count == matchingSize else {
            throw NSError(domain: "MDCTweaks", code: 7, userInfo: [
                NSLocalizedDescriptionKey: L("Не удалось подобрать размер замены (%d вместо %d).", newData.count, matchingSize)
            ])
        }
        return newData
    }
}
