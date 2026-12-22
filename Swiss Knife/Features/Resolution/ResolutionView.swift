//
//  ResolutionView.swift
//  Swiss Knife
//
//  Custom Display screen. The layout is adapted to Swiss Knife's navigation
//  and iOS 15 deployment target.
//

import SwiftUI
import UIKit
import Combine

@MainActor
final class ResolutionModel: ObservableObject {
    @Published var widthText: String
    @Published var heightText: String
    @Published var lockedRatio: Double?
    @Published var connected: Bool
    @Published var savedSize: ResolutionSize?
    @Published var hasOriginalBackup = false
    @Published var originalSize: ResolutionSize?
    @Published var isBusy = false
    @Published var isApplying = false
    @Published var progress = 0.0
    @Published var statusLine = ""
    @Published var logLines: [String] = []
    @Published var errorMessage: String?
    @Published var summary: String?
    @Published var showRespring = false

    private let maxLogLines = 120

    static var nativeSize: ResolutionSize {
        let bounds = UIScreen.main.nativeBounds
        return ResolutionSize(width: Int(bounds.width), height: Int(bounds.height))
    }

    init() {
        let native = Self.nativeSize
        widthText = String(native.width)
        heightText = String(native.height)
        connected = ResolutionManager.isReady
    }

    var native: ResolutionSize { Self.nativeSize }

    var targetSize: ResolutionSize? {
        guard let height = Int(heightText), let width = Int(widthText) else { return nil }
        let size = ResolutionSize(width: width, height: height)
        return size.isValid ? size : nil
    }

    var hasUnsavedChanges: Bool {
        guard let target = targetSize else { return true }
        return target != (savedSize ?? native)
    }

    var aspectText: String {
        guard let size = targetSize else { return "—" }
        let divisor = Self.gcd(size.width, size.height)
        return "\(size.width / divisor) : \(size.height / divisor)"
    }

    var currentLabel: String {
        guard connected else { return "hotd0g не запущен" }
        if let savedSize { return "\(savedSize.label) px" }
        return "Нативное (\(native.label))"
    }

    private static func gcd(_ a: Int, _ b: Int) -> Int {
        var x = abs(a)
        var y = abs(b)
        while y != 0 { (x, y) = (y, x % y) }
        return max(x, 1)
    }

    // MARK: - Загрузка текущего состояния

