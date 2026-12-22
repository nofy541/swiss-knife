import Foundation

@main
struct WallpaperDownloadStoreChecks {
    static func main() throws {
        let files = FileManager.default
        let fixtures = files.temporaryDirectory.appendingPathComponent("SwissKnife-Checks-\(UUID().uuidString)", isDirectory: true)
        try files.createDirectory(at: fixtures, withIntermediateDirectories: false)
        defer { try? files.removeItem(at: fixtures) }
        let root = fixtures.appendingPathComponent("Documents", isDirectory: true)
        try files.createDirectory(at: root, withIntermediateDirectories: false)
        let rootAlias = fixtures.appendingPathComponent("DocumentsAlias")
        try files.createSymbolicLink(at: rootAlias, withDestinationURL: root)

        let store = WallpaperDownloadStore(documents: root)
        let directory = root.appendingPathComponent("WallpaperCatalog", isDirectory: true)
        let source = root.appendingPathComponent("fixture")
        let missing = directory.appendingPathComponent("\(UUID().uuidString)-missing.tendies")
        let absent = WallpaperDownload(url: missing, date: nil)
        let original = Data([1, 2, 3])
        let second = Data([4, 5, 6])
        try original.write(to: source)
        try check(store.list().isEmpty, "A fresh store should be empty")
        try check(!files.fileExists(atPath: directory.path), "Listing must not create storage")
        try store.remove(absent)
        try check(!files.fileExists(atPath: directory.path), "Deleting a missing download must not create storage")

        let firstURL = try store.save(source, name: "Same name")
        try second.write(to: source)
        let secondURL = try store.save(source, name: "Same name")
        let downloads = try store.list()
        try check(downloads.count == 2, "Same names must create separate packages")
        try check(downloads.allSatisfy { $0.name == "Same name" }, "The label must omit the UUID")
        try check(downloads[0].id != downloads[1].id, "Packages must have distinct identities")

        let userFile = directory.appendingPathComponent("user.tendies")
        let partial = directory.appendingPathComponent(".interrupted.partial")
        let outside = root.appendingPathComponent("\(UUID().uuidString)-outside.tendies")
        let symlink = directory.appendingPathComponent("\(UUID().uuidString)-linked.tendies")
        let danglingLink = directory.appendingPathComponent("\(UUID().uuidString)-dangling.tendies")
        let packageDirectory = directory.appendingPathComponent("\(UUID().uuidString)-directory.tendies", isDirectory: true)
        let directoryMarker = packageDirectory.appendingPathComponent("marker")
        let traversal = directory.appendingPathComponent("..", isDirectory: true).appendingPathComponent(outside.lastPathComponent)
        for url in [userFile, partial, outside] { try original.write(to: url) }
        try files.createSymbolicLink(at: symlink, withDestinationURL: outside)
        try files.createSymbolicLink(at: danglingLink, withDestinationURL: missing)
        try files.createDirectory(at: packageDirectory, withIntermediateDirectories: false)
        try original.write(to: directoryMarker)
        try check(store.list().count == 2, "Only regular downloads must appear in the list")
        for url in [outside, traversal, userFile, partial, symlink, danglingLink, packageDirectory,
                    directory.appendingPathComponent("invalid-missing.tendies"),
                    root.appendingPathComponent(missing.lastPathComponent)] {
            try expectFailure("Deletion of \(url.path)", codes: [.fileReadInvalidFileName]) {
                try store.remove(WallpaperDownload(url: url, date: nil))
            }
        }
        try store.remove(absent)
        try expectFailure("Access to a missing regular download", codes: [.fileNoSuchFile, .fileReadNoSuchFile]) {
            _ = try store.file(for: absent)
        }
        try expectFailure("Saving a missing source") {
            try store.save(root.appendingPathComponent("missing"), name: "Interrupted")
        }
        try check(store.list().count == 2, "A failed save must not publish a package")
        let contents = try files.contentsOfDirectory(atPath: directory.path)
        try check(contents.filter { $0.hasSuffix(".partial") } == [".interrupted.partial"], "Failed save must clean up its own staging file")

        guard let target = downloads.first(where: { $0.url.lastPathComponent == firstURL.lastPathComponent }) else {
            throw CheckFailure(message: "First package not found")
        }
        var documentPaths = [rootAlias, root, root.resolvingSymlinksInPath()]
        #if os(macOS)
        let resolvedRoot = root.resolvingSymlinksInPath().path
        if resolvedRoot.hasPrefix("/private/var/") {
            documentPaths.append(URL(fileURLWithPath: String(resolvedRoot.dropFirst("/private".count)), isDirectory: true))
        } else if resolvedRoot.hasPrefix("/var/") {
            documentPaths.append(URL(fileURLWithPath: "/private" + resolvedRoot, isDirectory: true))
        }
        #endif
        let aliasedTargets = documentPaths.map { documents in
            WallpaperDownload(url: documents.appendingPathComponent("WallpaperCatalog", isDirectory: true)
                .appendingPathComponent(target.url.lastPathComponent), date: nil)
        }
        for alias in aliasedTargets {
            try check(Data(contentsOf: store.file(for: alias)) == original, "An alias above the catalog must locate the same package")
        }
        let aliasStore = WallpaperDownloadStore(documents: rootAlias)
        try check(Data(contentsOf: aliasStore.file(for: target)) == original, "An aliased store must locate a canonical download")
        do { try store.remove(target) } catch { throw CheckFailure(message: "First removal failed: \(error)") }
        try check(!files.fileExists(atPath: firstURL.path), "The first removal must delete the selected package")
        do { try store.remove(target) } catch { throw CheckFailure(message: "Repeated removal failed: \(error)") }
        for alias in aliasedTargets {
            try store.remove(alias)
            try expectFailure("Access after deletion through \(alias.url.path)", codes: [.fileNoSuchFile, .fileReadNoSuchFile]) {
                _ = try store.file(for: alias)
            }
        }
        try files.createSymbolicLink(at: firstURL, withDestinationURL: secondURL)
        try expectFailure("Deletion through a stale download whose path is now a symlink", codes: [.fileReadInvalidFileName]) {
            try store.remove(target)
        }
        let remaining = try store.list()
        try check(remaining.map { $0.url.lastPathComponent } == [secondURL.lastPathComponent], "Repeated deletion must leave the other package")
        try check(Data(contentsOf: secondURL) == second, "The other package must retain its bytes")
        for url in [userFile, partial, outside, directoryMarker] {
            try check(Data(contentsOf: url) == original, "Other files must retain their bytes")
        }
        for link in [symlink, danglingLink, firstURL] {
            try check(!files.destinationOfSymbolicLink(atPath: link.path).isEmpty, "Rejected links must remain in place")
        }

        let secondRoot = root.appendingPathComponent("other", isDirectory: true)
        try files.createDirectory(at: secondRoot, withIntermediateDirectories: false)
        try files.createSymbolicLink(at: secondRoot.appendingPathComponent("WallpaperCatalog"), withDestinationURL: directory)
        let redirectedStore = WallpaperDownloadStore(documents: secondRoot)
        try expectFailure("Listing through a redirected storage directory", codes: [.fileReadInvalidFileName]) {
            _ = try redirectedStore.list()
        }
        try expectFailure("Saving through a redirected storage directory", codes: [.fileReadInvalidFileName]) {
            try redirectedStore.save(source, name: "Redirected")
        }
        let redirectedDownload = WallpaperDownload(url: secondRoot.appendingPathComponent("WallpaperCatalog", isDirectory: true)
            .appendingPathComponent(secondURL.lastPathComponent), date: nil)
        try expectFailure("Deletion through a redirected storage directory", codes: [.fileReadInvalidFileName]) {
            try redirectedStore.remove(redirectedDownload)
        }
        try expectFailure("Deletion through another catalog's alias", codes: [.fileReadInvalidFileName]) {
            try store.remove(redirectedDownload)
        }
        try check(Data(contentsOf: secondURL) == second, "Rejected directory redirects must leave the real package intact")
        print("Wallpaper download storage checks passed.")
    }

    private static func check(_ condition: @autoclosure () throws -> Bool, _ message: String) throws {
        if try !condition() { throw CheckFailure(message: message) }
    }

    private static func expectFailure(_ message: String, codes: [CocoaError.Code]? = nil, _ operation: () throws -> Void) throws {
        do {
            try operation()
        } catch {
            if let codes {
                guard let cocoaError = error as? CocoaError, codes.contains(cocoaError.code) else {
                    throw CheckFailure(message: "Unexpected error for \(message): \(error)")
                }
            }
            return
        }
        throw CheckFailure(message: "Expected failure: \(message)")
    }

    private struct CheckFailure: LocalizedError {
        let message: String
        var errorDescription: String? { message }
    }
}
