import Foundation

nonisolated enum Carrier5GLinkKind: String, Sendable {
    case missing
    case symbolicLink
    case directory
    case file
    case other
}

nonisolated struct Carrier5GBackup: Identifiable, Equatable, Sendable {
    let name: String
    let target: String
    /// True for backups created by this app, false for hand-made ones.
    let automatic: Bool

    var id: String { name }
}

nonisolated struct Carrier5GState: Equatable, Sendable {
    var directoryExists = false
    var directoryMode = 0
    var linkKind: Carrier5GLinkKind = .missing
    var linkTarget: String?
    var backups: [Carrier5GBackup] = []

    /// True when the BundleLinks directory has no write bits (0555 after apply).
    var isLocked: Bool { directoryExists && (directoryMode & 0o222) == 0 }
}

nonisolated struct Carrier5GApplyResult: Equatable, Sendable {
    let backupName: String?
    let previousTarget: String?
    let resultingTarget: String
    let directoryModeBefore: Int
    let directoryModeAfter: Int
    let lockedAfter: Bool
}

nonisolated struct Carrier5GRestoreResult: Equatable, Sendable {
    let restoredBackup: String
    let previousTarget: String?
    let savedCurrentAs: String?
    let resultingTarget: String
    let directoryModeBefore: Int
    let directoryModeAfter: Int
    let lockedAfter: Bool
}

nonisolated enum Carrier5GFileError: Error, Equatable {
    case directoryMissing
    case directoryNotWritable
    case linkIsNotSymlink
    case linkMissing
    case linkNotSymlink
    case backupMissing
    case verificationFailed
    case operationFailed(String)
}

