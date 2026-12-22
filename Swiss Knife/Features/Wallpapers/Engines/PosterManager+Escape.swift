import AirliftFFI
import Compression
import SwiftUI
import UIKit
import ZIPFoundation

extension PosterManager {
    private static let escapeCollectionsExt = "com.apple.WallpaperKit.CollectionsPoster"
    private static let escapeContainerMetadata = ".com.apple.mobile_container_manager.metadata.plist"

    private static let escapeAllWallpaperExtensions: [String] = [
        "com.apple.WallpaperKit.CollectionsPoster",
        "com.apple.Posters.CollectionsPosterApp",
        "com.apple.MercuryPoster",
        "com.apple.PhotosUIPrivate.PhotosPosterProvider"
    ]

    private func ensureEscapeCoreReady() throws {
        guard BQCoreInit() else {
            ExploitLog.error("Escape", "BQCoreInit не прошёл — проверьте App Group и подпись.")
            throw NSError(
                domain: BQErrorDomain,
                code: -1,
                userInfo: [NSLocalizedDescriptionKey: L("BQCoreInit не прошёл. Проверьте App Group и подпись.")]
            )
        }
    }

    private func withEscapeLink<T>(targetPath: String, body: (String) throws -> T) throws -> T {
        ExploitLog.debug("Escape", "Запрос ссылки доступа к \(targetPath)…")
        var linkPtr: NSString?
        let handle = BQEscape(targetPath, &linkPtr)
        guard handle >= 0, let link = linkPtr as String?, !link.isEmpty else {
            ExploitLog.error("Escape", "BQEscape не выдал доступ к \(targetPath) (код \(handle)).")
            throw NSError(
                domain: BQErrorDomain,
                code: Int(handle),
                userInfo: [NSLocalizedDescriptionKey: L("BQEscape не выдал доступ (%@) к %@", String(handle), targetPath)]
            )
        }
        defer { BQEndEscape(handle) }
        do {
            let result = try body(link)
            ExploitLog.debug("Escape", "Операция с \(targetPath) завершена.")
            return result
        } catch {
            ExploitLog.failure("Escape", "операция с \(targetPath)", error: error)
            throw error
        }
    }

    private func removeDirectoryItemsEscape(at linkPath: String, fileManager: FileManager) -> (removed: Int, errors: [String]) {
        var removed = 0
        var errors: [String] = []
        let items = (try? fileManager.contentsOfDirectory(atPath: linkPath)) ?? []
        for item in items {
            if item == Self.escapeContainerMetadata { continue }
            let full = (linkPath as NSString).appendingPathComponent(item)
            _ = full.withCString { chflags($0, 0) }
            do {
                try fileManager.removeItem(atPath: full)
                removed += 1
            } catch {
                errors.append("\(item): \(error.localizedDescription)")
            }
        }
        return (removed, errors)
    }

    private func sectionDescriptorsPath(container: String, ext: String, version: Int) -> String {
        let base = (container as NSString).standardizingPath
        return "\(base)/Library/Application Support/PRBPosterExtensionDataStore/\(version)/Extensions/\(ext)/descriptors"
    }

    private func resetCollectionsSectionEscape(container: String, ext: String, version: Int, fileManager: FileManager) throws -> Int {
        let targetPath = sectionDescriptorsPath(container: container, ext: ext, version: version)
        return try withEscapeLink(targetPath: targetPath) { link in
            guard fileManager.fileExists(atPath: link) else {
                try? fileManager.createDirectory(atPath: link, withIntermediateDirectories: true, attributes: nil)
                return 0
            }
            let res = removeDirectoryItemsEscape(at: link, fileManager: fileManager)
            if res.removed == 0 && !res.errors.isEmpty {
                throw NSError(
                    domain: BQErrorDomain,
                    code: -2,
                    userInfo: [NSLocalizedDescriptionKey: res.errors.joined(separator: "; ")]
                )
            }
            return res.removed
        }
    }

