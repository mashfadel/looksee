import AppKit
import SwiftUI

/// A floating window like Spotlight's. It takes the keyboard without bringing the whole app forward,
/// and goes away as soon as you click somewhere else.
final class ComposerPanel: NSPanel, NSWindowDelegate {
    /// Room around the glass for its shadow.
    static let margin: CGFloat = 50

    private let model: AppModel
    private var monitors: [Any] = []
    private var openedAt = ContinuousClock.now
    private var closedAt = ContinuousClock.now - .seconds(10)
    /// Keeps the panel open while it is being tested in the background.
    private let staysOpen = Testing.value("LOOKSEE_STAY") != nil

    init(model: AppModel, openSettings: @escaping () -> Void) {
        self.model = model
        super.init(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        isFloatingPanel = true
        level = .modalPanel
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        backgroundColor = .clear
        isOpaque = false
        hasShadow = false
        isMovableByWindowBackground = false
        hidesOnDeactivate = false
        animationBehavior = .none
        delegate = self
        title = "Looksee"
        let host = NSHostingView(rootView: ComposerView(openSettings: openSettings, dismiss: { [weak self] in self?.dismiss() }).environment(model))
        host.sizingOptions = []
        contentView = host
        model.onFoldersReady = { [weak self] in self?.makeKeyAndOrderFront(nil) }
        NSWorkspace.shared.notificationCenter.addObserver(
            self, selector: #selector(appChanged), name: NSWorkspace.didActivateApplicationNotification, object: nil
        )
    }

    override var canBecomeKey: Bool { true }

    func toggle() {
        if model.isPresented { dismiss() }
        // Clicking the menu bar icon already closed the composer by clicking outside it. Don't open it again.
        else if closedAt.duration(to: .now) > .milliseconds(250) { present() }
    }

    func present() {
        place()
        makeKeyAndOrderFront(nil)
        model.isPresented = true
        openedAt = .now
        model.focusSearch()
        if monitors.isEmpty { watchInput() }
    }

    private func watchInput() {
        let clicks: NSEvent.EventTypeMask = [.leftMouseDown, .rightMouseDown, .otherMouseDown]
        monitors = [
            NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
                guard let self, event.window === self else { return event }
                return handle(event) ? nil : event
            },
            // Clicks in other apps, on the desktop and in the menu bar.
            NSEvent.addGlobalMonitorForEvents(matching: clicks) { [weak self] _ in self?.dismissIfAllowed() },
            // The window is larger than the glass, so clicks can also land on its empty part.
            NSEvent.addLocalMonitorForEvents(matching: clicks) { [weak self] event in
                guard let self, event.window === self, !isOnGlass(event.locationInWindow) else { return event }
                dismissIfAllowed()
                return nil
            },
        ].compactMap(\.self)
    }

    private func isOnGlass(_ point: NSPoint) -> Bool {
        let top = frame.height - Self.margin
        return NSRect(x: Self.margin, y: top - model.glassHeight, width: ComposerView.width, height: model.glassHeight)
            .contains(point)
    }

    func dismiss() {
        guard model.isPresented else { return }
        model.isPresented = false
        closedAt = .now
        monitors.forEach(NSEvent.removeMonitor)
        monitors = []
        // Leave time for the glass to fade.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.16) { [self] in
            if !model.isPresented { orderOut(nil) }
        }
    }

    /// Three things can close it, because none of them covers every way of leaving: losing the keyboard, a click
    /// outside, and another app coming forward.
    private func dismissIfAllowed() {
        if !staysOpen, !model.isAskingForFolders { dismiss() }
    }

    func windowDidResignKey(_ notification: Notification) { dismissIfAllowed() }

    @objc private func appChanged(_ notification: Notification) {
        let app = notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
        // Launching makes the previous app active again for a moment. That isn't the person leaving.
        guard app != .current, openedAt.duration(to: .now) > .milliseconds(600) else { return }
        dismissIfAllowed()
    }

    /// Centered on the screen with the pointer, with the search field about a fifth of the way down.
    private func place() {
        let screen = NSScreen.screens.first { $0.frame.contains(NSEvent.mouseLocation) } ?? NSScreen.main
        guard let area = screen?.visibleFrame else { return }
        let top = area.maxY - area.height * 0.17 + Self.margin
        let bottom = max(area.minY, top - ComposerView.tallest - Self.margin * 2)
        let width = ComposerView.width + Self.margin * 2
        model.availableHeight = top - bottom - Self.margin * 2
        setFrame(NSRect(x: area.midX - width / 2, y: bottom, width: width, height: top - bottom), display: true)
    }

    // MARK: Keyboard

    /// The search field keeps the keyboard the whole time. These keys act on the images instead.
    private func handle(_ event: NSEvent) -> Bool {
        let editor = firstResponder as? NSTextView
        // Leave composed input, such as accents, alone.
        guard editor?.hasMarkedText() != true else { return false }
        let modifiers = event.modifierFlags.intersection([.command, .control, .option, .shift])

        if modifiers == .command || modifiers == [.command, .option] {
            guard let record = model.selected else { return false }
            switch (event.charactersIgnoringModifiers?.lowercased(), modifiers) {
            case ("c", .command) where editor?.selectedRange().length ?? 0 == 0: model.copyImage(record)
            case ("c", [.command, .option]) where !record.lines.isEmpty: model.copyText(record)
            case ("r", .command):
                Actions.reveal(record)
                dismiss()
            case ("o", .command):
                Actions.open(record)
                dismiss()
            default: return false
            }
            return true
        }

        guard modifiers.isEmpty else { return false }
        switch event.keyCode {
        case 53:
            if model.isEnlarged { model.enlarge(false) }
            else if !model.text.isEmpty { model.text = "" }
            else if model.isBrowsing { model.isBrowsing = false }
            else { dismiss() }
        case 36, 76:
            guard let record = model.selected else { return true }
            if model.isEnlarged {
                Actions.open(record)
                dismiss()
            } else { model.enlarge(true) }
        case 125: model.shown.isEmpty ? model.browse() : model.move(.down)
        case 126 where !model.shown.isEmpty: model.move(.up)
        // Left and right edit the text until you have moved into the images.
        case 123 where model.isEnlarged || model.hasMoved: model.move(.left)
        case 124 where model.isEnlarged || model.hasMoved: model.move(.right)
        case 49 where model.isEnlarged || model.hasMoved: model.enlarge(!model.isEnlarged)
        default: return false
        }
        return true
    }
}
