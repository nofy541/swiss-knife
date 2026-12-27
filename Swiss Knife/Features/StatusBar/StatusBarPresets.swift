import Foundation
import SwiftUI
import UniformTypeIdentifiers

nonisolated struct StatusBarPresetDocument: FileDocument {
    static var readableContentTypes: [UTType] { [.json] }
    var data: Data

    init(data: Data) {
        self.data = data
    }

    init(configuration: ReadConfiguration) throws {
        data = configuration.file.regularFileContents ?? Data()
    }

    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: data)
    }
}

nonisolated struct StatusBarPreset: Codable, Identifiable, Sendable {
    var id: UUID
    var name: String
    var config: StatusBarConfig

    init(id: UUID = UUID(), name: String, config: StatusBarConfig) {
        self.id = id
        self.name = name
        self.config = StatusBarPresetStore.sanitized(config)
    }
}

nonisolated enum StatusBarPresetError: LocalizedError {
    case unreadable
    case invalid
    case tooMany

    var errorDescription: String? {
        switch self {
        case .unreadable:
            return L("Не удалось прочитать файл пресетов.")
        case .invalid:
            return L("Файл не является корректным набором пресетов строки состояния.")
        case .tooMany:
            return L("В файле слишком много пресетов. Максимум — 100.")
        }
    }
}

nonisolated enum StatusBarPresetCatalog {
    static let builtIn: [StatusBarPreset] = {
        var minimal = StatusBarConfig()
        minimal.hidden = Set(StatusBarConfig.archiveIcons.map { $0.0 })

        var network = StatusBarConfig()
        network.show5G = true
        network.gsmOn = true
        network.gsmBars = 4
        network.wifiOn = true
        network.wifiBars = 3

        var battery = StatusBarConfig()
        battery.batteryOn = true
        battery.battery = 100
        battery.separatePercent = true
        battery.percent = 100

        return [
            StatusBarPreset(id: UUID(uuidString: "00000000-0000-4000-8000-000000000001")!,
                            name: L("Минимализм"), config: minimal),
            StatusBarPreset(id: UUID(uuidString: "00000000-0000-4000-8000-000000000002")!,
                            name: L("5G и полный сигнал"), config: network),
            StatusBarPreset(id: UUID(uuidString: "00000000-0000-4000-8000-000000000003")!,
                            name: L("Батарея и проценты"), config: battery),
        ]
    }()
}

/// Quick picks for Russian SIM cards: carrier name, 5G indicator and full signal
/// bars. Only the status bar archive is changed; the real carrier, registration
/// and connection stay untouched.
nonisolated struct StatusBarCarrierPreset: Identifiable, Equatable, Sendable {
    let id: String
    let title: String
    let carrierName: String

    static let russian5G: [StatusBarCarrierPreset] = [
        StatusBarCarrierPreset(id: "mts", title: "МТС", carrierName: "МТС"),
        StatusBarCarrierPreset(id: "beeline", title: "Билайн", carrierName: "Билайн"),
        StatusBarCarrierPreset(id: "megafon", title: "МегаФон", carrierName: "МегаФон"),
        StatusBarCarrierPreset(id: "tele2", title: "Tele2", carrierName: "Tele2"),
        StatusBarCarrierPreset(id: "yota", title: "Yota", carrierName: "Yota"),
        StatusBarCarrierPreset(id: "sbermobile", title: "Сбер Мобайл", carrierName: "Сбер Мобайл"),
        StatusBarCarrierPreset(id: "tmobile", title: "Т-Мобайл", carrierName: "Т-Мобайл"),
        StatusBarCarrierPreset(id: "vkmobile", title: "VK Mobile", carrierName: "VK Mobile"),
    ]

    /// Fills the SIM 1 slot: carrier name, 5G indicator and four signal bars.
    func apply(to config: inout StatusBarConfig) {
        config.carrier = carrierName
        config.carrierBadge = ""
        config.carrierBadgeOn = false
        config.show5G = true
        config.gsmOn = true
        config.gsmBars = 4
    }

    func isSelected(in config: StatusBarConfig) -> Bool {
        let normalized = config.normalized
        return normalized.carrier == carrierName && normalized.show5G
    }
}

nonisolated enum StatusBarPresetStore {
    private struct ExportFile: Codable {
        let version: Int
        let presets: [StatusBarPreset]
    }

    static var fileURL: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Application Support", isDirectory: true)
        return base
            .appendingPathComponent("SwissKnife", isDirectory: true)
            .appendingPathComponent("StatusBarPresets.json")
    }

    static func sanitized(_ config: StatusBarConfig) -> StatusBarConfig {
        var copy = config.normalized
        copy.carrier = String(copy.carrier.prefix(64))
        copy.secondaryCarrier = String(copy.secondaryCarrier.prefix(64))
        copy.carrierBadge = String(copy.carrierBadge.prefix(64))
        copy.secondaryCarrierBadge = String(copy.secondaryCarrierBadge.prefix(64))
        copy.time = String(copy.time.prefix(64))
        copy.battery = min(100, max(0, copy.battery))
        copy.percent = min(100, max(0, copy.percent))
        copy.gsmBars = min(4, max(0, copy.gsmBars))
        copy.secondaryGsmBars = min(4, max(0, copy.secondaryGsmBars))
        copy.wifiBars = min(3, max(0, copy.wifiBars))
        return copy
    }

    static func load() -> [StatusBarPreset] {
        guard let data = try? Data(contentsOf: fileURL),
              let presets = try? decode(data) else { return [] }
        return presets
    }

    static func save(_ presets: [StatusBarPreset]) throws {
        let fm = FileManager.default
        try fm.createDirectory(at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(presets).write(to: fileURL, options: .atomic)
    }

    static func exportData(_ presets: [StatusBarPreset]) throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return try encoder.encode(ExportFile(version: 1, presets: presets))
    }

    static func importPresets(from data: Data) throws -> [StatusBarPreset] {
        try decode(data)
    }

    private static func decode(_ data: Data) throws -> [StatusBarPreset] {
        guard !data.isEmpty, data.count <= 512 * 1024 else { throw StatusBarPresetError.unreadable }
        let decoder = JSONDecoder()
        let raw: [StatusBarPreset]
        if let archive = try? decoder.decode(ExportFile.self, from: data) {
            raw = archive.presets
        } else if let list = try? decoder.decode([StatusBarPreset].self, from: data) {
            raw = list
        } else {
            throw StatusBarPresetError.invalid
        }
        guard raw.count <= 100 else { throw StatusBarPresetError.tooMany }
        return raw.map { preset in
            let trimmed = preset.name.trimmingCharacters(in: .whitespacesAndNewlines)
            let name = trimmed.isEmpty ? L("Импортированный пресет") : String(trimmed.prefix(64))
            return StatusBarPreset(id: UUID(), name: name, config: sanitized(preset.config))
        }
    }
}
