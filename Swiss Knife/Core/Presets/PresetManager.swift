import Combine
import Foundation
import SwiftUI
import UIKit

@MainActor
final class PresetManager: ObservableObject {
    static let shared = PresetManager()

    @Published private(set) var profiles: [SwissProfile] = []
    @Published private(set) var isBusy = false
    @Published var statusMessage: String = ""
    @Published var notice: String?
    @Published var errorMessage: String?
    @Published var lastApplyReport: PresetApplyReport?
    @Published var pendingApplyProfileID: UUID?

    private init() {
        reload()
    }

    private var engineRaw: String {
        UserDefaults.standard.string(forKey: "selectedExploitEngine") ?? ExploitEngine.darkSword.rawValue
    }

    func reload() {
        profiles = PresetAssetStore.listProfiles()
    }

    func profile(withID id: UUID) -> SwissProfile? {
        profiles.first { $0.id == id }
    }

    // MARK: - Create / Export / Import

    func createProfileFromCurrent(name: String, author: String, notes: String) throws -> SwissProfile {
        let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedName.isEmpty else {
            throw NSError(
                domain: "SwissKnife.Preset",
                code: 1,
                userInfo: [NSLocalizedDescriptionKey: L("Введите название пресета.")]
            )
        }

        let fm = FileManager.default
        let id = UUID()
        let profileDir = PresetAssetStore.profileDirectory(for: id)
        let assetsDir = profileDir.appendingPathComponent("Assets", isDirectory: true)
        do {
            try PresetAssetStore.ensureDirectory(assetsDir)

            var profile = SwissProfile(
                id: id,
                name: trimmedName,
                author: author.trimmingCharacters(in: .whitespacesAndNewlines),
                notes: notes.trimmingCharacters(in: .whitespacesAndNewlines)
            )

            let defaults = UserDefaults.standard
            profile.appLanguage = defaults.string(forKey: "selectedAppLanguage") ?? ""
            profile.passcodeLanguage = defaults.string(forKey: "selectedPasscodeLanguage") ?? ""
            if defaults.object(forKey: "lockscreenFootnoteCustomText") != nil {
                profile.footnoteText = defaults.string(forKey: "lockscreenFootnoteCustomText") ?? ""
            }

            let iconManager = IconThemeManager.shared
            let selectedThemes = iconManager.selectedThemeNames
            profile.iconThemeNames = selectedThemes
            profile.iconOverrides = iconManager.iconOverrides
            for themeName in selectedThemes {
                guard let source = iconManager.exportThemeDirectory(named: themeName) else { continue }
                let destination = assetsDir
                    .appendingPathComponent("IconThemes", isDirectory: true)
                    .appendingPathComponent(PresetAssetStore.sanitizeFileName(themeName), isDirectory: true)
                try? PresetAssetStore.copyDirectoryContents(from: source, to: destination)
            }

            if let fontURL = PresetAssetStore.currentFontURL() {
                let ext = fontURL.pathExtension.isEmpty ? "ttf" : fontURL.pathExtension.lowercased()
                let relative = "Assets/Font/font.\(PresetAssetStore.sanitizeFileName(ext))"
                if let destination = PresetAssetStore.assetURL(profileID: id, relativePath: relative) {
                    do {
                        try PresetAssetStore.copyItemReplacing(from: fontURL, to: destination)
                        profile.fontAssetFileName = relative
                    } catch {
                        globallogger.log(L("[Пресеты] Не удалось сохранить шрифт: %@", Logger.russianDescription(of: error)))
                    }
                }
            }

            if let passthm = PresetAssetStore.latestDocumentFile(withExtension: "passthm") {
                let safeName = PresetAssetStore.sanitizeFileName(passthm.lastPathComponent)
                let relative = "Assets/Passcode/\(safeName)"
                if let destination = PresetAssetStore.assetURL(profileID: id, relativePath: relative) {
                    do {
                        try PresetAssetStore.copyItemReplacing(from: passthm, to: destination)
                        profile.passcodeThemeAsset = relative
                    } catch {
                        globallogger.log(L("[Пресеты] Не удалось сохранить тему код-пароля: %@", Logger.russianDescription(of: error)))
                    }
                }
            }

            if let tendies = PresetAssetStore.latestDocumentFile(withExtension: "tendies") {
                let safeName = PresetAssetStore.sanitizeFileName(tendies.lastPathComponent)
                let relative = "Assets/Wallpaper/\(safeName)"
                if let destination = PresetAssetStore.assetURL(profileID: id, relativePath: relative) {
                    do {
                        try PresetAssetStore.copyItemReplacing(from: tendies, to: destination)
                        profile.wallpaperAsset = relative
                    } catch {
                        globallogger.log(L("[Пресеты] Не удалось сохранить обои: %@", Logger.russianDescription(of: error)))
                    }
                }
            }

            try PresetAssetStore.saveProfile(profile)
            reload()
            return profile
        } catch {
            try? fm.removeItem(at: profileDir)
            throw error
        }
    }

