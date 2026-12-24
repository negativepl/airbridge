import AppKit
import Carbon.HIToolbox

/// AirBridge's shortcuts, registered with macOS as hot keys: they work in any
/// app and need no permission (an event monitor would need full control of
/// the Mac just to notice one shortcut).
@MainActor
final class GlobalHotkeyService {

    enum Action: String, CaseIterable {
        /// Opens the island.
        case quickDrop
        /// Pastes what is on the phone's clipboard.
        case phonePaste

        // The first shortcut's keys predate the second one.
        private var defaultsPrefix: String { self == .quickDrop ? "dropZoneShortcut" : "phonePasteShortcut" }
        fileprivate var keyCodeKey: String { defaultsPrefix + "KeyCode" }
        fileprivate var modifiersKey: String { defaultsPrefix + "Modifiers" }

        /// Ctrl + Option + Cmd with A (AirBridge) or V (paste): three modifiers
        /// stay clear of macOS and of common app shortcuts. ⌥⌘V would not: it
        /// moves files in Finder and pastes styles in other apps.
        fileprivate var standard: HotKeyCenter.Shortcut {
            .init(keyCode: UInt32(self == .quickDrop ? kVK_ANSI_A : kVK_ANSI_V), modifiers: [.control, .option, .command])
        }

        /// The shortcut in use: the user's own, or the standard one.
        var shortcut: HotKeyCenter.Shortcut {
            let defaults = UserDefaults.standard
            let modifiers = defaults.integer(forKey: modifiersKey)
            guard modifiers != 0 else { return standard }
            return .init(keyCode: UInt32(defaults.integer(forKey: keyCodeKey)), modifiers: .init(rawValue: UInt(modifiers)))
        }

        var isCustom: Bool { UserDefaults.standard.integer(forKey: modifiersKey) != 0 }
    }

    /// What each shortcut does; set once, before `start`.
    var onPress: (Action) -> Void = { _ in }

    /// Registers the saved shortcuts.
    func start() {
        // Demo mode registers no global shortcut.
        guard !DemoMode.isEnabled else { return }
        for action in Action.allCases {
            // Saved by an older version, which only listened: as a hot key it would
            // block a common shortcut such as ⌘C in every app.
            if !Self.isAllowed(action.shortcut.modifiers) { clear(action) }
            register(action.shortcut, for: action)
        }
    }

    /// At least two of Command, Control and Option.
    static func isAllowed(_ modifiers: NSEvent.ModifierFlags) -> Bool {
        [NSEvent.ModifierFlags.command, .control, .option].filter(modifiers.contains).count >= 2
    }

    /// Releases the shortcuts, for example while a new one is being recorded.
    func stop() {
        for action in Action.allCases { HotKeyCenter.shared.unregister(action.rawValue) }
    }

    /// Switches to a new shortcut and saves it. A refused one is not saved.
    func change(_ action: Action, keyCode: UInt16, modifiers: NSEvent.ModifierFlags) -> Bool {
        let shortcut = HotKeyCenter.Shortcut(keyCode: UInt32(keyCode), modifiers: modifiers)
        // The others are off while one is recorded, so macOS would not object.
        guard !Self.isTaken(shortcut, by: action), register(shortcut, for: action) else { return false }
        UserDefaults.standard.set(Int(keyCode), forKey: action.keyCodeKey)
        UserDefaults.standard.set(Int(modifiers.rawValue), forKey: action.modifiersKey)
        return true
    }

    /// False when the standard shortcut is taken; the current one then stays.
    func resetToDefault(_ action: Action) -> Bool {
        guard !Self.isTaken(action.standard, by: action), register(action.standard, for: action) else { return false }
        clear(action)
        // The other action may have been waiting for the keys this one had.
        start()
        return true
    }

    /// Another of AirBridge's own actions uses it.
    static func isTaken(_ shortcut: HotKeyCenter.Shortcut, by action: Action) -> Bool {
        Action.allCases.contains {
            $0 != action && $0.shortcut.keyCode == shortcut.keyCode
                && $0.shortcut.carbonModifiers == shortcut.carbonModifiers
        }
    }

    private func clear(_ action: Action) {
        UserDefaults.standard.removeObject(forKey: action.keyCodeKey)
        UserDefaults.standard.removeObject(forKey: action.modifiersKey)
    }

    @discardableResult
    private func register(_ shortcut: HotKeyCenter.Shortcut, for action: Action) -> Bool {
        guard !DemoMode.isEnabled else { return true }
        do {
            try HotKeyCenter.shared.register(shortcut, as: action.rawValue) { [weak self] in self?.onPress(action) }
            return true
        } catch {
            Diag.log("Hotkey", "\(action.rawValue) shortcut refused: \(error)")
            return false
        }
    }

    static func display(_ action: Action) -> String {
        let shortcut = action.shortcut
        let symbols: [(NSEvent.ModifierFlags, String)] = [(.control, "⌃"), (.option, "⌥"), (.shift, "⇧"), (.command, "⌘")]
        return symbols.filter { shortcut.modifiers.contains($0.0) }.map(\.1).joined()
            + keyCodeToString(UInt16(shortcut.keyCode))
    }

    /// The key that types `letter` on the current keyboard layout, for sending
    /// a command such as ⌘V; its place on an ANSI keyboard when no key does.
    static func keyCode(for letter: String, fallback: Int) -> CGKeyCode {
        (0..<50).first { keyCodeToString(UInt16($0)) == letter.uppercased() }.map { CGKeyCode($0) } ?? CGKeyCode(fallback)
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
