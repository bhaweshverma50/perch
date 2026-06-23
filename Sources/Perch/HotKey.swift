import Carbon.HIToolbox
import AppKit

/// Global hotkeys via Carbon's RegisterEventHotKey — the one global-hotkey API that
/// needs no Accessibility grant. Defaults to ⌃⌥Space (the island toggle); pass a
/// keyCode/modifiers/id to register another. Each instance self-filters by id in the
/// shared handler, so multiple hotkeys coexist without cross-firing.
final class HotKey {
    private var hotKeyRef: EventHotKeyRef?
    private var handlerRef: EventHandlerRef?
    private let action: () -> Void
    private let id: UInt32

    init?(keyCode: UInt32 = UInt32(kVK_Space),
          modifiers: UInt32 = UInt32(controlKey | optionKey),
          id: UInt32 = 1,
          action: @escaping () -> Void) {
        self.action = action
        self.id = id

        var eventType = EventTypeSpec(eventClass: OSType(kEventClassKeyboard),
                                      eventKind: UInt32(kEventHotKeyPressed))
        let selfPtr = Unmanaged.passUnretained(self).toOpaque()
        let status = InstallEventHandler(GetApplicationEventTarget(), { _, event, userData in
            guard let userData, let event else { return noErr }
            // Only fire for OUR hotkey — every instance's handler sees every press.
            var pressedID = EventHotKeyID()
            GetEventParameter(event, EventParamName(kEventParamDirectObject),
                              EventParamType(typeEventHotKeyID), nil,
                              MemoryLayout<EventHotKeyID>.size, nil, &pressedID)
            let hk = Unmanaged<HotKey>.fromOpaque(userData).takeUnretainedValue()
            if pressedID.id == hk.id { hk.action() }
            return noErr
        }, 1, &eventType, selfPtr, &handlerRef)
        guard status == noErr else { return nil }

        let hotKeyID = EventHotKeyID(signature: OSType(0x50524348) /* "PRCH" */, id: id)
        let registered = RegisterEventHotKey(keyCode, modifiers,
                                             hotKeyID, GetApplicationEventTarget(), 0, &hotKeyRef)
        guard registered == noErr else {
            if let handlerRef { RemoveEventHandler(handlerRef) }
            return nil
        }
    }

    deinit {
        if let hotKeyRef { UnregisterEventHotKey(hotKeyRef) }
        if let handlerRef { RemoveEventHandler(handlerRef) }
    }
}
