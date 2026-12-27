import Darwin
import Foundation

/// Activates written status bar settings without asking the user to power-cycle.
///
/// On iOS 27+ SpringBoard reads `StatusBarOverrides.archive` during launch, while
/// `systemstatusd` keeps the active override in memory and survives a plain
/// SpringBoard restart. Therefore:
/// - applying an archive (or restoring one from Safety Net) only needs a respring;
/// - removing the archive also needs `systemstatusd` restarted, otherwise
///   SpringBoard writes the cached override back to disk after a respring.
nonisolated enum StatusBarActivation {
    static var isJailbreakEnvironment: Bool {
        if geteuid() == 0 || getuid() == 0 { return true }
        let fm = FileManager.default
        return fm.fileExists(atPath: "/var/jb") || fm.fileExists(atPath: "/private/var/jb")
    }

    private static let binarySearchDirs = [
        "/var/jb/usr/bin",
        "/var/jb/bin",
        "/var/jb/usr/sbin",
        "/usr/bin",
        "/bin",
        "/usr/sbin"
    ]

    private static func resolveExecutable(named name: String) -> String? {
        let fm = FileManager.default
        for dir in binarySearchDirs {
            let candidate = "\(dir)/\(name)"
            if fm.isExecutableFile(atPath: candidate) {
                return candidate
            }
        }
        return nil
    }

    /// Runs a system binary when it exists and waits for it to finish.
    /// Returns the exit code, or -1 when the binary is missing or failed to start.
    @discardableResult
    static func runBinary(named name: String, args: [String]) -> Int32 {
        #if targetEnvironment(simulator)
        return -1
        #else
        guard let bin = resolveExecutable(named: name) else { return -1 }
        var pid: pid_t = 0
        let argv = [bin] + args
        let cArgs: [UnsafeMutablePointer<CChar>?] = argv.map { strdup($0) } + [nil]
        defer {
            for ptr in cArgs where ptr != nil {
                free(ptr)
            }
        }
        guard posix_spawn(&pid, bin, nil, nil, cArgs, environ) == 0 else { return -1 }
        var status: Int32 = 0
        while waitpid(pid, &status, 0) < 0 {
            if errno != EINTR { break }
        }
        return (status & 0x7f) == 0 ? (status >> 8) & 0xff : -1
        #endif
    }

    /// Restarts SpringBoard. Direct signals and jailbreak helpers are tried first;
    /// the WebKit NeoSpring fallback runs through SwissKnifeManager with its
    /// overlay and watchdog.
    @MainActor
    static func respring(manager: SwissKnifeManager) {
        #if targetEnvironment(simulator)
        return
        #else
        if SKKillProcessNamed("SpringBoard", SIGKILL) {
            ExploitLog.success("StatusBar", "SpringBoard перезапущен напрямую.")
            return
        }
        if isJailbreakEnvironment {
            if runBinary(named: "sbreload", args: []) == 0 { return }
            if runBinary(named: "killall", args: ["-9", "SpringBoard"]) == 0 { return }
            if runBinary(named: "launchctl", args: ["kickstart", "-k", "system/com.apple.SpringBoard"]) == 0 { return }
        }
        manager.respring()
        #endif
    }

    /// Clears the in-memory status bar override and restarts SpringBoard.
    /// Returns true when a refresh was triggered without a full reboot.
    @MainActor
    static func clearOverrideCacheAndRespring(manager: SwissKnifeManager) -> Bool {
        #if targetEnvironment(simulator)
        return false
        #else
        guard SKKillProcessNamed("systemstatusd", SIGKILL) else { return false }
        usleep(300_000)
        respring(manager: manager)
        return true
        #endif
    }

    /// Automatic userspace reboot for root/jailbreak environments. It restarts
    /// `systemstatusd` and SpringBoard together, so a removed archive stays gone.
    @MainActor
    static func rebootUserspaceIfPossible() -> Bool {
        #if targetEnvironment(simulator)
        return false
        #else
        guard isJailbreakEnvironment else { return false }
        if runBinary(named: "launchctl", args: ["reboot", "userspace"]) == 0 { return true }
        return runBinary(named: "reboot", args: []) == 0
        #endif
    }
}
