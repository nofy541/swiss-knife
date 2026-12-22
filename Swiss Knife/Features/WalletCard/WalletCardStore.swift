import CryptoKit
import Foundation
import UIKit

enum WalletCardStoreError: LocalizedError {
    case lease(String)
    case list(String)
    case io(String)
    case noCards

    var errorDescription: String? {
        switch self {
        case .lease(let message):
            return L("Не удалось получить доступ: %@", message)
        case .list(let message):
            return L("Не удалось получить список карт: %@", message)
        case .io(let message):
            return L("Ошибка чтения/записи: %@", message)
        case .noCards:
            return L("В каталоге Passes не найдено файлов .pkpass")
        }
    }
}

struct WalletCardManifest: Codable {
    struct Entry: Codable {
        let kind: String
        let target: String
        let existed: Bool
        let storage: String?
    }

    let id: String
    let cardID: String
    let cardName: String
    let createdAt: TimeInterval
    let direction: String
    let entries: [Entry]
}

final class WalletCardStore: @unchecked Sendable {
    static let shared = WalletCardStore()

    struct ApplyResult {
        let written: Int
        let artworkHash: String
        let backupID: String?
    }

    private let fm = FileManager.default
    private(set) var cardsRoot: String?
    private(set) var passesRoot: String?
    private(set) var accessMethod = "hotd0g"

    private let candidates = [
        "/private/var/mobile/Library/Passes/Cards",
        "/private/var/mobile/Library/Passes",
    ]

    private var accessEngine: ExploitEngine {
        ExploitEngine(rawValue: UserDefaults.standard.string(forKey: "selectedExploitEngine") ?? "") ?? .hotd0g
    }

    private var baseDirectory: URL {
        let appSupport = fm.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Application Support", isDirectory: true)
        return appSupport.appendingPathComponent("SwissKnife/WalletCard", isDirectory: true)
    }

    private var backupsDirectory: URL {
        baseDirectory.appendingPathComponent("Backups", isDirectory: true)
    }

    private var indexURL: URL {
        baseDirectory.appendingPathComponent("applied.json")
    }

    private func withAccess<T>(
        path: String,
        createDir: Bool = false,
        requireWritable: Bool = false,
        body: (String) throws -> T
    ) throws -> T {
        try SystemFileAccess.withAccess(
            engine: accessEngine,
            targetPath: path,
            createDir: createDir,
            requireWritable: requireWritable,
            body: body
        )
    }

    // MARK: - Access

    @discardableResult
    func acquire() throws -> String {
        if let root = cardsRoot, fm.fileExists(atPath: root) {
            return root
        }
        var failures: [String] = []
        for candidate in candidates {
            do {
                var resolvedRoot: String?
                var available = false
                try withAccess(path: candidate, createDir: false, requireWritable: false) { accessible in
                    var isDir: ObjCBool = false
                    guard fm.fileExists(atPath: accessible, isDirectory: &isDir), isDir.boolValue else { return }
                    available = true
                    if candidate.hasSuffix("/Passes") {
                        let cardsCandidate = accessible + "/Cards"
                        var cardsIsDir: ObjCBool = false
                        if fm.fileExists(atPath: cardsCandidate, isDirectory: &cardsIsDir), cardsIsDir.boolValue {
                            resolvedRoot = cardsCandidate
                        } else {
                            resolvedRoot = accessible
                        }
                    } else {
                        resolvedRoot = accessible
                    }
                }
                guard available, let root = resolvedRoot else {
                    failures.append("\(candidate): \(L("Каталог недоступен"))")
                    continue
                }
                cardsRoot = root
                passesRoot = (root as NSString).deletingLastPathComponent
                accessMethod = "hotd0g"
                return root
            } catch {
                failures.append("\(candidate): \(error.localizedDescription)")
            }
        }
        throw WalletCardStoreError.lease(failures.joined(separator: " | "))
    }

    // MARK: - Scan

