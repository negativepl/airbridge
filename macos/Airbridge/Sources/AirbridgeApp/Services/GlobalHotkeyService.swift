import AppKit
import Carbon.HIToolbox

/// The Quick Drop shortcut, registered with macOS as a hot key: it works in any
/// app and needs no permission (an event monitor would need full control of
/// the Mac just to notice one shortcut).
@MainActor
final class GlobalHotkeyService {

    // Default: Ctrl + Option + Cmd + A (Airbridge) — triple-modifier combo to
    // avoid any collision with macOS system shortcuts or common app shortcuts.
    private let defaultKeyCode: UInt16 = 0 // 'a' key
    private let defaultModifiers: NSEvent.ModifierFlags = [.control, .option, .command]

    /// Registers the saved shortcut. False when macOS refuses it.
    @discardableResult
    func start() -> Bool {
        // Demo mode registers no global shortcut.
        guard !DemoMode.isEnabled else { return true }
        let defaults = UserDefaults.standard
        let modifiers = defaults.integer(forKey: "dropZoneShortcutModifiers")
        guard modifiers != 0 else { return register(keyCode: defaultKeyCode, modifiers: defaultModifiers) }
        let flags = NSEvent.ModifierFlags(rawValue: UInt(modifiers))
        // Saved by an older version, which only listened: as a hot key it would
        // block a common shortcut such as ⌘C in every app.
        guard Self.isAllowed(flags) else {
            resetToDefault()
            return true
        }
        return register(keyCode: UInt16(defaults.integer(forKey: "dropZoneShortcutKeyCode")), modifiers: flags)
    }

    /// At least two of Command, Control and Option.
    static func isAllowed(_ modifiers: NSEvent.ModifierFlags) -> Bool {
        [NSEvent.ModifierFlags.command, .control, .option].filter(modifiers.contains).count >= 2
    }

    /// Releases the shortcut, for example while a new one is being recorded.
    func stop() {
        HotKeyCenter.shared.unregister()
    }

    /// Switches to a new shortcut and saves it. A refused one is not saved.
    func change(keyCode: UInt16, modifiers: NSEvent.ModifierFlags) -> Bool {
        guard register(keyCode: keyCode, modifiers: modifiers) else { return false }
        UserDefaults.standard.set(Int(keyCode), forKey: "dropZoneShortcutKeyCode")
        UserDefaults.standard.set(Int(modifiers.rawValue), forKey: "dropZoneShortcutModifiers")
        return true
    }

    func resetToDefault() {
        UserDefaults.standard.removeObject(forKey: "dropZoneShortcutKeyCode")
        UserDefaults.standard.removeObject(forKey: "dropZoneShortcutModifiers")
        start()
    }

    private func register(keyCode: UInt16, modifiers: NSEvent.ModifierFlags) -> Bool {
        do {
            try HotKeyCenter.shared.register(.init(keyCode: UInt32(keyCode), modifiers: modifiers)) {
                TransferPopup.shared.toggle()
            }
            return true
        } catch {
            Diag.log("Hotkey", "shortcut refused: \(error)")
            return false
        }
    }

    static func currentShortcutDisplay() -> String {
        let defaults = UserDefaults.standard
        let keyCode = UInt16(defaults.integer(forKey: "dropZoneShortcutKeyCode"))
        let modifierRaw = defaults.integer(forKey: "dropZoneShortcutModifiers")

        if keyCode == 0 && modifierRaw == 0 {
            return "⌃⌥⌘A"
        }

        let modifiers = NSEvent.ModifierFlags(rawValue: UInt(modifierRaw))
        var parts: [String] = []
        if modifiers.contains(.control) { parts.append("⌃") }
        if modifiers.contains(.option) { parts.append("⌥") }
        if modifiers.contains(.shift) { parts.append("⇧") }
        if modifiers.contains(.command) { parts.append("⌘") }

        let keyString = keyCodeToString(keyCode)
        parts.append(keyString)
        return parts.joined()
    }

    private static func keyCodeToString(_ keyCode: UInt16) -> String {
        let source = TISCopyCurrentKeyboardInputSource().takeRetainedValue()
        guard let layoutDataRef = TISGetInputSourceProperty(source, kTISPropertyUnicodeKeyLayoutData) else {
            return String(format: "0x%02X", keyCode)
        }
        let layoutData = unsafeBitCast(layoutDataRef, to: CFData.self) as Data
        var deadKeyState: UInt32 = 0
        var chars = [UniChar](repeating: 0, count: 4)
        var length = 0

        layoutData.withUnsafeBytes { rawBuffer in
            guard let ptr = rawBuffer.baseAddress?.assumingMemoryBound(to: UCKeyboardLayout.self) else { return }
            UCKeyTranslate(
                ptr,
                keyCode,
                UInt16(kUCKeyActionDisplay),
                0,
                UInt32(LMGetKbdType()),
                UInt32(kUCKeyTranslateNoDeadKeysBit),
                &deadKeyState,
                chars.count,
                &length,
                &chars
            )
        }

        guard length > 0 else { return String(format: "0x%02X", keyCode) }
        return String(utf16CodeUnits: chars, count: length).uppercased()
    }
}
