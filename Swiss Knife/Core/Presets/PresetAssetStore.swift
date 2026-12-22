import Foundation
import UniformTypeIdentifiers

nonisolated enum PresetAssetStore {
    static var profileContentType: UTType {
        UTType(filenameExtension: "swissprofile") ?? .data
    }

    static var applicationSupportDirectory: URL {
        URL(fileURLWithPath: NSHomeDirectory())
            .appendingPathComponent("Library/Application Support/SwissKnife", isDirectory: true)
    }

    static var presetsRootDirectory: URL {
        applicationSupportDirectory.appendingPathComponent("Presets", isDirectory: true)
    }

    static var profilesDirectory: URL {
        presetsRootDirectory.appendingPathComponent("Profiles", isDirectory: true)
    }

    static var assetsDirectory: URL {
        presetsRootDirectory.appendingPathComponent("Assets", isDirectory: true)
    }

    static var documentsDirectory: URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
    }

    static func profileDirectory(for id: UUID) -> URL {
        profilesDirectory.appendingPathComponent(id.uuidString, isDirectory: true)
    }

    static func ensureDirectory(_ url: URL) throws {
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    }

    static func sanitizeFileName(_ name: String) -> String {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "-_.")
        var result = ""
        for scalar in trimmed.unicodeScalars {
            if allowed.contains(scalar) {
                result.append(Character(String(scalar)))
            } else {
                result.append("_")
            }
        }
        while result.contains("..") {
            result = result.replacingOccurrences(of: "..", with: "_")
        }
        result = result.trimmingCharacters(in: CharacterSet(charactersIn: "._"))
        if result.isEmpty {
            result = "Profile"
        }
        if result.count > 100 {
            result = String(result.prefix(100))
        }
        return result
    }

    static func safeRelativePath(_ raw: String) -> String? {
        let path = raw.replacingOccurrences(of: "\\", with: "/")
        let components = path.split(separator: "/", omittingEmptySubsequences: true).map(String.init)
        guard !path.hasPrefix("/"), !path.contains(":"), !path.contains("\0"), !components.isEmpty,
              !components.contains(where: { $0 == ".." || $0 == "." }) else { return nil }
        return components.joined(separator: "/")
    }

    static func assetURL(profileID: UUID, relativePath: String) -> URL? {
        guard let safe = safeRelativePath(relativePath) else { return nil }
        return profileDirectory(for: profileID).appendingPathComponent(safe)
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

    static func saveProfile(_ profile: SwissProfile) throws {
        let dir = profileDirectory(for: profile.id)
        try ensureDirectory(dir)
        let data = try makeEncoder().encode(profile)
        try data.write(to: dir.appendingPathComponent("profile.json"), options: [.atomic])
    }

    static func loadProfile(id: UUID) -> SwissProfile? {
        let url = profileDirectory(for: id).appendingPathComponent("profile.json")
        guard let data = try? Data(contentsOf: url),
              let profile = try? makeDecoder().decode(SwissProfile.self, from: data) else { return nil }
        return profile
    }

    static func listProfiles() -> [SwissProfile] {
        let fm = FileManager.default
        let dirs = (try? fm.contentsOfDirectory(at: profilesDirectory, includingPropertiesForKeys: nil)) ?? []
        var profiles: [SwissProfile] = []
        for dir in dirs where dir.hasDirectoryPath {
            let url = dir.appendingPathComponent("profile.json")
            guard let data = try? Data(contentsOf: url),
                  let profile = try? makeDecoder().decode(SwissProfile.self, from: data) else { continue }
            profiles.append(profile)
        }
        return profiles.sorted { $0.updatedAt > $1.updatedAt }
    }

    static func removeProfileDirectory(id: UUID) {
        try? FileManager.default.removeItem(at: profileDirectory(for: id))
    }

    static func copyItemReplacing(from source: URL, to destination: URL) throws {
        let fm = FileManager.default
        try ensureDirectory(destination.deletingLastPathComponent())
        if fm.fileExists(atPath: destination.path) {
            try fm.removeItem(at: destination)
        }
        try fm.copyItem(at: source, to: destination)
    }

    static func copyDirectoryContents(from source: URL, to destination: URL) throws {
        let fm = FileManager.default
        try ensureDirectory(destination)
        guard let enumerator = fm.enumerator(at: source, includingPropertiesForKeys: [.isRegularFileKey], options: [.skipsHiddenFiles]) else { return }
        for case let item as URL in enumerator {
            let values = try? item.resourceValues(forKeys: [.isRegularFileKey])
            guard values?.isRegularFile == true else { continue }
            let relative = String(item.path.dropFirst(source.path.count)).trimmingCharacters(in: CharacterSet(charactersIn: "/"))
            guard let safe = safeRelativePath(relative) else { continue }
            try copyItemReplacing(from: item, to: destination.appendingPathComponent(safe))
        }
    }

    static func saveCurrentFont(data: Data, fileExtension: String) {
        let fm = FileManager.default
        let ext = sanitizeFileName((fileExtension.isEmpty ? "ttf" : fileExtension).lowercased())
        do {
            try ensureDirectory(assetsDirectory)
            if let old = currentFontURL() {
                try? fm.removeItem(at: old)
            }
            let destination = assetsDirectory.appendingPathComponent("current-font.\(ext)")
            try data.write(to: destination, options: [.atomic])
        } catch {
            globallogger.log(L("[Пресеты] Не удалось сохранить текущий шрифт: %@", Logger.russianDescription(of: error)))
        }
    }

    static func currentFontURL() -> URL? {
        let fm = FileManager.default
        let files = (try? fm.contentsOfDirectory(at: assetsDirectory, includingPropertiesForKeys: [.contentModificationDateKey], options: [.skipsHiddenFiles])) ?? []
        return files
            .filter { $0.lastPathComponent.hasPrefix("current-font.") }
            .sorted { lhs, rhs in
                let l = (try? lhs.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
                let r = (try? rhs.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
                return l > r
            }
            .first
    }

    static func latestDocumentFile(withExtension ext: String) -> URL? {
        let fm = FileManager.default
        let root = documentsDirectory
        guard let enumerator = fm.enumerator(at: root, includingPropertiesForKeys: [.isRegularFileKey, .contentModificationDateKey], options: [.skipsHiddenFiles]) else { return nil }
        var best: (url: URL, date: Date)?
        let targetExt = ext.lowercased()
        for case let item as URL in enumerator {
            guard item.pathExtension.lowercased() == targetExt else { continue }
            guard (try? item.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true else { continue }
            let date = (try? item.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
            if best == nil || date > best!.date {
                best = (item, date)
            }
        }
        return best?.url
    }

    static func encodeShareCode(_ code: PresetShareCode) -> String? {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        guard let data = try? encoder.encode(code) else { return nil }
        return base64URLEncode(data)
    }

    static func decodeShareCode(_ string: String) -> PresetShareCode? {
        guard let data = base64URLDecode(string) else { return nil }
        return try? JSONDecoder().decode(PresetShareCode.self, from: data)
    }

    static func base64URLEncode(_ data: Data) -> String {
        data.base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }

    static func base64URLDecode(_ string: String) -> Data? {
        var value = string
            .replacingOccurrences(of: "-", with: "+")
            .replacingOccurrences(of: "_", with: "/")
        let remainder = value.count % 4
        if remainder > 0 {
            value += String(repeating: "=", count: 4 - remainder)
        }
        return Data(base64Encoded: value)
    }
}
