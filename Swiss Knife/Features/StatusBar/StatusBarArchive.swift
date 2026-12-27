// SPDX-License-Identifier: GPL-3.0-only
//
//  StatusBarArchive.swift
//  iOS 27+ ``StatusBarOverrides.archive`` writer.
//
//  Adapted from Facet (https://github.com/huami1314/Facet),
//  Sources/Core/StatusBarArchive.swift, Copyright (c) huamidev / Facet contributors.
//  See NOTICE.md. Combined with Swiss Knife under AGPL-3.0.
//
//  Starting with iOS 27 SpringBoard reads an NSKeyedArchiver binary plist from
//  /var/mobile/Library/SpringBoard/StatusBarOverrides.archive via
//  SBSystemStatusStatusBarOverridesArchiver, storing an
//  _SBSystemStatusStatusBarOverridesArchiveRecord whose statusBarData is a full
//  STStatusBarData (cellular, clock, battery, Wi-Fi, back navigation).
//
//  The archive must be a *binary* plist: the same graph as XML unarchives the
//  strings fine but SpringBoard normalises its numeric fields to 0.
//
//  Layout and defaults follow iOS 27 SystemStatus.framework & GoldensHQ/GoldenNugget.
//

import Foundation
import Darwin

nonisolated enum StatusBarArchive {
    static let path = "/private/var/mobile/Library/SpringBoard/StatusBarOverrides.archive"

    private static let cellularChain = [
        "STStatusBarDataCellularEntry",
        "STStatusBarDataNetworkEntry",
        "STStatusBarDataIntegerEntry",
        "STStatusBarDataEntry",
        "NSObject",
    ]

    private static let wifiChain = [
        "STStatusBarDataWifiEntry",
        "STStatusBarDataNetworkEntry",
        "STStatusBarDataIntegerEntry",
        "STStatusBarDataEntry",
        "NSObject",
    ]

    private static let batteryChain = [
        "STStatusBarDataBatteryEntry",
        "STStatusBarDataEntry",
        "NSObject",
    ]

    private static let stringChain = [
        "STStatusBarDataStringEntry",
        "STStatusBarDataEntry",
        "NSObject",
    ]

    private static let entryChain = [
        "STStatusBarDataEntry",
        "NSObject",
    ]

    private static let boolEntryChain = [
        "STStatusBarDataBoolEntry",
        "STStatusBarDataEntry",
        "NSObject",
    ]

    private static let locationChain = [
        "STStatusBarDataLocationEntry",
        "STStatusBarDataEntry",
        "NSObject",
    ]

    private static let quietModeChain = [
        "STStatusBarDataQuietModeEntry",
        "STStatusBarDataBoolImageEntry",
        "STStatusBarDataImageEntry",
        "STStatusBarDataEntry",
        "NSObject",
    ]

    private static let bluetoothChain = [
        "STStatusBarDataBluetoothEntry",
        "STStatusBarDataEntry",
        "NSObject",
    ]

    private static func classDef(_ name: String, _ chain: [String]) -> BPValue {
        .dict([
            ("$classname", .string(name)),
            ("$classes", .array(chain.map { .string($0) })),
        ])
    }

    /// Builds the binary archive from a full `StatusBarConfig`.
    enum BatteryFormat { case standard, compact, previousBoolean }

    static func data(from config: StatusBarConfig, batteryFormat: BatteryFormat = .standard) -> Data? {
        var objects: [BPValue] = [.string("$null")]
        func add(_ value: BPValue) -> Int {
            objects.append(value)
            return objects.count - 1
        }

        var dataPairs: [(String, BPValue)] = []
        var rootPairs: [(String, BPValue)] = []
        let rootIndex = add(.dict([]))
        let dataIndex = add(.dict([]))
        rootPairs.append(("statusBarData", .uid(dataIndex)))

        var classCache: [String: Int] = [:]
        func classUID(_ name: String, _ chain: [String]) -> BPValue {
            if let existing = classCache[name] { return .uid(existing) }
            let idx = add(classDef(name, chain))
            classCache[name] = idx
            return .uid(idx)
        }

        func addCellular(_ carrier: String?, badge: String? = nil, bars: Int?, type: Int = 0) -> Int {
            let clamped = max(0, min(5, bars ?? 4))
            let clampedType = max(0, min(15, type))
            let textRef: BPValue
            if let carrier, !carrier.isEmpty {
                textRef = .uid(add(.string(String(carrier.prefix(64)))))
            } else {
                textRef = .uid(0)
            }
            let badgeRef: BPValue
            if let badge, !badge.isEmpty {
                badgeRef = .uid(add(.string(String(badge.prefix(64)))))
            } else {
                badgeRef = .uid(0)
            }
            let pairs: [(String, BPValue)] = [
                ("badgeString", badgeRef),
                ("callForwardingEnabled", .bool(false)),
                ("crossfadeString", textRef),
                ("displayRawValue", .int(0)),
                ("displayValue", .int(clamped)),
                ("enabled", .bool(true)),
                ("isBootstrapCellular", .bool(false)),
                ("lowDataModeActive", .bool(false)),
                ("numberSharingState", .int(0)),
                ("rawValue", .int(clamped)),
                ("showsSOSWhenDisabled", .bool(false)),
                ("sosAvailable", .bool(false)),
                ("status", .int(5)),
                ("string", textRef),
                ("suffixString", .uid(0)),
                ("type", .int(clampedType)),
                ("wifiCallingEnabled", .bool(false)),
                ("$class", classUID("STStatusBarDataCellularEntry", cellularChain)),
            ]
            return add(.dict(pairs))
        }

        func addStringEntry(_ text: String) -> Int {
            let textIndex = add(.string(String(text.prefix(64))))
            let pairs: [(String, BPValue)] = [
                ("enabled", .bool(true)),
                ("stringValue", .uid(textIndex)),
                ("$class", classUID("STStatusBarDataStringEntry", stringChain)),
            ]
            return add(.dict(pairs))
        }

        func addBattery(_ percent: Int) -> Int {
            let compactBattery = batteryFormat == .compact
            let clamped = max(0, min(100, percent))
            let detail = config.separatePercent ? add(.string("\(max(0, min(100, config.percent)))%")) : 0
            var pairs: [(String, BPValue)] = [("capacity", .int(clamped))]
            if !compactBattery || config.separatePercent {
                pairs.append(("detailString", .uid(detail)))
            }
            pairs.append(("enabled", .bool(true)))
            // Match the reference archive's integer flag, distinct from a binary plist boolean.
            if !compactBattery || config.separatePercent {
                let flag: BPValue = batteryFormat == .previousBoolean
                    ? .bool(config.separatePercent) : .int(config.separatePercent ? 1 : 0)
                pairs.append(("prominentlyShowsDetailString", flag))
            }
            if !compactBattery {
                pairs.append(("saverModeActive", .int(0)))
                pairs.append(("state", .int(0)))
            }
            pairs.append(("$class", classUID("STStatusBarDataBatteryEntry", batteryChain)))
            return add(.dict(pairs))
        }

        func addWifi(_ bars: Int) -> Int {
            let clamped = max(0, min(3, bars))
            let pairs: [(String, BPValue)] = [
                ("displayRawValue", .int(0)),
                ("displayValue", .int(clamped)),
                ("enabled", .bool(true)),
                ("lowDataModeActive", .bool(false)),
                ("rawValue", .int(clamped)),
                ("status", .int(5)),
                ("string", .uid(0)),
                ("type", .int(0)),
                ("$class", classUID("STStatusBarDataWifiEntry", wifiChain)),
            ]
            return add(.dict(pairs))
        }

        func addDisabledEntry() -> Int {
            let pairs: [(String, BPValue)] = [
                ("enabled", .bool(false)),
                ("$class", classUID("STStatusBarDataEntry", entryChain)),
            ]
            return add(.dict(pairs))
        }

        func addDisabledBoolEntry() -> Int {
            let pairs: [(String, BPValue)] = [
                ("boolValue", .bool(false)),
                ("enabled", .bool(false)),
                ("$class", classUID("STStatusBarDataBoolEntry", boolEntryChain)),
            ]
            return add(.dict(pairs))
        }

        func addDisabledLocationEntry() -> Int {
            let pairs: [(String, BPValue)] = [
                ("enabled", .bool(false)),
                ("type", .int(0)),
                ("$class", classUID("STStatusBarDataLocationEntry", locationChain)),
            ]
            return add(.dict(pairs))
        }

        func addDisabledQuietModeEntry() -> Int {
            let pairs: [(String, BPValue)] = [
                ("boolValue", .bool(false)),
                ("enabled", .bool(false)),
                ("focusName", .uid(0)),
                ("imageName", .uid(0)),
                ("$class", classUID("STStatusBarDataQuietModeEntry", quietModeChain)),
            ]
            return add(.dict(pairs))
        }

        func addDisabledBluetoothEntry() -> Int {
            let pairs: [(String, BPValue)] = [
                ("batteryEntry", .uid(0)),
                ("enabled", .bool(false)),
                ("state", .int(0)),
                ("$class", classUID("STStatusBarDataBluetoothEntry", bluetoothChain)),
            ]
            return add(.dict(pairs))
        }

        let hasPrimaryCellular = config.show5G || config.carrierOn || config.gsmOn || config.carrierBadgeOn
        if hasPrimaryCellular {
            let name = config.carrierOn ? config.carrier : nil
            let badge = config.carrierBadgeOn ? config.carrierBadge : nil
            let bars = config.gsmOn ? config.gsmBars : nil
            dataPairs.append(("cellularEntry", .uid(addCellular(name, badge: badge, bars: bars, type: config.cellularType))))
        }
        if (config.secondaryCarrierOn && !config.secondaryCarrier.isEmpty) || config.secondaryGsmOn || config.secondaryCarrierBadgeOn {
            let name = config.secondaryCarrierOn ? config.secondaryCarrier : nil
            let badge = config.secondaryCarrierBadgeOn ? config.secondaryCarrierBadge : nil
            let bars = config.secondaryGsmOn ? config.secondaryGsmBars : nil
            let secondaryType = hasPrimaryCellular ? 0 : config.cellularType
            dataPairs.append(("secondaryCellularEntry", .uid(addCellular(name, badge: badge, bars: bars, type: secondaryType))))
        }
        if config.timeOn && !config.time.isEmpty {
            let entryIdx = addStringEntry(config.time)
            dataPairs.append(("timeEntry", .uid(entryIdx)))
            dataPairs.append(("shortTimeEntry", .uid(entryIdx)))
        }
        if config.batteryOn {
            dataPairs.append(("mainBatteryEntry", .uid(addBattery(config.battery))))
        }
        if config.wifiOn {
            dataPairs.append(("wifiEntry", .uid(addWifi(config.wifiBars))))
        }
        if config.hideVPN {
            dataPairs.append(("vpnEntry", .uid(addDisabledEntry())))
        }
        if config.hideLocation {
            dataPairs.append(("locationEntry", .uid(addDisabledLocationEntry())))
        }
        if config.hideRotationLock {
            dataPairs.append(("rotationLockEntry", .uid(addDisabledEntry())))
        }
        if config.hideAlarm {
            dataPairs.append(("alarmEntry", .uid(addDisabledEntry())))
        }
        if config.hideRingerSilence {
            dataPairs.append(("ringerSilenceEntry", .uid(addDisabledBoolEntry())))
        }
        if config.hideQuietMode {
            dataPairs.append(("quietModeEntry", .uid(addDisabledQuietModeEntry())))
        }
        if config.hideBluetooth {
            dataPairs.append(("bluetoothEntry", .uid(addDisabledBluetoothEntry())))
        }

        dataPairs.append(("$class", classUID("STStatusBarData", ["STStatusBarData", "NSObject"])))
        objects[dataIndex] = .dict(dataPairs)

        let setClass = classUID("NSSet", ["NSSet", "NSObject"])
        rootPairs.append(("suppressedBackgroundActivityIdentifiers",
                          .uid(add(.dict([
                            ("$class", setClass),
                            ("NS.objects", .array([])),
                          ])))))
        rootPairs.append(("$class", classUID(
            "_SBSystemStatusStatusBarOverridesArchiveRecord",
            ["_SBSystemStatusStatusBarOverridesArchiveRecord", "NSObject"])))
        objects[rootIndex] = .dict(rootPairs)

        let archive = BPValue.dict([
            ("$archiver", .string("NSKeyedArchiver")),
            ("$version", .int(100000)),
            ("$top", .dict([("root", .uid(rootIndex))])),
            ("$objects", .array(objects)),
        ])
        let encoded = BinaryPlist.encode(archive)
        return encoded.isEmpty ? nil : encoded
    }

    /// Resolve binary UIDs through Foundation without loading SpringBoard classes.
    /// A valid non-cellular archive has two nil names. A decoding failure returns nil.
    static func carrierNames(from data: Data) -> (primary: String?, secondary: String?)? {
        guard let bar = decodeBar(from: data) else { return nil }
        return (bar.primary?.name, bar.secondary?.name)
    }

    static func cellularBadges(from data: Data) -> (primary: String?, secondary: String?)? {
        guard let bar = decodeBar(from: data) else { return nil }
        return (bar.primary?.badge, bar.secondary?.badge)
    }

    /// Reconstructs editor settings from an archive already stored on the device.
    /// Fields that are absent in the archive are left disabled so re-applying does
    /// not add overrides the user never requested.
    static func config(from data: Data) -> StatusBarConfig? {
        guard let bar = decodeDetailBar(from: data) else { return nil }
        var config = StatusBarConfig()
        if let primary = bar.primary {
            config.carrier = primary.name ?? ""
            config.carrierBadge = primary.badge ?? ""
            config.carrierBadgeOn = !(primary.badge ?? "").isEmpty
            config.gsmOn = (primary.bars ?? 0) > 0
            config.gsmBars = max(0, min(4, primary.bars ?? 4))
            config.show5G = primary.type == 10
        }
        if let secondary = bar.secondary {
            config.secondaryCarrier = secondary.name ?? ""
            config.secondaryCarrierBadge = secondary.badge ?? ""
            config.secondaryCarrierBadgeOn = !(secondary.badge ?? "").isEmpty
            config.secondaryGsmOn = (secondary.bars ?? 0) > 0
            config.secondaryGsmBars = max(0, min(4, secondary.bars ?? 4))
            if secondary.type == 10 { config.show5G = true }
        }
        if let time = bar.time?.string ?? bar.shortTime?.string, !time.isEmpty {
            config.timeOn = true
            config.time = time
        }
        if let battery = bar.battery {
            config.batteryOn = true
            config.battery = max(0, min(100, battery.capacity ?? 0))
            let detail = battery.detail ?? ""
            config.separatePercent = !detail.isEmpty
            if let value = Int(detail.filter { $0.isNumber }.prefix(3)) {
                config.percent = max(0, min(100, value))
            } else {
                config.percent = config.battery
            }
        }
        if let wifi = bar.wifi {
            config.wifiOn = true
            config.wifiBars = max(0, min(3, wifi.bars ?? 3))
        }
        let flags: [(String, BaseEntry?)] = [
            ("VPN", bar.vpn), ("Location", bar.location), ("Alarm", bar.alarm),
            ("Bluetooth", bar.bluetooth), ("RotationLock", bar.rotationLock),
            ("DoNotDisturb", bar.quietMode), ("RingerSilence", bar.ringerSilence),
        ]
        for flag in flags where flag.1?.enabled == false {
            config.hidden.insert(flag.0)
        }
        return config
    }

    /// Human-readable description of the fields actually present in the archive.
    static func detailedSummary(from data: Data) -> String? {
        guard let bar = decodeDetailBar(from: data) else { return nil }
        let missing = L("нет данных")
        func cellular(_ entry: Cellular?) -> String {
            guard let entry else { return missing }
            var parts: [String] = []
            if let name = entry.name, !name.isEmpty { parts.append(L("имя «%@»", name)) }
            if let badge = entry.badge, !badge.isEmpty { parts.append(L("бейдж «%@»", badge)) }
            if let bars = entry.bars { parts.append(L("делений %@", String(bars))) }
            if let type = entry.type, type != 0 {
                parts.append(type == 10 ? "5G" : L("тип %@", String(type)))
            }
            return parts.isEmpty ? L("запись есть") : parts.joined(separator: ", ")
        }
        var lines = [
            L("SIM 1: %@", cellular(bar.primary)),
            L("SIM 2: %@", cellular(bar.secondary)),
        ]
        if let time = bar.time?.string ?? bar.shortTime?.string, !time.isEmpty {
            lines.append(L("Часы: %@", time))
        }
        if let battery = bar.battery {
            var line = L("Батарея: %@%%", String(battery.capacity ?? 0))
            if let detail = battery.detail, !detail.isEmpty { line += L(", подпись %@", detail) }
            lines.append(line)
        }
        if let wifi = bar.wifi { lines.append(L("Wi-Fi: %@ / 3", String(wifi.bars ?? 0))) }
        let flags: [(String, BaseEntry?)] = [
            ("VPN", bar.vpn), ("Location", bar.location), ("Alarm", bar.alarm),
            ("Bluetooth", bar.bluetooth), ("RotationLock", bar.rotationLock),
            ("DoNotDisturb", bar.quietMode), ("RingerSilence", bar.ringerSilence),
        ]
        let hidden = flags.compactMap { $0.1?.enabled == false ? $0.0 : nil }
        if !hidden.isEmpty { lines.append(L("Скрыты значки: %@", hidden.joined(separator: ", "))) }
        return lines.joined(separator: "\n")
    }

    private static let requiredEntryClasses: [String: String] = [
        "cellularEntry": "STStatusBarDataCellularEntry",
        "secondaryCellularEntry": "STStatusBarDataCellularEntry",
        "timeEntry": "STStatusBarDataStringEntry",
        "shortTimeEntry": "STStatusBarDataStringEntry",
        "mainBatteryEntry": "STStatusBarDataBatteryEntry",
        "wifiEntry": "STStatusBarDataWifiEntry",
        "vpnEntry": "STStatusBarDataEntry",
        "locationEntry": "STStatusBarDataLocationEntry",
        "rotationLockEntry": "STStatusBarDataEntry",
        "alarmEntry": "STStatusBarDataEntry",
        "ringerSilenceEntry": "STStatusBarDataBoolEntry",
        "quietModeEntry": "STStatusBarDataQuietModeEntry",
        "bluetoothEntry": "STStatusBarDataBluetoothEntry",
    ]

    /// Pre-flight validation executed BEFORE touching SpringBoard's archive file.
    /// Returns nil when valid, or an error reason if malformed / rejected by SystemStatus.
    static func validateForSystem(_ data: Data) -> String? {
        guard data.count >= 64, data.starts(with: Data("bplist00".utf8)) else {
            return "not a binary plist"
        }
        var fmt = PropertyListSerialization.PropertyListFormat.xml
        guard let raw = try? PropertyListSerialization.propertyList(from: data, options: [], format: &fmt),
              fmt == .binary,
              let top = raw as? [String: Any],
              (top["$archiver"] as? String) == "NSKeyedArchiver",
              let objects = top["$objects"] as? [Any], !objects.isEmpty else {
            return "binary plist round-trip failed"
        }
        // Reject any STStatusBarData dict containing unknown entry keys.
        let dicts = objects.compactMap { $0 as? [String: Any] }
        let statusDataClassIndices = Set(objects.enumerated().compactMap { idx, obj -> Int? in
            guard let d = obj as? [String: Any],
                  (d["$classname"] as? String) == "STStatusBarData" else { return nil }
            return idx
        })
        guard !statusDataClassIndices.isEmpty else {
            return "missing STStatusBarData class descriptor"
        }
        for d in dicts where d.keys.contains(where: { requiredEntryClasses[$0] != nil }) {
            for k in d.keys where k != "$class" && requiredEntryClasses[k] == nil {
                return "unexpected STStatusBarData key: \(k)"
            }
        }
        // Strict exact-subclass unarchive check (blocks v0.1.4 wrong-subclass crashes on all platforms).
        if let subclassErr = validateExactSubclasses(data) {
            return subclassErr
        }
        guard decodeBar(from: data) != nil else {
            return "projection unarchive check failed"
        }
        #if os(iOS)
        guard systemStatusAvailable else { return "SystemStatus unavailable" }
        do {
            guard let decoder = try? NSKeyedUnarchiver(forReadingFrom: data) else {
                return "NSKeyedUnarchiver init failed"
            }
            decoder.requiresSecureCoding = true
            decoder.decodingFailurePolicy = .setErrorAndReturn
            decoder.setClass(LiveSystemStatusRecord.self, forClassName: "_SBSystemStatusStatusBarOverridesArchiveRecord")
            let rec = decoder.decodeObject(of: LiveSystemStatusRecord.self, forKey: NSKeyedArchiveRootObjectKey)
            decoder.finishDecoding()
            if let err = decoder.error {
                let error = err as NSError
                let reason = error.userInfo[NSDebugDescriptionErrorKey] as? String
                    ?? error.localizedFailureReason ?? error.localizedDescription
                return "SystemStatus rejected archive (\(error.domain) \(error.code)): \(reason)"
            }
            guard let stObj = rec?.statusBarData as? NSObject else {
                return "SystemStatus decoded nil STStatusBarData"
            }
            for (key, expectedClass) in requiredEntryClasses {
                guard stObj.responds(to: NSSelectorFromString(key)) else { continue }
                if let entry = stObj.value(forKey: key) as? NSObject {
                    let actualClass = NSStringFromClass(type(of: entry))
                    if actualClass != expectedClass {
                        return "SystemStatus subclass mismatch for \(key): expected \(expectedClass), got \(actualClass)"
                    }
                }
            }
        }
        #endif
        return nil
    }

    private static func validateExactSubclasses(_ data: Data) -> String? {
        guard let decoder = try? NSKeyedUnarchiver(forReadingFrom: data) else {
            return "strict NSKeyedUnarchiver init failed"
        }
        decoder.requiresSecureCoding = true
        decoder.decodingFailurePolicy = .setErrorAndReturn
        decoder.setClass(StrictRecord.self, forClassName: "_SBSystemStatusStatusBarOverridesArchiveRecord")
        decoder.setClass(StrictBarData.self, forClassName: "STStatusBarData")
        decoder.setClass(StrictCellularEntry.self, forClassName: "STStatusBarDataCellularEntry")
        decoder.setClass(StrictStringEntry.self, forClassName: "STStatusBarDataStringEntry")
        decoder.setClass(StrictBatteryEntry.self, forClassName: "STStatusBarDataBatteryEntry")
        decoder.setClass(StrictWifiEntry.self, forClassName: "STStatusBarDataWifiEntry")
        decoder.setClass(StrictBaseEntry.self, forClassName: "STStatusBarDataEntry")
        decoder.setClass(StrictLocationEntry.self, forClassName: "STStatusBarDataLocationEntry")
        decoder.setClass(StrictBoolEntry.self, forClassName: "STStatusBarDataBoolEntry")
        decoder.setClass(StrictQuietModeEntry.self, forClassName: "STStatusBarDataQuietModeEntry")
        decoder.setClass(StrictBluetoothEntry.self, forClassName: "STStatusBarDataBluetoothEntry")
        let rec = decoder.decodeObject(of: StrictRecord.self, forKey: NSKeyedArchiveRootObjectKey)
        decoder.finishDecoding()
        if let err = decoder.error {
            return "strict subclass check failed: \(err.localizedDescription)"
        }
        guard rec?.bar != nil else {
            return "strict subclass check decoded nil statusBarData"
        }
        return nil
    }

    // Disjoint proxy classes (none inherits from StrictBaseEntry) so encoding a base
    // STStatusBarDataEntry for locationEntry / quietModeEntry / ringerSilenceEntry /
    // bluetoothEntry fails NSKeyedUnarchiver's class check immediately.
    @objc(SKStatusBarStrictRecord)
    private final class StrictRecord: NSObject, NSSecureCoding {
        static var supportsSecureCoding: Bool { true }
        let bar: StrictBarData?
        required init?(coder: NSCoder) {
            bar = coder.decodeObject(of: StrictBarData.self, forKey: "statusBarData")
            _ = coder.decodeObject(of: [NSSet.self, NSString.self],
                                   forKey: "suppressedBackgroundActivityIdentifiers")
        }
        func encode(with coder: NSCoder) { coder.failWithError(CocoaError(.featureUnsupported)) }
    }

    @objc(SKStatusBarStrictBarData)
    private final class StrictBarData: NSObject, NSSecureCoding {
        static var supportsSecureCoding: Bool { true }
        required init?(coder: NSCoder) {
            _ = coder.decodeObject(of: StrictCellularEntry.self, forKey: "cellularEntry")
            _ = coder.decodeObject(of: StrictCellularEntry.self, forKey: "secondaryCellularEntry")
            _ = coder.decodeObject(of: StrictStringEntry.self, forKey: "timeEntry")
            _ = coder.decodeObject(of: StrictStringEntry.self, forKey: "shortTimeEntry")
            _ = coder.decodeObject(of: StrictBatteryEntry.self, forKey: "mainBatteryEntry")
            _ = coder.decodeObject(of: StrictWifiEntry.self, forKey: "wifiEntry")
            _ = coder.decodeObject(of: StrictStringEntry.self, forKey: "backNavigationEntry")
            _ = coder.decodeObject(of: StrictBaseEntry.self, forKey: "vpnEntry")
            _ = coder.decodeObject(of: StrictLocationEntry.self, forKey: "locationEntry")
            _ = coder.decodeObject(of: StrictBaseEntry.self, forKey: "rotationLockEntry")
            _ = coder.decodeObject(of: StrictBaseEntry.self, forKey: "alarmEntry")
            _ = coder.decodeObject(of: StrictBoolEntry.self, forKey: "ringerSilenceEntry")
            _ = coder.decodeObject(of: StrictQuietModeEntry.self, forKey: "quietModeEntry")
            _ = coder.decodeObject(of: StrictBluetoothEntry.self, forKey: "bluetoothEntry")
        }
        func encode(with coder: NSCoder) { coder.failWithError(CocoaError(.featureUnsupported)) }
    }

    @objc(SKStatusBarStrictCellularEntry)
    private final class StrictCellularEntry: NSObject, NSSecureCoding {
        static var supportsSecureCoding: Bool { true }
        required init?(coder: NSCoder) {
            _ = coder.decodeObject(of: NSString.self, forKey: "string")
            _ = coder.decodeObject(of: NSString.self, forKey: "crossfadeString")
            _ = coder.decodeObject(of: NSString.self, forKey: "badgeString")
            _ = coder.decodeObject(of: NSString.self, forKey: "suffixString")
        }
        func encode(with coder: NSCoder) { coder.failWithError(CocoaError(.featureUnsupported)) }
    }

    @objc(SKStatusBarStrictStringEntry)
    private final class StrictStringEntry: NSObject, NSSecureCoding {
        static var supportsSecureCoding: Bool { true }
        required init?(coder: NSCoder) {
            _ = coder.decodeObject(of: NSString.self, forKey: "stringValue")
        }
        func encode(with coder: NSCoder) { coder.failWithError(CocoaError(.featureUnsupported)) }
    }

    @objc(SKStatusBarStrictBatteryEntry)
    private final class StrictBatteryEntry: NSObject, NSSecureCoding {
        static var supportsSecureCoding: Bool { true }
        required init?(coder: NSCoder) {
            _ = coder.decodeObject(of: NSString.self, forKey: "detailString")
        }
        func encode(with coder: NSCoder) { coder.failWithError(CocoaError(.featureUnsupported)) }
    }

    @objc(SKStatusBarStrictWifiEntry)
    private final class StrictWifiEntry: NSObject, NSSecureCoding {
        static var supportsSecureCoding: Bool { true }
        required init?(coder: NSCoder) {
            _ = coder.decodeObject(of: NSString.self, forKey: "string")
        }
        func encode(with coder: NSCoder) { coder.failWithError(CocoaError(.featureUnsupported)) }
    }

    @objc(SKStatusBarStrictBaseEntry)
    private final class StrictBaseEntry: NSObject, NSSecureCoding {
        static var supportsSecureCoding: Bool { true }
        required init?(coder: NSCoder) {}
        func encode(with coder: NSCoder) { coder.failWithError(CocoaError(.featureUnsupported)) }
    }

    @objc(SKStatusBarStrictLocationEntry)
    private final class StrictLocationEntry: NSObject, NSSecureCoding {
        static var supportsSecureCoding: Bool { true }
        required init?(coder: NSCoder) {}
        func encode(with coder: NSCoder) { coder.failWithError(CocoaError(.featureUnsupported)) }
    }

    @objc(SKStatusBarStrictBoolEntry)
    private final class StrictBoolEntry: NSObject, NSSecureCoding {
        static var supportsSecureCoding: Bool { true }
        required init?(coder: NSCoder) {}
        func encode(with coder: NSCoder) { coder.failWithError(CocoaError(.featureUnsupported)) }
    }

    @objc(SKStatusBarStrictQuietModeEntry)
    private final class StrictQuietModeEntry: NSObject, NSSecureCoding {
        static var supportsSecureCoding: Bool { true }
        required init?(coder: NSCoder) {
            _ = coder.decodeObject(of: NSString.self, forKey: "focusName")
            _ = coder.decodeObject(of: NSString.self, forKey: "imageName")
        }
        func encode(with coder: NSCoder) { coder.failWithError(CocoaError(.featureUnsupported)) }
    }

    @objc(SKStatusBarStrictBluetoothEntry)
    private final class StrictBluetoothEntry: NSObject, NSSecureCoding {
        static var supportsSecureCoding: Bool { true }
        required init?(coder: NSCoder) {
            _ = coder.decodeObject(of: StrictBatteryEntry.self, forKey: "batteryEntry")
        }
        func encode(with coder: NSCoder) { coder.failWithError(CocoaError(.featureUnsupported)) }
    }

    #if os(iOS)
    private static let systemStatusAvailable: Bool = {
        _ = dlopen("/System/Library/PrivateFrameworks/SystemStatus.framework/SystemStatus", RTLD_LAZY)
        return NSClassFromString("STStatusBarData") != nil
    }()

    @objc(SKStatusBarLiveRecord)
    private final class LiveSystemStatusRecord: NSObject, NSSecureCoding {
        static var supportsSecureCoding: Bool { true }

        let statusBarData: AnyObject?
        let suppressed: NSSet?

        required init?(coder: NSCoder) {
            if let cls = NSClassFromString("STStatusBarData") {
                statusBarData = coder.decodeObject(of: [cls], forKey: "statusBarData") as AnyObject?
            } else {
                statusBarData = nil
            }
            suppressed = coder.decodeObject(of: [NSSet.self, NSString.self],
                                            forKey: "suppressedBackgroundActivityIdentifiers") as? NSSet
        }

        func encode(with coder: NSCoder) {
            coder.failWithError(CocoaError(.featureUnsupported))
        }
    }
    #endif

    private static func decodeBar(from data: Data) -> BarData? {
        guard let decoder = try? NSKeyedUnarchiver(forReadingFrom: data) else {
            return nil
        }
        decoder.requiresSecureCoding = true
        decoder.decodingFailurePolicy = .setErrorAndReturn
        decoder.setClass(Record.self, forClassName: "_SBSystemStatusStatusBarOverridesArchiveRecord")
        decoder.setClass(BarData.self, forClassName: "STStatusBarData")
        decoder.setClass(Cellular.self, forClassName: "STStatusBarDataCellularEntry")
        let record = decoder.decodeObject(of: Record.self, forKey: NSKeyedArchiveRootObjectKey)
        decoder.finishDecoding()
        guard decoder.error == nil, let bar = record?.bar else {
            return nil
        }
        return bar
    }

    /// Read-only projections keep unrelated entries out of carrier diagnostics.
    @objc(SKStatusBarRecord)
    private final class Record: NSObject, NSSecureCoding {
        static var supportsSecureCoding: Bool { true }

        let bar: BarData?

        required init?(coder: NSCoder) {
            bar = coder.decodeObject(of: BarData.self, forKey: "statusBarData")
        }

        func encode(with coder: NSCoder) {
            coder.failWithError(CocoaError(.featureUnsupported))
        }
    }

    @objc(SKStatusBarData)
    private final class BarData: NSObject, NSSecureCoding {
        static var supportsSecureCoding: Bool { true }

        let primary: Cellular?
        let secondary: Cellular?

        required init?(coder: NSCoder) {
            primary = coder.decodeObject(of: Cellular.self, forKey: "cellularEntry")
            secondary = coder.decodeObject(of: Cellular.self, forKey: "secondaryCellularEntry")
        }

        func encode(with coder: NSCoder) {
            coder.failWithError(CocoaError(.featureUnsupported))
        }
    }

    /// Full projection used only for editor round-tripping and diagnostics.
    /// Decoding is tolerant: an unknown or mismatched optional entry must not
    /// hide the fields that did decode, so the final decoder error is ignored.
    private static func decodeDetailBar(from data: Data) -> DetailBarData? {
        guard let decoder = try? NSKeyedUnarchiver(forReadingFrom: data) else {
            return nil
        }
        decoder.requiresSecureCoding = true
        decoder.decodingFailurePolicy = .setErrorAndReturn
        decoder.setClass(DetailRecord.self, forClassName: "_SBSystemStatusStatusBarOverridesArchiveRecord")
        decoder.setClass(DetailBarData.self, forClassName: "STStatusBarData")
        decoder.setClass(Cellular.self, forClassName: "STStatusBarDataCellularEntry")
        decoder.setClass(StringEntry.self, forClassName: "STStatusBarDataStringEntry")
        decoder.setClass(BatteryEntry.self, forClassName: "STStatusBarDataBatteryEntry")
        decoder.setClass(WifiEntry.self, forClassName: "STStatusBarDataWifiEntry")
        decoder.setClass(BaseEntry.self, forClassName: "STStatusBarDataEntry")
        decoder.setClass(BaseEntry.self, forClassName: "STStatusBarDataBoolEntry")
        decoder.setClass(BaseEntry.self, forClassName: "STStatusBarDataBoolImageEntry")
        decoder.setClass(BaseEntry.self, forClassName: "STStatusBarDataImageEntry")
        decoder.setClass(BaseEntry.self, forClassName: "STStatusBarDataLabelEntry")
        decoder.setClass(BaseEntry.self, forClassName: "STStatusBarDataLocationEntry")
        decoder.setClass(BaseEntry.self, forClassName: "STStatusBarDataQuietModeEntry")
        decoder.setClass(BaseEntry.self, forClassName: "STStatusBarDataBluetoothEntry")
        let record = decoder.decodeObject(of: DetailRecord.self, forKey: NSKeyedArchiveRootObjectKey)
        decoder.finishDecoding()
        return record?.bar
    }

    @objc(SKStatusBarDetailRecord)
    private final class DetailRecord: NSObject, NSSecureCoding {
        static var supportsSecureCoding: Bool { true }

        let bar: DetailBarData?

        required init?(coder: NSCoder) {
            bar = coder.decodeObject(of: DetailBarData.self, forKey: "statusBarData")
        }

        func encode(with coder: NSCoder) {
            coder.failWithError(CocoaError(.featureUnsupported))
        }
    }

    @objc(SKStatusBarDetailData)
    private final class DetailBarData: NSObject, NSSecureCoding {
        static var supportsSecureCoding: Bool { true }

        let primary: Cellular?
        let secondary: Cellular?
        let time: StringEntry?
        let shortTime: StringEntry?
        let battery: BatteryEntry?
        let wifi: WifiEntry?
        let vpn: BaseEntry?
        let location: BaseEntry?
        let rotationLock: BaseEntry?
        let alarm: BaseEntry?
        let ringerSilence: BaseEntry?
        let quietMode: BaseEntry?
        let bluetooth: BaseEntry?

        required init?(coder: NSCoder) {
            primary = coder.decodeObject(of: Cellular.self, forKey: "cellularEntry")
            secondary = coder.decodeObject(of: Cellular.self, forKey: "secondaryCellularEntry")
            time = coder.decodeObject(of: StringEntry.self, forKey: "timeEntry")
            shortTime = coder.decodeObject(of: StringEntry.self, forKey: "shortTimeEntry")
            battery = coder.decodeObject(of: BatteryEntry.self, forKey: "mainBatteryEntry")
            wifi = coder.decodeObject(of: WifiEntry.self, forKey: "wifiEntry")
            vpn = coder.decodeObject(of: BaseEntry.self, forKey: "vpnEntry")
            location = coder.decodeObject(of: BaseEntry.self, forKey: "locationEntry")
            rotationLock = coder.decodeObject(of: BaseEntry.self, forKey: "rotationLockEntry")
            alarm = coder.decodeObject(of: BaseEntry.self, forKey: "alarmEntry")
            ringerSilence = coder.decodeObject(of: BaseEntry.self, forKey: "ringerSilenceEntry")
            quietMode = coder.decodeObject(of: BaseEntry.self, forKey: "quietModeEntry")
            bluetooth = coder.decodeObject(of: BaseEntry.self, forKey: "bluetoothEntry")
        }

        func encode(with coder: NSCoder) {
            coder.failWithError(CocoaError(.featureUnsupported))
        }
    }

    @objc(SKStatusBarCellular)
    private final class Cellular: NSObject, NSSecureCoding {
        static var supportsSecureCoding: Bool { true }

        let name: String?
        let badge: String?
        let bars: Int?
        let type: Int?

        required init?(coder: NSCoder) {
            name = coder.decodeObject(of: NSString.self, forKey: "string") as String?
            badge = coder.decodeObject(of: NSString.self, forKey: "badgeString") as String?
            // Primitives are stored inline in keyed archives, so use the typed decoders.
            bars = coder.containsValue(forKey: "displayValue") ? coder.decodeInteger(forKey: "displayValue") : nil
            type = coder.containsValue(forKey: "type") ? coder.decodeInteger(forKey: "type") : nil
        }

        func encode(with coder: NSCoder) {
            coder.failWithError(CocoaError(.featureUnsupported))
        }
    }

    @objc(SKStatusBarStringEntry)
    private final class StringEntry: NSObject, NSSecureCoding {
        static var supportsSecureCoding: Bool { true }

        let string: String?

        required init?(coder: NSCoder) {
            string = coder.decodeObject(of: NSString.self, forKey: "stringValue") as String?
        }

        func encode(with coder: NSCoder) {
            coder.failWithError(CocoaError(.featureUnsupported))
        }
    }

    @objc(SKStatusBarBatteryEntry)
    private final class BatteryEntry: NSObject, NSSecureCoding {
        static var supportsSecureCoding: Bool { true }

        let capacity: Int?
        let detail: String?

        required init?(coder: NSCoder) {
            capacity = coder.containsValue(forKey: "capacity") ? coder.decodeInteger(forKey: "capacity") : nil
            detail = coder.decodeObject(of: NSString.self, forKey: "detailString") as String?
        }

        func encode(with coder: NSCoder) {
            coder.failWithError(CocoaError(.featureUnsupported))
        }
    }

    @objc(SKStatusBarWifiEntry)
    private final class WifiEntry: NSObject, NSSecureCoding {
        static var supportsSecureCoding: Bool { true }

        let bars: Int?

        required init?(coder: NSCoder) {
            bars = coder.containsValue(forKey: "displayValue") ? coder.decodeInteger(forKey: "displayValue") : nil
        }

        func encode(with coder: NSCoder) {
            coder.failWithError(CocoaError(.featureUnsupported))
        }
    }

    @objc(SKStatusBarBaseEntry)
    private final class BaseEntry: NSObject, NSSecureCoding {
        static var supportsSecureCoding: Bool { true }

        let enabled: Bool

        required init?(coder: NSCoder) {
            enabled = coder.containsValue(forKey: "enabled") ? coder.decodeBool(forKey: "enabled") : true
        }

        func encode(with coder: NSCoder) {
            coder.failWithError(CocoaError(.featureUnsupported))
        }
    }
}
