import PhotosUI
import SwiftUI
import UIKit
import UniformTypeIdentifiers

private struct TendiesPreviewApp: Identifiable {
    let id: Int
    let symbol: String
    let color: Color
}

/// Interactive wallpaper canvas shared by the inline editor preview and the full-screen preview.
struct TendiesPreviewCanvas: View {
    let image: UIImage?
    let layer: TendiesLayer
    let background: TendiesRGBColor
    let gradient: TendiesGradient?
    let screen: TendiesScreen
    let showInterface: Bool
    let isInteractionDisabled: Bool
    let cornerRadius: CGFloat
    let maxWidth: CGFloat
    let onGestureStart: () -> Void
    let onGestureEnd: () -> Void
    let onMove: (Double, Double) -> Void
    let onScale: (Double) -> Void
    let onReset: () -> Void

    @State private var dragOrigin: CGPoint?
    @State private var magnificationOrigin: Double?

    private static let previewApps: [TendiesPreviewApp] = [
        .init(id: 0, symbol: "message.fill", color: .green),
        .init(id: 1, symbol: "safari.fill", color: .blue),
        .init(id: 2, symbol: "envelope.fill", color: .blue),
        .init(id: 3, symbol: "music.note", color: .pink),
        .init(id: 4, symbol: "camera.fill", color: .gray),
        .init(id: 5, symbol: "photo.fill", color: .orange),
        .init(id: 6, symbol: "map.fill", color: .teal),
        .init(id: 7, symbol: "calendar", color: .red),
        .init(id: 8, symbol: "clock.fill", color: .black),
        .init(id: 9, symbol: "note.text", color: .yellow),
        .init(id: 10, symbol: "gearshape.fill", color: .gray),
        .init(id: 11, symbol: "phone.fill", color: .green),
        .init(id: 12, symbol: "play.tv.fill", color: .indigo),
        .init(id: 13, symbol: "book.fill", color: .orange),
        .init(id: 14, symbol: "mic.fill", color: .red),
        .init(id: 15, symbol: "folder.fill", color: .blue),
        .init(id: 16, symbol: "house.fill", color: .orange),
        .init(id: 17, symbol: "cart.fill", color: .blue),
        .init(id: 18, symbol: "creditcard.fill", color: .black),
        .init(id: 19, symbol: "heart.fill", color: .pink),
    ]

    private static let dockApps: [TendiesPreviewApp] = [
        .init(id: 0, symbol: "phone.fill", color: .green),
        .init(id: 1, symbol: "safari.fill", color: .blue),
        .init(id: 2, symbol: "message.fill", color: .green),
        .init(id: 3, symbol: "music.note", color: .pink),
    ]

    private var isInteracting: Bool {
        dragOrigin != nil || magnificationOrigin != nil
    }

