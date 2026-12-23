import Foundation
import ImageIO
import PassKit
import PhotosUI
import SwiftUI
import UIKit
import UniformTypeIdentifiers

struct WalletPhotoView: View {
    private let store = WalletPhotoStore(url: FileManager.default
        .urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("WalletPhotoProject.json"))
    @State private var project: WalletPhotoProject?
    @State private var draft: PickedPhoto?
    @State private var pendingPhoto: PickedPhoto?
    @State private var picking = false
    @State private var deleting = false
    @State private var exporting = false
    @State private var importing = false
    @State private var document: WalletPhotoExport?
    @State private var presentation: PassPresentation?
    @State private var completedPresentation: PassPresentation?
    @State private var pickerFailure: Error?
    @State private var failure: Failure?
    @State private var issuer: WalletPhotoIdentity?
    @State private var showIssuer = false
    @State private var issuerLoadError: String?
    @State private var signing = false
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        List {
            Section {
                if let data = project?.preview, let image = UIImage(data: data) {
                    Image(uiImage: image)
                        .resizable()
                        .scaledToFit()
                        .frame(maxWidth: 240)
                        .clipShape(RoundedRectangle(cornerRadius: 16))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 8)
                        .accessibilityLabel(L("Предпросмотр фотокарты"))
                } else {
                    CatalogEmptyView(systemImage: "photo.on.rectangle", message: L("Выберите фото для собственного оформления."))
                }
                Button {
                    picking = true
                } label: {
                    Label(project?.artwork == nil ? L("Выбрать фото") : L("Сменить фото"), systemImage: "photo")
                }
                .disabled(project == nil || signing)
                if project?.artwork != nil {
                    Button(role: .destructive) { deleting = true } label: {
                        Label(L("Удалить оформление"), systemImage: "trash")
                    }
                    .disabled(signing)
                }
            } header: {
                Text(L("Локальное оформление"))
            } footer: {
                if project?.artwork != nil {
                    if project?.hasPosterArtwork == false {
                        Text(L("Прежнее оформление сохранено. Выберите исходное фото снова, чтобы подготовить формат для Wallet."))
                    } else {
                        Text(L("Чтобы изменить кадрирование, выберите исходное фото снова."))
                    }
                }
            }

