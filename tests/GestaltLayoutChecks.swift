import Foundation

func L(_ key: String, _ arguments: CVarArg...) -> String {
    String(format: key, arguments: arguments)
}

enum GestaltEditorError: Error { case invalidValue(String) }

@main
struct GestaltLayoutChecks {
    static func main() throws {
        precondition(!IslandLayout.compact.available(major: 17, minor: 3))
        precondition(IslandLayout.compact.available(major: 17, minor: 4))
        precondition(!IslandLayout.pro.available(major: 17, minor: 7))
        precondition(IslandLayout.proMax.available(major: 18, minor: 0))
        precondition(!IslandLayout.canEdit(nil))
        precondition(!IslandLayout.canEdit([IslandLayout.field: true]))
        precondition(!IslandLayout.canEdit([IslandLayout.field: "unknown"]))
        for original: [String: Any] in [[:], [IslandLayout.field: 2532, "scale": 3]] {
            precondition(IslandLayout.canEdit(original))
            for layout in IslandLayout.allCases where layout != .loaded {
                var edited = original
                edited["unrelated"] = "preserve"
                layout.apply(to: &edited, original: original)
                let bytes = try PropertyListSerialization.data(fromPropertyList: edited, format: .binary, options: 0)
                let decoded = try PropertyListSerialization.propertyList(from: bytes, format: nil) as! [String: Any]
                precondition(decoded[IslandLayout.field] as? Int == layout.rawValue)
                IslandLayout.loaded.apply(to: &edited, original: original)
                precondition(edited.removeValue(forKey: "unrelated") as? String == "preserve")
                precondition(GestaltValue.equal(edited, original))
            }
        }
        let flags = GestaltCapability.all.filter { $0.category == .charging }
        precondition(Set(flags.map(\.id)) == ["chargeLimit", "dynamicEndOfCharge"])
        precondition(flags.flatMap(\.keys).allSatisfy { !GestaltKeys.isProtectedKey($0) })
    }
}
