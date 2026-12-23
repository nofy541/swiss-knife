import Foundation
import ZIPFoundation

nonisolated struct WalletPhotoProject: Codable, Sendable {
    static let artworkNames = ["artwork.png", "artwork@2x.png", "artwork@3x.png"]
    static let pointWidth = 358
    static let pointHeight = 448
    static let passSizeLimit = 32 * 1024 * 1024

    let serialNumber: UUID
    var artwork: [String: Data]?
    var issuerPassType: String?

    init(serialNumber: UUID = UUID(), artwork: [String: Data]? = nil, issuerPassType: String? = nil) {
        self.serialNumber = serialNumber
        self.artwork = artwork
        self.issuerPassType = issuerPassType
    }

    var serial: String { serialNumber.uuidString.lowercased() }
    var hasPosterArtwork: Bool { Set(artwork?.keys.map { $0 } ?? []) == Set(Self.artworkNames) }
    var preview: Data? { artwork?["artwork@2x.png"] ?? artwork?["background@2x.png"] }

    func export() throws -> Data {
        guard let artwork, hasPosterArtwork else {
            throw CocoaError(.fileWriteUnknown)
        }
        let project = ExportMetadata(formatVersion: 1, serialNumber: serial, passTypeIdentifier: issuerPassType)
        var files = artwork
        files["project.json"] = try JSONEncoder().encode(project)
        return try Self.archive(files)
    }

    static func archive(_ files: [String: Data]) throws -> Data {
        let archive = try Archive(accessMode: .create)
        for (name, data) in files.sorted(by: { $0.key < $1.key }) {
            try archive.addEntry(with: name, type: .file, uncompressedSize: Int64(data.count), compressionMethod: .deflate) {
                position, size in
                data.subdata(in: Int(position)..<Int(position) + size)
            }
        }
        guard let data = archive.data else { throw CocoaError(.fileWriteUnknown) }
        return data
    }

    // Checks that the selected file is the signed edition of this specific artwork.
    // PassKit remains responsible for validating the issuer and pass signature.
    func passType(in data: Data) throws -> String {
        guard data.count <= Self.passSizeLimit, let artwork else { throw ValidationError.invalid }
        let archive = try Archive(data: data, accessMode: .read)
        let allowed = Set(Self.artworkNames + ["pass.json", "manifest.json", "signature",
                                                  "icon.png", "icon@2x.png", "icon@3x.png"])
        var entries: [String: Entry] = [:]
        for entry in archive {
            guard entry.type == .file, allowed.contains(entry.path), entries[entry.path] == nil else {
                throw ValidationError.invalid
            }
            entries[entry.path] = entry
        }
        guard Set(entries.keys) == allowed else { throw ValidationError.invalid }

        func read(_ name: String, limit: Int) throws -> Data {
            guard let entry = entries[name], entry.uncompressedSize <= limit else { throw ValidationError.invalid }
            var result = Data()
            let checksum = try archive.extract(entry) { chunk in
                guard chunk.count <= limit - result.count else { throw ValidationError.invalid }
                result.append(chunk)
            }
            guard checksum == entry.checksum, !result.isEmpty else { throw ValidationError.invalid }
            return result
        }

        let metadata = try read("pass.json", limit: 64 * 1024)
        guard let pass = try JSONSerialization.jsonObject(with: metadata) as? [String: Any],
              pass["formatVersion"] as? Int == 1,
              pass["serialNumber"] as? String == serial,
              let type = pass["passTypeIdentifier"] as? String, type.hasPrefix("pass."),
              let poster = pass["posterGeneric"] as? [String: Any], !poster.isEmpty,
              ["nfc", "payment", "webServiceURL", "authenticationToken", "associatedStoreIdentifiers",
               "appLaunchURL", "storeCard", "coupon", "eventTicket", "boardingPass", "barcodes", "barcode"]
                .allSatisfy({ pass[$0] == nil }) else { throw ValidationError.invalid }
        guard issuerPassType == nil || issuerPassType == type else { throw ValidationError.issuer }
        for name in Self.artworkNames {
            guard let expected = artwork[name], entries[name]?.uncompressedSize == UInt64(expected.count),
                  try read(name, limit: expected.count) == expected else {
                throw ValidationError.artwork
            }
        }
        _ = try read("signature", limit: 64 * 1024)
        return type
    }

    private struct ExportMetadata: Encodable {
        let formatVersion: Int
        let serialNumber: String
        let passTypeIdentifier: String?
    }

    enum ValidationError: Error {
        case invalid
        case issuer
        case artwork
    }
}

nonisolated struct WalletPhotoStore {
    let url: URL

    func load() throws -> WalletPhotoProject {
        do {
            return try JSONDecoder().decode(WalletPhotoProject.self, from: Data(contentsOf: url))
        } catch let error as CocoaError where error.code == .fileReadNoSuchFile || error.code == .fileNoSuchFile {
            return WalletPhotoProject()
        }
    }

    func save(_ project: WalletPhotoProject) throws {
        let data = try JSONEncoder().encode(project)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: url, options: .atomic)
    }
}
