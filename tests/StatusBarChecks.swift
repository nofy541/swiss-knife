import CryptoKit
import CoreFoundation
import Foundation

func L(_ key: String, _ args: CVarArg...) -> String {
    String(format: key, arguments: args)
}

@main
struct StatusBarChecks {
    static func main() throws {
        try checkArchive()
        try checkBattery()
        try checkRetry()
        try checkCarrierReplacement()
        try checkDecode()
        var config = StatusBarConfig()
        precondition((try? config.plist(reset: false)) == nil)
        config.carrier = "bad\nname"
        precondition((try? config.plist(reset: false)) == nil)
        config.carrier = " 👩‍💻 & <SIM> "
        config.secondaryCarrier = "Связь"
        config.numericWifi = true
        config.numericCellular = true
        config.hidden = Set(StatusBarConfig.icons.map { $0.0 })
        for reset in [false, true] {
            let data = try config.plist(reset: reset)
            let values = try PropertyListSerialization.propertyList(from: data, format: nil) as! [String: Any]
            precondition(values.count == 13)
            precondition(values["StatusBarCarrierName"] as? String == (reset ? "" : "👩‍💻 & <SIM>"))
            precondition(values["StatusBarSecondaryCarrierName"] as? String == (reset ? "" : "Связь"))
            let flags = values.values.compactMap { $0 as? Bool }
            precondition(flags.count == 11 && flags.allSatisfy { $0 == !reset })

            let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            defer { try? FileManager.default.removeItem(at: folder) }
            try SparseRestoreBackupBuilder.writeStatusBar(data, in: folder)
            let target = "HomeDomain-Library/Preferences/com.apple.statusbar.domain.plist"
            let file = Insecure.SHA1.hash(data: Data(target.utf8)).map { String(format: "%02x", $0) }.joined()
            let saved = try Data(contentsOf: folder.appendingPathComponent(file))
            precondition(saved == data)
            let files = try FileManager.default.contentsOfDirectory(atPath: folder.path)
            precondition(Set(files) == [file, "Info.plist", "Manifest.plist", "Status.plist", "Manifest.mbdb"])
        }
    }

