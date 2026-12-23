import CoreFoundation
import Foundation
import Security
import SwiftASN1
import X509

nonisolated struct WalletPhotoIdentity: Codable, Sendable {
    let passType: String
    let team: String
    let certificate: Data
    let expiration: Date
    var details: WalletPhotoIssuerDetails
    var keyKind: String?
}

actor WalletPhotoIdentityStore {
    static let shared = WalletPhotoIdentityStore()
    private let service = "SwissKnife.WalletPhoto.issuer"
    private let phoneKeyTag = "SwissKnife.WalletPhoto.phone-key"
    private var profileQuery: [String: Any] {
        [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service,
         kSecAttrAccount as String: "issuer", kSecAttrSynchronizable as String: false]
    }

    private var keyQuery: [String: Any] {
        [kSecClass as String: kSecClassKey, kSecAttrApplicationTag as String: Data(service.utf8),
         kSecAttrKeyClass as String: kSecAttrKeyClassPrivate, kSecAttrKeyType as String: kSecAttrKeyTypeRSA,
         kSecAttrSynchronizable as String: false]
    }

    private var phoneKeyQuery: [String: Any] {
        [kSecClass as String: kSecClassKey, kSecAttrApplicationTag as String: Data(phoneKeyTag.utf8),
         kSecAttrKeyClass as String: kSecAttrKeyClassPrivate, kSecAttrKeyType as String: kSecAttrKeyTypeRSA,
         kSecAttrSynchronizable as String: false]
    }

    func profile() throws -> WalletPhotoIdentity? {
        var result: CFTypeRef?
        var query = profileQuery
        query[kSecReturnData as String] = true
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess, let data = result as? Data else { throw WalletPhotoSigningError.storage }
        return try JSONDecoder().decode(WalletPhotoIdentity.self, from: data)
    }

    func install(from url: URL, password: String, details: WalletPhotoIssuerDetails, expectedPassType: String?) throws -> WalletPhotoIdentity {
        let details = try details.validated()
        guard try profile() == nil else { throw WalletPhotoSigningError.storage }
        let accessed = url.startAccessingSecurityScopedResource()
        defer { if accessed { url.stopAccessingSecurityScopedResource() } }
        let attributes = try url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey])
        guard ["p12", "pfx"].contains(url.pathExtension.lowercased()), attributes.isRegularFile == true,
              attributes.isSymbolicLink != true, let size = attributes.fileSize, (1...1_048_576).contains(size) else {
            throw WalletPhotoSigningError.identity
        }
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        guard let data = try handle.read(upToCount: 1_048_577), !data.isEmpty, data.count <= 1_048_576 else {
            throw WalletPhotoSigningError.identity
        }
        var imported: CFArray?
        let options = [kSecImportExportPassphrase as String: password] as CFDictionary
        let status = SecPKCS12Import(data as CFData, options, &imported)
        if status == errSecAuthFailed { throw WalletPhotoSigningError.password }
        guard status == errSecSuccess, let items = imported as? [[String: Any]] else {
            throw WalletPhotoSigningError.identity
        }
        let identities = items.compactMap { entry -> SecIdentity? in
            guard let reference = entry[kSecImportItemIdentity as String],
                  CFGetTypeID(reference as CFTypeRef) == SecIdentityGetTypeID() else { return nil }
            return (reference as! SecIdentity)
        }
        guard identities.count == 1, let identity = identities.first else { throw WalletPhotoSigningError.identity }
        var certificate: SecCertificate?
        var privateKey: SecKey?
        guard SecIdentityCopyCertificate(identity, &certificate) == errSecSuccess, let certificate,
              SecIdentityCopyPrivateKey(identity, &privateKey) == errSecSuccess, let privateKey,
              SecKeyIsAlgorithmSupported(privateKey, .sign, .rsaSignatureMessagePKCS1v15SHA256) else {
            throw WalletPhotoSigningError.certificate
        }
        let verified = try validate(certificate)
        guard expectedPassType == nil || expectedPassType == verified.passType else {
            throw WalletPhotoProject.ValidationError.issuer
        }
        guard try Certificate.PrivateKey(privateKey).publicKey == verified.leaf.publicKey else {
            throw WalletPhotoSigningError.certificate
        }
        let profile = WalletPhotoIdentity(passType: verified.passType, team: verified.team,
                                          certificate: SecCertificateCopyData(certificate) as Data,
                                          expiration: verified.leaf.notValidAfter, details: details, keyKind: nil)
        let profileData = try JSONEncoder().encode(profile)
        // A terminated import can leave its key before publishing metadata. Only this app's tag is touched.
        try delete(keyQuery)
        try delete(phoneKeyQuery)
        var addKey = keyQuery
        addKey[kSecValueRef as String] = privateKey
        addKey[kSecAttrAccessible as String] = kSecAttrAccessibleWhenPasscodeSetThisDeviceOnly
        guard SecItemAdd(addKey as CFDictionary, nil) == errSecSuccess else { throw WalletPhotoSigningError.storage }
        var addProfile = profileQuery
        addProfile[kSecValueData as String] = profileData
        addProfile[kSecAttrAccessible as String] = kSecAttrAccessibleWhenPasscodeSetThisDeviceOnly
        guard SecItemAdd(addProfile as CFDictionary, nil) == errSecSuccess else {
            try delete(keyQuery)
            throw WalletPhotoSigningError.storage
        }
        return profile
    }

    func update(_ details: WalletPhotoIssuerDetails) throws -> WalletPhotoIdentity {
        guard var current = try profile() else { throw WalletPhotoSigningError.missing }
        current.details = try details.validated()
        let updates = [kSecValueData as String: try JSONEncoder().encode(current)]
        guard SecItemUpdate(profileQuery as CFDictionary, updates as CFDictionary) == errSecSuccess else {
            throw WalletPhotoSigningError.storage
        }
        return current
    }

    func remove() throws {
        try delete(keyQuery)
        try delete(phoneKeyQuery)
        try delete(profileQuery)
    }

    func currentPhoneCSR(commonName: String) throws -> WalletPhotoCSR? {
        guard try profile() == nil, let key = try privateKey(from: phoneKeyQuery) else { return nil }
        return try makeCSR(commonName: commonName, key: key)
    }

    func generatePhoneCSR(commonName: String) throws -> WalletPhotoCSR {
        guard try profile() == nil else { throw WalletPhotoSigningError.storage }
        let key: SecKey
        if let existing = try privateKey(from: phoneKeyQuery) {
            key = existing
        } else {
            key = try generatePhoneKey()
        }
        return try makeCSR(commonName: commonName, key: key)
    }

    func writeCSR(_ csr: WalletPhotoCSR) throws -> URL {
        let filename = "SwissKnife-PassTypeID-\(csr.fingerprint.prefix(12)).certSigningRequest"
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(filename)
        try WalletPhotoCSRCodec.pem(csr.data).write(to: url, options: .atomic)
        return url
    }

    func importPhoneCertificate(from url: URL, details: WalletPhotoIssuerDetails,
                                expectedPassType: String?) throws -> WalletPhotoIdentity {
        let details = try details.validated()
        guard try profile() == nil, let key = try privateKey(from: phoneKeyQuery) else {
            throw WalletPhotoSigningError.missing
        }
        let accessed = url.startAccessingSecurityScopedResource()
        defer { if accessed { url.stopAccessingSecurityScopedResource() } }
        let values = try url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey])
        guard ["cer", "der"].contains(url.pathExtension.lowercased()), values.isRegularFile == true,
              values.isSymbolicLink != true, let size = values.fileSize, (1...1_048_576).contains(size) else {
            throw WalletPhotoSigningError.certificateFile
        }
        let data = try Data(contentsOf: url)
        guard let certificate = SecCertificateCreateWithData(nil, data as CFData) else {
            throw WalletPhotoSigningError.certificateFile
        }
        let verified = try validate(certificate)
        let now = Date()
        guard verified.leaf.notValidBefore <= now, now < verified.leaf.notValidAfter else {
            throw WalletPhotoSigningError.certificate
        }
        guard expectedPassType == nil || expectedPassType == verified.passType,
              try Certificate.PrivateKey(key).publicKey == verified.leaf.publicKey else {
            throw WalletPhotoSigningError.certificate
        }
        let identity = WalletPhotoIdentity(passType: verified.passType, team: verified.team,
                                           certificate: SecCertificateCopyData(certificate) as Data,
                                           expiration: verified.leaf.notValidAfter, details: details, keyKind: "phone")
        var query = profileQuery
        query[kSecValueData as String] = try JSONEncoder().encode(identity)
        query[kSecAttrAccessible as String] = kSecAttrAccessibleWhenPasscodeSetThisDeviceOnly
        guard SecItemAdd(query as CFDictionary, nil) == errSecSuccess else {
            throw WalletPhotoSigningError.storage
        }
        return identity
    }

    func sign(project: WalletPhotoProject, icons: [String: Data]) throws -> Data {
        guard let profile = try profile() else { throw WalletPhotoSigningError.missing }
        guard let certificate = SecCertificateCreateWithData(nil, profile.certificate as CFData) else {
            throw WalletPhotoSigningError.certificate
        }
        let verified = try validate(certificate)
        guard verified.passType == profile.passType, verified.team == profile.team else {
            throw WalletPhotoSigningError.certificate
        }
        let selectedKeyQuery = profile.keyKind == "phone" ? phoneKeyQuery : keyQuery
        var query = selectedKeyQuery
        query[kSecReturnRef as String] = true
        var raw: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &raw) == errSecSuccess, let raw,
              CFGetTypeID(raw) == SecKeyGetTypeID() else { throw WalletPhotoSigningError.missing }
        let key = raw as! SecKey
        guard try Certificate.PrivateKey(key).publicKey == verified.leaf.publicKey else {
            throw WalletPhotoSigningError.certificate
        }
        return try WalletPhotoSignedPass.build(project: project, details: profile.details, passType: verified.passType,
                                               team: verified.team, icons: icons, certificate: verified.leaf,
                                               intermediate: verified.intermediate) { attributes in
            guard let signature = SecKeyCreateSignature(key, .rsaSignatureMessagePKCS1v15SHA256,
                                                       attributes as CFData, nil) else {
                throw WalletPhotoSigningError.certificate
            }
            return signature as Data
        }
    }

    private func validate(_ certificate: SecCertificate) throws -> (leaf: Certificate, intermediate: Certificate, passType: String, team: String) {
        guard let root = bundledCertificate("AppleIncRootCertificate"),
              let wwdr = bundledCertificate("AppleWWDRCAG4") else { throw WalletPhotoSigningError.certificate }
        var candidate: SecTrust?
        let certificates = [certificate, wwdr]
        guard SecTrustCreateWithCertificates(certificates as CFArray, SecPolicyCreateBasicX509(), &candidate) == errSecSuccess,
              let trust = candidate,
              SecTrustSetAnchorCertificates(trust, [root] as CFArray) == errSecSuccess,
              SecTrustSetAnchorCertificatesOnly(trust, true) == errSecSuccess,
              SecTrustSetNetworkFetchAllowed(trust, false) == errSecSuccess,
              SecTrustEvaluateWithError(trust, nil),
              let chain = SecTrustCopyCertificateChain(trust) as? [SecCertificate],
              chain.count == 3, SecCertificateCopyData(chain[1]) as Data == SecCertificateCopyData(wwdr) as Data else {
            throw WalletPhotoSigningError.certificate
        }
        let leaf = try Certificate(certificate)
        let marker: ASN1ObjectIdentifier = [1, 2, 840, 113635, 100, 6, 1, 16]
        guard leaf.extensions[oid: marker] != nil,
              let passType = subject([0, 9, 2342, 19200300, 100, 1, 1], of: leaf),
              passType.range(of: #"^pass\.[A-Za-z0-9-]+(?:\.[A-Za-z0-9-]+)+$"#, options: .regularExpression) != nil,
              let team = subject([2, 5, 4, 11], of: leaf),
              team.range(of: #"^[A-Z0-9]{10}$"#, options: .regularExpression) != nil else {
            throw WalletPhotoSigningError.certificate
        }
        return (leaf, try Certificate(wwdr), passType, team)
    }

    private func generatePhoneKey() throws -> SecKey {
        let attributes: [String: Any] = [
            kSecAttrKeyType as String: kSecAttrKeyTypeRSA,
            kSecAttrKeySizeInBits as String: 2048,
            kSecPrivateKeyAttrs as String: [
                kSecAttrIsPermanent as String: true,
                kSecAttrApplicationTag as String: Data(phoneKeyTag.utf8),
                kSecAttrAccessible as String: kSecAttrAccessibleWhenPasscodeSetThisDeviceOnly,
                kSecAttrSynchronizable as String: false,
                kSecAttrIsExtractable as String: false,
                kSecAttrCanSign as String: true
            ]
        ]
        var error: Unmanaged<CFError>?
        guard let key = SecKeyCreateRandomKey(attributes as CFDictionary, &error) else {
            throw WalletPhotoSigningError.storage
        }
        return key
    }

    private func privateKey(from query: [String: Any]) throws -> SecKey? {
        var query = query
        query[kSecReturnRef as String] = true
        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess, let result,
              CFGetTypeID(result) == SecKeyGetTypeID() else { throw WalletPhotoSigningError.storage }
        return (result as! SecKey)
    }

    private func makeCSR(commonName: String, key: SecKey) throws -> WalletPhotoCSR {
        let privateKey = try Certificate.PrivateKey(key)
        var publicKey = DER.Serializer()
        try publicKey.serialize(privateKey.publicKey)
        let publicKeyDER = Data(publicKey.serializedBytes)
        let info = try WalletPhotoCSRCodec.info(commonName: commonName, publicKeyDER: publicKeyDER)
        guard let signature = SecKeyCreateSignature(key, .rsaSignatureMessagePKCS1v15SHA256,
                                                    info as CFData, nil) else {
            throw WalletPhotoSigningError.csr
        }
        let der = try WalletPhotoCSRCodec.assemble(infoDER: info, signature: signature as Data)
        return WalletPhotoCSR(data: der, fingerprint: WalletPhotoCSRCodec.fingerprint(publicKeyDER: publicKeyDER))
    }

    private func subject(_ oid: ASN1ObjectIdentifier, of certificate: Certificate) -> String? {
        let matches = certificate.subject.flatMap { $0 }.filter { $0.type == oid }
        guard matches.count == 1, let attribute = matches.first else { return nil }
        return String(attribute.value)
    }

    private func bundledCertificate(_ name: String) -> SecCertificate? {
        guard let url = Bundle.main.url(forResource: name, withExtension: "cer"),
              let data = try? Data(contentsOf: url) else { return nil }
        return SecCertificateCreateWithData(nil, data as CFData)
    }

    private func delete(_ query: [String: Any]) throws {
        let status = SecItemDelete(query as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else { throw WalletPhotoSigningError.storage }
    }
}
