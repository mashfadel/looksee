import Foundation

/// The folders Looksee looks in.
struct Place: Codable, Identifiable, Hashable {
    var path: String
    var isOn: Bool
    var id: String { path }
    var url: URL { URL(filePath: path) }

    var name: String { FileManager.default.displayName(atPath: path) }

    /// Where macOS saves screenshots, which people can change.
    static var screenshots: URL {
        if let custom = UserDefaults(suiteName: "com.apple.screencapture")?.string(forKey: "location") {
            let path = (custom as NSString).expandingTildeInPath
            var isFolder: ObjCBool = false
            if FileManager.default.fileExists(atPath: path, isDirectory: &isFolder), isFolder.boolValue {
                return URL(filePath: path)
            }
        }
        return .desktopDirectory
    }

    static func defaults(everything: Bool) -> [Place] {
        let others: [URL] = [.desktopDirectory, .downloadsDirectory, .documentsDirectory, .picturesDirectory]
        let first = screenshots.standardizedFileURL
        return [Place(path: first.path(percentEncoded: false), isOn: true)]
            + others.map(\.standardizedFileURL).filter { $0.path != first.path }
                .map { Place(path: $0.path(percentEncoded: false), isOn: everything) }
    }
}
