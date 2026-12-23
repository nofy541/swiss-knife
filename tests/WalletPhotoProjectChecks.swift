import Foundation
import ZIPFoundation

@main
struct WalletPhotoProjectChecks {
    static func main() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("PhotoProject-\(UUID())")
        defer { try? FileManager.default.removeItem(at: root) }
        let store = WalletPhotoStore(url: root.appendingPathComponent("photo.json"))
        var project = try store.load()
        let serial = project.serial
        let old = Data("legacy".utf8)
        project.artwork = ["background@2x.png": old]
        try store.save(project)
        project = try store.load()
        precondition(project.preview == old && project.serial == serial && !project.hasPosterArtwork)
        try rejects { _ = try project.export() }
        project.artwork = Dictionary(uniqueKeysWithValues: WalletPhotoProject.artworkNames.map { ($0, Data($0.utf8)) })
        try store.save(project)
        var edited = try store.load()
        precondition(edited.serial == serial && edited.hasPosterArtwork)
        let export = try project.export()
        let archive = try Archive(data: export, accessMode: .read)
        precondition(Set(archive.map(\.path)) == Set(WalletPhotoProject.artworkNames + ["project.json"]))
        try rejects { _ = try project.passType(in: export) }
        try rejects { _ = try project.passType(in: Data()) }
        edited.artwork = nil
        try store.save(edited)
        let deleted = try store.load()
        precondition(deleted.serial == serial && deleted.preview == nil)
        print("WalletPhotoProjectChecks passed.")
    }

    private static func rejects(_ operation: () throws -> Void) throws {
        do { try operation() } catch { return }
        throw CheckFailure.expectedRejection
    }

    private enum CheckFailure: Error { case expectedRejection }
}
