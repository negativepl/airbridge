import Foundation
import AppKit
import Protocol
import Clipboard
import AirbridgeSecurity

/// What the island offers for a link from the phone.
enum IncomingLink: Equatable {
    /// Open: the link is on the pasteboard already.
    case opens
    /// Copy: the user keeps links from opening, and the pasteboard was left alone.
    case copies
    /// Just copied: the checkmark, before the island goes.
    case copied
}

/// Monitors the local clipboard and syncs changes with the connected device.
@Observable
@MainActor
final class ClipboardService: MessageHandler {

    private(set) var lastSyncedText: String = ""

    /// Short preview of the clipboard content that most recently arrived from
    /// the phone. Non-nil while the transfer popup is showing the receipt —
    /// without it an incoming link is applied to the pasteboard silently and
    /// the Mac looks like it did nothing at all.
    private(set) var incomingPreview: String? = nil

    /// Set when the received content is nothing but a web link, so the popup
    /// can offer an "Open" button. Restricted to http(s): opening arbitrary
    /// schemes on request of a remote device would hand the phone a way to
    /// launch local handlers.
    private(set) var incomingURL: URL? = nil

    private(set) var incomingLink: IncomingLink = .opens
    /// The link exactly as it was sent, for `copyIncomingLink`.
    @ObservationIgnored private var heldLink: String?

    /// Longest preview kept for the popup — matches `lastSyncedText`'s cap.
    private static let previewLimit = 200

    /// User preference: show the popup when clipboard content arrives.
    /// Every phone→Mac send is a deliberate user action, so there is no
    /// passive traffic to filter — silencing it has to be a choice.
    static var receiptEnabled: Bool {
        UserDefaults.standard.object(forKey: "clipboardReceipt") as? Bool ?? true
    }

    /// Why the phone's clipboard could not be fetched, while the island says so.
    private(set) var pullFailure: ClipboardPullFailure? = nil

    /// The request for the phone's clipboard that is waiting for its answer.
    private struct Pull {
        let id: String
        /// The app to paste into; nil when the text is only to be copied.
        let target: pid_t?
    }
    @ObservationIgnored private var pull: Pull?
    var pullID: String? { pull?.id }
    /// The phone needs at most two seconds (see ClipboardReader on Android).
    @ObservationIgnored var pullTimeout: Duration = .seconds(4)
    @ObservationIgnored var paster: any Pasting = SystemPaster()

    private let clipboardMonitor: ClipboardMonitor
    private weak var connectionService: ConnectionService?

    init(clipboardMonitor: ClipboardMonitor = ClipboardMonitor()) {
        self.clipboardMonitor = clipboardMonitor
    }

    func configure(connectionService: ConnectionService) {
        // Follows which browser is in use, so a link from the phone opens there.
        BrowserPicker.shared.startTracking()
        self.connectionService = connectionService
    }

    func startMonitoring() {
        // Demo mode never reads this Mac's clipboard.
        guard !DemoMode.isEnabled else { return }
        // A history row clicked goes back on the pasteboard the ordinary way:
        // the monitor sees the change and sends it to the phone.
        ClipboardHistory.shared.writer = { payload in
            let pasteboard = NSPasteboard.general
            pasteboard.clearContents()
            switch payload {
            case .text(let text): pasteboard.setString(text, forType: .string)
            case .image(let data): pasteboard.setData(data, forType: .png)
            }
        }
        clipboardMonitor.onChange = { [weak self] content in
            Task { @MainActor in
                self?.handleClipboardChange(content)
            }
        }
        clipboardMonitor.start()
    }

    func stopMonitoring() {
        clipboardMonitor.stop()
    }

    func sendCurrentClipboard() {
        guard let connectionService, connectionService.isConnected else { return }
        guard let text = NSPasteboard.general.string(forType: .string) else { return }

        let identity: DeviceIdentity
        do {
            identity = try connectionService.keyManager.getOrCreateIdentity()
        } catch {
            return
        }

        let message = Message.clipboardUpdate(
            sourceId: identity.deviceId,
            contentType: .plainText,
            data: text
        )

        lastSyncedText = String(text.prefix(200))
        Task {
            try? await connectionService.broadcast(message)
        }
    }

    // MARK: - From the phone, on request

