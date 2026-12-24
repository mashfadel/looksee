import AppKit
import LookseeCore

/// Things to do with an image once it has been found.
enum Actions {
    static func copyImage(_ record: ImageRecord) {
        let board = NSPasteboard.general
        board.clearContents()
        let item = NSPasteboardItem()
        // The file for Finder and chat apps, the pixels for everything else.
        item.setString(record.url.absoluteString, forType: .fileURL)
        if let image = NSImage(contentsOf: record.url), let data = image.tiffRepresentation {
            item.setData(data, forType: .tiff)
        }
        board.writeObjects([item])
    }

    static func copyText(_ record: ImageRecord) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(record.text, forType: .string)
    }

    static func open(_ record: ImageRecord) { NSWorkspace.shared.open(record.url) }

    static func reveal(_ record: ImageRecord) { NSWorkspace.shared.activateFileViewerSelecting([record.url]) }
}