    func refresh() {
        guard !isBusy else { return }
        isBusy = true
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            if !ResolutionManager.isReady && !ResolutionManager.isJailbreakMode {
                try? Hotd0gEngine.prepare()
            }
            let ready = ResolutionManager.isReady
            var saved: ResolutionSize?
            if ready {
                saved = try? ResolutionManager.shared.currentOverride()
            }
            let hasBackup = ResolutionManager.shared.hasOriginalBackup
            let original = ResolutionManager.shared.originalSize()
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.isBusy = false
                self.connected = ready
                self.savedSize = saved
                self.hasOriginalBackup = hasBackup
                self.originalSize = original
                let native = self.native
                self.widthText = String(saved?.width ?? native.width)
                self.heightText = String(saved?.height ?? native.height)
            }
        }
    }

    // MARK: - Редактирование полей

    func updateWidth(_ text: String) {
        let digits = String(text.filter { $0.isASCII && $0.isNumber }.prefix(4))
        widthText = digits
        guard let ratio = lockedRatio, ratio > 0, let value = Double(digits), value > 0 else { return }
        heightText = String(Int((value / ratio).rounded()))
    }

    func updateHeight(_ text: String) {
        let digits = String(text.filter { $0.isASCII && $0.isNumber }.prefix(4))
        heightText = digits
        guard let ratio = lockedRatio, ratio > 0, let value = Double(digits), value > 0 else { return }
        widthText = String(Int((value * ratio).rounded()))
    }

    func setLockedRatio(_ locked: Bool) {
        if locked, let target = targetSize {
            lockedRatio = Double(target.width) / Double(target.height)
        } else {
            lockedRatio = nil
        }
    }

    func selectPreset(width: Int, height: Int) {
        widthText = String(width)
        heightText = String(height)
        if lockedRatio != nil {
            lockedRatio = Double(width) / Double(height)
        }
    }

    func selectNative() {
        selectPreset(width: native.width, height: native.height)
    }

    // MARK: - Применение и сброс

    func apply() {
        guard !isBusy else { return }
        guard let target = targetSize, target.isValid else {
            errorMessage = ResolutionManagerError.invalidBounds.localizedDescription
            return
        }
        let native = self.native
        isBusy = true
        isApplying = true
        progress = 0.03
        statusLine = "Подготовка hotd0g…"
        errorMessage = nil
        summary = nil
        logLines.removeAll()
        appendLog("Запрошено разрешение \(target.label) px (нативное \(native.label) px).")

        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let log: (String) -> Void = { line in
                Task { @MainActor [weak self] in self?.appendLog(line) }
            }
            do {
                log("hotd0g: подготовка соединения…")
                if !ResolutionManager.isJailbreakMode {
                    try Hotd0gEngine.prepare()
                }
                log("hotd0g: доступ к Preferences…")
                try ResolutionManager.shared.setResolution(
                    width: target.width,
                    height: target.height,
                    nativeWidth: native.width,
                    nativeHeight: native.height,
                    onLog: log
                )
                log("Применяю изменения в системе…")
                ResolutionManager.applyDisplayStack(onLog: log)
                Task { @MainActor [weak self] in self?.finishApply(target) }
            } catch {
                Task { @MainActor [weak self] in self?.fail(error) }
            }
        }
    }

    func reset() {
        guard !isBusy else { return }
        isBusy = true
        isApplying = true
        progress = 0.03
        statusLine = "Подготовка hotd0g…"
        errorMessage = nil
        summary = nil
        logLines.removeAll()
        appendLog("Возврат к оригинальному разрешению (полное восстановление plist).")

        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let log: (String) -> Void = { line in
                Task { @MainActor [weak self] in self?.appendLog(line) }
            }
            do {
                log("hotd0g: подготовка соединения…")
                if !ResolutionManager.isJailbreakMode {
                    try Hotd0gEngine.prepare()
                }
                try ResolutionManager.shared.restoreOriginal(onLog: log)
                log("Применяю изменения в системе…")
                ResolutionManager.applyDisplayStack(onLog: log)
                Task { @MainActor [weak self] in self?.finishReset() }
            } catch {
                Task { @MainActor [weak self] in self?.fail(error) }
            }
        }
    }

    private func finishApply(_ size: ResolutionSize) {
        isBusy = false
        isApplying = false
        progress = 1.0
        savedSize = size
        hasOriginalBackup = ResolutionManager.shared.hasOriginalBackup
        if let original = ResolutionManager.shared.originalSize() { originalSize = original }
        connected = ResolutionManager.isReady
        statusLine = "Готово"
        summary = "Разрешение \(size.label) px записано. Интерфейс перезапускается…"
        appendLog("Готово. Если картинка не изменилась — перезагрузите устройство.")
        scheduleRespring()
    }

    private func finishReset() {
        isBusy = false
        isApplying = false
        progress = 1.0
        savedSize = nil
        hasOriginalBackup = ResolutionManager.shared.hasOriginalBackup
        connected = ResolutionManager.isReady
        // UIScreen can still report the overridden canvas until SpringBoard
        // reloads, so prefer the size captured in the original plist backup.
        let fallback = self.native
        let restored = ResolutionManager.shared.originalSize() ?? fallback
        originalSize = ResolutionManager.shared.originalSize()
        widthText = String(restored.width)
        heightText = String(restored.height)
        if lockedRatio != nil {
            lockedRatio = Double(restored.width) / Double(restored.height)
        }
        statusLine = "Готово"
        summary = "Оригинальное разрешение восстановлено. Интерфейс перезапускается…"
        appendLog("Готово. Если картинка не изменилась — перезагрузите устройство.")
        scheduleRespring()
    }

    private func fail(_ error: Error) {
        isBusy = false
        isApplying = false
        progress = 0
        statusLine = "Ошибка"
        connected = ResolutionManager.isReady
        errorMessage = error.localizedDescription
        appendLog("Ошибка: \(error.localizedDescription)")
    }

    private func scheduleRespring() {
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.0) { [weak self] in
            self?.showRespring = true
        }
    }

    private func appendLog(_ line: String) {
        logLines.append(line)
        if logLines.count > maxLogLines {
            logLines.removeFirst(logLines.count - maxLogLines)
        }
        if isBusy { statusLine = line }
    }
}

