import AppKit
import Carbon.HIToolbox

/// One system-wide shortcut through Carbon's RegisterEventHotKey: the only
/// public API that needs no privacy permission.
@MainActor
final class HotKeyCenter {
    static let shared = HotKeyCenter()

    struct Shortcut: Equatable, Sendable {
        var keyCode: UInt32
        var modifiers: NSEvent.ModifierFlags

        var carbonModifiers: UInt32 {
            var result = 0
            if modifiers.contains(.command) { result |= cmdKey }
            if modifiers.contains(.option) { result |= optionKey }
            if modifiers.contains(.control) { result |= controlKey }
            if modifiers.contains(.shift) { result |= shiftKey }
            return UInt32(result)
        }
    }

    enum Failure: Error, Equatable {
        case alreadyRegistered          // eventHotKeyExistsErr, -9878
        case usedBySystem               // enabled in System Settings > Keyboard
        case other(OSStatus)
    }

    private static let signature: OSType = 0x4142_4851 // 'ABHQ'

    private var action: (@MainActor () -> Void)?
    private var handler: EventHandlerRef?
    private var hotKey: EventHotKeyRef?
    private(set) var current: Shortcut?
    private var lastID: UInt32 = 0

    private init() {}

    /// Registers the new shortcut before letting go of the old one, so a
    /// refused shortcut leaves the working one in place.
    func register(_ shortcut: Shortcut, action: @escaping @MainActor () -> Void) throws(Failure) {
        if shortcut == current, hotKey != nil { self.action = action; return }
        guard !Self.isUsedBySystem(shortcut) else { throw .usedBySystem }
        try installHandlerIfNeeded()

        lastID &+= 1
        var ref: EventHotKeyRef?
        let status = RegisterEventHotKey(
            shortcut.keyCode, shortcut.carbonModifiers,
            EventHotKeyID(signature: Self.signature, id: lastID),
            GetEventDispatcherTarget(), OptionBits(kEventHotKeyNoOptions), &ref)
        guard status == noErr, let ref else {
            lastID &-= 1
            throw status == OSStatus(eventHotKeyExistsErr) ? .alreadyRegistered : .other(status)
        }
        if let hotKey { UnregisterEventHotKey(hotKey) }
        hotKey = ref
        current = shortcut
        self.action = action
    }

    func unregister() {
        if let hotKey { UnregisterEventHotKey(hotKey) }
        hotKey = nil
        current = nil
        action = nil
    }

    private func installHandlerIfNeeded() throws(Failure) {
        guard handler == nil else { return }
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        // A C function pointer: it captures nothing. Everything non-Sendable
        // (EventRef) is read out before entering the main actor.
        let status = InstallEventHandler(GetEventDispatcherTarget(), { _, event, _ in
            var id = EventHotKeyID()
            let status = GetEventParameter(
                event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID),
                nil, MemoryLayout<EventHotKeyID>.size, nil, &id)
            guard status == noErr else { return status }
            let (signature, number) = (id.signature, id.id)
            // Carbon dispatches on the main thread's run loop.
            return MainActor.assumeIsolated {
                HotKeyCenter.shared.fire(signature: signature, id: number)
            }
        }, 1, &spec, nil, &handler)
        guard status == noErr else { throw .other(status) }
    }

    private func fire(signature: OSType, id: UInt32) -> OSStatus {
        guard signature == Self.signature, id == lastID, hotKey != nil, let action else {
            return OSStatus(eventNotHandledErr)
        }
        action()
        return noErr
    }

    static func isUsedBySystem(_ shortcut: Shortcut) -> Bool {
        var list: Unmanaged<CFArray>?
        guard CopySymbolicHotKeys(&list) == noErr,
              let keys = list?.takeRetainedValue() as? [[String: Any]] else { return false }
        return keys.contains {
            ($0[kHISymbolicHotKeyEnabled as String] as? Bool) == true
                && ($0[kHISymbolicHotKeyCode as String] as? Int) == Int(shortcut.keyCode)
                && ($0[kHISymbolicHotKeyModifiers as String] as? Int) == Int(shortcut.carbonModifiers)
        }
    }
}
