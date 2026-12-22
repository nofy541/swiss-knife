import SwiftUI
import UIKit
import UniformTypeIdentifiers

struct PresetsView: View {
    @ObservedObject var mgr: SwissKnifeManager
    @ObservedObject private var manager = PresetManager.shared

    @State private var showCreateSheet = false
    @State private var showImporter = false

    var body: some View {
        List {
            overviewSection

            if manager.isBusy || !manager.statusMessage.isEmpty {
                statusSection
            }

            if let notice = manager.notice, !notice.isEmpty {
                noticeSection(notice)
            }

            if let error = manager.errorMessage, !error.isEmpty {
                errorSection(error)
            }

            currentConfigurationSection
            profilesSection
            importSection
            quickActionsSection
        }
        .listStyle(.insetGrouped)
        .scrollBackgroundHiddenCompat()
        .navigationTitle(L("Пресеты и профили"))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .navigationBarTrailing) {
                Button {
                    showCreateSheet = true
                } label: {
                    Image(systemName: "plus")
                }
                .disabled(manager.isBusy)
            }
        }
        .onAppear {
            manager.reload()
            _Concurrency.Task { @MainActor in
                await manager.consumePendingApplyIfNeeded()
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: .swissKnifeOpenPresets)) { _ in
            manager.reload()
            _Concurrency.Task { @MainActor in
                await manager.consumePendingApplyIfNeeded()
            }
        }
        .sheet(isPresented: $showCreateSheet) {
            PresetCreateSheet()
        }
        .fileImporter(
            isPresented: $showImporter,
            allowedContentTypes: [PresetAssetStore.profileContentType],
            allowsMultipleSelection: false
        ) { result in
            switch result {
            case .success(let urls):
                guard let url = urls.first else { return }
                manager.errorMessage = nil
                _Concurrency.Task { @MainActor in
                    do {
                        let profile = try await manager.importProfileFile(from: url)
                        manager.notice = L("Импортирован пресет «%@».", profile.name)
                    } catch {
                        manager.errorMessage = L("Не удалось импортировать пресет: %@", error.localizedDescription)
                    }
                }
            case .failure(let error):
                manager.errorMessage = L("Не удалось выбрать файл: %@", error.localizedDescription)
            }
        }
    }

    private var overviewSection: some View {
        Section(header: CustomSectionHeader(title: "Профили", icon: "square.stack.3d.up.fill")) {
            ActionRowLabel(
                title: L("Сохранено пресетов: %@", String(manager.profiles.count)),
                subtitle: L("Пресет хранит настройки и вложенные файлы: икон-темы, шрифт, подпись, тему код-пароля и обои."),
                systemImage: "square.stack.3d.up.fill",
                tint: .blue
            )
            ActionRowLabel(
                title: L("Файлы: .swissprofile"),
                subtitle: L("Экспортируйте пресет в файл, отправьте по AirDrop или поделитесь по ссылке / QR-коду."),
                systemImage: "doc.zipper",
                tint: .indigo
            )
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

    private func noticeSection(_ notice: String) -> some View {
        Section {
            Button {
                manager.notice = nil
            } label: {
                HStack {
                    ActionRowLabel(
                        title: notice,
                        systemImage: "checkmark.circle.fill",
                        tint: .green
                    )
                    Image(systemName: "xmark.circle.fill")
                        .foregroundColor(.secondary)
                }
            }
            .buttonStyle(FluidPressButtonStyle())
        }
    }

    private func errorSection(_ error: String) -> some View {
        Section {
            Button {
                manager.errorMessage = nil
            } label: {
                HStack {
                    ActionRowLabel(
                        title: error,
                        systemImage: "exclamationmark.triangle.fill",
                        tint: .orange
                    )
                    Image(systemName: "xmark.circle.fill")
                        .foregroundColor(.secondary)
                }
            }
            .buttonStyle(FluidPressButtonStyle())
        }
    }

    private var currentConfigurationSection: some View {
        Section(
            header: CustomSectionHeader(title: "Текущая конфигурация", icon: "square.and.arrow.down.fill"),
            footer: Text(L("В пресет попадут: языки приложения и код-пароля, текст подписи экрана блокировки, выбранные икон-темы с файлами, последний применённый шрифт, а также самые свежие файлы .passthm и .tendies из папки приложения."))
                .font(.footnote)
                .foregroundColor(.secondary)
        ) {
            Button {
                showCreateSheet = true
            } label: {
                ActionRowLabel(
                    title: "Сохранить текущий набор как пресет",
                    subtitle: "Создать .swissprofile из текущих настроек и файлов",
                    systemImage: "plus.circle.fill",
                    tint: .blue,
                    isEmphasized: true
                )
            }
            .disabled(manager.isBusy)
        }
    }

    private var profilesSection: some View {
        Section(
            header: CustomSectionHeader(title: "Мои пресеты", icon: "list.bullet.rectangle"),
            footer: Text(L("Нажмите на пресет, чтобы применить его, поделиться файлом, показать QR-код или скопировать deep link."))
                .font(.footnote)
                .foregroundColor(.secondary)
        ) {
            if manager.profiles.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    Text(L("Пресетов пока нет"))
                        .font(.subheadline.weight(.medium))
                    Text(L("Настройте икон-темы, шрифт, подпись и обои, затем сохраните текущий набор как пресет — его можно будет применить одной кнопкой или через Команды."))
                        .font(.caption)
                        .foregroundColor(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(.vertical, 6)
            } else {
                ForEach(manager.profiles) { profile in
                    NavigationLink(destination: PresetDetailView(profileID: profile.id, mgr: mgr)) {
                        profileRow(profile)
                    }
                    .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                        Button(role: .destructive) {
                            manager.deleteProfile(profile)
                        } label: {
                            Label(L("Удалить"), systemImage: "trash")
                        }
                    }
                }
            }
        }
    }

    private func profileRow(_ profile: SwissProfile) -> some View {
        HStack(spacing: 12) {
            IconTile(tint: .blue) {
                Image(systemName: "square.stack.3d.up.fill")
                    .font(.system(size: Metrics.tileSize * 0.48, weight: .semibold))
                    .foregroundColor(.white)
            }
            VStack(alignment: .leading, spacing: 3) {
                Text(profile.name)
                    .font(.body.weight(.medium))
                    .lineLimit(1)
                Text(profile.displayAuthor)
                    .font(.caption)
                    .foregroundColor(.secondary)
                    .lineLimit(1)
                Text("\(formatDate(profile.updatedAt)) • \(profile.contentSummary.prefix(2).joined(separator: " • "))")
                    .font(.caption2)
                    .foregroundColor(.secondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 0)
        }
        .padding(.vertical, 2)
    }

    private var importSection: some View {
        Section(
            header: CustomSectionHeader(title: "Импорт", icon: "square.and.arrow.down"),
            footer: Text(L("Также можно открыть файл .swissprofile из «Файлов» или AirDrop, отсканировать QR-код камерой iPhone либо открыть ссылку swissknife://preset/import?url=…"))
                .font(.footnote)
                .foregroundColor(.secondary)
        ) {
            Button {
                showImporter = true
            } label: {
                ActionRowLabel(
                    title: "Импортировать .swissprofile",
                    subtitle: "Выбрать файл пресета из «Файлов»",
                    systemImage: "folder.badge.plus",
                    tint: .teal
                )
            }
            .disabled(manager.isBusy)
        }
    }

    private var quickActionsSection: some View {
        Section(
            header: CustomSectionHeader(title: "Быстрые действия", icon: "bolt.fill"),
            footer: Text(L("В приложении «Команды» (iOS 16+) доступны действия «Применить пресет Swiss Knife» и «Respring Swiss Knife»."))
                .font(.footnote)
                .foregroundColor(.secondary)
        ) {
            Button {
                mgr.respring()
            } label: {
                ActionRowLabel(
                    title: "Respring",
                    subtitle: "Перезапустить интерфейс SpringBoard",
                    systemImage: "arrow.clockwise.circle.fill",
                    tint: .orange
                )
            }
        }
    }

    private func formatDate(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.dateStyle = .short
        formatter.timeStyle = .short
        return formatter.string(from: date)
    }
}

struct PresetCreateSheet: View {
    @ObservedObject private var manager = PresetManager.shared
    @Environment(\.dismiss) private var dismiss

    @State private var name: String = ""
    @State private var author: String = ""
    @State private var notes: String = ""
    @State private var errorMessage: String?

    var body: some View {
        NavigationView {
            Form {
                Section(header: Text(L("Название и автор"))) {
                    TextField(L("Название пресета"), text: $name)
                    TextField(L("Автор (необязательно)"), text: $author)
                    TextField(L("Заметка (необязательно)"), text: $notes)
                }

                Section(
                    header: Text(L("Что сохранится")),
                    footer: Text(L("Икон-темы копируются вместе с PNG-файлами. Шрифт берётся из последнего применения в «Системный шрифт». Файлы .passthm и .tendies — самые свежие в папке приложения."))
                        .font(.footnote)
                        .foregroundColor(.secondary)
                ) {
                    Label(L("Языки приложения и код-пароля"), systemImage: "globe")
                    Label(L("Текст подписи экрана блокировки"), systemImage: "character.cursor.ibeam")
                    Label(L("Выбранные икон-темы и файлы темы"), systemImage: "app.badge.fill")
                    Label(L("Последний применённый системный шрифт"), systemImage: "textformat.size")
                    Label(L("Последняя тема код-пароля (.passthm)"), systemImage: "circle.grid.3x3.fill")
                    Label(L("Последние обои (.tendies)"), systemImage: "photo.stack.fill")
                }

                if let errorMessage {
                    Section {
                        Text(errorMessage)
                            .font(.footnote)
                            .foregroundColor(.red)
                    }
                }
            }
            .navigationTitle(L("Новый пресет"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(L("Отмена")) {
                        dismiss()
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(L("Сохранить")) {
                        do {
                            let profile = try manager.createProfileFromCurrent(name: name, author: author, notes: notes)
                            manager.notice = L("Сохранён пресет «%@».", profile.name)
                            dismiss()
                        } catch {
                            errorMessage = error.localizedDescription
                        }
                    }
                    .disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || manager.isBusy)
                }
            }
        }
        .navigationViewStyle(.stack)
    }
}
