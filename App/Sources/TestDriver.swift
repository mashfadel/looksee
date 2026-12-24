import AppKit

/// Settings and remote control for trying the app out with sample images. Debug builds only.
enum Testing {
    static func value(_ name: String) -> String? {
        #if DEBUG
        ProcessInfo.processInfo.environment[name]
        #else
        nil
        #endif
    }
}

#if DEBUG
/// Listens for commands such as "type boarding pass", "key 36", "click 440 300", "dark", "settings".
final class TestDriver: NSObject {
    private let panel: ComposerPanel
    private let model: AppModel
    private let showSettings: () -> Void

    init(panel: ComposerPanel, model: AppModel, showSettings: @escaping () -> Void) {
        self.panel = panel
        self.model = model
        self.showSettings = showSettings
        super.init()
        DistributedNotificationCenter.default().addObserver(
            self, selector: #selector(receive), name: .init("app.looksee.mac.test"), object: nil, suspensionBehavior: .deliverImmediately
        )
    }

    @objc private func receive(_ notification: Notification) {
        guard let command = notification.object as? String else { return }
        let parts = command.split(separator: " ", maxSplits: 1).map(String.init)
        let argument = parts.count > 1 ? parts[1] : ""
        switch parts[0] {
        case "type": model.text = argument
        case "key":
            let fields = argument.split(separator: " ")
            guard let code = fields.first.flatMap({ UInt16($0) }) else { return }
            let characters = fields.count > 1 ? String(fields[1]) : ""
            for type in [NSEvent.EventType.keyDown, .keyUp] {
                if let event = NSEvent.keyEvent(
                    with: type, location: .zero, modifierFlags: fields.count > 2 ? .command : [], timestamp: ProcessInfo.processInfo.systemUptime,
                    windowNumber: panel.windowNumber, context: nil, characters: characters, charactersIgnoringModifiers: characters,
                    isARepeat: false, keyCode: code
                ) { NSApp.postEvent(event, atStart: false) }
            }
        case "click":
            // Measured from the top left of the glass.
            let numbers = argument.split(separator: " ").compactMap { Double($0) }
            guard numbers.count == 2 else { return }
            let point = NSPoint(x: numbers[0] + ComposerPanel.margin, y: panel.frame.height - ComposerPanel.margin - numbers[1])
            for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
                if let event = NSEvent.mouseEvent(
                    with: type, location: point, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                    windowNumber: panel.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1
                ) { NSApp.postEvent(event, atStart: false) }
            }
        case "light": NSApp.appearance = NSAppearance(named: .aqua)
        case "dark": NSApp.appearance = NSAppearance(named: .darkAqua)
        case "open": panel.present()
        case "toggle": panel.toggle()
        case "settings": showSettings()
        case "state":
            let state = "presented \(model.isPresented) visible \(panel.isVisible) key \(panel.isKeyWindow) shown \(model.shown.count) "
                + "enlarged \(model.isEnlarged) selection \(model.selection ?? -1) all \(model.hasSeenEverything) answering \(model.isAnswering) glass \(model.glassHeight) text '\(model.text)' phase \(model.progress.phase) \(model.progress.done)/\(model.progress.total)"
            try? state.write(toFile: argument, atomically: true, encoding: .utf8)
        default: break
        }
    }
}
#endif