    var body: some View {
        GeometryReader { geometry in
            let size = geometry.size
            ZStack {
                backgroundView
                if let image {
                    imageView(image: image, in: size)
                } else {
                    placeholder
                }
                if showInterface {
                    if screen == .lock {
                        lockChrome(in: size)
                    } else {
                        homeChrome(in: size)
                    }
                    statusBarOverlay(in: size)
                }
                if isInteracting {
                    gridOverlay
                    zoomBadge
                }
            }
            .frame(width: size.width, height: size.height)
            .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .strokeBorder(Color.primary.opacity(0.12), lineWidth: 1)
            )
            .contentShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
            .gesture(moveGesture(in: size))
            .simultaneousGesture(scaleGesture)
            .onTapGesture(count: 2) { if !isInteractionDisabled { onReset() } }
        }
        .aspectRatio(390 / 844, contentMode: .fit)
        .frame(maxWidth: maxWidth)
        .accessibilityLabel(L("Превью обоев. Двигайте изображение, меняйте масштаб щипком, два касания сбрасывают кадрирование."))
    }

    @ViewBuilder private var backgroundView: some View {
        if let gradient {
            let points = TendiesGradient.unitPoints(angle: gradient.angle)
            LinearGradient(
                colors: [Color(background.uiColor), Color(gradient.end.uiColor)],
                startPoint: UnitPoint(x: points.start.x, y: points.start.y),
                endPoint: UnitPoint(x: points.end.x, y: points.end.y)
            )
        } else {
            Color(background.uiColor)
        }
    }

    private func imageView(image: UIImage, in size: CGSize) -> some View {
        let widthRatio = size.width / image.size.width
        let heightRatio = size.height / image.size.height
        let base = layer.mode == .fill ? max(widthRatio, heightRatio) : min(widthRatio, heightRatio)
        let scale = base * layer.scale
        return Image(uiImage: image)
            .resizable()
            .interpolation(.high)
            .frame(width: image.size.width * scale, height: image.size.height * scale)
            .brightness(layer.brightness * 0.35)
            .blur(radius: layer.blur * size.width / 390)
            .scaleEffect(x: (layer.mirrored ?? false) ? -1 : 1, y: 1)
            .rotationEffect(.degrees(layer.rotation))
            .position(
                x: size.width / 2 + layer.offsetX * size.width,
                y: size.height / 2 + layer.offsetY * size.height
            )
            .allowsHitTesting(false)
    }

    private var placeholder: some View {
        VStack(spacing: 12) {
            Image(systemName: "photo.badge.plus")
                .font(.system(size: 38, weight: .medium))
                .foregroundStyle(.secondary)
            Text(L("Выберите изображение ниже"))
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 20)
        }
    }

    private var gridOverlay: some View {
        GeometryReader { geo in
            let w = geo.size.width
            let h = geo.size.height
            Path { path in
                for index in 1...2 {
                    let x = w * CGFloat(index) / 3
                    path.move(to: CGPoint(x: x, y: 0))
                    path.addLine(to: CGPoint(x: x, y: h))
                    let y = h * CGFloat(index) / 3
                    path.move(to: CGPoint(x: 0, y: y))
                    path.addLine(to: CGPoint(x: w, y: y))
                }
                path.move(to: CGPoint(x: w / 2, y: 0))
                path.addLine(to: CGPoint(x: w / 2, y: h))
                path.move(to: CGPoint(x: 0, y: h / 2))
                path.addLine(to: CGPoint(x: w, y: h / 2))
            }
            .stroke(Color.white.opacity(0.38), lineWidth: 0.7)
        }
        .allowsHitTesting(false)
    }

    private var zoomBadge: some View {
        VStack {
            HStack {
                Spacer()
                Text("\(Int((layer.scale * 100).rounded()))%")
                    .font(.caption2.weight(.semibold).monospacedDigit())
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(.ultraThinMaterial, in: Capsule())
            }
            .padding(10)
            Spacer()
        }
        .allowsHitTesting(false)
    }

    private func statusBarOverlay(in size: CGSize) -> some View {
        let scale = size.width / 390
        return ZStack(alignment: .top) {
            HStack {
                Text("9:41")
                    .font(.system(size: 15 * scale, weight: .semibold, design: .rounded))
                Spacer()
                HStack(spacing: 4 * scale) {
                    Image(systemName: "cellularbars")
                        .font(.system(size: 12 * scale, weight: .semibold))
                    Image(systemName: "wifi")
                        .font(.system(size: 12 * scale, weight: .semibold))
                    Image(systemName: "battery.100")
                        .font(.system(size: 16 * scale, weight: .regular))
                }
            }
            .foregroundStyle(.white)
            .shadow(color: .black.opacity(0.35), radius: 2, y: 1)
            .padding(.horizontal, 20 * scale)
            .padding(.top, 14 * scale)
            Capsule()
                .fill(Color.black)
                .frame(width: 92 * scale, height: 26 * scale)
                .padding(.top, 11 * scale)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .allowsHitTesting(false)
    }

    private func lockChrome(in size: CGSize) -> some View {
        let scale = size.width / 390
        return ZStack {
            VStack(spacing: 0) {
                Image(systemName: "lock.fill")
                    .font(.system(size: 13 * scale, weight: .semibold))
                    .padding(.bottom, 4 * scale)
                Text(Date.now, format: .dateTime.weekday(.wide).day().month(.wide))
                    .font(.system(size: 13 * scale, weight: .semibold, design: .rounded))
                Text("09:41")
                    .font(.system(size: 66 * scale, weight: .bold, design: .rounded))
                    .minimumScaleFactor(0.6)
                    .padding(.top, -2 * scale)
                HStack(spacing: 8 * scale) {
                    lockWidget(symbol: "thermometer.medium", title: "21°", scale: scale)
                    lockWidget(symbol: "calendar", title: L("Сегодня"), scale: scale)
                }
                .padding(.top, 10 * scale)
            }
            .foregroundStyle(.white)
            .shadow(color: .black.opacity(0.35), radius: 3, y: 1)
            .padding(.top, 46 * scale)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            VStack(spacing: 0) {
                Spacer()
                HStack {
                    Circle()
                        .fill(Color.black.opacity(0.35))
                        .frame(width: 44 * scale, height: 44 * scale)
                        .overlay(
                            Image(systemName: "flashlight.off.fill")
                                .font(.system(size: 16 * scale, weight: .semibold))
                                .foregroundStyle(.white)
                        )
                    Spacer()
                    Circle()
                        .fill(Color.black.opacity(0.35))
                        .frame(width: 44 * scale, height: 44 * scale)
                        .overlay(
                            Image(systemName: "camera.fill")
                                .font(.system(size: 16 * scale, weight: .semibold))
                                .foregroundStyle(.white)
                        )
                }
                .padding(.horizontal, 34 * scale)
                Capsule()
                    .fill(Color.white.opacity(0.88))
                    .frame(width: 128 * scale, height: 5 * scale)
                    .padding(.top, 16 * scale)
                    .padding(.bottom, 9 * scale)
            }
        }
        .allowsHitTesting(false)
    }

    private func lockWidget(symbol: String, title: String, scale: CGFloat) -> some View {
        HStack(spacing: 4 * scale) {
            Image(systemName: symbol)
                .font(.system(size: 10 * scale, weight: .semibold))
            Text(title)
                .font(.system(size: 10 * scale, weight: .semibold, design: .rounded))
                .lineLimit(1)
        }
        .foregroundStyle(.white)
        .padding(.horizontal, 8 * scale)
        .padding(.vertical, 5 * scale)
        .background(Color.black.opacity(0.28), in: Capsule())
    }

    private func homeChrome(in size: CGSize) -> some View {
        let scale = size.width / 390
        let columns = Array(repeating: GridItem(.flexible(), spacing: 14 * scale), count: 4)
        return ZStack {
            VStack(spacing: 0) {
                Spacer().frame(height: 58 * scale)
                LazyVGrid(columns: columns, spacing: 15 * scale) {
                    ForEach(Self.previewApps) { app in
                        RoundedRectangle(cornerRadius: 14 * scale, style: .continuous)
                            .fill(
                                LinearGradient(
                                    colors: [app.color.opacity(0.98), app.color.opacity(0.62)],
                                    startPoint: .topLeading,
                                    endPoint: .bottomTrailing
                                )
                            )
                            .aspectRatio(1, contentMode: .fit)
                            .overlay(
                                Image(systemName: app.symbol)
                                    .font(.system(size: 20 * scale, weight: .semibold))
                                    .foregroundStyle(.white)
                            )
                            .shadow(color: .black.opacity(0.14), radius: 2, y: 1)
                    }
                }
                .padding(.horizontal, 24 * scale)
                Spacer(minLength: 4 * scale)
                HStack(spacing: 5 * scale) {
                    ForEach(0..<3, id: \.self) { index in
                        Circle()
                            .fill(index == 0 ? Color.white : Color.white.opacity(0.42))
                            .frame(width: 5 * scale, height: 5 * scale)
                    }
                }
                HStack(spacing: 5 * scale) {
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: 11 * scale, weight: .semibold))
                    Text(L("Поиск"))
                        .font(.system(size: 11 * scale, weight: .medium))
                    Spacer()
                }
                .foregroundStyle(.white.opacity(0.92))
                .padding(.horizontal, 10 * scale)
                .frame(width: 138 * scale, height: 28 * scale)
                .background(Color.black.opacity(0.25), in: Capsule())
                .padding(.top, 6 * scale)
                HStack(spacing: 16 * scale) {
                    ForEach(Self.dockApps) { app in
                        RoundedRectangle(cornerRadius: 13 * scale, style: .continuous)
                            .fill(
                                LinearGradient(
                                    colors: [app.color.opacity(0.98), app.color.opacity(0.62)],
                                    startPoint: .topLeading,
                                    endPoint: .bottomTrailing
                                )
                            )
                            .frame(width: 48 * scale, height: 48 * scale)
                            .overlay(
                                Image(systemName: app.symbol)
                                    .font(.system(size: 19 * scale, weight: .semibold))
                                    .foregroundStyle(.white)
                            )
                    }
                }
                .padding(.horizontal, 14 * scale)
                .padding(.vertical, 10 * scale)
                .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 24 * scale, style: .continuous))
                .padding(.top, 8 * scale)
                Capsule()
                    .fill(Color.white.opacity(0.88))
                    .frame(width: 128 * scale, height: 5 * scale)
                    .padding(.top, 8 * scale)
                    .padding(.bottom, 9 * scale)
            }
        }
        .allowsHitTesting(false)
    }

    private func moveGesture(in size: CGSize) -> some Gesture {
        DragGesture(minimumDistance: 1)
            .onChanged { value in
                guard !isInteractionDisabled, size.width > 0, size.height > 0 else { return }
                if dragOrigin == nil {
                    onGestureStart()
                    dragOrigin = CGPoint(x: layer.offsetX, y: layer.offsetY)
                }
                guard let origin = dragOrigin else { return }
                onMove(
                    origin.x + value.translation.width / size.width,
                    origin.y + value.translation.height / size.height
                )
            }
            .onEnded { _ in
                dragOrigin = nil
                onGestureEnd()
            }
    }

    private var scaleGesture: some Gesture {
        MagnificationGesture()
            .onChanged { value in
                guard !isInteractionDisabled else { return }
                if magnificationOrigin == nil {
                    onGestureStart()
                    magnificationOrigin = layer.scale
                }
                onScale((magnificationOrigin ?? 1) * value)
            }
            .onEnded { _ in
                magnificationOrigin = nil
                onGestureEnd()
            }
    }
}

