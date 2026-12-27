import Foundation

func require(_ condition: Bool, _ message: String) {
    if !condition {
        fputs("Carrier5GChecks failed: \(message)\n", stderr)
        exit(1)
    }
}

@main
struct Carrier5GChecks {
    static func main() throws {
        try checkProfiles()
        try checkFileOperations()
        print("Carrier5G checks passed")
    }

    private static func checkProfiles() throws {
        let systemPrefix = "/System/Library/Carrier Bundles/iPhone/"

        // Profile resolution: МТС on iPhone 14 Pro prefers Telia_dk, iPhone 12 prefers Vodafone_ro.
        let allBundles: Set<String> = ["Telia_dk.bundle", "Vodafone_ro.bundle", "Vodafone_hu.bundle", "MTN_cy.bundle"]
        let mtsNew = Carrier5GProfileResolver.resolve(operator: .mts, slot: .sim1, machine: "iPhone15,2", availableBundles: allBundles)
        require(mtsNew?.bundleEntry == "Telia_dk.bundle", "iPhone 14 Pro MTS should pick Telia_dk")
        require(mtsNew?.symlinkTarget == systemPrefix + "Telia_dk.bundle", "symlink target must be absolute")

        let mtsOld = Carrier5GProfileResolver.resolve(operator: .mts, slot: .sim2, machine: "iPhone13,2", availableBundles: allBundles)
        require(mtsOld?.bundleEntry == "Vodafone_ro.bundle", "iPhone 12 MTS should pick Vodafone_ro")
        require(mtsOld?.slot == .sim2, "slot must be preserved")

        let mtsWithoutTelia = Carrier5GProfileResolver.resolve(operator: .mts, slot: .sim1, machine: "iPhone15,2",
                                                                availableBundles: ["Vodafone_ro.bundle", "Vodafone_hu.bundle"])
        require(mtsWithoutTelia?.bundleEntry == "Vodafone_ro.bundle", "MTS fallback should be Vodafone_ro")

        let beeline = Carrier5GProfileResolver.resolve(operator: .beeline, slot: .sim1, machine: "iPhone15,2", availableBundles: allBundles)
        require(beeline?.bundleEntry == "MTN_cy.bundle", "Beeline should pick MTN_cy")

        let megafonFallback = Carrier5GProfileResolver.resolve(operator: .megafon, slot: .sim1, machine: "iPhone15,2",
                                                                availableBundles: ["Vodafone_hu.bundle"])
        require(megafonFallback?.bundleEntry == "Vodafone_hu.bundle", "MegaFon fallback should be Vodafone_hu")

        let numericOnly = Carrier5GProfileResolver.resolve(operator: .yota, slot: .sim1, machine: "iPhone15,2", availableBundles: ["28001"])
        require(numericOnly?.symlinkTarget == systemPrefix + "28001", "numeric MCCMNC bundle layout must be supported")

        let missing = Carrier5GProfileResolver.resolve(operator: .tele2, slot: .sim1, machine: "iPhone15,2", availableBundles: ["MTS_ru.bundle"])
        require(missing == nil, "no donor bundle must resolve to nil")

        require(Carrier5GProfileResolver.prefersVodafoneRo(machine: "iPhone13,2"), "iPhone 12 should prefer Vodafone_ro")
        require(Carrier5GProfileResolver.prefersVodafoneRo(machine: "iPhone14,6"), "iPhone SE 3 should prefer Vodafone_ro")
        require(!Carrier5GProfileResolver.prefersVodafoneRo(machine: "iPhone15,2"), "iPhone 14 Pro should prefer Telia_dk")
        require(Carrier5GProfileResolver.prefersVodafoneRo(machine: "iPhone19,1"), "iPhone 18 should prefer Vodafone_ro")
        require(!Carrier5GProfileResolver.prefersVodafoneRo(machine: ""), "unknown machine must not claim an old model")
        require(Carrier5GSlot.sim1.linkName == "Carrier1Bundle.bundle" && Carrier5GSlot.sim2.linkName == "Carrier2Bundle.bundle",
                "slot link names")
        require(Carrier5GOperator.mts.apn?.name == "internet.mts.ru" && Carrier5GOperator.mts.apn?.username == "mts",
                "MTS APN")
    }

