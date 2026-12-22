import Combine
import Darwin
import SwiftUI
import UniformTypeIdentifiers



enum FontJailbreakHelper {
    static var hasRootPrivileges: Bool { geteuid() == 0 }

    /// На устройстве/в окружении уже есть джейлбрейк или root-права.
    /// В этом случае нельзя запускать эксплойт MacDirtyCow (grant_full_disk_access
    /// патчит и дважды убивает tccd), иначе устройство уходит в перезагрузку.
    static var isJailbreakEnvironment: Bool {
        if geteuid() == 0 || getuid() == 0 { return true }
        let fm = FileManager.default
        return fm.fileExists(atPath: "/var/jb")
            || fm.fileExists(atPath: "/private/var/jb")
    }

    static func isJailbreakMode(selectedExploit: ExploitEngine) -> Bool {
        // Учитываем только явно выбранный движок Jailbreak/Root.
        // Наличие root-прав само по себе не должно переключать выбранный MDC/KFD
        // на джейлбрейк-ветку (иначе MDC-применение уходит в killall -9 SpringBoard
        // и устройство перезагружается).
        let raw = UserDefaults.standard.string(forKey: "selectedExploitEngine") ?? selectedExploit.rawValue
        return selectedExploit == .jailbreak
            || raw.caseInsensitiveCompare("Jailbreak") == .orderedSame
            || raw.caseInsensitiveCompare("Root") == .orderedSame
    }

    private static let binarySearchDirs = [
        "/var/jb/usr/bin",
        "/var/jb/bin",
        "/var/jb/usr/sbin",
        "/usr/bin",
        "/bin",
        "/usr/sbin"
    ]

    private static func resolveExecutable(named name: String) -> String? {
        let fm = FileManager.default
        for dir in binarySearchDirs {
            let candidate = "\(dir)/\(name)"
            if fm.isExecutableFile(atPath: candidate) {
                return candidate
            }
        }
        return nil
    }

    @discardableResult
    static func runBinary(named name: String, args: [String]) -> Int32 {
        #if targetEnvironment(simulator)
        return -1
        #else
        guard let bin = resolveExecutable(named: name) else {
            ExploitLog.warning("Jailbreak", "Исполняемый файл не найден: \(name).")
            return -1
        }
        ExploitLog.debug("Jailbreak", "Запуск \(bin) \(args.joined(separator: " ")).")
        var pid: pid_t = 0
        let argv = [bin] + args
        let cArgs: [UnsafeMutablePointer<CChar>?] = argv.map { strdup($0) } + [nil]
        defer {
            for ptr in cArgs where ptr != nil {
                free(ptr)
            }
        }
        guard posix_spawn(&pid, bin, nil, nil, cArgs, environ) == 0 else {
            ExploitLog.error("Jailbreak", "posix_spawn не удался для \(bin) (errno \(errno)).")
            return -1
        }
        var status: Int32 = 0
        while waitpid(pid, &status, 0) < 0 {
            if errno != EINTR { break }
        }
        if (status & 0x7f) == 0 {
            let code = (status >> 8) & 0xff
            if code == 0 {
                ExploitLog.debug("Jailbreak", "Команда \(name) выполнена успешно.")
            } else {
                ExploitLog.warning("Jailbreak", "Команда \(name) завершилась с кодом \(code).")
            }
            return code
        }
        ExploitLog.error("Jailbreak", "Команда \(name) завершилась сигналом \(status & 0x7f).")
        return -1
        #endif
    }

    private static func file(at path: String, exactlyMatches data: Data) -> Bool {
        guard let written = try? Data(contentsOf: URL(fileURLWithPath: path)) else { return false }
        return written == data
    }



