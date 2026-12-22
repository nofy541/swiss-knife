import SwiftUI
import UIKit

struct PresetDetailView: View {
    let profileID: UUID
    @ObservedObject var mgr: SwissKnifeManager
    @ObservedObject private var manager = PresetManager.shared

    @Environment(\.dismiss) private var dismiss
    @State private var showDeleteConfirmation = false
    @State private var showQRSheet = false
    @State private var didCopyLink = false
    @State private var shareErrorMessage: String?

    private var profile: SwissProfile? {
        manager.profile(withID: profileID)
    }

    var body: some View {
        List {
            if let profile {
                infoSection(profile)
                contentsSection(profile)
                applySection(profile)

                if manager.isBusy || !manager.statusMessage.isEmpty {
                    statusSection
                }

                if let report = manager.lastApplyReport, report.profileName == profile.name {
                    reportSection(report)
                }

                sharingSection(profile)

                if let shareErrorMessage {
                    Section {
                        Text(shareErrorMessage)
                            .font(.footnote)
                            .foregroundColor(.red)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }

                deleteSection
            } else {
                Section {
                    ActionRowLabel(
                        title: "Пресет не найден",
                        subtitle: "Возможно, он был удалён.",
                        systemImage: "questionmark.folder.fill",
                        tint: .orange
                    )
                }
            }
        }
        .listStyle(.insetGrouped)
        .scrollBackgroundHiddenCompat()
        .navigationTitle(L("Пресет"))
        .navigationBarTitleDisplayMode(.inline)
        .onAppear {
            manager.reload()
        }
        .sheet(isPresented: $showQRSheet) {
            if let profile {
                PresetQRSheet(profile: profile)
            }
        }
        .destructiveConfirmationCompat(
            title: L("Точно удалить пресет?"),
            message: "Файл пресета и вложенные в него копии шрифта, темы и обоев будут удалены. Системные настройки останутся как есть.",
            isPresented: $showDeleteConfirmation,
            destructiveTitle: L("Удалить"),
            cancelTitle: L("Отмена"),
            onConfirm: {
                if let profile {
                    manager.deleteProfile(profile)
                }
                dismiss()
            }
        )
    }

    private func infoSection(_ profile: SwissProfile) -> some View {
        Section(header: CustomSectionHeader(title: "О пресете", icon: "info.circle")) {
            ActionRowLabel(
                title: profile.name,
                subtitle: profile.displayAuthor,
                systemImage: "square.stack.3d.up.fill",
                tint: .blue,
                isEmphasized: true
            )
            if !profile.notes.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    Text(L("Заметка"))
                        .font(.caption)
                        .foregroundColor(.secondary)
                    Text(profile.notes)
                        .font(.subheadline)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(.vertical, 2)
            }
            ActionRowLabel(
                title: L("Обновлён: %@", formatDate(profile.updatedAt)),
                subtitle: L("Создан: %@", formatDate(profile.createdAt)),
                systemImage: "calendar",
                tint: .gray
            )
        }
    }

    private func contentsSection(_ profile: SwissProfile) -> some View {
        Section(
            header: CustomSectionHeader(title: "Содержимое", icon: "list.bullet")
        ) {
            ForEach(profile.contentSummary, id: \.self) { item in
                HStack(spacing: 10) {
                    Image(systemName: "checkmark.circle.fill")
                        .foregroundColor(.green)
                        .font(.footnote)
                    Text(item)
                        .font(.subheadline)
                }
                .padding(.vertical, 1)
            }
        }
    }

    private func applySection(_ profile: SwissProfile) -> some View {
        Section(
            header: CustomSectionHeader(title: "Применение", icon: "play.circle.fill"),
            footer: Text(L("Язык применится сразу, икон-темы, шрифт и подпись — через текущий движок эксплойта. Файлы .passthm и .tendies будут переданы в соответствующие модули для применения. После системных изменений автоматически выполняется Respring."))
                .font(.footnote)
                .foregroundColor(.secondary)
        ) {
            Button {
                shareErrorMessage = nil
                _Concurrency.Task { @MainActor in
                    _ = await manager.applyProfile(profile)
                }
            } label: {
                ActionRowLabel(
                    title: manager.isBusy ? "Применение..." : "Применить пресет",
                    subtitle: L("Применить все сохранённые настройки и файлы"),
                    systemImage: "play.fill",
                    tint: .green,
                    isEmphasized: true,
                    isBusy: manager.isBusy
                )
            }
            .disabled(manager.isBusy)
        }
    }

