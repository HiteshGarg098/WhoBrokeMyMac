import Carbon.HIToolbox

/// A system-wide shortcut. Carbon is still the only way to get one without asking for Accessibility access.
@MainActor
enum HotKey {
    static var action: () -> Void = {}
    private static var current: EventHotKeyRef?
    private static var isListening = false

    static var isOn: Bool { current != nil }

    /// Replaces the previous shortcut, or with nil just lets it go. Returns false if another app already holds the new one.
    static func register(_ s: Shortcut?) -> Bool {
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
        guard let s else { return true }
        return RegisterEventHotKey(s.key, s.modifiers, EventHotKeyID(signature: 0x57424D4D, id: 1), GetApplicationEventTarget(), 0, &current) == noErr
    }
}
