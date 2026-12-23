import Foundation
import ZIPFoundation

@main
struct WallpaperLibraryChecks {
    static func main() throws {
        let files = FileManager.default
        let root = files.temporaryDirectory.appendingPathComponent("WallpaperLibrary-\(UUID().uuidString)")
        try files.createDirectory(at: root, withIntermediateDirectories: false)
        defer { try? files.removeItem(at: root) }
        let archive = root.appendingPathComponent("fixture.tendies")
        let lock = Data("synthetic lock image".utf8)
        let home = Data("synthetic home image".utf8)
        let plist = try PropertyListSerialization.data(fromPropertyList: [
            "assets": ["lockAndHome": ["default": ["type": "ParameterizedCA", "assetFileName": "custom.ca"]]]
        ], format: .xml, options: 0)
        let bundle = "descriptors/uuid/versions/1/contents/sample.wallpaper/"
        let caml = """
        <caml><CGImage src="../outside.png"/><CGImage src="nested/lock-old.jpg"/>
        <contents type="CGImage" src="textures/screen.jpeg"/></caml>
        """
        let entries = [
            bundle + "Wallpaper.plist": plist,
            bundle + "custom.ca/main.caml": Data(caml.utf8),
            bundle + "custom.ca/nested/lock-old.jpg": lock,
            bundle + "custom.ca/textures/screen.jpeg": home,
            bundle + "outside.png": Data("wrong image".utf8),
        ]
        try write(entries, to: archive)
        let preview = try WallpaperPreviewArchive.read(from: archive, acceptsImage: { $0 == lock || $0 == home })!
        precondition(preview.lock == lock && preview.home == home && preview.canConfirm)
        let multi = root.appendingPathComponent("multi.tendies")
        try write(entries.merging(["another/Wallpaper.plist": plist]) { first, _ in first }, to: multi)
        let multiPreview = try WallpaperPreviewArchive.read(from: multi, acceptsImage: { $0 == lock || $0 == home })
        precondition(multiPreview?.pairs == 2 && multiPreview?.canConfirm == false)
        let broken = root.appendingPathComponent("broken.tendies")
        try Data("not a ZIP".utf8).write(to: broken)
        try rejects { _ = try WallpaperPreviewArchive.read(from: broken, acceptsImage: { _ in true }) }
        let duplicate = root.appendingPathComponent("duplicate.tendies")
        try write(entries.merging([bundle + "custom.ca/nested//lock-old.jpg": lock]) { first, _ in first }, to: duplicate)
        try rejects { _ = try WallpaperPreviewArchive.read(from: duplicate, acceptsImage: { _ in true }) }
        precondition(WallpaperArchivePaths.imagePaths(in: Data("<caml".utf8)).isEmpty)

        let store = WallpaperDownloadStore(documents: root)
        let first = try store.save(archive, name: "Original")
        let repeated = try store.save(archive, name: "Original")
        let second = try store.save(archive, name: "Second copy")
        let third = try store.save(multi, name: "Original")
        precondition(first == repeated && first != second && first != third)
        let groups = try WallpaperLibraryFiles.group(in: store)
        precondition(groups.count == 2)
        let selected = groups.first { $0.downloads.count == 2 }!
        let firstDownload = selected.downloads.first { $0.url.lastPathComponent == first.lastPathComponent }!
        try store.remove(firstDownload)
        try store.remove(firstDownload)
        precondition(files.fileExists(atPath: second.path) && files.fileExists(atPath: third.path))

        let journal = WallpaperInstallationJournal(directory: root.appendingPathComponent("journal"))
        var record = WallpaperInstallationRecord(id: selected.id, name: "Original", confirmedAt: Date(),
                                                 thumbnail: lock, archivedAt: nil)
        try journal.save(record)
        record.archivedAt = Date()
        try journal.save(record)
        let invalidID = String(repeating: "f", count: 64)
        let damage = journal.directory.appendingPathComponent(invalidID + ".json")
        let damagedData = Data("{invalid".utf8)
        try damagedData.write(to: damage)
        let listing = try journal.list()
        precondition(listing.unreadableCount == 1 && listing.records.count == 1)
        precondition(listing.records.first?.archivedAt != nil)
        let brokenRecord = WallpaperInstallationRecord(id: invalidID, name: "Unreadable", confirmedAt: Date(),
                                                        thumbnail: lock, archivedAt: nil)
        try rejects { try journal.save(brokenRecord) }
        let unchanged = try Data(contentsOf: damage)
        precondition(unchanged == damagedData)
        let catalog = try store.list()
        precondition(catalog.count == 2)
        try store.remove(catalog.first { $0.url.lastPathComponent == second.lastPathComponent }!)
        var fromHistory = try journal.list().records[0]
        precondition(fromHistory.thumbnail == lock && fromHistory.archivedAt != nil)
        fromHistory.archivedAt = nil
        try journal.save(fromHistory)
        let confirmedAgain = try journal.list()
        precondition(confirmedAgain.records.count == 1 && confirmedAgain.records.first?.archivedAt == nil)
        try journal.remove(id: selected.id)
        try journal.remove(id: selected.id)
        try rejects { try journal.remove(id: "../outside") }
        let remaining = try journal.list()
        precondition(remaining.records.isEmpty && remaining.unreadableCount == 1)
        precondition(files.fileExists(atPath: archive.path) && files.fileExists(atPath: third.path))
        print("WallpaperLibraryChecks passed.")
    }

    private static func write(_ entries: [String: Data], to url: URL) throws {
        let archive = try Archive(url: url, accessMode: .create)
        for (path, data) in entries {
            try archive.addEntry(with: path, type: .file, uncompressedSize: Int64(data.count)) { offset, size in
                data.subdata(in: Int(offset)..<Int(offset) + size)
            }
        }
    }

    private static func rejects(_ operation: () throws -> Void) throws {
        do { try operation() } catch { return }
        throw CheckFailure.expectedRejection
    }

    private enum CheckFailure: Error { case expectedRejection }
}
