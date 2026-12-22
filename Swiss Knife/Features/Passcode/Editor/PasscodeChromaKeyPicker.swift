import Combine
import PhotosUI
import SwiftUI
import UIKit
import UniformTypeIdentifiers

// MARK: - Chroma key image buffer & processing

struct PasscodeChromaKeyBuffer {
    let image: UIImage
    let pixels: [UInt8]
    let width: Int
    let height: Int
}

enum PasscodeChromaKeyProcessor {
    /// Нормализует ориентацию фото и уменьшает его до разумного размера,
    /// чтобы пипетка и предпросмотр хромакея работали без задержек.
    static func prepare(image: UIImage, maxDimension: CGFloat = 1600) -> PasscodeChromaKeyBuffer? {
        let rawSize = image.size
        let orientedSize: CGSize
        switch image.imageOrientation {
        case .left, .right, .leftMirrored, .rightMirrored:
            orientedSize = CGSize(width: rawSize.height, height: rawSize.width)
        default:
            orientedSize = rawSize
        }
        guard orientedSize.width > 1, orientedSize.height > 1 else { return nil }

        let longestSide = max(orientedSize.width, orientedSize.height)
        let scale = longestSide > maxDimension ? maxDimension / longestSide : 1.0
        let targetSize = CGSize(
            width: max(1, (orientedSize.width * scale).rounded()),
            height: max(1, (orientedSize.height * scale).rounded())
        )

        let format = UIGraphicsImageRendererFormat()
        format.scale = 1.0
        format.opaque = false
        let normalized = UIGraphicsImageRenderer(size: targetSize, format: format).image { ctx in
            UIColor.clear.setFill()
            ctx.fill(CGRect(origin: .zero, size: targetSize))
            image.draw(in: CGRect(origin: .zero, size: targetSize))
        }

        guard let cgImage = normalized.cgImage else { return nil }
        let width = cgImage.width
        let height = cgImage.height
        guard width > 1, height > 1 else { return nil }

        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        let colorSpace = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        let drawn = pixels.withUnsafeMutableBytes { raw -> Bool in
            guard let baseAddress = raw.baseAddress,
                  let context = CGContext(
                    data: baseAddress,
                    width: width,
                    height: height,
                    bitsPerComponent: 8,
                    bytesPerRow: width * 4,
                    space: colorSpace,
                    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
                  ) else { return false }
            context.interpolationQuality = .high
            context.draw(cgImage, in: CGRect(x: 0, y: 0, width: width, height: height))
            return true
        }
        guard drawn else { return nil }

        let resultImage = makeImage(from: pixels, width: width, height: height) ?? normalized
        return PasscodeChromaKeyBuffer(image: resultImage, pixels: pixels, width: width, height: height)
    }

    /// Берёт усреднённый цвет в окрестности точки (3×3 пикселя), чтобы
    /// пипетка не реагировала на единичный шум/JPEG-артефакт.
    static func sampleColor(from buffer: PasscodeChromaKeyBuffer, normalizedPoint: CGPoint) -> UIColor? {
        guard (0...1).contains(normalizedPoint.x), (0...1).contains(normalizedPoint.y) else { return nil }
        let centerX = min(max(Int(normalizedPoint.x * CGFloat(buffer.width)), 0), buffer.width - 1)
        let centerY = min(max(Int(normalizedPoint.y * CGFloat(buffer.height)), 0), buffer.height - 1)

        var sumR: Double = 0
        var sumG: Double = 0
        var sumB: Double = 0
        var count: Double = 0

        for dy in -1...1 {
            let y = centerY + dy
            guard y >= 0, y < buffer.height else { continue }
            for dx in -1...1 {
                let x = centerX + dx
                guard x >= 0, x < buffer.width else { continue }
                let offset = (y * buffer.width + x) * 4
                let alpha = Double(buffer.pixels[offset + 3])
                guard alpha > 8 else { continue }
                // В буфере пиксели хранятся premultiplied — возвращаем
                // исходный цвет для полупрозрачных участков.
                let unpremultiply = alpha < 255 ? 255.0 / alpha : 1.0
                sumR += Double(buffer.pixels[offset]) * unpremultiply
                sumG += Double(buffer.pixels[offset + 1]) * unpremultiply
                sumB += Double(buffer.pixels[offset + 2]) * unpremultiply
                count += 1
            }
        }

        guard count > 0 else { return nil }
        return UIColor(
            red: CGFloat(min(255.0, sumR / count) / 255.0),
            green: CGFloat(min(255.0, sumG / count) / 255.0),
            blue: CGFloat(min(255.0, sumB / count) / 255.0),
            alpha: 1.0
        )
    }

