import Foundation

/// Resolves the iOS version used for feature availability checks. Uses debug
/// mock version when set, the pairing plist version for pairing-file engines,
/// and the live system version otherwise.
nonisolated enum DeviceSoftwareVersion {
    struct Version: Comparable, Equatable {
        let major: Int
        let minor: Int
        let patch: Int

        init(major: Int, minor: Int = 0, patch: Int = 0) {
            self.major = major
            self.minor = minor
            self.patch = patch
        }

        init?(_ raw: String) {
            let parts = raw.trimmingCharacters(in: .whitespacesAndNewlines)
                .split(separator: ".")
                .compactMap { Int($0) }
            guard let major = parts.first, major > 0 else { return nil }
            self.major = major
            self.minor = parts.count > 1 ? parts[1] : 0
            self.patch = parts.count > 2 ? parts[2] : 0
        }

        static func < (lhs: Version, rhs: Version) -> Bool {
            if lhs.major != rhs.major { return lhs.major < rhs.major }
            if lhs.minor != rhs.minor { return lhs.minor < rhs.minor }
            return lhs.patch < rhs.patch
        }

        var string: String { "\(major).\(minor).\(patch)" }
    }

    static var current: Version {
        let os = ProcessInfo.processInfo.operatingSystemVersion
        return Version(major: os.majorVersion, minor: os.minorVersion, patch: os.patchVersion)
    }

    static var effective: Version {
        if let mock = UserDefaults.standard.string(forKey: "debugMockIOSVersion"),
           let version = Version(mock) {
            return version
        }
        let engineRaw = UserDefaults.standard.string(forKey: "selectedExploitEngine") ?? ""
        let pairingEngines: Set<String> = ["Airlift", "SparseRestore", "BookRestore"]
        if pairingEngines.contains(engineRaw),
           let data = try? Data(contentsOf: URL(fileURLWithPath: PairingController.pairingFilePath())),
           let plist = try? PropertyListSerialization.propertyList(from: data, options: [], format: nil) as? [String: Any],
           let versionString = plist["ProductVersion"] as? String,
           let version = Version(versionString) {
            return version
        }
        return current
    }

    static func isAtLeast(_ major: Int, _ minor: Int = 0) -> Bool {
        effective >= Version(major: major, minor: minor)
    }
}

/// Central iOS feature availability matrix. Features that do not exist on an
/// OS version are hidden from the UI instead of producing errors at runtime.
nonisolated enum FeatureAvailability {
    static func minimumVersion(for feature: ExploitFeature) -> DeviceSoftwareVersion.Version {
        switch feature {
        case .wallpapers:
            // Animated .tendies wallpapers and the PosterBoard workflow require iOS 17+.
            return DeviceSoftwareVersion.Version(major: 17, minor: 0)
        case .passcode, .resolution, .fonts, .lockscreenFootnote, .mobileGestalt, .walletCard:
            return DeviceSoftwareVersion.Version(major: 15, minor: 0)
        }
    }

    static func isSupported(_ feature: ExploitFeature, version: DeviceSoftwareVersion.Version = DeviceSoftwareVersion.effective) -> Bool {
        version >= minimumVersion(for: feature)
    }
}