            Section {
                if supportsPoster {
                    if let issuerLoadError {
                        Label(issuerLoadError, systemImage: "exclamationmark.triangle")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                    Button { showIssuer = true } label: {
                        Label(issuer == nil ? L("Настроить эмитента") : L("Данные эмитента и сертификат"),
                              systemImage: "person.crop.rectangle")
                    }
                    .disabled(signing)

                    if let issuer {
                        if issuer.expiration <= Date() {
                            Text(L("Сертификат истёк. Удалите его и настройте новый сертификат того же Pass Type ID."))
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                        } else if project?.hasPosterArtwork == true {
                            HStack {
                                WalletPhotoAddButton(enabled: !signing, action: signOnDevice)
                                    .fixedSize(horizontal: true, vertical: false)
                                    .frame(minHeight: 44)
                                if signing { ProgressView() }
                            }
                        }
                    }
                }
                Button(action: export) {
                    Label(L("Экспорт проекта для эмитента"), systemImage: "square.and.arrow.up")
                }
                .disabled(project?.hasPosterArtwork != true || signing)
                Button { importing = true } label: {
                    Label(L("Открыть подписанный .pkpass"), systemImage: "wallet.pass")
                }
                .disabled(project?.hasPosterArtwork != true || !supportsPoster || signing)
            } header: {
                Text(L("Добавление в Apple Wallet"))
            } footer: {
                VStack(alignment: .leading, spacing: 6) {
                    if supportsPoster && issuer == nil {
                        Text(L("Сертификат Pass Type ID ещё не настроен. Нажмите «Настроить эмитента», чтобы импортировать свой .p12 локально."))
                    }
                    if !supportsPoster {
                        Text(L("Добавление фотопропуска доступно на iOS 27 или новее."))
                    }
                    Text(L("Настройте свой сертификат, чтобы подписывать фотопропуск на iPhone. Экспорт ZIP и импорт готового .pkpass доступны для подписи на компьютере."))
                    Text(L("Для подписи нужен сертификат Pass Type ID эмитента и реальное назначение пропуска. Полноформатное фото в Wallet доступно с iOS 27."))
                }
            }
        }
        .listStyle(.insetGrouped)
        .navigationTitle(L("Фотокарта Wallet"))
        .navigationBarTitleDisplayMode(.inline)
        .task(id: scenePhase) {
            guard scenePhase == .active else { return }
            if project == nil {
                do { project = try store.load() } catch { present(error) }
            }
            if supportsPoster {
                do {
                    issuer = try await WalletPhotoIdentityStore.shared.profile()
                    issuerLoadError = nil
                } catch {
                    issuer = nil
                    issuerLoadError = walletPhotoSigningMessage(error)
                }
            }
        }
        .sheet(isPresented: $picking, onDismiss: {
            draft = pendingPhoto
            pendingPhoto = nil
            if let pickerFailure {
                self.pickerFailure = nil
                present(pickerFailure)
            }
        }) {
            WalletPhotoPicker { result in
                switch result {
                case .success(let photo): pendingPhoto = photo
                case .failure(let error): pickerFailure = error
                }
                picking = false
            }
        }
        .sheet(item: $draft) { photo in
            WalletPhotoCropView(image: photo.image) { artwork in
                saveArtwork(artwork)
            }
        }
        .sheet(isPresented: $showIssuer) {
            WalletPhotoIssuerView(profile: issuer, expectedPassType: project?.issuerPassType,
                                  hasArtwork: project?.hasPosterArtwork == true) {
                issuer = $0
                issuerLoadError = nil
            }
        }
        .sheet(item: $presentation, onDismiss: {
            if let completedPresentation {
                self.completedPresentation = nil
                finishAdding(completedPresentation)
            }
        }) { pass in
            WalletPhotoPassSheet(controller: pass.controller) {
                completedPresentation = pass
                presentation = nil
            }
        }
        .fileExporter(isPresented: $exporting, document: document, contentType: .zip,
                      defaultFilename: project.map { "SwissKnife-WalletPhoto-\($0.serial)" }) { result in
            document = nil
            if case .failure(let error) = result { present(error) }
        }
        .fileImporter(isPresented: $importing, allowedContentTypes: [UTType(filenameExtension: "pkpass") ?? .data]) { result in
            do { try importPass(at: result.get()) } catch { present(error) }
        }
        .alert(L("Удалить локальное оформление?"), isPresented: $deleting) {
            Button(L("Удалить"), role: .destructive) { _ = saveArtwork(nil) }
            Button(L("Отмена"), role: .cancel) {}
        } message: {
            Text(L("Фото будет удалено из Swiss Knife. Номер проекта, экспортированные файлы и пропуск в Wallet сохранятся."))
        }
        .alert(item: $failure) { failure in
            Alert(title: Text(L("Фотокарта Wallet")), message: Text(failure.message), dismissButton: .default(Text(L("Понятно"))))
        }
    }

    private var supportsPoster: Bool {
        if #available(iOS 27.0, *) { return PKAddPassesViewController.canAddPasses() }
        return false
    }

    private func export() {
        guard let project else { return }
        do {
            document = try WalletPhotoExport(data: project.export())
            exporting = true
        } catch { present(error) }
    }

    private func saveArtwork(_ artwork: [String: Data]?) -> Bool {
        guard var next = project else { return false }
        next.artwork = artwork
        do {
            try store.save(next)
            project = next
            return true
        } catch {
            present(error)
            return false
        }
    }

    private func importPass(at url: URL) throws {
        guard supportsPoster, project != nil else { throw Failure(L("На этом устройстве добавление фотопропуска недоступно.")) }
        let accessed = url.startAccessingSecurityScopedResource()
        defer { if accessed { url.stopAccessingSecurityScopedResource() } }
        let values = try url.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey, .isSymbolicLinkKey])
        guard url.pathExtension.lowercased() == "pkpass", values.isRegularFile == true, values.isSymbolicLink != true,
              let size = values.fileSize, size > 0, size <= WalletPhotoProject.passSizeLimit else {
            throw Failure(L("Выберите действительный подписанный файл .pkpass."))
        }
        try presentPass(Data(contentsOf: url))
    }

    private func signOnDevice() {
        guard !signing, let project, let artwork = project.artwork?["artwork@3x.png"], let image = UIImage(data: artwork) else { return }
        signing = true
        Task {
            defer { signing = false }
            do {
                let icons = Self.makeIcons(from: image)
                let data = try await WalletPhotoIdentityStore.shared.sign(project: project, icons: icons)
                guard !Task.isCancelled else { return }
                try presentPass(data)
            } catch let error as WalletPhotoSigningError {
                failure = Failure(walletPhotoSigningMessage(error))
            } catch { present(error) }
        }
    }

    private func presentPass(_ data: Data) throws {
        guard supportsPoster, let project else { throw Failure(L("На этом устройстве добавление фотопропуска недоступно.")) }
        let type = try project.passType(in: data)
        let pass: PKPass
        do { pass = try PKPass(data: data) }
        catch { throw Failure(L("Wallet отклонил пакет. Проверьте подпись и сертификат эмитента.")) }
        guard pass.serialNumber == project.serial, pass.passTypeIdentifier == type,
              let controller = PKAddPassesViewController(pass: pass) else {
            throw Failure(L("Не удалось открыть системный экран добавления пропуска."))
        }
        presentation = PassPresentation(controller: controller, pass: pass,
                                        alreadyPresent: PKPassLibrary().containsPass(pass))
    }

    private static func makeIcons(from image: UIImage) -> [String: Data] {
        let size = CGSize(width: 38, height: 38)
        let factor = max(size.width / image.size.width, size.height / image.size.height)
        let displayed = CGSize(width: image.size.width * factor, height: image.size.height * factor)
        let rectangle = CGRect(x: (size.width - displayed.width) / 2, y: (size.height - displayed.height) / 2,
                               width: displayed.width, height: displayed.height)
        return Dictionary(uniqueKeysWithValues: WalletPhotoSignedPass.icons.enumerated().map { index, name in
            let format = UIGraphicsImageRendererFormat()
            format.scale = CGFloat(index + 1)
            format.opaque = true
            let data = UIGraphicsImageRenderer(size: size, format: format).pngData { _ in image.draw(in: rectangle) }
            return (name, data)
        })
    }

    private func finishAdding(_ presentation: PassPresentation) {
        guard !presentation.alreadyPresent, var next = project, next.issuerPassType == nil,
              presentation.pass.serialNumber == next.serial,
              PKPassLibrary().containsPass(presentation.pass) else { return }
        next.issuerPassType = presentation.pass.passTypeIdentifier
        do {
            try store.save(next)
            project = next
        } catch { present(error) }
    }

    private func present(_ error: Error) {
        switch error {
        case let error as Failure:
            failure = error
        case WalletPhotoProject.ValidationError.issuer:
            failure = Failure(L("Для перевыпуска используйте прежний Pass Type ID."))
        case WalletPhotoProject.ValidationError.artwork:
            failure = Failure(L("Фотография в пропуске отличается от сохранённой. Экспортируйте и подпишите текущий проект."))
        case WalletPhotoProject.ValidationError.invalid:
            failure = Failure(L("Этот .pkpass не соответствует вашему проекту фотокарты."))
        default:
            failure = Failure(error.localizedDescription)
        }
    }

    private struct PassPresentation: Identifiable {
        let id = UUID()
        let controller: PKAddPassesViewController
        let pass: PKPass
        let alreadyPresent: Bool
    }

    private struct Failure: Identifiable, LocalizedError {
        let id = UUID()
        let message: String
        var errorDescription: String? { message }
        init(_ message: String) { self.message = message }
    }
}

