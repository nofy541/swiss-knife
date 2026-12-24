import Foundation

nonisolated struct StatusBarConfig: Sendable {
    var carrier = "", secondaryCarrier = ""
    var numericWifi = false, numericCellular = false
    var hidden = Set<String>()

    static let icons = [
        ("VPN", "VPN"), ("Location", "Геолокация"), ("Alarm", "Будильник"),
        ("Bluetooth", "Bluetooth"), ("RotationLock", "Блокировка поворота"),
        ("AirplaneMode", "Авиарежим"), ("DoNotDisturb", "Не беспокоить")
    ]

    // Additional fields used by the existing iOS 27 archive encoder.
    var carrierOn: Bool { !carrier.isEmpty }
    var secondaryCarrierOn: Bool { !secondaryCarrier.isEmpty }
    var carrierBadgeOn = false, secondaryCarrierBadgeOn = false
    var carrierBadge = "", secondaryCarrierBadge = "", cellularType = 10
    var gsmOn = false, secondaryGsmOn = false, wifiOn = false
    var gsmBars = 4, secondaryGsmBars = 4, wifiBars = 3
    var timeOn = false, time = "", batteryOn = false, battery = 100
    var hideRingerSilence = false
    var hideVPN: Bool { hidden.contains("VPN") }
    var hideLocation: Bool { hidden.contains("Location") }
    var hideAlarm: Bool { hidden.contains("Alarm") }
    var hideBluetooth: Bool { hidden.contains("Bluetooth") }
    var hideRotationLock: Bool { hidden.contains("RotationLock") }
    var hideQuietMode: Bool { hidden.contains("DoNotDisturb") }

    static var supportsLocalRestore: Bool {
        if #available(iOS 18.2, *) { return false }
        return true
    }

    static var needsFindMyConfirmation: Bool {
        if #available(iOS 17, *) { return supportsLocalRestore }
        return false
    }

    func plist(reset: Bool) throws -> Data {
        let config = reset ? Self() : self
        let invalid = CharacterSet.controlCharacters.subtracting(.init(charactersIn: "\u{200C}\u{200D}"))
            .union(.newlines).union(.init(charactersIn: "\u{FFFE}\u{FFFF}"))
        guard [config.carrier, config.secondaryCarrier].allSatisfy({ $0.rangeOfCharacter(from: invalid) == nil }) else {
            throw NSError(domain: "StatusBar", code: 1, userInfo: [
                NSLocalizedDescriptionKey: L("Введите имя одной строкой без управляющих символов.")
            ])
        }
        let primary = config.carrier.trimmingCharacters(in: .whitespacesAndNewlines)
        let secondary = config.secondaryCarrier.trimmingCharacters(in: .whitespacesAndNewlines)
        var values: [String: Any] = [:]
        if reset || !primary.isEmpty {
            values["OverrideCarrierName"] = !primary.isEmpty
            values["EnableCarrierNameOverride"] = !primary.isEmpty
            values["StatusBarCarrierName"] = primary
        }
        if reset || !secondary.isEmpty { values["StatusBarSecondaryCarrierName"] = secondary }
        if reset || config.numericWifi { values["ShowNumericWifiStrength"] = config.numericWifi }
        if reset || config.numericCellular { values["ShowNumericCellularStrength"] = config.numericCellular }
        for (key, _) in Self.icons where reset || config.hidden.contains(key) {
            values["Hide\(key)Icon"] = config.hidden.contains(key)
        }
        guard !values.isEmpty else {
            throw NSError(domain: "StatusBar", code: 2, userInfo: [
                NSLocalizedDescriptionKey: L("Выберите настройки или используйте сброс.")
            ])
        }
        return try PropertyListSerialization.data(fromPropertyList: values, format: .xml, options: 0)
    }
}
