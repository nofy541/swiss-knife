import Foundation
import Combine
import UIKit
import PDFKit

struct WalletSkinAsset: Identifiable, Equatable {
    let id: UUID
    let url: URL
    let image: UIImage
    let byteCount: Int
}

enum AirCardCompatibility {
    static let supportedBuilds: Set<String> = ["24A437", "24A446"]

    static var systemVersion: String { UIDevice.current.systemVersion }

    static var build: String? {
        let path = PairingController.pairingFilePath()
        guard let values = NSDictionary(contentsOfFile: path) as? [String: Any] else { return nil }
        return values["BuildVersion"] as? String
    }

    static var isSupported: Bool {
        systemVersion == "27.0" || systemVersion == "27.0.1" ? supportedBuilds.contains(build ?? "") : false
    }
}

final class WalletSkinStore: ObservableObject {
    @Published private(set) var assets: [WalletSkinAsset] = []
    @Published private(set) var message: String?

    private let directory: URL
    private let fileManager = FileManager.default

    init() {
        directory = fileManager.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("AirCardWalletSkins", isDirectory: true)
        try? fileManager.createDirectory(at: directory, withIntermediateDirectories: true)
        reload()
    }

    func reload() {
        assets = (try? fileManager.contentsOfDirectory(at: directory, includingPropertiesForKeys: [.fileSizeKey]))?
            .compactMap(makeAsset)
            .sorted { $0.url.lastPathComponent < $1.url.lastPathComponent } ?? []
    }

    func stage(url: URL) throws {
        guard ["png", "pdf"].contains(url.pathExtension.lowercased()) else { throw StoreError.unsupportedType }
        guard url.startAccessingSecurityScopedResource() else { throw StoreError.unreadable }
        defer { url.stopAccessingSecurityScopedResource() }
        let data = try Data(contentsOf: url, options: [.mappedIfSafe])
        guard data.count <= 20 * 1024 * 1024 else { throw StoreError.tooLarge }
        guard Self.previewImage(data: data, fileExtension: url.pathExtension) != nil else { throw StoreError.invalidImage }
        let destination = directory.appendingPathComponent(UUID().uuidString).appendingPathExtension(url.pathExtension.lowercased())
        let temporary = destination.appendingPathExtension("staging")
        try data.write(to: temporary, options: .atomic)
        try fileManager.moveItem(at: temporary, to: destination)
        reload()
    }

    func remove(_ asset: WalletSkinAsset) {
        do { try fileManager.removeItem(at: asset.url); reload() } catch { message = error.localizedDescription }
    }

    enum StoreError: LocalizedError {
        case unsupportedType, unreadable, tooLarge, invalidImage
        var errorDescription: String? {
            switch self {
            case .unsupportedType: return "Only PNG and PDF files are supported."
            case .unreadable: return "The file is not readable."
            case .tooLarge: return "The file exceeds the 20 MB limit."
            case .invalidImage: return "The file does not contain a valid image."
            }
        }
    }

    private func makeAsset(_ url: URL) -> WalletSkinAsset? {
        guard let data = try? Data(contentsOf: url), let image = Self.previewImage(data: data, fileExtension: url.pathExtension) else { return nil }
        return WalletSkinAsset(id: UUID(uuidString: url.deletingPathExtension().lastPathComponent) ?? UUID(), url: url, image: image, byteCount: data.count)
    }

    private static func previewImage(data: Data, fileExtension: String) -> UIImage? {
        if fileExtension.lowercased() == "pdf", let document = PDFDocument(data: data), let page = document.page(at: 0) {
            let bounds = page.bounds(for: .mediaBox)
            let scale = min(160 / max(bounds.width, 1), 160 / max(bounds.height, 1))
            let size = CGSize(width: max(bounds.width * scale, 1), height: max(bounds.height * scale, 1))
            UIGraphicsBeginImageContextWithOptions(size, true, 0)
            defer { UIGraphicsEndImageContext() }
            UIColor.white.setFill(); UIRectFill(CGRect(origin: .zero, size: size))
            page.draw(with: .mediaBox, to: UIGraphicsGetCurrentContext()!)
            return UIGraphicsGetImageFromCurrentImageContext()
        }
        return UIImage(data: data)
    }
}