    func scan() throws -> [WalletCard] {
        let root = try acquire()
        let applied = loadAppliedIndex()

        struct RawCard {
            let id: String
            let directory: String
            let organization: String
            let title: String
            let network: String
            let passType: String
            let art: Data?
        }

        var rawCards: [RawCard] = []
        try withAccess(path: root, createDir: false, requireWritable: false) { accessibleRoot in
            let names: [String]
            do {
                names = try fm.contentsOfDirectory(atPath: accessibleRoot)
            } catch {
                throw WalletCardStoreError.list(error.localizedDescription)
            }
            for name in names.sorted() where name.hasSuffix(".pkpass") {
                let id = String(name.dropLast(".pkpass".count))
                let dir = accessibleRoot + "/" + name
                let meta = readPassJSON(dir)
                let art = readFirstArt(dir)
                rawCards.append(RawCard(
                    id: id,
                    directory: dir,
                    organization: meta.organization,
                    title: meta.title,
                    network: meta.network,
                    passType: meta.passType,
                    art: art
                ))
            }
        }

        var cards: [WalletCard] = []
        for raw in rawCards {
            let thumb = raw.art
                .flatMap { WalletCardRenderer.image(fromArt: $0) }
                .flatMap { WalletCardRenderer.thumbnail(fromImage: $0) }
            let hash = raw.art.map { Self.digest($0) } ?? "-"
            cards.append(WalletCard(
                id: raw.id,
                directory: raw.directory,
                organization: raw.organization,
                title: raw.title,
                network: raw.network,
                passType: raw.passType,
                thumbnailPNG: thumb,
                appliedAt: applied[raw.id].map { Date(timeIntervalSince1970: $0) },
                artworkHash: hash
            ))
        }
        if cards.isEmpty {
            throw WalletCardStoreError.noCards
        }
        return cards
    }

    // MARK: - Apply

