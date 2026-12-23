import SwiftUI
import UIKit
import UniformTypeIdentifiers

struct WalletPhotoPhoneOnboardingView: View {
    @Binding var details: WalletPhotoIssuerDetails
    let expectedPassType: String?
    let hasArtwork: Bool
    let onSave: (WalletPhotoIdentity) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var step = 1
    @State private var commonName = "Wallet Photo Pass Type ID Request"
    @State private var csr: WalletPhotoCSR?
    @State private var csrURL: URL?
    @State private var importing = false
    @State private var sharing = false
    @State private var showingGuide = false
    @State private var busy = false
    @State private var error: String?

    var body: some View {
        compatibleNavigationStack {
            VStack(spacing: 0) {
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text(L("Мастер сертификата на iPhone"))
                            .font(.headline)
                        Spacer()
                        Text(L("Шаг %d из 7", step))
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                    ProgressView(value: Double(step), total: 7)
                }
                .padding(.horizontal)
                .padding(.vertical, 12)

                Form {
                    stepContent
                    if let error {
                        Section {
                            Label(error, systemImage: "exclamationmark.triangle.fill")
                                .foregroundStyle(.red)
                        }
                    }
                }
            }
            .navigationTitle(L("Phone-only Wallet"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(L("Позже")) { dismiss() }
                        .disabled(busy)
                }
            }
            .fileImporter(isPresented: $importing, allowedContentTypes: .certificateTypes) { result in
                importCertificate(result)
            }
            .sheet(isPresented: $sharing) {
                if let csrURL {
                    LegacyShareSheetPresenter(items: [csrURL])
                }
            }
            .sheet(isPresented: $showingGuide) {
                WalletPhotoPhoneInstructionView()
            }
        }
        .interactiveDismissDisabled(busy)
    }

    @ViewBuilder
    private var stepContent: some View {
        switch step {
        case 1:
            Section {
                Label(L("Понадобится Apple Developer account с правом создать Pass Type ID и сертификат Pass Type ID."), systemImage: "person.crop.circle.badge.checkmark")
                Label(L("Apple ID, пароль и cookies вводятся только в Safari на сайте Apple. Swiss Knife их не запрашивает и не хранит."), systemImage: "lock.shield")
                Label(L("Пропуск должен иметь реальное назначение и фактические данные эмитента. Декоративная пустышка может быть отклонена Apple."), systemImage: "exclamationmark.shield")
                Button {
                    showingGuide = true
                } label: {
                    Label(L("Открыть инструкцию"), systemImage: "book.pages")
                }
                nextButton(L("Начать подготовку ключа")) { step = 2 }
            } header: {
                Text(L("Перед началом"))
            } footer: {
                Text(L("Этот экспериментальный мастер не выполняет вход в Apple Developer Portal автоматически."))
            }
        case 2:
            Section {
                TextField(L("Имя запроса"), text: $commonName)
                Text(L("Swiss Knife создаст RSA-ключ на iPhone и оставит закрытый ключ только в Keychain. Извлечение и экспорт закрытого ключа не выполняются."))
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                Button {
                    generateCSR()
                } label: {
                    Label(csr == nil ? L("Создать сертификат на этом iPhone") : L("Обновить CSR для этого ключа"),
                          systemImage: "key.fill")
                }
                .disabled(busy || commonName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                if let csr {
                    VStack(alignment: .leading, spacing: 5) {
                        Text(L("Fingerprint публичного ключа"))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Text(csr.fingerprint)
                            .font(.caption2.monospaced())
                            .textSelection(.enabled)
                    }
                    Button {
                        sharing = true
                    } label: {
                        Label(L("Поделиться CSR"), systemImage: "square.and.arrow.up")
                    }
                    .disabled(csrURL == nil)
                    nextButton(L("Открыть портал Apple")) { step = 3 }
                }
            } header: {
                Text(L("Создание ключа и CSR"))
            }
        case 3:
            Section {
                Link(destination: URL(string: "https://developer.apple.com/account/resources/certificates/list")!) {
                    Label(L("Открыть Apple Developer Portal в Safari"), systemImage: "safari")
                }
                Label(L("В Portal создайте Pass Type ID Certificate, загрузите этот CSR и скачайте выданный Apple файл .cer."), systemImage: "checkmark.circle")
                Label(L("После скачивания вернитесь в Swiss Knife. Не вводите Apple ID или пароль внутри приложения."), systemImage: "arrow.uturn.backward")
                nextButton(L("Импортировать выданный .cer")) { step = 4 }
            } header: {
                Text(L("Единоразовый переход в Safari"))
            } footer: {
                Text(L("Swiss Knife не нажимает кнопки портала и не видит cookies Safari."))
            }
        case 4:
            Section {
                Button {
                    importing = true
                } label: {
                    Label(L("Выбрать сертификат .cer"), systemImage: "doc.badge.plus")
                }
                .disabled(busy || csr == nil)
                Text(L("Проверка выполняется локально: DER, срок действия, Pass Type ID, Team ID, публичный ключ и доступная цепочка Apple."))
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            } header: {
                Text(L("Возврат и импорт сертификата"))
            } footer: {
                Text(L("Самоподписанные, просроченные и несовместимые сертификаты отклоняются."))
            }
        case 5:
            Section {
                Label(L("Сертификат проверен и сохранён локально."), systemImage: "checkmark.seal.fill")
                    .foregroundStyle(.green)
                Text(L("Закрытый ключ остаётся в Keychain этого iPhone. Его нельзя восстановить из приложения или экспортировать."))
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                nextButton(L("Перейти к фото")) { step = 6 }
            } header: {
                Text(L("Проверка завершена"))
            }
        case 6:
            Section {
                if hasArtwork {
                    Label(L("Оформление уже сохранено. При необходимости измените фото и кадрирование в редакторе."), systemImage: "photo.on.rectangle")
                } else {
                    Label(L("Закройте мастер, выберите фото и настройте кадрирование в разделе фотокарты."), systemImage: "photo.on.rectangle")
                }
                nextButton(L("Вернуться к фотокарте")) { step = 7 }
            } header: {
                Text(L("Выбор и кадрирование фото"))
            }
        default:
            Section {
                Label(L("После сохранения оформления нажмите системную кнопку Add to Wallet."), systemImage: "wallet.pass")
                Label(L("Swiss Knife подпишет pass локально и покажет системное подтверждение. Отмена не добавляет пропуск."), systemImage: "checkmark.shield")
                Button(L("Готово")) { dismiss() }
            } header: {
                Text(L("Подписание и добавление"))
            } footer: {
                Text(L("Если сертификата нет, используйте прежний импорт .p12/.pfx или экспорт проекта для подписи на компьютере."))
            }
        }
    }

    private func nextButton(_ title: String, action: @escaping () -> Void) -> some View {
        Button(title, action: action)
            .buttonStyle(.borderedProminent)
            .disabled(busy)
    }

    private func generateCSR() {
        busy = true
        error = nil
        let name = commonName
        Task {
            defer { busy = false }
            do {
                let result = try await WalletPhotoIdentityStore.shared.generatePhoneCSR(commonName: name)
                let file = try await WalletPhotoIdentityStore.shared.writeCSR(result)
                if !Task.isCancelled {
                    csr = result
                    csrURL = file
                    step = 3
                }
            } catch {
                self.error = walletPhotoSigningMessage(error)
            }
        }
    }

    private func importCertificate(_ result: Result<URL, Error>) {
        do {
            let url = try result.get()
            busy = true
            error = nil
            Task {
                defer { busy = false }
                do {
                    let identity = try await WalletPhotoIdentityStore.shared.importPhoneCertificate(
                        from: url, details: details, expectedPassType: expectedPassType
                    )
                    if !Task.isCancelled {
                        onSave(identity)
                        step = 5
                    }
                } catch {
                    self.error = walletPhotoSigningMessage(error)
                }
            }
        } catch {
            self.error = L("Не удалось открыть выбранный сертификат.")
        }
    }
}

