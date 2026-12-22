import SwiftUI
import UniformTypeIdentifiers

struct WalletSkinsView: View {
    @StateObject private var store = WalletSkinStore()
    @State private var importing = false
    @State private var errorText: String?

    private var pairingReady: Bool { PairingController.isPairingFileValid(at: PairingController.pairingFilePath()) }

    var body: some View {
        List {
            Section("AirCard - Experimental") {
                Label("Only iOS 27.0 / 27.0.1 and builds 24A437 / 24A446", systemImage: AirCardCompatibility.isSupported ? "checkmark.shield" : "exclamationmark.triangle")
                Text("Wallet skins use private Wallet paths and have no public Apple API. This screen prepares and validates a package but does not claim installation.")
                    .font(.footnote).foregroundStyle(.secondary)
            }
            Section("Preflight") {
                preflight("Version and build", AirCardCompatibility.isSupported, AirCardCompatibility.systemVersion + " - " + (AirCardCompatibility.build ?? "build unavailable"))
                preflight("Pairing", pairingReady, pairingReady ? "Pairing file validated" : "Airlift pairing required")
                preflight("Airlift", selectedAirlift, selectedAirlift ? "Engine selected" : "Select Airlift on the main screen")
            }
            Section {
                Button("Import PNG/PDF") { importing = true }
                    .disabled(!AirCardCompatibility.isSupported)
                ForEach(store.assets) { asset in
                    HStack {
                        Image(uiImage: asset.image).resizable().scaledToFit().frame(width: 48, height: 48).cornerRadius(8)
                        VStack(alignment: .leading) {
                            Text(asset.url.lastPathComponent)
                            Text(ByteCountFormatter.string(fromByteCount: Int64(asset.byteCount), countStyle: .file)).font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                        Button(role: .destructive) { store.remove(asset) } label: { Image(systemName: "trash") }
                    }
                }
                Button("Apply to Wallet") { errorText = "Application is disabled because upstream AirCard private paths are unverified." }
                    .disabled(true)
            } header: { Text("Staging") } footer: { Text("Removal affects only local staging. System Wallet pairs are not enumerated or removed.") }
        }
        .navigationTitle("Wallet skins")
        .fileImporter(isPresented: $importing, allowedContentTypes: [.png, .pdf], allowsMultipleSelection: true) { result in
            switch result {
            case .success(let urls):
                for url in urls {
                    do { try store.stage(url: url) } catch { errorText = error.localizedDescription }
                }
            case .failure(let error): errorText = error.localizedDescription
            }
        }
        .alert("AirCard", isPresented: Binding(get: { errorText != nil }, set: { if !$0 { errorText = nil } })) {
            Button("OK") { errorText = nil }
        } message: { Text(errorText ?? "") }
    }

    private var selectedAirlift: Bool { UserDefaults.standard.string(forKey: "selectedExploitEngine") == "Airlift" }

    private func preflight(_ title: String, _ ok: Bool, _ detail: String) -> some View {
        Label {
            VStack(alignment: .leading) { Text(title); Text(detail).font(.caption).foregroundStyle(.secondary) }
        } icon: {
            Image(systemName: ok ? "checkmark.circle.fill" : "xmark.circle.fill").foregroundStyle(ok ? .green : .orange)
        }
    }
}
