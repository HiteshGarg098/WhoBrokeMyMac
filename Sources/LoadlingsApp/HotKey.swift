import Carbon.HIToolbox

/// A system-wide shortcut. Carbon is still the only way to get one without asking for Accessibility access.
@MainActor
enum HotKey {
    static var action: () -> Void = {}
    private static var current: EventHotKeyRef?
    private static var isListening = false

    /// Replaces the previous shortcut. Returns false if another app already holds this one.
    static func register(_ s: Shortcut) -> Bool {
        if !isListening {
            isListening = true
            var type = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
            InstallEventHandler(GetApplicationEventTarget(), { _, _, _ in
                MainActor.assumeIsolated { HotKey.action() }
                return noErr
            }, 1, &type, nil, nil)
        }
        if let current { UnregisterEventHotKey(current) }
        current = nil
        return RegisterEventHotKey(s.key, s.modifiers, EventHotKeyID(signature: 0x4C4F4144, id: 1), GetApplicationEventTarget(), 0, &current) == noErr
    }
}