    static func writeFontTarget(data: Data, to targetPath: String, allowCreateIfMissing: Bool) -> (ok: Bool, reason: String) {
        #if targetEnvironment(simulator)
        return (false, "simulator")
        #else
        let fm = FileManager.default
        let targetURL = URL(fileURLWithPath: targetPath)
        let parentDir = targetURL.deletingLastPathComponent().path

        if !fm.fileExists(atPath: targetPath) && !allowCreateIfMissing {
            return (false, "missing(\(targetPath))")
        }

        let parentCreated = !fm.fileExists(atPath: parentDir)
        if parentCreated {
            try? fm.createDirectory(atPath: parentDir, withIntermediateDirectories: true)
            if !fm.fileExists(atPath: parentDir) {
                _ = runBinary(named: "mkdir", args: ["-p", parentDir])
            }
        }
        // Каталог мог быть создан ранее из-под root. Всегда возвращаем ему
        // владельца mobile, иначе приложение, запущенное от mobile (TrollStore),
        // не сможет создавать в нём файлы шрифтов.
        if fm.fileExists(atPath: parentDir) {
            _ = chown(parentDir, 501, 501)
            _ = chmod(parentDir, 0o755)
        }

        let payload = data
        if fm.fileExists(atPath: targetPath) {
            let fd = open(targetPath, O_WRONLY)
            if fd >= 0 {
                let totalBytes = payload.count
                let written = payload.withUnsafeBytes { rawBuffer -> Int in
                    guard let ptr = rawBuffer.baseAddress, totalBytes > 0 else { return 0 }
                    var offset = 0
                    while offset < totalBytes {
                        let n = write(fd, ptr.advanced(by: offset), totalBytes - offset)
                        if n <= 0 {
                            if errno == EINTR { continue }
                            break
                        }
                        offset += n
                    }
                    return offset
                }
                if written == totalBytes {
                    _ = ftruncate(fd, off_t(totalBytes))
                    _ = fsync(fd)
                }
                close(fd)
                if written == totalBytes && totalBytes > 0 {
                    _ = chown(targetPath, 501, 501)
                    _ = chmod(targetPath, 0o644)
                    if file(at: targetPath, exactlyMatches: payload) {
                        return (true, "fd_overwrite_verified")
                    }
                }
            }
        }

        do {
            try payload.write(to: targetURL, options: [.noFileProtection])
            _ = chown(targetPath, 501, 501)
            _ = chmod(targetPath, 0o644)
            if file(at: targetPath, exactlyMatches: payload) {
                return (true, "direct_verified")
            }
            throw CocoaError(.fileWriteUnknown)
        } catch let writeErr {
            let tempURL = fm.temporaryDirectory.appendingPathComponent("jb_font_\(UUID().uuidString).ttf")
            do {
                try payload.write(to: tempURL, options: [.atomic])
            } catch {
                return (false, "tempErr=\(error.localizedDescription)")
            }
            defer { try? fm.removeItem(at: tempURL) }

            if fm.fileExists(atPath: tempURL.path) && fm.fileExists(atPath: parentDir) {
                let cpRC = runBinary(named: "cp", args: ["-f", tempURL.path, targetPath])
                if cpRC == 0 {
                    _ = chown(targetPath, 501, 501)
                    _ = chmod(targetPath, 0o644)
                    if file(at: targetPath, exactlyMatches: payload) {
                        return (true, "cp_verified")
                    }
                }
            }

            let writeResult = SwissKnifeManager.shared.overwriteSystemFile(target: targetPath, data: payload)
            if writeResult.ok && file(at: targetPath, exactlyMatches: payload) {
                return (true, "swissknife_verified")
            }

            let errNum = errno
            let errStr = String(cString: strerror(errNum))
            return (false, "writeErr=\(writeErr.localizedDescription); swissknife=\(writeResult.ok); verification=failed; errno=\(errNum)(\(errStr))")
        }
        #endif
    }

    @discardableResult
    static func triggerRespringIfPossible() -> Bool {
        #if targetEnvironment(simulator)
        return false
        #else
        if resolveExecutable(named: "sbreload") != nil {
            return runBinary(named: "sbreload", args: []) == 0
        }
        if runBinary(named: "killall", args: ["-9", "SpringBoard"]) == 0 {
            return true
        }
        if SKKillProcessNamed("SpringBoard", SIGKILL) {
            return true
        }
        return runBinary(named: "launchctl", args: ["kickstart", "-k", "system/com.apple.SpringBoard"]) == 0
        #endif
    }
}



struct FontCustomizerView: View {
    @ObservedObject var mgr: SwissKnifeManager

    @AppStorage("selectedExploitEngine") private var selectedExploitRaw: String = ExploitEngine.darkSword.rawValue

    @State private var showingFilePicker = false
    @State private var statusMessage = ""
    @State private var isProcessing = false
    @State private var isSuccess = false
    @State private var hasError = false

    private var selectedExploit: ExploitEngine {
        ExploitEngine(rawValue: selectedExploitRaw) ?? .darkSword
    }

