import Foundation
import AppKit
import SwiftUI
import Protocol
import AirbridgeSecurity
import Networking

/// Handles file sending and receiving (both over HTTP), with progress tracking.
@Observable
@MainActor
final class FileTransferService: MessageHandler {

    // MARK: - Observable State

    private(set) var fileTransferProgress: Double = 0
    private(set) var fileTransferFileName: String = ""
    private(set) var isReceivingFile: Bool = false
    /// Where the last received file landed (Downloads or the requested folder),
    /// so the island can open it or reveal it right after "File received".
    private(set) var lastReceivedFileURL: URL?
    /// What last went either way, listed on Home.
    let recentFiles: RecentFiles
    private(set) var transferSpeed: Double = 0
    private(set) var transferEta: Int = 0
    private(set) var isWaitingForAccept: Bool = false
    /// A folder is being packed before it is offered to the phone. Counts as
    /// waiting too, so everything that leaves a wait alone leaves this alone.
    private(set) var isPacking = false
    /// Why something asked for outside the app could not be sent. A notice:
    /// the island drops it when it closes.
    private(set) var sendProblem: SendProblem?
    private(set) var isRejected: Bool = false
    /// A transfer ended abnormally (peer disconnected, timed out, or the
    /// upload stalled) — drives the island's transient failure state.
    private(set) var isFailed: Bool = false
    /// True between accepting an offer and the first byte of the upload
    /// landing. Without it the popup has nothing to show in that gap — the
    /// offer is gone and progress is still zero — so it fell through to the
    /// idle drop zone and flashed "Drop file here" at someone who had just
    /// accepted a file.
    private(set) var isAwaitingAcceptedTransfer = false
    /// Outgoing batch (several files under one offer): how many files it
    /// holds and which one is on the wire now (1-based). Zero outside a
    /// batch. The island shows "2 of 3" from these.
    private(set) var batchCount = 0
    private(set) var batchPosition = 0

    /// A scan or photo this Mac asked the phone for, until the file arrives
    /// or the phone reports the scanner closed. Drives the island's waiting state.
    struct PendingCapture: Equatable {
        enum Mode: String { case scan, photo }
        let requestId: String
        let mode: Mode
    }
    private(set) var pendingCapture: PendingCapture?
    /// The incoming upload answers a capture: once saved it goes on the pasteboard.
    @ObservationIgnored private var receivingCapture = false

    private(set) var incomingOfferTransferId: String? = nil
    private(set) var incomingOfferFileSize: Int64 = 0
    /// What the phone offers. Kept apart from `fileTransferFileName`, which a
    /// folder being packed meanwhile also writes.
    private(set) var incomingOfferName = ""
    var hasIncomingOffer: Bool { !pendingOffers.isEmpty }

    // MARK: - Private

    @ObservationIgnored private var transferStartTime: Date?
    /// Bytes of the file being received that were already here at
    /// `transferStartTime`: files arrive side by side, so the next one to take
    /// the island may be well under way.
    @ObservationIgnored private var receivedAtStart = 0
    @ObservationIgnored private weak var connectionService: ConnectionService?
    private enum SendItem {
        case single(URL, destinationDir: String?)
        /// Several files under one offer — only for phones that take batches.
        case batch([URL], destinationDir: String?)
        /// Holds folders, which are packed when their turn comes.
        case unpacked([URL], destinationDir: String?)
    }
    @ObservationIgnored private var packing: Task<Void, Never>?
    /// The folder each archive waiting to be sent was made of.
    @ObservationIgnored private var packedFolders: [URL: URL] = [:]
    @ObservationIgnored private var sendQueue: [SendItem] = []
    /// Fired when an upload to the phone has landed, with the folder it went
    /// to (nil = the phone's default download folder). The Files browser
    /// listens so the folder on screen refreshes by itself.
    @ObservationIgnored var onOutgoingTransferCompleted: ((String?) -> Void)?
    @ObservationIgnored private var isSendingFromQueue = false
    /// How the wait for an outgoing offer's answer ended. `.failed` covers
    /// everything that is not an explicit answer from the phone: the sender
    /// disconnecting, the last connection dropping, or the wait timing out.
    private enum OutgoingOfferResponse { case accepted, rejected, failed }
    @ObservationIgnored private var offerResponseStream: AsyncStream<OutgoingOfferResponse>.Continuation?
    /// transferId of the outgoing offer currently awaiting accept/reject, so
    /// `cancelPendingTransfer()` can tell the phone to drop its incoming-offer
    /// notification instead of leaving it to time out on its own.
    @ObservationIgnored private var pendingOutgoingTransferId: String? = nil
    /// connectionId of the device the pending outgoing offer targets, so a
    /// disconnect of THAT device (not any other phone) fails the wait.
    @ObservationIgnored private var pendingOutgoingConnectionId: String? = nil
    /// Wait-for-accept timeout for outgoing offers — mirrors the phone's own
    /// 60 s offer timeout. Internal so tests can shorten it.
    @ObservationIgnored var offerAcceptTimeout: TimeInterval = 60
    /// An accepted outgoing upload is considered dead after this long without
    /// a progress callback (the phone vanished between accepting and its GET,
    /// or mid-download). Internal so tests can shorten it.
    @ObservationIgnored var uploadStallTimeout: TimeInterval = 30
    /// Timestamp of the last outgoing-upload progress callback, watched by
    /// the stall watchdog in `sendSingleFile`.
    @ObservationIgnored private var lastOutgoingActivity = Date()
    /// All incoming offers awaiting one accept/reject (the phone can share many
    /// files at once — accept/reject must cover every offer, not just the last).
    /// Each offer remembers its originating connection so the accept/reject
    /// goes back to THAT phone, not to every connected device.
    ///
    /// Deliberately OBSERVED: `hasIncomingOffer` is derived from this array and
    /// is the first thing the popup reads, so while an offer is on screen it is
    /// the only dependency SwiftUI has recorded. Marking the array
    /// `@ObservationIgnored` meant answering the offer changed nothing the view
    /// was watching — the "Incoming file" pane stayed frozen until the hide
    /// timer fired, so rejecting looked like it did nothing at all.
    private var pendingOffers: [(transferId: String, fileSize: Int64, connectionId: String)] = []
    private var pendingOffersTotalSize: Int64 = 0
    /// "host|filename" of the upload that owns the transfer popup. With two
    /// phones uploading concurrently, only the owner drives the shared popup
    /// fields — the other transfer still lands on disk, just without fighting
    /// over the progress UI.
    @ObservationIgnored private var receivingOwnerKey: String? = nil
    /// transferIds we've already sent `.fileTransferAccept` for. `HttpUploadServer`
    /// has no per-transferId failure callback, so if the phone cancels AFTER
    /// acceptance (button, or a 60s-timeout race), `handleIncomingOfferCancelled`
    /// needs this set to know to reset the receive machine instead of treating
    /// the id as unknown (it's already been removed from `pendingOffers`).
    @ObservationIgnored private var acceptedIncomingTransferIds = Set<String>()
    /// Files asked for to be looked at: they go to the preview cache instead
    /// of Downloads, also when nobody waits for them any more.
    @ObservationIgnored private var pendingPreviews: [PendingPreview] = []

    private final class PendingPreview {
        let filename: String
        /// What the phone sends back with the file; nil for a gallery photo.
        let transferId: String?
        let cacheURL: URL
        /// Both nil once the preview was closed or given up on.
        var onProgress: ((Double) -> Void)?
        var completion: ((URL?) -> Void)?
        /// The last progress reported, for the stall watchdog.
        var lastActivity = Date()
        /// Silent for too long: should it still come, only its id tells it
        /// from another file of that name.
        var isStale = false
        var watchdog: Task<Void, Never>?

        init(filename: String, transferId: String?, cacheURL: URL,
             onProgress: @escaping (Double) -> Void, completion: @escaping (URL?) -> Void) {
            self.filename = filename
            self.transferId = transferId
            self.cacheURL = cacheURL
            self.onProgress = onProgress
            self.completion = completion
        }

        func finish(_ url: URL?) {
            let completion = completion
            self.completion = nil
            onProgress = nil
            completion?(url)
        }
    }

