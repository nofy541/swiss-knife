import PhotosUI
import SwiftUI
import UIKit

struct WalletCardView: View {
    @ObservedObject var mgr: SwissKnifeManager
    @StateObject private var model = WalletCardViewModel()
    @AppStorage("selectedExploitEngine") private var selectedExploitRaw: String = ExploitEngine.darkSword.rawValue

    private var selectedExploit: ExploitEngine {
        ExploitEngine(rawValue: selectedExploitRaw) ?? .darkSword
    }

    private var isSupported: Bool {
        selectedExploit.supports(.walletCard, sandboxReady: mgr.sbxready)
    }

    private var alertBinding: Binding<Bool> {
        Binding(
            get: { model.alertMessage != nil },
            set: { if !$0 { model.alertMessage = nil } }
        )
    }

    var body: some View {
        List {
            if !isSupported {
                Section {
                    ActionRowLabel(
                        title: "Раздел недоступен",
                        subtitle: L("Выберите движок hotd0g в настройках, чтобы менять изображения карт «Кошелька»."),
                        systemImage: "exclamationmark.triangle.fill",
                        tint: .orange
                    )
                }
            }

            if let error = model.errorText {
                Section {
                    VStack(alignment: .leading, spacing: 10) {
                        Text(error)
                            .font(.callout)
                            .foregroundColor(.secondary)
                        Button {
                            Task { await model.scan() }
                        } label: {
                            ActionRowLabel(
                                title: "Повторить попытку",
                                systemImage: "arrow.clockwise",
                                tint: .orange
                            )
                        }
                        .disabled(model.busy)
                    }
                    .padding(.vertical, 4)
                } header: {
                    Label(L("Нет подключения"), systemImage: "exclamationmark.triangle")
                        .foregroundColor(.orange)
                }
            }

            if !model.cards.isEmpty {
                Section {
                    ForEach(model.cards) { card in
                        NavigationLink {
                            WalletCardDetailView(cardID: card.id, model: model)
                        } label: {
                            WalletCardRowContent(card: card)
                        }
                    }
                } header: {
                    CustomSectionHeader(title: "Карты", icon: "creditcard")
                } footer: {
                    Text(L("Выберите карту, чтобы заменить её изображение или восстановить оригинал из резервной копии."))
                        .font(.footnote)
                        .foregroundColor(.secondary)
                }
            } else if model.errorText == nil {
                Section {
                    HStack(spacing: 10) {
                        Spacer()
                        ProgressView()
                        Text(L("Сканирование «Кошелька»…"))
                            .font(.subheadline)
                            .foregroundColor(.secondary)
                        Spacer()
                    }
                    .padding(.vertical, 12)
                }
            }
        }
        .listStyle(.insetGrouped)
        .navigationTitle(L("Карты кошелька"))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .navigationBarTrailing) {
                Button {
                    Task { await model.scan() }
                } label: {
                    Image(systemName: "arrow.clockwise")
                }
                .disabled(model.busy || !isSupported)
            }
        }
        .overlay {
            if model.busy {
                WalletCardBusyOverlay(title: model.busyTitle, log: model.log)
            }
        }
        .animation(.easeInOut(duration: 0.18), value: model.busy)
        .alert("Swiss Knife", isPresented: alertBinding) {
            Button(L("ОК")) { model.alertMessage = nil }
        } message: {
            Text(model.alertMessage ?? "")
        }
        .sheet(isPresented: $model.showInstruction) {
            PosterInstructionSheet(type: .walletCard) {
                _ = WalletCardLauncher.openWallet()
            }
        }
        .taskCompat {
            if isSupported && model.cards.isEmpty && model.errorText == nil {
                await model.scan()
            }
        }
    }
}

struct WalletCardDetailView: View {
    let cardID: String
    @ObservedObject var model: WalletCardViewModel

    @State private var showPicker = false
    @State private var pendingImage: UIImage?
    @State private var pickedImage: WalletCardPickedImage?
    @State private var pendingRestore: WalletCardBackupEntry?

    private var card: WalletCard? {
        model.cards.first { $0.id == cardID }
    }

