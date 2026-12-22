//
//  ResolutionModels.swift
//  Swiss Knife
//
//  Display catalogue and flat preset picker for the screen resolution editor.
//  Displays are sorted strictly by pixel count / aspect ratio from lowest to highest.
//

import SwiftUI
import UIKit

nonisolated struct Display: Codable, Identifiable, Hashable {
    struct Model: Codable, Hashable { let name: String; let ids: [String] }
    let width: Int
    let height: Int
    var models: [Model] = []
    var id: String { "\(width) × \(height)" }
    var ratio: Double { Double(height) / Double(width) }
    var names: String { models.map(\.name).joined(separator: ", ") }
    var totalPixels: Int { width * height }

    static let catalog: [Display] = {
        guard let url = Bundle.main.url(forResource: "Displays", withExtension: "json"),
              let data = try? Data(contentsOf: url),
              let rows = try? JSONDecoder().decode([Display].self, from: data) else { return [] }
        // Sort flatly by total pixels from lowest to highest without any categories/sections
        return rows.sorted { $0.totalPixels < $1.totalPixels }
    }()
}

struct DisplayPicker: View {
    @Environment(\.dismiss) private var dismiss
    @State private var search = ""
    let native: Display
    let selectedID: String?
    let choose: (Display?) -> Void

    var body: some View {
        NavigationView {
            List {
                let filtered = Display.catalog.filter { matches($0) }
                
                ForEach(filtered) { row in
                    let selected = row.id == selectedID
                    Button {
                        choose(row)
                        UISelectionFeedbackGenerator().selectionChanged()
                        dismiss()
                    } label: {
                        HStack {
                            VStack(alignment: .leading, spacing: 4) {
                                Text(row.id).monospacedDigit().font(.headline)
                                if !row.names.isEmpty {
                                    Text(row.names)
                                        .font(.subheadline)
                                        .foregroundColor(.secondary)
                                }
                            }
                            Spacer()
                            if selected {
                                Image(systemName: "checkmark").foregroundColor(.accentColor)
                            }
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(selected ? .isSelected : [])
                }

                if filtered.isEmpty {
                    Text(L("Ничего не найдено"))
                        .foregroundColor(.secondary)
                        .frame(maxWidth: .infinity, alignment: .center)
                }
            }
            .searchable(text: $search, prompt: L("Поиск по модели или разрешению"))
            .navigationTitle(L("Пресеты"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button(L("Готово")) { dismiss() }
                }
            }
        }
        .navigationViewStyle(.stack)
    }

    private func matches(_ row: Display) -> Bool {
        func normalize(_ s: String) -> String { s.lowercased().replacingOccurrences(of: "×", with: "x").replacingOccurrences(of: " ", with: "") }
        return search.isEmpty || normalize(row.names + " " + row.id).contains(normalize(search))
    }
}
