import Darwin
import Foundation

/// App-side glue for the real 5G carrier profile switch. All filesystem work
/// happens inside `SystemFileAccess.withAccess` so the selected exploit engine
/// (hotd0g / WorseQuery / jailbreak / Dopamine) grants access to BundleLinks.
nonisolated enum Carrier5GStore {
    static let directoryPath = "/private/var/mobile/Library/Carrier Bundles/BundleLinks"

    static func engineSupports(_ engine: ExploitEngine?) -> Bool {
        guard let engine else { return false }
        return [.hotd0g, .worseQuery, .jailbreak, .dopamine].contains(engine)
    }

    static var machineModel: String { DynamicIslandSupport.currentMachine }

    /// Entries of the read-only system carrier bundle directory. Nil when the
    /// sandbox does not allow listing it; the caller then falls back to the
    /// first candidate without pre-checking.
    static func availableSystemBundles() -> Set<String>? {
        guard let entries = try? FileManager.default.contentsOfDirectory(atPath: Carrier5GProfileResolver.systemBundleDirectory) else {
            return nil
        }
        return Set(entries)
    }

    static func inspect(engine: ExploitEngine, slot: Carrier5GSlot) throws -> Carrier5GState {
        try SystemFileAccess.withAccess(engine: engine, targetPath: directoryPath, requireWritable: false) { access in
            Carrier5GFileOps.inspect(directory: access, slot: slot)
        }
    }

    static func apply(engine: ExploitEngine, slot: Carrier5GSlot, target: String, lockAfter: Bool) throws -> Carrier5GApplyResult {
        try SystemFileAccess.withAccess(engine: engine, targetPath: directoryPath, requireWritable: true) { access in
            try Carrier5GFileOps.switchLink(directory: access, slot: slot, target: target, lockAfter: lockAfter)
        }
    }

    static func restore(engine: ExploitEngine, slot: Carrier5GSlot, backupName: String, lockAfter: Bool) throws -> Carrier5GRestoreResult {
        try SystemFileAccess.withAccess(engine: engine, targetPath: directoryPath, requireWritable: true) { access in
            try Carrier5GFileOps.restoreLink(directory: access, slot: slot, backupName: backupName, lockAfter: lockAfter)
        }
    }

    static func setLocked(engine: ExploitEngine, slot: Carrier5GSlot, locked: Bool) throws {
        try SystemFileAccess.withAccess(engine: engine, targetPath: directoryPath, requireWritable: true) { access in
            try Carrier5GFileOps.setLocked(directory: access, slot: slot, locked: locked)
        }
    }

    /// Root / jailbreak environments can restart userspace automatically.
    /// hotd0g gives file access only, so there the user reboots manually.
    @MainActor
    static func rebootAutomaticallyIfPossible() -> Bool {
        #if targetEnvironment(simulator)
        return false
        #else
        guard StatusBarActivation.isJailbreakEnvironment else { return false }
        if StatusBarActivation.runBinary(named: "launchctl", args: ["reboot", "userspace"]) == 0 { return true }
        return StatusBarActivation.runBinary(named: "reboot", args: []) == 0
        #endif
    }
}
