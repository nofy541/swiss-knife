import ImageIO
import SwiftUI
import UIKit
import UniformTypeIdentifiers

struct WallpaperLibraryItem: Identifiable {
    let id: String
    let downloads: [WallpaperDownload]
    let record: WallpaperInstallationRecord?

    var title: String { downloads.first?.name ?? record?.name ?? "" }
    var date: Date { max(downloads.first?.date ?? .distantPast, record?.archivedAt ?? record?.confirmedAt ?? .distantPast) }
}

nonisolated struct WallpaperLocalPreview: Sendable {
    let lock: Data
    let home: Data?
    let pairs: Int
    let canConfirm: Bool
}

actor WallpaperLibraryReader {
    nonisolated static let shared = WallpaperLibraryReader()
    private let previews = NSCache<NSString, PreviewBox>()

    nonisolated private final class PreviewBox {
        let value: WallpaperLocalPreview
        init(_ value: WallpaperLocalPreview) { self.value = value }
    }

    init() {
        previews.totalCostLimit = 12 * 1024 * 1024
    }

    func groups(in store: WallpaperDownloadStore) throws -> [WallpaperLibraryFiles] {
        try WallpaperLibraryFiles.group(in: store)
    }

    func records(in journal: WallpaperInstallationJournal) throws -> WallpaperInstallationJournal.Listing {
        try journal.list()
    }

    func preview(id: String, file: WallpaperDownload, in store: WallpaperDownloadStore,
                 thumbnail: Bool = false) throws -> WallpaperLocalPreview? {
        let url = try store.file(for: file)
        guard try WallpaperLibraryFiles.fingerprint(of: url) == id else {
            throw CocoaError(.fileReadCorruptFile)
        }
        let key = (thumbnail ? id + "-thumb" : id) as NSString
        if let preview = previews.object(forKey: key) { return preview.value }
        guard let pair = try WallpaperPreviewArchive.read(from: url, acceptsImage: {
            CGImageSourceCreateWithData($0 as CFData, nil) != nil
        }), let lock = Self.previewJPEG(pair.lock, pixels: thumbnail ? 384 : 1600) else { return nil }
        let home = thumbnail ? nil : pair.home.flatMap { Self.previewJPEG($0, pixels: 1600) }
        let preview = WallpaperLocalPreview(lock: lock, home: home, pairs: pair.pairs, canConfirm: pair.canConfirm)
        previews.setObject(PreviewBox(preview), forKey: key, cost: lock.count + (home?.count ?? 0))
        return preview
    }

    func recordThumbnail(_ data: Data) -> Data? {
        Self.previewJPEG(data, pixels: 384)
    }

    func removeDownload(id: String, file: WallpaperDownload, in store: WallpaperDownloadStore) throws {
        do {
            let url = try store.file(for: file)
            guard try WallpaperLibraryFiles.fingerprint(of: url) == id else {
                throw CocoaError(.fileWriteUnknown)
            }
            try store.remove(file)
        } catch let error as CocoaError where error.code == .fileNoSuchFile || error.code == .fileReadNoSuchFile {}
    }

    nonisolated private static func previewJPEG(_ data: Data, pixels: Int) -> Data? {
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: pixels
        ]
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return nil }
        let output = NSMutableData()
        guard let writer = CGImageDestinationCreateWithData(output as CFMutableData, UTType.jpeg.identifier as CFString, 1, nil) else {
            return nil
        }
        CGImageDestinationAddImage(writer, image, [kCGImageDestinationLossyCompressionQuality: 0.84] as CFDictionary)
        return CGImageDestinationFinalize(writer) ? output as Data : nil
    }
}

struct WallpaperLibraryView: View {
    private let store = WallpaperGalleryManager.shared.downloads
    private let journal = WallpaperInstallationJournal(directory: URL.applicationSupportDirectoryCompat
        .appendingPathComponent("WallpaperInstallationJournal", isDirectory: true))
    @State private var downloads: [WallpaperLibraryFiles] = []
    @State private var records: [WallpaperInstallationRecord] = []
    @State private var previewItem: WallpaperLibraryItem?
    @State private var loaded = false
    @State private var loadErrors: [String] = []
    @State private var revision = UUID()
    @Environment(\.scenePhase) private var scenePhase

    private var items: [WallpaperLibraryItem] {
        var records = Dictionary(uniqueKeysWithValues: records.map { ($0.id, $0) })
        let present = downloads.map { group in
            WallpaperLibraryItem(id: group.id, downloads: group.downloads, record: records.removeValue(forKey: group.id))
        }
        return (present + records.values.map { WallpaperLibraryItem(id: $0.id, downloads: [], record: $0) })
            .sorted { $0.date == $1.date ? $0.id < $1.id : $0.date > $1.date }
    }