    private static func checkFileOperations() throws {
        let systemPrefix = "/System/Library/Carrier Bundles/iPhone/"
        let fm = FileManager.default
        let directory = fm.temporaryDirectory.appendingPathComponent("carrier5g-checks-\(UUID().uuidString)").path
        defer { try? fm.removeItem(atPath: directory) }

        let missingDirState = Carrier5GFileOps.inspect(directory: directory, slot: .sim1)
        require(!missingDirState.directoryExists, "missing directory must be reported")

        try fm.createDirectory(atPath: directory, withIntermediateDirectories: true)
        try fm.setAttributes([.posixPermissions: NSNumber(value: 0o755)], ofItemAtPath: directory)

        let emptyState = Carrier5GFileOps.inspect(directory: directory, slot: .sim1)
        require(emptyState.directoryExists && emptyState.linkKind == .missing && emptyState.backups.isEmpty,
                "fresh directory has no slot link")
        require(emptyState.directoryMode == 0o755 && !emptyState.isLocked, "fresh directory mode")

        let linkPath = directory + "/" + Carrier5GSlot.sim1.linkName
        let firstTarget = systemPrefix + "25001"
        try fm.createSymbolicLink(atPath: linkPath, withDestinationPath: firstTarget)

        let initial = Carrier5GFileOps.inspect(directory: directory, slot: .sim1)
        require(initial.linkKind == .symbolicLink && initial.linkTarget == firstTarget, "existing symlink must be read")

        let secondTarget = systemPrefix + "Telia_dk.bundle"
        let applied = try Carrier5GFileOps.switchLink(directory: directory, slot: .sim1, target: secondTarget)
        require(applied.previousTarget == firstTarget, "switch must remember previous target")
        require(applied.resultingTarget == secondTarget && applied.lockedAfter, "switch must lock directory")
        require(applied.directoryModeAfter == 0o555, "locked mode must be 0555")
        require(applied.backupName?.hasPrefix("Carrier1Bundle.bundle.swissknife-") == true, "backup name")

        let afterApply = Carrier5GFileOps.inspect(directory: directory, slot: .sim1)
        require(afterApply.linkTarget == secondTarget, "live link must point to the new profile")
        require(afterApply.isLocked, "directory must be locked after apply")
        require(afterApply.backups.count == 1 && afterApply.backups[0].target == firstTarget && afterApply.backups[0].automatic,
                "one automatic backup of the original link")
        require(Carrier5GFileOps.inspect(directory: directory, slot: .sim2).linkKind == .missing, "other slot must be untouched")

        // A locked directory must be unlocked automatically by the next switch, and old automatic backups pruned.
        let thirdTarget = systemPrefix + "Vodafone_ro.bundle"
        let secondApply = try Carrier5GFileOps.switchLink(directory: directory, slot: .sim1, target: thirdTarget)
        require(secondApply.lockedAfter && secondApply.previousTarget == secondTarget, "second switch")
        let afterSecond = Carrier5GFileOps.inspect(directory: directory, slot: .sim1)
        require(afterSecond.linkTarget == thirdTarget, "second target live")
        require(afterSecond.backups.count == 1 && afterSecond.backups[0].target == secondTarget, "only newest automatic backup kept")

        // Restore keeps the replaced link as the new automatic backup.
        let restored = try Carrier5GFileOps.restoreLink(directory: directory, slot: .sim1, backupName: afterSecond.backups[0].name)
        require(restored.resultingTarget == secondTarget && restored.lockedAfter, "restore result")
        require(restored.savedCurrentAs?.hasPrefix("Carrier1Bundle.bundle.swissknife.replaced-") == true, "replaced link name")
        let afterRestore = Carrier5GFileOps.inspect(directory: directory, slot: .sim1)
        require(afterRestore.linkTarget == secondTarget, "restored link must be live")
        require(afterRestore.backups.count == 1 && afterRestore.backups[0].target == thirdTarget, "replaced link becomes backup")

        // Manual lock/unlock round trip.
        try Carrier5GFileOps.setLocked(directory: directory, slot: .sim1, locked: false)
        require(!Carrier5GFileOps.inspect(directory: directory, slot: .sim1).isLocked, "directory must unlock")
        try Carrier5GFileOps.setLocked(directory: directory, slot: .sim1, locked: true)
        require(Carrier5GFileOps.inspect(directory: directory, slot: .sim1).isLocked, "directory must lock")

        // Invalid restore target and non-symlink protection.
        do {
            _ = try Carrier5GFileOps.restoreLink(directory: directory, slot: .sim1, backupName: "no-such-backup")
            require(false, "restoring a missing backup must throw")
        } catch let error as Carrier5GFileError {
            require(error == .backupMissing, "missing backup error")
        }

        // The directory is still locked (0555) after the round trip; unlock it to build the fixture.
        try Carrier5GFileOps.setLocked(directory: directory, slot: .sim1, locked: false)
        let slot2Path = directory + "/" + Carrier5GSlot.sim2.linkName
        try fm.createDirectory(atPath: slot2Path, withIntermediateDirectories: true)
        do {
            _ = try Carrier5GFileOps.switchLink(directory: directory, slot: .sim2, target: thirdTarget)
            require(false, "switching a real directory must be refused")
        } catch let error as Carrier5GFileError {
            require(error == .linkIsNotSymlink, "directory link must be refused")
        }
        require(fm.fileExists(atPath: slot2Path), "refused directory must be untouched")

        // Missing directory must not be created by switch.
        do {
            _ = try Carrier5GFileOps.switchLink(directory: directory + "-missing", slot: .sim1, target: thirdTarget)
            require(false, "missing directory must throw")
        } catch let error as Carrier5GFileError {
            require(error == .directoryMissing, "missing directory error")
        }
    }
}
