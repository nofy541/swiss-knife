import ImageIO
import SwiftUI
import UIKit

struct WallpaperPackageView: View {
    enum Source {
        case catalog(WallpaperGalleryItem)
        case download(WallpaperDownload)
        case history
    }

    private struct Photo: Identifiable {
        let screen: TendiesScreen
        let image: UIImage
        var id: TendiesScreen { screen }
    }

    let title: String
    let previewURL: URL?
    let source: Source
    var onInstall: ((URL) -> Void)? = nil
    var canInstall = true
    var library: WallpaperLibraryActions? = nil

    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    @State private var work: Task<Void, Never>?
    @State private var photos: [Photo] = []
    @State private var photoToShare: Photo?
    @State private var message: String?
    @State private var showMessage = false
    @State private var confirmInstall = false
    @State private var localPreview: WallpaperLocalPreview?
    @State private var showHome = false
    @State private var isLoadingPreview = false
    private let gallery = WallpaperGalleryManager.shared

    var body: some View {
        compatibleNavigationStack {
            VStack(spacing: 0) {
                GeometryReader { geometry in
                    ZStack {
                        Color(.secondarySystemGroupedBackground)
                        if let first = photos.first {
                            Image(uiImage: first.image)
                                .resizable()
                                .scaledToFit()
                        } else if let image = localImage {
                            Image(uiImage: image)
                                .resizable()
                                .scaledToFit()
                        } else {
                            Image(systemName: "photo")
                                .font(.largeTitle)
                                .foregroundStyle(.tertiary)
                            CatalogThumbnailImage(url: previewURL)
                            if isLoadingPreview { ProgressView() }
                        }
                    }
                    .frame(width: geometry.size.width, height: geometry.size.height)
                    .clipped()
                    .accessibilityHidden(true)
                }

                ScrollView {
                    VStack(alignment: .leading, spacing: 12) {
                        if let preview = localPreview, photos.isEmpty {
                            if preview.home != nil {
                                Picker(L("Экран"), selection: $showHome) {
                                    Text(L("Экран блокировки")).tag(false)
                                    Text(L("Домашний экран")).tag(true)
                                }
                                .pickerStyle(.segmented)
                            }
                            if preview.pairs > 1 {
                                Text(L("Предпросмотр одной пары из пакета.")).font(.footnote)
                            }
                        } else if library != nil && localImage == nil && !isLoadingPreview {
                            Text(L("Для этого пакета нет доступного предпросмотра."))
                                .font(.footnote)
                        }
                        if work != nil {
                            ProgressView(L("Подготовка обоев…"))
                        } else if photos.isEmpty {
                            if onInstall != nil && canInstall {
                                Button(L("Установить")) { confirmInstall = true }
                                    .buttonStyle(.borderedProminent)
                                    .disabled(!canOpenPackage)
                            }
                            if case .catalog(let item) = source {
                                Button(L("Скачать .tendies")) { saveDownload(item) }
                                    .buttonStyle(.bordered)
                                    .disabled(!canOpenPackage)
                            }
                            if !isHistory {
                                Button(L("Экспорт фото")) { preparePhotos() }
                                    .buttonStyle(.bordered)
                                    .disabled(!canOpenPackage)
                            }
                        } else {
                            ForEach(photos) { photo in
                                Button(L("Поделиться фото · %@", photo.screen.title)) { photoToShare = photo }
                                    .buttonStyle(.bordered)
                            }
                            Text(L("В меню «Поделиться» выберите «Сохранить изображение», затем откройте Настройки → Обои → Добавить новые обои → Фото."))
                                .font(.footnote)
                        }
                        if let library {
                            WallpaperLibraryControls(actions: library, preview: localPreview) { dismiss() }
                        }
                    }
                    .padding()
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .frame(maxHeight: 230)
            }
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(L("Закрыть")) { dismiss() }
                }
            }
            .sheet(item: $photoToShare) { photo in
                LegacyShareSheetPresenter(items: [photo.image])
            }
            .confirmationDialog(L("Установить пакет обоев?"), isPresented: $confirmInstall, titleVisibility: .visible) {
                Button(L("Установить")) { installPackage() }
                Button(L("Отмена"), role: .cancel) {}
            } message: {
                Text(L("Текущий способ установки может изменить существующие коллекции. Автоматическое восстановление не гарантируется."))
            }
            .alert(L("Обои"), isPresented: $showMessage) {
                Button(L("Понятно"), role: .cancel) {}
            } message: {
                Text(message ?? "")
            }
            .onDisappear {
                work?.cancel()
                work = nil
            }
            .task(id: scenePhase) {
                guard scenePhase == .active, let library, let file = library.item.downloads.first else { return }
                localPreview = nil
                isLoadingPreview = true
                defer { if !Task.isCancelled { isLoadingPreview = false } }
                let preview = try? await WallpaperLibraryReader.shared.preview(
                    id: library.item.id, file: file, in: library.store
                )
                if !Task.isCancelled { localPreview = preview }
            }
        }
    }

    private var localImage: UIImage? {
        let data = (showHome ? localPreview?.home : localPreview?.lock) ?? library?.item.record?.thumbnail
        return data.flatMap { UIImage(data: $0) }
    }

    private var canOpenPackage: Bool {
        if case .catalog(let item) = source { return gallery.downloadURL(for: item) != nil }
        return !isHistory
    }

    private var isHistory: Bool {
        if case .history = source { return true }
        return false
    }

    private func preparePhotos() {
        run {
            let url: URL
            let temporary: Bool
            switch source {
            case .catalog(let item):
                url = try await gallery.fetchPackage(item)
                temporary = true
            case .download(let item):
                url = try gallery.downloads.file(for: item)
                temporary = false
            case .history:
                return
            }
            defer { if temporary { try? FileManager.default.removeItem(at: url) } }

            let package: TendiesImportedPackage
            do {
                package = try await TendiesExporter.importPackage(at: url, requireSingleWallpaper: true)
            } catch TendiesEditorError.unsupportedWallpaper {
                present(L("Этот пакет не содержит одной поддерживаемой пары статических обоев."))
                return
            }
            try Task.checkCancellation()
            var prepared = [Photo(screen: .lock, image: try Self.image(from: package.lockData))]
            if let home = package.homeData {
                prepared.append(Photo(screen: .home, image: try Self.image(from: home)))
            }
            photos = prepared
        }
    }

    private func saveDownload(_ item: WallpaperGalleryItem) {
        run {
            _ = try await download(item)
            present(L("Пакет сохранён в разделе «Мои обои»."))
        }
    }

    private func installPackage() {
        guard case .catalog(let item) = source, let onInstall else { return }
        run {
            let url = try await download(item)
            try Task.checkCancellation()
            onInstall(url)
            dismiss()
        }
    }

    private func download(_ item: WallpaperGalleryItem) async throws -> URL {
        let url = try await gallery.fetchPackage(item)
        defer { try? FileManager.default.removeItem(at: url) }
        try await TendiesExporter.validateDownload(at: url)
        try Task.checkCancellation()
        return try gallery.downloads.save(url, name: item.name)
    }

    private func run(_ operation: @escaping @MainActor () async throws -> Void) {
        guard work == nil else { return }
        work = Task {
            defer { if !Task.isCancelled { work = nil } }
            do {
                try await operation()
            } catch {
                if !Task.isCancelled { present(error.localizedDescription) }
            }
        }
    }

    private func present(_ text: String) {
        guard !Task.isCancelled else { return }
        message = text
        showMessage = true
    }

    private static func image(from data: Data) throws -> UIImage {
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: 3000
        ]
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else {
            throw TendiesEditorError.unsupportedImage
        }
        return UIImage(cgImage: image)
    }
}

struct SystemWallpaperGuideView: View {
    var body: some View {
        List {
            if #available(iOS 16.0, *) {
                Section(L("Удаление установленных обоев")) {
                    Text(L("Удерживайте экран блокировки. Найдите нужную пару по предпросмотру, смахните её вверх и подтвердите удаление."))
                }
                Section(L("Восстановление стандартных обоев")) {
                    Text(L("Сначала добавьте стандартную пару в Настройки → Обои → Добавить новые обои. Затем удалите нужные пользовательские пары по одной в галерее экрана блокировки."))
                    Text(L("Swiss Knife не может проверить системные резервные копии или восстановить коллекции автоматически. Если стандартной коллекции нет в iOS, сохраните текущие пары."))
                }
            } else {
                Text(L("Чтобы сменить обои, откройте Настройки → Обои."))
            }
        }
        .navigationTitle(L("Установленные обои iOS"))
        .navigationBarTitleDisplayMode(.inline)
    }
}