    private var cardBackups: [WalletCardBackupEntry] {
        model.backups.filter { $0.cardID == cardID }
    }

    private var originalBackup: WalletCardBackupEntry? {
        cardBackups.last
    }

    private var restoreBinding: Binding<Bool> {
        Binding(
            get: { pendingRestore != nil },
            set: { if !$0 { pendingRestore = nil } }
        )
    }

    private var alertBinding: Binding<Bool> {
        Binding(
            get: { model.alertMessage != nil },
            set: { if !$0 { model.alertMessage = nil } }
        )
    }

    var body: some View {
        List {
            if let card {
                Section {
                    ZStack {
                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                            .fill(Color(uiColor: .secondarySystemFill))
                        if let data = card.thumbnailPNG, let image = UIImage(data: data) {
                            Image(uiImage: image)
                                .resizable()
                                .scaledToFill()
                        } else {
                            Image(systemName: "creditcard")
                                .font(.system(size: 40, weight: .light))
                                .foregroundColor(.secondary)
                        }
                    }
                    .aspectRatio(1536.0 / 969.0, contentMode: .fit)
                    .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                            .strokeBorder(Color.primary.opacity(0.08), lineWidth: 1)
                    )
                    .listRowInsets(EdgeInsets())
                    .listRowBackground(Color.clear)
                }

                Section {
                    Button {
                        showPicker = true
                    } label: {
                        ActionRowLabel(
                            title: "Изменить изображение карты",
                            subtitle: L("Выберите новое изображение из приложения «Фото»"),
                            systemImage: "photo.on.rectangle",
                            tint: .blue
                        )
                    }
                    .disabled(model.busy)

                    if let original = originalBackup {
                        Button(role: .destructive) {
                            pendingRestore = original
                        } label: {
                            ActionRowLabel(
                                title: "Восстановить исходное изображение",
                                subtitle: L("Вернуть оригинал из самой ранней резервной копии"),
                                systemImage: "arrow.uturn.backward",
                                tint: .red,
                                titleColor: .red
                            )
                        }
                        .disabled(model.busy)
                    }
                }

                Section(header: CustomSectionHeader(title: "Информация о карте", icon: "info.circle")) {
                    infoRow(L("Название"), value: card.displayName)
                    if !card.subtitle.isEmpty {
                        infoRow(L("Подзаголовок"), value: card.subtitle)
                    }
                    if !card.passType.isEmpty {
                        infoRow(L("Тип"), value: card.passType)
                    }
                    infoRow(L("Резервные копии"), value: "\(cardBackups.count)")
                }

                if cardBackups.count > 1 {
                    Section(header: CustomSectionHeader(title: "История резервных копий", icon: "clock.arrow.circlepath")) {
                        ForEach(cardBackups) { entry in
                            Button {
                                pendingRestore = entry
                            } label: {
                                backupRow(entry)
                            }
                            .disabled(model.busy)
                        }
                    }
                }

                if card.organization.contains("Apple") {
                    Section {
                        Label(
                            L("Apple Card и Apple Cash отрисовываются в реальном времени через Metal и не имеют статичного изображения, поэтому замена не отобразится."),
                            systemImage: "exclamationmark.circle"
                        )
                        .font(.footnote)
                        .foregroundColor(.secondary)
                    }
                }
            } else {
                Section {
                    ActionRowLabel(
                        title: "Карта не найдена",
                        systemImage: "exclamationmark.triangle.fill",
                        tint: .orange
                    )
                }
            }
        }
        .listStyle(.insetGrouped)
        .navigationTitle(card?.displayName ?? L("Карта"))
        .navigationBarTitleDisplayMode(.inline)
        .sheet(isPresented: $showPicker, onDismiss: {
            if let image = pendingImage {
                pendingImage = nil
                pickedImage = WalletCardPickedImage(image: image)
            }
        }) {
            WalletCardPhotoPicker(isPresented: $showPicker) { image in
                pendingImage = image
            }
        }
        .sheet(item: $pickedImage) { payload in
            if let card {
                WalletCardCropView(card: card, image: payload.image) { png in
                    Task { await model.apply(pngData: png, to: card) }
                }
            }
        }
        .alert(L("Восстановить эту резервную копию?"), isPresented: restoreBinding) {
            Button(L("Восстановить"), role: .destructive) {
                if let entry = pendingRestore {
                    pendingRestore = nil
                    Task { await model.restore(entry) }
                }
            }
            Button(L("Отмена"), role: .cancel) {
                pendingRestore = nil
            }
        } message: {
            if let entry = pendingRestore {
                Text(entry.cardName)
            }
        }
        .overlay {
            if model.busy {
                WalletCardBusyOverlay(title: model.busyTitle, log: model.log)
            }
        }
        .animation(.easeInOut(duration: 0.18), value: model.busy)
        .background(
            Color.clear.alert("Swiss Knife", isPresented: alertBinding) {
                Button(L("ОК")) { model.alertMessage = nil }
            } message: {
                Text(model.alertMessage ?? "")
            }
        )
    }

    private func infoRow(_ title: String, value: String) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Text(title)
                .foregroundColor(.primary)
            Spacer(minLength: 12)
            Text(value)
                .foregroundColor(.secondary)
                .multilineTextAlignment(.trailing)
        }
    }

    private func backupRow(_ entry: WalletCardBackupEntry) -> some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text(entry.createdAt, style: .date)
                    .font(.subheadline)
                    .foregroundColor(.primary)
                Text(entry.createdAt, style: .time)
                    .font(.caption)
                    .foregroundColor(.secondary)
            }
            Spacer()
            Text(L("Восстановить"))
                .font(.subheadline)
                .foregroundColor(.blue)
        }
    }
}