    private var isJailbreakMode: Bool {
        FontJailbreakHelper.isJailbreakMode(selectedExploit: selectedExploit)
    }

    /// Пользовательские файлы-переопределения системного шрифта.
    /// Применение создаёт/перезаписывает только их, а восстановление просто удаляет —
    /// после этого iOS сама возвращает оригинальный системный шрифт.
    ///
    /// hotd0g сюда писать умеет, но это бесполезно: iOS не использует
    /// /var/mobile/Library/Fonts для подмены системного UI-шрифта. Настоящий
    /// SFUI лежит в /System/Library/Fonts на sealed system volume, куда hotd0g
    /// доступа не имеет. Поэтому поддержка шрифтов для hotd0g удалена.
    private let fontOverrideDirectory = "/var/mobile/Library/Fonts"
    private let fontOverrideFileNames = ["SFUI.ttf", "SystemFont.ttf"]

    /// Реальные системные файлы шрифта интерфейса iOS. Одних файлов в
    /// /var/mobile/Library/Fonts недостаточно: на iOS 15/16 система берёт SFUI
    /// из /System/Library/Fonts (на rootless — из/через /var/jb).
    private let systemFontCandidates = [
        "/System/Library/Fonts/CoreUI/SFUI.ttf",
        "/System/Library/Fonts/Core/SFUI.ttf",
        "/System/Library/Fonts/LanguageSupport/SystemFont.ttf",
        "/System/Library/Fonts/Core/SystemFont.ttf",
        "/System/Library/Fonts/SystemFont.ttf",
        "/var/jb/System/Library/Fonts/CoreUI/SFUI.ttf",
        "/var/jb/System/Library/Fonts/Core/SFUI.ttf",
        "/var/jb/System/Library/Fonts/LanguageSupport/SystemFont.ttf"
    ]

    private var fontOverridePaths: [String] {
        fontOverrideFileNames.map { "\(fontOverrideDirectory)/\($0)" }
    }

    private var existingSystemFontPaths: [String] {
        let fm = FileManager.default
        return systemFontCandidates.filter { fm.fileExists(atPath: $0) }
    }

