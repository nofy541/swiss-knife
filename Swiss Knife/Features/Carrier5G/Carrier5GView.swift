import Foundation
import SwiftUI

/// Real 5G for Russian SIM cards: binds the selected SIM slot to a signed
/// system carrier bundle with 5G enabled. A reboot is required afterwards.
struct Carrier5GView: View {
    let engine: ExploitEngine?

    @State private var slot: Carrier5GSlot = .sim1
    @State private var selectedOperator: Carrier5GOperator = .mts
    @State private var availableBundles: Set<String>?
    @State private var state = Carrier5GState()
    @State private var busy = false
    @State private var failed = false
    @State private var message = ""
    @State private var loaded = false
    @State private var lockAfter = true
    @State private var showApplyConfirm = false
    @State private var restoreCandidate: Carrier5GBackup?
    @State private var showReboot = false

    private var engineSupported: Bool { Carrier5GStore.engineSupports(engine) }

    private var resolvedProfile: Carrier5GProfile? {
        let machine = Carrier5GStore.machineModel
        if let availableBundles {
            return Carrier5GProfileResolver.resolve(operator: selectedOperator,
                                                    slot: slot,
                                                    machine: machine,
                                                    availableBundles: availableBundles)
        }
        return Carrier5GProfileResolver.resolveUnverified(operator: selectedOperator,
                                                          slot: slot,
                                                          machine: machine)
    }