    /// The preview a file on its way in was asked for. By the id it was asked
    /// with; by name when the phone does not send one back.
    private func pendingPreview(_ filename: String, _ transferId: String?) -> PendingPreview? {
        if let transferId { return pendingPreviews.first { $0.transferId == transferId } }
        let named = pendingPreviews.filter { $0.filename == filename && !$0.isStale }
        return named.first { $0.transferId == nil } ?? named.first
    }

    /// The preview is over: arrived, aborted, stalled or never asked for.
    private func remove(_ preview: PendingPreview) {
        preview.watchdog?.cancel()
        pendingPreviews.removeAll { $0 === preview }
    }

    /// A pending preview download is abandoned (completion(nil)) after this
    /// long without progress. Internal so tests can shorten it.
    @ObservationIgnored var previewStallTimeout: TimeInterval = 30

    /// Counts the times something new took the island. A result (sent,
    /// received, rejected, failed) stays up for a moment and is then cleared;
    /// the count tells it whether the island is still its own by then.
    @ObservationIgnored private var islandClaim = 0
    /// How long the rejected state stays up. Internal so tests can shorten it.
    @ObservationIgnored var rejectedHold: TimeInterval = 2

    /// One sound for a series of received files. Internal so tests can listen.
    @ObservationIgnored lazy var receiveChime = ReceiveChime { [weak self] in self?.playReceiveSound() }

    /// The Mac asked the phone for files (gallery, file browser): they come
    /// without an offer, and count towards the same series.
    func expectFiles(_ count: Int) { receiveChime.expect(count) }

    /// Something new takes the island: the result still on it goes, and its
    /// pending hide and cleanup no longer count.
    private func claimIsland() {
        islandClaim += 1
        sendProblem = nil
        if isRejected || isFailed || fileTransferProgress >= 1 {
            isRejected = false
            isFailed = false
            fileTransferProgress = 0
            isReceivingFile = false
        }
        TransferPopup.shared.callOffPendingHide()
    }

    /// Clears a result once it has been seen, unless something newer took the
    /// island meanwhile. An offer or a wait that was there before the result
    /// keeps what it shows.
    private func clearResult(of claim: Int) {
        guard claim == islandClaim else { return }
        isRejected = false
        isFailed = false
        if fileTransferProgress >= 1 { fileTransferProgress = 0 }
        guard !hasIncomingOffer, !isWaitingForAccept else { return }
        fileTransferFileName = ""
        isReceivingFile = false
        // Another transfer is still running (an offer was rejected during it).
        guard fileTransferProgress == 0 else { return }
        isAwaitingAcceptedTransfer = false
        // Fresh speed/ETA baseline for the next receive.
        transferStartTime = nil
        transferSpeed = 0
        transferEta = 0
    }

    init(recentFiles: RecentFiles = RecentFiles()) {
        self.recentFiles = recentFiles
    }

    func configure(connectionService: ConnectionService) {
        self.connectionService = connectionService
        Task {
            await setupHttpCallbacks()
        }
    }

    // MARK: - MessageHandler

    func handleMessage(_ message: Message) {
        handleMessage(message, from: "")
    }

    func handleMessage(_ message: Message, from connectionId: String) {
        switch message {
        case .fileTransferOffer(let transferId, let filename, _, let fileSize, _, let captureId):
            handleIncomingOffer(transferId: transferId, filename: filename, fileSize: fileSize, connectionId: connectionId)
            // The scan or photo this Mac asked for: accept it without asking.
            if let captureId, captureId == pendingCapture?.requestId {
                pendingCapture = nil
                receivingCapture = true
                acceptIncomingOffer()
            }
        case .captureCancelled(let requestId):
            guard requestId == pendingCapture?.requestId else { return }
            pendingCapture = nil
            TransferPopup.shared.hide(delay: 0)
        case .fileTransferAccept:
            offerResponseStream?.yield(.accepted)
            offerResponseStream?.finish()
            offerResponseStream = nil
        case .fileTransferReject:
            offerResponseStream?.yield(.rejected)
            offerResponseStream?.finish()
            offerResponseStream = nil
        case .fileTransferCancel(let transferId):
            handleIncomingOfferCancelled(transferId: transferId)
        default:
            break
        }
    }

    // MARK: - Incoming Offer (file from phone)

    private func handleIncomingOffer(transferId: String, filename: String, fileSize: Int64, connectionId: String) {
        // No withAnimation here — TransferPopupView has .animation(value:
        // stateKind) which catches state changes and animates them. Wrapping
        // in withAnimation creates a competing transaction that conflicts.
        // Accumulate offers — the phone can share several files at once, each
        // arriving as its own offer within milliseconds.
        claimIsland()
        pendingOffers.append((transferId, fileSize, connectionId))
        pendingOffersTotalSize += fileSize
        incomingOfferTransferId = transferId
        incomingOfferFileSize = pendingOffersTotalSize
        incomingOfferName = pendingOffers.count > 1
            ? String(localized: "\(pendingOffers.count) files")
            : filename
        fileTransferFileName = incomingOfferName
        isReceivingFile = true
        isWaitingForAccept = false
        fileTransferProgress = 0
        TransferPopup.shared.show()
    }

    // MARK: - Capture (scan / photo with the phone)

    /// Asks the active phone to open its document scanner or camera. The
    /// result arrives as an ordinary file transfer, accepted automatically,
    /// saved like any received file and put on the pasteboard.
    func requestCapture(_ mode: PendingCapture.Mode) {
        guard let connectionService, connectionService.isConnected, connectionService.phoneCanCapture else { return }
        claimIsland()
        let capture = PendingCapture(requestId: UUID().uuidString, mode: mode)
        pendingCapture = capture
        TransferPopup.shared.show()
        Task {
            try? await connectionService.sendToActive(.captureRequest(requestId: capture.requestId, mode: mode.rawValue))
        }
    }

    /// Island ✕ while waiting: stop waiting. A result that still arrives is
    /// then offered like any other file.
    func cancelCapture() {
        pendingCapture = nil
        TransferPopup.shared.hide(delay: 0)
    }

    /// Received scan or photo → pasteboard, ready for ⌘V: the file itself, and
    /// for a photo the image too, so apps that take only images can paste it.
    private func copyCaptureToPasteboard(_ url: URL) {
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        var items: [NSPasteboardWriting] = [url as NSURL]
        if url.pathExtension.lowercased() != "pdf", let image = NSImage(contentsOf: url) {
            items.append(image)
        }
        pasteboard.writeObjects(items)
    }

    func acceptIncomingOffer() {
        let offers = pendingOffers
        pendingOffers = []
        pendingOffersTotalSize = 0
        incomingOfferTransferId = nil
        // Nothing to accept (e.g. the offer was cleared by a dropped connection)
        // — don't strand the popup on screen; just dismiss it.
        guard !offers.isEmpty else {
            TransferPopup.shared.hide(delay: 0)
            return
        }
        claimIsland()
        fileTransferFileName = incomingOfferName
        isReceivingFile = true
        isAwaitingAcceptedTransfer = true
        receiveChime.expect(offers.count)
        for offer in offers { acceptedIncomingTransferIds.insert(offer.transferId) }
        let connectionService = self.connectionService
        Task {
            for offer in offers {
                try? await connectionService?.sendTo(Message.fileTransferAccept(transferId: offer.transferId), connectionId: offer.connectionId)
            }
        }
        // Keep the popup visible — receive HTTP upload progress will replace it
    }

    /// The accepted upload has begun (or can no longer begin) — release the
    /// hold that keeps the island off the idle drop zone.
    func noteIncomingTransferStarted() {
        isAwaitingAcceptedTransfer = false
    }

    /// Seconds remaining, rounded UP: a transfer with a fraction of a second
    /// left has "1 s" left, not "0". Zero is reserved for "nothing left" and
    /// "no estimate" — the popup renders it as "calculating…", so truncating
    /// here used to blank the countdown exactly as a transfer finished.
    static func etaSeconds(remainingBytes: Int64, speed: Double) -> Int {
        guard speed > 0, remainingBytes > 0 else { return 0 }
        return Int((Double(remainingBytes) / speed).rounded(.up))
    }

    /// Whether enough time has passed to divide bytes by it. Kept low so a
    /// file that transfers in a few hundred milliseconds still gets an
    /// estimate instead of showing "calculating…" for its whole life.
    static func canEstimate(elapsed: TimeInterval) -> Bool { elapsed > 0.2 }

