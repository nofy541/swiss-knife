import Foundation
#if canImport(CryptoKit)
import CryptoKit
#else
import Crypto
#endif
import SwiftASN1
import X509
import ZIPFoundation

nonisolated struct WalletPhotoIssuerDetails: Codable, Sendable {
    var name = ""
    var title = ""
    var purpose = ""
    var address = ""
    var phone = ""
    var email = ""

    func validated() throws -> Self {
        let fields = [name, title, purpose, address, phone, email].map {
            $0.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        guard fields.allSatisfy({ !$0.isEmpty && $0.count <= 250 }),
              fields[4].range(of: #"^[+0-9 ()-]+$"#, options: .regularExpression) != nil,
              fields[4].filter(\.isNumber).count >= 5,
              fields[5].range(of: #"^[^\s@]+@[^\s@]+\.[^\s@]+$"#, options: .regularExpression) != nil else {
            throw WalletPhotoSigningError.details
        }
        return Self(name: fields[0], title: fields[1], purpose: fields[2], address: fields[3], phone: fields[4], email: fields[5])
    }
}

nonisolated enum WalletPhotoSigningError: Error {
    case details, missing, certificate, password, identity, storage, artwork, package, certificateFile, csr
}

nonisolated enum WalletPhotoSignedPass {
    static let icons = ["icon.png", "icon@2x.png", "icon@3x.png"]

    static func build(
        project: WalletPhotoProject, details: WalletPhotoIssuerDetails, passType: String, team: String,
        icons: [String: Data], certificate: Certificate, intermediate: Certificate, now: Date = Date(),
        sign: (Data) throws -> Data
    ) throws -> Data {
        let details = try details.validated()
        guard project.issuerPassType == nil || project.issuerPassType == passType else {
            throw WalletPhotoProject.ValidationError.issuer
        }
        guard project.hasPosterArtwork, var files = project.artwork, Set(icons.keys) == Set(Self.icons) else {
            throw WalletPhotoSigningError.artwork
        }
        files.merge(icons) { existing, _ in existing }
        let backFields = [
            field("purpose", "Назначение", "Purpose", details.purpose),
            field("issuer", "Эмитент", "Issuer", details.name),
            field("address", "Адрес", "Address", details.address),
            field("phone", "Телефон", "Phone", details.phone),
            field("email", "Почта", "Email", details.email),
        ]
        let fields: [String: Any] = ["primaryFields": [["key": "title", "value": details.title]], "backFields": backFields]
        files["pass.json"] = try JSONSerialization.data(withJSONObject: [
            "formatVersion": 1, "serialNumber": project.serial, "teamIdentifier": team,
            "passTypeIdentifier": passType, "organizationName": details.name, "description": details.purpose,
            "backgroundColor": "rgb(24, 24, 28)", "foregroundColor": "rgb(255, 255, 255)",
            "posterGeneric": fields, "generic": fields,
        ], options: .sortedKeys)
        // Wallet's package format specifies SHA-1 for the manifest. CMS signs it using SHA-256.
        let hashes = files.mapValues { Insecure.SHA1.hash(data: $0).map { String(format: "%02x", $0) }.joined() }
        let manifest = try JSONSerialization.data(withJSONObject: hashes, options: .sortedKeys)
        files["manifest.json"] = manifest
        files["signature"] = try makeCMS(manifest: manifest, certificate: certificate, intermediate: intermediate,
                                         now: now, sign: sign)
        return try WalletPhotoProject.archive(files)
    }

    private static func field(_ key: String, _ russian: String, _ english: String, _ value: String) -> [String: String] {
        ["key": key, "label": Locale.preferredLanguages.first?.hasPrefix("ru") == true ? russian : english, "value": value]
    }

    // RFC 5652 SignedData with detached content and RSA PKCS #1 v1.5 / SHA-256.
    private static func makeCMS(
        manifest: Data, certificate: Certificate, intermediate: Certificate, now: Date,
        sign: (Data) throws -> Data
    ) throws -> Data {
        let dataOID: ASN1ObjectIdentifier = [1, 2, 840, 113549, 1, 7, 1]
        let signedData: ASN1ObjectIdentifier = [1, 2, 840, 113549, 1, 7, 2]
        let sha256: ASN1ObjectIdentifier = [2, 16, 840, 1, 101, 3, 4, 2, 1]
        let rsa: ASN1ObjectIdentifier = [1, 2, 840, 113549, 1, 1, 1]
        let tag0 = ASN1Identifier(tagWithNumber: 0, tagClass: .contextSpecific)
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        let date = calendar.dateComponents([.year, .month, .day, .hour, .minute, .second], from: now)
        guard let year = date.year, let month = date.month, let day = date.day,
              let hour = date.hour, let minute = date.minute, let second = date.second else {
            throw WalletPhotoSigningError.package
        }
        let signingTime = try UTCTime(year: year, month: month, day: day, hours: hour, minutes: minute, seconds: second)
        let attributes = try [
            attribute([1, 2, 840, 113549, 1, 9, 3], dataOID),
            attribute([1, 2, 840, 113549, 1, 9, 4], ASN1OctetString(contentBytes: Array(SHA256.hash(data: manifest))[...])),
            attribute([1, 2, 840, 113549, 1, 9, 5], signingTime),
        ]
        var signedAttributes = DER.Serializer()
        try signedAttributes.serializeSetOf(attributes)
        let signature = try sign(Data(signedAttributes.serializedBytes))
        guard !signature.isEmpty else { throw WalletPhotoSigningError.package }
        let digestAlgorithm = try algorithm(sha256)
        let signer = try sequence { coder in
            try coder.serialize(1)
            try coder.serialize(sequence { issuer in
                try issuer.serialize(certificate.issuer)
                try issuer.serialize(certificate.serialNumber.bytes)
            })
            try coder.serialize(digestAlgorithm)
            try coder.serializeSetOf(attributes, identifier: tag0)
            try coder.serialize(algorithm(rsa))
            try coder.serialize(ASN1OctetString(contentBytes: Array(signature)[...]))
        }
        var envelope = DER.Serializer()
        try envelope.serialize(sequence { outer in
            try outer.serialize(signedData)
            try outer.appendConstructedNode(identifier: tag0) { wrapper in
                try wrapper.serialize(sequence { content in
                    try content.serialize(1)
                    try content.serializeSetOf([digestAlgorithm])
                    try content.serialize(sequence { try $0.serialize(dataOID) })
                    try content.serializeSetOf([certificate, intermediate], identifier: tag0)
                    try content.serializeSetOf([signer])
                })
            }
        })
        return Data(envelope.serializedBytes)
    }

    private static func sequence(_ encode: (inout DER.Serializer) throws -> Void) throws -> ASN1Any {
        var serializer = DER.Serializer()
        try serializer.appendConstructedNode(identifier: .sequence, encode)
        return try ASN1Any(derEncoded: DER.parse(serializer.serializedBytes))
    }

    private static func attribute(_ oid: ASN1ObjectIdentifier, _ value: some DERSerializable) throws -> ASN1Any {
        try sequence {
            try $0.serialize(oid)
            try $0.serializeSetOf([value])
        }
    }

    private static func algorithm(_ oid: ASN1ObjectIdentifier) throws -> ASN1Any {
        try sequence {
            try $0.serialize(oid)
            try $0.serialize(ASN1Null())
        }
    }
}
