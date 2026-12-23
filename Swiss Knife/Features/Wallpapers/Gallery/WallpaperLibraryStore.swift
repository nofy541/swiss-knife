import Foundation
#if canImport(CryptoKit)
import CryptoKit
#else
import Crypto
#endif

nonisolated struct WallpaperLibraryFiles: Identifiable, Sendable {
    let id: String
    let downloads: [WallpaperDownload]

    static func group(in store: WallpaperDownloadStore) throws -> [Self] {
        let files = try store.list()
        var groups: [String: [WallpaperDownload]] = [:]
        var order: [String] = []
        for file in files {
            try Task.checkCancellation()
            let id: String
            do {
                id = try fingerprint(of: store.file(for: file))
            } catch let error as CocoaError
                where error.code == .fileNoSuchFile || error.code == .fileReadNoSuchFile {
                continue
            }
            if groups[id] == nil { order.append(id) }
            groups[id, default: []].append(file)
        }
        return order.compactMap { id in
            groups[id].map { Self(id: id, downloads: $0) }
        }
    }

    static func fingerprint(of url: URL) throws -> String {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        var hash = SHA256()
        while let chunk = try handle.read(upToCount: 256 * 1024), !chunk.isEmpty {
            try Task.checkCancellation()
            hash.update(data: chunk)
        }
        return hash.finalize().map { String(format: "%02x", $0) }.joined()
    }
}

nonisolated struct WallpaperInstallationRecord: Codable, Identifiable, Sendable {
    let id: String
    let name: String
    let confirmedAt: Date
    let thumbnail: Data
    var archivedAt: Date?
}

nonisolated struct WallpaperInstallationJournal {
    struct Listing: Sendable {
        var records: [WallpaperInstallationRecord] = []
        var unreadableCount = 0
    }

    let directory: URL
    private let files = FileManager.default

    func list() throws -> Listing {
        var listing = Listing()
        do {
            let records = try files.contentsOfDirectory(at: checkedDirectory(), includingPropertiesForKeys: nil)
            for url in records {
                try Task.checkCancellation()
                guard url.pathExtension == "json",
                      Self.validID(url.deletingPathExtension().lastPathComponent) else { continue }
                do {
                    listing.records.append(try read(url))
                } catch {
                    listing.unreadableCount += 1
                }
            }
        } catch let error as CocoaError where Self.isMissing(error) {}
        return listing
    }

    func save(_ record: WallpaperInstallationRecord) throws {
        let url = try file(for: record.id)
        do {
            _ = try read(url)
        } catch let error as CocoaError where Self.isMissing(error) {}
        let data = try JSONEncoder().encode(record)
        guard data.count <= 3_000_000 else { throw CocoaError(.fileWriteUnknown) }
        try files.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: url, options: .atomic)
    }

    func remove(id: String) throws {
        do {
            try files.removeItem(at: file(for: id))
        } catch let error as CocoaError where Self.isMissing(error) {}
    }

    private func read(_ url: URL) throws -> WallpaperInstallationRecord {
        let values = try files.attributesOfItem(atPath: url.path)
        guard values[.type] as? FileAttributeType == .typeRegular,
              let count = (values[.size] as? NSNumber)?.intValue, count <= 3_000_000 else {
            throw CocoaError(.fileReadCorruptFile)
        }
        let record = try JSONDecoder().decode(WallpaperInstallationRecord.self, from: Data(contentsOf: url))
        guard record.id == url.deletingPathExtension().lastPathComponent else {
            throw CocoaError(.fileReadCorruptFile)
        }
        return record
    }

    private func checkedDirectory() throws -> URL {
        let url = directory.deletingLastPathComponent().resolvingSymlinksInPath()
            .appendingPathComponent(directory.lastPathComponent, isDirectory: true)
        try checkType(.typeDirectory, at: url)
        return url
    }

    private func file(for id: String) throws -> URL {
        guard Self.validID(id) else { throw CocoaError(.fileReadInvalidFileName) }
        let url = try checkedDirectory().appendingPathComponent(id).appendingPathExtension("json")
        try checkType(.typeRegular, at: url)
        return url
    }

    private func checkType(_ expected: FileAttributeType, at url: URL) throws {
        do {
            let values = try files.attributesOfItem(atPath: url.path)
            guard values[.type] as? FileAttributeType == expected else {
                throw CocoaError(.fileReadInvalidFileName)
            }
        } catch let error as CocoaError where Self.isMissing(error) {}
    }

    private static func validID(_ id: String) -> Bool {
        id.utf8.count == 64 && id.utf8.allSatisfy { (48...57).contains($0) || (97...102).contains($0) }
    }

    private static func isMissing(_ error: CocoaError) -> Bool {
        error.code == .fileNoSuchFile || error.code == .fileReadNoSuchFile
    }
}