    func rejectIncomingOffer() {
        // Always dismiss locally, even if the offer state is already empty (a
        // dropped connection can clear it while the popup is still on screen).
        // The reject broadcast is best-effort over whatever connection exists.
        let offers = pendingOffers
        pendingOffers = []
        pendingOffersTotalSize = 0
        if !offers.isEmpty {
            let connectionService = self.connectionService
            Task {
                for offer in offers {
                    try? await connectionService?.sendTo(Message.fileTransferReject(transferId: offer.transferId), connectionId: offer.connectionId)
                }
            }
        }
        incomingOfferTransferId = nil
        claimIsland()
        isRejected = true
        let claim = islandClaim
        Task {
            // Keep the rejected state visible, then hide, unless the next
            // offer has already taken the island.
            try? await Task.sleep(for: .seconds(rejectedHold))
            guard claim == islandClaim else { return }
            TransferPopup.shared.hide(delay: 0)
            // Wait for hide animation + buffer so state reset happens AFTER
            // the window is fully orderOut'd — otherwise the idle "drop file
            // here" content flashes during the fade.
            try? await Task.sleep(nanoseconds: 800_000_000)
            clearResult(of: claim)
        }
    }

    /// The connection dropped while an incoming offer was awaiting accept/reject.
    /// The HTTP upload can't arrive over a dead session, so clear the offer and
    /// dismiss the popup instead of leaving it orphaned (the bug where "Reject"
    /// appeared to do nothing after the connection died).
    func connectionLost() {
        pendingCapture = nil
        receivingCapture = false
        // An outgoing offer can't be answered over a dead session either —
        // fail its wait instead of leaving the island stuck on "waiting".
        failPendingOutgoingWait()
        receiveChime.connectionLost()
        let wasReceiving = receivingOwnerKey != nil
        receivingOwnerKey = nil
        acceptedIncomingTransferIds.removeAll()
        // Released BEFORE the offer guard below: after an accept there is no
        // pending offer left, so an early return here would leave the island
        // waiting forever for an upload that can no longer arrive.
        isAwaitingAcceptedTransfer = false
        guard hasIncomingOffer || wasReceiving else { return }
        // A file cut off halfway would otherwise stay on the island. If it is
        // still arriving after all, its next progress brings the island back.
        if wasReceiving { fileTransferProgress = 0 }
        pendingOffers = []
        pendingOffersTotalSize = 0
        incomingOfferTransferId = nil
        isWaitingForAccept = false
        isRejected = false
        fileTransferFileName = ""
        isReceivingFile = false
        isAwaitingAcceptedTransfer = false
        TransferPopup.shared.hide(delay: 0)
    }

    /// One device (of possibly several) disconnected: drop only ITS pending
    /// offers. Offers and uploads from the remaining phones stay untouched.
    func deviceDisconnected(connectionId: String) {
        // If the disconnected device is the one our outgoing offer targets,
        // its answer can never arrive — fail the wait now.
        if connectionId == pendingOutgoingConnectionId {
            failPendingOutgoingWait()
        }
        let remaining = pendingOffers.filter { $0.connectionId != connectionId }
        guard remaining.count != pendingOffers.count else { return }
        pendingOffers = remaining
        pendingOffersTotalSize = remaining.reduce(0) { $0 + $1.fileSize }
        incomingOfferTransferId = remaining.last?.transferId
        incomingOfferFileSize = pendingOffersTotalSize
        if remaining.isEmpty {
            isWaitingForAccept = false
            isRejected = false
            fileTransferFileName = ""
            isReceivingFile = false
        isAwaitingAcceptedTransfer = false
            TransferPopup.shared.hide(delay: 0)
        }
    }

    /// The sender (phone) cancelled an offer before we accepted/rejected it —
    /// its 60s wait for our response ran out, or the user tapped cancel while
    /// waiting. Drop just that offer and, if none remain, dismiss the popup.
    /// Mirrors deviceDisconnected's partial-removal logic below.
    private func handleIncomingOfferCancelled(transferId: String) {
        if acceptedIncomingTransferIds.remove(transferId) != nil {
            // The phone cancelled after we already accepted — either the
            // Cancel button or the 60s-timeout race on its side. The offer is
            // no longer in `pendingOffers` (accept clears it), and
            // `HttpUploadServer` has no per-transferId failure callback, so
            // reset the receive machine directly instead of leaving the
            // popup stranded mid-progress.
            receivingOwnerKey = nil
            isReceivingFile = false
        isAwaitingAcceptedTransfer = false
            transferStartTime = nil
            transferSpeed = 0
            transferEta = 0
            fileTransferProgress = 0
            fileTransferFileName = ""
            TransferPopup.shared.hide(delay: 0)
            return
        }
        let remaining = pendingOffers.filter { $0.transferId != transferId }
        guard remaining.count != pendingOffers.count else { return } // unknown id — ignore
        pendingOffers = remaining
        pendingOffersTotalSize = remaining.reduce(0) { $0 + $1.fileSize }
        incomingOfferTransferId = remaining.last?.transferId
        incomingOfferFileSize = pendingOffersTotalSize
        if remaining.isEmpty {
            isWaitingForAccept = false
            isRejected = false
            fileTransferFileName = ""
            isReceivingFile = false
        isAwaitingAcceptedTransfer = false
            TransferPopup.shared.hide(delay: 0)
        }
    }

    // MARK: - Sending

    func sendFile(url: URL, destinationDir: String? = nil) {
        sendQueue.append(.single(url, destinationDir: destinationDir))
        processQueue()
    }

    /// Sends several files together. A phone that takes batch offers is asked
    /// once for all of them; an older phone gets one offer per file.
    func sendFiles(_ urls: [URL], destinationDir: String? = nil) {
        guard !urls.isEmpty else { return }
        if urls.count > 1, connectionService?.phoneTakesBatchOffers == true {
            sendQueue.append(.batch(urls, destinationDir: destinationDir))
        } else {
            for url in urls { sendQueue.append(.single(url, destinationDir: destinationDir)) }
        }
        processQueue()
    }

    /// Sends files as they are and every folder as one ZIP.
    func sendPacked(_ urls: [URL], destinationDir: String? = nil) {
        guard !urls.isEmpty else { return }
        guard connectionService?.isConnected == true else { return show(.notConnected) }
        guard urls.contains(where: FolderArchive.isFolder) else { return sendFiles(urls, destinationDir: destinationDir) }
        sendQueue.append(.unpacked(urls, destinationDir: destinationDir))
        processQueue()
    }

    private func packFolders(among urls: [URL], destinationDir: String?) {
        claimIsland()
        fileTransferProgress = 0
        isWaitingForAccept = true
        isPacking = true
        isReceivingFile = false
        isAwaitingAcceptedTransfer = false
        fileTransferFileName = urls.first(where: FolderArchive.isFolder)?.lastPathComponent ?? ""
        TransferPopup.shared.show()

        packing = Task {
            var ready: [URL] = []
            var problem: SendProblem?
            for url in urls where problem == nil && !Task.isCancelled {
                guard FolderArchive.isFolder(url) else { ready.append(url); continue }
                fileTransferFileName = url.lastPathComponent
                do {
                    let archive = try await FolderArchive.make(of: url)
                    packedFolders[archive] = url
                    ready.append(archive)
                } catch {
                    problem = .notPacked(folder: url.lastPathComponent)
                }
            }
            let cancelled = Task.isCancelled
            // The phone may have gone while a large folder was being packed.
            if problem == nil, connectionService?.isConnected != true { problem = .notConnected }

            // Before the state is reset, so the island leaves showing it.
            if cancelled { TransferPopup.shared.hide(delay: 0) }
            packing = nil
            isPacking = false
            isWaitingForAccept = false
            isSendingFromQueue = false
            if cancelled || problem != nil {
                discardArchives(ready)
                if !hasIncomingOffer { fileTransferFileName = "" }
                if !cancelled, let problem { show(problem) }
                processQueue()
            } else {
                // Next in line, ahead of what was added in the meantime.
                let later = sendQueue
                sendQueue = []
                sendFiles(ready, destinationDir: destinationDir)
                sendQueue += later
            }
        }
    }