struct WalletCardRowContent: View {
    let card: WalletCard

    var body: some View {
        HStack(spacing: 14) {
            WalletCardThumbnail(data: card.thumbnailPNG)
            VStack(alignment: .leading, spacing: 3) {
                Text(card.displayName)
                    .font(.body.weight(.medium))
                    .foregroundColor(.primary)
                    .lineLimit(1)
                let sub = card.subtitle.isEmpty ? card.passType : card.subtitle
                if !sub.isEmpty {
                    Text(sub)
                        .font(.caption)
                        .foregroundColor(.secondary)
                        .lineLimit(1)
                }
            }
            Spacer(minLength: 8)
        }
        .padding(.vertical, 6)
    }
}

struct WalletCardThumbnail: View {
    let data: Data?

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(Color(uiColor: .secondarySystemFill))
            if let data, let image = UIImage(data: data) {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFill()
            } else {
                Image(systemName: "creditcard")
                    .font(.system(size: 20, weight: .light))
                    .foregroundColor(.secondary)
            }
        }
        .frame(width: 100, height: 63)
        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.08), lineWidth: 1)
        )
    }
}

// MARK: - Interactive crop & write

struct WalletCardCropView: View {
    let card: WalletCard
    let image: UIImage
    let onApply: (Data) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var normalized: UIImage?
    @State private var zoom: CGFloat = 1.0
    @State private var lastZoom: CGFloat = 1.0
    @State private var offset: CGSize = .zero
    @State private var lastOffset: CGSize = .zero
    @State private var viewportSize: CGSize = .zero
    @State private var isInteracting = false
    @State private var rendering = false

    private let minZoom: CGFloat = 1.0
    private let maxZoom: CGFloat = 5.0
    private let cardAspect: CGFloat = 1536.0 / 969.0