    /// Вырезает фон по выбранному пипеткой цвету.
    ///
    /// Для цветных фонов (зелёный/синий экран) расстояние считается в YCbCr:
    /// так тени и неравномерное освещение фона не мешают удалению. Для
    /// нейтральных фонов (белый/серый/чёрный) используется обычное RGB-расстояние.
    static func removeBackground(
        from buffer: PasscodeChromaKeyBuffer,
        keyColor: UIColor,
        tolerance: CGFloat,
        shouldCancel: () -> Bool = { false }
    ) -> UIImage? {
        var keyR: CGFloat = 0
        var keyG: CGFloat = 0
        var keyB: CGFloat = 0
        var keyA: CGFloat = 0
        guard keyColor.getRed(&keyR, green: &keyG, blue: &keyB, alpha: &keyA) else { return nil }
        guard keyR.isFinite, keyG.isFinite, keyB.isFinite else { return nil }

        let kR = Double(keyR) * 255.0
        let kG = Double(keyG) * 255.0
        let kB = Double(keyB) * 255.0
        let kY = 0.299 * kR + 0.587 * kG + 0.114 * kB
        let kCb = -0.168736 * kR - 0.331264 * kG + 0.5 * kB
        let kCr = 0.5 * kR - 0.418688 * kG - 0.081312 * kB
        let keyChromaMagnitude = sqrt(kCb * kCb + kCr * kCr)
        let neutralKey = keyChromaMagnitude < 10.0

        let clampedTolerance = max(0.0, min(1.0, Double(tolerance)))
        let threshold = neutralKey ? clampedTolerance * 260.0 : clampedTolerance * 180.0
        let feather = max(6.0, threshold * 0.25)

        let width = buffer.width
        let height = buffer.height
        let source = buffer.pixels
        var output = [UInt8](repeating: 0, count: source.count)

        var cancelled = false
        source.withUnsafeBufferPointer { srcPtr in
            output.withUnsafeMutableBufferPointer { dstPtr in
                guard let src = srcPtr.baseAddress, let dst = dstPtr.baseAddress else { return }
                for row in 0..<height {
                    if shouldCancel() {
                        cancelled = true
                        return
                    }
                    let rowStart = row * width
                    for column in 0..<width {
                        let offset = (rowStart + column) * 4
                        let sourceAlpha = Int(src[offset + 3])
                        if sourceAlpha == 0 { continue }

                        var r = Double(src[offset])
                        var g = Double(src[offset + 1])
                        var b = Double(src[offset + 2])
                        if sourceAlpha < 255 {
                            let factor = 255.0 / Double(sourceAlpha)
                            r *= factor
                            g *= factor
                            b *= factor
                        }

                        let distance: Double
                        if neutralKey {
                            let dr = r - kR
                            let dg = g - kG
                            let db = b - kB
                            distance = sqrt(dr * dr + dg * dg + db * db)
                        } else {
                            let luma = 0.299 * r + 0.587 * g + 0.114 * b
                            let cb = -0.168736 * r - 0.331264 * g + 0.5 * b
                            let cr = 0.5 * r - 0.418688 * g - 0.081312 * b
                            let dCb = cb - kCb
                            let dCr = cr - kCr
                            let dY = (luma - kY) * 0.12
                            distance = sqrt(dCb * dCb + dCr * dCr + dY * dY)
                        }

                        let keep: Double
                        if distance <= threshold {
                            keep = 0.0
                        } else if distance >= threshold + feather {
                            keep = 1.0
                        } else {
                            keep = (distance - threshold) / feather
                        }

                        if keep <= 0.0 {
                            continue
                        } else if keep >= 1.0 {
                            dst[offset] = src[offset]
                            dst[offset + 1] = src[offset + 1]
                            dst[offset + 2] = src[offset + 2]
                            dst[offset + 3] = src[offset + 3]
                        } else {
                            dst[offset] = UInt8((Double(src[offset]) * keep).rounded())
                            dst[offset + 1] = UInt8((Double(src[offset + 1]) * keep).rounded())
                            dst[offset + 2] = UInt8((Double(src[offset + 2]) * keep).rounded())
                            dst[offset + 3] = UInt8((Double(sourceAlpha) * keep).rounded())
                        }
                    }
                }
            }
        }
        if cancelled { return nil }

        return makeImage(from: output, width: width, height: height)
    }