    func apply(pngData: Data, to card: WalletCard, log: @escaping (String) -> Void) throws -> ApplyResult {
        let root = try acquire()
        guard let image = UIImage(data: pngData) else {
            throw WalletCardStoreError.io(L("Не удалось декодировать изображение"))
        }

        var applyResult: ApplyResult?
        try withAccess(path: root, createDir: false, requireWritable: true) { accessibleRoot in
            let passDir = accessibleRoot + "/" + card.id + ".pkpass"
            guard fm.fileExists(atPath: passDir) else {
                throw WalletCardStoreError.io(L("Карта не найдена: %@", passDir))
            }

            let plan = Self.artPlan(in: passDir, image: image, fileManager: fm)
            guard !plan.isEmpty else {
                throw WalletCardStoreError.io(L("В этой карте есть только icon/logo, нет файлов для замены изображения."))
            }
            var skins: [String: Data] = [:]
            for item in plan { skins[item.name] = item.data }
            log(L("Сгенерированы изображения по файлам карты: %@", skins.keys.sorted().joined(separator: ", ")))

            let stamp = Self.stamp()
            let backupID = "\(card.id)-\(stamp)-\(UUID().uuidString)"
            let backupDir = backupsDirectory.appendingPathComponent(backupID, isDirectory: true)
            let filesDir = backupDir.appendingPathComponent("files", isDirectory: true)
            var entries: [WalletCardManifest.Entry] = []
            var published = false
            defer {
                if !published {
                    try? fm.removeItem(at: backupDir)
                }
            }

            do {
                try fm.createDirectory(at: filesDir, withIntermediateDirectories: true)
            } catch {
                throw WalletCardStoreError.io(L("Не удалось создать резервную копию: %@", error.localizedDescription))
            }

            for (name, _) in skins.sorted(by: { $0.key < $1.key }) {
                let target = passDir + "/" + name
                let existed = fm.fileExists(atPath: target)
                if existed {
                    let stored = "skin__" + name
                    do {
                        try fm.copyItem(atPath: target, toPath: filesDir.appendingPathComponent(stored).path)
                    } catch {
                        throw WalletCardStoreError.io(L("Не удалось сохранить резервную копию %@: %@", name, error.localizedDescription))
                    }
                }
                entries.append(.init(kind: "skin", target: name, existed: existed, storage: existed ? "skin__" + name : nil))
            }

            var cacheTargets: [URL] = []
            for ext in [".cache", ".pkcache"] {
                let cacheDir = accessibleRoot + "/" + card.id + ext
                var isDir: ObjCBool = false
                guard fm.fileExists(atPath: cacheDir, isDirectory: &isDir), isDir.boolValue else { continue }
                for leaf in ["FrontFace", "Preview", "PlaceHolder"] {
                    let target = cacheDir + "/" + leaf
                    let existed = fm.fileExists(atPath: target)
                    if existed {
                        let url = URL(fileURLWithPath: target)
                        guard try url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile == true else {
                            throw WalletCardStoreError.io(L("Кэш не является обычным файлом: %@", leaf))
                        }
                        let stored = "cache__\(ext)__\(leaf)"
                        do {
                            try fm.copyItem(atPath: target, toPath: filesDir.appendingPathComponent(stored).path)
                        } catch {
                            throw WalletCardStoreError.io(L("Не удалось сохранить резервную копию %@: %@", leaf, error.localizedDescription))
                        }
                    }
                    entries.append(.init(kind: "cache", target: "\(ext)|\(leaf)", existed: existed, storage: existed ? "cache__\(ext)__\(leaf)" : nil))
                    cacheTargets.append(URL(fileURLWithPath: target))
                }
            }

            let manifest = WalletCardManifest(
                id: backupID,
                cardID: card.id,
                cardName: card.displayName,
                createdAt: Date().timeIntervalSince1970,
                direction: "flash",
                entries: entries
            )
            do {
                let manifestData = try JSONEncoder().encode(manifest)
                try manifestData.write(to: backupDir.appendingPathComponent("manifest.json"), options: .atomic)
            } catch {
                throw WalletCardStoreError.io(L("Не удалось сохранить резервную копию: %@", error.localizedDescription))
            }
            published = true

            var written = 0
            for (name, data) in skins.sorted(by: { $0.key < $1.key }) {
                let target = passDir + "/" + name
                do {
                    try PasscodeThemeManager.replaceExistingFile(data: data, at: target)
                    written += 1
                } catch {
                    throw WalletCardStoreError.io(L("Не удалось записать %@: %@", name, error.localizedDescription))
                }
            }
            log(L("Записано файлов: %lld", Int64(written)))

            let corrupted = Data("corrupted".utf8)
            for target in cacheTargets {
                do {
                    try PasscodeThemeManager.replaceExistingFile(data: corrupted, at: target.path)
                } catch {
                    throw WalletCardStoreError.io(L("Не удалось сбросить кэш %@: %@", target.lastPathComponent, error.localizedDescription))
                }
            }

            var verified = 0
            for (name, expected) in skins {
                let actual = try Data(contentsOf: URL(fileURLWithPath: passDir + "/" + name))
                guard actual == expected else {
                    throw WalletCardStoreError.io(L("Содержимое %@ после записи не совпадает", name))
                }
                verified += 1
            }
            let primary = skins["cardBackgroundCombined@3x.png"]
                ?? skins["cardBackgroundCombined@2x.png"]
                ?? skins["cardBackgroundCombined.pdf"]
                ?? skins.first?.value
                ?? Data()
            let hash = Self.digest(primary)
            log(L("Проверка пройдена: %lld/%lld файлов, sha256=%@…", Int64(verified), Int64(skins.count), String(hash.prefix(12))))

            var index = loadAppliedIndex()
            index[card.id] = Date().timeIntervalSince1970
            saveAppliedIndex(index)
            pruneBackups(cardID: card.id, keep: 8)

            applyResult = ApplyResult(written: written, artworkHash: hash, backupID: backupID)
        }

        guard let result = applyResult else {
            throw WalletCardStoreError.io(L("Не удалось записать изображения карты"))
        }
        return result
    }

    // MARK: - Backups

    func backups() -> [WalletCardBackupEntry] {
        let basePath = backupsDirectory.path
        guard let names = try? fm.contentsOfDirectory(atPath: basePath) else { return [] }
        var out: [WalletCardBackupEntry] = []
        for name in names {
            let manifestURL = backupsDirectory
                .appendingPathComponent(name, isDirectory: true)
                .appendingPathComponent("manifest.json")
            guard let data = try? Data(contentsOf: manifestURL),
                  let manifest = try? JSONDecoder().decode(WalletCardManifest.self, from: data) else { continue }
            out.append(WalletCardBackupEntry(
                id: manifest.id,
                cardID: manifest.cardID,
                cardName: manifest.cardName,
                createdAt: Date(timeIntervalSince1970: manifest.createdAt),
                fileCount: manifest.entries.filter { $0.existed }.count,
                direction: manifest.direction
            ))
        }
        return out.sorted { $0.createdAt > $1.createdAt }
    }

