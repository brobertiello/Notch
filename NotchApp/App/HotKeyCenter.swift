import Carbon.HIToolbox

/// Global hot keys via Carbon `RegisterEventHotKey`. Works without Accessibility or Input
/// Monitoring permission, and doesn't need the panel to be key — which is how Esc and ⌘1–⌘8
/// work while the panel is open without stealing focus.
@MainActor
final class HotKeyCenter {
    static let shared = HotKeyCenter()

    struct Token: Hashable { fileprivate let id: UInt32 }

    enum Key {
        static let escape = UInt32(kVK_Escape)
        static let space = UInt32(kVK_Space)
        static let v = UInt32(kVK_ANSI_V)
        static let f = UInt32(kVK_ANSI_F)
        static let g = UInt32(kVK_ANSI_G)
        static let equal = UInt32(kVK_ANSI_Equal)
        static let minus = UInt32(kVK_ANSI_Minus)
        static let zero = UInt32(kVK_ANSI_0)
        static let p = UInt32(kVK_ANSI_P)
        static let left = UInt32(kVK_LeftArrow)
        static let right = UInt32(kVK_RightArrow)
        static let up = UInt32(kVK_UpArrow)
        static let down = UInt32(kVK_DownArrow)
        static let returnKey = UInt32(kVK_Return)
        static let spaceBar = UInt32(kVK_Space)
        static let delete = UInt32(kVK_Delete)
        static let digits: [UInt32] = [kVK_ANSI_1, kVK_ANSI_2, kVK_ANSI_3, kVK_ANSI_4,
                                       kVK_ANSI_5, kVK_ANSI_6, kVK_ANSI_7, kVK_ANSI_8].map(UInt32.init)
    }

    enum Modifier {
        static let none: UInt32 = 0
        static let command = UInt32(cmdKey)
        static let option = UInt32(optionKey)
        static let control = UInt32(controlKey)
        static let shift = UInt32(shiftKey)
        /// The Fn/Globe key (kEventKeyModifierFnMask).
        static let function = UInt32(1 << 17)
    }

    private var handlers: [UInt32: () -> Void] = [:]
    private var refs: [UInt32: EventHotKeyRef] = [:]
    private var nextID: UInt32 = 1
    private var eventHandler: EventHandlerRef?

    /// Returns nil if the combination is already taken (by us or another app).
    func register(keyCode: UInt32, modifiers: UInt32, handler: @escaping () -> Void) -> Token? {
        installHandlerIfNeeded()
        let id = nextID
        nextID += 1
        var ref: EventHotKeyRef?
        let hotKeyID = EventHotKeyID(signature: OSType(0x4E54_4348), id: id) // 'NTCH'
        let status = RegisterEventHotKey(keyCode, modifiers, hotKeyID, GetApplicationEventTarget(), 0, &ref)
        guard status == noErr, let ref else { return nil }
        refs[id] = ref
        handlers[id] = handler
        return Token(id: id)
    }

    func unregister(_ token: Token) {
        if let ref = refs.removeValue(forKey: token.id) { UnregisterEventHotKey(ref) }
        handlers[token.id] = nil
    }

    private func installHandlerIfNeeded() {
        guard eventHandler == nil else { return }
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), { _, event, _ in
            var hotKeyID = EventHotKeyID()
            let status = GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID),
                                           nil, MemoryLayout<EventHotKeyID>.size, nil, &hotKeyID)
            guard status == noErr else { return OSStatus(eventNotHandledErr) }
            let id = hotKeyID.id
            // Carbon delivers application-target events on the main thread.
            MainActor.assumeIsolated { HotKeyCenter.shared.handlers[id]?() }
            return noErr
        }, 1, &spec, nil, &eventHandler)
    }
}