private struct WalletPhotoAddButton: UIViewRepresentable {
    let enabled: Bool
    let action: () -> Void

    func makeCoordinator() -> Coordinator { Coordinator(action: action) }

    func makeUIView(context: Context) -> PKAddPassButton {
        let button = PKAddPassButton(addPassButtonStyle: .black)
        let coordinator = context.coordinator
        button.addAction(UIAction { _ in coordinator.action() }, for: .touchUpInside)
        button.accessibilityLabel = L("Добавить в Wallet")
        return button
    }

    func updateUIView(_ button: PKAddPassButton, context: Context) {
        context.coordinator.action = action
        button.isEnabled = enabled
    }

    final class Coordinator {
        var action: () -> Void

        init(action: @escaping () -> Void) { self.action = action }
    }
}

nonisolated private struct WalletPhotoExport: FileDocument {
    static var readableContentTypes: [UTType] { [.zip] }
    let data: Data

    init(data: Data) { self.data = data }

    init(configuration: ReadConfiguration) throws {
        guard let data = configuration.file.regularFileContents else { throw CocoaError(.fileReadCorruptFile) }
        self.data = data
    }

    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: data)
    }
}

private struct WalletPhotoPassSheet: UIViewControllerRepresentable {
    let controller: PKAddPassesViewController
    let onFinish: () -> Void