    @discardableResult
    func restore(backupID: String, log: @escaping (String) -> Void) throws -> Int {
        let root = try acquire()
        let dir = backupsDirectory.appendingPathComponent(backupID, isDirectory: true)
        let manifestURL = dir.appendingPathComponent("manifest.json")
        guard let data = try? Data(contentsOf: manifestURL),
              let manifest = try? JSONDecoder().decode(WalletCardManifest.self, from: data) else {
            throw WalletCardStoreError.io(L("Не удалось прочитать манифест резервной копии"))
        }
        guard manifest.id == backupID, !manifest.cardID.contains("/"),
              manifest.entries.contains(where: { $0.kind == "skin" }) else {
            throw WalletCardStoreError.io(L("Недопустимый манифест резервной копии"))
        }

        var restored = 0
        try withAccess(path: root, createDir: false, requireWritable: true) { accessibleRoot in
            let passDir = accessibleRoot + "/" + manifest.cardID + ".pkpass"
            guard fm.fileExists(atPath: passDir) else {
                throw WalletCardStoreError.io(L("Карта не найдена: %@", passDir))
            }

            var operations: [(target: URL, original: Data?)] = []
            for entry in manifest.entries {
                if entry.kind == "skin" {
                    guard !entry.target.contains("/"), Self.artKind(for: entry.target) != nil else {
                        throw WalletCardStoreError.io(L("Недопустимый манифест резервной копии"))
                    }
                    let target = URL(fileURLWithPath: passDir).appendingPathComponent(entry.target)
                    if fm.fileExists(atPath: target.path) {
                        guard try target.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile == true else {
                            throw WalletCardStoreError.io(L("Цель восстановления не является обычным файлом"))
                        }
                    }

                    if entry.existed {
                        guard let storage = entry.storage, !storage.contains("/") else {
                            throw WalletCardStoreError.io(L("В манифесте отсутствует имя файла резервной копии"))
                        }
                        let source = dir
                            .appendingPathComponent("files", isDirectory: true)
                            .appendingPathComponent(storage)
                        guard let original = try? Data(contentsOf: source), !original.isEmpty else {
                            throw WalletCardStoreError.io(L("Файл резервной копии %@ отсутствует или пуст", entry.target))
                        }
                        operations.append((target, original))
                    } else {
                        operations.append((target, nil))
                    }
                } else if entry.kind == "cache" {
                    let parts = entry.target.components(separatedBy: "|")
                    guard parts.count == 2, [".cache", ".pkcache"].contains(parts[0]),
                          ["FrontFace", "Preview", "PlaceHolder"].contains(parts[1]) else {
                        throw WalletCardStoreError.io(L("Недопустимый манифест резервной копии"))
                    }
                } else {
                    throw WalletCardStoreError.io(L("Недопустимый манифест резервной копии"))
                }
            }

            for (target, original) in operations {
                if let original {
                    try PasscodeThemeManager.replaceExistingFile(data: original, at: target.path)
                    guard let written = try? Data(contentsOf: target), written == original else {
                        throw WalletCardStoreError.io(L("Не удалось проверить восстановление: %@", target.lastPathComponent))
                    }
                    restored += 1
                } else if fm.fileExists(atPath: target.path) {
                    try fm.removeItem(at: target)
                }
            }

            // Возврат старых файлов кэша не заставляет Wallet перерисовать карту.
            // Сбрасываем кэш так же, как при применении: при открытии Wallet
            // пересоберёт изображение уже из восстановленных оригиналов.
            let corrupted = Data("corrupted".utf8)
            for ext in [".cache", ".pkcache"] {
                let cacheDir = accessibleRoot + "/" + manifest.cardID + ext
                var isDir: ObjCBool = false
                guard fm.fileExists(atPath: cacheDir, isDirectory: &isDir), isDir.boolValue else { continue }
                for leaf in ["FrontFace", "Preview", "PlaceHolder"] {
                    let target = cacheDir + "/" + leaf
                    guard fm.fileExists(atPath: target) else { continue }
                    do {
                        try PasscodeThemeManager.replaceExistingFile(data: corrupted, at: target)
                    } catch {
                        throw WalletCardStoreError.io(L("Не удалось сбросить кэш %@: %@", leaf, error.localizedDescription))
                    }
                }
            }
        }

        log(L("Восстановлено файлов: %lld", Int64(restored)))
        var index = loadAppliedIndex()
        index.removeValue(forKey: manifest.cardID)
        saveAppliedIndex(index)
        return restored
    }