    /// Asks the phone for its clipboard. With `pasting` the text also goes into
    /// the app in front, where macOS lets AirBridge type; otherwise it is
    /// copied and the island shows it.
    func pullFromPhone(pasting: Bool) {
        guard pull == nil else { return }
        guard let connectionService, connectionService.isConnected else { return showPullFailure(.notConnected) }
        // A second try: what went wrong the first time is no longer news.
        if pullFailure != nil {
            dismissIncomingPreview()
            TransferPopup.shared.hideIfIdle()
        }
        let request = Pull(id: UUID().uuidString, target: pasting ? paster.target : nil)
        pull = request
        Task {
            try? await connectionService.sendToActive(.clipboardRequest(requestId: request.id))
            // Also covers a phone whose AirBridge is too old to answer.
            try? await Task.sleep(for: pullTimeout)
            guard pull?.id == request.id else { return }
            pull = nil
            showPullFailure(.noAnswer)
        }
    }

    private func handlePulledClipboard(id: String, status: String, text: String?, sensitive: Bool) {
        // Too late, or asked for by nobody: the pasteboard is left alone.
        guard let request = pull, request.id == id else { return }
        pull = nil
        guard status == "ok", let text else {
            Diag.log("Clipboard", "phone clipboard not available: \(status)")
            return showPullFailure(ClipboardPullFailure(status: status))
        }
        let content = ClipboardContent(contentType: .plainText, textData: text, imageData: nil)
        // A password is marked as one, so it stays out of every clipboard
        // history, AirBridge's own included, and is never shown.
        clipboardMonitor.setClipboard(content: content, concealed: sensitive)
        lastSyncedText = sensitive ? "" : String(text.prefix(Self.previewLimit))
        if !sensitive { Self.recordInHistory(content, origin: .phone) }

        let receipt: @MainActor () -> Void = { [weak self] in
            guard Self.receiptEnabled else { return }
            self?.showReceipt(preview: sensitive ? L10n.clipboardSensitive : Self.previewText(for: text),
                              url: sensitive ? nil : Self.detectURL(in: text))
        }
        guard let target = request.target else { return receipt() }
        Task {
            // The text turning up at the cursor is the confirmation.
            if await !paster.paste(into: target) { receipt() }
        }
    }

    private func showPullFailure(_ failure: ClipboardPullFailure) {
        dismissIncomingPreview()
        pullFailure = failure
        TransferPopup.shared.show()
        TransferPopup.shared.restartIdleAutoHide()
    }

    // MARK: - MessageHandler

    func handleMessage(_ message: Message) {
        if case .clipboardResponse(let id, let status, let text, let sensitive) = message {
            return handlePulledClipboard(id: id, status: status, text: text, sensitive: sensitive)
        }
        guard case .clipboardUpdate(_, let contentType, let data, let open) = message else { return }
        // A link shared to the Mac opens in the browser chosen by BrowserPicker
        // and leaves the pasteboard alone. Only a bare http(s) URL qualifies
        // (see `detectURL`); anything else asked to open is treated as an
        // ordinary clipboard sync, Open button included. No receipt: the page
        // coming to the front is the confirmation, and a popup would only cover it.
        if open, contentType == .plainText, let url = Self.detectURL(in: data) {
            if BrowserPicker.opensLinksByItself {
                BrowserPicker.shared.open(url)
            } else {
                holdOnIsland(url, text: data)
            }
            return
        }
        handleIncomingClipboard(contentType: contentType, data: data)
    }

    // MARK: - Incoming

    private func handleIncomingClipboard(contentType: ContentType, data: String) {
        let content: ClipboardContent
        let preview: String
        let url: URL?
        switch contentType {
        case .plainText, .html:
            content = ClipboardContent(contentType: contentType, textData: data, imageData: nil)
            lastSyncedText = String(data.prefix(Self.previewLimit))
            preview = Self.previewText(for: data)
            url = Self.detectURL(in: data)
        case .png:
            guard let imageData = Data(base64Encoded: data) else { return }
            content = ClipboardContent(contentType: contentType, textData: nil, imageData: imageData)
            lastSyncedText = "[Image]"
            preview = L10n.clipboardReceivedImage
            url = nil
        }
        clipboardMonitor.setClipboard(content: content)
        Self.recordInHistory(content, origin: .phone)

        // The clipboard itself always syncs — the preference only governs
        // whether that is announced.
        guard Self.receiptEnabled else { return }

        showReceipt(preview: preview, url: url)
    }

    /// A link that is not to open by itself: the island shows it with a Copy
    /// button, whatever the receipt setting says, or it would vanish unseen.
    /// The pasteboard is left alone; the history keeps the link for later.
    private func holdOnIsland(_ url: URL, text: String) {
        let link = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if ClipboardHistory.isEnabled {
            ClipboardHistory.shared.record(.text(link), origin: .phone, onPasteboard: false)
        }
        showReceipt(preview: Self.previewText(for: link), url: url, heldLink: link)
    }

