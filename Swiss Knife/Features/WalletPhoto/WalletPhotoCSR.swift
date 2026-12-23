import Foundation
#if canImport(CryptoKit)
import CryptoKit
#else
import Crypto
#endif
import SwiftASN1
import X509

nonisolated struct WalletPhotoCSR: Sendable {
    let data: Data
    let fingerprint: String
}

nonisolated enum WalletPhotoCSRCodec {
    private static let sha256WithRSAEncryption: ASN1ObjectIdentifier = [1, 2, 840, 113549, 1, 1, 11]
    private static let attributesTag = ASN1Identifier(tagWithNumber: 0, tagClass: .contextSpecific)

    static func info(commonName: String, publicKeyDER: Data) throws -> Data {
        let trimmed = commonName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed.count <= 128,
              !trimmed.unicodeScalars.contains(where: { $0.value < 0x20 }) else {
            throw WalletPhotoSigningError.csr
        }
        let subject = try DistinguishedName { CommonName(trimmed) }
        var subjectDER = DER.Serializer()
        try subjectDER.serialize(subject)
        var info = DER.Serializer()
        try info.appendConstructedNode(identifier: .sequence) { serializer in
            try serializer.serialize(0)
            serializer.serializeRawBytes(subjectDER.serializedBytes)
            serializer.serializeRawBytes(publicKeyDER)
            try serializer.appendConstructedNode(identifier: attributesTag) { _ in }
        }
        return Data(info.serializedBytes)
    }

    static func assemble(infoDER: Data, signature: Data) throws -> Data {
        guard !infoDER.isEmpty, !signature.isEmpty else { throw WalletPhotoSigningError.csr }
        var algorithm = DER.Serializer()
        try algorithm.appendConstructedNode(identifier: .sequence) { serializer in
            try serializer.serialize(sha256WithRSAEncryption)
            try serializer.serialize(ASN1Null())
        }
        var request = DER.Serializer()
        try request.appendConstructedNode(identifier: .sequence) { serializer in
            serializer.serializeRawBytes(infoDER)
            serializer.serializeRawBytes(algorithm.serializedBytes)
            try serializer.serialize(ASN1BitString(bytes: ArraySlice(signature)))
        }
        return Data(request.serializedBytes)
    }

    static func fingerprint(publicKeyDER: Data) -> String {
        SHA256.hash(data: publicKeyDER).map { String(format: "%02x", $0) }.joined()
    }

    static func pem(_ der: Data) -> Data {
        let body = der.base64EncodedString(options: [.lineLength64Characters, .endLineWithLineFeed])
        return Data("-----BEGIN CERTIFICATE REQUEST-----\n\(body)-----END CERTIFICATE REQUEST-----\n".utf8)
    }
}