    func makeCoordinator() -> Coordinator { Coordinator(onFinish: onFinish) }

    func makeUIViewController(context: Context) -> PKAddPassesViewController {
        controller.delegate = context.coordinator
        return controller
    }

    func updateUIViewController(_ controller: PKAddPassesViewController, context: Context) {}

    final class Coordinator: NSObject, PKAddPassesViewControllerDelegate {
        let onFinish: () -> Void
        init(onFinish: @escaping () -> Void) { self.onFinish = onFinish }
        func addPassesViewControllerDidFinish(_ controller: PKAddPassesViewController) { onFinish() }
    }
}

private struct PickedPhoto: Identifiable {
    let id = UUID()
    let image: UIImage
}

private struct WalletPhotoPicker: UIViewControllerRepresentable {
    let onFinish: (Result<PickedPhoto?, Error>) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(onFinish: onFinish) }

    func makeUIViewController(context: Context) -> PHPickerViewController {
        var configuration = PHPickerConfiguration()
        configuration.filter = .images
        configuration.selectionLimit = 1
        let picker = PHPickerViewController(configuration: configuration)
        picker.delegate = context.coordinator
        return picker
    }

    func updateUIViewController(_ controller: PHPickerViewController, context: Context) {}

    final class Coordinator: NSObject, PHPickerViewControllerDelegate {
        let onFinish: (Result<PickedPhoto?, Error>) -> Void
        init(onFinish: @escaping (Result<PickedPhoto?, Error>) -> Void) { self.onFinish = onFinish }

        func picker(_ picker: PHPickerViewController, didFinishPicking results: [PHPickerResult]) {
            guard let provider = results.first?.itemProvider else { onFinish(.success(nil)); return }
            picker.view.isUserInteractionEnabled = false
            provider.loadFileRepresentation(forTypeIdentifier: UTType.image.identifier) { url, _ in
                let image = url.flatMap(Self.downsample)
                Task { @MainActor in
                    if let image { self.onFinish(.success(PickedPhoto(image: image))) }
                    else { self.onFinish(.failure(CocoaError(.fileReadCorruptFile))) }
                }
            }
        }

        nonisolated private static func downsample(_ url: URL) -> UIImage? {
            let options: [CFString: Any] = [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: 3600
            ]
            guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
                  let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return nil }
            return UIImage(cgImage: image)
        }
    }
}
