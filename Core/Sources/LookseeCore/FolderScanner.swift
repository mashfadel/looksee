import Foundation
import UniformTypeIdentifiers

/// Lists the images inside folders without opening them.
public enum FolderScanner {
    private static let skipped: Set<String> = [
        "node_modules", "bower_components", "Pods", "DerivedData", "venv", "site-packages", "__pycache__", "Caches",
    ]
    private static let keys: Set<URLResourceKey> = [
        .isRegularFileKey, .isDirectoryKey, .contentTypeKey, .fileSizeKey, .contentModificationDateKey, .creationDateKey,
    ]
    private static let smallestFile = 6_000

    @concurrent
    public static func scan(_ folders: [URL]) async -> [ImageRecord] {
        var seen = Set<String>()
        var records: [ImageRecord] = []
        for folder in folders {
            guard let walker = FileManager.default.enumerator(
                at: folder, includingPropertiesForKeys: Array(keys), options: [.skipsHiddenFiles, .skipsPackageDescendants]
            ) else { continue }
            while let url = walker.nextObject() as? URL {
                if Task.isCancelled { return records }
                guard let values = try? url.resourceValues(forKeys: keys) else { continue }
                if values.isDirectory == true {
                    if skipped.contains(url.lastPathComponent) { walker.skipDescendants() }
                    continue
                }
                guard values.isRegularFile == true, let type = values.contentType, isWanted(type),
                      let size = values.fileSize, size >= smallestFile else { continue }
                let path = url.path(percentEncoded: false)
                guard seen.insert(path).inserted, !isOnlyInCloud(path) else { continue }
                let modified = values.contentModificationDate ?? .distantPast
                records.append(ImageRecord(
                    path: path, modified: modified, created: values.creationDate ?? modified,
                    byteCount: size, isScreenshot: isScreenshot(url)
                ))
            }
        }
        return records
    }

    private static func isWanted(_ type: UTType) -> Bool {
        type.conforms(to: .image) && !type.conforms(to: .svg) && !type.conforms(to: .icns) && !type.conforms(to: .ico)
    }

    /// Reading a file that only lives in iCloud would download it. Leave those alone.
    private static func isOnlyInCloud(_ path: String) -> Bool {
        var info = stat()
        return lstat(path, &info) == 0 && info.st_flags & UInt32(SF_DATALESS) != 0
    }

    static func isScreenshot(_ url: URL) -> Bool {
        let path = url.path(percentEncoded: false)
        if getxattr(path, "com.apple.metadata:kMDItemIsScreenCapture", nil, 0, 0, 0) > 0 { return true }
        let name = url.lastPathComponent.lowercased()
        return ["screenshot", "screen shot", "cleanshot", "لقطة شاشة"].contains(where: name.hasPrefix)
    }
}