    var body: some View {
        Form {
            introSection
            if !engineSupported { engineSection }
            choiceSection
            stateSection
            actionSection
            if !message.isEmpty { messageSection }
            infoSection
        }
        .disabled(busy)
        .overlay {
            if busy {
                VStack(spacing: 12) {
                    ProgressView()
                    Text(L("Работа с BundleLinks…")).font(.headline)
                }
                .padding(22)
                .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16))
            }
        }
        .navigationTitle(L("Реальный 5G"))
        .navigationBarTitleDisplayMode(.inline)
        .onAppear {
            guard !loaded else { return }
            loaded = true
            availableBundles = Carrier5GStore.availableSystemBundles()
            refresh()
        }
        .onChange(of: slot) { _ in refresh() }
        .confirmationDialog(L("Включить профиль с 5G?"), isPresented: $showApplyConfirm, titleVisibility: .visible) {
            Button(L("Записать и перезагрузить")) { applyProfile() }
            Button(L("Отмена"), role: .cancel) {}
        } message: {
            Text(L("Ссылка %@ будет заменена на системный профиль %@. Текущая ссылка сохранится как резервная. После записи понадобится перезагрузить iPhone.", slot.linkName, resolvedProfile?.displayName ?? ""))
        }
        .confirmationDialog(L("Вернуть штатный профиль?"), isPresented: Binding(
            get: { restoreCandidate != nil },
            set: { if !$0 { restoreCandidate = nil } }
        ), titleVisibility: .visible) {
            Button(L("Восстановить и перезагрузить"), role: .destructive) { restoreSelectedBackup() }
            Button(L("Отмена"), role: .cancel) {}
        } message: {
            Text(L("Ссылка %@ вернётся к сохранённому значению %@. После восстановления понадобится перезагрузить iPhone.", slot.linkName, shortTarget(restoreCandidate?.target)))
        }
        .alert(L("Перезагрузите iPhone"), isPresented: $showReboot) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(L("Чтобы iOS применила новый профиль оператора, полностью выключите и включите iPhone (кнопка питания + «Выключить»). До перезагрузки настройки связи остаются прежними."))
        }
    }

    private var introSection: some View {
        Section {
            HStack {
                Text(L("Устройство"))
                Spacer()
                Text(Carrier5GStore.machineModel.isEmpty ? "iPhone" : Carrier5GStore.machineModel)
                    .foregroundColor(.secondary)
            }
            HStack {
                Text("iOS")
                Spacer()
                Text(ProcessInfo.processInfo.operatingSystemVersionString)
                    .foregroundColor(.secondary)
            }
            HStack {
                Text(L("Движок"))
                Spacer()
                Text(engine?.rawValue ?? L("не выбран"))
                    .foregroundColor(.secondary)
            }
        } header: {
            Text(L("Реальный 5G для российских SIM"))
        } footer: {
            Text(L("Это не значок 5G в строке состояния. Здесь SIM привязывается к подписанному системному профилю оператора с включёнными 5G и NR — способ CarrierSIM / 5G First. Профиль выбирает iOS, а не приложение; сам значок и переключатель «Голос и данные → 5G» появятся после перезагрузки."))
        }
    }

    private var engineSection: some View {
        Section {
            Label(L("Выберите в главном меню движок hotd0g, WorseQuery, Jailbreak или Dopamine с доступом к системным файлам."), systemImage: "exclamationmark.triangle")
                .foregroundColor(.orange)
        }
    }

    private var choiceSection: some View {
        Section {
            Picker(L("Оператор SIM"), selection: $selectedOperator) {
                ForEach(Carrier5GOperator.allCases) { item in
                    Text(item.title).tag(item)
                }
            }
            Picker(L("Слот SIM"), selection: $slot) {
                ForEach(Carrier5GSlot.allCases) { item in
                    Text(item.title).tag(item)
                }
            }
            .pickerStyle(.segmented)
            HStack {
                Text(L("Профиль iOS"))
                Spacer()
                if let profile = resolvedProfile {
                    Text(profile.displayName)
                        .foregroundColor(.secondary)
                        .lineLimit(1)
                } else {
                    Text(L("не найден"))
                        .foregroundColor(.red)
                }
            }
            if availableBundles == nil && resolvedProfile != nil {
                Text(L("Не удалось заранее проверить наличие профиля в системе — перед записью убедитесь, что он есть на устройстве."))
                    .font(.caption)
                    .foregroundColor(.orange)
            } else if resolvedProfile == nil {
                Text(L("На этом iPhone нет ни одного подходящего системного профиля с 5G для выбранного оператора. Возможно, версия iOS изменила имена пакетов."))
                    .font(.caption)
                    .foregroundColor(.red)
            }
        } header: {
            Text(L("Оператор и SIM"))
        } footer: {
            Text(L("Выберите оператора SIM, установленной в выбранный слот. Для МТС на iPhone 12/13/SE 3/18 используется Vodafone_ro, на iPhone 14–17 — Telia_dk; для остальных операторов — MTN_cy, затем Vodafone_hu."))
        }
    }

    private var stateSection: some View {
        Section {
            HStack {
                Text(L("Каталог BundleLinks"))
                Spacer()
                Text(state.directoryExists ? octal(state.directoryMode) + (state.isLocked ? L(" · закреплён") : "") : L("не найден"))
                    .foregroundColor(.secondary)
            }
            HStack {
                Text(slot.linkName)
                Spacer()
                switch state.linkKind {
                case .symbolicLink:
                    Text(shortTarget(state.linkTarget))
                        .foregroundColor(.secondary)
                        .lineLimit(1)
                case .missing:
                    Text(L("отсутствует")).foregroundColor(.secondary)
                case .directory:
                    Text(L("папка, не ссылка")).foregroundColor(.orange)
                case .file:
                    Text(L("файл, не ссылка")).foregroundColor(.orange)
                case .other:
                    Text(L("не ссылка")).foregroundColor(.orange)
                }
            }
            if state.backups.isEmpty {
                Text(L("Резервных ссылок пока нет."))
                    .foregroundColor(.secondary)
            } else {
                ForEach(state.backups) { backup in
                    Button {
                        restoreCandidate = backup
                    } label: {
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(L("Вернуть %@", shortTarget(backup.target)))
                                Text(backup.automatic ? L("автоматическая резервная копия") : L("ручная резервная копия"))
                                    .font(.caption)
                                    .foregroundColor(.secondary)
                            }
                            Spacer()
                            Image(systemName: "arrow.uturn.backward")
                        }
                    }
                    .foregroundColor(.primary)
                }
            }
        } header: {
            Text(L("Текущее состояние"))
        } footer: {
            Text(L("BundleLinks — пользовательский каталог, по ссылкам которого CommCenter выбирает профиль для SIM. Приложение меняет только ссылку выбранного слота и хранит её прежнее значение как резервную копию."))
        }
    }

    private var actionSection: some View {
        Section {
            Button {
                showApplyConfirm = true
            } label: {
                Label(L("Включить реальный 5G на %@", slot.title), systemImage: "antenna.radiowaves.left.and.right")
                    .font(.body.weight(.semibold))
            }
            .disabled(busy || !engineSupported || resolvedProfile == nil)
            Toggle(isOn: $lockAfter) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(L("Закрепить BundleLinks (0555)"))
                    Text(L("iOS может вернуть штатную ссылку, если каталог доступен для записи. Закрепление защищает профиль."))
                        .font(.caption)
                        .foregroundColor(.secondary)
                }
            }
        } footer: {
            Text(L("После включения или возврата профиля нужна перезагрузка iPhone. На root/jailbreak приложение попробует перезагрузить пользовательское пространство само, в остальных случаях перезагрузите iPhone вручную."))
        }
    }

    private var messageSection: some View {
        Section {
            Text(message)
                .foregroundColor(failed ? .red : .primary)
                .fixedSize(horizontal: false, vertical: true)
                .textSelection(.enabled)
        }
    }

    private var infoSection: some View {
        Section {
            Text(L("5G заработает только на iPhone 12 или новее и только в зоне покрытия 5G NSA вашего оператора. Вне покрытия телефон продолжит работать в LTE; скорость в 5G может быть ниже, чем в LTE."))
            Text(L("Чужой профиль может изменить APN, настройки MMS/режима модема, а также поведение звонков (VoWiFi, SRVCC) и показать чужую подпись Wi-Fi Calling. После перезагрузки проверьте мобильный интернет и звонки; при проблемах верните штатный профиль из резервной копии."))
            if let apn = selectedOperator.apn {
                Text(L("APN для %@: %@, имя «%@», пароль «%@». Пропишите эти значения в «Сотовая связь → Параметры данных» для сотовых данных, LTE и режима модема.", selectedOperator.title, apn.name, apn.username, apn.password))
            } else {
                Text(L("APN для %@ уточните у оператора и проверьте его в «Сотовая связь → Параметры данных» после перезагрузки.", selectedOperator.title))
            }
            Text(L("Способ работает, пока Apple не закрыла запись в BundleLinks в вашей версии iOS. Изменение привязано к слоту SIM и сохраняется после перезагрузок; после смены SIM профиль может понадобиться включить заново."))
        } header: {
            Text(L("Важно знать"))
        }
        .font(.footnote)
    }

    private func shortTarget(_ target: String?) -> String {
        guard let target, !target.isEmpty else { return "—" }
        return target.components(separatedBy: "/").last ?? target
    }

    private func octal(_ mode: Int) -> String {
        let text = String(mode, radix: 8)
        return String(repeating: "0", count: max(0, 4 - text.count)) + text
    }

    private func describe(_ error: Error) -> String {
        if let fileError = error as? Carrier5GFileError {
            switch fileError {
            case .directoryMissing:
                return L("Каталог BundleLinks не найден. Этот способ доступен на iOS 26–27; на других версиях iOS он не поддерживается.")
            case .directoryNotWritable:
                return L("Не удалось снять закрепление (0555) с BundleLinks. Попробуйте ещё раз или выберите другой движок.")
            case .linkIsNotSymlink:
                return L("Текущий CarrierBundle — не символическая ссылка. Приложение не стало его менять, чтобы не повредить данные.")
            case .linkMissing:
                return L("Ссылка CarrierBundle не найдена.")
            case .linkNotSymlink:
                return L("Текущая ссылка не является симлинком.")
            case .backupMissing:
                return L("Резервная ссылка не найдена.")
            case .verificationFailed:
                return L("Проверка после записи не прошла. Изменения отменены, прежняя ссылка возвращена.")
            case .operationFailed(let reason):
                return L("Ошибка файловой операции: %@", reason)
            }
        }
        return error.localizedDescription
    }

    private func refresh() {
        guard let engine, engineSupported else {
            state = Carrier5GState()
            return
        }
        let currentSlot = slot
        Task {
            busy = true
            let result = await Task.detached(priority: .userInitiated) {
                Result { try Carrier5GStore.inspect(engine: engine, slot: currentSlot) }
            }.value
            busy = false
            switch result {
            case .success(let value):
                state = value
                if !value.directoryExists {
                    failed = true
                    message = L("Каталог BundleLinks не найден. Этот способ доступен на iOS 26–27; на других версиях iOS он не поддерживается.")
                }
            case .failure(let error):
                state = Carrier5GState()
                failed = true
                message = describe(error)
            }
        }
    }

    private func applyProfile() {
        guard let engine, let profile = resolvedProfile, !busy else { return }
        let currentSlot = slot
        let target = profile.symlinkTarget
        let lock = lockAfter
        busy = true
        failed = false
        message = ""
        Task {
            let result = await Task.detached(priority: .userInitiated) {
                Result { () -> (Carrier5GApplyResult, Carrier5GState) in
                    let applied = try Carrier5GStore.apply(engine: engine, slot: currentSlot, target: target, lockAfter: lock)
                    let inspected = try Carrier5GStore.inspect(engine: engine, slot: currentSlot)
                    return (applied, inspected)
                }
            }.value
            busy = false
            switch result {
            case .success(let (applied, inspected)):
                state = inspected
                failed = false
                var text = L("%@: профиль %@ включён. iOS применит его после перезагрузки.", currentSlot.title, profile.displayName)
                if !applied.lockedAfter {
                    text += "\n" + L("Внимание: закрепить BundleLinks (0555) не удалось, каталог остался доступен для записи.")
                }
                finishWithReboot(text)
            case .failure(let error):
                failed = true
                message = describe(error)
                refresh()
            }
        }
    }

    private func restoreSelectedBackup() {
        guard let engine, let backup = restoreCandidate, !busy else { return }
        restoreCandidate = nil
        let currentSlot = slot
        let backupName = backup.name
        let target = backup.target
        let lock = lockAfter
        busy = true
        failed = false
        message = ""
        Task {
            let result = await Task.detached(priority: .userInitiated) {
                Result { () -> (Carrier5GRestoreResult, Carrier5GState) in
                    let restored = try Carrier5GStore.restore(engine: engine, slot: currentSlot, backupName: backupName, lockAfter: lock)
                    let inspected = try Carrier5GStore.inspect(engine: engine, slot: currentSlot)
                    return (restored, inspected)
                }
            }.value
            busy = false
            switch result {
            case .success(let (restored, inspected)):
                state = inspected
                failed = false
                var text = L("%@: штатная ссылка %@ восстановлена. iOS применит её после перезагрузки.", currentSlot.title, shortTarget(restored.resultingTarget))
                if !restored.lockedAfter {
                    text += "\n" + L("Внимание: закрепить BundleLinks (0555) не удалось, каталог остался доступен для записи.")
                }
                finishWithReboot(text)
            case .failure(let error):
                failed = true
                message = describe(error)
                refresh()
            }
        }
    }

    private func finishWithReboot(_ text: String) {
        message = text
        if Carrier5GStore.rebootAutomaticallyIfPossible() {
            message = text + "\n" + L("Выполняется автоматическая перезагрузка…")
        } else {
            showReboot = true
        }
    }
}