struct ResolutionView: View {
    @StateObject private var model = ResolutionModel()
    @State private var confirmRestore = false
    @State private var confirmApply = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var isNonPresetCustomSize: Bool {
        guard let target = model.targetSize, target != model.native else { return false }
        return !DisplayPreset.catalog.contains { $0.width == target.width && $0.height == target.height }
    }

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            ScrollView {
                VStack(alignment: .leading, spacing: 24) {
                    header
                    displayPreview
                    currentCard
                    presetsCard
                    editorCard
                    restoreCard
                    operationStatus
                    warningText
                }
                .padding(20)
                .padding(.bottom, 12)
            }
            .resolutionScrollDismissesKeyboard()
            .safeAreaInset(edge: .bottom, spacing: 0) { applyBar }

            if model.showRespring {
                RespringView()
                    .brightness(-1.0)
                    .ignoresSafeArea()
            }
        }
        .tint(.white)
        .navigationTitle(L("Разрешение экрана"))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItemGroup(placement: .keyboard) {
                Spacer()
                Button(L("Готово")) { hideKeyboard() }
            }
        }
        .interactiveDismissDisabled(model.isBusy)
        .onAppear { model.refresh() }
        .alert(L("Разрешение"), isPresented: Binding(
            get: { model.errorMessage != nil },
            set: { if !$0 { model.errorMessage = nil } }
        )) {
            Button(L("ОК")) { model.errorMessage = nil }
        } message: {
            Text(model.errorMessage ?? "")
        }
        .confirmationDialog(L("Вернуть всё как было?"), isPresented: $confirmRestore, titleVisibility: .visible) {
            Button(L("Вернуть всё как было"), role: .destructive) { model.reset() }
        } message: {
            Text(model.hasOriginalBackup
                 ? L("Оригинальный com.apple.iokit.IOMobileGraphicsFamily.plist будет восстановлен из резервной копии, интерфейс перезапустится.")
                 : L("Резервной копии пока нет: будет удалён только файл переопределения, интерфейс перезапустится."))
        }
        .confirmationDialog(L("Применить нестандартное разрешение?"), isPresented: $confirmApply, titleVisibility: .visible) {
            Button(L("Применить всё равно"), role: .destructive) { model.apply() }
            Button(L("Отмена"), role: .cancel) {}
        } message: {
            Text(L("Размер %@ px не входит в список пресетов. При установке кастомного разрешения экран может стать чёрным или изображение может сместиться. Если это произойдёт — перезагрузите устройство и нажмите «Вернуть всё как было».", model.targetSize?.label ?? ""))
        }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 9) {
            Text(L("Твой экран.\nТвой масштаб."))
                .font(.system(size: 34, weight: .bold))
                .tracking(-1.1)
            Text("\(UIDevice.current.model) · iOS \(UIDevice.current.systemVersion)")
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(.secondary)
        }
    }

    private var displayPreview: some View {
        VStack(spacing: 16) {
            HStack {
                Label(L("Превью пропорций"), systemImage: "viewfinder")
                    .font(.system(size: 12, weight: .medium))
                Spacer()
                Text(model.aspectText)
                    .font(.system(size: 12, weight: .medium, design: .monospaced))
                    .foregroundStyle(.secondary)
            }
            ResolutionDisplayCanvas(size: model.targetSize ?? model.native)
                .frame(height: 205)
                .animation(reduceMotion ? nil : .spring(response: 0.35, dampingFraction: 0.85), value: model.targetSize)
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(model.targetSize?.label ?? "— × —")
                    .font(.system(size: 25, weight: .semibold, design: .rounded))
                    .monospacedDigit()
                Text("px")
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
            }
            Text(L("Превью меняется при вводе. Система — после применения."))
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
        }
        .padding(18)
        .frame(maxWidth: .infinity)
        .resolutionSurface(radius: 28)
    }

    private var currentCard: some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: model.savedSize == nil ? "iphone" : "checkmark.circle")
                .font(.system(size: 21, weight: .light))
                .frame(width: 28)
            VStack(alignment: .leading, spacing: 6) {
                Text(L("Сейчас в системе"))
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                Text(model.connected ? model.currentLabel : L("Не удалось прочитать"))
                    .font(.system(size: 16, weight: .semibold))
                    .monospacedDigit()
                Text(L("Нативное: %@ px", model.native.label))
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                if let original = model.originalSize {
                    Text(L("Оригинал в бэкапе: %@ px", original.label))
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                } else if model.hasOriginalBackup {
                    Text(L("Оригинал сохранён: файла plist до переопределения не было"))
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                }
            }
            Spacer(minLength: 0)
            if model.isBusy && !model.isApplying {
                ProgressView().tint(.white)
            }
        }
        .padding(18)
        .resolutionSurface(radius: 22)
    }

    private var presetsCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text(L("Быстрый выбор"))
                    .font(.system(size: 19, weight: .semibold))
                    .tracking(-0.4)
                Spacer()
                Text("\(DisplayPreset.catalog.count + 1)")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(.secondary)
            }
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 9) {
                    presetChip(
                        L("Нативный"),
                        subtitle: model.native.label,
                        selected: model.targetSize == model.native
                    ) {
                        model.selectNative()
                    }
                    ForEach(DisplayPreset.catalog) { preset in
                        presetChip(
                            preset.name,
                            subtitle: preset.label,
                            selected: model.targetSize == ResolutionSize(width: preset.width, height: preset.height)
                        ) {
                            model.selectPreset(width: preset.width, height: preset.height)
                        }
                    }
                }
                .padding(.vertical, 2)
            }
            Text(L("Пресет подставляет размеры. Применение — отдельной кнопкой."))
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
        }
        .disabled(model.isBusy)
    }

    private func presetChip(
        _ title: String,
        subtitle: String,
        selected: Bool,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 7) {
                HStack(spacing: 8) {
                    Image(systemName: selected ? "checkmark.circle.fill" : "iphone")
                        .font(.system(size: 13))
                    Text(title)
                        .font(.system(size: 12, weight: .semibold))
                        .lineLimit(1)
                }
                Text(subtitle)
                    .font(.system(size: 11, design: .monospaced))
                    .opacity(0.65)
            }
            .padding(14)
            .foregroundStyle(selected ? .black : .white)
            .background(selected ? Color.white : Color(white: 0.1), in: RoundedRectangle(cornerRadius: 17, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 17).strokeBorder(.white.opacity(selected ? 0 : 0.08)))
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private var editorCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(L("Свои размеры"))
                .font(.system(size: 19, weight: .semibold))
                .tracking(-0.4)
            VStack(spacing: 18) {
                HStack(spacing: 12) {
                    dimensionField(
                        L("Ширина"),
                        icon: "arrow.left.and.right",
                        text: Binding(get: { model.widthText }, set: { model.updateWidth($0) })
                    )
                    Text("×")
                        .font(.system(size: 22, weight: .light))
                        .foregroundStyle(.secondary)
                        .padding(.top, 20)
                    dimensionField(
                        L("Высота"),
                        icon: "arrow.up.and.down",
                        text: Binding(get: { model.heightText }, set: { model.updateHeight($0) })
                    )
                }
                Divider().overlay(.white.opacity(0.05))
                Toggle(isOn: Binding(get: { model.lockedRatio != nil }, set: { model.setLockedRatio($0) })) {
                    HStack(spacing: 10) {
                        Image(systemName: model.lockedRatio == nil ? "lock.open" : "lock")
                            .font(.system(size: 17))
                        VStack(alignment: .leading, spacing: 4) {
                            Text(L("Пропорции"))
                                .font(.system(size: 14, weight: .medium))
                            Text(L("Связать ширину и высоту"))
                                .font(.system(size: 11))
                                .foregroundStyle(.secondary)
                        }
                    }
                }
                .tint(Color(white: 0.42))
                .disabled(model.targetSize == nil && model.lockedRatio == nil)

                if model.targetSize == nil {
                    Label(L("Ширина 320–4096 px · Высота 480–4096 px"), systemImage: "exclamationmark.circle")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                } else if isNonPresetCustomSize {
                    Label(L("Нестандартное разрешение: экран может стать чёрным. Если это произойдёт — перезагрузите устройство и верните оригинал."), systemImage: "exclamationmark.triangle.fill")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(.orange)
                } else {
                    Text(L("DPI и плотность система рассчитывает из размера холста."))
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                }
            }
            .padding(18)
            .resolutionSurface()
        }
        .disabled(model.isBusy)
    }

    private func dimensionField(_ title: String, icon: String, text: Binding<String>) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Label(title, systemImage: icon)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(.secondary)
            HStack(alignment: .firstTextBaseline, spacing: 2) {
                TextField(title, text: text)
                    .keyboardType(.numberPad)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .font(.system(size: 25, weight: .semibold, design: .rounded))
                    .monospacedDigit()
                    .minimumScaleFactor(0.7)
                    .accessibilityLabel(L("%@ в пикселях", title))
                Text("px")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
            }
            .padding(12)
            .background(.black.opacity(0.35), in: RoundedRectangle(cornerRadius: 14))
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var restoreCard: some View {
        Button {
            hideKeyboard()
            confirmRestore = true
        } label: {
            HStack(spacing: 12) {
                Image(systemName: "arrow.uturn.backward.circle.fill")
                    .font(.system(size: 20))
                VStack(alignment: .leading, spacing: 5) {
                    Text(L("Вернуть всё как было"))
                        .font(.system(size: 14, weight: .semibold))
                    Text(model.hasOriginalBackup
                         ? L("Восстановить оригинальный plist целиком")
                         : L("Удалить переопределение и вернуть нативный размер"))
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.right")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.secondary)
            }
            .padding(18)
            .resolutionSurface(radius: 22)
        }
        .buttonStyle(ResolutionPressStyle())
        .disabled(model.isBusy)
    }

    @ViewBuilder private var operationStatus: some View {
        if model.isBusy || model.summary != nil || model.errorMessage != nil || !model.logLines.isEmpty {
            VStack(alignment: .leading, spacing: 14) {
                if model.isBusy || model.isApplying {
                    HStack(spacing: 10) {
                        ProgressView().tint(.white)
                        Text(model.statusLine.isEmpty ? L("Выполняю…") : model.statusLine)
                            .font(.system(size: 12))
                            .foregroundStyle(.secondary)
                    }
                }
                if let summary = model.summary {
                    Label(summary, systemImage: "checkmark.circle")
                        .font(.system(size: 12))
                }
                if let error = model.errorMessage {
                    Label(error, systemImage: "exclamationmark.circle")
                        .font(.system(size: 12))
                        .textSelection(.enabled)
                }
                if !model.logLines.isEmpty {
                    DisclosureGroup(L("Журнал операции")) {
                        Text(model.logLines.joined(separator: "\n"))
                            .font(.system(size: 10, design: .monospaced))
                            .foregroundStyle(.secondary)
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.top, 8)
                    }
                    .font(.system(size: 12, weight: .medium))
                }
            }
            .padding(18)
            .frame(maxWidth: .infinity, alignment: .leading)
            .resolutionSurface()
        }
    }

    private var applyBar: some View {
        VStack(spacing: 9) {
            Button {
                hideKeyboard()
                if isNonPresetCustomSize {
                    confirmApply = true
                } else {
                    model.apply()
                }
            } label: {
                HStack(spacing: 10) {
                    if model.isBusy { ProgressView().tint(.black) }
                    Text(model.isBusy ? L("Выполняется…") : L("Применить разрешение"))
                        .font(.system(size: 16, weight: .semibold))
                    Spacer(minLength: 0)
                    Image(systemName: "arrow.up.right")
                        .font(.system(size: 14, weight: .semibold))
                }
                .foregroundStyle(.black)
                .padding(18)
                .frame(maxWidth: .infinity)
                .background(Color.white, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
                .opacity(model.isBusy || model.targetSize == nil ? 0.5 : 1)
            }
            .buttonStyle(.plain)
            .disabled(model.isBusy || model.targetSize == nil)
            Text(isNonPresetCustomSize
                 ? L("Нестандартный размер: возможен чёрный экран")
                 : L("Применение перезапустит системный интерфейс"))
                .font(.system(size: 10))
                .foregroundStyle(isNonPresetCustomSize ? Color.orange : Color.secondary)
        }
        .padding(.horizontal, 20)
        .padding(.top, 12)
        .padding(.bottom, 10)
        .background(.black.opacity(0.96))
    }

    private var warningText: some View {
        Text(L("Внимание: смена разрешения меняет системный холст дисплея. При установке кастомного разрешения, особенно если оно не из пресетов, экран может стать чёрным или изображение может сместиться. Перед первой записью оригинальный plist целиком сохраняется в приложении; кнопка «Вернуть всё как было» записывает его обратно и сбрасывает кэш. Если экран стал чёрным или сместился — перезагрузите устройство (боковые кнопки → выключение), затем откройте экран разрешения и нажмите «Вернуть всё как было»."))
            .font(.system(size: 11))
            .foregroundStyle(.secondary)
    }

    private func hideKeyboard() {
        UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
    }
}