    /// Lists a file the phone has taken. An archive is gone in a moment, so the
    /// folder it was made of stands for it.
    func noteSent(_ url: URL) {
        let size = (try? url.resourceValues(forKeys: [.fileSizeKey]))?.fileSize
        recentFiles.add(packedFolders[url] ?? url, size: size.map(Int64.init), fromPhone: false)
    }

    private func discardArchives(_ urls: [URL]) {
        for url in urls { packedFolders[url] = nil }
        FolderArchive.discard(urls)
    }

    private func show(_ problem: SendProblem) {
        sendProblem = problem
        TransferPopup.shared.show()
        TransferPopup.shared.restartIdleAutoHide()
    }

    /// Called by the island when it closes.
    func dismissSendProblem() { sendProblem = nil }

    /// Cancel a pending offer that's waiting for accept/reject.
    /// Triggers the same path as a rejection.
    func cancelPendingTransfer() {
        guard isWaitingForAccept else { return }
        if let packing { return packing.cancel() }
        if let transferId = pendingOutgoingTransferId {
            // Tell the phone to drop its incoming-offer notification instead
            // of leaving it to sit there until its own 60s timeout.
            let connectionService = self.connectionService
            Task { try? await connectionService?.sendToActive(Message.fileTransferCancel(transferId: transferId)) }
        }
        offerResponseStream?.yield(.rejected)
        offerResponseStream?.finish()
        offerResponseStream = nil
    }

    /// Ends the wait for an outgoing offer's answer with `.failed` (sender
    /// disconnected, all connections lost, or the wait timed out). No-op when
    /// nothing is being waited on.
    private func failPendingOutgoingWait() {
        offerResponseStream?.yield(.failed)
        offerResponseStream?.finish()
        offerResponseStream = nil
    }

    /// The user disconnected the phone: files still waiting their turn would
    /// each wait a minute for an answer that cannot come.
    func dropQueuedSends() {
        sendQueue.removeAll()
        packing?.cancel()
    }

    private func processQueue() {
        guard !isSendingFromQueue, !sendQueue.isEmpty else { return }
        isSendingFromQueue = true
        switch sendQueue.removeFirst() {
        case .single(let url, let destinationDir):
            sendSingleFile(url: url, destinationDir: destinationDir)
        case .batch(let urls, let destinationDir):
            sendBatch(urls: urls, destinationDir: destinationDir)
        case .unpacked(let urls, let destinationDir):
            packFolders(among: urls, destinationDir: destinationDir)
        }
    }

    /// Several files under one offer: the phone answers once (the answer
    /// carries `batchId`), then downloads the files one after another by their
    /// own transfer ids. Every file is registered with the HTTP server before
    /// the offer goes out, for the same reason as in `sendSingleFile`: the
    /// phone's GETs follow its accept immediately.
    private func sendBatch(urls: [URL], destinationDir: String?) {
        guard let connectionService else {
            isSendingFromQueue = false
            processQueue()
            return
        }
        struct Entry { let file: BatchFile; let url: URL; let offset: Int64 }
        var entries: [Entry] = []
        var offset: Int64 = 0
        for url in urls {
            let size: Int64 = (try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? Int64) ?? 0
            let file = BatchFile(transferId: UUID().uuidString, filename: url.lastPathComponent,
                                 mimeType: Self.mimeType(for: url), fileSize: size)
            entries.append(Entry(file: file, url: url, offset: offset))
            offset += size
        }
        let totalBytes = max(offset, 1)
        let batchId = UUID().uuidString
        let batchName = L10n.filesCount(entries.count)

        claimIsland()
        self.fileTransferFileName = batchName
        self.fileTransferProgress = 0
        self.batchCount = entries.count
        self.batchPosition = 0
        self.isWaitingForAccept = true
        self.isReceivingFile = false
        self.isAwaitingAcceptedTransfer = false
        self.pendingOutgoingTransferId = batchId
        self.pendingOutgoingConnectionId = connectionService.activeDevice?.connectionId
        TransferPopup.shared.show()

        // Installed synchronously, as in `sendSingleFile`.
        let stream = AsyncStream<OutgoingOfferResponse> { continuation in
            self.offerResponseStream = continuation
        }

        Task {
            var httpStreams: [AsyncStream<Bool>] = []
            var httpContinuations: [AsyncStream<Bool>.Continuation] = []
            for (index, entry) in entries.enumerated() {
                let (httpStream, httpContinuation) = AsyncStream<Bool>.makeStream()
                httpStreams.append(httpStream)
                httpContinuations.append(httpContinuation)
                let filename = entry.file.filename
                let onProgress: @Sendable (Int64, Int64) -> Void = { sent, _ in
                    Task { @MainActor in
                        self.lastOutgoingActivity = Date()
                        if self.batchPosition != index + 1 {
                            self.batchPosition = index + 1
                            self.fileTransferFileName = filename
                        }
                        let done = entry.offset + sent
                        self.fileTransferProgress = max(Double(done) / Double(totalBytes), 0.001)
                        if let start = self.transferStartTime {
                            let elapsed = Date().timeIntervalSince(start)
                            if Self.canEstimate(elapsed: elapsed) {
                                let speed = Double(done) / elapsed
                                self.transferSpeed = speed
                                self.transferEta = Self.etaSeconds(remainingBytes: totalBytes - done, speed: speed)
                            }
                        }
                    }
                }
                let onComplete: @Sendable (Bool) -> Void = { ok in
                    httpContinuation.yield(ok)
                    httpContinuation.finish()
                }
                await connectionService.httpServer.registerOutgoingFile(
                    transferId: entry.file.transferId,
                    fileURL: entry.url,
                    filename: filename,
                    mimeType: entry.file.mimeType,
                    onProgress: onProgress,
                    onComplete: onComplete
                )
            }
            let unregisterAll = {
                for entry in entries {
                    await connectionService.httpServer.unregisterOutgoingFile(transferId: entry.file.transferId)
                }
                for continuation in httpContinuations { continuation.finish() }
            }

            try? await connectionService.sendToActive(
                .fileBatchOffer(batchId: batchId, files: entries.map(\.file), destinationDir: destinationDir)
            )

            let offerTimeout = Task { @MainActor in
                try? await Task.sleep(nanoseconds: UInt64(self.offerAcceptTimeout * 1_000_000_000))
                guard !Task.isCancelled else { return }
                if let phone = self.pendingOutgoingConnectionId {
                    try? await connectionService.sendTo(
                        Message.fileTransferCancel(transferId: batchId), connectionId: phone
                    )
                }
                self.failPendingOutgoingWait()
            }
            var response = OutgoingOfferResponse.failed
            for await r in stream {
                response = r
                break
            }
            offerTimeout.cancel()

            guard response == .accepted else {
                await unregisterAll()
                self.isWaitingForAccept = false
                self.pendingOutgoingTransferId = nil
                self.pendingOutgoingConnectionId = nil
                if response == .rejected { self.isRejected = true } else { self.isFailed = true }
                TransferPopup.shared.hide(delay: 2.0)
                let claim = self.islandClaim
                try? await Task.sleep(nanoseconds: 2_800_000_000)
                self.finishBatch(claim, urls: urls)
                return
            }

            // Accepted: same hand-over into the transferring state as a single file.
            self.fileTransferProgress = 0.001
            self.isReceivingFile = false
            self.batchPosition = 1
            self.fileTransferFileName = entries[0].file.filename
            self.transferStartTime = Date()
            self.transferSpeed = 0
            self.transferEta = 0
            self.isWaitingForAccept = false
            self.pendingOutgoingTransferId = nil
            self.pendingOutgoingConnectionId = nil

            // The phone downloads in order; one stall watchdog covers the whole
            // batch and fails whichever file is being waited on.
            self.lastOutgoingActivity = Date()
            let stallTimeout = self.uploadStallTimeout
            let watchdog = Task { @MainActor in
                let interval = max(0.05, min(5, stallTimeout / 3))
                while !Task.isCancelled {
                    try? await Task.sleep(nanoseconds: UInt64(interval * 1_000_000_000))
                    guard !Task.isCancelled else { return }
                    if Date().timeIntervalSince(self.lastOutgoingActivity) > stallTimeout {
                        for continuation in httpContinuations {
                            continuation.yield(false)
                            continuation.finish()
                        }
                        return
                    }
                }
            }
            var success = true
            for (entry, httpStream) in zip(entries, httpStreams) {
                var ok = false
                for await result in httpStream {
                    ok = result
                    break
                }
                guard ok else { success = false; break }
                self.noteSent(entry.url)
                self.lastOutgoingActivity = Date()
            }
            watchdog.cancel()

            var claim = self.islandClaim
            if success {
                self.fileTransferProgress = 1.0
                self.fileTransferFileName = batchName
                self.onOutgoingTransferCompleted?(destinationDir)
                TransferPopup.shared.hide()
                // The island lands its result after the ring closes; the chime lands with it.
                try? await Task.sleep(for: TransferPopupView.landingHold)
                self.playReceiveSound()
                try? await Task.sleep(for: .seconds(3) - TransferPopupView.landingHold)
            } else {
                await unregisterAll()
                self.fileTransferProgress = 0
                self.fileTransferFileName = batchName
                self.isFailed = true
                claim = self.islandClaim
                TransferPopup.shared.hide(delay: 2.0)
                try? await Task.sleep(nanoseconds: 2_800_000_000)
            }
            self.finishBatch(claim, urls: urls)
        }
    }

