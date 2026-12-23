import SwiftUI

struct WallpaperLibraryActions {
    let item: WallpaperLibraryItem
    let store: WallpaperDownloadStore
    let journal: WallpaperInstallationJournal
}

struct WallpaperLibraryControls: View {
    let actions: WallpaperLibraryActions
    let preview: WallpaperLocalPreview?
    let onFinish: () -> Void
    @State private var pending: Action?
    @State private var error: String?
    @State private var busy = false

    private enum Action: Identifiable {
        case confirm, archive, forget, delete(WallpaperDownload)

        var id: String {
            switch self {
            case .confirm: return "confirm"
            case .archive: return "archive"
            case .forget: return "forget"
            case .delete(let file): return file.url.lastPathComponent
            }
        }

        var title: String {
            switch self {
            case .confirm: return L("Вы видели эту пару в галерее iOS?")
            case .archive: return L("Перенести запись в историю?")
            case .forget: return L("Удалить запись из журнала?")
            case .delete: return L("Удалить скачанный файл?")
            }
        }

        var button: String {
            switch self {
            case .confirm: return L("Да, я проверил")
            case .archive: return L("В историю")
            case .forget, .delete: return L("Удалить")
            }
        }

        var message: String {
            switch self {
            case .confirm:
                return L("Подтвердите, только если вы нашли эту пару по изображению в галерее экрана блокировки. Swiss Knife запишет дату вашей проверки.")
            case .archive:
                return L("Подтверждение останется в истории. Эта операция меняет только журнал Swiss Knife.")
            case .forget:
                return L("Будет удалена только выбранная запись и её миниатюра из журнала. Файл и системная пара сохранятся.")
            case .delete(let file):
                return L("Будет удалён файл «%@». Журнал и системные обои сохранятся.", file.url.lastPathComponent)
            }
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let record = actions.item.record {
                let date = record.confirmedAt.formatted(date: .abbreviated, time: .shortened)
                Text(L("Вы подтвердили установку %@.", date)).font(.footnote)
                if record.archivedAt == nil {
                    Button(L("В историю")) { pending = .archive }
                }
                Button(L("Удалить запись из журнала"), role: .destructive) { pending = .forget }
            }
            if (actions.item.record == nil && preview?.canConfirm == true) || actions.item.record?.archivedAt != nil {
                Button(L("Подтвердить по галерее iOS")) { pending = .confirm }
            }
            if actions.item.downloads.count == 1, let file = actions.item.downloads.first {
                Button(L("Удалить скачанный файл"), role: .destructive) { pending = .delete(file) }
            } else if actions.item.downloads.count > 1 {
                Menu(L("Выбрать файл для удаления")) {
                    ForEach(actions.item.downloads) { file in
                        Button(role: .destructive) { pending = .delete(file) } label: {
                            Text("\(file.name) · \(file.fileLabel)")
                        }
                    }
                }
            }
            NavigationLink(destination: SystemWallpaperGuideView()) {
                Label(L("Как удалить пару в iOS"), systemImage: "iphone")
            }
            if let error {
                Text(error).font(.footnote).foregroundStyle(.red)
            }
        }
        .buttonStyle(.bordered)
        .disabled(busy)
        .alert(item: $pending) { action in
            let perform = { run(action) }
            let confirm: Alert.Button
            switch action {
            case .forget, .delete: confirm = .destructive(Text(action.button), action: perform)
            case .confirm, .archive: confirm = .default(Text(action.button), action: perform)
            }
            return Alert(title: Text(action.title), message: Text(action.message),
                         primaryButton: confirm, secondaryButton: .cancel(Text(L("Отмена"))))
        }
    }

    private func run(_ action: Action) {
        guard !busy else { return }
        busy = true
        error = nil
        Task {
            defer { busy = false }
            do {
                switch action {
                case .confirm:
                    let thumbnail: Data
                    if let saved = actions.item.record?.thumbnail, actions.item.record?.archivedAt != nil {
                        thumbnail = saved
                    } else {
                        guard let preview, preview.canConfirm,
                              let compact = await WallpaperLibraryReader.shared.recordThumbnail(preview.lock) else {
                            throw CocoaError(.fileReadCorruptFile)
                        }
                        thumbnail = compact
                    }
                    try actions.journal.save(WallpaperInstallationRecord(
                        id: actions.item.id, name: actions.item.title, confirmedAt: Date(),
                        thumbnail: thumbnail, archivedAt: nil
                    ))
                case .archive:
                    guard var record = actions.item.record else { return }
                    record.archivedAt = Date()
                    try actions.journal.save(record)
                case .forget:
                    try actions.journal.remove(id: actions.item.id)
                case .delete(let file):
                    try await WallpaperLibraryReader.shared.removeDownload(id: actions.item.id, file: file, in: actions.store)
                }
                onFinish()
            } catch {
                self.error = error.localizedDescription
            }
        }
    }
}

struct SystemWallpaperDeletionSteps: View {
    var body: some View {
        if #available(iOS 16.0, *) {
            Text(L("Откройте экран блокировки и удерживайте его. При необходимости разблокируйте галерею. Смахните влево или вправо до нужной пары, смахните её вверх, нажмите корзину и подтвердите «Удалить эти обои»."))
                .font(.subheadline)
        } else {
            Text(L("В iOS 15 сменить текущие обои можно в Настройки → Обои."))
                .font(.subheadline)
        }
    }
}