private struct ResolutionDisplayCanvas: View {
    let size: ResolutionSize

    var body: some View {
        GeometryReader { geo in
            let ratio = CGFloat(size.width) / CGFloat(max(size.height, 1))
            let height = min(geo.size.height - 10, (geo.size.width - 80) / max(ratio, 0.01))
            let width = height * ratio
            ZStack {
                RoundedRectangle(cornerRadius: 24)
                    .strokeBorder(.white.opacity(0.04))
                HStack(spacing: 9) {
                    Image(systemName: "arrow.up.and.down")
                        .font(.system(size: 10))
                    Text("\(size.height)")
                        .font(.system(size: 10, design: .monospaced))
                        .rotationEffect(.degrees(-90))
                        .fixedSize()
                        .frame(width: 12)
                    ZStack(alignment: .top) {
                        LinearGradient(
                            colors: [Color(red: 0.02, green: 0.28, blue: 0.65), Color(red: 0.01, green: 0.07, blue: 0.22)],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                        .frame(width: width, height: height)
                        .overlay(alignment: .center) {
                            Image(systemName: "iphone")
                                .font(.system(size: min(width * 0.28, 70), weight: .ultraLight))
                                .foregroundStyle(.white.opacity(0.16))
                        }
                        VStack {
                            Capsule().fill(.black).frame(width: min(width * 0.35, 54), height: 9).padding(.top, 9)
                            Spacer()
                            HStack(spacing: 4) {
                                ForEach(0..<4) { _ in
                                    RoundedRectangle(cornerRadius: 5)
                                        .fill(.white.opacity(0.25))
                                        .frame(height: min(width * 0.14, 24))
                                }
                            }
                            .padding(8)
                            .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 12))
                            .padding(7)
                        }
                    }
                    .frame(width: width, height: height)
                    .clipShape(RoundedRectangle(cornerRadius: min(width * 0.15, 23)))
                    .overlay(RoundedRectangle(cornerRadius: min(width * 0.15, 23)).strokeBorder(.white.opacity(0.3), lineWidth: 2))
                }
                .foregroundStyle(.white.opacity(0.55))
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .accessibilityLabel(L("Превью пропорций %@ пикселей", size.label))
    }
}

private struct ResolutionPressStyle: ButtonStyle {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .foregroundStyle(.white)
            .scaleEffect(configuration.isPressed && !reduceMotion ? 0.975 : 1)
            .opacity(configuration.isPressed ? 0.8 : 1)
            .animation(reduceMotion ? nil : .spring(response: 0.28, dampingFraction: 0.75), value: configuration.isPressed)
    }
}

private extension View {
    func resolutionSurface(radius: CGFloat = 24) -> some View {
        self.background {
            RoundedRectangle(cornerRadius: radius, style: .continuous)
                .fill(LinearGradient(
                    colors: [Color(white: 0.14).opacity(0.96), Color(white: 0.075).opacity(0.96)],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                ))
        }
        .overlay {
            RoundedRectangle(cornerRadius: radius, style: .continuous)
                .strokeBorder(.white.opacity(0.08), lineWidth: 1)
        }
    }

    @ViewBuilder
    func resolutionScrollDismissesKeyboard() -> some View {
        if #available(iOS 16.0, *) {
            self.scrollDismissesKeyboard(.interactively)
        } else {
            self
        }
    }
}
