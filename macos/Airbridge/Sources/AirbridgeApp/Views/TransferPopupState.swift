import Foundation
import Protocol

enum TransferPopupState: Equatable {
    /// No transfer in progress. Popup is showing the drop-zone affordance
    /// (connected → "drop file here", disconnected → "no device paired").
    case idle(connected: Bool)
    case incoming(filename: String, sizeBytes: Int64)
    case waiting(filename: String)
    case transferring(filename: String, progress: Double, isReceiving: Bool)
    case complete(filename: String, isReceiving: Bool)
    case rejected(filename: String)
    /// The transfer ended abnormally: the peer disconnected, the offer wait
    /// timed out, or the upload stalled mid-stream.
    case failed(filename: String)
    /// Ask-first headphone-switch prompt: playback started on this Mac while
    /// the phone holds idle headphones, and the user hasn't confirmed yet.
    case headphonePrompt
    /// Clipboard content just arrived from the phone and was applied to the
    /// pasteboard. `isLink` drives the "Open" button for plain web links.
    /// `url` travels with the state (not read from the service) so the receipt
    /// held on screen while the island hides keeps its layout after the
    /// service has already dropped the link.
    case clipboardReceived(preview: String, url: URL?, link: IncomingLink)
    /// The phone's clipboard was asked for and could not be had.
    case clipboardFailed(ClipboardPullFailure)
    /// Something could not be sent to the phone at all.
    case notSent(SendProblem)
    /// A call is ringing on the phone: who is calling, and which of Answer /
    /// Decline the phone's call notification offers.
    case incomingCall(caller: String, canAnswer: Bool, canDecline: Bool)
    /// Answered from this Mac: the call goes on on the phone; the island
    /// shows how long it has lasted and can end it.
    case callInProgress(caller: String, startedAt: Date, headphonesMoved: Bool)
    /// This Mac asked the phone for a scan (`isScan`) or a photo and waits for it.
    case captureWaiting(isScan: Bool)
    /// A delivery, ride or timer just began on the phone. From here on the
    /// Live Activity in the menu bar (or AirBridge's menu) follows it.
    case liveUpdate(LiveUpdate)
    /// The file shelf: files waiting to go to the phone (see `ShelfStore`).
    case shelf

    /// States the popup may leave on its own: nothing is in flight, so the
    /// idle countdown (with its hover pause) applies. A clipboard receipt is a
    /// notice, not a job — it must never hold the island open. The shelf
    /// stays until closed: the user may be off fetching a file.
    var autoHides: Bool {
        switch self {
        case .idle, .clipboardReceived, .clipboardFailed, .notSent, .liveUpdate: return true
        default: return false
        }
    }

    var filename: String {
        switch self {
        case .idle, .headphonePrompt, .clipboardReceived, .clipboardFailed, .notSent, .incomingCall, .callInProgress, .captureWaiting, .liveUpdate, .shelf:
            return ""
        case .incoming(let f, _),
             .waiting(let f),
             .transferring(let f, _, _),
             .complete(let f, _),
             .rejected(let f),
             .failed(let f):
            return f
        }
    }
}
