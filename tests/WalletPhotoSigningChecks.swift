import Foundation
import SwiftASN1
import X509
import ZIPFoundation

@main
struct WalletPhotoSigningChecks {
    static func main() throws {
        let files = FileManager.default
        let root = files.temporaryDirectory.appendingPathComponent("WalletSigning-\(UUID().uuidString)")
        try files.createDirectory(at: root, withIntermediateDirectories: false)
        defer { try? files.removeItem(at: root) }
        func run(_ arguments: [String], succeeds: Bool = true) throws {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/usr/bin/env")
            process.arguments = ["openssl"] + arguments
            process.currentDirectoryURL = root
            process.standardOutput = FileHandle.nullDevice
            let diagnostics = Pipe()
            process.standardError = diagnostics
            try process.run()
            let output = diagnostics.fileHandleForReading.readDataToEndOfFile()
            process.waitUntilExit()
            guard (process.terminationStatus == 0) == succeeds else {
                throw CheckFailure.openssl(arguments[0], String(decoding: output, as: UTF8.self))
            }
        }
        try run(["req", "-x509", "-newkey", "rsa:2048", "-nodes", "-days", "1",
                 "-subj", "/CN=Fixture Root", "-keyout", "root.key", "-out", "root.pem"])
        try run(["req", "-newkey", "rsa:2048", "-nodes", "-subj", "/CN=Fixture Intermediate",
                 "-keyout", "intermediate.key", "-out", "intermediate.csr"])
        try Data("basicConstraints=critical,CA:TRUE\nkeyUsage=critical,keyCertSign,cRLSign\n".utf8)
            .write(to: root.appendingPathComponent("ca.ext"))
        try run(["x509", "-req", "-in", "intermediate.csr", "-CA", "root.pem", "-CAkey", "root.key",
                 "-set_serial", "0x81", "-days", "1", "-extfile", "ca.ext", "-out", "intermediate.pem"])
        try run(["req", "-newkey", "rsa:2048", "-nodes", "-subj", "/CN=Fixture Pass",
                 "-keyout", "leaf.key", "-out", "leaf.csr"])
        try run(["x509", "-req", "-in", "leaf.csr", "-CA", "intermediate.pem", "-CAkey", "intermediate.key",
                 "-set_serial", "0xFF", "-days", "1", "-out", "leaf.pem"])
        func certificate(_ name: String) throws -> Certificate {
            try Certificate(pemEncoded: String(contentsOf: root.appendingPathComponent(name), encoding: .utf8))
        }
        let leaf = try certificate("leaf.pem")
        let intermediate = try certificate("intermediate.pem")
        let project = WalletPhotoProject(artwork: Dictionary(uniqueKeysWithValues:
            WalletPhotoProject.artworkNames.map { ($0, Data($0.utf8)) }))
        let details = WalletPhotoIssuerDetails(name: "Fixture", title: "Test", purpose: "Synthetic only",
                                               address: "Fixture Address", phone: "+1 202 555 0100", email: "fixture@example.invalid")
        let icons = Dictionary(uniqueKeysWithValues: WalletPhotoSignedPass.icons.map { ($0, Data($0.utf8)) })
        let type = "pass.invalid.fixture.photo"
        let bundle = try WalletPhotoSignedPass.build(project: project, details: details, passType: type,
                                                     team: "TEST000000", icons: icons, certificate: leaf,
                                                     intermediate: intermediate) { attributes in
            try attributes.write(to: root.appendingPathComponent("attributes"))
            try run(["dgst", "-sha256", "-sign", "leaf.key", "-out", "raw.sig", "attributes"])
            return try Data(contentsOf: root.appendingPathComponent("raw.sig"))
        }
        let receivedType = try project.passType(in: bundle)
        precondition(receivedType == type)
        let archive = try Archive(data: bundle, accessMode: .read)
        for name in ["manifest.json", "signature"] {
            _ = try archive.extract(archive[name]!, to: root.appendingPathComponent(name))
        }
        let verify = ["cms", "-verify", "-binary", "-inform", "DER", "-in", "signature",
                      "-content", "manifest.json", "-CAfile", "root.pem", "-purpose", "any", "-out", "verified.json"]
        try run(verify)
        let original = try Data(contentsOf: root.appendingPathComponent("manifest.json"))
        let checked = try Data(contentsOf: root.appendingPathComponent("verified.json"))
        precondition(original == checked)
        try (original + Data("tampered".utf8)).write(to: root.appendingPathComponent("manifest.json"))
        try run(verify, succeeds: false)
        do {
            _ = try WalletPhotoSignedPass.build(project: project, details: .init(), passType: type, team: "TEST000000",
                                               icons: icons, certificate: leaf, intermediate: intermediate) { _ in
                throw CheckFailure.invalidDetailsWereSigned
            }
            throw CheckFailure.invalidDetailsWereSigned
        } catch WalletPhotoSigningError.details {}
        var changed = project
        changed.artwork?["artwork.png"] = Data("new image".utf8)
        do {
            _ = try changed.passType(in: bundle)
            throw CheckFailure.staleArtworkWasAccepted
        } catch WalletPhotoProject.ValidationError.artwork {}
        print("WalletPhotoSigningChecks passed.")
    }

    private enum CheckFailure: Error {
        case openssl(String, String), invalidDetailsWereSigned, staleArtworkWasAccepted
    }
}
