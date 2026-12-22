import SwiftUI

/// Extra MacDirtyCow tweaks ported from Cowabunga's SpringBoard tools.
struct MDCTweaksView: View {
    @ObservedObject var mgr: SwissKnifeManager
    @State private var disabled: [MDCTweak: Bool] = [:]
    @State private var busyTweak: MDCTweak?
    @State private var errorMessage: String?
    @State private var successMessage: String?

    var body: some View {
        List {
            Section {
                ForEach(MDCTweak.allCases) { tweak in
                    Toggle(isOn: Binding(
                        get: { disabled[tweak] ?? MDCTweaksManager.isDisabled(tweak) },
                        set: { newValue in apply(tweak, disabled: newValue) }
                    )) {
                        ActionRowLabel(
                            title: tweak.title,
                            subtitle: tweak.subtitle,
                            systemImage: tweak.systemImage,
                            tint: tweak.tint,
                            isBusy: busyTweak == tweak
                        )
                    }
                    .disabled(busyTweak != nil)
                }
            } header: {
                CustomSectionHeader(title: "SpringBoard", icon: "slider.horizontal.3")
            } footer: {
                Text(L("Твики применяются через MacDirtyCow. После изменения нажмите «Перезагрузить SpringBoard». Для возврата выключите переключатель — оригинальные файлы восстановятся из встроенного бэкапа."))
            }

            if let errorMessage {
                Section {
                    Text(errorMessage)
                        .font(.footnote)
                        .foregroundColor(.red)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            if let successMessage {
                Section {
                    Text(successMessage)
                        .font(.footnote)
                        .foregroundColor(.secondary)
                }
            }

            Section {
                Button {
                    mgr.respring()
                } label: {
                    ActionRowLabel(
                        title: "Перезагрузить SpringBoard",
                        subtitle: "Применить изменения интерфейса",
                        systemImage: "arrow.clockwise.circle.fill",
                        tint: .blue
                    )
                }
            } header: {
                CustomSectionHeader(title: "Действия", icon: "arrow.clockwise")
            }
        }
        .listStyle(.insetGrouped)
        .navigationTitle("MacDirtyCow")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear {
            var loaded: [MDCTweak: Bool] = [:]
            for tweak in MDCTweak.allCases {
                loaded[tweak] = MDCTweaksManager.isDisabled(tweak)
            }
            disabled = loaded
        }
    }

    private func apply(_ tweak: MDCTweak, disabled newValue: Bool) {
        guard busyTweak == nil else { return }
        busyTweak = tweak
        errorMessage = nil
        successMessage = nil
        DispatchQueue.global(qos: .userInitiated).async {
            let result = Result { try MDCTweaksManager.apply(tweak, disabled: newValue) }
            DispatchQueue.main.async {
                busyTweak = nil
                switch result {
                case .success:
                    disabled[tweak] = newValue
                    successMessage = newValue
                        ? L("Применено: %@. Не забудьте перезагрузить SpringBoard.", tweak.title)
                        : L("Восстановлено: %@.", tweak.title)
                case .failure(let error):
                    errorMessage = error.localizedDescription
                    disabled[tweak] = MDCTweaksManager.isDisabled(tweak)
                }
            }
        }
    }
}
