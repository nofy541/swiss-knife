import Foundation

nonisolated enum SafetyNetStore {
    private static let activeWindow: TimeInterval = 8.0
    private static let lock = NSLock()

    nonisolated(unsafe) private static var activeSnapshotID: UUID?
    nonisolated(unsafe) private static var activeFeature: SafetyFeature?
    nonisolated(unsafe) private static var activeEngine: String = ""
    nonisolated(unsafe) private static var activeLastUpdate: Date = .distantPast

    static var rootDirectory: URL {
        URL(fileURLWithPath: NSHomeDirectory())
            .appendingPathComponent("Library/Application Support/SwissKnife/SafetyNet", isDirectory: true)
    }

    static var snapshotsDirectory: URL {
        rootDirectory.appendingPathComponent("snapshots", isDirectory: true)
    }

    static func snapshotDirectory(for id: UUID) -> URL {
        snapshotsDirectory.appendingPathComponent(id.uuidString, isDirectory: true)
    }

    static func blobsDirectory(for id: UUID) -> URL {
        snapshotDirectory(for: id).appendingPathComponent("blobs", isDirectory: true)
    }

    private static func manifestURL(for id: UUID) -> URL {
        snapshotDirectory(for: id).appendingPathComponent("manifest.json")
    }

    private static func makeEncoder() -> JSONEncoder {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return encoder
    }

    private static func makeDecoder() -> JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }

    static func normalizedEngine(_ raw: String? = nil) -> String {
        let value = (raw?.isEmpty == false ? raw! : (UserDefaults.standard.string(forKey: "selectedExploitEngine") ?? "DarkSword"))
            .trimmingCharacters(in: .whitespacesAndNewlines)
        switch value.lowercased() {
        case "mdc", "macdirtycow":
            return "MacDirtyCow"
        case "darksword":
            return "DarkSword"
        case "kfd":
            return "KFD"
        case "escape":
            return "Escape"
        case "worsequery":
            return "WorseQuery"
        case "hotd0g":
            return "hotd0g"
        case "airlift":
            return "Airlift"
        case "sparserestore":
            return "SparseRestore"
        case "bookrestore":
            return "BookRestore"
        case "posterrestore":
            return "PosterRestore"
        case "dopamine":
            return "Dopamine"
        case "jailbreak", "root":
            return "Jailbreak"
        default:
            return value.isEmpty ? "DarkSword" : value
        }
    }

    static func inferFeature(for path: String) -> SafetyFeature {
        let lower = path.lowercased()
        if lower.contains("telephonyui") || lower.contains("passcodetheme") {
            return .passcode
        }
        if lower.contains("/fonts/") || lower.contains("sfui") || lower.contains("systemfont") {
            return .fonts
        }
        if lower.contains("configurationprofiles") || lower.contains("com.apple.springboard.plist") {
            return .footnote
        }
        if lower.contains("icon") || lower.contains("/applications/") || lower.contains("/var/containers/bundle/application") {
            return .icons
        }
        if lower.contains("poster") || lower.contains("wallpaper") {
            return .wallpaper
        }
        return .system
    }

    /// Сохраняет оригинал файла перед перезаписью. Несколько вызовов для одного
    /// и того же модуля и движка в течение короткого окна объединяются в один снимок.
    static func captureBeforeWrite(
        targetPath: String,
        accessPath: String? = nil,
        feature: SafetyFeature,
        engine: String? = nil,
        title: String? = nil
    ) {
        let resolvedEngine = normalizedEngine(engine)
        let fm = FileManager.default

        lock.lock()
        defer { lock.unlock() }

        let now = Date()
        var snapshotID: UUID
        var snapshot: SafetySnapshot

        if let existingID = activeSnapshotID,
           activeFeature == feature,
           activeEngine == resolvedEngine,
           now.timeIntervalSince(activeLastUpdate) < activeWindow,
           let existing = loadSnapshotUnlocked(id: existingID) {
            snapshotID = existingID
            snapshot = existing
        } else {
            snapshotID = UUID()
            snapshot = SafetySnapshot(
                id: snapshotID,
                title: title ?? feature.operationTitle,
                feature: feature,
                engine: resolvedEngine,
                createdAt: now,
                files: []
            )
            activeSnapshotID = snapshotID
            activeFeature = feature
            activeEngine = resolvedEngine
        }

        defer {
            activeLastUpdate = Date()
        }

        if snapshot.files.contains(where: { $0.targetPath == targetPath }) {
            return
        }

        let candidates = [accessPath, targetPath].compactMap { $0 }
        var originalData: Data?
        for path in candidates {
            guard let attrs = try? fm.attributesOfItem(atPath: path),
                  (attrs[.type] as? FileAttributeType) == .typeRegular else { continue }
            if let data = try? Data(contentsOf: URL(fileURLWithPath: path)) {
                originalData = data
                break
            }
        }

        var existedBefore = true
        if originalData == nil {
            if let accessPath {
                if fm.fileExists(atPath: accessPath) {
                    globallogger.log(L("[SafetyNet] Пропуск %@: файл существует, но недоступен для чтения.", targetPath))
                    return
                }
                existedBefore = false
            } else {
                // Без доступного пути нельзя безопасно отличить "файла нет" от
                // "файл скрыт песочницей" — пропускаем, чтобы откат ничего не удалил.
                globallogger.log(L("[SafetyNet] Пропуск %@: нет доступа на чтение оригинала.", targetPath))
                return
            }
        }

        do {
            let snapshotDir = snapshotDirectory(for: snapshotID)
            try fm.createDirectory(at: snapshotDir, withIntermediateDirectories: true)
            if snapshot.files.isEmpty {
                try fm.createDirectory(at: blobsDirectory(for: snapshotID), withIntermediateDirectories: true)
            }

            var backupFileName: String?
            if existedBefore, let originalData {
                let name = UUID().uuidString + ".blob"
                let blobURL = blobsDirectory(for: snapshotID).appendingPathComponent(name)
                try originalData.write(to: blobURL, options: [.atomic])
                backupFileName = name
            }

            snapshot.files.append(SafetyFileRecord(
                targetPath: targetPath,
                backupFileName: backupFileName,
                existedBefore: existedBefore,
                size: Int64(originalData?.count ?? 0),
                capturedAt: now
            ))
            try saveSnapshotUnlocked(snapshot)
            DispatchQueue.main.async {
                NotificationCenter.default.post(name: .safetyNetDidChange, object: snapshotID)
            }
        } catch {
            globallogger.log(L("[SafetyNet] Не удалось сохранить снимок для %@: %@", targetPath, Logger.russianDescription(of: error)))
        }
    }

    private static func saveSnapshotUnlocked(_ snapshot: SafetySnapshot) throws {
        let fm = FileManager.default
        let dir = snapshotDirectory(for: snapshot.id)
        try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        let data = try makeEncoder().encode(snapshot)
        try data.write(to: manifestURL(for: snapshot.id), options: [.atomic])
    }

    private static func loadSnapshotUnlocked(id: UUID) -> SafetySnapshot? {
        let url = manifestURL(for: id)
        guard let data = try? Data(contentsOf: url),
              let snapshot = try? makeDecoder().decode(SafetySnapshot.self, from: data) else { return nil }
        return snapshot
    }

    static func loadSnapshot(id: UUID) -> SafetySnapshot? {
        lock.lock()
        defer { lock.unlock() }
        return loadSnapshotUnlocked(id: id)
    }

    static func loadSnapshots() -> [SafetySnapshot] {
        let fm = FileManager.default
        let dirs = (try? fm.contentsOfDirectory(at: snapshotsDirectory, includingPropertiesForKeys: nil)) ?? []
        var result: [SafetySnapshot] = []
        for dir in dirs where dir.hasDirectoryPath {
            let manifest = dir.appendingPathComponent("manifest.json")
            if let data = try? Data(contentsOf: manifest),
               let snapshot = try? makeDecoder().decode(SafetySnapshot.self, from: data) {
                result.append(snapshot)
            }
        }
        return result.sorted { $0.createdAt > $1.createdAt }
    }

    static func blobData(snapshotID: UUID, record: SafetyFileRecord) -> Data? {
        guard let name = record.backupFileName else { return nil }
        return try? Data(contentsOf: blobsDirectory(for: snapshotID).appendingPathComponent(name))
    }

    static func totalBytes() -> Int64 {
        loadSnapshots().reduce(0) { $0 + $1.totalBytes }
    }

    static func deleteSnapshot(id: UUID) {
        try? FileManager.default.removeItem(at: snapshotDirectory(for: id))
        lock.lock()
        if activeSnapshotID == id {
            activeSnapshotID = nil
            activeFeature = nil
            activeLastUpdate = .distantPast
        }
        lock.unlock()
        DispatchQueue.main.async {
            NotificationCenter.default.post(name: .safetyNetDidChange, object: id)
        }
    }

    static func clearAllSnapshots() {
        try? FileManager.default.removeItem(at: snapshotsDirectory)
        lock.lock()
        activeSnapshotID = nil
        activeFeature = nil
        activeLastUpdate = .distantPast
        lock.unlock()
        DispatchQueue.main.async {
            NotificationCenter.default.post(name: .safetyNetDidChange, object: nil)
        }
    }

    static func exportLogJSON() -> URL? {
        let payload = SafetyNetExport(
            exportedAt: Date(),
            engine: normalizedEngine(nil),
            snapshots: loadSnapshots()
        )
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyyMMdd-HHmmss"
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("SwissKnife-SafetyNet-\(formatter.string(from: Date())).json")
        do {
            let data = try makeEncoder().encode(payload)
            try data.write(to: url, options: [.atomic])
            return url
        } catch {
            globallogger.log(L("[SafetyNet] Не удалось экспортировать журнал: %@", Logger.russianDescription(of: error)))
            return nil
        }
    }
}

