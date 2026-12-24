import SwiftUI
import UniformTypeIdentifiers

private struct StatusBarDocument: FileDocument {
    static var readableContentTypes: [UTType] { [.propertyList] }
    let data: Data
    init(data: Data) { self.data = data }
    init(configuration: ReadConfiguration) throws {
        guard let bytes = configuration.file.regularFileContents else { throw CocoaError(.fileReadCorruptFile) }
        data = bytes
    }
    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: data)
    }
}

struct StatusBarCustomizationView: View {
    @EnvironmentObject private var mgr: SwissKnifeManager
    @State private var config = StatusBarConfig()
    @State private var confirmed = false
    @State private var busy = false
    @State private var resetting = false
    @State private var message = ""
    @State private var document: StatusBarDocument?
    @State private var exporting = false

    var body: some View {
        Form {
            Section(header: Text(L("Операторы"))) {
                TextField(L("Основная SIM"), text: $config.carrier)
                TextField(L("Вторая SIM / eSIM"), text: $config.secondaryCarrier)
            }.disableAutocorrection(true)
            Section(header: Text(L("Уровень сигнала в цифрах"))) {
                Toggle("Wi-Fi", isOn: $config.numericWifi)
                Toggle(L("Сотовая сеть"), isOn: $config.numericCellular)
            }
            Section(header: Text(L("Скрыть значки"))) {
                ForEach(StatusBarConfig.icons, id: \.0) { key, title in
                    Toggle(L(title), isOn: Binding(
                        get: { config.hidden.contains(key) },
                        set: { hide in
                            if hide { config.hidden.insert(key) } else { config.hidden.remove(key) }
                        }
                    ))
                }
            }
            Section {
                if StatusBarConfig.needsFindMyConfirmation {
                    Toggle(L("Я временно отключил «Локатор»"), isOn: $confirmed)
                }
                if busy { ProgressView() }
                Button(L(StatusBarConfig.supportsLocalRestore ? "Применить" : "Экспортировать для применения")) {
                    submit(reset: false)
                }
                Button(L("Сбросить настройки строки состояния"), role: .destructive) { resetting = true }
            } footer: {
                Text(L(StatusBarConfig.supportsLocalRestore
                    ? "Нужны файл сопряжения и LocalDevVPN. После операции снова включите «Локатор», если отключали его."
                    : "Применение и сброс через USB на компьютере. Экспортируйте plist и передайте его в modules.statusbar_tweak с --apply. Нужны режим разработчика и права администратора."))
            }
            .disabled(StatusBarConfig.needsFindMyConfirmation && !confirmed)
            Section {
                if !message.isEmpty { Text(message) }
                Button("Respring") { mgr.respring() }
            } footer: {
                Text(L("Экспериментальная функция. iOS может проигнорировать настройки даже после успешной передачи."))
            }
        }
        .disabled(busy)
        .navigationBarBackButtonHidden(busy)
        .navigationTitle(L("Настройка строки состояния"))
        .confirmationDialog(L("Сбросить имена, сигнал и видимость значков?"), isPresented: $resetting, titleVisibility: .visible) {
            Button(L(StatusBarConfig.supportsLocalRestore ? "Сбросить" : "Экспортировать сброс"), role: .destructive) {
                submit(reset: true)
            }
        }
        .fileExporter(isPresented: $exporting, document: document, contentType: .propertyList,
                      defaultFilename: "com.apple.statusbar.domain.plist") { result in
            switch result {
            case .success: message = L("Файл сохранён. Примените его на компьютере через USB.")
            case .failure(let error): message = error.localizedDescription
            }
        }
    }

    private func submit(reset: Bool) {
        message = ""
        guard StatusBarConfig.supportsLocalRestore else {
            do {
                document = StatusBarDocument(data: try config.plist(reset: reset))
                exporting = true
            } catch { message = error.localizedDescription }
            return
        }
        busy = true
        Task { @MainActor in
            defer { busy = false; confirmed = false }
            do {
                try await SparseRestoreEngine.restoreStatusBar(config, reset: reset)
                if reset { config = StatusBarConfig() }
                message = L("Передача завершена. Выполните Respring и проверьте результат.")
            } catch {
                message = error.localizedDescription
                if StatusBarConfig.needsFindMyConfirmation {
                    message += " " + L("Проверьте, отключён ли «Локатор» на время восстановления.")
                }
            }
        }
    }
}
