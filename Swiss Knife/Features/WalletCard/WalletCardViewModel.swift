import Combine
import Foundation
import SwiftUI

private final class WalletCardLineCollector: @unchecked Sendable {
    private let lock = NSLock()
    private var lines: [String] = []

    func add(_ line: String) {
        lock.lock()
        lines.append(line)
        lock.unlock()
        NSLog("[WalletCard] %@", line)
    }

    var snapshot: [String] {
        lock.lock()
        defer { lock.unlock() }
        return lines
    }
}

@MainActor
final class WalletCardViewModel: ObservableObject {
    @Published var cards: [WalletCard] = []
    @Published var backups: [WalletCardBackupEntry] = []
    @Published var errorText: String?
    @Published var alertMessage: String?
    @Published var showInstruction = false
    @Published var log: [String] = []
    @Published var busy = false
    @Published var busyTitle = ""

    private let store = WalletCardStore.shared

    func scan(showSpinner: Bool = true) async {
        guard !busy else { return }
        if showSpinner {
            busy = true
            busyTitle = L("Сканирование «Кошелька»…")
        }
        defer {
            if showSpinner { busy = false }
        }

        let store = self.store
        let result: Result<([WalletCard], [WalletCardBackupEntry]), Error> = await Task.detached(priority: .userInitiated) {
            do {
                let cards = try store.scan()
                let backups = store.backups()
                return .success((cards, backups))
            } catch {
                return .failure(error)
            }
        }.value

        switch result {
        case .success(let payload):
            cards = payload.0
            backups = payload.1
            errorText = nil
        case .failure(let error):
            errorText = error.localizedDescription
            backups = await Task.detached(priority: .userInitiated) {
                store.backups()
            }.value
        }
    }

    func apply(pngData: Data, to card: WalletCard) async {
        guard !busy else { return }
        busy = true
        busyTitle = L("Запись: %@…", card.displayName)
        log = []

        let collector = WalletCardLineCollector()
        let store = self.store
        let result: Result<WalletCardStore.ApplyResult, Error> = await Task.detached(priority: .userInitiated) {
            do {
                return .success(try store.apply(pngData: pngData, to: card, log: { collector.add($0) }))
            } catch {
                collector.add(L("Ошибка: %@", error.localizedDescription))
                return .failure(error)
            }
        }.value

        busy = false
        log = collector.snapshot

        switch result {
        case .success:
            showInstruction = true
        case .failure(let error):
            alertMessage = L("Ошибка: %@", error.localizedDescription)
        }
        await scan(showSpinner: false)
    }

    func restore(_ entry: WalletCardBackupEntry) async {
        guard !busy else { return }
        busy = true
        busyTitle = L("Восстановление: %@…", entry.cardName)
        log = []

        let collector = WalletCardLineCollector()
        let store = self.store
        let result: Result<Int, Error> = await Task.detached(priority: .userInitiated) {
            do {
                return .success(try store.restore(backupID: entry.id, log: { collector.add($0) }))
            } catch {
                collector.add(L("Ошибка: %@", error.localizedDescription))
                return .failure(error)
            }
        }.value

        busy = false
        log = collector.snapshot

        switch result {
        case .success:
            showInstruction = true
        case .failure(let error):
            alertMessage = L("Ошибка восстановления: %@", error.localizedDescription)
        }
        await scan(showSpinner: false)
    }
}
