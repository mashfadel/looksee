import CoreGraphics
import Foundation

/// A line of text found inside an image, with its position (0...1, origin top left).
public struct TextLine: Codable, Hashable, Sendable {
    public var text: String
    public var box: CGRect

    public init(text: String, box: CGRect) {
        self.text = text
        self.box = box
    }
}

/// Everything Looksee knows about one image on disk.
public struct ImageRecord: Identifiable, Hashable, Sendable {
    public enum Stage: Int, Sendable, Comparable {
        /// Found on disk, not opened yet.
        case found = 0
        /// Has a thumbnail and tags. Can be shown.
        case seen = 1
        /// Its text has been read.
        case read = 2
        /// Described by the on-device model. Searchable by meaning.
        case described = 3
        /// Could not be opened as an image.
        case unreadable = 9

        public static func < (a: Stage, b: Stage) -> Bool { a.rawValue < b.rawValue }
    }

    public var id: Int64
    public var path: String
    public var modified: Date
    public var created: Date
    public var byteCount: Int
    public var width: Int
    public var height: Int
    public var isScreenshot: Bool
    public var stage: Stage
    public var lines: [TextLine]
    public var tags: [String]
    public var summary: String
    public var keywords: [String]
    /// What the picture looks like to ``Looker``. Empty until it has been looked at.
    public var look: Data

    public init(
        id: Int64 = 0, path: String, modified: Date, created: Date, byteCount: Int = 0,
        width: Int = 0, height: Int = 0, isScreenshot: Bool = false, stage: Stage = .found,
        lines: [TextLine] = [], tags: [String] = [], summary: String = "", keywords: [String] = [], look: Data = Data()
    ) {
        self.id = id
        self.path = path
        self.modified = modified
        self.created = created
        self.byteCount = byteCount
        self.width = width
        self.height = height
        self.isScreenshot = isScreenshot
        self.stage = stage
        self.lines = lines
        self.tags = tags
        self.summary = summary
        self.keywords = keywords
        self.look = look
    }

    public var url: URL { URL(filePath: path) }
    public var fileName: String { url.lastPathComponent }
    public var text: String { lines.map(\.text).joined(separator: "\n") }

    public var aspectRatio: CGFloat {
        guard width > 0, height > 0 else { return 1.6 }
        return CGFloat(width) / CGFloat(height)
    }
}