    func deleteProfile(_ profile: SwissProfile) {
        PresetAssetStore.removeProfileDirectory(id: profile.id)
        reload()
    }

    func exportProfileFile(_ profile: SwissProfile) throws -> URL {
        let fm = FileManager.default
        let sourceDir = PresetAssetStore.profileDirectory(for: profile.id)
        guard fm.fileExists(atPath: sourceDir.appendingPathComponent("profile.json").path) else {
            throw NSError(
                domain: "SwissKnife.Preset",
                code: 10,
                userInfo: [NSLocalizedDescriptionKey: L("Профиль не найден.")]
            )
        }
        let exportDir = PresetAssetStore.documentsDirectory.appendingPathComponent("PresetsExports", isDirectory: true)
        try PresetAssetStore.ensureDirectory(exportDir)
        let destination = exportDir.appendingPathComponent(PresetAssetStore.sanitizeFileName(profile.name) + ".swissprofile")
        if fm.fileExists(atPath: destination.path) {
            try fm.removeItem(at: destination)
        }
        try TendiesExporter.zipDirectory(sourceDir, to: destination) { _ in }
        return destination
    }

    func importProfileFile(from url: URL) async throws -> SwissProfile {
        let fm = FileManager.default
        let accessing = url.startAccessingSecurityScopedResource()
        defer { if accessing { url.stopAccessingSecurityScopedResource() } }

        if let size = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize), size > 256 * 1024 * 1024 {
            throw NSError(
                domain: "SwissKnife.Preset",
                code: 12,
                userInfo: [NSLocalizedDescriptionKey: L("Файл пресета слишком большой.")]
            )
        }

        let tempDir = fm.temporaryDirectory.appendingPathComponent("SwissProfileImport-\(UUID().uuidString)", isDirectory: true)
        try PresetAssetStore.ensureDirectory(tempDir)
        defer { try? fm.removeItem(at: tempDir) }

        try TendiesExporter.extractSafely(archiveURL: url, to: tempDir)

