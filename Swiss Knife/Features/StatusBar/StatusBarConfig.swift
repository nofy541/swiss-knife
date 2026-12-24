import Foundation

nonisolated struct StatusBarConfig: Sendable, Codable {
    var carrier = "", secondaryCarrier = ""
    var numericWifi = false, numericCellular = false
    var hidden = Set<String>()

    static let icons = [
        ("VPN", "VPN"), ("Location", "Геолокация"), ("Alarm", "Будильник"),
        ("Bluetooth", "Bluetooth"), ("RotationLock", "Блокировка поворота"),
        ("AirplaneMode", "Авиарежим"), ("DoNotDisturb", "Не беспокоить")
    ]

    static let archiveIcons = icons.filter { $0.0 != "AirplaneMode" } + [("RingerSilence", "Беззвучный режим")]
    static var usesArchive: Bool { ProcessInfo.processInfo.operatingSystemVersion.majorVersion >= 27 }
    var carrierOn: Bool { !carrier.isEmpty }
    var secondaryCarrierOn: Bool { !secondaryCarrier.isEmpty }
    var carrierBadgeOn = false, secondaryCarrierBadgeOn = false
    var carrierBadge = "", secondaryCarrierBadge = ""
    var show5G = false
    var cellularType: Int { show5G ? 10 : 0 }
    var gsmOn = false, secondaryGsmOn = false, wifiOn = false
    var gsmBars = 4, secondaryGsmBars = 4, wifiBars = 3
    var timeOn = false, time = "9:41", batteryOn = false, battery = 100
    var separatePercent = false, percent = 100
    var hideRingerSilence: Bool { hidden.contains("RingerSilence") }
    var hideVPN: Bool { hidden.contains("VPN") }
    var hideLocation: Bool { hidden.contains("Location") }
    var hideAlarm: Bool { hidden.contains("Alarm") }
    var hideBluetooth: Bool { hidden.contains("Bluetooth") }
    var hideRotationLock: Bool { hidden.contains("RotationLock") }
    var hideQuietMode: Bool { hidden.contains("DoNotDisturb") }

    var normalized: Self {
        var copy = self
        copy.carrier = carrier.trimmingCharacters(in: .whitespacesAndNewlines)
        copy.secondaryCarrier = secondaryCarrier.trimmingCharacters(in: .whitespacesAndNewlines)
        copy.time = time.trimmingCharacters(in: .whitespacesAndNewlines)
        return copy
    }

    var hasOverrides: Bool {
        let names = normalized
        return names.carrierOn || names.secondaryCarrierOn || show5G || timeOn || batteryOn ||
            gsmOn || secondaryGsmOn || carrierBadgeOn || secondaryCarrierBadgeOn || wifiOn ||
            Self.archiveIcons.contains(where: { hidden.contains($0.0) })
    }

    mutating func restorePrimarySIM() {
        carrier = ""
        carrierBadge = ""
        carrierBadgeOn = false
        show5G = false
        gsmOn = false
    }

    mutating func restoreSecondarySIM() {
        secondaryCarrier = ""
        secondaryCarrierBadge = ""
        secondaryCarrierBadgeOn = false
        secondaryGsmOn = false
    }

    func archive(validate: (Data) -> String? = StatusBarArchive.validateForSystem) throws -> Data {
        var copy = normalized
        guard !timeOn || !copy.time.isEmpty else {
            throw NSError(domain: "StatusBar", code: 3, userInfo: [NSLocalizedDescriptionKey: L("Введите время.")])
        }
        guard [copy.carrier, copy.secondaryCarrier, timeOn ? copy.time : ""].allSatisfy({
            $0.count <= 64 && $0.rangeOfCharacter(from: .newlines) == nil && !$0.contains("\0")
        }) else {
            throw NSError(domain: "StatusBar", code: 4, userInfo: [NSLocalizedDescriptionKey: L("Введите не более 64 символов в одну строку.")])
        }
        guard copy.hasOverrides else {
            throw NSError(domain: "StatusBar", code: 5, userInfo: [NSLocalizedDescriptionKey: L("Выберите настройки или используйте сброс.")])
        }
        guard let data = StatusBarArchive.data(from: copy) else { throw CocoaError(.fileWriteUnknown) }
        if let reason = validate(data) {
            var message = L("Ошибка проверки архива: %@", reason)
            if batteryOn, let compact = StatusBarArchive.data(from: copy, batteryFormat: .compact) {
                try Task.checkCancellation()
                guard let compactError = validate(compact) else { return compact }
                if compactError != reason { message += "\n" + L("Только заполнение: %@", compactError) }
                if separatePercent {
                    copy.separatePercent = false
                    if let standard = StatusBarArchive.data(from: copy), validate(standard) == nil {
                        message = L("iOS отклонила отдельную подпись. Отключите «Указать проценты отдельно» и повторите применение.")
                    }
                }
            }
            throw NSError(domain: "StatusBar", code: 6, userInfo: [NSLocalizedDescriptionKey: message])
        }
        return data
    }

    // Compare identical battery levels without writing any trial payload to disk.
    func batteryReport(validate: (Data) -> String? = StatusBarArchive.validateForSystem) throws -> String {
        var isolated = Self()
        isolated.batteryOn = true
        isolated.battery = battery
        func check(_ format: StatusBarArchive.BatteryFormat) throws -> String? {
            try Task.checkCancellation()
            guard let data = StatusBarArchive.data(from: isolated, batteryFormat: format) else {
                throw CocoaError(.fileWriteUnknown)
            }
            return validate(data)
        }
        let standard = try check(.standard)
        let compact = try check(.compact)
        let previous = try check(.previousBoolean)
        var lines = ["iOS \(ProcessInfo.processInfo.operatingSystemVersionString) · \(battery)%",
                     L("Заполнение: %@", standard ?? "OK"),
                     L("Минимальная запись: %@", compact ?? "OK"),
                     L("Предыдущий формат: %@", previous ?? "OK")]
        if standard == nil && previous != nil {
            lines.append(L("Причина отказа — логический тип флага подписи. Новый числовой флаг принят."))
        } else if standard != nil && compact == nil {
            lines.append(L("iOS отклоняет дополнительные поля. При применении будет использована минимальная запись."))
        }
        if separatePercent {
            isolated.separatePercent = true
            isolated.percent = percent
            let detail = try check(.standard)
            lines.append(L("Отдельная подпись: %@", detail ?? "OK"))
        }
        return lines.joined(separator: "\n")
    }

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