    private static func makeImage(from pixels: [UInt8], width: Int, height: Int) -> UIImage? {
        let data = Data(pixels)
        guard let provider = CGDataProvider(data: data as CFData),
              let cgImage = CGImage(
                width: width,
                height: height,
                bitsPerComponent: 8,
                bitsPerPixel: 32,
                bytesPerRow: width * 4,
                space: CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
                provider: provider,
                decode: nil,
                shouldInterpolate: true,
                intent: .defaultIntent
              ) else { return nil }
        return UIImage(cgImage: cgImage, scale: 1.0, orientation: .up)
    }
}

// MARK: - Editor model

final class PasscodeChromaKeyModel: ObservableObject {
    private final class RenderFlag {
        private let lock = NSLock()
        private var cancelled = false
        func cancel() {
            lock.lock()
            cancelled = true
            lock.unlock()
        }
        var isCancelled: Bool {
            lock.lock()
            defer { lock.unlock() }
            return cancelled
        }
    }

    private let buffer: PasscodeChromaKeyBuffer?
    private let originalImage: UIImage
    let sourceImage: UIImage

    @Published var keyColor: UIColor? {
        didSet {
            guard keyColor != oldValue else { return }
            scheduleRender()
        }
    }
    @Published var tolerance: Double = 0.30 {
        didSet {
            guard abs(tolerance - oldValue) > 0.0001 else { return }
            scheduleRender()
        }
    }
    @Published private(set) var processedImage: UIImage?
    @Published private(set) var isProcessing: Bool = false

    private let renderQueue = DispatchQueue(label: "com.swissknife.passcode.chromakey", qos: .userInitiated)
    private var currentRenderFlag: RenderFlag?

    init(image: UIImage) {
        self.originalImage = image
        self.buffer = PasscodeChromaKeyProcessor.prepare(image: image)
        self.sourceImage = self.buffer?.image ?? image
    }

    deinit {
        currentRenderFlag?.cancel()
    }

    func sampleColor(atNormalizedPoint point: CGPoint) -> UIColor? {
        guard let buffer else { return nil }
        return PasscodeChromaKeyProcessor.sampleColor(from: buffer, normalizedPoint: point)
    }

    func setKeyColor(_ color: UIColor) {
        if keyColor == color { return }
        keyColor = color
    }

    func resetKeyColor() {
        keyColor = nil
    }

    var hexColorString: String? {
        guard let keyColor else { return nil }
        var r: CGFloat = 0
        var g: CGFloat = 0
        var b: CGFloat = 0
        var a: CGFloat = 0
        guard keyColor.getRed(&r, green: &g, blue: &b, alpha: &a) else { return nil }
        return String(format: "#%02X%02X%02X", Int(round(r * 255)), Int(round(g * 255)), Int(round(b * 255)))
    }

    func outputImage() -> UIImage {
        guard keyColor != nil else { return originalImage }
        return processedImage ?? sourceImage
    }

    private func scheduleRender() {
        currentRenderFlag?.cancel()
        let flag = RenderFlag()
        currentRenderFlag = flag

        guard let keyColor, let buffer else {
            processedImage = nil
            isProcessing = false
            return
        }

        isProcessing = true
        let tol = CGFloat(tolerance)
        renderQueue.asyncAfter(deadline: .now() + 0.06) { [weak self] in
            guard !flag.isCancelled else { return }
            let result = PasscodeChromaKeyProcessor.removeBackground(
                from: buffer,
                keyColor: keyColor,
                tolerance: tol,
                shouldCancel: { flag.isCancelled }
            )
            DispatchQueue.main.async {
                guard !flag.isCancelled else { return }
                if let result { self?.processedImage = result }
                self?.isProcessing = false
            }
        }
    }
}

// MARK: - Chroma key picker UI

struct PasscodeChromaKeyPickerView: View {
    @StateObject private var model: PasscodeChromaKeyModel
    @State private var showOriginal = false
    @State private var touchPoint: CGPoint?
    @State private var touchColor: UIColor?