nonisolated enum SafetyNetRestorer {
    private enum RestoreAction {
        case unchanged
        case restored
        case removed
    }

    static func restoreSnapshot(_ snapshot: SafetySnapshot, engineRaw: String) -> SafetyNetRestoreReport {
        var restored = 0
        var removed = 0
        var errors: [String] = []
        for record in snapshot.files {
            switch restore(record: record, snapshotID: snapshot.id, engineRaw: engineRaw) {
            case .success(let action):
                switch action {
                case .restored: restored += 1
                case .removed: removed += 1
                case .unchanged: break
                }
            case .failure(let message):
                errors.append("\(record.targetPath): \(message)")
            }
        }
        return SafetyNetRestoreReport(
            restoredCount: restored,
            removedCount: removed,
            failedCount: errors.count,
            errors: errors,
            date: Date()
        )
    }

    static func restoreAll(engineRaw: String) -> SafetyNetRestoreReport {
        let snapshots = SafetyNetStore.loadSnapshots().sorted { $0.createdAt < $1.createdAt }
        var earliest: [String: (record: SafetyFileRecord, snapshotID: UUID)] = [:]
        var order: [String] = []
        for snapshot in snapshots {
            for record in snapshot.files where earliest[record.targetPath] == nil {
                earliest[record.targetPath] = (record, snapshot.id)
                order.append(record.targetPath)
            }
        }

        var restored = 0
        var removed = 0
        var errors: [String] = []
        for path in order {
            guard let item = earliest[path] else { continue }
            switch restore(record: item.record, snapshotID: item.snapshotID, engineRaw: engineRaw) {
            case .success(let action):
                switch action {
                case .restored: restored += 1
                case .removed: removed += 1
                case .unchanged: break
                }
            case .failure(let message):
                errors.append("\(path): \(message)")
            }
        }
        return SafetyNetRestoreReport(
            restoredCount: restored,
            removedCount: removed,
            failedCount: errors.count,
            errors: errors,
            date: Date()
        )
    }

    private static func restore(record: SafetyFileRecord, snapshotID: UUID, engineRaw: String) -> Result<RestoreAction, String> {
        let engine = ExploitEngine(rawValue: engineRaw) ?? .darkSword
        let fm = FileManager.default

        if !record.existedBefore {
            do {
                var didRemove = false
                try SystemFileAccess.withAccess(engine: engine, targetPath: record.targetPath, createDir: false, requireWritable: true) { accessPath in
                    if fm.fileExists(atPath: accessPath) {
                        try fm.removeItem(atPath: accessPath)
                        didRemove = true
                    }
                    if fm.fileExists(atPath: accessPath) {
                        throw NSError(domain: "SwissKnife.SafetyNet", code: 1, userInfo: [NSLocalizedDescriptionKey: L("Файл всё ещё существует после удаления.")])
                    }
                }
                return .success(didRemove ? .removed : .unchanged)
            } catch {
                if fm.fileExists(atPath: record.targetPath) {
                    do {
                        try fm.removeItem(atPath: record.targetPath)
                        return .success(.removed)
                    } catch {
                        return .failure(error.localizedDescription)
                    }
                }
                return .failure(error.localizedDescription)
            }
        }

        guard let data = SafetyNetStore.blobData(snapshotID: snapshotID, record: record) else {
            return .failure(L("Резервная копия файла не найдена."))
        }

        do {
            try SystemFileAccess.withAccess(engine: engine, targetPath: record.targetPath, createDir: false, requireWritable: true) { accessPath in
                if data.isEmpty {
                    try PasscodeThemeManager.replaceExistingFile(data: data, at: accessPath)
                } else {
                    try SystemFileAccess.verifiedWrite(
                        data: data,
                        targetPath: record.targetPath,
                        accessPath: accessPath,
                        createIfMissing: true,
                        engine: engine
                    )
                }
            }
            return .success(.restored)
        } catch {
            do {
                try PasscodeThemeManager.replaceExistingFile(data: data, at: record.targetPath)
                guard let written = try? Data(contentsOf: URL(fileURLWithPath: record.targetPath)), written == data else {
                    return .failure(error.localizedDescription)
                }
                return .success(.restored)
            } catch {
                return .failure(error.localizedDescription)
            }
        }
    }
}
