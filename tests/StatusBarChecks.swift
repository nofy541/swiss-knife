import CryptoKit
import Foundation

func L(_ key: String, _ args: CVarArg...) -> String {
    String(format: key, arguments: args)
}

@main
struct StatusBarChecks {
    static func main() throws {
        try checkArchive()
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

    static func entries(_ data: Data) throws -> [[String: Any]] {
        let plist = try PropertyListSerialization.propertyList(from: data, format: nil) as! [String: Any]
        return (plist["$objects"] as! [Any]).compactMap { $0 as? [String: Any] }
    }
}
