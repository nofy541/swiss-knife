import SwiftUI
import UIKit

struct StatusBarCustomizationView: View {
    let engine: ExploitEngine?
    @EnvironmentObject private var mgr: SwissKnifeManager
    @State private var config = StatusBarConfig()
    @State private var confirmed = false
    @State private var busy = false
    @State private var resetting = false
    @State private var message = ""
    @State private var failed = false
    @State private var showCheck = false
    @AppStorage("statusBar.lastArchiveConfig") private var saved = Data()

    private var modern: Bool { StatusBarConfig.usesArchive }

    var body: some View {
        Form {
            if modern || StatusBarConfig.supportsLocalRestore {
                if modern { preview }
                Section(header: Text(L("Операторы"))) {
                    TextField(L("Основная SIM"), text: $config.carrier)
                    TextField(L("Вторая SIM / eSIM"), text: $config.secondaryCarrier)
                }.disableAutocorrection(true)
                if modern {
                    archiveControls
                } else {
                    Section(header: Text(L("Уровень сигнала в цифрах"))) {
                        Toggle("Wi-Fi", isOn: $config.numericWifi)
                        Toggle(L("Сотовая сеть"), isOn: $config.numericCellular)
                    }
                }
                Section(header: Text(L("Скрыть значки"))) {
                    ForEach(modern ? StatusBarConfig.archiveIcons : StatusBarConfig.icons, id: \.0) { key, title in
                        Toggle(L(title), isOn: Binding(
                            get: { config.hidden.contains(key) },
                            set: { hide in
                                if hide { config.hidden.insert(key) } else { config.hidden.remove(key) }
                            }
                        ))
                    }
                }
                actions
            } else {
                Text(L("Для этой версии iOS применение на устройстве пока недоступно."))
            }
        }
        .onAppear {
            if modern, let last = try? JSONDecoder().decode(StatusBarConfig.self, from: saved) {
                config = last
            }
        }
        .disabled(busy)
        .navigationBarBackButtonHidden(busy)
        .navigationTitle(L("Строка состояния"))
        .confirmationDialog(L("Сбросить все настройки строки состояния?"), isPresented: $resetting, titleVisibility: .visible) {
            Button(L("Сбросить"), role: .destructive) { submit(.reset) }
        }
    }

    private var preview: some View {
        Section(header: Text(L("Предпросмотр"))) {
            HStack(spacing: 8) {
                Text(config.timeOn ? config.time : "9:41").fontWeight(.semibold)
                Spacer()
                Text(config.carrier).foregroundColor(.secondary)
                Image(systemName: "cellularbars")
                if config.show5G { Text("5G").font(.caption.bold()) }
                if config.batteryOn {
                    ZStack(alignment: .leading) {
                        RoundedRectangle(cornerRadius: 5).fill(Color.secondary.opacity(0.18))
                        RoundedRectangle(cornerRadius: 5).fill(Color.green.opacity(0.7))
                            .frame(width: 46 * CGFloat(config.battery) / 100)
                        Text("\(config.separatePercent ? config.percent : config.battery)%")
                            .font(.caption2.bold()).frame(width: 46)
                    }.frame(width: 46, height: 20)
                } else {
                    Image(systemName: "battery.100")
                }
            }.lineLimit(1).minimumScaleFactor(0.7)
        }
    }

