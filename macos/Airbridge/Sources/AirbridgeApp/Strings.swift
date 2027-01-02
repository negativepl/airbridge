import Foundation

// MARK: - Localization

/// Texts used in more than one place. The English text is the key, every
/// other language is in Resources/Localizable.xcstrings.
enum L10n {
    static var notConnected: String { String(localized: "Not connected") }
    static var pairDevice: String { String(localized: "Pair Device") }
    static var disconnect: String { String(localized: "Disconnect") }
    static var quit: String { String(localized: "Quit AirBridge") }
    static var pairTitle: String { String(localized: "Pair with Android") }
    static var pairDesc: String { String(localized: "Open AirBridge on your phone and scan this QR code") }
    static var close: String { String(localized: "Close") }
    static var cancel: String { String(localized: "Cancel") }
    static var launchAtLogin: String { String(localized: "Launch at login") }
    static var change: String { String(localized: "Change…") }
    static var noDevicePaired: String { String(localized: "No device paired") }
    static var reconnect: String { String(localized: "Reconnect") }
    static var fileTransfer: String { String(localized: "File Transfer") }
    static var general: String { String(localized: "General") }
    static var receivedFilesSaved: String { String(localized: "Received files will be saved to this folder") }
    static var pairingFailed: String { String(localized: "Failed to generate pairing payload") }
    static var qrFailed: String { String(localized: "QR generation failed") }
    static var openAirbridge: String { String(localized: "Open AirBridge") }
    static var dropFileHere: String { String(localized: "Drop file here") }
    static var shelfTitle: String { String(localized: "Shelf") }
    static var shelfClear: String { String(localized: "Clear") }
    static var shelfEmpty: String { String(localized: "Drag files here") }
    static var shelfReleaseToAdd: String { String(localized: "Release to add to the shelf") }
    static var shelfSend: String { String(localized: "Send to Phone") }
    static var shelfSetting: String { String(localized: "File shelf under the notch") }
    static var shelfSettingFooter: String {
        String(localized: "The island at the centre of the top edge of the screen. Hover over it or press the shortcut to open the shelf.")
    }
    static var remove: String { String(localized: "Remove") }
    static func filesCount(_ n: Int) -> String { String(localized: "\(n) files") }
    static var shelfFilesTitle: String { String(localized: "Files") }
    static var clipboardHistoryTitle: String { String(localized: "Clipboard") }
    static var clipboardHistoryEmpty: String { String(localized: "Copied text and images appear here") }
    static var clipboardHistoryCopy: String { String(localized: "Copy") }
    static var clipboardHistoryCurrent: String { String(localized: "Currently on the clipboard") }
    static var clipboardHistoryFromMac: String { String(localized: "From the Mac") }
    static var clipboardHistoryFromPhone: String { String(localized: "From the phone") }
    static var clipboardHistoryNow: String { String(localized: "now") }
    static var clipboardHistoryYesterday: String { String(localized: "yesterday") }
    static func clipboardHistoryMinutes(_ n: Int) -> String { String(localized: "\(n) min") }
    static var basketDropHere: String { String(localized: "Drop Here") }
    static var basketSetting: String { String(localized: "Basket on shaking a file") }
    static var basketSettingCaption: String {
        String(localized: "Shake a dragged file anywhere on screen to put it on the shelf")
    }
    static var clipboardHistorySetting: String { String(localized: "Clipboard history on the island") }
    static var clipboardHistorySettingCaption: String {
        String(localized: "The right side of the notch opens the last 20 items from the Mac and the phone, kept in memory only, never passwords")
    }
    static var noDeviceConnected: String { String(localized: "No device connected") }

    // Clipboard receipt shown in the transfer popup
    static var clipboardReceivedTitle: String { String(localized: "Copied from phone") }
    static var clipboardReceivedLinkTitle: String { String(localized: "Link from phone") }
    static var clipboardReceivedImage: String { String(localized: "Image") }
    static var linkBrowserSetting: String { String(localized: "Open links from phone in") }
    static var linkBrowserInUse: String { String(localized: "Browser in use") }
    static var linkBrowserSystemDefault: String { String(localized: "Default browser") }
    static var linkBrowserIslandOnly: String { String(localized: "Don’t open, show on the island") }
    static var callIncoming: String { String(localized: "Incoming call") }
    static var callUnknownCaller: String { String(localized: "Unknown caller") }
    static var callAnswer: String { String(localized: "Answer") }
    static var callDecline: String { String(localized: "Decline") }
    static var callEnd: String { String(localized: "End") }
    static var callOnPhone: String { String(localized: "Call continues on the phone") }
    static var callHeadphonesMoved: String { String(localized: "Headphones moved to the phone") }
    static var captureScan: String { String(localized: "Scan Document with Phone") }
    static var capturePhoto: String { String(localized: "Take Photo with Phone") }
    static var sendClipboard: String { String(localized: "Send Clipboard to Phone") }
    static var fetchClipboard: String { String(localized: "Get Clipboard from Phone") }
    static var clipboardSensitive: String { String(localized: "Hidden content") }
    static var clipboardPullFailed: String { String(localized: "Clipboard not fetched") }
    static var notSentToPhone: String { String(localized: "Not sent to the phone") }
    static var clipboardSection: String { String(localized: "Clipboard") }
    static var clipboardSectionFooter: String {
        String(localized: "Text copied on the Mac goes to the phone automatically. Get text from the phone with the shortcut while the phone is unlocked.")
    }
    static var phonePasteShortcut: String { String(localized: "Paste from Phone") }
    static var phonePasteCopiesOnly: String {
        String(localized: "To paste right away, allow controlling the Mac under Permissions. Without it the text is only copied.")
    }
    static var captureScanShort: String { String(localized: "Scan Document") }
    static var capturePhotoShort: String { String(localized: "Take Photo") }
    static var captureNeedsPermission: String {
        String(localized: "The phone cannot open the camera. In AirBridge on the phone, allow display over other apps or notifications.")
    }
    static var captureScanWaiting: String { String(localized: "Scanning a document") }
    static var capturePhotoWaiting: String { String(localized: "Photo") }
    static var captureOnPhone: String { String(localized: "Continue on your phone") }
    static var clipboardOpenLink: String { String(localized: "Open") }
    static var clipboardReceiptSetting: String {
        String(localized: "Show received clipboard content")
    }
    static var quickDropShortcut: String { "Quick Drop" }
    static var pressNewShortcut: String { String(localized: "Press new shortcut…") }
    static var resetToDefault: String { String(localized: "Reset to default") }
}