    func applyTendiesEscape(fileURL: URL, completion: @escaping (Bool, String) -> Void) {
        guard !isInstalling else { return }
        ExploitLog.info("Escape", "Применение .tendies через Escape: \(fileURL.lastPathComponent).")

        Task {
            await MainActor.run {
                self.isInstalling = true
                self.errorMessage = nil
                self.oldVal = 0.01
                self.progress = 0.01
                self.currentTargetProgress = 0.01
                self.statusMessage = L("Сброс коллекций (Escape)...")
                self.startLiveProgressEngine()
            }

            let fm = FileManager.default
            let tempDir = fm.temporaryDirectory.appendingPathComponent("escape_tendies_\(UUID().uuidString)")

            do {
                try self.ensureEscapeCoreReady()
                try fm.createDirectory(at: tempDir, withIntermediateDirectories: true)
                defer { try? fm.removeItem(at: tempDir) }

                let isSecured = fileURL.startAccessingSecurityScopedResource()
                defer { if isSecured { fileURL.stopAccessingSecurityScopedResource() } }

                let localArchive = tempDir.appendingPathComponent(fileURL.lastPathComponent)
                if let fileData = try? Data(contentsOf: fileURL) {
                    try fileData.write(to: localArchive, options: .atomic)
                } else {
                    try fm.copyItem(at: fileURL, to: localArchive)
                }

                var findErr: NSString?
                guard let container = BQFindPosterBoardContainer(&findErr), !container.isEmpty else {
                    throw NSError(
                        domain: BQErrorDomain,
                        code: -4,
                        userInfo: [NSLocalizedDescriptionKey: (findErr as String?) ?? L("Не найден контейнер PosterBoard")]
                    )
                }

                let version = self.currentStructVersion()
                _ = try self.resetCollectionsSectionEscape(
                    container: container,
                    ext: Self.escapeCollectionsExt,
                    version: version,
                    fileManager: fm
                )

                await MainActor.run {
                    self.setTargetProgress(0.65, text: L("Применение пакета обоев (.tendies) через Escape..."))
                }

                var appliedCount: Int32 = 0
                var applyErr: NSString?
                let didApply = BQApplyTendiesWithProgress(localArchive, &appliedCount, &applyErr) { completed, total in
                    self.reportItemProgress(
                        completed: completed,
                        total: total,
                        start: 0.65,
                        end: 0.95,
                        text: L("Применение пакета обоев (.tendies) через Escape...")
                    )
                }
                guard didApply else {
                    throw NSError(
                        domain: BQErrorDomain,
                        code: -3,
                        userInfo: [NSLocalizedDescriptionKey: (applyErr as String?) ?? L("Ошибка применения .tendies через Escape")]
                    )
                }

                stopLiveProgressEngine()
                ExploitLog.success("Escape", "Пакет .tendies применён через Escape: \(appliedCount) элементов.")
                await MainActor.run {
                    self.currentTargetProgress = 1.0
                    self.oldVal = 1.0
                    self.progress = 1.0
                    self.statusMessage = L("Успешно применено через Escape")
                    self.isInstalling = false
                    completion(true, L("Коллекции сброшены, обои применены (%@) в режиме Escape. Откройте PosterBoard.", String(appliedCount)))
                }
            } catch {
                stopLiveProgressEngine()
                let errMsg = error.localizedDescription
                ExploitLog.failure("Escape", "applyTendiesEscape", error: error)
                await MainActor.run {
                    self.isInstalling = false
                    self.errorMessage = errMsg
                    self.statusMessage = errMsg
                    completion(false, errMsg)
                }
            }
        }
    }

    func fixBugEscape(completion: @escaping (Bool, String) -> Void) {
        guard !isInstalling else { return }
        ExploitLog.info("Escape", "Сброс коллекций обоев (fixBugEscape).")

        isInstalling = true
        errorMessage = nil
        oldVal = 0.01
        progress = 0.01
        currentTargetProgress = 0.01
        statusMessage = L("Сброс коллекций (Escape)...")
        startLiveProgressEngine()

        DispatchQueue.global(qos: .userInteractive).async {
            let fm = FileManager.default
            do {
                try self.ensureEscapeCoreReady()
                var findErr: NSString?
                guard let container = BQFindPosterBoardContainer(&findErr), !container.isEmpty else {
                    throw NSError(
                        domain: BQErrorDomain,
                        code: -4,
                        userInfo: [NSLocalizedDescriptionKey: (findErr as String?) ?? L("Не найден контейнер PosterBoard")]
                    )
                }

                let version = self.currentStructVersion()
                let removed = try self.resetCollectionsSectionEscape(
                    container: container,
                    ext: Self.escapeCollectionsExt,
                    version: version,
                    fileManager: fm
                )

                ExploitLog.success("Escape", "Коллекции сброшены через Escape: удалено \(removed).")
                DispatchQueue.main.async {
                    self.stopLiveProgressEngine()
                    self.currentTargetProgress = 1.0
                    self.oldVal = 1.0
                    self.progress = 1.0
                    self.statusMessage = L("Коллекции сброшены (Escape)")
                    self.isInstalling = false
                    completion(true, L("Коллекции сброшены (%@) в режиме Escape.", String(removed)))
                }
            } catch {
                let errMsg = error.localizedDescription
                ExploitLog.failure("Escape", "fixBugEscape", error: error)
                DispatchQueue.main.async {
                    self.stopLiveProgressEngine()
                    self.isInstalling = false
                    self.errorMessage = errMsg
                    self.statusMessage = errMsg
                    completion(false, errMsg)
                }
            }
        }
    }