    private var fontBackupDirectory: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Application Support", isDirectory: true)
        return base.appendingPathComponent("SwissKnife/FontOriginals", isDirectory: true)
    }

    private func fontBackupURL(for targetPath: String) -> URL {
        fontBackupDirectory.appendingPathComponent(targetPath.replacingOccurrences(of: "/", with: "_"))
    }

    /// Сохраняет оригинал системного файла один раз, чтобы восстановление
    /// могло вернуть штатный шрифт iOS. Файлы-переопределения в
    /// /var/mobile/Library/Fonts не бэкапятся — они просто удаляются.
    private func backupSystemFontIfNeeded(_ path: String) {
        SafetyNetStore.captureBeforeWrite(
            targetPath: path,
            accessPath: path,
            feature: .fonts,
            engine: nil,
            title: L("Системный шрифт")
        )
        let fm = FileManager.default
        let backupURL = fontBackupURL(for: path)
        if fm.fileExists(atPath: backupURL.path) { return }
        guard let original = try? Data(contentsOf: URL(fileURLWithPath: path)), !original.isEmpty else { return }
        do {
            try fm.createDirectory(at: fontBackupDirectory, withIntermediateDirectories: true)
            try original.write(to: backupURL, options: [.atomic])
        } catch {
            globallogger.log(L("[Шрифт] Не удалось сохранить оригинал %@: %@.", path, Logger.russianDescription(of: error)))
        }
    }



    var body: some View {
        Form {
            fontSelectionSection

            if isProcessing || isSuccess || hasError {
                progressSection
            }

            actionsSection
        }
        .navigationTitle("Системный шрифт")
        .navigationBarTitleDisplayMode(.inline)
        .fileImporter(
            isPresented: $showingFilePicker,
            allowedContentTypes: [.font],
            allowsMultipleSelection: false
        ) { result in
            handleFileSelection(result)
        }
    }



    private var fontSelectionSection: some View {
        Section(header: Text("Выбор файла шрифта")) {
            VStack(alignment: .leading, spacing: 6) {
                Text("Инструкция:")
                    .font(.subheadline.bold())
                Text("Выберите файл шрифта в формате .ttf или .otf.")
                    .font(.caption)
                    .foregroundColor(.secondary)
            }
            .padding(.vertical, 2)

            Button {
                showingFilePicker = true
            } label: {
                ActionRowLabel(
                    title: "Выбрать файл шрифта",
                    systemImage: "folder.badge.plus",
                    isBusy: isProcessing
                )
            }
            .disabled(isProcessing)
        }
    }

    private var progressSection: some View {
        Section {
            RunningProgressBar(
                isSuccess: isSuccess,
                isError: hasError,
                errorMessage: hasError ? statusMessage : nil,
                customStatus: (!hasError && !statusMessage.isEmpty) ? statusMessage : nil,
                isActive: isProcessing
            )
            .listRowInsets(EdgeInsets(top: 10, leading: 16, bottom: 10, trailing: 16))
        }
    }

    private var actionsSection: some View {
        Section(
            header: Text("Действия"),
            footer: Text("Системный шрифт вернётся на свои места.")
                .font(.footnote)
                .foregroundColor(.secondary)
        ) {
            Button(role: .destructive) {
                restoreOriginalFonts()
            } label: {
                ActionRowLabel(
                    title: "Восстановить системный шрифт",
                    systemImage: "arrow.counterclockwise",
                    tint: .red,
                    titleColor: .red
                )
            }
            .disabled(isProcessing)
        }
    }



    private func handleFileSelection(_ result: Result<[URL], Error>) {
        switch result {
        case .success(let urls):
            guard let url = urls.first else { return }
            processAndApply(url: url)
        case .failure(let error):
            hasError = true
            isSuccess = false
            statusMessage = L("Ошибка выбора файла: %@", error.localizedDescription)
        }
    }

    private func processAndApply(url: URL) {
        hasError = false
        isSuccess = false
        isProcessing = true
        statusMessage = L("Патчинг и подготовка шрифта...")

        let currentExploit = selectedExploit
        guard currentExploit.supports(.fonts, sandboxReady: mgr.sbxready) else {
            isProcessing = false
            isSuccess = false
            hasError = true
            statusMessage = L("Движок %@ не поддерживает замену системных шрифтов. Файлы не изменены.", currentExploit.rawValue)
            return
        }
        let useMacDirtyCow = (currentExploit == .macDirtyCow)
        let useJailbreak = FontJailbreakHelper.isJailbreakMode(selectedExploit: currentExploit)

        DispatchQueue.global(qos: .userInitiated).async {
            let accessing = url.startAccessingSecurityScopedResource()
            defer { if accessing { url.stopAccessingSecurityScopedResource() } }

            do {
                let rawData = try Data(contentsOf: url)
                guard FontPatcher.canPatch(data: rawData) else {
                    throw NSError(
                        domain: "SwissKnife.Fonts",
                        code: 2,
                        userInfo: [NSLocalizedDescriptionKey: L("Нужен корректный шрифт TrueType или OpenType с таблицей name. WOFF/WOFF2, TTC и повреждённые файлы не применяются.")]
                    )
                }
                PresetAssetStore.saveCurrentFont(data: rawData, fileExtension: url.pathExtension)
                let patchedData = FontPatcher.patch(data: rawData)

                if useJailbreak {
                    self.applyViaJailbreak(data: patchedData)
                } else if useMacDirtyCow {
                    self.applyViaMacDirtyCow(data: patchedData, retryAfterGrant: false)
                } else if currentExploit == .kfd {
                    self.applyViaKFD(data: patchedData)
                } else {
                    self.applyViaDirectWrite(data: patchedData, useMacDirtyCowRespring: false)
                }
            } catch {
                DispatchQueue.main.async {
                    self.isProcessing = false
                    self.hasError = true
                    self.statusMessage = L("Не удалось подготовить шрифт: %@", error.localizedDescription)
                }
            }
        }
    }

    private func applyViaKFD(data: Data) {
        DispatchQueue.main.async {
            self.statusMessage = L("Запись шрифта через KFD...")
        }

        var successCount = 0
        var firstError = ""
        do {
            try SystemFileAccess.withAccess(engine: .kfd, targetPath: fontOverrideDirectory, createDir: true, requireWritable: true) { accessibleDir in
                for name in fontOverrideFileNames {
                    let target = (accessibleDir as NSString).appendingPathComponent(name)
                    do {
                        try SystemFileAccess.verifiedWrite(data: data, targetPath: target, createIfMissing: true)
                        successCount += 1
                        globallogger.log(L("[Шрифт/KFD] Шрифт записан и проверен: %@.", target))
                    } catch {
                        if firstError.isEmpty { firstError = "\(target): \(error.localizedDescription)" }
                        globallogger.log(L("[Шрифт/KFD] Не удалось изменить %@: %@.", target, Logger.russianDescription(of: error)))
                    }
                }
            }
        } catch {
            firstError = error.localizedDescription
            globallogger.log(L("[Шрифт/KFD] Не удалось получить доступ к каталогу шрифтов: %@.", Logger.russianDescription(of: error)))
        }

        // Дополнительно перезаписываем реальные системные файлы шрифта через KFD.
        let groupedSystemPaths = Dictionary(grouping: existingSystemFontPaths) {
            URL(fileURLWithPath: $0).deletingLastPathComponent().path
        }
        for (directory, paths) in groupedSystemPaths {
            do {
                try SystemFileAccess.withAccess(engine: .kfd, targetPath: directory, createDir: false, requireWritable: true) { accessibleDir in
                    for path in paths {
                        let name = URL(fileURLWithPath: path).lastPathComponent
                        let target = (accessibleDir as NSString).appendingPathComponent(name)
                        backupSystemFontIfNeeded(path)
                        do {
                            try SystemFileAccess.verifiedWrite(data: data, targetPath: target, createIfMissing: false)
                            successCount += 1
                            globallogger.log(L("[Шрифт/KFD] Системный шрифт записан и проверен: %@.", target))
                        } catch {
                            if firstError.isEmpty { firstError = "\(target): \(error.localizedDescription)" }
                            globallogger.log(L("[Шрифт/KFD] Не удалось изменить %@: %@.", target, Logger.russianDescription(of: error)))
                        }
                    }
                }
            } catch {
                if firstError.isEmpty { firstError = error.localizedDescription }
                globallogger.log(L("[Шрифт/KFD] Не удалось получить доступ к %@: %@.", directory, Logger.russianDescription(of: error)))
            }
        }

        if successCount > 0 {
            purgeCachesComplete()
            killDaemon(named: "fontservicesd")
            killDaemon(named: "cfprefsd")
        }

        DispatchQueue.main.async {
            self.isProcessing = false
            if successCount > 0 {
                self.isSuccess = true
                self.hasError = false
                self.statusMessage = L("Шрифт успешно применён через KFD (%@).", String(successCount))
            } else {
                self.isSuccess = false
                self.hasError = true
                self.statusMessage = firstError.isEmpty ? L("Не удалось применить шрифт.") : L("Ошибка: %@", firstError)
            }
        }
    }

    private func applyViaJailbreak(data: Data) {
        DispatchQueue.main.async {
            self.statusMessage = L("Применение шрифта (Jailbreak)...")
        }

        var successCount = 0
        var lastError = ""

        let targets = existingSystemFontPaths + fontOverridePaths
        for path in targets {
            let isOverride = path.hasPrefix(fontOverrideDirectory + "/")
            if !isOverride { backupSystemFontIfNeeded(path) }
            let res = FontJailbreakHelper.writeFontTarget(data: data, to: path, allowCreateIfMissing: isOverride)
            if res.ok {
                successCount += 1
                globallogger.log(L("[Шрифт/Jailbreak] Проверенная запись: %@ (%@).", path, res.reason))
            } else if lastError.isEmpty {
                lastError = "\(path): \(res.reason)"
            }
        }

        purgeCachesComplete()
        killDaemon(named: "fontservicesd")
        killDaemon(named: "cfprefsd")
        usleep(300_000)

        DispatchQueue.main.async {
            self.isProcessing = false
            if successCount > 0 {
                self.isSuccess = true
                self.statusMessage = L("Шрифт успешно применён (%@).", String(successCount))
            } else {
                self.hasError = true
                self.isSuccess = false
                self.statusMessage = lastError.isEmpty ? L("Не удалось применить шрифт.") : L("Ошибка: %@", lastError)
            }
        }
    }

    /// Применение через MacDirtyCow: перезаписывает существующие системные
    /// файлы шрифтов без изменения их размера (плюс пробует файлы-переопределения).
    /// Полный доступ к диску (патч tccd) запрашивается только как крайняя мера
    /// и никогда — при наличии джейлбрейка/root, иначе устройство перезагружается.
    private func applyViaMacDirtyCow(data: Data, retryAfterGrant: Bool) {
        DispatchQueue.main.async {
            self.statusMessage = L("MacDirtyCow перезапись шрифта...")
        }

        var successCount = 0
        var lastError = ""
        for path in existingSystemFontPaths {
            backupSystemFontIfNeeded(path)
            if overwriteTargetViaMDC(path: path, sourceData: data) {
                successCount += 1
                globallogger.log(L("[Шрифт/MDC] Системный шрифт перезаписан: %@.", path))
            } else if lastError.isEmpty {
                lastError = L("%@: MacDirtyCow не смог перезаписать файл", path)
            }
        }
        for path in fontOverridePaths {
            let res = FontJailbreakHelper.writeFontTarget(data: data, to: path, allowCreateIfMissing: true)
            if res.ok {
                successCount += 1
                globallogger.log(L("[Шрифт/MDC] Файл-переопределение записан: %@ (%@).", path, res.reason))
            }
        }

        if successCount == 0, !retryAfterGrant, !FontJailbreakHelper.isJailbreakEnvironment {
            ensureMacDirtyCowDiskAccess {
                self.applyViaMacDirtyCow(data: data, retryAfterGrant: true)
            }
            return
        }

        purgeCachesComplete()
        killDaemon(named: "fontservicesd")
        killDaemon(named: "cfprefsd")

        DispatchQueue.main.async {
            self.isProcessing = false
            if successCount > 0 {
                self.isSuccess = true
                self.hasError = false
                self.statusMessage = L("Шрифт применён через MacDirtyCow (%@). Выполняется Respring...", String(successCount))
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) {
                    self.performMacDirtyCowRespring()
                }
            } else {
                self.hasError = true
                self.isSuccess = false
                self.statusMessage = lastError.isEmpty ? L("MacDirtyCow не смог перезаписать шрифт.") : L("Ошибка: %@", lastError)
            }
        }
    }

    private func applyViaDirectWrite(data: Data, useMacDirtyCowRespring: Bool) {
        DispatchQueue.main.async {
            self.statusMessage = L("Запись шрифта в систему...")
        }

        var successCount = 0
        var lastError = ""
        let targets = existingSystemFontPaths + fontOverridePaths
        for path in targets {
            let isOverride = path.hasPrefix(fontOverrideDirectory + "/")
            if !isOverride { backupSystemFontIfNeeded(path) }
            let res = FontJailbreakHelper.writeFontTarget(data: data, to: path, allowCreateIfMissing: isOverride)
            if res.ok {
                successCount += 1
                globallogger.log(L("[Шрифт] Шрифт записан и проверен: %@ (%@).", path, res.reason))
            } else if lastError.isEmpty {
                lastError = "\(path): \(res.reason)"
            }
        }

        purgeCachesComplete()
        killDaemon(named: "fontservicesd")
        killDaemon(named: "cfprefsd")

        DispatchQueue.main.async {
            self.isProcessing = false
            if successCount > 0 {
                self.isSuccess = true
                self.hasError = false
                self.statusMessage = L("Шрифт успешно применён (%@)! Выполняется Respring...", String(successCount))
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) {
                    if useMacDirtyCowRespring {
                        self.performMacDirtyCowRespring()
                    } else {
                        self.mgr.respring()
                    }
                }
            } else {
                self.hasError = true
                self.isSuccess = false
                self.statusMessage = lastError.isEmpty ? L("Не удалось записать шрифт в систему.") : L("Ошибка: %@", lastError)
            }
        }
    }

    /// Удаляет пользовательские файлы-переопределения шрифта. Оригинальный
    /// системный шрифт остаётся нетронутым и снова используется системой.
    private func removeFontOverrides(engine: ExploitEngine, jailbreak: Bool) -> (removed: Int, firstError: String) {
        let fm = FileManager.default
        var removed = 0
        var firstError = ""

        func removeOverrides(in directory: String) {
            for name in fontOverrideFileNames {
                let path = (directory as NSString).appendingPathComponent(name)
                guard fm.fileExists(atPath: path) else { continue }
                do {
                    try fm.removeItem(atPath: path)
                    removed += 1
                    globallogger.log(L("[Шрифт] Файл шрифта удалён: %@.", path))
                } catch {
                    if firstError.isEmpty { firstError = "\(path): \(error.localizedDescription)" }
                    globallogger.log(L("[Шрифт] Не удалось удалить %@: %@.", path, Logger.russianDescription(of: error)))
                }
            }
        }

        if engine == .kfd {
            if fm.fileExists(atPath: fontOverrideDirectory) {
                do {
                    try SystemFileAccess.withAccess(engine: .kfd, targetPath: fontOverrideDirectory, createDir: false, requireWritable: true) { accessibleDir in
                        removeOverrides(in: accessibleDir)
                    }
                } catch {
                    if firstError.isEmpty { firstError = error.localizedDescription }
                    globallogger.log(L("[Шрифт/KFD] Не удалось получить доступ к каталогу шрифтов для удаления: %@.", Logger.russianDescription(of: error)))
                }
            }
        } else {
            removeOverrides(in: fontOverrideDirectory)
            if jailbreak && removed == 0 && !firstError.isEmpty {
                for name in fontOverrideFileNames {
                    let path = (fontOverrideDirectory as NSString).appendingPathComponent(name)
                    if FontJailbreakHelper.runBinary(named: "rm", args: ["-f", path]) == 0, !fm.fileExists(atPath: path) {
                        firstError = ""
                        break
                    }
                }
            }
        }

        return (removed, firstError)
    }

    /// Возвращает оригиналы системных файлов шрифта, если они были изменены
    /// (например, в режиме Jailbreak или MacDirtyCow). Файлы-переопределения
    /// к этому моменту уже удалены.
    private func restoreSystemFontOriginals(engine: ExploitEngine, jailbreak: Bool) -> (restored: Int, firstError: String) {
        let fm = FileManager.default
        var restored = 0
        var firstError = ""

        for path in systemFontCandidates {
            let backupURL = fontBackupURL(for: path)
            guard fm.fileExists(atPath: backupURL.path),
                  let original = try? Data(contentsOf: backupURL),
                  !original.isEmpty else { continue }

            var ok = false
            var reason = ""

            if engine == .kfd {
                let directory = URL(fileURLWithPath: path).deletingLastPathComponent().path
                let name = URL(fileURLWithPath: path).lastPathComponent
                do {
                    try SystemFileAccess.withAccess(engine: .kfd, targetPath: directory, createDir: false, requireWritable: true) { accessibleDir in
                        let target = (accessibleDir as NSString).appendingPathComponent(name)
                        try SystemFileAccess.verifiedWrite(data: original, targetPath: target, createIfMissing: true)
                    }
                    ok = true
                } catch {
                    reason = error.localizedDescription
                }
            } else if engine == .macDirtyCow {
                if fm.fileExists(atPath: path) {
                    ok = overwriteTargetViaMDC(path: path, sourceData: original)
                    if !ok { reason = L("MacDirtyCow не смог восстановить файл") }
                } else {
                    let res = FontJailbreakHelper.writeFontTarget(data: original, to: path, allowCreateIfMissing: true)
                    ok = res.ok
                    if !ok { reason = res.reason }
                }
            } else {
                let res = FontJailbreakHelper.writeFontTarget(data: original, to: path, allowCreateIfMissing: true)
                ok = res.ok
                if !ok { reason = res.reason }
            }

            if ok {
                restored += 1
                try? fm.removeItem(at: backupURL)
                globallogger.log(L("[Шрифт] Оригинал системного шрифта восстановлен: %@.", path))
            } else if firstError.isEmpty {
                firstError = "\(path): \(reason)"
            }
        }

        return (restored, firstError)
    }

    private func finishFontRestore(engine: ExploitEngine, jailbreak: Bool) {
        let result = removeFontOverrides(engine: engine, jailbreak: jailbreak)
        let originals = restoreSystemFontOriginals(engine: engine, jailbreak: jailbreak)
        let firstError = !result.firstError.isEmpty ? result.firstError : originals.firstError
        purgeCachesComplete()
        killDaemon(named: "fontservicesd")
        killDaemon(named: "cfprefsd")
        if jailbreak { usleep(300_000) }

        DispatchQueue.main.async {
            self.isProcessing = false
            if firstError.isEmpty {
                self.isSuccess = true
                self.hasError = false
                if result.removed > 0 || originals.restored > 0 {
                    self.statusMessage = L("Шрифт восстановлен (файлов: %@). Выполняется Respring...", String(result.removed + originals.restored))
                } else {
                    self.statusMessage = L("Файлы шрифта уже удалены. Выполняется Respring...")
                }
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) {
                    if jailbreak {
                        if !FontJailbreakHelper.triggerRespringIfPossible() {
                            self.mgr.respring()
                        }
                    } else if engine == .macDirtyCow {
                        self.performMacDirtyCowRespring()
                    } else {
                        self.mgr.respring()
                    }
                }
            } else {
                self.hasError = true
                self.isSuccess = false
                self.statusMessage = L("Ошибка: %@", firstError)
            }
        }
    }

    private func restoreOriginalFonts() {
        hasError = false
        isSuccess = false
        isProcessing = true
        statusMessage = L("Восстановление оригинального шрифта...")

        let currentExploit = selectedExploit
        guard currentExploit.supports(.fonts, sandboxReady: mgr.sbxready) else {
            isProcessing = false
            isSuccess = false
            hasError = true
            statusMessage = L("Движок %@ не поддерживает замену системных шрифтов. Файлы не изменены.", currentExploit.rawValue)
            return
        }
        let useMacDirtyCow = (currentExploit == .macDirtyCow)
        let useJailbreak = FontJailbreakHelper.isJailbreakMode(selectedExploit: currentExploit)

        _ = useMacDirtyCow
        DispatchQueue.global(qos: .userInitiated).async {
            // Восстановление через MDC не требует патча tccd/full disk access:
            // системные файлы возвращаются через MDC.overwriteFile, а
            // файлы-переопределения просто удаляются.
            self.finishFontRestore(engine: currentExploit, jailbreak: useJailbreak)
        }
    }

    private func overwriteTargetViaMDC(path: String, sourceData: Data) -> Bool {
        let fm = FileManager.default
        guard fm.fileExists(atPath: path),
              let attrs = try? fm.attributesOfItem(atPath: path),
              let fileSizeNum = attrs[.size] as? NSNumber else {
            return false
        }

        let targetSize = fileSizeNum.intValue
        guard targetSize > 0 else { return false }

        var payload = sourceData
        if payload.count > targetSize {
            payload = payload.prefix(targetSize)
        } else if payload.count < targetSize {
            payload.append(Data(count: targetSize - payload.count))
        }

        do {
            try MDC.overwriteFile(at: path, with: payload, unlockDataAtEnd: true, multipleIterations: false)
            let written = try Data(contentsOf: URL(fileURLWithPath: path))
            return written == payload
        } catch {
            globallogger.log(L("[Шрифт/MacDirtyCow] Не удалось проверить запись %@: %@.", path, Logger.russianDescription(of: error)))
            return false
        }
    }

    private func ensureMacDirtyCowDiskAccess(completion: @escaping () -> Void) {
        grant_full_disk_access { _ in
            completion()
        }
    }

    private func performMacDirtyCowRespring() {
        // Не убиваем SpringBoard через killall -9: на джейлбрейке/непривязанной
        // среде это приводит к полной перезагрузке устройства вместо Respring.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) {
            self.mgr.respring()
        }
    }

    private func killDaemon(named name: String) {
        if FontJailbreakHelper.isJailbreakMode(selectedExploit: selectedExploit) {
            if FontJailbreakHelper.runBinary(named: "killall", args: ["-9", name]) != 0 {
                _ = SKKillProcessNamed(name, SIGKILL)
            }
            return
        }

        var pid: pid_t = 0
        let args: [UnsafeMutablePointer<CChar>?] = [
            strdup("killall"),
            strdup("-9"),
            strdup(name),
            nil
        ]
        defer {
            for arg in args where arg != nil { free(arg) }
        }
        _ = posix_spawnp(&pid, "/usr/bin/killall", nil, nil, args, nil)
        _ = SKKillProcessNamed(name, SIGKILL)
    }

    private func purgeCachesComplete() {
        let fm = FileManager.default
        let paths = [
            "/var/mobile/Library/Caches/com.apple.keyboards",
            "/var/mobile/Library/Caches/com.apple.UIStatusBar",
            "/var/mobile/Library/Caches/com.apple.springboard",
            "/var/mobile/Library/Caches/FontCache",
            "/var/mobile/Library/Caches/com.apple.CoreText",
            "/var/mobile/Library/Caches/com.apple.fontservicesd",
            "/var/root/Library/Caches/FontCache"
        ]

        for path in paths {
            if fm.fileExists(atPath: path) {
                try? fm.removeItem(atPath: path)
            }
        }
    }
}
