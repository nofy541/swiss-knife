import Foundation

nonisolated struct WallpaperDownload: Identifiable, Sendable {
    let url: URL
    let date: Date?

    var id: URL { url }
    var fileLabel: String { String(url.lastPathComponent.prefix(8)) }
    var name: String {
        String(url.deletingPathExtension().lastPathComponent.dropFirst(37))
    }
}

nonisolated struct WallpaperDownloadStore {
    let documents: URL
    private let files = FileManager.default

    func list() throws -> [WallpaperDownload] {
        let directory = try downloadDirectory()
        do {
            let contents = try files.contentsOfDirectory(
                at: directory,
                includingPropertiesForKeys: [.isRegularFileKey, .isSymbolicLinkKey, .creationDateKey],
                options: [.skipsHiddenFiles]
            )
            let downloads: [WallpaperDownload] = try contents.compactMap { url in
                guard Self.isDownloadName(url) else { return nil }
                let values: URLResourceValues
                do {
                    values = try url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .creationDateKey])
                } catch let error as CocoaError where Self.isMissing(error) {
                    return nil
                }
                guard values.isRegularFile == true, values.isSymbolicLink != true else { return nil }
                return WallpaperDownload(url: url, date: values.creationDate)
            }
            return downloads.sorted {
                if $0.date != $1.date { return ($0.date ?? .distantPast) > ($1.date ?? .distantPast) }
                return $0.url.lastPathComponent < $1.url.lastPathComponent
            }
        } catch let error as CocoaError where Self.isMissing(error) {
            return []
        }
    }

    @discardableResult
    func save(_ source: URL, name: String) throws -> URL {
        let directory = try downloadDirectory()
        try files.createDirectory(at: directory, withIntermediateDirectories: true)
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: " -_"))
        let cleaned = String(name.prefix(48).unicodeScalars.map { allowed.contains($0) ? Character($0) : "-" })
            .trimmingCharacters(in: .whitespacesAndNewlines)
        if let existing = try list().first(where: {
            $0.name == (cleaned.isEmpty ? "wallpaper" : cleaned)
                && files.contentsEqual(atPath: $0.url.path, andPath: source.path)
        }) {
            return existing.url
        }
        let filename = "\(UUID().uuidString)-\(cleaned.isEmpty ? "wallpaper" : cleaned).tendies"
        // Stage in the destination directory so an interrupted copy never appears in the list.
        let pending = directory.appendingPathComponent(".\(UUID().uuidString).partial")
        defer { try? files.removeItem(at: pending) }
        try files.copyItem(at: source, to: pending)
        let destination = directory.appendingPathComponent(filename)
        try files.moveItem(at: pending, to: destination)
        return destination
    }

    func remove(_ download: WallpaperDownload) throws {
        do {
            try files.removeItem(at: file(for: download))
        } catch let error as CocoaError where Self.isMissing(error) {
            // Removing the same download again is harmless.
        }
    }

    func file(for download: WallpaperDownload) throws -> URL {
        let directory = try downloadDirectory()
        let url = download.url
        let parent = url.deletingLastPathComponent()
        let name = url.lastPathComponent
        let host = url.host ?? ""
        // Resolve aliases above the catalog (such as /var), never the catalog or file itself.
        guard url.isFileURL, host.isEmpty || host == "localhost",
              !url.pathComponents.contains("."), !url.pathComponents.contains(".."),
              parent.lastPathComponent == directory.lastPathComponent,
              parent.deletingLastPathComponent().resolvingSymlinksInPath().standardizedFileURL.path
                  == directory.deletingLastPathComponent().path,
              !name.contains("/"), !name.contains("\0"), Self.isDownloadName(url) else {
            throw CocoaError(.fileReadInvalidFileName)
        }
        let candidate = directory.appendingPathComponent(name, isDirectory: false)
        // Read fresh attributes so a stale URL reports a missing file and a symlink keeps its own type.
        let attributes = try files.attributesOfItem(atPath: candidate.path)
        guard attributes[.type] as? FileAttributeType == .typeRegular else {
            throw CocoaError(.fileReadInvalidFileName)
        }
        return candidate
    }

    private func downloadDirectory() throws -> URL {
        let directory = documents.resolvingSymlinksInPath().standardizedFileURL
            .appendingPathComponent("WallpaperCatalog", isDirectory: true)
        do {
            let attributes = try files.attributesOfItem(atPath: directory.path)
            guard attributes[.type] as? FileAttributeType == .typeDirectory else {
                throw CocoaError(.fileReadInvalidFileName)
            }
        } catch let error as CocoaError where Self.isMissing(error) {
            // A first download creates the directory.
        }
        return directory
    }

    private static func isDownloadName(_ url: URL) -> Bool {
        let name = url.deletingPathExtension().lastPathComponent
        return url.pathExtension.lowercased() == "tendies"
            && name.count > 37
            && name.dropFirst(36).first == "-"
            && UUID(uuidString: String(name.prefix(36))) != nil
    }

    private static func isMissing(_ error: CocoaError) -> Bool {
        error.code == .fileNoSuchFile || error.code == .fileReadNoSuchFile
    }
}
