import Foundation

/// Real 5G for Russian SIM cards is enabled by pointing the SIM slot link inside
/// `/var/mobile/Library/Carrier Bundles/BundleLinks` at a signed system carrier
/// bundle that has the 5G switch and NR settings enabled (the CarrierSIM /
/// 5G First / CarrierSwitch method). The profile files stay signed by Apple;
/// only the symlink is changed, and a reboot is required.
///
/// This is not the visual 5G indicator from the status bar archive: the phone
/// really gets the "Voice & Data -> 5G" switch and NR capabilities of the donor
/// profile. Actual 5G registration still depends on the operator, coverage and
/// iPhone model (iPhone 12 or newer).
nonisolated enum Carrier5GSlot: Int, CaseIterable, Identifiable, Sendable {
    case sim1 = 1
    case sim2 = 2

    var id: Int { rawValue }

    var title: String { "SIM \(rawValue)" }

    var linkName: String {
        self == .sim1 ? "Carrier1Bundle.bundle" : "Carrier2Bundle.bundle"
    }
}

nonisolated enum Carrier5GOperator: String, CaseIterable, Identifiable, Sendable {
    case mts
    case beeline
    case megafon
    case tele2
    case yota
    case sberMobile
    case vkMobile

    var id: String { rawValue }

    var title: String {
        switch self {
        case .mts: return "МТС"
        case .beeline: return "Билайн"
        case .megafon: return "МегаФон"
        case .tele2: return "Tele2 / Т2"
        case .yota: return "Yota"
        case .sberMobile: return "Сбер Мобайл"
        case .vkMobile: return "VK Mobile"
        }
    }

    /// Donor bundles built into iOS, most preferred first.
    ///
    /// - МТС: Telia_dk on iPhone 14–17 / 16e / 17e / Air, Vodafone_ro on
    ///   iPhone 12 / 13 / SE 3 / 18.
    /// - Билайн, МегаФон, Т2, Yota и MVNO: MTN_cy, otherwise Vodafone_hu.
    func bundleCandidates(machine: String) -> [String] {
        switch self {
        case .mts:
            if Carrier5GProfileResolver.prefersVodafoneRo(machine: machine) {
                return ["Vodafone_ro", "Telia_dk", "Vodafone_hu", "MTN_cy"]
            }
            return ["Telia_dk", "Vodafone_ro", "Vodafone_hu", "MTN_cy"]
        case .beeline, .megafon, .tele2, .yota, .sberMobile, .vkMobile:
            return ["MTN_cy", "Vodafone_hu", "Vodafone_ro", "Telia_dk"]
        }
    }

    /// APN values the donor profile may replace. Nil means they depend on the
    /// MVNO and should be checked with the operator.
    var apn: (name: String, username: String, password: String)? {
        switch self {
        case .mts: return ("internet.mts.ru", "mts", "mts")
        case .beeline: return ("internet.beeline.ru", "beeline", "beeline")
        case .megafon: return ("internet", "", "")
        case .tele2: return ("internet.tele2.ru", "", "")
        case .yota: return ("internet.yota", "", "")
        case .sberMobile, .vkMobile: return nil
        }
    }
}

nonisolated struct Carrier5GProfile: Equatable, Sendable {
    let `operator`: Carrier5GOperator
    let slot: Carrier5GSlot
    /// Entry name inside `/System/Library/Carrier Bundles/iPhone`.
    let bundleEntry: String
    /// Absolute symlink target used inside `BundleLinks`.
    let symlinkTarget: String

    var displayName: String { bundleEntry.replacingOccurrences(of: ".bundle", with: "") }
}

nonisolated enum Carrier5GProfileResolver {
    static let systemBundleDirectory = "/System/Library/Carrier Bundles/iPhone"

    private static let numericAliases: [String: String] = [
        "Telia_dk": "23802",
        "Vodafone_ro": "22601",
        "Vodafone_hu": "21670",
        "MTN_cy": "28001",
    ]

    /// Directory entry names to try for a bundle name, in both iOS layouts
    /// (named `.bundle` folders and numeric MCCMNC aliases).
    static func bundleEntries(for name: String) -> [String] {
        let base = name.hasSuffix(".bundle") ? String(name.dropLast(".bundle".count)) : name
        var entries = [base + ".bundle", base]
        if let numeric = numericAliases[base] {
            entries.append(numeric)
        }
        return entries
    }

    /// Picks the first installed donor bundle from the operator's candidates.
    static func resolve(operator target: Carrier5GOperator,
                        slot: Carrier5GSlot,
                        machine: String,
                        availableBundles: Set<String>) -> Carrier5GProfile? {
        for name in target.bundleCandidates(machine: machine) {
            for entry in bundleEntries(for: name) where availableBundles.contains(entry) {
                return Carrier5GProfile(operator: target,
                                        slot: slot,
                                        bundleEntry: entry,
                                        symlinkTarget: systemBundleDirectory + "/" + entry)
            }
        }
        return nil
    }

    /// Fallback for the rare case when the system bundle directory cannot be
    /// listed: use the first candidate name without checking that it exists.
    static func resolveUnverified(operator target: Carrier5GOperator,
                                  slot: Carrier5GSlot,
                                  machine: String) -> Carrier5GProfile? {
        guard let name = target.bundleCandidates(machine: machine).first else { return nil }
        let entry = name.hasSuffix(".bundle") ? name : name + ".bundle"
        return Carrier5GProfile(operator: target,
                                slot: slot,
                                bundleEntry: entry,
                                symlinkTarget: systemBundleDirectory + "/" + entry)
    }

    /// iPhone 12 / 13 / SE 3 (iPhone13,x–iPhone14,x) and iPhone 18+ use
    /// Vodafone_ro for МТС; newer iPhone 14–17 models prefer Telia_dk.
    static func prefersVodafoneRo(machine: String) -> Bool {
        guard machine.hasPrefix("iPhone") else { return false }
        let rest = machine.dropFirst("iPhone".count)
        guard let majorPart = rest.split(separator: ",").first, let major = Int(majorPart) else { return false }
        return major <= 14 || major >= 19
    }
}
