import Foundation

extension Notification.Name {
    static let swissKnifeOpenPresets = Notification.Name("SwissKnife.openPresets")
}

nonisolated struct SwissProfile: Codable, Identifiable, Hashable, Sendable {
    var formatVersion: Int
    var id: UUID
    var name: String
    var author: String
    var notes: String
    var createdAt: Date
    var updatedAt: Date

    var appLanguage: String?
    var passcodeLanguage: String?
    var footnoteText: String?
    var iconThemeNames: [String]?
    var iconOverrides: [String: String]?
    var fontAssetFileName: String?
    var passcodeThemeAsset: String?
    var wallpaperAsset: String?

    init(
        formatVersion: Int = 1,
        id: UUID = UUID(),
        name: String,
        author: String = "",
        notes: String = "",
        createdAt: Date = Date(),
        updatedAt: Date = Date()
    ) {
        self.formatVersion = formatVersion
        self.id = id
        self.name = name
        self.author = author
        self.notes = notes
        self.createdAt = createdAt
        self.updatedAt = updatedAt
    }

    enum CodingKeys: String, CodingKey {
        case formatVersion, id, name, author, notes, createdAt, updatedAt
        case appLanguage, passcodeLanguage, footnoteText
        case iconThemeNames, iconOverrides
        case fontAssetFileName, passcodeThemeAsset, wallpaperAsset
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        formatVersion = try container.decodeIfPresent(Int.self, forKey: .formatVersion) ?? 1
        id = try container.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        name = try container.decodeIfPresent(String.self, forKey: .name) ?? ""
        author = try container.decodeIfPresent(String.self, forKey: .author) ?? ""
        notes = try container.decodeIfPresent(String.self, forKey: .notes) ?? ""
        createdAt = try container.decodeIfPresent(Date.self, forKey: .createdAt) ?? Date()
        updatedAt = try container.decodeIfPresent(Date.self, forKey: .updatedAt) ?? Date()
        appLanguage = try container.decodeIfPresent(String.self, forKey: .appLanguage)
        passcodeLanguage = try container.decodeIfPresent(String.self, forKey: .passcodeLanguage)
        footnoteText = try container.decodeIfPresent(String.self, forKey: .footnoteText)
        iconThemeNames = try container.decodeIfPresent([String].self, forKey: .iconThemeNames)
        iconOverrides = try container.decodeIfPresent([String: String].self, forKey: .iconOverrides)
        fontAssetFileName = try container.decodeIfPresent(String.self, forKey: .fontAssetFileName)
        passcodeThemeAsset = try container.decodeIfPresent(String.self, forKey: .passcodeThemeAsset)
        wallpaperAsset = try container.decodeIfPresent(String.self, forKey: .wallpaperAsset)
    }

    var displayAuthor: String {
        let trimmed = author.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? L("Без автора") : trimmed
    }

    var contentSummary: [String] {
        var items: [String] = []
        if let footnoteText {
            items.append(footnoteText.isEmpty ? L("Очистка подписи") : L("Подпись экрана блокировки"))
        }
        if let appLanguage, !appLanguage.isEmpty {
            items.append(L("Язык приложения: %@", appLanguage))
        }
        if let passcodeLanguage, !passcodeLanguage.isEmpty {
            items.append(L("Язык код-пароля: %@", passcodeLanguage))
        }
        if let iconThemeNames {
            items.append(L("Икон-темы: %@", String(iconThemeNames.count)))
        }
        if fontAssetFileName != nil {
            items.append(L("Системный шрифт"))
        }
        if passcodeThemeAsset != nil {
            items.append(L("Тема код-пароля (.passthm)"))
        }
        if wallpaperAsset != nil {
            items.append(L("Обои (.tendies)"))
        }
        if items.isEmpty {
            items.append(L("Пустой пресет"))
        }
        return items
    }
}

nonisolated struct PresetApplyStep: Identifiable, Sendable {
    let id = UUID()
    let title: String
    let success: Bool
    let message: String
}

nonisolated struct PresetApplyReport: Identifiable, Sendable {
    let id = UUID()
    let profileName: String
    let date: Date
    let steps: [PresetApplyStep]

    var successCount: Int { steps.filter { $0.success }.count }
    var failureCount: Int { steps.filter { !$0.success }.count }
    var isSuccess: Bool { failureCount == 0 }
}

nonisolated struct PresetShareCode: Codable, Sendable {
    var name: String
    var author: String
    var notes: String
    var appLanguage: String?
    var passcodeLanguage: String?
    var footnoteText: String?
    var iconThemeNames: [String]?
    var iconOverrides: [String: String]?
}