struct TendiesPreview: View {
    let image: UIImage?
    let layer: TendiesLayer
    let background: TendiesRGBColor
    let gradient: TendiesGradient?
    let screen: TendiesScreen
    let showInterface: Bool
    let isInteractionDisabled: Bool
    let onGestureStart: () -> Void
    let onGestureEnd: () -> Void
    let onMove: (Double, Double) -> Void
    let onScale: (Double) -> Void
    let onReset: () -> Void

    var body: some View {
        TendiesPreviewCanvas(
            image: image,
            layer: layer,
            background: background,
            gradient: gradient,
            screen: screen,
            showInterface: showInterface,
            isInteractionDisabled: isInteractionDisabled,
            cornerRadius: 30,
            maxWidth: 238,
            onGestureStart: onGestureStart,
            onGestureEnd: onGestureEnd,
            onMove: onMove,
            onScale: onScale,
            onReset: onReset
        )
    }
}

/// Full-screen preview that stays bound to the editor model and supports editing gestures.
struct TendiesFullPreview: View {
    @ObservedObject var model: TendiesEditorModel
    @Binding var screen: TendiesScreen
    let showInterface: Bool
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            GeometryReader { geo in
                let availableHeight = max(240, geo.size.height - 150)
                let width = min(geo.size.width - 32, availableHeight * 390 / 844)
                VStack(spacing: 12) {
                    TendiesPreviewCanvas(
                        image: model.currentSource?.preview,
                        layer: model.currentLayer,
                        background: model.document.background,
                        gradient: model.document.gradient,
                        screen: screen,
                        showInterface: showInterface,
                        isInteractionDisabled: false,
                        cornerRadius: 36,
                        maxWidth: width,
                        onGestureStart: { model.beginGesture() },
                        onGestureEnd: { model.endGesture() },
                        onMove: { x, y in
                            model.updateCurrentLayer { $0.offsetX = x; $0.offsetY = y }
                        },
                        onScale: { scale in
                            model.updateCurrentLayer { $0.scale = scale }
                        },
                        onReset: { model.resetCurrentLayer() }
                    )
                    Picker(L("Экран"), selection: $screen) {
                        ForEach(TendiesScreen.allCases) { item in
                            Text(item.title).tag(item)
                        }
                    }
                    .pickerStyle(.segmented)
                    .frame(width: min(geo.size.width - 64, 280))
                    Text(L("Перетаскивайте изображение и меняйте масштаб щипком. Изменения сразу попадают в проект."))
                        .font(.caption)
                        .foregroundStyle(.white.opacity(0.7))
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 24)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            VStack {
                HStack {
                    Spacer()
                    Button { dismiss() } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.system(size: 30))
                            .symbolRenderingMode(.hierarchical)
                            .foregroundStyle(.white)
                    }
                    .accessibilityLabel(L("Закрыть"))
                    .padding(16)
                }
                Spacer()
            }
        }
    }
}