    func deleteBackup(backupID: String) {
        try? fm.removeItem(at: backupsDirectory.appendingPathComponent(backupID, isDirectory: true))
    }

    // MARK: - Helpers

    private func readPassJSON(_ dir: String) -> (organization: String, title: String, network: String, passType: String) {
        guard let data = fm.contents(atPath: dir + "/pass.json"),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return ("", "", "", "")
        }
        let org = obj["organizationName"] as? String ?? ""
        let logo = obj["logoText"] as? String ?? ""
        let desc = obj["description"] as? String ?? ""
        let passType = obj["passTypeIdentifier"] as? String ?? ""
        var network = ""
        if let payment = obj["paymentInformation"] as? [String: Any] {
            network = payment["network"] as? String ?? ""
        }
        if network.isEmpty, let nfc = obj["nfc"] as? [String: Any] {
            network = nfc["message"] as? String ?? ""
        }
        var title = logo
        if title.isEmpty { title = desc }
        if title.isEmpty { title = org }
        return (org, title, network, passType)
    }

    private struct SkinFile {
        let name: String
        let data: Data
    }

    private enum ArtKind {
        case png(CGSize)
        case pdf
    }

    private static func artKind(for name: String) -> ArtKind? {
        let lower = name.lowercased()
        guard lower.hasSuffix(".png") || lower.hasSuffix(".pdf") else { return nil }
        let stems = ["cardbackgroundcombined", "background", "diffuse", "strip"]
        guard stems.contains(where: { lower.hasPrefix($0) }) else { return nil }
        if lower.hasSuffix(".pdf") { return .pdf }
        if lower.contains("@3x") { return .png(CGSize(width: 1536, height: 969)) }
        if lower.contains("@2x") { return .png(CGSize(width: 1024, height: 646)) }
        return .png(CGSize(width: 512, height: 323))
    }

    private static func artPlan(in dir: String, image: UIImage, fileManager fm: FileManager) -> [SkinFile] {
        let names = (try? fm.contentsOfDirectory(atPath: dir)) ?? []
        var out: [SkinFile] = []
        for name in names.sorted() {
            guard let kind = artKind(for: name) else { continue }
            switch kind {
            case .png(let size):
                if let data = WalletCardRenderer.png(from: image, size: size) {
                    out.append(SkinFile(name: name, data: data))
                }
            case .pdf:
                out.append(SkinFile(name: name, data: WalletCardRenderer.pdf(from: image)))
            }
        }
        return out
    }

    private static let artNames = [
        "cardBackgroundCombined@3x.png",
        "cardBackgroundCombined@2x.png",
        "cardBackgroundCombined.png",
        "cardBackgroundCombined.pdf",
        "strip@3x.png",
        "strip@2x.png",
        "strip.png",
        "strip.pdf",
        "background@3x.png",
        "background@2x.png",
        "background.png",
        "background.pdf",
        "diffuse@3x.png",
        "diffuse@2x.png",
        "diffuse.png",
    ]

    private func readFirstArt(_ dir: String) -> Data? {
        for name in Self.artNames {
            if let data = fm.contents(atPath: dir + "/" + name), !data.isEmpty {
                return data
            }
        }
        return nil
    }

    private func loadAppliedIndex() -> [String: TimeInterval] {
        guard let data = try? Data(contentsOf: indexURL),
              let map = try? JSONDecoder().decode([String: TimeInterval].self, from: data) else { return [:] }
        return map
    }

    private func saveAppliedIndex(_ map: [String: TimeInterval]) {
        try? fm.createDirectory(at: baseDirectory, withIntermediateDirectories: true)
        if let data = try? JSONEncoder().encode(map) {
            try? data.write(to: indexURL, options: .atomic)
        }
    }

    private func pruneBackups(cardID: String, keep: Int) {
        let all = backups().filter { $0.cardID == cardID }
        for entry in all.dropFirst(keep) {
            deleteBackup(backupID: entry.id)
        }
    }

    private static func digest(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    private static func stamp() -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyyMMdd-HHmmss"
        return formatter.string(from: Date())
    }
}