    private var statusSection: some View {
        Section {
            HStack(spacing: 12) {
                if manager.isBusy {
                    ProgressView()
                } else {
                    Image(systemName: "info.circle.fill")
                        .foregroundColor(.blue)
                }
                Text(manager.statusMessage)
                    .font(.footnote)
                    .foregroundColor(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.vertical, 4)
        }
    }

    private func reportSection(_ report: PresetApplyReport) -> some View {
        Section(
            header: CustomSectionHeader(
                title: "Результат применения",
                icon: report.isSuccess ? "checkmark.seal.fill" : "exclamationmark.triangle.fill"
            ),
            footer: Text(report.isSuccess
                ? L("Все шаги выполнены успешно.")
                : L("Успешно: %@, с ошибками: %@.", String(report.successCount), String(report.failureCount)))
                .font(.footnote)
                .foregroundColor(.secondary)
        ) {
            ForEach(report.steps) { step in
                HStack(alignment: .top, spacing: 10) {
                    Image(systemName: step.success ? "checkmark.circle.fill" : "xmark.circle.fill")
                        .foregroundColor(step.success ? .green : .red)
                        .font(.footnote)
                        .padding(.top, 2)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(step.title)
                            .font(.subheadline.weight(.medium))
                        Text(step.message)
                            .font(.caption)
                            .foregroundColor(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .padding(.vertical, 2)
            }
        }
    }

    private func sharingSection(_ profile: SwissProfile) -> some View {
        Section(
            header: CustomSectionHeader(title: "Поделиться", icon: "square.and.arrow.up.fill"),
            footer: Text(L("QR-код и ссылка содержат настройки пресета. Для переноса шрифта, темы код-пароля и обоев поделитесь файлом .swissprofile."))
                .font(.footnote)
                .foregroundColor(.secondary)
        ) {
            Button {
                shareErrorMessage = nil
                do {
                    let url = try manager.exportProfileFile(profile)
                    presentShareSheet(with: url)
                } catch {
                    shareErrorMessage = L("Не удалось экспортировать пресет: %@", error.localizedDescription)
                }
            } label: {
                ActionRowLabel(
                    title: "Поделиться файлом .swissprofile",
                    subtitle: "Упаковать пресет с файлами и открыть меню «Поделиться»",
                    systemImage: "square.and.arrow.up.fill",
                    tint: .indigo
                )
            }
            .disabled(manager.isBusy)

            Button {
                showQRSheet = true
            } label: {
                ActionRowLabel(
                    title: "Показать QR-код",
                    subtitle: "Перенос настроек на другое устройство сканированием",
                    systemImage: "qrcode",
                    tint: .purple
                )
            }
            .disabled(manager.isBusy)

            Button {
                UIPasteboard.general.string = manager.shareLink(for: profile)
                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                didCopyLink = true
            } label: {
                ActionRowLabel(
                    title: didCopyLink ? "Ссылка скопирована" : "Скопировать deep link",
                    subtitle: "swissknife://preset/apply?id=…",
                    systemImage: "link",
                    tint: .teal
                )
            }
            .disabled(manager.isBusy)
        }
    }

    private var deleteSection: some View {
        Section {
            Button(role: .destructive) {
                showDeleteConfirmation = true
            } label: {
                ActionRowLabel(
                    title: "Удалить пресет",
                    subtitle: "Удалить профиль и его вложенные файлы",
                    systemImage: "trash.fill",
                    tint: .red,
                    titleColor: .red
                )
            }
            .disabled(manager.isBusy)
        }
    }

    private func formatDate(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.dateStyle = .medium
        formatter.timeStyle = .short
        return formatter.string(from: date)
    }
}

struct PresetQRSheet: View {
    let profile: SwissProfile
    @ObservedObject private var manager = PresetManager.shared
    @Environment(\.dismiss) private var dismiss

    private var link: String? {
        manager.qrLink(for: profile)
    }

    var body: some View {
        NavigationView {
            ScrollView {
                VStack(spacing: 16) {
                    if let link, let image = PresetQRCode.makeImage(from: link) {
                        Image(uiImage: image)
                            .interpolation(.none)
                            .resizable()
                            .scaledToFit()
                            .frame(maxWidth: 280, maxHeight: 280)
                            .padding(12)
                            .background(Color.white)
                            .cornerRadius(14)
                            .padding(.top, 8)

                        Text(profile.name)
                            .font(.headline)

                        Text(link)
                            .font(.caption.monospaced())
                            .foregroundColor(.secondary)
                            .multilineTextAlignment(.center)
                            .textSelection(.enabled)
                            .padding(.horizontal)

                        Text(L("Отсканируйте QR-код камерой iPhone — Swiss Knife импортирует и применит настройки пресета. Вложенные файлы (шрифт, .passthm, .tendies) в QR не входят — для них отправьте файл .swissprofile."))
                            .font(.footnote)
                            .foregroundColor(.secondary)
                            .multilineTextAlignment(.center)
                            .padding(.horizontal)
                    } else {
                        Image(systemName: "qrcode")
                            .font(.system(size: 54))
                            .foregroundColor(.orange)
                            .padding(.top, 24)
                        Text(L("QR-код не помещается"))
                            .font(.headline)
                        Text(L("Пресет слишком большой для QR-кода. Поделитесь файлом .swissprofile или уменьшите количество икон-тем и длину заметки."))
                            .font(.footnote)
                            .foregroundColor(.secondary)
                            .multilineTextAlignment(.center)
                            .padding(.horizontal)
                    }
                }
                .frame(maxWidth: .infinity)
                .padding(.bottom, 24)
            }
            .navigationTitle(L("QR-код пресета"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button(L("Готово")) {
                        dismiss()
                    }
                }
            }
        }
        .navigationViewStyle(.stack)
    }
}
