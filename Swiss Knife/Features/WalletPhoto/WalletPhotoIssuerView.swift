import SwiftUI
import UniformTypeIdentifiers

struct WalletPhotoIssuerView: View {
    let profile: WalletPhotoIdentity?
    let expectedPassType: String?
    let hasArtwork: Bool
    let onSave: (WalletPhotoIdentity?) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var details = WalletPhotoIssuerDetails()
    @State private var password = ""
    @State private var identityURL: URL?
    @State private var selecting = false
    @State private var showingPhoneOnboarding = false
    @State private var deleting = false
    @State private var busy = false
    @State private var error: String?

    var body: some View {
        compatibleNavigationStack {
            Form {
                Section {
                    if let profile {
                        LabeledContentCompat(label: "Pass Type ID", value: profile.passType)
                        LabeledContentCompat(label: L("Действителен до"), value: profile.expiration.formatted(date: .abbreviated, time: .omitted))
                    } else {
                        Button { showingPhoneOnboarding = true } label: {
                            Label(L("Создать сертификат на этом iPhone"), systemImage: "iphone.and.arrow.forward")
                        }
                        Text(L("Мастер создаст ключ и CSR локально, затем откроет Safari для ручной выдачи Apple сертификата. Apple ID и пароль вводятся только на сайте Apple."))
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                        Button { selecting = true } label: {
                            Label(identityURL?.lastPathComponent ?? L("Выбрать сертификат .p12"), systemImage: "doc.badge.plus")
                        }
                        SecureField(L("Пароль файла .p12"), text: $password)
                        Text(L("Выберите свою защищённую идентичность Pass Type ID из «На моём iPhone». Для хранения ключа нужен код-пароль устройства."))
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                } header: {
                    Text(L("Сертификат эмитента"))
                }
                Section {
                    TextField(L("Имя эмитента"), text: $details.name)
                    TextField(L("Название пропуска"), text: $details.title)
                    TextField(L("Назначение пропуска"), text: $details.purpose)
                    TextField(L("Почтовый адрес эмитента"), text: $details.address)
                    TextField(L("Телефон эмитента"), text: $details.phone)
                        .keyboardType(.phonePad)
                    TextField(L("Электронная почта эмитента"), text: $details.email)
                        .textInputAutocapitalization(.never)
                        .keyboardType(.emailAddress)
                } header: {
                    Text(L("Данные на пропуске"))
                } footer: {
                    Text(L("Укажите фактическое назначение пропуска и контакты своего проекта или организации."))
                }
                if profile != nil {
                    Section {
                        Button(L("Удалить сертификат и ключ"), role: .destructive) { deleting = true }
                    }
                }
                if busy { ProgressView() }
                if let error { Text(error).font(.footnote).foregroundStyle(.red) }
            }
            .disabled(busy)
            .navigationTitle(L("Эмитент фотокарты"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(L("Отмена")) {
                        password = ""
                        dismiss()
                    }
                    .disabled(busy)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(L("Сохранить"), action: save)
                        .disabled(busy || (profile == nil && (identityURL == nil || password.isEmpty)))
                }
            }
            .fileImporter(isPresented: $selecting, allowedContentTypes: .pkcs12Types) { result in
                do {
                    identityURL = try result.get()
                    error = nil
                } catch { self.error = L("Не удалось открыть выбранный файл сертификата.") }
            }
            .sheet(isPresented: $showingPhoneOnboarding) {
                WalletPhotoPhoneOnboardingView(details: $details, expectedPassType: expectedPassType,
                                               hasArtwork: hasArtwork) { identity in
                    onSave(identity)
                }
            }
            .alert(L("Удалить сертификат и ключ?"), isPresented: $deleting) {
                Button(L("Удалить"), role: .destructive, action: remove)
                Button(L("Отмена"), role: .cancel) {}
            } message: {
                Text(L("Ключ и данные эмитента будут удалены из Keychain. Фото, экспорт и уже добавленные пропуска сохранятся."))
            }
            .onAppear { if let profile { details = profile.details } }
        }
        .interactiveDismissDisabled(busy)
    }

    private func save() {
        let details = details
        let temporaryPassword = password
        password = ""
        busy = true
        error = nil
        Task {
            defer { busy = false }
            do {
                let updated: WalletPhotoIdentity
                if profile != nil {
                    updated = try await WalletPhotoIdentityStore.shared.update(details)
                } else {
                    guard let identityURL else { return }
                    updated = try await WalletPhotoIdentityStore.shared.install(
                        from: identityURL, password: temporaryPassword, details: details, expectedPassType: expectedPassType
                    )
                }
                onSave(updated)
                dismiss()
            } catch { self.error = walletPhotoSigningMessage(error) }
        }
    }

    private func remove() {
        busy = true
        error = nil
        Task {
            defer { busy = false }
            do {
                try await WalletPhotoIdentityStore.shared.remove()
                onSave(nil)
                dismiss()
            } catch { self.error = walletPhotoSigningMessage(error) }
        }
    }

    private struct LabeledContentCompat: View {
        let label: String
        let value: String

        var body: some View {
            VStack(alignment: .leading, spacing: 4) {
                Text(label)
                Text(value).font(.footnote).foregroundStyle(.secondary)
            }
        }
    }
}

private extension Array where Element == UTType {
    static var pkcs12Types: [UTType] {
        ["p12", "pfx"].compactMap { UTType(filenameExtension: $0) } + [.pkcs12]
    }
}

func walletPhotoSigningMessage(_ error: Error) -> String {
    switch error {
    case WalletPhotoProject.ValidationError.issuer:
        return L("Для перевыпуска используйте прежний Pass Type ID.")
    case WalletPhotoSigningError.details:
        return L("Заполните назначение, имя, адрес, телефон и электронную почту эмитента.")
    case WalletPhotoSigningError.missing:
        return L("Добавьте действующий сертификат Pass Type ID и ключ эмитента.")
    case WalletPhotoSigningError.certificate:
        return L("Нужен действующий сертификат Pass Type ID Apple с соответствующим ключом RSA и цепочкой WWDR G4.")
    case WalletPhotoSigningError.password:
        return L("Не удалось открыть .p12. Проверьте пароль и целостность файла.")
    case WalletPhotoSigningError.identity:
        return L("Выберите защищённый файл .p12 с одной идентичностью эмитента.")
    case WalletPhotoSigningError.storage:
        return L("Не удалось использовать Keychain. Проверьте, что на устройстве установлен код-пароль.")
    case WalletPhotoSigningError.certificateFile:
        return L("Выберите выданный Apple сертификат Pass Type ID в формате .cer или .der.")
    case WalletPhotoSigningError.csr:
        return L("Не удалось создать или подписать CSR на этом iPhone.")
    case WalletPhotoSigningError.artwork:
        return L("Сохраните фото в формате фотокарты перед выпуском пропуска.")
    default:
        return L("Не удалось подготовить фотопропуск. Проверьте оформление и данные эмитента.")
    }
}