    /// Resets the outgoing state after a batch and moves the queue on.
    private func finishBatch(_ claim: Int, urls: [URL]) {
        discardArchives(urls)
        clearResult(of: claim)
        batchCount = 0
        batchPosition = 0
        isSendingFromQueue = false
        processQueue()
    }

    private func sendSingleFile(url: URL, destinationDir: String?) {
        guard let connectionService else {
            isSendingFromQueue = false
            processQueue()
            return
        }

        let filename = url.lastPathComponent
        let mime = Self.mimeType(for: url)
        let fileSize: Int64 = (try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? Int64) ?? 0
        let transferId = UUID().uuidString

        // No withAnimation — view-side .animation(value: stateKind) handles
        // it. Wrapping here creates a competing transaction.
        claimIsland()
        self.fileTransferFileName = filename
        self.fileTransferProgress = 0
        self.isWaitingForAccept = true
        self.isReceivingFile = false
        self.isAwaitingAcceptedTransfer = false
        self.pendingOutgoingTransferId = transferId
        self.pendingOutgoingConnectionId = connectionService.activeDevice?.connectionId

        // Show the popup immediately in waiting state (idempotent — if the
        // user already opened it via Quick Drop, no new window is created)
        TransferPopup.shared.show()

        // Set up the response stream for the offer (accept/reject)
        // SYNCHRONOUSLY, before the async work below gets a chance to run —
        // a disconnect arriving in that window must find the continuation
        // already installed, or its `.failed` yield is lost and the wait
        // hangs forever.
        let stream = AsyncStream<OutgoingOfferResponse> { continuation in
            self.offerResponseStream = continuation
        }

        Task {
            // 1. Set up the HTTP completion stream (phone's GET finishes).
            let (httpStream, httpContinuation) = AsyncStream<Bool>.makeStream()

            // 2. Register the file with Mac's HttpUploadServer BEFORE sending
            //    the offer. CRITICAL: the phone immediately does a GET after
            //    sending back FileTransferAccept, so by the time the GET
            //    arrives on Mac's listener, the file MUST already be in
            //    `pendingOutgoingFiles`. Registering after accept creates a
            //    race where the GET hits 404 (we observed this in testing —
            //    "Unknown transferId" within ~80ms of Android's GET).
            let onProgress: @Sendable (Int64, Int64) -> Void = { sent, total in
                Task { @MainActor in
                    self.lastOutgoingActivity = Date()
                    let progress = total > 0 ? Double(sent) / Double(total) : 0
                    // Clamp away from 0 so the view state computation
                    // doesn't briefly return .idle between "waiting for
                    // accept" and the first progress tick.
                    self.fileTransferProgress = max(progress, 0.001)

                    if let start = self.transferStartTime {
                        let elapsed = Date().timeIntervalSince(start)
                        if Self.canEstimate(elapsed: elapsed) {
                            let speed = Double(sent) / elapsed
                            self.transferSpeed = speed
                            self.transferEta = Self.etaSeconds(
                                remainingBytes: total - sent, speed: speed
                            )
                        }
                    }
                }
            }
            let onComplete: @Sendable (Bool) -> Void = { ok in
                httpContinuation.yield(ok)
                httpContinuation.finish()
            }
            await connectionService.httpServer.registerOutgoingFile(
                transferId: transferId,
                fileURL: url,
                filename: filename,
                mimeType: mime,
                onProgress: onProgress,
                onComplete: onComplete
            )

            // 3. Send offer to the active device only (accept/reject below stay
            //    broadcast — those answer an offer a phone sent us, and must reach
            //    that phone regardless of which one is active).
            let offer = Message.fileTransferOffer(transferId: transferId, filename: filename, mimeType: mime, fileSize: fileSize, destinationDir: destinationDir)
            try? await connectionService.sendToActive(offer)

            // 4. Wait for accept/reject (non-blocking for MainActor). The
            //    phone answers within 60 s or never (it enforces the same
            //    timeout on its side) — a disconnected or unresponsive peer
            //    must not leave the island on "waiting" forever.
            let offerTimeout = Task { @MainActor in
                try? await Task.sleep(nanoseconds: UInt64(self.offerAcceptTimeout * 1_000_000_000))
                guard !Task.isCancelled else { return }
                // The file stops being served below, so withdraw the offer on
                // the phone too: its notification would otherwise stay up and
                // an Accept would only reach a 404.
                if let phone = self.pendingOutgoingConnectionId {
                    try? await connectionService.sendTo(
                        Message.fileTransferCancel(transferId: transferId), connectionId: phone
                    )
                }
                self.failPendingOutgoingWait()
            }
            // Stream finishing without a value (defensive) counts as failure.
            var response = OutgoingOfferResponse.failed
            for await r in stream {
                response = r
                break
            }
            offerTimeout.cancel()

            guard response == .accepted else {
                // Not sent — drop the pending outgoing file so a later GET
                // (e.g., a retrying stale client) can't accidentally pull it.
                await connectionService.httpServer.unregisterOutgoingFile(transferId: transferId)
                httpContinuation.finish()

                // Rejected/failed — let view-side animation handle the morph
                self.isWaitingForAccept = false
                self.pendingOutgoingTransferId = nil
                self.pendingOutgoingConnectionId = nil
                if response == .rejected {
                    self.isRejected = true
                } else {
                    self.isFailed = true
                }
                // Show rejection/failure for 2s then slide up. Hide animation
                // is 0.5s — total popup-visible time is 2.5s.
                TransferPopup.shared.hide(delay: 2.0)
                let claim = self.islandClaim
                // Wait UNTIL the hide animation has fully completed AND the
                // NSWindow has been orderOut'd before resetting state. If we
                // reset earlier, SwiftUI re-renders the fading-out window
                // with idle content and the user sees "drop file here" flash
                // across the dying popup.
                try? await Task.sleep(nanoseconds: 2_800_000_000)
                self.clearResult(of: claim)
                self.discardArchives([url])
                self.isSendingFromQueue = false
                self.processQueue()
                return
            }

            // 5. Accepted — switch directly into transferring state.
            // CRITICAL: set progress to a tiny non-zero value BEFORE
            // clearing isWaitingForAccept. Otherwise the state computation
            // briefly returns .idle (no waiting + no progress + nothing
            // else active) and the user sees "drop file here" flash before
            // the upload starts producing progress callbacks.
            self.fileTransferProgress = 0.001
            // A file that arrived during the wait left its own name here.
            self.fileTransferFileName = filename
            self.isReceivingFile = false
            self.transferStartTime = Date()
            self.transferSpeed = 0
            self.transferEta = 0
            self.isWaitingForAccept = false
            self.pendingOutgoingTransferId = nil
            self.pendingOutgoingConnectionId = nil

            // 6. Wait for phone's GET to finish streaming. Mac's
            //    HttpUploadServer fires onComplete via httpContinuation
            //    when the last chunk lands (or on any transport error).
            //    HttpUploadServer has no failure signal for a GET that never
            //    arrives (phone died right after accepting) — a stall
            //    watchdog fails the wait when progress stops for too long.
            self.lastOutgoingActivity = Date()
            let stallTimeout = self.uploadStallTimeout
            let watchdog = Task { @MainActor in
                let interval = max(0.05, min(5, stallTimeout / 3))
                while !Task.isCancelled {
                    try? await Task.sleep(nanoseconds: UInt64(interval * 1_000_000_000))
                    guard !Task.isCancelled else { return }
                    if Date().timeIntervalSince(self.lastOutgoingActivity) > stallTimeout {
                        httpContinuation.yield(false)
                        httpContinuation.finish()
                        return
                    }
                }
            }
            var success = false
            for await result in httpStream {
                success = result
                break
            }
            watchdog.cancel()

            var claim = self.islandClaim
            if success {
                self.noteSent(url)
                self.fileTransferProgress = 1.0
                self.onOutgoingTransferCompleted?(destinationDir)
                TransferPopup.shared.hide()
                // The island lands its result after the ring closes; the chime lands with it.
                try? await Task.sleep(for: TransferPopupView.landingHold)
                // More files are waiting their turn: one sound, after the last.
                if self.sendQueue.isEmpty { self.playReceiveSound() }
                try? await Task.sleep(for: .seconds(3) - TransferPopupView.landingHold)
            } else {
                // Transport error or stall — drop the registration so a late
                // GET can't fetch a transfer the UI already reported as
                // failed, then show the transient failure state.
                await connectionService.httpServer.unregisterOutgoingFile(transferId: transferId)
                self.fileTransferProgress = 0
                self.isFailed = true
                claim = self.islandClaim
                TransferPopup.shared.hide(delay: 2.0)
                // Same reset choreography as the rejected/failed offer branch.
                try? await Task.sleep(nanoseconds: 2_800_000_000)
            }

            self.clearResult(of: claim)
            self.discardArchives([url])
            self.isSendingFromQueue = false
            self.processQueue()
        }
    }

