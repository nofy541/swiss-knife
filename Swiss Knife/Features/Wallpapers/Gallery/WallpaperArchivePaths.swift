import Foundation
#if canImport(FoundationXML)
import FoundationXML
#endif

nonisolated enum WallpaperArchivePaths {
    static func safeRelativePath(_ raw: String) -> String? {
        let path = raw.replacingOccurrences(of: "\\", with: "/")
        let components = path.split(separator: "/", omittingEmptySubsequences: true).map(String.init)
        guard !path.hasPrefix("/"), !path.contains(":"), !path.contains("\0"), !components.isEmpty,
              !components.contains(where: { $0 == ".." || $0 == "." }),
              components.first != "__MACOSX",
              !components.contains(where: { $0.hasPrefix("._") || $0 == ".DS_Store" }) else { return nil }
        return components.joined(separator: "/")
    }

    static func imagePaths(in data: Data) -> [String] {
        let parser = ImageReferences()
        let xml = XMLParser(data: data)
        xml.shouldResolveExternalEntities = false
        xml.delegate = parser
        guard xml.parse() else { return [] }
        return parser.paths
    }

    private final class ImageReferences: NSObject, XMLParserDelegate {
        var paths: [String] = []
        private var seen: Set<String> = []

        func parser(_ parser: XMLParser, didStartElement elementName: String, namespaceURI: String?,
                    qualifiedName qName: String?, attributes: [String: String] = [:]) {
            let isImage = elementName == "CGImage" || (elementName == "contents" && attributes["type"] == "CGImage")
            guard isImage, let path = attributes["src"], seen.insert(path).inserted else { return }
            paths.append(path)
        }
    }
}
