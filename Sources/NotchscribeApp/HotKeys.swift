import Carbon

/// System-wide shortcuts through Carbon hot keys: they need no Accessibility permission.
final class HotKeys {
    private static var actions: [UInt32: () -> Void] = [:]
    private var references: [EventHotKeyRef] = []

    init() {
        var event = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), { _, event, _ in
            var key = EventHotKeyID()
            GetEventParameter(
                event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID), nil,
                MemoryLayout<EventHotKeyID>.size, nil, &key)
            HotKeys.actions[key.id]?()
            return noErr
        }, 1, &event, nil, nil)
    }

    /// `keyCode` is a virtual key (e.g. kVK_ANSI_R); the shortcut is always ⌃⌥ plus the key.
    func register(keyCode: Int, id: UInt32, action: @escaping () -> Void) {
        HotKeys.actions[id] = action
        var reference: EventHotKeyRef?
        let key = EventHotKeyID(signature: OSType(0x4E534352), id: id)  // "NSCR"
        let status = RegisterEventHotKey(
            UInt32(keyCode), UInt32(controlKey | optionKey), key, GetApplicationEventTarget(), 0, &reference)
        if status == noErr, let reference { references.append(reference) }
    }

    deinit {
        references.forEach { UnregisterEventHotKey($0) }
    }
}
