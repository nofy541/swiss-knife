




import SwiftUI
import UIKit
import UniformTypeIdentifiers



let g_isunsupported: Bool = isunsupported()
var weonadebugbuild_pjbweouttahereexclamationmark: Bool = false



@main
struct SwissKnifeApp: App {
    @StateObject private var mgr = SwissKnifeManager.shared
    @Environment(\.scenePhase) private var scenePhase
    
    @AppStorage("selectedMethod") private var selectedMethod: method = .hybrid
    @AppStorage("keepAlive") private var keepalive: Bool = false
    @AppStorage("logsdisplaymode") private var logsdisplaymode: logsdisplaymode = .toolbar
    @AppStorage("selectedAppLanguage") private var selectedAppLanguage: String = ""
    
    init() {
        AppLocalization.bootstrap()

        #if DEBUG
        weonadebugbuild_pjbweouttahereexclamationmark = true
        #endif

        swizzleDocumentPicker()

        if keepalive {
            toggleka()
        }

        globallogger.capture()


        AirliftLoggerBridge.shared.setup()
        EscapeLogBridge.install()
    }
    
    var body: some Scene {
        WindowGroup {
            ContentView()
                .id(selectedAppLanguage)
                .environment(\.locale, Locale(identifier: AppLocalization.selectedLanguageCode))
                .environmentObject(mgr)
                .overlay {
                    if mgr.showrespring {
                        RespringView()
                            .brightness(-1.0)
                            .ignoresSafeArea()
                    }
                }
                .sheet(isPresented: logsSheetBinding) {
                    LogsView(logger: globallogger)
                }
                .onAppear {
                    initializeKernelSubsystems()
                    if geteuid() == 0 {
                        DispatchQueue.global(qos: .utility).async {
                            AppStoragePermissions.repairIfRoot()
                        }
                    }
                }
                .onOpenURL { url in
                    if url.scheme?.lowercased() == "swissknife" {
                        _ = PresetManager.shared.handleDeepLink(url)
                    } else {
                        handleIncomingFile(url)
                    }
                }

                .onChange(of: scenePhase) { newPhase in
                    handleScenePhaseChange(newPhase)
                }
        }
    }
}



private extension SwissKnifeApp {
    var logsSheetBinding: Binding<Bool> {
        Binding(
            get: { logsdisplaymode == .toolbar && mgr.showLogs },
            set: { mgr.showLogs = $0 }
        )
    }

    func initializeKernelSubsystems() {
        if !isunsupported() {
            init_offsets()
            offsets_init()
            mgr.hasOffsets = emergencyfixfunctiontobereplacedlateronquestionmark()
        }
        ExploitLog.info("Swiss Knife", "Запуск приложения. Движок: \(ExploitEngine.selected.rawValue), iOS \(ProcessInfo.processInfo.operatingSystemVersionString).", category: .app)
    }

    func handleScenePhaseChange(_ phase: ScenePhase) {
        switch phase {
        case .inactive, .background:
            if mgr.showrespring {
                mgr.cancelRespringWatchdog()
            }
            handleBackgroundTransition()
            globallogger.stopcapture()
        case .active:
            if mgr.showrespring {
                mgr.dismissRespringOverlay()
            }
            globallogger.capture()
        @unknown default:
            break
        }
    }

    func handleBackgroundTransition() {
        guard mgr.rcready else { return }
        let keepSpringBoardRemoteCallAlive = UserDefaults.standard.bool(forKey: "keepSpringBoardRemoteCallAliveIOS16")
        if isIOS16() && keepSpringBoardRemoteCallAlive {
            return
        }

        var bgTask: UIBackgroundTaskIdentifier = .invalid

        bgTask = UIApplication.shared.beginBackgroundTask(withName: "RemoteCallCleanup") {
            endBackgroundTask(&bgTask)
        }

        mgr.rcdestroy {
            self.endBackgroundTask(&bgTask)
        }
    }

    func endBackgroundTask(_ task: inout UIBackgroundTaskIdentifier) {
        guard task != .invalid else { return }
        UIApplication.shared.endBackgroundTask(task)
        task = .invalid
    }

    func swizzleDocumentPicker() {
        guard let fixMethod = class_getInstanceMethod(
            UIDocumentPickerViewController.self,
            #selector(UIDocumentPickerViewController.fix_init(forOpeningContentTypes:asCopy:))
        ),
        let origMethod = class_getInstanceMethod(
            UIDocumentPickerViewController.self,
            #selector(UIDocumentPickerViewController.init(forOpeningContentTypes:asCopy:))
        ) else { return }

        method_exchangeImplementations(origMethod, fixMethod)
    }

    func handleIncomingFile(_ url: URL) {
        let ext = url.pathExtension.lowercased()
        if ext == "swissprofile" {
            let accessing = url.startAccessingSecurityScopedResource()
            let documentsDir = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first!
            let destinationURL = documentsDir.appendingPathComponent(url.lastPathComponent)
            try? FileManager.default.removeItem(at: destinationURL)
            do {
                try FileManager.default.copyItem(at: url, to: destinationURL)
            } catch {
                if let data = try? Data(contentsOf: url), !data.isEmpty {
                    try? data.write(to: destinationURL, options: [.atomic])
                }
            }
            if accessing { url.stopAccessingSecurityScopedResource() }

            _Concurrency.Task { @MainActor in
                do {
                    let profile = try await PresetManager.shared.importProfileFile(from: destinationURL)
                    PresetManager.shared.notice = L("Импортирован пресет «%@».", profile.name)
                } catch {
                    PresetManager.shared.errorMessage = L("Не удалось импортировать пресет: %@", error.localizedDescription)
                }
                NotificationCenter.default.post(name: .swissKnifeOpenPresets, object: nil)
            }
            return
        }
        if ext == "passthm" || ext == "tendies" {
            let accessing = url.startAccessingSecurityScopedResource()
            defer { if accessing { url.stopAccessingSecurityScopedResource() } }

            let documentsDir = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first!
            let destinationURL = documentsDir.appendingPathComponent(url.lastPathComponent)
            try? FileManager.default.removeItem(at: destinationURL)

            do {
                try FileManager.default.copyItem(at: url, to: destinationURL)
                NotificationCenter.default.post(
                    name: NSNotification.Name("SwissKnifeOpenImportedFile"),
                    object: destinationURL,
                    userInfo: ["type": ext]
                )
            } catch {
                // Fallback: read data directly and write to destination
                if let data = try? Data(contentsOf: url), !data.isEmpty {
                    try? data.write(to: destinationURL, options: [.atomic, .completeFileProtectionUnlessOpen])
                    NotificationCenter.default.post(
                        name: NSNotification.Name("SwissKnifeOpenImportedFile"),
                        object: destinationURL,
                        userInfo: ["type": ext]
                    )
                }
            }
        }
    }
}



extension UIDocumentPickerViewController {
    @objc func fix_init(forOpeningContentTypes contentTypes: [UTType], asCopy: Bool) -> UIDocumentPickerViewController {
        return fix_init(forOpeningContentTypes: contentTypes, asCopy: true)
    }
}



extension String: @retroactive Error {}
