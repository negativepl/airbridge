import AppKit
import Carbon.HIToolbox

/// Why the phone's clipboard could not be fetched.
enum ClipboardPullFailure: Equatable {
    case notConnected, locked, empty, notText, noAccess, unavailable, noAnswer

    /// From the `status` of a `clipboard_response` (see docs/protocol.md).
    init(status: String) {
        self = switch status {
        case "locked": .locked
        case "empty": .empty
        case "not_text": .notText
        case "no_access": .noAccess
        default: .unavailable
        }
    }

    var message: String {
        switch self {
        case .notConnected: String(localized: "The phone is not connected")
        case .locked: String(localized: "Unlock the phone and try again")
        case .empty: String(localized: "The phone's clipboard is empty")
        case .notText: String(localized: "There is no text on the phone's clipboard")
        case .noAccess: String(localized: "On the phone, allow AirBridge to display over other apps")
        case .unavailable: String(localized: "The app open on the phone blocks reading the clipboard")
        case .noAnswer: String(localized: "The phone did not answer. Check that its AirBridge is up to date.")
        }
    }
}

/// Pastes into another app, separate from `ClipboardService` for tests.
@MainActor
protocol Pasting {
    /// The app a paste would go to now.
    var target: pid_t? { get }
    /// False when nothing was pasted: the text is then only on the pasteboard.
    func paste(into target: pid_t) async -> Bool
}

/// Presses ⌘V, which macOS allows only with the permission to control the Mac.
/// Never asks for it: without it the text is copied and the user pastes.
struct SystemPaster: Pasting {
    var target: pid_t? { NSWorkspace.shared.frontmostApplication?.processIdentifier }

    func paste(into target: pid_t) async -> Bool {
        guard PermissionCenter.shared.allowsControl else { return false }
        // The shortcut's own keys are often still down. An app that looks at
        // the keyboard rather than the event would take ⌃⌥⌘V for the paste.
        for _ in 0..<50 {
            let held = CGEventSource.flagsState(.combinedSessionState)
            if held.isDisjoint(with: [.maskControl, .maskAlternate, .maskShift, .maskCommand]) { break }
            try? await Task.sleep(for: .milliseconds(20))
        }
        // The user moved on while the phone was answering.
        guard self.target == target else { return false }
        let key = GlobalHotkeyService.keyCode(for: "v", fallback: kVK_ANSI_V)
        for down in [true, false] {
            guard let event = CGEvent(keyboardEventSource: nil, virtualKey: key, keyDown: down) else { return false }
            // Released without ⌘: otherwise macOS takes ⌘ for held until the next
            // real key press, and a click would be a ⌘-click.
            event.flags = down ? .maskCommand : []
            event.post(tap: .cgSessionEventTap)
        }
        return true
    }
}