    // MARK: - HTTP Upload Callbacks

    private func setupHttpCallbacks() async {
        guard let connectionService else { return }

        // The server hands over a temp file URL (ownership included — we must
        // move or delete it). Streaming to disk on the server side keeps
        // multi-GB uploads out of RAM; here we only move files around.
        let onFileReceived: @Sendable (String, String, String, URL, String?, String, String?) -> Void = { [weak self] filename, _, _, tempURL, destinationDir, senderHost, transferId in
            Task { @MainActor in
                guard let self else {
                    try? FileManager.default.removeItem(at: tempURL)
                    return
                }
                // Only the popup-owning upload drives the shared progress
                // fields; a concurrent upload from another phone still gets
                // saved below, it just doesn't touch the UI state.
                let ownerKey = "\(senderHost)|\(filename)"
                // A preview has its own window and never touches the island.
                let preview = self.pendingPreview(filename, transferId)
                let isPreview = preview != nil
                var savedURL: URL?
                let ownsPopup = !isPreview && (self.receivingOwnerKey == nil || self.receivingOwnerKey == ownerKey)
                if self.receivingOwnerKey == nil, !isPreview {
                    // So small that no progress was reported: it takes the
                    // island over from the file before it here.
                    self.claimIsland()
                    self.fileTransferFileName = filename
                    self.isReceivingFile = true
                    self.isAwaitingAcceptedTransfer = false
                }
                if ownsPopup {
                    self.fileTransferProgress = 1.0
                }
                // Keep `isReceivingFile = true` until the whole complete
                // sequence has played. Flipping it false here made the popup
                // briefly compute `.transferring(isReceiving: false)` → flash
                // "Wysyłam 100%", then `.complete(isReceiving: false)` → wrong
                // "Plik wysłany!" text. It's reset at the end with everything
                // else instead.

                if let preview {
                    self.remove(preview)
                    do {
                        try FileManager.default.createDirectory(
                            at: preview.cacheURL.deletingLastPathComponent(),
                            withIntermediateDirectories: true)
                        if FileManager.default.fileExists(atPath: preview.cacheURL.path) {
                            try FileManager.default.removeItem(at: preview.cacheURL)
                        }
                        try FileManager.default.moveItem(at: tempURL, to: preview.cacheURL)
                        // Closed meanwhile: it is kept for the next look, quietly.
                        if preview.completion != nil { self.playReceiveSound() }
                        preview.finish(preview.cacheURL)
                    } catch {
                        #if DEBUG
                        print("[FileTransferService] preview cache save failed: \(error)")
                        #endif
                        try? FileManager.default.removeItem(at: tempURL)
                        preview.finish(nil)
                    }
                } else if let rel = destinationDir,
                          let targetDir = MacFilesProvider().resolve(rel),
                          (try? targetDir.checkResourceIsReachable()) == true,
                          let safeDest = Self.uniqueDestination(in: targetDir, filename: filename) {
                    do {
                        try FileManager.default.moveItem(at: tempURL, to: safeDest)
                        savedURL = safeDest
                    } catch {
                        #if DEBUG
                        print("[FileTransferService] X-Destination-Dir save failed: \(error); falling back to Downloads")
                        #endif
                        // Move to custom dir failed — fall back to Downloads rather than silently deleting.
                        do {
                            savedURL = try self.saveToDownloads(filename: filename, movingFrom: tempURL)
                        } catch {
                            #if DEBUG
                            print("[FileTransferService] Downloads fallback also failed: \(error)")
                            #endif
                            try? FileManager.default.removeItem(at: tempURL)
                        }
                    }
                } else {
                    do {
                        savedURL = try self.saveToDownloads(filename: filename, movingFrom: tempURL)
                    } catch {
                        #if DEBUG
                        print("[FileTransferService] HTTP file save failed: \(error)")
                        #endif
                        try? FileManager.default.removeItem(at: tempURL)
                    }
                }

                if let savedURL {
                    self.recentFiles.add(savedURL, fromPhone: true)
                    if ownsPopup { self.lastReceivedFileURL = savedURL }
                }
                if !isPreview { self.receiveChime.settled(ownerKey, saved: savedURL != nil) }

                guard ownsPopup else { return }
                if self.receivingCapture {
                    self.receivingCapture = false
                    if let url = self.lastReceivedFileURL { self.copyCaptureToPasteboard(url) }
                }
                self.receivingOwnerKey = nil
                // Best-effort: this callback isn't keyed by transferId, so a
                // completed receive clears the whole accepted-set rather than
                // just its own entry — a stray late cancel for an id from an
                // already-finished multi-file batch is harmless (fresh UUID
                // per offer, so it can never collide with a live transfer).
                self.acceptedIncomingTransferIds.removeAll()
                await self.showReceiveResult()
            }
        }

        let onProgress: @Sendable (String, Int, Int, String, String?) -> Void = { [weak self] filename, bytesReceived, totalBytes, senderHost, transferId in
            Task { @MainActor in
                guard let self else { return }
                self.receiveProgressed(filename: filename, bytesReceived: bytesReceived, totalBytes: totalBytes, senderHost: senderHost, transferId: transferId)
            }
        }

        await connectionService.httpServer.setCallbacks(onFileReceived: onFileReceived, onProgress: onProgress)

        // The phone's HTTP upload was torn down mid-stream (connection error,
        // or the peer closing early) — HttpUploadServer has no transferId to
        // give us here, so correlate by the same "host|filename" owner key
        // the progress/completion callbacks use, and only reset state if this
        // upload actually owns the popup.
        connectionService.httpServer.onUploadAborted = { [weak self] filename, senderHost, transferId in
            Task { @MainActor in
                guard let self else { return }
                // A preview download never claims the popup (its progress is
                // routed to the preview window, see onProgress above), so its
                // abort is handled separately — otherwise the owner-key guard
                // below skips it and the preview spinner waits forever.
                if let preview = self.pendingPreview(filename, transferId) {
                    self.remove(preview)
                    preview.finish(nil)
                    return
                }
                let ownerKey = "\(senderHost)|\(filename)"
                self.receiveChime.settled(ownerKey, saved: false)
                // nil owner + isReceivingFile covers aborts that land before
                // the first progress callback claimed the popup — the accept
                // flow already flipped isReceivingFile on, and it must not
                // stay stuck behind an owner key nobody ever set.
                let ownsPopup = self.receivingOwnerKey == ownerKey
                    || (self.receivingOwnerKey == nil && self.isReceivingFile
                        && !self.hasIncomingOffer && self.fileTransferProgress < 1)
                guard ownsPopup else { return }
                self.receivingOwnerKey = nil
                self.isReceivingFile = false
                self.isAwaitingAcceptedTransfer = false
                self.transferStartTime = nil
                self.transferSpeed = 0
                self.transferEta = 0
                self.fileTransferProgress = 0
                self.fileTransferFileName = ""
                TransferPopup.shared.hide(delay: 0)
            }
        }
    }

