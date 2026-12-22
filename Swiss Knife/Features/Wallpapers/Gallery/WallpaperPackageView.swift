import ImageIO
import SwiftUI
import UIKit

struct WallpaperPackageView: View {
    enum Source {
        case catalog(WallpaperGalleryItem)
        case download(WallpaperDownload)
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

    @Environment(\.dismiss) private var dismiss
    @State private var work: Task<Void, Never>?
    @State private var photos: [Photo] = []
    @State private var photoToShare: Photo?
    @State private var message: String?
    @State private var showMessage = false
    @State private var confirmInstall = false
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
                        } else {
                            Image(systemName: "photo")
                                .font(.largeTitle)
                                .foregroundStyle(.tertiary)
                            CatalogThumbnailImage(url: previewURL)
                        }
                    }
                    .frame(width: geometry.size.width, height: geometry.size.height)
                    .clipped()
                    .accessibilityHidden(true)
                }

                ScrollView {
                    VStack(alignment: .leading, spacing: 12) {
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
                            Button(L("Экспорт фото")) { preparePhotos() }
                                .buttonStyle(.bordered)
                                .disabled(!canOpenPackage)
                        } else {
                            ForEach(photos) { photo in
                                Button(L("Поделиться фото · %@", photo.screen.title)) { photoToShare = photo }
                                    .buttonStyle(.bordered)
                            }
                            Text(L("В меню «Поделиться» выберите «Сохранить изображение», затем откройте Настройки → Обои → Добавить новые обои → Фото."))
                                .font(.footnote)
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
        }
    }

    private var canOpenPackage: Bool {
        if case .catalog(let item) = source { return gallery.downloadURL(for: item) != nil }
        return true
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
            present(L("Пакет сохранён в разделе «Скачанные .tendies»."))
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
        try await TendiesExporter.validateDownload(at: url)
        try Task.checkCancellation()
        let saved = try gallery.downloads.save(url, name: item.name)
        try? FileManager.default.removeItem(at: url)
        return saved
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

struct WallpaperDownloadsView: View {
    private let store = WallpaperGalleryManager.shared.downloads
    @State private var files: [WallpaperDownload] = []
    @State private var previewItem: WallpaperDownload?
    @State private var pendingRemoval: WallpaperDownload?
    @State private var confirmingRemoval = false
    @State private var error: String?
    @State private var showError = false

    var body: some View {
        List {
            if files.isEmpty && error == nil {
                Text(L("Скачанных пакетов пока нет."))
                    .foregroundStyle(.secondary)
            }
            ForEach(files) { file in
                HStack {
                    Button { previewItem = file } label: {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(file.name)
                            HStack {
                                Text(file.fileLabel).font(.system(.caption, design: .monospaced))
                                if let date = file.date {
                                    Text(date, format: .dateTime.day().month().year().hour().minute().second())
                                }
                            }
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.borderless)
                    Button(role: .destructive) {
                        pendingRemoval = file
                        confirmingRemoval = true
                    } label: {
                        Image(systemName: "trash")
                    }
                    .buttonStyle(.borderless)
                    .accessibilityLabel(L("Удалить загрузку %@", file.name))
                }
            }
        }
        .navigationTitle(L("Скачанные .tendies"))
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { reload() }
        .refreshable { reload() }
        .fullScreenCover(item: $previewItem, onDismiss: reload) { file in
            WallpaperPackageView(title: file.name, previewURL: nil, source: .download(file))
        }
        .alert(L("Удалить загрузку?"), isPresented: $confirmingRemoval, presenting: pendingRemoval) { file in
            Button(L("Удалить"), role: .destructive) {
                pendingRemoval = nil
                do {
                    try store.remove(file)
                    reload()
                } catch {
                    present(error)
                }
            }
            Button(L("Отмена"), role: .cancel) { pendingRemoval = nil }
        } message: { file in
            Text(L("Будет удалён скачанный файл «%@». Установленные обои сохранятся.", "\(file.name) · \(file.fileLabel)"))
        }
        .alert(L("Скачанные .tendies"), isPresented: $showError) {
            Button(L("Понятно"), role: .cancel) {}
        } message: {
            Text(error ?? "")
        }
    }

    private func reload() {
        do {
            files = try store.list()
            error = nil
        } catch {
            present(error)
        }
    }

    private func present(_ failure: Error) {
        error = failure.localizedDescription
        showError = true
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