    var body: some View {
        ZStack {
            CatalogBackground()
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    if !loadErrors.isEmpty {
                        ForEach(loadErrors, id: \.self) { error in
                            Label(error, systemImage: "exclamationmark.triangle")
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                        }
                        Button(L("Обновить")) { Task { await reload() } }
                    }
                    if !loaded {
                        ProgressView().frame(maxWidth: .infinity)
                    } else if items.isEmpty && loadErrors.isEmpty {
                        CatalogEmptyView(systemImage: "photo.on.rectangle.angled", message: L("Здесь будут скачанные обои и ваши подтверждения установки."))
                            .frame(maxWidth: .infinity)
                    } else {
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 124), spacing: 12)], alignment: .leading, spacing: 16) {
                            ForEach(items) { item in
                                Button { previewItem = item } label: {
                                    WallpaperLibraryTile(item: item, store: store, revision: revision)
                                }
                                .buttonStyle(.plain)
                                .accessibilityElement(children: .combine)
                            }
                        }
                    }
                    VStack(alignment: .leading, spacing: 8) {
                        Label(L("Системные обои iOS"), systemImage: "iphone")
                            .font(.headline)
                        SystemWallpaperDeletionSteps()
                        Text(L("Журнал хранит ваши подтверждения. Текущий список пар доступен в галерее iOS."))
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(14)
                    .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 12))
                }
                .padding(16)
            }
        }
        .navigationTitle(L("Мои обои"))
        .navigationBarTitleDisplayMode(.inline)
        .task(id: scenePhase) {
            if scenePhase == .active { await reload() }
        }
        .refreshable { await reload() }
        .fullScreenCover(item: $previewItem, onDismiss: { Task { await reload() } }) { item in
            WallpaperPackageView(
                title: item.title,
                previewURL: nil,
                source: item.downloads.first.map { .download($0) } ?? .history,
                library: WallpaperLibraryActions(item: item, store: store, journal: journal)
            )
        }
    }

    private func reload() async {
        let request = UUID()
        reloadRequest = request
        var newErrors: [String] = []
        do {
            let listing = try await WallpaperLibraryReader.shared.records(in: journal)
            guard reloadRequest == request, !Task.isCancelled else { return }
            records = listing.records
            if listing.unreadableCount > 0 {
                newErrors.append(L("Не удалось прочитать некоторые записи журнала. Их файлы сохранены."))
            }
        } catch {
            newErrors.append(L("Не удалось прочитать журнал: %@", error.localizedDescription))
        }
        do {
            let groups = try await WallpaperLibraryReader.shared.groups(in: store)
            guard reloadRequest == request, !Task.isCancelled else { return }
            downloads = groups
        } catch {
            newErrors.append(L("Не удалось прочитать загрузки: %@", error.localizedDescription))
        }
        guard reloadRequest == request, !Task.isCancelled else { return }
        loadErrors = newErrors
        loaded = true
        revision = request
    }

    @State private var reloadRequest = UUID()
}

private struct WallpaperLibraryTile: View {
    let item: WallpaperLibraryItem
    let store: WallpaperDownloadStore
    let revision: UUID
    @State private var thumbnail: UIImage?

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            Color(.secondarySystemGroupedBackground)
                .aspectRatio(390.0 / 644.0, contentMode: .fit)
                .overlay {
                    if let thumbnail {
                        GeometryReader { geo in
                            Image(uiImage: thumbnail)
                                .resizable()
                                .scaledToFill()
                                .frame(width: geo.size.width, height: geo.size.height)
                        }
                    } else {
                        Image(systemName: "photo")
                            .font(.title2)
                            .foregroundStyle(.tertiary)
                    }
                }
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                .accessibilityHidden(true)
            Text(item.title).font(.subheadline.weight(.semibold)).lineLimit(2)
            if !item.downloads.isEmpty {
                status(L("Скачанный файл"), icon: "arrow.down.circle")
            }
            if let record = item.record {
                if record.archivedAt != nil {
                    status(L("История установки"), icon: "clock")
                } else {
                    status(L("Установка подтверждена вами"), icon: "checkmark.circle")
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .task(id: revision) {
            let data: Data?
            if let file = item.downloads.first,
               let preview = try? await WallpaperLibraryReader.shared.preview(id: item.id, file: file, in: store, thumbnail: true) {
                data = preview.lock
            } else if let saved = item.record?.thumbnail {
                data = await WallpaperLibraryReader.shared.recordThumbnail(saved)
            } else { data = nil }
            guard !Task.isCancelled else { return }
            thumbnail = data.flatMap { UIImage(data: $0) }
        }
    }

    private func status(_ text: String, icon: String) -> some View {
        Label(text, systemImage: icon)
            .font(.caption)
            .foregroundStyle(.secondary)
    }
}

private extension URL {
    static var applicationSupportDirectoryCompat: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
    }
}
