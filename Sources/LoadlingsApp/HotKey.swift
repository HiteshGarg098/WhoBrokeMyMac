import Carbon.HIToolbox

/// A system-wide shortcut. Carbon is still the only way to get one without asking for Accessibility access.
@MainActor
enum HotKey {
    private static var action: () -> Void = {}

    /// Control-Option-L. Returns false if another app already holds it.
    static func register(_ run: @escaping () -> Void) -> Bool {
        action = run
        var type = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), { _, _, _ in
            MainActor.assumeIsolated { HotKey.action() }
            return noErr
        }, 1, &type, nil, nil)
        var ref: EventHotKeyRef?
        return RegisterEventHotKey(UInt32(kVK_ANSI_L), UInt32(controlKey | optionKey), EventHotKeyID(signature: 0x4C4F4144, id: 1),
                                   GetApplicationEventTarget(), 0, &ref) == noErr
    }
}
