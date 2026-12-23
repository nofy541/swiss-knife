import Foundation
import ZIPFoundation

nonisolated struct WallpaperPreviewArchive {
    let pairs: Int
    let canConfirm: Bool
    let lock: Data
    let home: Data?

    static func read(from url: URL, acceptsImage: (Data) -> Bool) throws -> Self? {
        let archive = try Archive(url: url, accessMode: .read)
        var files: [String: Entry] = [:]
        for (index, entry) in archive.enumerated() {
            try Task.checkCancellation()
            guard index < 1024 else { throw CocoaError(.fileReadCorruptFile) }
            guard entry.type == .file, let path = WallpaperArchivePaths.safeRelativePath(entry.path) else { continue }
            guard files.updateValue(entry, forKey: path) == nil else {
                throw CocoaError(.fileReadCorruptFile)
            }
        }

        func read(_ path: String, limit: Int) throws -> Data? {
            guard let entry = files[path], entry.uncompressedSize <= limit else { return nil }
            var data = Data()
            let checksum = try archive.extract(entry) { chunk in
                try Task.checkCancellation()
                guard chunk.count <= limit - data.count else { throw CocoaError(.fileReadCorruptFile) }
                data.append(chunk)
            }
            guard checksum == entry.checksum else { throw CocoaError(.fileReadCorruptFile) }
            return data
        }

        func image(_ paths: [String]) throws -> (path: String, bytes: Data)? {
            for path in paths {
                if let data = try read(path, limit: 32 * 1024 * 1024), acceptsImage(data) { return (path, data) }
            }
            return nil
        }

        let manifests = files.keys.filter { $0.split(separator: "/").last == "Wallpaper.plist" }.sorted()
        for manifest in manifests {
            guard let data = try read(manifest, limit: 2 * 1024 * 1024),
                  let plist = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
                  let assets = plist["assets"] as? [String: Any],
                  let lockAndHome = assets["lockAndHome"] as? [String: Any],
                  let defaultAsset = lockAndHome["default"] as? [String: Any],
                  let type = defaultAsset["type"] as? String else { continue }
            let base = String(manifest.dropLast("Wallpaper.plist".count))
            let lockPaths: [String]
            let homePaths: [String]
            var isStatic = true
            let extensions = [".png", ".jpg", ".jpeg", ".heic"]
            if type == "ParameterizedCA" {
                guard let asset = WallpaperArchivePaths.safeRelativePath(defaultAsset["assetFileName"] as? String ?? "wallpaper.ca") else {
                    continue
                }
                let resources = base + asset + "/"
                let main = try read(resources + "main.caml", limit: 8 * 1024 * 1024)
                let text = main.flatMap { String(data: $0, encoding: .utf8) }
                isStatic = text.map { !$0.localizedCaseInsensitiveContains("<animation") } ?? false
                let paths = main.map(WallpaperArchivePaths.imagePaths(in:))?
                    .compactMap { WallpaperArchivePaths.safeRelativePath($0) }.sorted() ?? []
                lockPaths = (paths.filter { $0.localizedCaseInsensitiveContains("lock") } + paths).map { resources + $0 }
                    + extensions.map { resources + "assets/lock" + $0 }
                homePaths = (paths.filter { $0.localizedCaseInsensitiveContains("home") } + paths).map { resources + $0 }
                    + extensions.map { resources + "assets/home" + $0 }
            } else {
                lockPaths = extensions.map { base + "wallpaper_1" + $0 }
                homePaths = extensions.map { base + "wallpaper_2" + $0 }
            }
            guard let lock = try image(lockPaths) else { continue }
            let home = try image(homePaths.filter { $0 != lock.path })
            return Self(pairs: manifests.count, canConfirm: isStatic && manifests.count == 1, lock: lock.bytes, home: home?.bytes)
        }
        return nil
    }
}