    func showReceipt(preview: String, url: URL?, heldLink: String? = nil) {
        // The one before was just copied and is about to go: this one stays.
        if incomingLink == .copied { TransferPopup.shared.callOffPendingHide() }
        incomingPreview = preview
        incomingURL = url
        incomingLink = heldLink == nil ? .opens : .copies
        self.heldLink = heldLink
        pullFailure = nil
        // Surface the receipt in the transfer popup. The popup clears this
        // state again when it hides (see `TransferPopup.hide`), so the
        // countdown is the popup's — including the wait for the pointer.
        TransferPopup.shared.show()
        TransferPopup.shared.restartIdleAutoHide()
    }

    /// Called by the popup when it goes away, and by the "Open" action.
    func dismissIncomingPreview() {
        incomingPreview = nil
        incomingURL = nil
        incomingLink = .opens
        heldLink = nil
        pullFailure = nil
    }

    /// Puts the link waiting on the island on the pasteboard. It came from the
    /// phone, so it does not go back there.
    func copyIncomingLink() {
        guard incomingLink == .copies, let heldLink else { return }
        let content = ClipboardContent(contentType: .plainText, textData: heldLink, imageData: nil)
        clipboardMonitor.setClipboard(content: content)
        lastSyncedText = String(heldLink.prefix(Self.previewLimit))
        Self.recordInHistory(content, origin: .phone)
        incomingLink = .copied
        // Long enough to see the checkmark.
        TransferPopup.shared.hide(delay: 0.8, evenUnderPointer: true)
    }

    /// Open the received link in the browser in use and drop the receipt.
    func openIncomingURL() {
        guard let url = incomingURL else { return }
        BrowserPicker.shared.open(url)
        dismissIncomingPreview()
        TransferPopup.shared.hide(delay: 0)
    }

    /// Single-line, length-capped rendering of received text for the popup.
    static func previewText(for text: String) -> String {
        let collapsed = text
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "\n", with: " ")
        return String(collapsed.prefix(previewLimit))
    }

    /// Domain the link points at — the part that actually answers "where does
    /// this go?". `www.` is dropped (it carries no information), any other
    /// subdomain stays.
    static func linkHost(_ url: URL) -> String {
        let host = url.host ?? ""
        return host.hasPrefix("www.") ? String(host.dropFirst(4)) : host
    }

    /// Everything after the domain, rendered for a human rather than for a
    /// browser: percent-escapes resolved and query "+" shown as spaces.
    /// Nil for a bare domain, which has no detail worth a second line.
    static func linkDetail(_ url: URL) -> String? {
        var detail = url.path
        if let query = url.query {
            detail += "?" + query.replacingOccurrences(of: "+", with: " ")
        }
        if let fragment = url.fragment {
            detail += "#" + fragment
        }
        let readable = detail.removingPercentEncoding ?? detail
        guard readable != "/" , !readable.isEmpty else { return nil }
        return String(readable.prefix(previewLimit))
    }

    /// The received text as a web link, or nil when it is ordinary text.
    /// Content that merely *mentions* a link stays plain text — only content
    /// that IS a single http(s) URL gets the Open affordance.
    static func detectURL(in text: String) -> URL? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              !trimmed.contains(where: { $0.isWhitespace }),
              let url = URL(string: trimmed),
              let scheme = url.scheme?.lowercased(),
              scheme == "http" || scheme == "https",
              let host = url.host, !host.isEmpty
        else { return nil }
        return url
    }

    // MARK: - History

    private static func recordInHistory(_ content: ClipboardContent, origin: ClipboardHistory.Origin) {
        guard ClipboardHistory.isEnabled else { return }
        switch content.contentType {
        case .plainText, .html:
            guard let text = content.textData,
                  !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
            ClipboardHistory.shared.record(.text(text), origin: origin)
        case .png:
            guard let data = content.imageData else { return }
            ClipboardHistory.shared.record(.image(data), origin: origin)
        }
    }

    // MARK: - Outgoing

    private func handleClipboardChange(_ content: ClipboardContent) {
        Self.recordInHistory(content, origin: .mac)
        guard let connectionService, connectionService.isConnected else { return }

        let identity: DeviceIdentity
        do {
            identity = try connectionService.keyManager.getOrCreateIdentity()
        } catch {
            return
        }

        let dataString: String
        switch content.contentType {
        case .plainText, .html:
            guard let text = content.textData else { return }
            dataString = text
            lastSyncedText = String(text.prefix(200))
        case .png:
            guard let imageData = content.imageData else { return }
            dataString = imageData.base64EncodedString()
            lastSyncedText = "[Image]"
        }

        let message = Message.clipboardUpdate(
            sourceId: identity.deviceId,
            contentType: content.contentType,
            data: dataString
        )

        Task {
            try? await connectionService.broadcast(message)
        }
    }
}
