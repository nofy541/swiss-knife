import Foundation

@main
struct WallpaperDownloadStoreChecks {
    static func main() throws {
        let files = FileManager.default
        let root = files.temporaryDirectory.appendingPathComponent("SwissKnife-Checks-\(UUID().uuidString)", isDirectory: true)
        try files.createDirectory(at: root, withIntermediateDirectories: false)
        defer { try? files.removeItem(at: root) }

        let store = WallpaperDownloadStore(documents: root)
        let directory = root.appendingPathComponent("WallpaperCatalog", isDirectory: true)
        let source = root.appendingPathComponent("fixture")
        let original = Data([1, 2, 3])
        let second = Data([4, 5, 6])
        try original.write(to: source)
        try check(store.list().isEmpty, "A fresh store should be empty")
        try check(!files.fileExists(atPath: directory.path), "Listing must not create storage")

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
        for url in [userFile, partial, outside] { try original.write(to: url) }
        try files.createSymbolicLink(at: symlink, withDestinationURL: outside)
        try check(store.list().count == 2, "User files, incomplete writes and symlinks must stay out of the list")
        try expectFailure("Deletion outside the download directory") {
            try store.remove(WallpaperDownload(url: outside, date: nil))
        }
        try expectFailure("Deletion of a symlink") {
            try store.remove(WallpaperDownload(url: symlink, date: nil))
        }
        try expectFailure("Saving a missing source") {
            try store.save(root.appendingPathComponent("missing"), name: "Interrupted")
        }
        try check(store.list().count == 2, "A failed save must not publish a package")
        let contents = try files.contentsOfDirectory(atPath: directory.path)
        try check(contents.filter { $0.hasSuffix(".partial") } == [".interrupted.partial"], "Failed save must clean up its own staging file")

        guard let target = downloads.first(where: { $0.url.standardizedFileURL.path == firstURL.standardizedFileURL.path }) else {
            throw CheckFailure(message: "First package not found")
        }
        do { try store.remove(target) } catch { throw CheckFailure(message: "First removal failed: \(error)") }
        do { try store.remove(target) } catch { throw CheckFailure(message: "Repeated removal failed: \(error)") }
        let remaining = try store.list()
        try check(remaining.map { $0.url.standardizedFileURL.path } == [secondURL.standardizedFileURL.path], "Repeated deletion must leave the other package")
        try check(Data(contentsOf: secondURL) == second, "The other package must retain its bytes")
        for url in [userFile, partial, outside] {
            try check(Data(contentsOf: url) == original, "Other files must retain their bytes")
        }

        let secondRoot = root.appendingPathComponent("other", isDirectory: true)
        try files.createDirectory(at: secondRoot, withIntermediateDirectories: false)
        try files.createSymbolicLink(at: secondRoot.appendingPathComponent("WallpaperCatalog"), withDestinationURL: directory)
        let redirectedStore = WallpaperDownloadStore(documents: secondRoot)
        try expectFailure("Listing through a redirected storage directory") {
            _ = try redirectedStore.list()
        }
        try expectFailure("Saving through a redirected storage directory") {
            try redirectedStore.save(source, name: "Redirected")
        }
        print("Wallpaper download storage checks passed.")
    }

    private static func check(_ condition: @autoclosure () throws -> Bool, _ message: String) throws {
        if try !condition() { throw CheckFailure(message: message) }
    }

    private static func expectFailure(_ message: String, _ operation: () throws -> Void) throws {
        do {
            try operation()
        } catch {
            return
        }
        throw CheckFailure(message: "Expected failure: \(message)")
    }

    private struct CheckFailure: LocalizedError {
        let message: String
        var errorDescription: String? { message }
    }
}
