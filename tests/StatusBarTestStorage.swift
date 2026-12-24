// Stand-ins for the macOS command-line tests. Never open a live device file.
import Foundation

enum ExploitEngine: String { case hotd0g, jailbreak, dopamine }

enum SystemFileAccess {
    static var testURL: URL?
    static func withAccess<T>(engine: ExploitEngine, targetPath: String, requireWritable: Bool,
                              body: (String) throws -> T) throws -> T {
        guard let testURL else { fatalError("Unexpected device access in status bar tests") }
        return try body(testURL.path)
    }

    static func verifiedWrite(data: Data, targetPath: String, accessPath: String,
                              createIfMissing: Bool, engine: ExploitEngine) throws {
        guard let testURL, testURL.path == accessPath else { fatalError("Unexpected write") }
        try data.write(to: testURL)
    }
}

enum SafetyNetStore {
    enum Feature { case system }
    static func captureBeforeWrite(targetPath: String, accessPath: String, feature: Feature,
                                   engine: String, title: String) {
        precondition(accessPath == SystemFileAccess.testURL?.path)
    }
}
