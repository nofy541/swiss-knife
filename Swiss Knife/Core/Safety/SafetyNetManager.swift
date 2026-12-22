import Combine
import Foundation
import SwiftUI

@MainActor
final class SafetyNetManager: ObservableObject {
    static let shared = SafetyNetManager()

    @Published private(set) var snapshots: [SafetySnapshot] = []
    @Published private(set) var totalBytes: Int64 = 0
    @Published private(set) var isBusy = false
    @Published var statusMessage: String = ""
    @Published var lastReport: SafetyNetRestoreReport?
    @Published var healthItems: [SafetyHealthCheckItem] = []

    private init() {
        reload()
    }

    func reload() {
        let loaded = SafetyNetStore.loadSnapshots()
        snapshots = loaded
        totalBytes = loaded.reduce(0) { $0 + $1.totalBytes }
    }

    func snapshot(withID id: UUID) -> SafetySnapshot? {
        snapshots.first { $0.id == id }
    }

    func restoreSnapshot(_ snapshot: SafetySnapshot, engineRaw: String? = nil, completion: (() -> Void)? = nil) {
        guard !isBusy else { return }
        isBusy = true
        statusMessage = L("Восстановление файлов из снимка...")
        lastReport = nil
        let engine = SafetyNetStore.normalizedEngine(engineRaw)

        DispatchQueue.global(qos: .userInitiated).async {
            let report = SafetyNetRestorer.restoreSnapshot(snapshot, engineRaw: engine)
            DispatchQueue.main.async {
                self.finishRestore(report: report, completion: completion)
            }
        }
    }

    func restoreAll(engineRaw: String? = nil, completion: (() -> Void)? = nil) {
        guard !isBusy else { return }
        isBusy = true
        statusMessage = L("Откат всех изменений...")
        lastReport = nil
        let engine = SafetyNetStore.normalizedEngine(engineRaw)

        DispatchQueue.global(qos: .userInitiated).async {
            let report = SafetyNetRestorer.restoreAll(engineRaw: engine)
            DispatchQueue.main.async {
                self.finishRestore(report: report, completion: completion)
            }
        }
    }

    private func finishRestore(report: SafetyNetRestoreReport, completion: (() -> Void)?) {
        isBusy = false
        lastReport = report
        statusMessage = report.summary
        reload()
        globallogger.log(L("[SafetyNet] %@", report.summary))
        if !report.errors.isEmpty {
            globallogger.log(L("[SafetyNet] Ошибки отката:\n%@", report.errors.joined(separator: "\n")))
        }
        completion?()
    }

    func deleteSnapshot(_ snapshot: SafetySnapshot) {
        guard !isBusy else { return }
        SafetyNetStore.deleteSnapshot(id: snapshot.id)
        reload()
    }

    func clearHistory() {
        guard !isBusy else { return }
        SafetyNetStore.clearAllSnapshots()
        reload()
        lastReport = nil
        healthItems = []
        statusMessage = L("История снимков очищена.")
    }

    func exportLog() -> URL? {
        guard let url = SafetyNetStore.exportLogJSON() else {
            statusMessage = L("Не удалось экспортировать журнал Safety Net.")
            return nil
        }
        return url
    }

    func runHealthCheck(selectedEngine: String) {
        var items: [SafetyHealthCheckItem] = []
        let fm = FileManager.default
        let root = SafetyNetStore.rootDirectory

        do {
            try fm.createDirectory(at: root, withIntermediateDirectories: true)
            let probe = root.appendingPathComponent(".write-test-\(UUID().uuidString)")
            try Data("ok".utf8).write(to: probe, options: [.atomic])
            try? fm.removeItem(at: probe)
            items.append(SafetyHealthCheckItem(
                title: L("Хранилище снимков"),
                detail: L("Каталог доступен для записи."),
                status: .ok
            ))
        } catch {
            items.append(SafetyHealthCheckItem(
                title: L("Хранилище снимков"),
                detail: L("Нет доступа для записи: %@", error.localizedDescription),
                status: .error
            ))
        }

        let snapshots = SafetyNetStore.loadSnapshots()
        var missingFiles = 0
        var sizeMismatch = 0
        for snapshot in snapshots {
            for record in snapshot.files where record.existedBefore {
                guard let blob = SafetyNetStore.blobData(snapshotID: snapshot.id, record: record) else {
                    missingFiles += 1
                    continue
                }
                if Int64(blob.count) != record.size {
                    sizeMismatch += 1
                }
            }
        }
        if snapshots.isEmpty {
            items.append(SafetyHealthCheckItem(
                title: L("Целостность снимков"),
                detail: L("Снимков пока нет — они создаются автоматически перед изменением системных файлов."),
                status: .info
            ))
        } else if missingFiles == 0 && sizeMismatch == 0 {
            items.append(SafetyHealthCheckItem(
                title: L("Целостность снимков"),
                detail: L("Все резервные копии на месте (%@ снимков).", String(snapshots.count)),
                status: .ok
            ))
        } else {
            items.append(SafetyHealthCheckItem(
                title: L("Целостность снимков"),
                detail: L("Повреждено или отсутствует файлов: %@, несовпадений размера: %@.", String(missingFiles), String(sizeMismatch)),
                status: .error
            ))
        }

        if let values = try? root.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]),
           let free = values.volumeAvailableCapacityForImportantUsage {
            let formatted = ByteCountFormatter.string(fromByteCount: free, countStyle: .file)
            let low = free < 100 * 1024 * 1024
            items.append(SafetyHealthCheckItem(
                title: L("Свободное место"),
                detail: L("Доступно: %@", formatted),
                status: low ? .warning : .ok
            ))
        }

        let engine = ExploitEngine(rawValue: selectedEngine) ?? .darkSword
        let supportedCount = ExploitFeature.allCases.filter { engine.supports($0) }.count
        items.append(SafetyHealthCheckItem(
            title: L("Текущий движок"),
            detail: L("%@ — доступно модулей: %@ из %@.", engine.rawValue, String(supportedCount), String(ExploitFeature.allCases.count)),
            status: .info
        ))

        if let last = snapshots.first {
            let formatter = DateFormatter()
            formatter.dateStyle = .medium
            formatter.timeStyle = .short
            items.append(SafetyHealthCheckItem(
                title: L("Последний снимок"),
                detail: L("%@ — %@ (%@ файлов).", last.title, formatter.string(from: last.createdAt), String(last.files.count)),
                status: .info
            ))
        }

        let total = snapshots.reduce(Int64(0)) { $0 + $1.totalBytes }
        items.append(SafetyHealthCheckItem(
            title: L("Занято снимками"),
            detail: ByteCountFormatter.string(fromByteCount: total, countStyle: .file),
            status: total > 500 * 1024 * 1024 ? .warning : .info
        ))

        healthItems = items
    }
}