        var profileDir = tempDir
        if !fm.fileExists(atPath: tempDir.appendingPathComponent("profile.json").path) {
            let children = (try? fm.contentsOfDirectory(at: tempDir, includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsHiddenFiles])) ?? []
            if let nested = children.first(where: {
                $0.hasDirectoryPath && fm.fileExists(atPath: $0.appendingPathComponent("profile.json").path)
            }) {
                profileDir = nested
            }
        }

        guard let data = try? Data(contentsOf: profileDir.appendingPathComponent("profile.json")) else {
            throw NSError(
                domain: "SwissKnife.Preset",
                code: 11,
                userInfo: [NSLocalizedDescriptionKey: L("В архиве нет файла profile.json.")]
            )
        }

        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        var profile = try decoder.decode(SwissProfile.self, from: data)
        guard profile.formatVersion <= 1 else {
            throw NSError(
                domain: "SwissKnife.Preset",
                code: 13,
                userInfo: [NSLocalizedDescriptionKey: L("Неподдерживаемая версия пресета.")]
            )
        }

        profile.id = UUID()
        let trimmedName = profile.name.trimmingCharacters(in: .whitespacesAndNewlines)
        profile.name = trimmedName.isEmpty ? L("Импортированный пресет") : trimmedName
        profile.updatedAt = Date()
        profile.fontAssetFileName = profile.fontAssetFileName.flatMap { PresetAssetStore.safeRelativePath($0) }
        profile.passcodeThemeAsset = profile.passcodeThemeAsset.flatMap { PresetAssetStore.safeRelativePath($0) }
        profile.wallpaperAsset = profile.wallpaperAsset.flatMap { PresetAssetStore.safeRelativePath($0) }

        let destinationDir = PresetAssetStore.profileDirectory(for: profile.id)
        if fm.fileExists(atPath: destinationDir.path) {
            try fm.removeItem(at: destinationDir)
        }
        try fm.moveItem(at: profileDir, to: destinationDir)
        try PresetAssetStore.saveProfile(profile)
        reload()
        return profile
    }

    func importProfileFromURL(_ url: URL) async throws -> SwissProfile {
        guard url.scheme?.lowercased() == "https" else {
            throw NSError(
                domain: "SwissKnife.Preset",
                code: 14,
                userInfo: [NSLocalizedDescriptionKey: L("Разрешены только HTTPS-ссылки на пресеты.")]
            )
        }
        let (temporaryURL, response) = try await URLSession.shared.download(from: url)
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
            throw NSError(
                domain: "SwissKnife.Preset",
                code: 15,
                userInfo: [NSLocalizedDescriptionKey: L("Не удалось скачать пресет по ссылке.")]
            )
        }
        return try await importProfileFile(from: temporaryURL)
    }

    // MARK: - Apply

    func applyProfile(_ profile: SwissProfile) async -> PresetApplyReport {
        isBusy = true
        statusMessage = L("Применение пресета «%@»...", profile.name)
        notice = nil
        errorMessage = nil
        lastApplyReport = nil

        var steps: [PresetApplyStep] = []
        var didModifySystem = false
        let defaults = UserDefaults.standard

        func addStep(_ title: String, _ success: Bool, _ message: String) {
            steps.append(PresetApplyStep(title: title, success: success, message: message))
        }

        if let code = profile.appLanguage {
            if code.isEmpty {
                addStep(L("Язык приложения"), true, L("Язык приложения не изменён."))
            } else {
                applyAppLanguage(code)
                addStep(L("Язык приложения"), true, L("Установлен язык: %@", code))
            }
            await _Concurrency.Task.yield()
        }

        if let code = profile.passcodeLanguage, !code.isEmpty {
            defaults.set(code, forKey: "selectedPasscodeLanguage")
            addStep(L("Язык код-пароля"), true, L("Установлен язык: %@", code))
        }

        if profile.iconThemeNames != nil || profile.iconOverrides != nil {
            let iconResult = applyIconThemes(profile)
            addStep(L("Икон-темы"), iconResult.ok, iconResult.message)
            if iconResult.ok { didModifySystem = true }
            await _Concurrency.Task.yield()
        }

        if let text = profile.footnoteText {
            defaults.set(text, forKey: "lockscreenFootnoteCustomText")
            let result = PresetSystemWriter.applyFootnote(text: text, engineRaw: engineRaw)
            addStep(L("Подпись экрана блокировки"), result.ok, result.message)
            if result.ok { didModifySystem = true }
            await _Concurrency.Task.yield()
        }

        if let relative = profile.fontAssetFileName {
            if let url = PresetAssetStore.assetURL(profileID: profile.id, relativePath: relative),
               FileManager.default.fileExists(atPath: url.path) {
                let result = PresetFontInstaller.applyFontFile(at: url)
                addStep(L("Системный шрифт"), result.ok, result.message)
                if result.ok { didModifySystem = true }
            } else {
                addStep(L("Системный шрифт"), false, L("Файл шрифта отсутствует в пресете."))
            }
            await _Concurrency.Task.yield()
        }

        if let relative = profile.passcodeThemeAsset {
            if let url = PresetAssetStore.assetURL(profileID: profile.id, relativePath: relative),
               FileManager.default.fileExists(atPath: url.path) {
                do {
                    let destination = PresetAssetStore.documentsDirectory.appendingPathComponent(PresetAssetStore.sanitizeFileName(url.lastPathComponent))
                    try PresetAssetStore.copyItemReplacing(from: url, to: destination)
                    NotificationCenter.default.post(
                        name: NSNotification.Name("SwissKnifeOpenImportedFile"),
                        object: destination,
                        userInfo: ["type": "passthm"]
                    )
                    addStep(L("Тема код-пароля"), true, L("Файл передан в модуль код-пароля: %@", destination.lastPathComponent))
                    didModifySystem = true
                } catch {
                    addStep(L("Тема код-пароля"), false, error.localizedDescription)
                }
            } else {
                addStep(L("Тема код-пароля"), false, L("Файл темы код-пароля отсутствует в пресете."))
            }
        }

        if let relative = profile.wallpaperAsset {
            if let url = PresetAssetStore.assetURL(profileID: profile.id, relativePath: relative),
               FileManager.default.fileExists(atPath: url.path) {
                do {
                    let destination = PresetAssetStore.documentsDirectory.appendingPathComponent(PresetAssetStore.sanitizeFileName(url.lastPathComponent))
                    try PresetAssetStore.copyItemReplacing(from: url, to: destination)
                    NotificationCenter.default.post(
                        name: NSNotification.Name("SwissKnifeOpenImportedFile"),
                        object: destination,
                        userInfo: ["type": "tendies"]
                    )
                    addStep(L("Обои"), true, L("Файл передан в модуль обоев: %@", destination.lastPathComponent))
                    didModifySystem = true
                } catch {
                    addStep(L("Обои"), false, error.localizedDescription)
                }
            } else {
                addStep(L("Обои"), false, L("Файл обоев отсутствует в пресете."))
            }
        }

        let report = PresetApplyReport(profileName: profile.name, date: Date(), steps: steps)
        lastApplyReport = report
        isBusy = false
        statusMessage = report.isSuccess
            ? L("Пресет «%@» применён.", profile.name)
            : L("Пресет «%@» применён с ошибками: %@.", profile.name, String(report.failureCount))
        globallogger.log(L("[Пресеты] %@", statusMessage))

        if didModifySystem {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) {
                SwissKnifeManager.shared.respring()
            }
        }
        return report
    }

    private func applyIconThemes(_ profile: SwissProfile) -> (ok: Bool, message: String) {
        let manager = IconThemeManager.shared
        let fm = FileManager.default
        var importErrors: [String] = []

        if let names = profile.iconThemeNames {
            for name in names {
                let sanitized = PresetAssetStore.sanitizeFileName(name)
                guard let dir = PresetAssetStore.assetURL(profileID: profile.id, relativePath: "Assets/IconThemes/\(sanitized)") else { continue }
                var isDirectory: ObjCBool = false
                if fm.fileExists(atPath: dir.path, isDirectory: &isDirectory), isDirectory.boolValue {
                    do {
                        try manager.importTheme(from: dir, preferredName: name)
                    } catch {
                        importErrors.append("\(name): \(error.localizedDescription)")
                    }
                }
            }
            let available = Set(manager.themes.map(\.name))
            let selected = names.filter { available.contains($0) }
            if !names.isEmpty && selected.isEmpty {
                return (false, (importErrors + [L("Икон-темы из пресета не найдены на устройстве.")]).joined(separator: "\n"))
            }
            manager.selectedThemeNames = selected
        }

        if let overrides = profile.iconOverrides {
            manager.iconOverrides = overrides
        }
        manager.saveSelection()

        do {
            let applyErrors = try manager.applyThemes()
            let allErrors = importErrors + applyErrors
            if allErrors.isEmpty {
                let count = (profile.iconThemeNames ?? []).count
                return (true, count > 0 ? L("Икон-темы применены (тем: %@).", String(count)) : L("Икон-темы применены."))
            }
            return (false, allErrors.joined(separator: "\n"))
        } catch {
            return (false, ([error.localizedDescription] + importErrors).joined(separator: "\n"))
        }
    }

    // MARK: - Sharing / Deep Links

    func shareLink(for profile: SwissProfile) -> String {
        "swissknife://preset/apply?id=\(profile.id.uuidString)"
    }

    func qrLink(for profile: SwissProfile) -> String? {
        let code = PresetShareCode(
            name: profile.name,
            author: profile.author,
            notes: profile.notes,
            appLanguage: profile.appLanguage,
            passcodeLanguage: profile.passcodeLanguage,
            footnoteText: profile.footnoteText,
            iconThemeNames: profile.iconThemeNames,
            iconOverrides: profile.iconOverrides
        )
        guard let encoded = PresetAssetStore.encodeShareCode(code) else { return nil }
        let link = "swissknife://preset/import?data=\(encoded)&apply=1"
        return link.count <= 2200 ? link : nil
    }

    private func saveShareCodeAsProfile(_ code: PresetShareCode) throws -> SwissProfile {
        let id = UUID()
        let dir = PresetAssetStore.profileDirectory(for: id)
        try PresetAssetStore.ensureDirectory(dir)
        let trimmedName = code.name.trimmingCharacters(in: .whitespacesAndNewlines)
        var profile = SwissProfile(
            id: id,
            name: trimmedName.isEmpty ? L("Пресет из QR-кода") : trimmedName,
            author: code.author,
            notes: code.notes
        )
        profile.appLanguage = code.appLanguage
        profile.passcodeLanguage = code.passcodeLanguage
        profile.footnoteText = code.footnoteText
        profile.iconThemeNames = code.iconThemeNames
        profile.iconOverrides = code.iconOverrides
        try PresetAssetStore.saveProfile(profile)
        reload()
        return profile
    }

    func handleDeepLink(_ url: URL) -> Bool {
        guard url.scheme?.lowercased() == "swissknife" else { return false }
        let components = URLComponents(url: url, resolvingAgainstBaseURL: false)
        let host = (url.host ?? "").lowercased()
        let path = url.path.lowercased()
        var query: [String: String] = [:]
        for item in components?.queryItems ?? [] {
            if let value = item.value {
                query[item.name.lowercased()] = value
            }
        }

        if host == "respring" || path == "/respring" {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
                SwissKnifeManager.shared.respring()
            }
            return true
        }

        if host == "preset" || host == "presets" || host == "import" {
            let actionPath = path.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
            if host == "import" || actionPath.contains("import") {
                if let encoded = query["data"], let share = PresetAssetStore.decodeShareCode(encoded) {
                    do {
                        let profile = try saveShareCodeAsProfile(share)
                        if query["apply"] == "1" { pendingApplyProfileID = profile.id }
                        notice = L("Импортирован пресет «%@» из QR-кода.", profile.name)
                    } catch {
                        errorMessage = error.localizedDescription
                    }
                    NotificationCenter.default.post(name: .swissKnifeOpenPresets, object: nil)
                    return true
                }
                if let rawURL = query["url"], let remote = URL(string: rawURL) {
                    let applyAfter = query["apply"] == "1"
                    statusMessage = L("Загрузка пресета по ссылке...")
                    _Concurrency.Task { @MainActor in
                        do {
                            let profile = try await self.importProfileFromURL(remote)
                            if applyAfter { self.pendingApplyProfileID = profile.id }
                            self.notice = L("Импортирован пресет «%@».", profile.name)
                        } catch {
                            self.errorMessage = error.localizedDescription
                        }
                        NotificationCenter.default.post(name: .swissKnifeOpenPresets, object: nil)
                    }
                    return true
                }
                errorMessage = L("Некорректная ссылка импорта пресета.")
                NotificationCenter.default.post(name: .swissKnifeOpenPresets, object: nil)
                return true
            }

            if actionPath.contains("apply") {
                reload()
                var found: SwissProfile?
                if let idString = query["id"], let id = UUID(uuidString: idString) {
                    found = profiles.first { $0.id == id }
                } else if let name = query["name"] {
                    found = profiles.first { $0.name.localizedCaseInsensitiveCompare(name) == .orderedSame }
                }
                if let found {
                    pendingApplyProfileID = found.id
                } else {
                    errorMessage = L("Пресет не найден на этом устройстве.")
                }
                NotificationCenter.default.post(name: .swissKnifeOpenPresets, object: nil)
                return true
            }

            NotificationCenter.default.post(name: .swissKnifeOpenPresets, object: nil)
            return true
        }

        NotificationCenter.default.post(name: .swissKnifeOpenPresets, object: nil)
        return true
    }

    func consumePendingApplyIfNeeded() async {
        guard let id = pendingApplyProfileID else { return }
        pendingApplyProfileID = nil
        reload()
        guard let profile = profile(withID: id) else {
            errorMessage = L("Пресет не найден на этом устройстве.")
            return
        }
        _ = await applyProfile(profile)
    }
}
