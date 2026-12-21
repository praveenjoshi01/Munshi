import Carbon.HIToolbox

/// System-wide shortcuts: ⌃⌥F = Fix, ⌃⌥P = Polish.
enum HotKeys {
    static var onPress: ((Mode) -> Void)?
    private static var refs: [EventHotKeyRef?] = []

    static func register() {
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), { _, event, _ in
            var id = EventHotKeyID()
            GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID),
                              nil, MemoryLayout<EventHotKeyID>.size, nil, &id)
            HotKeys.onPress?(id.id == 1 ? .fix : .polish)
            return noErr
        }, 1, &spec, nil, nil)
        add(kVK_ANSI_F, id: 1)
        add(kVK_ANSI_P, id: 2)
    }

    private static func add(_ key: Int, id: UInt32) {
        var ref: EventHotKeyRef?
        let hotKeyID = EventHotKeyID(signature: OSType(0x4D4E5348), id: id) // "MNSH"
        RegisterEventHotKey(UInt32(key), UInt32(controlKey | optionKey), hotKeyID,
                            GetApplicationEventTarget(), 0, &ref)
        refs.append(ref)
    }
}