    var body: some View {
        NavigationView {
            List {
                Section {
                    GeometryReader { geo in
                        let vp = geo.size
                        ZStack {
                            Color(uiColor: .secondarySystemBackground)
                            if let img = normalized {
                                let base = max(vp.width / img.size.width, vp.height / img.size.height)
                                let w = img.size.width * base * zoom
                                let h = img.size.height * base * zoom
                                Image(uiImage: img)
                                    .resizable()
                                    .frame(width: w, height: h)
                                    .offset(offset)
                            } else {
                                ProgressView()
                            }

                            if isInteracting {
                                WalletCardCropGridOverlay()
                            }
                        }
                        .frame(width: vp.width, height: vp.height)
                        .clipped()
                        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 14, style: .continuous)
                                .strokeBorder(Color.primary.opacity(isInteracting ? 0.35 : 0.12), lineWidth: 1)
                        )
                        .contentShape(Rectangle())
                        .gesture(
                            DragGesture(minimumDistance: 0)
                                .onChanged { value in
                                    isInteracting = true
                                    let candidate = CGSize(
                                        width: lastOffset.width + value.translation.width,
                                        height: lastOffset.height + value.translation.height
                                    )
                                    offset = clampedOffset(candidate, zoom: zoom, viewport: vp)
                                }
                                .onEnded { _ in
                                    lastOffset = offset
                                    isInteracting = false
                                }
                        )
                        .simultaneousGesture(
                            MagnificationGesture()
                                .onChanged { value in
                                    isInteracting = true
                                    let nextZoom = min(maxZoom, max(minZoom, lastZoom * value))
                                    zoom = nextZoom
                                    offset = clampedOffset(offset, zoom: nextZoom, viewport: vp)
                                }
                                .onEnded { _ in
                                    lastZoom = zoom
                                    lastOffset = offset
                                    isInteracting = false
                                }
                        )
                        .onAppear {
                            resizeViewport(to: vp)
                        }
                        .compatibleOnChange(of: geo.size) { _, newValue in
                            resizeViewport(to: newValue)
                        }
                    }
                    .aspectRatio(cardAspect, contentMode: .fit)
                    .listRowInsets(EdgeInsets())
                    .listRowBackground(Color.clear)
                } footer: {
                    Text(L("Перетаскивайте для перемещения и сжимайте двумя пальцами для масштабирования."))
                }

                Section {
                    HStack {
                        Text(L("Масштаб"))
                        Slider(value: Binding(
                            get: { zoom },
                            set: { next in
                                zoom = next
                                lastZoom = next
                                offset = clampedOffset(offset, zoom: next, viewport: viewportSize)
                                lastOffset = offset
                            }
                        ), in: minZoom...maxZoom)
                        Text(String(format: "%.1f×", zoom))
                            .font(.caption.monospacedDigit())
                            .foregroundColor(.secondary)
                            .frame(width: 36, alignment: .trailing)
                    }

                    if zoom > 1.001 || offset != .zero {
                        Button {
                            withAnimation(.easeOut(duration: 0.2)) {
                                zoom = 1.0
                                lastZoom = 1.0
                                offset = .zero
                                lastOffset = .zero
                            }
                        } label: {
                            ActionRowLabel(
                                title: "Сбросить кадрирование",
                                systemImage: "arrow.counterclockwise",
                                tint: .orange
                            )
                        }
                    }

                    HStack {
                        Text(L("Карта"))
                        Spacer()
                        Text(card.displayName)
                            .foregroundColor(.secondary)
                    }

                    HStack {
                        Text(L("Результат"))
                        Spacer()
                        Text("1536×969 · PNG / PDF")
                            .foregroundColor(.secondary)
                    }
                }

                if card.organization.contains("Apple") {
                    Section {
                        Label(
                            L("Apple Card и Apple Cash отрисовываются в реальном времени через Metal и не имеют статичного изображения, поэтому замена не отобразится."),
                            systemImage: "exclamationmark.circle"
                        )
                        .font(.footnote)
                        .foregroundColor(.secondary)
                    }
                }
            }
            .listStyle(.insetGrouped)
            .navigationTitle(L("Кадрирование и предпросмотр"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    Button(L("Отмена")) { dismiss() }
                }
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button(L("Записать")) {
                        guard let img = normalized, !rendering else { return }
                        rendering = true
                        let z = zoom
                        let off = offset
                        let vp = viewportSize
                        Task {
                            let png = await Task.detached(priority: .userInitiated) {
                                WalletCardRenderer.cropAndRender(
                                    img,
                                    zoom: z,
                                    offset: off,
                                    viewportSize: vp,
                                    outputSize: WalletCardRenderer.cardSize
                                )
                            }.value
                            rendering = false
                            if let png {
                                onApply(png)
                                dismiss()
                            }
                        }
                    }
                    .font(.body.weight(.semibold))
                    .disabled(normalized == nil || rendering)
                }
            }
        }
        .navigationViewStyle(.stack)
        .task {
            let prep = await Task.detached(priority: .userInitiated) {
                WalletCardRenderer.normalize(image)
            }.value
            normalized = prep
        }
    }

    private func resizeViewport(to size: CGSize) {
        guard size.width > 0, size.height > 0 else { return }
        let previous = viewportSize
        viewportSize = size
        guard previous.width > 0, previous.height > 0 else { return }
        let scaled = CGSize(
            width: offset.width * size.width / previous.width,
            height: offset.height * size.height / previous.height
        )
        offset = clampedOffset(scaled, zoom: zoom, viewport: size)
        lastOffset = offset
    }

    private func clampedOffset(_ proposed: CGSize, zoom: CGFloat, viewport: CGSize) -> CGSize {
        guard let img = normalized,
              img.size.width > 0, img.size.height > 0,
              viewport.width > 0, viewport.height > 0 else { return .zero }
        let base = max(viewport.width / img.size.width, viewport.height / img.size.height)
        let displayedW = img.size.width * base * zoom
        let displayedH = img.size.height * base * zoom
        let maxX = max(0, (displayedW - viewport.width) / 2)
        let maxY = max(0, (displayedH - viewport.height) / 2)
        return CGSize(
            width: min(maxX, max(-maxX, proposed.width)),
            height: min(maxY, max(-maxY, proposed.height))
        )
    }
}

