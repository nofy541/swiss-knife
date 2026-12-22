#if canImport(AppIntents)
import AppIntents
import Foundation

@available(iOS 16.0, *)
@MainActor
private enum PresetIntentRunner {
    static func applyPreset(named query: String?) async -> String {
        let manager = PresetManager.shared
        manager.reload()
        let profiles = manager.profiles

        let target: SwissProfile?
        if let query = query?.trimmingCharacters(in: .whitespacesAndNewlines), !query.isEmpty {
            target = profiles.first {
                $0.name.localizedCaseInsensitiveCompare(query) == .orderedSame
                    || $0.id.uuidString.caseInsensitiveCompare(query) == .orderedSame
            }
        } else {
            target = profiles.first
        }

        guard let profile = target else {
            return L("Пресет не найден в Swiss Knife.")
        }

        let report = await manager.applyProfile(profile)
        if report.failureCount == 0 {
            return L("Пресет «%@» применён.", profile.name)
        }
        return L("Пресет «%@» применён с ошибками: %@.", profile.name, String(report.failureCount))
    }

    static func triggerRespring() {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) {
            SwissKnifeManager.shared.respring()
        }
    }
}

@available(iOS 16.0, *)
struct ApplyPresetIntent: AppIntent {
    static var title: LocalizedStringResource = "Применить пресет Swiss Knife"
    static var description = IntentDescription("Применяет сохранённый пресет Swiss Knife: икон-темы, шрифт, подпись, язык и вложенные файлы.")
    static var openAppWhenRun: Bool = true

    @Parameter(title: "Имя или ID пресета")
    var presetName: String?

    func perform() async throws -> some IntentResult & ProvidesDialog {
        let text = await PresetIntentRunner.applyPreset(named: presetName)
        return .result(dialog: IntentDialog(stringLiteral: text))
    }
}

@available(iOS 16.0, *)
struct RespringIntent: AppIntent {
    static var title: LocalizedStringResource = "Respring Swiss Knife"
    static var description = IntentDescription("Перезапускает интерфейс SpringBoard.")
    static var openAppWhenRun: Bool = true

    func perform() async throws -> some IntentResult & ProvidesDialog {
        await PresetIntentRunner.triggerRespring()
        return .result(dialog: IntentDialog(stringLiteral: L("Respring запущен.")))
    }
}
#endif