struct TendiesPhotoPicker: UIViewControllerRepresentable {
    @Environment(\.dismiss) private var dismiss
    let onImage: (Data) -> Void
    let onError: (String) -> Void

    func makeUIViewController(context: Context) -> PHPickerViewController {
        var configuration = PHPickerConfiguration(photoLibrary: .shared())
        configuration.filter = .images
        configuration.selectionLimit = 1
        configuration.preferredAssetRepresentationMode = .current
        let controller = PHPickerViewController(configuration: configuration)
        controller.delegate = context.coordinator
        return controller
    }

    func updateUIViewController(_ uiViewController: PHPickerViewController, context: Context) {}
    func makeCoordinator() -> Coordinator { Coordinator(self) }

    final class Coordinator: NSObject, PHPickerViewControllerDelegate {
        private let parent: TendiesPhotoPicker
        init(_ parent: TendiesPhotoPicker) { self.parent = parent }

        func picker(_ picker: PHPickerViewController, didFinishPicking results: [PHPickerResult]) {
            parent.dismiss()
            guard let provider = results.first?.itemProvider else { return }
            provider.loadFileRepresentation(forTypeIdentifier: UTType.image.identifier) { url, error in
                guard let url, let data = try? Data(contentsOf: url), !data.isEmpty else {
                    Task { @MainActor in
                        globallogger.log(L("[Обои] Не удалось выбрать фото: %@", error?.localizedDescription ?? L("Файл изображения недоступен")))
                        self.parent.onError(L("Не удалось загрузить изображение. Попробуйте выбрать другое фото."))
                    }
                    return
                }
                Task { @MainActor in self.parent.onImage(data) }
            }
        }
    }
}

struct TendiesShareSheet: UIViewControllerRepresentable {
    let url: URL

    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: [url], applicationActivities: nil)
    }

    func updateUIViewController(_ uiViewController: UIActivityViewController, context: Context) {}
}