private struct WalletCardCropGridOverlay: View {
    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width
            let h = geo.size.height
            Path { path in
                for i in 1...2 {
                    let x = w * CGFloat(i) / 3
                    path.move(to: CGPoint(x: x, y: 0))
                    path.addLine(to: CGPoint(x: x, y: h))
                    let y = h * CGFloat(i) / 3
                    path.move(to: CGPoint(x: 0, y: y))
                    path.addLine(to: CGPoint(x: w, y: y))
                }
            }
            .stroke(Color.white.opacity(0.45), lineWidth: 0.75)
        }
        .allowsHitTesting(false)
    }
}

// MARK: - Busy overlay

struct WalletCardBusyOverlay: View {
    let title: String
    let log: [String]

    var body: some View {
        ZStack {
            Color.black.opacity(0.35).ignoresSafeArea()
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 10) {
                    ProgressView()
                    Text(title)
                        .font(.subheadline.weight(.medium))
                }
                if !log.isEmpty {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 3) {
                            ForEach(Array(log.enumerated()), id: \.offset) { _, line in
                                Text(line)
                                    .font(.caption2.monospaced())
                                    .foregroundColor(.secondary)
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .frame(maxHeight: 150)
                }
            }
            .padding(18)
            .frame(maxWidth: 300, alignment: .leading)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .padding(.horizontal, 16)
        }
    }
}

// MARK: - Photo picker

private struct WalletCardPickedImage: Identifiable {
    let id = UUID()
    let image: UIImage
}

private struct WalletCardPhotoPicker: UIViewControllerRepresentable {
    @Binding var isPresented: Bool
    let onPick: (UIImage) -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(self)
    }

    func makeUIViewController(context: Context) -> PHPickerViewController {
        var configuration = PHPickerConfiguration()
        configuration.filter = .images
        configuration.selectionLimit = 1
        let picker = PHPickerViewController(configuration: configuration)
        picker.delegate = context.coordinator
        return picker
    }

    func updateUIViewController(_ uiViewController: PHPickerViewController, context: Context) {}

    final class Coordinator: NSObject, PHPickerViewControllerDelegate {
        private let parent: WalletCardPhotoPicker

        init(_ parent: WalletCardPhotoPicker) {
            self.parent = parent
        }

        func picker(_ picker: PHPickerViewController, didFinishPicking results: [PHPickerResult]) {
            guard let provider = results.first?.itemProvider,
                  provider.canLoadObject(ofClass: UIImage.self) else {
                parent.isPresented = false
                return
            }
            provider.loadObject(ofClass: UIImage.self) { object, _ in
                DispatchQueue.main.async {
                    if let image = object as? UIImage {
                        self.parent.onPick(image)
                    }
                    self.parent.isPresented = false
                }
            }
        }
    }
}
