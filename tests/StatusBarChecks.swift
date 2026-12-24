import CryptoKit
import Foundation

func L(_ key: String, _ args: CVarArg...) -> String {
    String(format: key, arguments: args)
}

@main
struct StatusBarChecks {
    static func main() throws {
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
}
