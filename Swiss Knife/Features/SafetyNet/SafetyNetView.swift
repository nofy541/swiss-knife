import SwiftUI
import UIKit

struct SafetyNetView: View {
    @ObservedObject var mgr: SwissKnifeManager
    @ObservedObject private var safety = SafetyNetManager.shared

    @State private var showRollbackAllConfirmation = false
    @State private var showClearHistoryConfirmation = false

    var body: some View {
        List {
            overviewSection
            actionsSection

            if safety.isBusy || !safety.statusMessage.isEmpty {
                statusSection
            }

            if let report = safety.lastReport {
                reportSection(report)
            }

            if !safety.healthItems.isEmpty {
                healthSection
            }

            snapshotsSection
        }
        .listStyle(.insetGrouped)
        .scrollBackgroundHiddenCompat()
        .navigationTitle(L("Safety Net — откат изменений"))
        .navigationBarTitleDisplayMode(.inline)
        .onAppear {
            safety.reload()
        }
        .onReceive(NotificationCenter.default.publisher(for: .safetyNetDidChange)) { _ in
            safety.reload()
        }
        .destructiveConfirmationCompat(
            title: L("Точно откатить все изменения?"),
            message: "Будут восстановлены оригиналы всех системных файлов из самых ранних снимков Safety Net, а созданные модификациями файлы будут удалены. После отката рекомендуется выполнить Respring.",
            isPresented: $showRollbackAllConfirmation,
            destructiveTitle: L("Откатить всё"),
            cancelTitle: L("Отмена"),
            onConfirm: {
                safety.restoreAll {
                    guard safety.lastReport?.isSuccess == true else { return }
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) {
                        mgr.respring()
                    }
                }
            }
        )
        .destructiveConfirmationCompat(
            title: L("Очистить историю Safety Net?"),
            message: "Все снимки и резервные копии Safety Net будут удалены. Это не откатывает уже применённые изменения.",
            isPresented: $showClearHistoryConfirmation,
            destructiveTitle: L("Очистить"),
            cancelTitle: L("Отмена"),
            onConfirm: {
                safety.clearHistory()
            }
        )
    }

    private var overviewSection: some View {
        Section(header: CustomSectionHeader(title: "Сводка", icon: "shield.lefthalf.filled")) {
            ActionRowLabel(
                title: L("Снимков: %@", String(safety.snapshots.count)),
                subtitle: L("Каждый снимок хранит оригиналы файлов до изменения и создаётся автоматически."),
                systemImage: "clock.arrow.circlepath",
                tint: .green
            )
            ActionRowLabel(
                title: L("Занято: %@", ByteCountFormatter.string(fromByteCount: safety.totalBytes, countStyle: .file)),
                subtitle: L("Локальное хранилище резервных копий Safety Net."),
                systemImage: "internaldrive.fill",
                tint: .blue
            )
            ActionRowLabel(
                title: L("Текущий движок: %@", ExploitEngine.selected.rawValue),
                subtitle: L("Файлы откатываются через доступ текущего движка эксплойта."),
                systemImage: "cpu",
                tint: .purple
            )
        }
    }

    private var actionsSection: some View {
        Section(header: CustomSectionHeader(title: "Действия", icon: "wrench.and.screwdriver.fill")) {
            Button {
                safety.runHealthCheck(selectedEngine: ExploitEngine.selected.rawValue)
            } label: {
                ActionRowLabel(
                    title: "Проверить состояние Safety Net",
                    subtitle: "Проверка хранилища, целостности копий и свободного места",
                    systemImage: "stethoscope",
                    tint: .teal
                )
            }
            .disabled(safety.isBusy)

            Button {
                if let url = safety.exportLog() {
                    presentShareSheet(with: url)
                }
            } label: {
                ActionRowLabel(
                    title: "Экспортировать журнал",
                    subtitle: "JSON со списком снимков и путями изменённых файлов",
                    systemImage: "square.and.arrow.up.fill",
                    tint: .indigo
                )
            }
            .disabled(safety.isBusy)

            Button(role: .destructive) {
                showRollbackAllConfirmation = true
            } label: {
                ActionRowLabel(
                    title: "Откатить все изменения",
                    subtitle: "Вернуть оригиналы из самых ранних снимков",
                    systemImage: "arrow.uturn.backward.circle.fill",
                    tint: .red,
                    titleColor: .red
                )
            }
            .disabled(safety.isBusy || safety.snapshots.isEmpty)

            Button(role: .destructive) {
                showClearHistoryConfirmation = true
            } label: {
                ActionRowLabel(
                    title: "Очистить историю снимков",
                    subtitle: "Удалить все резервные копии Safety Net",
                    systemImage: "trash.fill",
                    tint: .orange,
                    titleColor: .red
                )
            }
            .disabled(safety.isBusy || safety.snapshots.isEmpty)
        }
    }

    private var statusSection: some View {
        Section {
            HStack(spacing: 12) {
                if safety.isBusy {
                    ProgressView()
                } else {
                    Image(systemName: "info.circle.fill")
                        .foregroundColor(.blue)
                }
                Text(safety.statusMessage)
                    .font(.footnote)
                    .foregroundColor(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.vertical, 4)
        }
    }

    private func reportSection(_ report: SafetyNetRestoreReport) -> some View {
        Section(header: CustomSectionHeader(title: "Результат отката", icon: report.isSuccess ? "checkmark.seal.fill" : "exclamationmark.triangle.fill")) {
            VStack(alignment: .leading, spacing: 4) {
                Text(report.summary)
                    .font(.subheadline.weight(.medium))
                    .foregroundColor(report.isSuccess ? .green : .orange)
                if !report.errors.isEmpty {
                    ForEach(report.errors.prefix(12), id: \.self) { error in
                        Text(error)
                            .font(.caption.monospaced())
                            .foregroundColor(.red)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    if report.errors.count > 12 {
                        Text(L("…и ещё ошибок: %@", String(report.errors.count - 12)))
                            .font(.caption)
                            .foregroundColor(.secondary)
                    }
                }
            }
            .padding(.vertical, 4)
        }
    }

    private var healthSection: some View {
        Section(header: CustomSectionHeader(title: "Проверка состояния", icon: "heart.text.square.fill")) {
            ForEach(safety.healthItems) { item in
                HStack(alignment: .top, spacing: 12) {
                    Image(systemName: healthIcon(for: item.status))
                        .foregroundColor(healthColor(for: item.status))
                        .font(.body)
                        .frame(width: 22)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(item.title)
                            .font(.subheadline.weight(.medium))
                        Text(item.detail)
                            .font(.caption)
                            .foregroundColor(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .padding(.vertical, 2)
            }
        }
    }

    private var snapshotsSection: some View {
        Section(
            header: CustomSectionHeader(title: "История снимков", icon: "clock.arrow.circlepath"),
            footer: Text(L("Снимки создаются автоматически перед записью в системные файлы. Нажмите на снимок, чтобы откатить его или удалить."))
                .font(.footnote)
                .foregroundColor(.secondary)
        ) {
            if safety.snapshots.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    Text(L("Снимков пока нет"))
                        .font(.subheadline.weight(.medium))
                    Text(L("Примените любую модификацию — Safety Net сохранит оригиналы изменённых файлов, и они появятся здесь."))
                        .font(.caption)
                        .foregroundColor(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(.vertical, 6)
            } else {
                ForEach(safety.snapshots) { snapshot in
                    NavigationLink(destination: SafetySnapshotDetailView(snapshotID: snapshot.id, mgr: mgr)) {
                        snapshotRow(snapshot)
                    }
                }
            }
        }
    }

    private func snapshotRow(_ snapshot: SafetySnapshot) -> some View {
        HStack(spacing: 12) {
            IconTile(tint: featureColor(snapshot.feature)) {
                Image(systemName: snapshot.feature.systemImage)
                    .font(.system(size: Metrics.tileSize * 0.48, weight: .semibold))
                    .foregroundColor(.white)
            }
            VStack(alignment: .leading, spacing: 3) {
                Text(L(snapshot.title))
                    .font(.body.weight(.medium))
                    .lineLimit(2)
                Text("\(snapshot.feature.title) • \(snapshot.engine)")
                    .font(.caption)
                    .foregroundColor(.secondary)
                    .lineLimit(1)
                Text("\(formatDate(snapshot.createdAt)) • \(L("файлов: %@", String(snapshot.files.count))) • \(snapshot.formattedSize)")
                    .font(.caption2)
                    .foregroundColor(.secondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 0)
        }
        .padding(.vertical, 2)
    }

    private func formatDate(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.dateStyle = .short
        formatter.timeStyle = .short
        return formatter.string(from: date)
    }

    private func featureColor(_ feature: SafetyFeature) -> Color {
        switch feature {
        case .passcode: return .blue
        case .fonts: return .orange
        case .footnote: return .green
        case .icons: return .purple
        case .wallpaper: return .pink
        case .system: return .gray
        }
    }

    private func healthColor(for status: SafetyHealthStatus) -> Color {
        switch status {
        case .ok: return .green
        case .warning: return .orange
        case .error: return .red
        case .info: return .blue
        }
    }

    private func healthIcon(for status: SafetyHealthStatus) -> String {
        switch status {
        case .ok: return "checkmark.circle.fill"
        case .warning: return "exclamationmark.triangle.fill"
        case .error: return "xmark.octagon.fill"
        case .info: return "info.circle.fill"
        }
    }
}

struct SafetySnapshotDetailView: View {
    let snapshotID: UUID
    @ObservedObject var mgr: SwissKnifeManager
    @ObservedObject private var safety = SafetyNetManager.shared

    @Environment(\.dismiss) private var dismiss
    @State private var showRestoreConfirmation = false
    @State private var showDeleteConfirmation = false

    private var snapshot: SafetySnapshot? {
        safety.snapshot(withID: snapshotID)
    }

    private func formatDate(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.dateStyle = .short
        formatter.timeStyle = .short
        return formatter.string(from: date)
    }

    var body: some View {
        List {
            if let snapshot {
                Section(header: CustomSectionHeader(title: "Снимок", icon: snapshot.feature.systemImage)) {
                    ActionRowLabel(
                        title: snapshot.title,
                        subtitle: "\(snapshot.feature.title) • \(snapshot.engine)",
                        systemImage: snapshot.feature.systemImage,
                        tint: .green
                    )
                    ActionRowLabel(
                        title: L("Создан: %@", formatDate(snapshot.createdAt)),
                        subtitle: snapshot.formattedSize,
                        systemImage: "calendar",
                        tint: .blue
                    )
                    ActionRowLabel(
                        title: L("Файлов в снимке: %@", String(snapshot.files.count)),
                        subtitle: L("Оригиналы хранятся локально и не отправляются в сеть."),
                        systemImage: "doc.on.doc.fill",
                        tint: .purple
                    )
                }

                Section(header: CustomSectionHeader(title: "Файлы", icon: "folder.fill")) {
                    ForEach(snapshot.files, id: \.targetPath) { record in
                        VStack(alignment: .leading, spacing: 3) {
                            Text(record.targetPath)
                                .font(.caption.monospaced())
                                .lineLimit(3)
                                .textSelection(.enabled)
                            HStack(spacing: 6) {
                                Text(record.existedBefore ? L("Был до изменения") : L("Файл создан изменением"))
                                    .font(.caption2)
                                    .foregroundColor(.secondary)
                                Text("•")
                                    .font(.caption2)
                                    .foregroundColor(.secondary)
                                Text(ByteCountFormatter.string(fromByteCount: record.size, countStyle: .file))
                                    .font(.caption2)
                                    .foregroundColor(.secondary)
                            }
                        }
                        .padding(.vertical, 2)
                    }
                }

                Section(header: CustomSectionHeader(title: "Действия", icon: "wrench.and.screwdriver.fill")) {
                    Button(role: .destructive) {
                        showRestoreConfirmation = true
                    } label: {
                        ActionRowLabel(
                            title: "Откатить этот снимок",
                            subtitle: "Вернуть файлы к состоянию до этой операции",
                            systemImage: "arrow.uturn.backward.circle.fill",
                            tint: .orange,
                            titleColor: .orange
                        )
                    }
                    .disabled(safety.isBusy)

                    Button(role: .destructive) {
                        showDeleteConfirmation = true
                    } label: {
                        ActionRowLabel(
                            title: "Удалить снимок",
                            subtitle: "Удалить резервные копии без восстановления",
                            systemImage: "trash.fill",
                            tint: .red,
                            titleColor: .red
                        )
                    }
                    .disabled(safety.isBusy)
                }

                if safety.isBusy || !safety.statusMessage.isEmpty {
                    Section {
                        HStack(spacing: 12) {
                            if safety.isBusy {
                                ProgressView()
                            } else {
                                Image(systemName: "info.circle.fill")
                                    .foregroundColor(.blue)
                            }
                            Text(safety.statusMessage)
                                .font(.footnote)
                                .foregroundColor(.secondary)
                        }
                    }
                }

                if let report = safety.lastReport {
                    Section(header: CustomSectionHeader(title: "Результат", icon: report.isSuccess ? "checkmark.seal.fill" : "exclamationmark.triangle.fill")) {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(report.summary)
                                .font(.subheadline.weight(.medium))
                                .foregroundColor(report.isSuccess ? .green : .orange)
                            ForEach(report.errors.prefix(12), id: \.self) { error in
                                Text(error)
                                    .font(.caption.monospaced())
                                    .foregroundColor(.red)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                        }
                        .padding(.vertical, 4)
                    }
                }
            } else {
                Section {
                    ActionRowLabel(
                        title: "Снимок не найден",
                        subtitle: "Возможно, он уже удалён или история очищена.",
                        systemImage: "questionmark.folder.fill",
                        tint: .orange
                    )
                }
            }
        }
        .listStyle(.insetGrouped)
        .scrollBackgroundHiddenCompat()
        .navigationTitle(L("Детали снимка"))
        .navigationBarTitleDisplayMode(.inline)
        .onAppear {
            safety.reload()
        }
        .onReceive(NotificationCenter.default.publisher(for: .safetyNetDidChange)) { _ in
            safety.reload()
        }
        .destructiveConfirmationCompat(
            title: L("Точно откатить этот снимок?"),
            message: "Файлы из снимка будут возвращены к состоянию до операции. После отката рекомендуется выполнить Respring.",
            isPresented: $showRestoreConfirmation,
            destructiveTitle: L("Откатить"),
            cancelTitle: L("Отмена"),
            onConfirm: {
                guard let snapshot else { return }
                safety.restoreSnapshot(snapshot) {
                    guard safety.lastReport?.isSuccess == true else { return }
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) {
                        mgr.respring()
                    }
                }
            }
        )
        .destructiveConfirmationCompat(
            title: L("Точно удалить снимок?"),
            message: "Резервные копии этого снимка будут удалены без восстановления файлов.",
            isPresented: $showDeleteConfirmation,
            destructiveTitle: L("Удалить"),
            cancelTitle: L("Отмена"),
            onConfirm: {
                if let snapshot {
                    safety.deleteSnapshot(snapshot)
                }
                dismiss()
            }
        )
    }
}
