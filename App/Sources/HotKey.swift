import Carbon.HIToolbox

/// A system-wide shortcut, Option-Shift-Space. Carbon's hot keys need no accessibility permission.
final class HotKey {
    static let label = "⌥⇧Space"
    private static var action: (() -> Void)?
    private var reference: EventHotKeyRef?

    init(action: @escaping () -> Void) {
        Self.action = action
        var event = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), { _, _, _ in
            MainActor.assumeIsolated { HotKey.action?() }
            return noErr
        }, 1, &event, nil, nil)
        let id = EventHotKeyID(signature: 0x4C4F_4F4B, id: 1)
        RegisterEventHotKey(UInt32(kVK_Space), UInt32(shiftKey | optionKey), id, GetApplicationEventTarget(), 0, &reference)
    }
}