    static func checkCarrierReplacement() throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        SystemFileAccess.testURL = file
        defer {
            SystemFileAccess.testURL = nil
            try? FileManager.default.removeItem(at: file)
        }
        var config = StatusBarConfig()
        @discardableResult
        func run(_ operation: StatusBarStore.Operation) throws -> String {
            try StatusBarStore.perform(operation, config: config, engine: .hotd0g) { _ in }
        }
        for name in ["Старое длинное имя 🌙", "Федерал", "A"] {
            config.carrier = name
            let result = try run(.apply)
            precondition(result.contains(name))
            let actual = try Data(contentsOf: file)
            precondition(StatusBarArchive.carrierNames(from: actual)?.primary == name)
        }
        config.carrier = "   "
        precondition(!config.hasOverrides)
        let report = try run(.inspect)
        precondition(report.contains("SIM 1 — A"))
        try run(.reset)
        precondition(!FileManager.default.fileExists(atPath: file.path))
        try run(.reset)
        try run(.inspect)
        config.carrier = "Первая"
        config.secondaryCarrier = "Вторая"
        config.show5G = true
        config.gsmOn = true
        config.timeOn = true
        try run(.apply)
        config.carrier = ""
        try run(.apply)
        let network = try Data(contentsOf: file)
        let networkNames = StatusBarArchive.carrierNames(from: network)
        precondition(networkNames != nil && networkNames?.primary == nil && networkNames?.secondary == "Вторая")
        precondition(config.show5G && config.gsmOn)
        config.restorePrimarySIM()
        try run(.apply)
        let records = try entries(Data(contentsOf: file))
        precondition(records.contains { $0["secondaryCellularEntry"] != nil && $0["cellularEntry"] == nil })
        config.restoreSecondarySIM()
        try run(.apply)
        let clock = try entries(Data(contentsOf: file))
        precondition(clock.contains { $0["timeEntry"] != nil && $0["secondaryCellularEntry"] == nil })
    }

    static func checkArchive() throws {
        var config = StatusBarConfig()
        precondition((try? config.archive()) == nil)
        config.show5G = true
        let networkOnly = try config.archive()
        let cellular = try entries(networkOnly)
        precondition(cellular.contains { $0["type"] as? Int == 10 })
        config.carrier = "🌙 SIM"
        config.secondaryCarrier = "Вторая"
        config.timeOn = true
        config.time = "12:34"
        config.batteryOn = true
        config.battery = 23
        config.separatePercent = true
        config.percent = 81
        config.hidden = Set(StatusBarConfig.archiveIcons.map { $0.0 })
        let archive = try config.archive()
        let names = StatusBarArchive.carrierNames(from: archive)
        precondition(names?.primary == config.carrier && names?.secondary == config.secondaryCarrier)
        let objects = try entries(archive)
        precondition(objects.contains { $0["capacity"] as? Int == 23 })
        let keys = ["vpnEntry", "locationEntry", "alarmEntry", "bluetoothEntry", "rotationLockEntry",
                    "quietModeEntry", "ringerSilenceEntry", "timeEntry", "shortTimeEntry", "mainBatteryEntry"]
        precondition(objects.contains { entry in keys.allSatisfy { entry[$0] != nil } })
        let plist = try PropertyListSerialization.propertyList(from: archive, format: nil) as! [String: Any]
        let strings = (plist["$objects"] as! [Any]).compactMap { $0 as? String }
        precondition(strings.contains("81%") && strings.contains("12:34"))
        config.time = " "
        precondition((try? config.archive()) == nil)
        precondition(StatusBarArchive.validateForSystem(Data()) != nil)
    }

    static func checkBattery() throws {
        var config = StatusBarConfig()
        config.batteryOn = true
        for level in [0, 1, 50, 100] {
            config.battery = level
            for separate in [false, true] {
                config.separatePercent = separate
                let full = try config.archive()
                let record = try entries(full).first { $0["capacity"] != nil }!
                precondition(record["capacity"] as? Int == level)
                let flag = record["prominentlyShowsDetailString"] as! NSNumber
                precondition(CFGetTypeID(flag) != CFBooleanGetTypeID())
                precondition(flag.intValue == (separate ? 1 : 0))
                let compact = try config.archive { candidate in
                    candidate == full ? "SystemStatus rejected archive" : StatusBarArchive.validateForSystem(candidate)
                }
                let minimal = try entries(compact).first { $0["capacity"] != nil }!
                precondition(minimal["capacity"] as? Int == level && minimal["state"] == nil)
                precondition((minimal["detailString"] != nil) == separate)
                precondition((try? config.archive { _ in "rejected" }) == nil)
            }
        }
    }

    static func checkRetry() throws {
        var config = StatusBarConfig()
        config.batteryOn = true
        let legacy = StatusBarArchive.data(from: config, batteryFormat: .previousBoolean)!
        let report = try config.batteryReport { data in
            data == legacy ? "legacy rejected" : StatusBarArchive.validateForSystem(data)
        }
        precondition(report.contains("legacy rejected"))
        precondition((try? config.archive { _ in "rejected" }) == nil)
        config.batteryOn = false
        config.carrier = "Федерал"
        let retried = try config.archive()
        precondition(StatusBarArchive.carrierNames(from: retried)?.primary == config.carrier)
        let records = try entries(retried)
        precondition(!records.contains { $0["mainBatteryEntry"] != nil })
        let invalid = StatusBarConfig()
        // A failed operation must release the lock even before file access.
        precondition((try? StatusBarStore.run(.apply, config: invalid, engine: nil) { _ in }) == nil)
        let next = try StatusBarStore.run(.checkBattery, config: config, engine: nil) { _ in }
        precondition(next.contains("OK"))
    }

    static func checkDecode() throws {
        var config = StatusBarConfig()
        config.carrier = "Тест"
        config.secondaryCarrier = "Вторая"
        config.carrierBadge = "badge"
        config.carrierBadgeOn = true
        config.show5G = true
        config.gsmOn = true
        config.gsmBars = 3
        config.secondaryGsmOn = true
        config.secondaryGsmBars = 2
        config.wifiOn = true
        config.wifiBars = 2
        config.timeOn = true
        config.time = "12:34"
        config.batteryOn = true
        config.battery = 42
        config.separatePercent = true
        config.percent = 77
        config.hidden = Set(StatusBarConfig.archiveIcons.map { $0.0 })

        let archive = try config.archive()
        guard let decoded = StatusBarArchive.config(from: archive) else {
            preconditionFailure("StatusBarArchive.config returned nil")
        }
        precondition(decoded.carrier == "Тест" && decoded.secondaryCarrier == "Вторая")
        precondition(decoded.carrierBadge == "badge" && decoded.carrierBadgeOn)
        precondition(decoded.show5G)
        precondition(decoded.gsmOn && decoded.gsmBars == 3)
        precondition(decoded.secondaryCarrierOn && decoded.secondaryGsmOn && decoded.secondaryGsmBars == 2)
        precondition(decoded.timeOn && decoded.time == "12:34")
        precondition(decoded.batteryOn && decoded.battery == 42)
        precondition(decoded.separatePercent && decoded.percent == 77)
        precondition(decoded.wifiOn && decoded.wifiBars == 2)
        precondition(decoded.hidden == Set(StatusBarConfig.archiveIcons.map { $0.0 }))

        let summary = StatusBarArchive.detailedSummary(from: archive) ?? ""
        precondition(summary.contains("Тест") && summary.contains("12:34"))
        precondition(summary.contains("42") && summary.contains("77%"))

        // Re-applying decoded settings must keep the same identity fields.
        let second = try decoded.archive()
        let names = StatusBarArchive.carrierNames(from: second)
        precondition(names?.primary == "Тест" && names?.secondary == "Вторая")

        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        SystemFileAccess.testURL = file
        defer {
            SystemFileAccess.testURL = nil
            try? FileManager.default.removeItem(at: file)
        }
        try archive.write(to: file)
        let loaded = try StatusBarStore.loadDeviceConfig(engine: .hotd0g)
        precondition(loaded.carrier == "Тест" && loaded.battery == 42 && loaded.time == "12:34")
        precondition(loaded.secondaryCarrier == "Вторая" && loaded.percent == 77)

        // A minimal archive must not invent overrides for absent fields.
        var carrierOnly = StatusBarConfig()
        carrierOnly.carrier = "Один"
        let minimal = try StatusBarArchive.config(from: carrierOnly.archive())!
        precondition(minimal.carrier == "Один" && !minimal.timeOn && !minimal.batteryOn && !minimal.wifiOn)
        precondition(minimal.secondaryCarrier.isEmpty && !minimal.show5G)
    }

    static func entries(_ data: Data) throws -> [[String: Any]] {
        let plist = try PropertyListSerialization.propertyList(from: data, format: nil) as! [String: Any]
        return (plist["$objects"] as! [Any]).compactMap { $0 as? [String: Any] }
    }
}