    /// Progress of a file on its way in.
    func receiveProgressed(filename: String, bytesReceived: Int, totalBytes: Int, senderHost: String, transferId: String? = nil) {
        let progress = totalBytes > 0 ? Double(bytesReceived) / Double(totalBytes) : 0

        // Transfer-podgląd: postęp ląduje w oknie podglądu, BEZ globalnego popovera.
        if let preview = pendingPreview(filename, transferId) {
            preview.lastActivity = Date()
            preview.onProgress?(progress)
            return
        }

        // First upload to report progress claims the popup; a
        // concurrent upload from another phone runs headless until
        // the owner finishes.
        let ownerKey = "\(senderHost)|\(filename)"
        receiveChime.progressed(ownerKey)
        var followsResult = false
        if self.receivingOwnerKey == nil {
            self.receivingOwnerKey = ownerKey
            followsResult = fileTransferProgress >= 1
            claimIsland()
            // Its own speed and time left, not counted from the file before it.
            transferStartTime = nil
            transferSpeed = 0
            transferEta = 0
        }
        guard self.receivingOwnerKey == ownerKey else { return }

        self.fileTransferFileName = filename
        // Clamp away from 0: the first tick can report zero bytes, and
        // with the accept hold released below that computed to .idle
        // for one frame — the island shrank to the drop zone and
        // sprang back on the next tick.
        self.fileTransferProgress = max(progress, 0.001)
        self.isAwaitingAcceptedTransfer = false

        if !self.isReceivingFile {
            self.isReceivingFile = true
            // Closed by hand while several files arrive: it stays closed.
            if !(followsResult && TransferPopup.shared.wasDismissed) { TransferPopup.shared.show() }
        }
        // Set on the first progress tick, NOT inside the branch above:
        // the accept flow already flips isReceivingFile before any byte
        // arrives, which used to leave startTime forever nil — so speed
        // and ETA were never computed ("Remaining: calculating…").
        if self.transferStartTime == nil {
            self.transferStartTime = Date()
            self.receivedAtStart = bytesReceived
        }

        if let start = self.transferStartTime {
            let elapsed = Date().timeIntervalSince(start)
            if Self.canEstimate(elapsed: elapsed) {
                let speed = Double(max(bytesReceived - receivedAtStart, 0)) / elapsed
                self.transferSpeed = speed
                self.transferEta = Self.etaSeconds(
                    remainingBytes: Int64(totalBytes - bytesReceived), speed: speed
                )
            }
        }
    }

    /// A received file stays on the island for a moment, then both are cleared.
    private func showReceiveResult() async {
        // Long enough to reach the Open button; the island leaves on its own after.
        let hold = IslandSettings.shared.displayTime
        TransferPopup.shared.hide(delay: hold)
        let claim = islandClaim
        try? await Task.sleep(for: .seconds(hold + 0.5))
        clearResult(of: claim)
    }

    // MARK: - Preview

    /// Saves the file to `cacheURL` instead of Downloads when it arrives and
    /// calls `completion` (nil = it did not). `transferId` is what the phone
    /// was asked with.
    func requestPreview(filename: String, transferId: String? = nil, saveTo cacheURL: URL,
                        onProgress: @escaping (Double) -> Void,
                        completion: @escaping (URL?) -> Void) {
        // Two files of one name and no id cannot be told apart.
        if transferId == nil, let same = pendingPreviews.first(where: { $0.filename == filename && $0.transferId == nil }) {
            remove(same)
            same.finish(nil)
        }
        let request = PendingPreview(filename: filename, transferId: transferId, cacheURL: cacheURL,
                                     onProgress: onProgress, completion: completion)
        pendingPreviews.append(request)
        // The phone may never start the upload (dropped mid-request) and
        // HttpUploadServer only reports aborts of uploads that already
        // delivered bytes — a stall watchdog covers the silent cases so the
        // preview spinner cannot wait forever.
        let stallTimeout = previewStallTimeout
        request.watchdog = Task { @MainActor [weak self, weak request] in
            let interval = max(0.05, min(5, stallTimeout / 3))
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: UInt64(interval * 1_000_000_000))
                guard !Task.isCancelled, let self, let request else { return }
                guard Date().timeIntervalSince(request.lastActivity) > stallTimeout else { continue }
                // Kept by its id: a large file the phone took long to start on
                // still belongs here, not among the received files.
                request.isStale = true
                if request.transferId == nil { self.remove(request) }
                request.finish(nil)
                return
            }
        }
    }

    /// Waits again for a file that was closed while still on its way. False
    /// when it is not, and has to be asked for.
    func resumePreview(saveTo cacheURL: URL, onProgress: @escaping (Double) -> Void,
                       completion: @escaping (URL?) -> Void) -> Bool {
        guard let request = pendingPreviews.first(where: { $0.cacheURL == cacheURL && !$0.isStale }) else { return false }
        request.onProgress = onProgress
        request.completion = completion
        return true
    }

    /// The preview was closed before its file came. The phone goes on sending
    /// it, so it is still expected, for the cache.
    func abandonPreview(saveTo cacheURL: URL) {
        for request in pendingPreviews where request.cacheURL == cacheURL {
            request.onProgress = nil
            request.completion = nil
        }
    }

    /// The phone could not be asked for it: nothing is coming.
    func cancelPreview(saveTo cacheURL: URL) {
        for request in pendingPreviews where request.cacheURL == cacheURL && !request.isStale { remove(request) }
    }

    /// Kopiuje już pobrany plik (np. z cache podglądu) do Downloads — bez ponownego transferu.
    @discardableResult
    func saveToDownloads(fileAt sourceURL: URL, filename: String) -> URL? {
        do {
            let fileURL = try downloadsDestination(filename: filename)
            // Copy on the filesystem — never pull the file through RAM.
            try FileManager.default.copyItem(at: sourceURL, to: fileURL)
            playReceiveSound()
            return fileURL
        } catch {
            return nil
        }
    }

    // MARK: - Opening what arrived

    func openLastReceivedFile() {
        guard let url = lastReceivedFileURL else { return }
        Self.open(url)
    }

    /// Opens the file with its default app, or shows it in Finder when nothing
    /// on this Mac claims the type.
    static func open(_ url: URL) {
        guard FileManager.default.fileExists(atPath: url.path) else { return }
        let canOpen = NSWorkspace.shared.urlForApplication(toOpen: url) != nil
        if canOpen {
            NSWorkspace.shared.open(url)
        } else {
            NSWorkspace.shared.activateFileViewerSelecting([url])
        }
    }

    /// The folder the last received file landed in, opened in Finder with
    /// the file selected (no app opens the file itself).
    func revealLastReceivedFile() {
        guard let url = lastReceivedFileURL,
              FileManager.default.fileExists(atPath: url.path) else { return }
        NSWorkspace.shared.activateFileViewerSelecting([url])
    }

    // MARK: - File Saving

    /// In the home folder: macOS asks for access to Downloads, not to this.
    nonisolated static let defaultDownloadFolder = "~/AirBridge"

    /// The folder set in Settings, or the default one.
    nonisolated static func downloadFolder(_ defaults: UserDefaults = .standard) -> URL {
        let path = defaults.string(forKey: "downloadFolder") ?? defaultDownloadFolder
        return URL(fileURLWithPath: NSString(string: path).expandingTildeInPath)
    }

    /// A free name in the folder for received files, which is created if
    /// needed. A file already there is never replaced.
    private func downloadsDestination(filename: String) throws -> URL {
        let downloadsURL = Self.downloadFolder()
        try FileManager.default.createDirectory(at: downloadsURL, withIntermediateDirectories: true)
        // Filename comes from the network — sanitize against path traversal.
        guard let fileURL = Self.uniqueDestination(in: downloadsURL, filename: filename) else {
            throw CocoaError(.fileWriteInvalidFileName)
        }
        return fileURL
    }

    /// Moves an already-downloaded temp file into Downloads (no RAM round-trip).
    private func saveToDownloads(filename: String, movingFrom tempURL: URL) throws -> URL {
        let fileURL = try downloadsDestination(filename: filename)
        try FileManager.default.moveItem(at: tempURL, to: fileURL)
        return fileURL
    }

    /// Returns a non-colliding destination URL inside `dir` for `filename`,
    /// or `nil` when `filename` cannot be safely resolved inside `dir`
    /// (e.g. a path-traversal attempt like `"../../evil.sh"`).
    ///
    /// The sanitized leaf name is used for the dedup loop — only the last
    /// path component of the network-supplied name is ever written under `dir`.
    /// If `filename` already exists, appends " (n)" before the extension
    /// (e.g. "photo.jpg" → "photo (2).jpg") — mirrors Android's dedupedName.
    static func uniqueDestination(in dir: URL, filename: String) -> URL? {
        // Sanitize against path traversal: reduce to leaf, verify containment.
        guard let safeName = SafeFileName.sanitize(filename),
              SafeFileName.resolvedURL(in: dir, filename: safeName) != nil else {
            return nil
        }
        let base = (safeName as NSString).deletingPathExtension
        let ext = (safeName as NSString).pathExtension
        var candidate = dir.appendingPathComponent(safeName)
        var counter = 2
        while FileManager.default.fileExists(atPath: candidate.path) {
            let newName = ext.isEmpty ? "\(base) (\(counter))" : "\(base) (\(counter)).\(ext)"
            candidate = dir.appendingPathComponent(newName)
            counter += 1
        }
        return candidate
    }

    private func playReceiveSound() {
        guard UserDefaults.standard.bool(forKey: "playSound") else { return }
        if let url = AppResources.bundle.url(forResource: "airdrop", withExtension: "mp3") {
            let sound = NSSound(contentsOf: url, byReference: true)
            sound?.play()
        }
    }

    // MARK: - MIME Type

    static func mimeType(for url: URL) -> String {
        switch url.pathExtension.lowercased() {
        case "jpg", "jpeg": return "image/jpeg"
        case "png": return "image/png"
        case "gif": return "image/gif"
        case "pdf": return "application/pdf"
        case "txt": return "text/plain"
        case "html", "htm": return "text/html"
        case "json": return "application/json"
        case "zip": return "application/zip"
        case "mp4": return "video/mp4"
        case "mp3": return "audio/mpeg"
        case "doc", "docx": return "application/msword"
        default: return "application/octet-stream"
        }
    }
}


