import AppKit
import CryptoKit

/// Full contents of a pasteboard: one dictionary (type to data) per pasteboard item.
public struct ClipPayload: Codable, Equatable {
    public var items: [[String: Data]]

    public init(items: [[String: Data]]) { self.items = items }

    public var isEmpty: Bool { items.allSatisfy(\.isEmpty) }
    public var byteCount: Int { items.reduce(0) { $0 + $1.values.reduce(0) { $0 + $1.count } } }

    public func firstData(_ type: NSPasteboard.PasteboardType) -> Data? {
        items.lazy.compactMap { $0[type.rawValue] }.first
    }

    public var string: String? {
        let parts = items.compactMap { $0[NSPasteboard.PasteboardType.string.rawValue] }
            .map { String(decoding: $0, as: UTF8.self) }
        return parts.isEmpty ? nil : parts.joined(separator: "\n")
    }

    public var fileURLs: [URL] {
        items.compactMap { $0[NSPasteboard.PasteboardType.fileURL.rawValue] }
            .compactMap { URL(dataRepresentation: $0, relativeTo: nil) }
    }

    public var imageData: Data? { firstData(.png) ?? firstData(.tiff) ?? firstData(.init("public.jpeg")) }
}

public enum ClipKind: String, Codable { case text, richText, link, image, file, other }

/// Lightweight description of a clip. The payload itself is stored separately.
public struct Clip: Codable, Identifiable, Equatable {
    public var id: UUID
    public var kind: ClipKind
    public var preview: String
    public var searchText: String
    public var createdAt: Date
    public var sourceName: String?
    public var byteCount: Int
    public var hash: String
    public var pinned: Bool
}

public enum ClipClassifier {
    static let previewLimit = 600
    /// Search covers this many characters of each clip, which keeps the index small.
    static let searchLimit = 10_000

    public static func describe(_ payload: ClipPayload, sourceName: String?, date: Date = Date()) -> Clip? {
        guard !payload.isEmpty else { return nil }
        let kind: ClipKind
        let text: String
        let identity: Data

        let files = payload.fileURLs
        let string = payload.string
        let trimmed = string?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""

        // Files come first: Finder also adds file names and icons to the pasteboard.
        if !files.isEmpty {
            kind = .file
            text = files.map(\.lastPathComponent).joined(separator: "\n")
            identity = Data(files.map(\.absoluteString).joined(separator: "\n").utf8)
        } else if !trimmed.isEmpty, let string {
            if isLink(trimmed) {
                kind = .link
            } else if payload.firstData(.rtf) != nil || payload.firstData(.html) != nil {
                kind = .richText
            } else {
                kind = .text
            }
            text = string
            identity = Data(string.utf8)
        } else if let image = payload.imageData {
            kind = .image
            if let rep = NSBitmapImageRep(data: image) {
                text = "Image \(rep.pixelsWide) × \(rep.pixelsHigh)"
            } else {
                text = "Image"
            }
            identity = image
        } else if string != nil, payload.items.allSatisfy({ $0.count == 1 }) {
            return nil // whitespace only
        } else {
            kind = .other
            text = payload.items.first?.keys.sorted().first ?? "Unknown content"
            identity = payload.items.flatMap { $0.sorted { $0.key < $1.key } }.reduce(into: Data()) { $0.append($1.value) }
        }

        let family = (kind == .richText || kind == .link) ? ClipKind.text.rawValue : kind.rawValue
        let digest = SHA256.hash(data: Data(family.utf8) + identity)
        return Clip(
            id: UUID(), kind: kind,
            preview: String(text.trimmingCharacters(in: .whitespacesAndNewlines).prefix(previewLimit)),
            searchText: SearchText.normalize(String(text.prefix(searchLimit))),
            createdAt: date, sourceName: sourceName, byteCount: payload.byteCount,
            hash: digest.map { String(format: "%02x", $0) }.joined(), pinned: false)
    }

    static func isLink(_ text: String) -> Bool {
        guard !text.contains(where: \.isWhitespace), let url = URL(string: text),
              let scheme = url.scheme?.lowercased(), url.host?.isEmpty == false else { return false }
        return scheme == "http" || scheme == "https"
    }
}

public enum SearchText {
    /// Folds case, diacritics, and the Arabic/Persian letter and digit variants.
    public static func normalize(_ text: String) -> String {
        var out = String.UnicodeScalarView()
        for scalar in text.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil).unicodeScalars {
            switch scalar.value {
            case 0x064A, 0x0649: out.append("\u{06CC}") // Arabic yeh to Persian yeh
            case 0x0643: out.append("\u{06A9}")         // Arabic kaf to Persian kaf
            case 0x200C, 0x200D, 0x200E, 0x200F: continue // joiners and direction marks
            case 0x06F0...0x06F9: out.append(Unicode.Scalar(scalar.value - 0x06F0 + 0x30)!)
            case 0x0660...0x0669: out.append(Unicode.Scalar(scalar.value - 0x0660 + 0x30)!)
            default: out.append(scalar)
            }
        }
        return String(out)
    }

    /// Every word of the query must appear.
    public static func matches(_ clip: Clip, query: String) -> Bool {
        let words = normalize(query).split(whereSeparator: \.isWhitespace)
        guard !words.isEmpty else { return true }
        let haystack = clip.searchText + "\n" + normalize(clip.sourceName ?? "")
        return words.allSatisfy { haystack.contains($0) }
    }

    /// True when the first letter with a direction is right-to-left.
    public static func isRightToLeft(_ text: String) -> Bool {
        for scalar in text.unicodeScalars.prefix(200) where scalar.properties.isAlphabetic {
            return (0x0590...0x08FF).contains(scalar.value) || (0xFB1D...0xFEFC).contains(scalar.value)
        }
        return false
    }
}
