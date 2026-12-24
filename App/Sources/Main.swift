import AppKit

@main
enum Main {
    static func main() {
        let app = NSApplication.shared
        let delegate = AppDelegate()
        app.delegate = delegate
        app.setActivationPolicy(.accessory)
        withExtendedLifetime(delegate) { app.run() }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private let model = AppModel()
    private lazy var composer = ComposerPanel(model: model, openSettings: { [weak self] in self?.showSettings() })
    private lazy var settings = SettingsWindow(model: model)
    private var statusItem: NSStatusItem?
    private var hotKey: HotKey?
    #if DEBUG
    private var driver: TestDriver?
    #endif

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.mainMenu = Self.mainMenu()
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        item.button?.image = Self.menuBarImage
        item.button?.setAccessibilityLabel("Looksee")
        item.button?.toolTip = "Search your images (\(HotKey.label))"
        item.button?.target = self
        item.button?.action = #selector(clickStatusItem)
        item.button?.sendAction(on: [.leftMouseDown, .rightMouseDown])
        statusItem = item
        hotKey = HotKey { [weak self] in self?.composer.toggle() }
        composer.present()
        #if DEBUG
        driver = TestDriver(panel: composer, model: model, showSettings: { [weak self] in self?.showSettings() })
        #endif
    }

    /// Opening the app again from Finder or Spotlight brings up the composer.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        composer.present()
        return false
    }

    // MARK: Menu bar

    @objc private func clickStatusItem() {
        let event = NSApp.currentEvent
        guard event?.type == .rightMouseDown || event?.modifierFlags.contains(.control) == true else {
            composer.toggle()
            return
        }
        let menu = NSMenu()
        menu.delegate = self
        let search = menu.addItem(withTitle: "Search Images", action: #selector(openComposer), keyEquivalent: " ")
        search.keyEquivalentModifierMask = [.option, .shift]
        if let status = model.progress.sentence(timeLeft: model.timeLeft) {
            menu.addItem(.separator())
            menu.addItem(withTitle: model.hasSeenEverything ? "Adding detail: \(status)" : status, action: nil, keyEquivalent: "")
        }
        menu.addItem(.separator())
        menu.addItem(withTitle: "Settings…", action: #selector(showSettings), keyEquivalent: ",")
        menu.addItem(withTitle: "Quit Looksee", action: #selector(NSApplication.terminate), keyEquivalent: "q")
        statusItem?.menu = menu
        statusItem?.button?.performClick(nil)
    }

    // The menu is only attached while it is open, so a plain click still opens the composer.
    func menuDidClose(_ menu: NSMenu) { statusItem?.menu = nil }

    @objc private func openComposer() { composer.present() }

    @objc private func showSettings() {
        composer.dismiss()
        settings.show()
    }

    /// The logo in one color: three outlined tiles and a solid one.
    private static let menuBarImage: NSImage = {
        let image = NSImage(size: NSSize(width: 18, height: 18), flipped: true) { _ in
            func tile(_ x: CGFloat, _ y: CGFloat, _ width: CGFloat, isSolid: Bool = false) {
                let rect = NSRect(x: x, y: y, width: width, height: 6)
                let path = NSBezierPath(roundedRect: isSolid ? rect.insetBy(dx: -0.5, dy: -0.5) : rect, xRadius: 1.8, yRadius: 1.8)
                path.lineWidth = 1.2
                NSColor.black.set()
                if isSolid { path.fill() } else { path.stroke() }
            }
            tile(1.5, 2.25, 8.5)
            tile(12, 2.25, 4.5)
            tile(1.5, 10, 4.5)
            tile(8, 10, 8.5, isSolid: true)
            return true
        }
        image.isTemplate = true
        return image
    }()

    /// Never visible, but it is what makes copy, paste and undo work in the search field.
    private static func mainMenu() -> NSMenu {
        let edit = NSMenu(title: "Edit")
        edit.addItem(withTitle: "Undo", action: Selector(("undo:")), keyEquivalent: "z")
        edit.addItem(withTitle: "Cut", action: #selector(NSText.cut), keyEquivalent: "x")
        edit.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        edit.addItem(withTitle: "Paste", action: #selector(NSText.paste), keyEquivalent: "v")
        edit.addItem(withTitle: "Select All", action: #selector(NSText.selectAll), keyEquivalent: "a")
        let window = NSMenu(title: "Window")
        window.addItem(withTitle: "Close", action: #selector(NSWindow.performClose), keyEquivalent: "w")
        let main = NSMenu()
        for menu in [NSMenu(title: "Looksee"), edit, window] {
            let item = NSMenuItem()
            item.submenu = menu
            main.addItem(item)
        }
        return main
    }
}