/// Pure filesystem operations on `BundleLinks`. No exploit or app code here so
/// the same code can be exercised by host tests on a temporary directory.
nonisolated enum Carrier5GFileOps {
    static let automaticTag = ".swissknife-"
    static let replacedTag = ".swissknife.replaced-"
    static let lockedMode = 0o555
    static let unlockedMode = 0o755

    private static func mode(of path: String) -> Int {
        let attrs = try? FileManager.default.attributesOfItem(atPath: path)
        return ((attrs?[.posixPermissions] as? NSNumber)?.intValue ?? 0) & 0o7777
    }

    private static func isAutomaticBackup(_ name: String, linkName: String) -> Bool {
        (name.hasPrefix(linkName + automaticTag) && name.hasSuffix(".bak")) ||
            name.hasPrefix(linkName + replacedTag)
    }

    static func inspect(directory: String, slot: Carrier5GSlot) -> Carrier5GState {
        let fm = FileManager.default
        let linkName = slot.linkName
        var isDirectory: ObjCBool = false
        guard fm.fileExists(atPath: directory, isDirectory: &isDirectory), isDirectory.boolValue else {
            return Carrier5GState()
        }
        var state = Carrier5GState()
        state.directoryExists = true
        state.directoryMode = mode(of: directory)

        let linkPath = directory + "/" + linkName
        if let attrs = try? fm.attributesOfItem(atPath: linkPath) {
            switch attrs[.type] as? FileAttributeType {
            case .typeSymbolicLink:
                if let target = try? fm.destinationOfSymbolicLink(atPath: linkPath), !target.isEmpty {
                    state.linkKind = .symbolicLink
                    state.linkTarget = target
                } else {
                    state.linkKind = .other
                }
            case .typeDirectory: state.linkKind = .directory
            case .typeRegular: state.linkKind = .file
            default: state.linkKind = .other
            }
        }

        if let names = try? fm.contentsOfDirectory(atPath: directory) {
            for name in names where name != linkName && name.hasPrefix(linkName + ".") {
                let path = directory + "/" + name
                guard let attrs = try? fm.attributesOfItem(atPath: path),
                      (attrs[.type] as? FileAttributeType) == .typeSymbolicLink,
                      let target = try? fm.destinationOfSymbolicLink(atPath: path), !target.isEmpty else { continue }
                state.backups.append(Carrier5GBackup(name: name,
                                                    target: target,
                                                    automatic: isAutomaticBackup(name, linkName: linkName)))
            }
        }
        // Timestamped names sort newest first.
        state.backups.sort { $0.name > $1.name }
        return state
    }

    static func setLocked(directory: String, slot: Carrier5GSlot, locked: Bool) throws {
        let fm = FileManager.default
        var isDirectory: ObjCBool = false
        guard fm.fileExists(atPath: directory, isDirectory: &isDirectory), isDirectory.boolValue else {
            throw Carrier5GFileError.directoryMissing
        }
        let current = mode(of: directory)
        let desired = locked ? lockedMode : (current | 0o200)
        do {
            try fm.setAttributes([.posixPermissions: NSNumber(value: desired)], ofItemAtPath: directory)
        } catch {
            throw Carrier5GFileError.operationFailed(error.localizedDescription)
        }
        let after = mode(of: directory)
        if locked {
            guard (after & 0o222) == 0 else { throw Carrier5GFileError.operationFailed("permission change was not applied") }
        } else {
            guard (after & 0o200) != 0 else { throw Carrier5GFileError.operationFailed("permission change was not applied") }
        }
    }

    /// Unlocks the directory for writing and returns the mode it had before.
    private static func unlock(directory: String) throws -> Int {
        let fm = FileManager.default
        let current = mode(of: directory)
        if (current & 0o200) != 0 { return current }
        do {
            try fm.setAttributes([.posixPermissions: NSNumber(value: current | 0o200)], ofItemAtPath: directory)
        } catch {
            throw Carrier5GFileError.directoryNotWritable
        }
        guard (mode(of: directory) & 0o200) != 0 else { throw Carrier5GFileError.directoryNotWritable }
        return current
    }

    private static func restoreMode(directory: String, original: Int) {
        _ = try? FileManager.default.setAttributes([.posixPermissions: NSNumber(value: original)],
                                                    ofItemAtPath: directory)
    }

    private static func timestamp(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyyMMdd-HHmmss"
        return formatter.string(from: date)
    }

    private static func uniqueName(prefix: String, directory: String, suffix: String = "") -> String {
        let fm = FileManager.default
        let token = String(UUID().uuidString.replacingOccurrences(of: "-", with: "").prefix(6))
        let base = prefix + token + suffix
        var candidate = base
        var index = 2
        while fm.fileExists(atPath: directory + "/" + candidate) || (try? fm.attributesOfItem(atPath: directory + "/" + candidate)) != nil {
            candidate = prefix + token + "-\(index)" + suffix
            index += 1
        }
        return candidate
    }

    /// Removes every older automatic backup of this slot, keeping `keeping`.
    private static func pruneAutomaticBackups(directory: String, slot: Carrier5GSlot, keeping: String?) {
        let fm = FileManager.default
        let linkName = slot.linkName
        guard let names = try? fm.contentsOfDirectory(atPath: directory) else { return }
        for name in names where name != keeping && isAutomaticBackup(name, linkName: linkName) {
            let path = directory + "/" + name
            guard let attrs = try? fm.attributesOfItem(atPath: path),
                  (attrs[.type] as? FileAttributeType) == .typeSymbolicLink else { continue }
            try? fm.removeItem(atPath: path)
        }
    }

    /// Replaces the live slot symlink with a link to `target`. The previous
    /// symlink is kept as a timestamped backup. Rolls back on any failure.
    static func switchLink(directory: String,
                           slot: Carrier5GSlot,
                           target: String,
                           lockAfter: Bool = true,
                           now: Date = Date()) throws -> Carrier5GApplyResult {
        let fm = FileManager.default
        let linkName = slot.linkName
        let state = inspect(directory: directory, slot: slot)
        guard state.directoryExists else { throw Carrier5GFileError.directoryMissing }
        guard state.linkKind == .symbolicLink || state.linkKind == .missing else {
            throw Carrier5GFileError.linkIsNotSymlink
        }
        guard !target.isEmpty, target.hasPrefix("/"), !target.contains("\n") else {
            throw Carrier5GFileError.operationFailed("invalid target")
        }

        let modeBefore = try unlock(directory: directory)
        let linkPath = directory + "/" + linkName
        let stamp = timestamp(now)
        let backupName = uniqueName(prefix: linkName + automaticTag + stamp + "-",
                                    directory: directory, suffix: ".bak")
        let backupPath = directory + "/" + backupName
        let temporaryName = linkName + ".swissknife.tmp-" + UUID().uuidString
        let temporaryPath = directory + "/" + temporaryName
        var movedOriginal = false

        func rollback() {
            if let attrs = try? fm.attributesOfItem(atPath: temporaryPath) {
                _ = attrs
                try? fm.removeItem(atPath: temporaryPath)
            }
            if let attrs = try? fm.attributesOfItem(atPath: linkPath),
               (attrs[.type] as? FileAttributeType) == .typeSymbolicLink {
                try? fm.removeItem(atPath: linkPath)
            }
            if movedOriginal {
                try? fm.moveItem(atPath: backupPath, toPath: linkPath)
            }
            restoreMode(directory: directory, original: modeBefore)
        }

        do {
            if state.linkKind == .symbolicLink {
                try fm.moveItem(atPath: linkPath, toPath: backupPath)
                movedOriginal = true
            }
            try fm.createSymbolicLink(atPath: temporaryPath, withDestinationPath: target)
            try fm.moveItem(atPath: temporaryPath, toPath: linkPath)
        } catch {
            rollback()
            throw Carrier5GFileError.operationFailed(error.localizedDescription)
        }

        let after = inspect(directory: directory, slot: slot)
        guard after.linkKind == .symbolicLink, after.linkTarget == target else {
            rollback()
            throw Carrier5GFileError.verificationFailed
        }

        pruneAutomaticBackups(directory: directory, slot: slot, keeping: movedOriginal ? backupName : nil)

        var locked = false
        var modeAfter = mode(of: directory)
        if lockAfter {
            do {
                try setLocked(directory: directory, slot: slot, locked: true)
                locked = true
                modeAfter = mode(of: directory)
            } catch {
                // Keep the unlocked mode; the link itself is already verified.
                restoreMode(directory: directory, original: unlockedMode)
                modeAfter = mode(of: directory)
            }
        }

        return Carrier5GApplyResult(backupName: movedOriginal ? backupName : nil,
                                    previousTarget: state.linkTarget,
                                    resultingTarget: target,
                                    directoryModeBefore: modeBefore,
                                    directoryModeAfter: modeAfter,
                                    lockedAfter: locked)
    }

    /// Restores a backup symlink as the live slot link. The currently active
    /// link is kept under a `.swissknife.replaced-` name.
    static func restoreLink(directory: String,
                            slot: Carrier5GSlot,
                            backupName: String,
                            lockAfter: Bool = true,
                            now: Date = Date()) throws -> Carrier5GRestoreResult {
        let fm = FileManager.default
        let linkName = slot.linkName
        let state = inspect(directory: directory, slot: slot)
        guard state.directoryExists else { throw Carrier5GFileError.directoryMissing }
        guard state.linkKind == .symbolicLink || state.linkKind == .missing else {
            throw Carrier5GFileError.linkIsNotSymlink
        }
        guard let backup = state.backups.first(where: { $0.name == backupName }) else {
            throw Carrier5GFileError.backupMissing
        }
        let linkPath = directory + "/" + linkName
        let backupPath = directory + "/" + backupName

        let modeBefore = try unlock(directory: directory)
        let stamp = timestamp(now)
        let savedName = uniqueName(prefix: linkName + replacedTag + stamp + "-", directory: directory)
        let savedPath = directory + "/" + savedName
        var movedCurrent = false
        var movedBackup = false

        func rollback() {
            if movedBackup {
                try? fm.moveItem(atPath: linkPath, toPath: backupPath)
            }
            if movedCurrent {
                try? fm.moveItem(atPath: savedPath, toPath: linkPath)
            }
            restoreMode(directory: directory, original: modeBefore)
        }

        do {
            if state.linkKind == .symbolicLink {
                try fm.moveItem(atPath: linkPath, toPath: savedPath)
                movedCurrent = true
            }
            try fm.moveItem(atPath: backupPath, toPath: linkPath)
            movedBackup = true
        } catch {
            rollback()
            throw Carrier5GFileError.operationFailed(error.localizedDescription)
        }

        let after = inspect(directory: directory, slot: slot)
        guard after.linkKind == .symbolicLink, after.linkTarget == backup.target else {
            rollback()
            throw Carrier5GFileError.verificationFailed
        }
        if movedCurrent {
            pruneAutomaticBackups(directory: directory, slot: slot, keeping: savedName)
        }

        var locked = false
        var modeAfter = mode(of: directory)
        if lockAfter {
            do {
                try setLocked(directory: directory, slot: slot, locked: true)
                locked = true
                modeAfter = mode(of: directory)
            } catch {
                restoreMode(directory: directory, original: unlockedMode)
                modeAfter = mode(of: directory)
            }
        }

        return Carrier5GRestoreResult(restoredBackup: backupName,
                                      previousTarget: state.linkTarget,
                                      savedCurrentAs: movedCurrent ? savedName : nil,
                                      resultingTarget: backup.target,
                                      directoryModeBefore: modeBefore,
                                      directoryModeAfter: modeAfter,
                                      lockedAfter: locked)
    }
}
