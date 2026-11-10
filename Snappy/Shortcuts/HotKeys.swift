import Carbon.HIToolbox

/// System-wide shortcuts through Carbon hot keys, the one API for them that needs no Accessibility permission.
final class HotKeys {
    private var registered: [EventHotKeyRef] = []
    fileprivate var actions: [() -> Void] = []

    init() {
        var pressed = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), hotKeyPressed, 1, &pressed, Unmanaged.passUnretained(self).toOpaque(), nil)
    }

    /// Replaces every registered shortcut. Returns the indices of bindings the system refused,
    /// which happens when another app already holds the combination.
    func register(_ bindings: [(shortcut: Shortcut, action: () -> Void)]) -> [Int] {
        registered.forEach { UnregisterEventHotKey($0) }
        registered = []
        actions = bindings.map(\.action)

        return bindings.indices.filter { index in
            let shortcut = bindings[index].shortcut
            let id = EventHotKeyID(signature: OSType(0x534E_5059), id: UInt32(index))
            var reference: EventHotKeyRef?
            let status = RegisterEventHotKey(UInt32(shortcut.keyCode), shortcut.carbonModifiers, id, GetApplicationEventTarget(), 0, &reference)
            guard status == noErr, let reference else { return true }
            registered.append(reference)
            return false
        }
    }
}

private nonisolated func hotKeyPressed(_: EventHandlerCallRef?, event: EventRef?, context: UnsafeMutableRawPointer?) -> OSStatus {
    var id = EventHotKeyID()
    let status = GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID), nil, MemoryLayout<EventHotKeyID>.size, nil, &id)
    guard status == noErr, let context else { return status }
    let index = Int(id.id)
    let hotKeys = Unmanaged<HotKeys>.fromOpaque(context).takeUnretainedValue()
    // Carbon delivers hot keys on the main run loop.
    MainActor.assumeIsolated {
        if hotKeys.actions.indices.contains(index) { hotKeys.actions[index]() }
    }
    return noErr
}