    private let onApply: (UIImage) -> Void
    private let onCancel: () -> Void

    init(
        image: UIImage,
        onApply: @escaping (UIImage) -> Void,
        onCancel: @escaping () -> Void
    ) {
        _model = StateObject(wrappedValue: PasscodeChromaKeyModel(image: image))
        self.onApply = onApply
        self.onCancel = onCancel
    }

    var body: some View {
        NavigationView {
            VStack(spacing: 0) {
                imageEditor
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                controls
            }
            .background(Color(.systemGroupedBackground).ignoresSafeArea())
            .navigationTitle(L("Хромакей"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(L("Отмена")) { onCancel() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(model.keyColor == nil ? L("Применить") : L("Вырезать фон")) {
                        apply()
                    }
                    .disabled(model.isProcessing)
                }
            }
        }
        .navigationViewStyle(StackNavigationViewStyle())
    }

    private var displayedImage: UIImage {
        if showOriginal || touchPoint != nil {
            return model.sourceImage
        }
        return model.processedImage ?? model.sourceImage
    }

    private var imageEditor: some View {
        GeometryReader { geo in
            let inset: CGFloat = 12
            let container = CGRect(
                x: inset,
                y: inset,
                width: max(1, geo.size.width - inset * 2),
                height: max(1, geo.size.height - inset * 2)
            )
            let fit = aspectFitRect(
                imageSize: model.sourceImage.size,
                in: container
            )

            ZStack {
                ChromaKeyCheckerboardView()
                    .frame(width: fit.width, height: fit.height)
                    .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                    .position(x: fit.midX, y: fit.midY)

                Image(uiImage: displayedImage)
                    .resizable()
                    .scaledToFit()
                    .frame(width: fit.width, height: fit.height)
                    .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 16, style: .continuous)
                            .stroke(Color(.separator).opacity(0.55), lineWidth: 1)
                    )
                    .position(x: fit.midX, y: fit.midY)
                    .allowsHitTesting(false)

                if let touchPoint, let touchColor {
                    ZStack {
                        Circle().fill(Color(uiColor: touchColor))
                        Circle().stroke(Color.white, lineWidth: 3)
                        Circle().stroke(Color.black.opacity(0.55), lineWidth: 1)
                    }
                    .frame(width: 42, height: 42)
                    .shadow(color: .black.opacity(0.35), radius: 5, x: 0, y: 2)
                    .position(touchPoint)
                    .allowsHitTesting(false)
                }

                Color.clear
                    .contentShape(Rectangle())
                    .frame(width: fit.width, height: fit.height)
                    .position(x: fit.midX, y: fit.midY)
                    .gesture(
                        DragGesture(minimumDistance: 0)
                            .onChanged { value in
                                let location = value.location
                                guard location.x >= 0, location.x <= fit.width,
                                      location.y >= 0, location.y <= fit.height else { return }
                                let normalized = CGPoint(
                                    x: min(max(location.x / fit.width, 0), 1),
                                    y: min(max(location.y / fit.height, 0), 1)
                                )
                                guard let color = model.sampleColor(atNormalizedPoint: normalized) else { return }
                                touchPoint = CGPoint(x: fit.minX + location.x, y: fit.minY + location.y)
                                touchColor = color
                                model.setKeyColor(color)
                            }
                            .onEnded { _ in
                                touchPoint = nil
                                touchColor = nil
                            }
                    )

                VStack {
                    HStack {
                        Label(L("Пипетка"), systemImage: "eyedropper")
                            .font(.caption.weight(.semibold))
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                            .background(.ultraThinMaterial, in: Capsule())
                            .foregroundStyle(.primary)
                            .allowsHitTesting(false)
                        Spacer()
                        if model.processedImage != nil {
                            Button {
                                showOriginal.toggle()
                            } label: {
                                Label(
                                    showOriginal ? L("Результат") : L("Оригинал"),
                                    systemImage: showOriginal ? "eye.fill" : "eye.slash"
                                )
                                .font(.caption.weight(.semibold))
                                .padding(.horizontal, 10)
                                .padding(.vertical, 6)
                                .background(.ultraThinMaterial, in: Capsule())
                                .foregroundStyle(.primary)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    Spacer()
                }
                .padding(.horizontal, max(16, fit.minX + 6))
                .padding(.vertical, max(16, fit.minY + 6))

                if model.isProcessing {
                    ProgressView()
                        .padding(12)
                        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                        .position(x: fit.midX, y: fit.midY)
                }
            }
            .frame(width: geo.size.width, height: geo.size.height)
        }
    }

    private var controls: some View {
        VStack(spacing: 12) {
            HStack(spacing: 10) {
                Circle()
                    .fill(model.keyColor.map { Color(uiColor: $0) } ?? Color.clear)
                    .frame(width: 30, height: 30)
                    .overlay(Circle().stroke(Color(.separator), lineWidth: 1))
                    .overlay(
                        Image(systemName: "eyedropper")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(model.keyColor == nil ? Color.secondary : Color.white)
                            .shadow(color: .black.opacity(model.keyColor == nil ? 0 : 0.45), radius: 1)
                    )

                VStack(alignment: .leading, spacing: 2) {
                    Text(model.keyColor == nil ? L("Коснитесь фона пипеткой") : L("Цвет хромакея выбран"))
                        .font(.subheadline.weight(.semibold))
                    Text(model.hexColorString ?? L("Нажмите на фон фото — лишнее станет прозрачным"))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                }

                Spacer()

                if model.keyColor != nil {
                    Button(L("Сбросить")) {
                        model.resetKeyColor()
                        showOriginal = false
                    }
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.red)
                }
            }

            VStack(alignment: .leading, spacing: 5) {
                HStack {
                    Text(L("Допуск (чувствительность)"))
                        .font(.subheadline)
                    Spacer()
                    Text("\(Int((model.tolerance * 100).rounded()))%")
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                }
                Slider(value: $model.tolerance, in: 0.05...0.90, step: 0.01)
                    .tintCompat(.accentColor)
                    .disabled(model.keyColor == nil)
                Text(L("Если фон удаляется не полностью — увеличьте допуск. Если пропадают детали объекта — уменьшите."))
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(16)
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .padding(.horizontal, 12)
        .padding(.bottom, 12)
    }

    private func apply() {
        let result = model.outputImage()
        onApply(result)
    }

    private func aspectFitRect(imageSize: CGSize, in container: CGRect) -> CGRect {
        let width = max(1, imageSize.width)
        let height = max(1, imageSize.height)
        let scale = min(container.width / width, container.height / height)
        let fittedSize = CGSize(width: width * scale, height: height * scale)
        return CGRect(
            x: container.midX - fittedSize.width / 2,
            y: container.midY - fittedSize.height / 2,
            width: fittedSize.width,
            height: fittedSize.height
        )
    }
}

private struct ChromaKeyCheckerboardView: View {
    var body: some View {
        Canvas { context, size in
            let tile: CGFloat = 14
            let columns = Int(ceil(size.width / tile))
            let rows = Int(ceil(size.height / tile))
            for row in 0..<rows {
                for column in 0..<columns {
                    let rect = CGRect(
                        x: CGFloat(column) * tile,
                        y: CGFloat(row) * tile,
                        width: tile,
                        height: tile
                    )
                    let isLight = (row + column) % 2 == 0
                    context.fill(
                        Path(rect),
                        with: .color(isLight ? Color(.systemGray5) : Color(.systemGray4))
                    )
                }
            }
        }
    }
}

nonisolated enum PasscodePhotoImportMode {
    case direct
    case chromaKey
}

/// Обёртка для импорта фото в редактор пароля.
/// - `.direct`: сразу возвращает выбранное фото в редактор (работает на всех iOS).
/// - `.chromaKey`: после выбора открывает экран удаления фона с пипеткой.
///
/// Реализовано через UIKit-контейнер, а не через переключение SwiftUI-вью
/// внутри sheet: на iOS 15/16 PHPicker как child SwiftUI иногда не заменялся
/// на следующий экран, из-за чего фото не импортировалось и хромакей не
/// открывался.
struct PasscodePhotoImportSheet: View {
    @ObservedObject var calibration: PasscodeCalibrationModel
    var mode: PasscodePhotoImportMode = .direct
    var onImageLoaded: (UIImage) -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        PasscodePhotoImportController(
            mode: mode,
            onImageLoaded: { image in
                dismiss()
                onImageLoaded(image)
            },
            onCancel: {
                dismiss()
            }
        )
        .ignoresSafeArea()
    }
}

private struct PasscodePhotoImportController: UIViewControllerRepresentable {
    let mode: PasscodePhotoImportMode
    let onImageLoaded: (UIImage) -> Void
    let onCancel: () -> Void

    func makeUIViewController(context: Context) -> PasscodePhotoImportHostController {
        let controller = PasscodePhotoImportHostController()
        controller.mode = mode
        controller.onImageLoaded = onImageLoaded
        controller.onCancel = onCancel
        return controller
    }

    func updateUIViewController(_ uiViewController: PasscodePhotoImportHostController, context: Context) {}
}

final class PasscodePhotoImportHostController: UIViewController, PHPickerViewControllerDelegate {
    var mode: PasscodePhotoImportMode = .direct
    var onImageLoaded: ((UIImage) -> Void)?
    var onCancel: (() -> Void)?

    private var didPresentPicker = false
    private var isLoadingImage = false
    private let spinner = UIActivityIndicatorView(style: .large)

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .systemGroupedBackground
        spinner.translatesAutoresizingMaskIntoConstraints = false
        spinner.hidesWhenStopped = true
        view.addSubview(spinner)
        NSLayoutConstraint.activate([
            spinner.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            spinner.centerYAnchor.constraint(equalTo: view.centerYAnchor)
        ])
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        guard !didPresentPicker else { return }
        didPresentPicker = true
        var config = PHPickerConfiguration()
        config.filter = .images
        config.selectionLimit = 1
        let picker = PHPickerViewController(configuration: config)
        picker.delegate = self
        present(picker, animated: true)
    }

    func picker(_ picker: PHPickerViewController, didFinishPicking results: [PHPickerResult]) {
        guard let result = results.first else {
            picker.dismiss(animated: true) { [weak self] in
                self?.onCancel?()
            }
            return
        }
        guard !isLoadingImage else { return }
        isLoadingImage = true
        spinner.startAnimating()
        PasscodeImageLoader.load(from: result.itemProvider) { [weak self] image in
            DispatchQueue.main.async {
                guard let self else { return }
                self.spinner.stopAnimating()
                self.isLoadingImage = false
                picker.dismiss(animated: true) {
                    if let image {
                        if self.mode == .chromaKey {
                            self.showChromaKeyPicker(image: image)
                        } else {
                            self.onImageLoaded?(image)
                        }
                    } else {
                        self.onCancel?()
                    }
                }
            }
        }
    }

    private func showChromaKeyPicker(image: UIImage) {
        let root = PasscodeChromaKeyPickerView(image: image) { [weak self] processed in
            self?.onImageLoaded?(processed)
        } onCancel: { [weak self] in
            self?.onCancel?()
        }
        let host = UIHostingController(rootView: root)
        host.view.backgroundColor = .systemGroupedBackground
        addChild(host)
        host.view.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(host.view)
        NSLayoutConstraint.activate([
            host.view.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            host.view.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            host.view.topAnchor.constraint(equalTo: view.topAnchor),
            host.view.bottomAnchor.constraint(equalTo: view.bottomAnchor)
        ])
        host.didMove(toParent: self)
    }
}

/// Загружает выбранное в PHPicker изображение с запасным путём через
/// loadDataRepresentation (старые iOS и HEIC/iCloud-фото иногда не отдаются
/// через loadObject(ofClass: UIImage.self)).
enum PasscodeImageLoader {
    static func load(from provider: NSItemProvider, completion: @escaping (UIImage?) -> Void) {
        let lock = NSLock()
        var finished = false
        func finish(_ image: UIImage?) {
            lock.lock()
            if finished { lock.unlock(); return }
            finished = true
            lock.unlock()
            completion(image)
        }

        func loadData() {
            let type = provider.registeredTypeIdentifiers.first {
                UTType($0)?.conforms(to: .image) == true
            }
            guard let type else {
                finish(nil)
                return
            }
            provider.loadDataRepresentation(forTypeIdentifier: type) { data, _ in
                if let data, let image = UIImage(data: data) {
                    finish(image)
                } else {
                    finish(nil)
                }
            }
        }

        if provider.canLoadObject(ofClass: UIImage.self) {
            provider.loadObject(ofClass: UIImage.self) { object, _ in
                if let image = object as? UIImage {
                    finish(image)
                } else {
                    loadData()
                }
            }
        } else {
            loadData()
        }
    }
}