    @ViewBuilder private var archiveControls: some View {
        Section {
            Toggle(L("Показать значок 5G"), isOn: $config.show5G)
            Toggle(L("Полоски сотовой сети"), isOn: $config.gsmOn)
            if config.gsmOn { Stepper("\(config.gsmBars) / 4", value: $config.gsmBars, in: 0...4) }
            Toggle(L("Полоски Wi-Fi"), isOn: $config.wifiOn)
            if config.wifiOn { Stepper("\(config.wifiBars) / 3", value: $config.wifiBars, in: 0...3) }
        } header: {
            Text(L("Сеть"))
        } footer: {
            Text(L("Значок 5G не меняет подключение. При активном Wi-Fi система может скрыть его."))
        }
        Section(header: Text(L("Часы"))) {
            Toggle(L("Свой текст часов"), isOn: $config.timeOn)
            if config.timeOn { TextField("9:41", text: $config.time).disableAutocorrection(true) }
        }
        Section {
            Toggle(L("Изменить вид батареи"), isOn: $config.batteryOn)
            if config.batteryOn {
                percentage(L("Заполнение"), value: $config.battery)
                Toggle(L("Указать проценты отдельно"), isOn: $config.separatePercent)
                if config.separatePercent { percentage(L("Подпись"), value: $config.percent) }
                Button(L("Проверить батарею без записи")) {
                    var battery = StatusBarConfig()
                    battery.batteryOn = true
                    battery.battery = config.battery
                    battery.percent = config.percent
                    battery.separatePercent = config.separatePercent
                    do {
                        _ = try battery.archive()
                        failed = false
                        message = L("Проверка батареи пройдена. Файл не изменён.")
                    } catch {
                        failed = true
                        message = error.localizedDescription
                    }
                    showCheck = true
                }
                .alert(L("Проверка батареи"), isPresented: $showCheck) {
                    Button(L("Скопировать")) { UIPasteboard.general.string = message }
                    Button("OK", role: .cancel) {}
                } message: { Text(message) }
            }
        } header: {
            Text(L("Батарея"))
        } footer: {
            Text(L("Часы и уровень заряда будут статичными. iOS может показывать процент по заполнению и игнорировать отдельную подпись."))
        }
    }

    private func percentage(_ title: String, value: Binding<Int>) -> some View {
        VStack {
            HStack {
                Text(title)
                Spacer()
                Text("\(value.wrappedValue)%").monospacedDigit()
            }
            Slider(value: Binding(get: { Double(value.wrappedValue) }, set: { value.wrappedValue = Int($0) }),
                   in: 0...100, step: 1)
        }
    }

    @ViewBuilder private var actions: some View {
        Section {
            if StatusBarConfig.needsFindMyConfirmation {
                Toggle(L("Я временно отключил «Локатор»"), isOn: $confirmed)
            }
            if busy { ProgressView() }
            Button(L("Применить")) { submit(.apply) }
            if modern { Button(L("Проверить архив на устройстве")) { submit(.inspect) } }
            Button(L("Сбросить настройки строки состояния"), role: .destructive) { resetting = true }
        } footer: {
            Text(L(modern
                ? "После применения или сброса выполните Respring. Проверка сравнивает файл с выбранными настройками."
                : "Нужны файл сопряжения и LocalDevVPN. После операции снова включите «Локатор», если отключали его."))
        }
        .disabled(StatusBarConfig.needsFindMyConfirmation && !confirmed)
        Section {
            if !message.isEmpty {
                Text(message).foregroundColor(failed ? .red : .primary)
                    .fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
            }
            Button("Respring") { mgr.respring() }
        }
    }

    private func submit(_ operation: StatusBarStore.Operation) {
        busy = true
        failed = false
        message = ""
        let snapshot = config
        let selected = engine
        Task { @MainActor in
            defer { busy = false; confirmed = false }
            do {
                if modern {
                    message = try await Task.detached(priority: .userInitiated) {
                        try StatusBarStore.run(operation, config: snapshot, engine: selected)
                    }.value
                    if operation == .apply { saved = try JSONEncoder().encode(snapshot) }
                    if operation == .reset { saved = Data() }
                } else {
                    try await SparseRestoreEngine.restoreStatusBar(snapshot, reset: operation == .reset)
                    message = L("Передача завершена. Выполните Respring и проверьте результат.")
                }
                if operation == .reset { config = StatusBarConfig() }
            } catch {
                failed = true
                message = error.localizedDescription
                if StatusBarConfig.needsFindMyConfirmation {
                    message += " " + L("Проверьте, отключён ли «Локатор» на время восстановления.")
                }
            }
        }
    }
}
