// Stand-ins for the macOS command-line tests. Never open a live device file.
import Foundation

enum ExploitEngine: String { case hotd0g, jailbreak, dopamine }

enum SystemFileAccess {
    static func withAccess<T>(engine: ExploitEngine, targetPath: String, requireWritable: Bool,
                              body: (String) throws -> T) throws -> T {
        fatalError("Unexpected device access in status bar tests")
    }

    static func verifiedWrite(data: Data, targetPath: String, accessPath: String,
                              createIfMissing: Bool, engine: ExploitEngine) throws {
        fatalError("Unexpected write in status bar tests")
    }
}

enum SafetyNetStore {
    enum Feature { case system }
    static func captureBeforeWrite(targetPath: String, accessPath: String, feature: Feature,
                                   engine: String, title: String) {
        fatalError("Unexpected snapshot in status bar tests")
    }
}