#if DEBUG
// Debug-only island states without a phone (IslandDebugRecorder "sim:…"):
// "transfer" runs a 1.6 s fake send to completion, "failed" shows the
// broken-off state. Same properties the real paths set.
extension FileTransferService {
    func debugSimulate(_ kind: String) {
        if ["transfer", "send", "receive", "demo", "failed"].contains(kind) {
            TransferPopup.shared.show()
            fileTransferFileName = "Zdjęcie 2026-11-28.heic"
            isReceivingFile = false
        }
        switch kind {
        case "idle":
            TransferPopup.shared.show()
        case "offline":
            connectionService?.debugDisconnectAll()
            TransferPopup.shared.show()
        case _ where kind.hasPrefix("offer:"):
            handleMessage(.fileTransferOffer(transferId: kind, filename: String(kind.dropFirst(6)), mimeType: "image/heic", fileSize: 4_812_000, destinationDir: nil), from: "sim")
        case "batch":
            // The longest caption the lane can get.
            TransferPopup.shared.show()
            fileTransferFileName = "Lisbon Weekend Final Cut 2026.mov"
            isReceivingFile = false
            batchCount = 12
            batchPosition = 10
            transferEta = 95
            fileTransferProgress = 0.64
        case _ where kind.hasPrefix("pull:"):
            TransferPopup.shared.show(preview: .clipboardFailed(ClipboardPullFailure(status: String(kind.dropFirst(5)))))
        case "not-connected": show(.notConnected)
        case "not-packed": show(.notPacked(folder: "Lisbon Weekend"))
        case "packing":
            TransferPopup.shared.show()
            fileTransferFileName = "Lisbon Weekend"
            isPacking = true
            isWaitingForAccept = true
        case "waiting":
            TransferPopup.shared.show()
            fileTransferFileName = "Lisbon Weekend Final Cut 2026.mov"
            isWaitingForAccept = true
        case "capture":
            TransferPopup.shared.show()
            pendingCapture = PendingCapture(requestId: "sim", mode: .scan)
        case "headphones":
            connectionService?.headphonePromptVisible = true
            TransferPopup.shared.show()
        case "ringing":
            connectionService?.incomingCall = .init(callId: "sim", caller: "Aleksandra Nowakowska", canAnswer: true, canDecline: true, connectionId: "sim")
            TransferPopup.shared.show()
        case "call":
            connectionService?.incomingCall = nil
            connectionService?.activeCall = .init(callId: "sim", caller: "Aleksandra Nowakowska", connectionId: "sim", startedAt: Date(), headphonesMoved: true)
            TransferPopup.shared.show()
        case "reset":
            connectionService?.headphonePromptVisible = false
            connectionService?.incomingCall = nil
            connectionService?.activeCall = nil
            pendingCapture = nil
            isPacking = false
            isWaitingForAccept = false
            isReceivingFile = false
            batchCount = 0
            batchPosition = 0
            transferEta = 0
            fileTransferProgress = 0
        case "transfer":
            Task { @MainActor in
                for step in 1...40 {
                    fileTransferProgress = Double(step) / 40
                    try? await Task.sleep(for: .milliseconds(40))
                }
                try? await Task.sleep(for: .seconds(2))
                fileTransferProgress = 0
                TransferPopup.shared.hide(delay: 0)
            }
        case "send":
            // Mirrors sendFile: waiting for the phone, accept (progress set
            // before clearing the wait), upload, then the real completion path.
            fileTransferProgress = 0
            isWaitingForAccept = true
            Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(1500))
                fileTransferProgress = 0.001
                isWaitingForAccept = false
                for step in 1...40 {
                    try? await Task.sleep(for: .milliseconds(40))
                    fileTransferProgress = Double(step) / 40
                }
                TransferPopup.shared.hide()
                try? await Task.sleep(for: .seconds(3))
                fileTransferProgress = 0
            }
        case "receive":
            // Idle → transferring (receiving) → complete with Show in Finder and Open.
            isReceivingFile = true
            let sample = FileManager.default.temporaryDirectory.appendingPathComponent(fileTransferFileName)
            FileManager.default.createFile(atPath: sample.path, contents: Data())
            lastReceivedFileURL = sample
            Task { @MainActor in
                for step in 1...40 {
                    try? await Task.sleep(for: .milliseconds(40))
                    fileTransferProgress = Double(step) / 40
                }
                TransferPopup.shared.hide()
                try? await Task.sleep(for: .seconds(3))
                fileTransferProgress = 0
                isReceivingFile = false
            }
        case "demo":
            // A still frame of a transfer to the phone, for demo screenshots.
            fileTransferFileName = "Lisbon Weekend.mov"
            fileTransferProgress = 0.64
            transferSpeed = 42_000_000
            transferEta = 9
            Task { @MainActor in
                try? await Task.sleep(for: .seconds(8))
                fileTransferProgress = 0
                transferSpeed = 0
                transferEta = 0
                TransferPopup.shared.hide(delay: 0)
            }
        case "arrive1", "arrive2":
            // The real receive path, less the network: the file is complete.
            receiveProgressed(filename: kind, bytesReceived: 100, totalBytes: 100, senderHost: "sim")
            receivingOwnerKey = nil
            Task { await showReceiveResult() }
        case "tick1", "tick2":
            receiveProgressed(filename: kind == "tick1" ? "arrive1" : "arrive2", bytesReceived: 30, totalBytes: 100, senderHost: "sim")
        case "offer1", "offer2":
            handleMessage(.fileTransferOffer(transferId: kind, filename: kind, mimeType: "image/heic", fileSize: 1234, destinationDir: nil), from: "sim")
        case "accept":
            acceptIncomingOffer()
        case "reject":
            rejectIncomingOffer()
        case "failed":
            isFailed = true
            Task { @MainActor in
                try? await Task.sleep(for: .seconds(2.5))
                isFailed = false
                TransferPopup.shared.hide(delay: 0)
            }
        default:
            break
        }
    }
}
#endif