    func purgeAllSectionsEscape(completion: @escaping (Bool, String) -> Void) {
        guard !isInstalling else { return }
        ExploitLog.info("Escape", "Полная очистка обоев через Escape.")

        isInstalling = true
        errorMessage = nil
        oldVal = 0.01
        progress = 0.01
        currentTargetProgress = 0.01
        statusMessage = L("Удаление всех обоев (Escape)...")
        startLiveProgressEngine()

        DispatchQueue.global(qos: .userInteractive).async {
            let fm = FileManager.default
            var totalRemoved = 0
            var errors: [String] = []
            var anySuccess = false

            do {
                try self.ensureEscapeCoreReady()

                var findErr: NSString?
                guard let container = BQFindPosterBoardContainer(&findErr), !container.isEmpty else {
                    throw NSError(
                        domain: BQErrorDomain,
                        code: -4,
                        userInfo: [NSLocalizedDescriptionKey: (findErr as String?) ?? L("Не найден контейнер PosterBoard")]
                    )
                }

                let base = (container as NSString).standardizingPath
                let version = self.currentStructVersion()
                let targets: [(String, String)] = [
                    ("DataStore", "\(base)/Library/Application Support/PRBPosterExtensionDataStore"),
                    ("Caches", "\(base)/Library/Caches"),
                    ("Documents", "\(base)/Documents")
                ] + Self.escapeAllWallpaperExtensions.map { ext in
                    (ext, self.sectionDescriptorsPath(container: base, ext: ext, version: version))
                }

                for (label, target) in targets {
                    do {
                        try self.withEscapeLink(targetPath: target) { link in
                            anySuccess = true
                            let res = self.removeDirectoryItemsEscape(at: link, fileManager: fm)
                            totalRemoved += res.removed
                            errors.append(contentsOf: res.errors.map { "\(label)/\($0)" })
                        }
                    } catch {
                        errors.append("\(label): \(error.localizedDescription)")
                    }
                }

                DispatchQueue.main.async {
                    self.stopLiveProgressEngine()
                    self.isInstalling = false
                    if anySuccess && errors.isEmpty {
                        ExploitLog.success("Escape", "Все обои удалены через Escape: \(totalRemoved) объектов.")
                        self.currentTargetProgress = 1.0
                        self.oldVal = 1.0
                        self.progress = 1.0
                        self.statusMessage = L("Все обои удалены (Escape)")
                        completion(true, L("Удалено объектов: %@ в режиме Escape.", String(totalRemoved)))
                    } else if anySuccess || totalRemoved > 0 {
                        ExploitLog.warning("Escape", "Очистка Escape частичная: удалено \(totalRemoved), ошибок \(errors.count).")
                        let summary = L("Удалено объектов: %@.\nОшибки:\n%@", String(totalRemoved), errors.joined(separator: "\n"))
                        self.errorMessage = summary
                        self.statusMessage = L("Очищено частично (Escape)")
                        completion(true, summary)
                    } else {
                        ExploitLog.error("Escape", "Не удалось очистить разделы обоев через Escape: \(errors.joined(separator: "; "))")
                        let msg = errors.isEmpty ? L("Не удалось очистить разделы обоев через Escape.") : errors.joined(separator: "\n")
                        self.errorMessage = msg
                        self.statusMessage = msg
                        completion(false, msg)
                    }
                }
            } catch {
                let errMsg = error.localizedDescription
                DispatchQueue.main.async {
                    self.stopLiveProgressEngine()
                    self.isInstalling = false
                    self.errorMessage = errMsg
                    self.statusMessage = errMsg
                    completion(false, errMsg)
                }
            }
        }
    }
}
