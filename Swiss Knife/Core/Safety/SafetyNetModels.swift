import Foundation

extension Notification.Name {
    static let safetyNetDidChange = Notification.Name("SwissKnife.safetyNetDidChange")
}

nonisolated enum SafetyFeature: String, Codable, CaseIterable, Identifiable, Hashable, Sendable {
    case passcode
    case fonts
    case footnote
    case icons
    case wallpaper
    case system

    var id: String { rawValue }

    var title: String {
        switch self {
        case .passcode: return L("Код-пароль")
        case .fonts: return L("Системный шрифт")
        case .footnote: return L("Подпись экрана блокировки")
        case .icons: return L("Икон-темы")
        case .wallpaper: return L("Обои")
        case .system: return L("Системные файлы")
        }
    }

    var operationTitle: String {
        switch self {
        case .passcode: return L("Изменение темы код-пароля")
        case .fonts: return L("Замена системного шрифта")
        case .footnote: return L("Изменение подписи экрана блокировки")
        case .icons: return L("Применение икон-тем")
        case .wallpaper: return L("Изменение обоев")
        case .system: return L("Изменение системных файлов")
        }
    }

    var systemImage: String {
        switch self {
        case .passcode: return "circle.grid.3x3.fill"
        case .fonts: return "textformat.size"
        case .footnote: return "character.cursor.ibeam"
        case .icons: return "app.badge.fill"
        case .wallpaper: return "photo.stack.fill"
        case .system: return "gearshape.2.fill"
        }
    }
}

nonisolated struct SafetyFileRecord: Codable, Hashable, Sendable {
    let targetPath: String
    let backupFileName: String?
    let existedBefore: Bool
    let size: Int64
    let capturedAt: Date
}

nonisolated struct SafetySnapshot: Codable, Identifiable, Hashable, Sendable {
    let id: UUID
    var title: String
    let feature: SafetyFeature
    let engine: String
    let createdAt: Date
    var files: [SafetyFileRecord]

    var totalBytes: Int64 {
        files.reduce(0) { $0 + $1.size }
    }

    var formattedSize: String {
        ByteCountFormatter.string(fromByteCount: totalBytes, countStyle: .file)
    }
}

nonisolated struct SafetyNetExport: Codable, Sendable {
    let exportedAt: Date
    let engine: String
    let snapshots: [SafetySnapshot]
}

nonisolated struct SafetyNetRestoreReport: Sendable {
    let restoredCount: Int
    let removedCount: Int
    let failedCount: Int
    let errors: [String]
    let date: Date

    var isSuccess: Bool { failedCount == 0 }

    var summary: String {
        if failedCount == 0 {
            if restoredCount == 0 && removedCount == 0 {
                return L("Нечего восстанавливать.")
            }
            return L("Восстановлено файлов: %@, удалено созданных файлов: %@.", String(restoredCount), String(removedCount))
        }
        return L("Восстановлено: %@, удалено: %@, ошибок: %@.", String(restoredCount), String(removedCount), String(failedCount))
    }
}

nonisolated enum SafetyHealthStatus: String, Sendable {
    case ok
    case warning
    case error
    case info
}

nonisolated struct SafetyHealthCheckItem: Identifiable, Sendable {
    let id = UUID()
    let title: String
    let detail: String
    let status: SafetyHealthStatus
}
