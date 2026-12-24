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
    @State private var loaded = false
    @State private var showRestart = false
    @State private var activeID: UUID?
    @State private var stage = ""
    @State private var worker: Task<String, Error>?
    @AppStorage("statusBar.lastArchiveConfig") private var saved = Data()

    private var modern: Bool { StatusBarConfig.usesArchive }

    var body: some View {
        Form {
            if modern || StatusBarConfig.supportsLocalRestore {
                if modern { preview }
                Section {
                    TextField(L("Основная SIM"), text: $config.carrier)
                    if modern && (config.carrierOn || config.show5G || config.gsmOn || config.carrierBadgeOn) {
                        Button(L("Вернуть системную сеть SIM 1")) { config.restorePrimarySIM() }
                    }
                    TextField(L("Вторая SIM / eSIM"), text: $config.secondaryCarrier)
                    if modern && (config.secondaryCarrierOn || config.secondaryGsmOn || config.secondaryCarrierBadgeOn) {
                        Button(L("Вернуть системную сеть SIM 2")) { config.restoreSecondarySIM() }
                    }
                } header: {
                    Text(L("Операторы"))
                } footer: {
                    if modern {
                        Text(L("Очистите поле для отмены замены имени. Возврат системной сети также отключит подмену 5G и делений выбранной SIM. Затем нажмите «Применить»."))
                    }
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
            guard !loaded else { return }
            loaded = true
            if modern, let last = try? JSONDecoder().decode(StatusBarConfig.self, from: saved) {
                config = last
            }
        }
        .disabled(busy)
        .overlay {
            if activeID != nil {
                VStack(spacing: 14) {
                    ProgressView()
                    Text(stage).font(.headline)
                    Button(L("Прекратить ожидание")) { stopWaiting() }
                }
                .padding(24)
                .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 18))
            }
        }
        .navigationBarBackButtonHidden(busy)
        .navigationTitle(L("Строка состояния"))
        .alert(L("Перезагрузите iPhone"), isPresented: $showRestart) {
            Button("OK", role: .cancel) {}
        } message: { Text(message) }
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
                    submit(.checkBattery)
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
            if busy && !modern { ProgressView() }
            Button(L("Применить")) {
                if modern && !config.hasOverrides { resetting = true }
                else { submit(.apply) }
            }
            if modern {
                Button(L("Проверить архив на устройстве")) { submit(.inspect) }
                if let last = try? JSONDecoder().decode(StatusBarConfig.self, from: saved) {
                    Button(L("Загрузить последние записанные настройки")) {
                        config = last
                        failed = false
                        message = L("Настройки загружены в редактор. Для записи нажмите «Применить».")
                    }
                }
            }
            Button(L("Сбросить настройки строки состояния"), role: .destructive) { resetting = true }
        } footer: {
            Text(L(modern
                ? "После применения или сброса полностью перезагрузите iPhone. Respring может вернуть прежнее имя."
                : "Нужны файл сопряжения и LocalDevVPN. После операции снова включите «Локатор», если отключали его."))
        }
        .disabled(StatusBarConfig.needsFindMyConfirmation && !confirmed)
        Section {
            if !message.isEmpty {
                Text(message).foregroundColor(failed ? .red : .primary)
                    .fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
            }
            if !modern { Button("Respring") { mgr.respring() } }
        }
    }

    private func stopWaiting() {
        guard activeID != nil else { return }
        activeID = nil
        worker?.cancel()
        worker = nil
        busy = false
        failed = true
        message = L("Ожидание остановлено на этапе «%@». Если запись уже началась, проверьте архив перед повторным применением.", stage)
    }

    private func submit(_ operation: StatusBarStore.Operation) {
        guard !busy else { return }
        busy = true
        failed = false
        message = ""
        let snapshot = modern ? config.normalized : config
        let selected = engine
        if modern {
            let id = UUID()
            activeID = id
            stage = L("Подготовка")
            let job = Task.detached(priority: .userInitiated) {
                try StatusBarStore.run(operation, config: snapshot, engine: selected) { step in
                    Task { @MainActor in
                        if activeID == id { stage = step }
                    }
                }
            }
            worker = job
            let timer = Task { @MainActor in
                try await Task.sleep(nanoseconds: 20_000_000_000)
                if activeID == id { stopWaiting() }
            }
            Task { @MainActor in
                let result = await job.result
                timer.cancel()
                guard activeID == id else { return }
                activeID = nil
                worker = nil
                busy = false
                do {
                    message = try result.get()
                    if operation == .apply {
                        saved = try JSONEncoder().encode(snapshot)
                        config = snapshot
                        showRestart = true
                    } else if operation == .reset {
                        saved = Data()
                        config = StatusBarConfig()
                        showRestart = true
                    }
                } catch {
                    failed = true
                    message = error.localizedDescription
                }
                if operation == .checkBattery { showCheck = true }
            }
            return
        }
        Task { @MainActor in
            defer { busy = false; confirmed = false }
            do {
                try await SparseRestoreEngine.restoreStatusBar(snapshot, reset: operation == .reset)
                message = L("Передача завершена. Выполните Respring и проверьте результат.")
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
