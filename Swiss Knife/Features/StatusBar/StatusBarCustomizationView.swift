import SwiftUI
import UIKit
import UniformTypeIdentifiers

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
    @State private var noticeTitle = ""
    @State private var activeID: UUID?
    @State private var stage = ""
    @State private var worker: Task<String, Error>?
    @State private var presets: [StatusBarPreset] = []
    @State private var presetName = ""
    @State private var presetDocument: StatusBarPresetDocument?
    @State private var showImporter = false
    @State private var showExporter = false
    @State private var confirmRestore = false
    @State private var backupDate: Date?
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
                    if modern {
                        VStack(alignment: .leading, spacing: 6) {
                            Text(L("Российские операторы · SIM 1 · 5G"))
                                .font(.caption)
                                .foregroundColor(.secondary)
                            ScrollView(.horizontal, showsIndicators: false) {
                                HStack(spacing: 8) {
                                    ForEach(StatusBarCarrierPreset.russian5G) { preset in
                                        let selected = preset.isSelected(in: config)
                                        Button {
                                            applyCarrier(preset)
                                        } label: {
                                            Text(preset.title)
                                                .font(.footnote.weight(.medium))
                                        }
                                        .buttonStyle(.bordered)
                                        .tint(selected ? .green : .blue)
                                        .controlSize(.small)
                                        .accessibilityLabel(L("Оператор %@, 5G", preset.title))
                                        .accessibilityAddTraits(selected ? .isSelected : [])
                                    }
                                }
                                .padding(.vertical, 2)
                            }
                        }
                    }
                } header: {
                    Text(L("Операторы"))
                } footer: {
                    if modern {
                        Text(L("Очистите поле для отмены замены имени. Возврат системной сети также отключит подмену 5G и делений выбранной SIM. Кнопки российских операторов заполняют имя SIM 1, включают значок 5G и полный сигнал — это меняет только отображение в строке состояния. Затем нажмите «Применить»."))
                    }
                }.disableAutocorrection(true)
                if modern {
                    archiveControls
                    presetsSection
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
            presets = StatusBarPresetStore.load()
            backupDate = StatusBarRecovery.backupDate()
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
        .alert(noticeTitle.isEmpty ? L("Перезагрузка iPhone") : noticeTitle, isPresented: $showRestart) {
            Button("OK", role: .cancel) {}
        } message: { Text(message) }
        .confirmationDialog(L("Сбросить все настройки строки состояния?"), isPresented: $resetting, titleVisibility: .visible) {
            Button(L("Сбросить"), role: .destructive) { submit(.reset) }
        }
        .confirmationDialog(L("Вернуть архив из Safety Net?"), isPresented: $confirmRestore, titleVisibility: .visible) {
            Button(L("Восстановить"), role: .destructive) { rollbackFromSafetyNet() }
            Button(L("Отмена"), role: .cancel) {}
        } message: {
            if let backupDate {
                Text(L("Будет восстановлен архив, сохранённый %@. После отката полностью перезагрузите iPhone.", backupDate.formatted(date: .abbreviated, time: .shortened)))
            }
        }
        .fileImporter(isPresented: $showImporter, allowedContentTypes: [.json], allowsMultipleSelection: false) { result in
            importPresets(result)
        }
        .fileExporter(isPresented: $showExporter, document: presetDocument, contentType: .json, defaultFilename: "SwissKnife-StatusBar-Presets") { result in
            switch result {
            case .success:
                failed = false
                message = L("Пресеты экспортированы.")
            case .failure(let error):
                if (error as NSError).code != NSUserCancelledError {
                    failed = true
                    message = L("Не удалось экспортировать пресеты: %@", error.localizedDescription)
                }
            }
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

    @ViewBuilder private var presetsSection: some View {
        Section {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(StatusBarPresetCatalog.builtIn) { preset in
                        Button {
                            loadPreset(preset, builtIn: true)
                        } label: {
                            Label(preset.name, systemImage: "wand.and.stars")
                                .font(.footnote.weight(.medium))
                        }
                        .buttonStyle(.bordered)
                        .tint(.blue)
                    }
                }
                .padding(.vertical, 2)
            }
            ForEach(presets) { preset in
                HStack(spacing: 10) {
                    Button {
                        loadPreset(preset, builtIn: false)
                    } label: {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(preset.name)
                                .foregroundColor(.primary)
                            Text(presetSummary(preset.config))
                                .font(.caption)
                                .foregroundColor(.secondary)
                                .lineLimit(1)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .buttonStyle(.plain)
                    Button(role: .destructive) {
                        deletePreset(preset)
                    } label: {
                        Image(systemName: "trash")
                    }
                    .buttonStyle(.borderless)
                    .accessibilityLabel(L("Удалить пресет"))
                }
            }
            HStack(spacing: 8) {
                TextField(L("Название пресета"), text: $presetName)
                    .textInputAutocapitalization(.sentences)
                Button(L("Сохранить")) { savePreset() }
                    .buttonStyle(.bordered)
                    .disabled(presetName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
            HStack {
                Button { exportPresets() } label: {
                    Label(L("Экспорт"), systemImage: "square.and.arrow.up")
                }
                .disabled(presets.isEmpty)
                Spacer()
                Button { showImporter = true } label: {
                    Label(L("Импорт"), systemImage: "square.and.arrow.down")
                }
            }
            .buttonStyle(.borderless)
        } header: {
            Text(L("Пресеты"))
        } footer: {
            Text(L("Пресет только заполняет редактор. Для записи нажмите «Применить». Экспорт и импорт используют JSON."))
        }
    }

    private func presetSummary(_ config: StatusBarConfig) -> String {
        var parts: [String] = []
        if !config.carrier.isEmpty { parts.append(L("SIM 1: %@", config.carrier)) }
        if !config.secondaryCarrier.isEmpty { parts.append(L("SIM 2: %@", config.secondaryCarrier)) }
        if config.show5G { parts.append("5G") }
        if config.timeOn { parts.append(L("часы %@", config.time)) }
        if config.batteryOn { parts.append(L("батарея %@%%", String(config.battery))) }
        if config.wifiOn { parts.append("Wi-Fi") }
        if !config.hidden.isEmpty { parts.append(L("скрыто значков: %@", String(config.hidden.count))) }
        return parts.isEmpty ? L("без изменений") : parts.joined(separator: " · ")
    }

    private func applyCarrier(_ preset: StatusBarCarrierPreset) {
        preset.apply(to: &config)
        failed = false
        message = L("SIM 1: выбран оператор %@, включены значок 5G и полный сигнал. Нажмите «Применить».", preset.carrierName)
    }

    private func loadPreset(_ preset: StatusBarPreset, builtIn: Bool) {
        config = StatusBarPresetStore.sanitized(preset.config)
        failed = false
        message = L("Пресет «%@» загружен в редактор. Нажмите «Применить».", preset.name)
    }

    private func savePreset() {
        let name = String(presetName.trimmingCharacters(in: .whitespacesAndNewlines).prefix(64))
        guard !name.isEmpty else { return }
        var updated = presets
        if let index = updated.firstIndex(where: { $0.name == name }) {
            updated[index] = StatusBarPreset(id: updated[index].id, name: name, config: config)
        } else {
            updated.append(StatusBarPreset(name: name, config: config))
        }
        do {
            try StatusBarPresetStore.save(updated)
            presets = updated
            presetName = ""
            failed = false
            message = L("Пресет «%@» сохранён.", name)
        } catch {
            failed = true
            message = L("Не удалось сохранить пресет: %@", error.localizedDescription)
        }
    }

    private func deletePreset(_ preset: StatusBarPreset) {
        let updated = presets.filter { $0.id != preset.id }
        do {
            try StatusBarPresetStore.save(updated)
            presets = updated
            failed = false
            message = L("Пресет «%@» удалён.", preset.name)
        } catch {
            failed = true
            message = L("Не удалось удалить пресет: %@", error.localizedDescription)
        }
    }

    private func exportPresets() {
        do {
            presetDocument = StatusBarPresetDocument(data: try StatusBarPresetStore.exportData(presets))
            showExporter = true
        } catch {
            failed = true
            message = L("Не удалось экспортировать пресеты: %@", error.localizedDescription)
        }
    }

    private func importPresets(_ result: Result<[URL], Error>) {
        switch result {
        case .failure(let error):
            if (error as NSError).code != NSUserCancelledError {
                failed = true
                message = L("Не удалось импортировать пресеты: %@", error.localizedDescription)
            }
        case .success(let urls):
            guard let url = urls.first else { return }
            let accessing = url.startAccessingSecurityScopedResource()
            defer { if accessing { url.stopAccessingSecurityScopedResource() } }
            do {
                let imported = try StatusBarPresetStore.importPresets(from: try Data(contentsOf: url))
                var merged = presets
                var usedNames = Set(merged.map { $0.name })
                for item in imported {
                    var name = item.name
                    var suffix = 2
                    while usedNames.contains(name) {
                        name = "\(item.name) (\(suffix))"
                        suffix += 1
                    }
                    usedNames.insert(name)
                    merged.append(StatusBarPreset(name: name, config: item.config))
                }
                if merged.count > 100 { merged = Array(merged.prefix(100)) }
                try StatusBarPresetStore.save(merged)
                presets = merged
                failed = false
                message = L("Импортировано пресетов: %@.", String(imported.count))
            } catch {
                failed = true
                message = L("Не удалось импортировать пресеты: %@", error.localizedDescription)
            }
        }
    }

    private func loadFromDevice() {
        guard !busy, let engine else { return }
        busy = true
        failed = false
        message = ""
        let selected = engine
        Task { @MainActor in
            let result: Result<StatusBarConfig, Error> = await Task.detached(priority: .userInitiated) {
                Result { try StatusBarStore.loadDeviceConfig(engine: selected) }
            }.value
            busy = false
            switch result {
            case .success(let deviceConfig):
                config = StatusBarPresetStore.sanitized(deviceConfig)
                failed = false
                message = L("Настройки прочитаны из архива на устройстве. Проверьте их и нажмите «Применить» для записи.")
            case .failure(let error):
                failed = true
                message = error.localizedDescription
            }
        }
    }

    private func rollbackFromSafetyNet() {
        guard !busy, let engine else { return }
        busy = true
        failed = false
        message = ""
        let removesArchive = StatusBarRecovery.latestRestoreRemovesArchive
        let id = UUID()
        activeID = id
        stage = L("Восстановление из Safety Net")
        let job = Task.detached(priority: .userInitiated) {
            try StatusBarRecovery.restoreLatest(engine: engine) { step in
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
                failed = false
                backupDate = StatusBarRecovery.backupDate()
                if removesArchive {
                    saved = Data()
                    config = StatusBarConfig()
                    finishArchiveRemoval()
                } else {
                    activateApply()
                }
            } catch {
                failed = true
                message = error.localizedDescription
            }
            backupDate = StatusBarRecovery.backupDate()
        }
    }

    private func refreshSpringBoard() {
        failed = false
        message = L("Перезапуск SpringBoard…")
        StatusBarActivation.respring(manager: mgr)
    }

    private func activateApply() {
        failed = false
        message = message + "\n" + L("Перезапуск SpringBoard…")
        _ = UserDefaults.standard.synchronize()
        StatusBarActivation.respring(manager: mgr)
    }

    /// Applies a deleted archive. `systemstatusd` caches the active override in
    /// memory, so a plain respring would write the old values back. Restart that
    /// daemon first; if the sandbox does not allow it, reboot automatically
    /// where root tools exist, otherwise ask for a manual reboot.
    private func finishArchiveRemoval() {
        _ = UserDefaults.standard.synchronize()
        failed = false
        if StatusBarActivation.clearOverrideCacheAndRespring(manager: mgr) {
            message = L("Архив удалён, кэш строки состояния сброшен. Перезапуск SpringBoard…")
            showRestart = false
            return
        }
        if StatusBarActivation.rebootUserspaceIfPossible() {
            message = L("Архив удалён. Выполняется автоматическая перезагрузка пользовательского пространства…")
            showRestart = false
            return
        }
        noticeTitle = L("Нужна перезагрузка")
        message = L("Архив удалён. Чтобы iOS не вернула старые настройки из кэша, полностью перезагрузите iPhone.")
        showRestart = true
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
                Button(L("Загрузить настройки из архива на устройстве")) { loadFromDevice() }
                Button(L("Перезапустить SpringBoard")) { refreshSpringBoard() }
                if let backupDate {
                    Button(L("Откатить из Safety Net (архив от %@)", backupDate.formatted(date: .abbreviated, time: .shortened))) {
                        confirmRestore = true
                    }
                }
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
                ? "После применения SpringBoard перезапустится автоматически. Сброс удаляет архив; если кэш строки состояния не удастся сбросить без перезагрузки, приложение предложит перезагрузить iPhone."
                : "После передачи SpringBoard перезапустится автоматически. Нужны файл сопряжения и LocalDevVPN. После операции снова включите «Локатор», если отключали его."))
        }
        .disabled(StatusBarConfig.needsFindMyConfirmation && !confirmed)
        Section {
            if !message.isEmpty {
                Text(message).foregroundColor(failed ? .red : .primary)
                    .fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
            }
            if !modern { Button("Respring") { refreshSpringBoard() } }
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
                        _ = UserDefaults.standard.synchronize()
                        config = snapshot
                        backupDate = StatusBarRecovery.backupDate()
                        activateApply()
                    } else if operation == .reset {
                        saved = Data()
                        _ = UserDefaults.standard.synchronize()
                        config = StatusBarConfig()
                        backupDate = StatusBarRecovery.backupDate()
                        finishArchiveRemoval()
                    }
                } catch {
                    failed = true
                    message = error.localizedDescription
                }
                if operation == .checkBattery { showCheck = true }
                backupDate = StatusBarRecovery.backupDate()
            }
            return
        }
        Task { @MainActor in
            defer { busy = false; confirmed = false }
            do {
                try await SparseRestoreEngine.restoreStatusBar(snapshot, reset: operation == .reset)
                message = L("Передача завершена. Перезапуск SpringBoard…")
                failed = false
                if operation == .reset {
                    config = StatusBarConfig()
                    saved = Data()
                    _ = UserDefaults.standard.synchronize()
                }
                StatusBarActivation.respring(manager: mgr)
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
