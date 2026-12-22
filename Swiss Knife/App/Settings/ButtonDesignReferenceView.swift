import SwiftUI

/// Visual reference for action rows so new buttons keep the same icon tile,
/// spacing, typography and colour language as the rest of Swiss Knife.
struct ButtonDesignReferenceView: View {
    private struct Example {
        let title: String
        let subtitle: String?
        let icon: String
        let tint: Color
    }

    private let passcodeExamples: [Example] = [
        Example(title: "Добавить изображение", subtitle: nil, icon: "photo.badge.plus", tint: .teal),
        Example(title: "Заполнить 10 кружков", subtitle: nil, icon: "photo.stack.fill", tint: .blue),
        Example(title: "Перейти в режим кружочков", subtitle: nil, icon: "circle.grid.3x3.fill", tint: .cyan),
        Example(title: "Перейти в режим изображения", subtitle: nil, icon: "rectangle.portrait.fill", tint: .cyan),
        Example(title: "Импорт темы .passthm", subtitle: nil, icon: "square.and.arrow.down.fill", tint: .indigo),
        Example(title: "Загрузить текущие из TelephonyUI", subtitle: nil, icon: "iphone.and.arrow.forward", tint: .green)
    ]

    private let wallpaperExamples: [Example] = [
        Example(title: "Создать обои", subtitle: nil, icon: "photo.badge.plus", tint: .purple),
        Example(title: "Импорт .tendies", subtitle: nil, icon: "square.and.arrow.down.fill", tint: .indigo)
    ]

    private let generalExamples: [Example] = [
        Example(
            title: "Карты кошелька",
            subtitle: "Замена изображения карт и пропусков в приложении «Кошелёк»",
            icon: "creditcard.fill",
            tint: .indigo
        ),
        Example(
            title: "Быстрый перезапуск (Respring)",
            subtitle: nil,
            icon: "arrow.clockwise.circle.fill",
            tint: .blue
        )
    ]

    var body: some View {
        List {
            section(title: "Код-пароль", icon: "circle.grid.3x3.fill", examples: passcodeExamples)
            section(title: "Обои", icon: "photo.on.rectangle.angled", examples: wallpaperExamples)
            section(title: "Основные действия", icon: "square.grid.2x2", examples: generalExamples)

            Section {
                ruleRow("Все кнопки — только через ActionRowLabel.", icon: "checkmark.seal.fill", tint: .green)
                ruleRow("Иконка: SF Symbol, белая, внутри IconTile 30×30 pt (скругление 28%).", icon: "app.dashed", tint: .blue)
                ruleRow("Заголовок: body; подзаголовок: footnote, secondary, перенос по строкам.", icon: "textformat", tint: .orange)
                ruleRow("Цвета: teal, blue, cyan, indigo, green, orange, purple, pink. Один смысл — один цвет.", icon: "paintpalette.fill", tint: .purple)
                ruleRow("Не добавлять собственные рамки, градиенты и эмодзи вместо SF Symbols.", icon: "nosign", tint: .red)
            } header: {
                CustomSectionHeader(title: "Правила дизайна", icon: "ruler")
            } footer: {
                Text("Примеры повторяют реальные кнопки экранов код-пароля, обоев и главного меню. Новые функции должны использовать этот же компонент.")
            }
        }
        .listStyle(.insetGrouped)
        .navigationTitle("Пример кнопок")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func section(title: String, icon: String, examples: [Example]) -> some View {
        Section {
            ForEach(Array(examples.enumerated()), id: \.offset) { _, example in
                Button(action: {}) {
                    ActionRowLabel(
                        title: example.title,
                        subtitle: example.subtitle,
                        systemImage: example.icon,
                        tint: example.tint
                    )
                }
                .buttonStyle(.plain)
            }
        } header: {
            CustomSectionHeader(title: title, icon: icon)
        }
    }

    private func ruleRow(_ text: String, icon: String, tint: Color) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: icon)
                .font(.footnote.weight(.semibold))
                .foregroundColor(tint)
                .frame(width: 22, height: 22)
                .background(tint.opacity(0.14), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
            Text(L(text))
                .font(.footnote)
                .foregroundColor(.primary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.vertical, 2)
    }
}