private struct WalletPhotoPhoneInstructionView: View {
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        compatibleNavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    Text(L("Инструкция phone-only фотокарты"))
                        .font(.title3.bold())
                    Text(L("1. Apple Developer account и Pass Type ID нужны заранее. Реальное назначение и данные эмитента обязательны."))
                    Text(L("2. В Swiss Knife создайте RSA-ключ и CSR. Apple ID и пароль вводятся только в Safari."))
                    Text(L("3. В Safari откройте Developer Portal, загрузите CSR и скачайте выданный Apple .cer."))
                    Text(L("4. Вернитесь в Swiss Knife и импортируйте .cer. Приложение проверит DER, срок, Pass Type ID, Team ID и ключ."))
                    Text(L("5. Выберите и кадрируйте фото, сохраните оформление и нажмите Add to Wallet."))
                    Text(L("Отмена системного окна не добавляет пропуск. Для нового кадрирования выберите исходное фото снова."))
                        .foregroundStyle(.secondary)
                }
                .padding()
            }
            .navigationTitle(L("Инструкция"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button(L("Готово")) { dismiss() }
                }
            }
        }
    }
}

private extension Array where Element == UTType {
    static var certificateTypes: [UTType] {
        [.x509Certificate, UTType(filenameExtension: "cer"), UTType(filenameExtension: "der")].compactMap { $0 }
    }
}
