import Foundation
import Network
// SecIdentity is immutable and thread-safe but not marked Sendable in the SDK;
// @preconcurrency downgrades the (false-positive) actor-crossing diagnostics.
@preconcurrency import Security
import Networking
import Mirror
import CoreMedia
import CoreGraphics
import Observation

/// Per-mode mirror quality. Each mirror mode keeps its own settings.
public struct MirrorQuality: Sendable, Equatable {
    public var fps: Int
    public var bitrateBps: Int
    public var bitrateAuto: Bool
    /// Only meaningful for the forward (phone -> Mac) mode.
    public var resolutionScale: Double
    /// H.265/HEVC instead of H.264: a better picture at the same bitrate. A
    /// phone without a hardware HEVC encoder sends H.264 all the same.
    public var useHEVC: Bool
    public init(fps: Int, bitrateBps: Int, bitrateAuto: Bool, resolutionScale: Double, useHEVC: Bool = true) {
        self.fps = fps; self.bitrateBps = bitrateBps
        self.bitrateAuto = bitrateAuto; self.resolutionScale = resolutionScale
        self.useHEVC = useHEVC
    }
}

/// The three independent mirror modes, each with its own `MirrorQuality`.
public enum MirrorSlot: Int, CaseIterable, Sendable {
    case forward = 0         // phone -> Mac
    case reverseMirror = 1   // Mac main screen -> phone
    case reverseVirtual = 2  // virtual display -> phone
}

// Swift 6 strict concurrency: CMSampleBuffer's Sendable conformance is unavailable on macOS.
// Box it so it can cross actor/Task boundaries safely (all actual usage is @MainActor).
private struct UncheckedSampleBuffer: @unchecked Sendable {
    let value: CMSampleBuffer
}

@Observable @MainActor
public final class MirrorService {
    static let defaultQuality = MirrorQuality(fps: 60, bitrateBps: 20_000_000, bitrateAuto: true, resolutionScale: 1.0)

    public private(set) var isStreaming: Bool = false
    /// The mode in which this Mac's screen is on the phone now, nil when it is not.
    public private(set) var reverseSlot: MirrorSlot?
    /// True while we're sending OUR screen to the phone (reverse mirror).
    public var isReverseStreaming: Bool { reverseSlot != nil }
    /// The phone asked for the Mac's screen and Screen Recording is not allowed.
    @ObservationIgnored var onScreenRecordingMissing: (() -> Void)?
    /// Replaced in tests, which must neither ask macOS nor capture the screen.
    @ObservationIgnored var canRecordScreen: @MainActor () async -> Bool = { await PermissionCenter.shared.canRecordScreen() }
    @ObservationIgnored var startCapture: @MainActor (ReverseMirrorPipeline) async throws -> Void = { try await $0.start() }
    /// Tells a late callback of an earlier session from the current one.
    @ObservationIgnored private var reverseSession = 0
    /// True while the standalone Mirror window is showing the stream. The tab
    /// shows a placeholder instead of rendering the same stream twice (frames
    /// are fanned out per renderer, so this is a UX choice, not a constraint).
    public var presentedInWindow: Bool = false
    public private(set) var actualPort: UInt16?
    public private(set) var remoteScreenWidth: CGFloat = 540
    public private(set) var remoteScreenHeight: CGFloat = 1170
    public private(set) var videoWidth: CGFloat = 540
    public private(set) var videoHeight: CGFloat = 1170
    public private(set) var targetStreamWidth: Int = 540
    public private(set) var targetStreamHeight: Int = 1170
    public static let fpsKey = "mirrorRequestedFps"
    public static let bitrateKey = "mirrorRequestedBitrateBps"
    public static let bitrateAutoKey = "mirrorBitrateAuto"
    public static let resolutionScaleKey = "mirrorResolutionScale"

    /// Per-mode quality, persisted. Applied on the NEXT start of that mode
    /// (HELLO_ACK / reverse pipeline), not mid-stream.
    public private(set) var quality: [Int: MirrorQuality] = [:]

    public func quality(_ slot: MirrorSlot) -> MirrorQuality {
        quality[slot.rawValue] ?? Self.defaultQuality
    }
    public func setQuality(_ slot: MirrorSlot, _ q: MirrorQuality) {
        quality[slot.rawValue] = q
        Self.persist(slot, q, in: defaults)
    }

    private static func persist(_ slot: MirrorSlot, _ q: MirrorQuality, in d: UserDefaults) {
        let p = "mirrorQ.\(slot.rawValue)."
        d.set(q.fps, forKey: p + "fps")
        d.set(q.bitrateBps, forKey: p + "bitrate")
        d.set(q.bitrateAuto, forKey: p + "auto")
        d.set(q.resolutionScale, forKey: p + "scale")
        d.set(q.useHEVC, forKey: p + "useHEVC")
    }
    private static func load(_ slot: MirrorSlot, from d: UserDefaults) -> MirrorQuality? {
        let p = "mirrorQ.\(slot.rawValue)."
        guard d.object(forKey: p + "fps") != nil else { return nil }
        return MirrorQuality(
            fps: d.integer(forKey: p + "fps"),
            bitrateBps: d.integer(forKey: p + "bitrate"),
            bitrateAuto: d.bool(forKey: p + "auto"),
            resolutionScale: d.double(forKey: p + "scale"),
            // Not the "hevc" key of 3.6.0 and older: H.264 was the default
            // there, and "false" was saved with a change of any other setting.
            useHEVC: d.object(forKey: p + "useHEVC") as? Bool ?? defaultQuality.useHEVC
        )
    }

    /// Bitrate actually sent: auto (derived from size × fps) or the manual value.
    public func effectiveBitrateBps(width: Int, height: Int, quality q: MirrorQuality) -> Int {
        guard q.bitrateAuto else { return q.bitrateBps }
        let bpp = 0.07   // ~bits/pixel/frame for screen content
        let raw = Double(width) * Double(height) * Double(q.fps) * bpp
        return min(35_000_000, max(6_000_000, Int(raw)))
    }
    public private(set) var decodedFramesPerSecond: Double = 0
    public private(set) var incomingBitrateMbps: Double = 0
    public var remoteAspectRatio: CGFloat {
        max(remoteScreenWidth, 1) / max(remoteScreenHeight, 1)
    }
    public var videoAspectRatio: CGFloat {
        max(videoWidth, 1) / max(videoHeight, 1)
    }

    /// Live decoded-frame subscribers. Each renderer obtains its own stream via
    /// `makeSampleBufferStream()`; frames are fanned out to all of them. A
    /// subscriber that stops consuming (its task is cancelled / its iterator is
    /// dropped) unregisters itself via `onTermination`, so closed renderers
    /// don't kill the feed for renderers opened later.
    private var sampleSubscribers: [UUID: AsyncStream<CMSampleBuffer>.Continuation] = [:]

    /// A fresh AsyncStream of decoded CMSampleBuffers for one renderer.
    /// Consume from `@MainActor` context only. Bounded buffer: an unconsumed
    /// stream only ever holds the newest few frames.
    public func makeSampleBufferStream() -> AsyncStream<CMSampleBuffer> {
        let id = UUID()
        return AsyncStream(bufferingPolicy: .bufferingNewest(2)) { continuation in
            // `onTermination` requires a plain `@Sendable` closure; a
            // `@MainActor` closure doesn't convert ("loses global actor"), so
            // hop back to the main actor with a Task. The brief async window
            // before cleanup is harmless: yielding to a finished continuation
            // is a no-op.
            continuation.onTermination = { [weak self] _ in
                Task { @MainActor in self?.sampleSubscribers[id] = nil }
            }
            sampleSubscribers[id] = continuation
        }
    }

    /// TLS identity for the mirror listener — injected by `ConnectionService`
    /// (which owns the `TLSIdentityManager`) before `start()` is called.
    /// `nil` at start() is a programmer error: the mirror server won't run.
    public var tlsIdentity: SecIdentity?

    private let server: WebSocketServer
    /// Connections that presented a valid HELLO/REVERSE_HELLO token. Every
    /// other frame type is dropped until the connection appears here — without
    /// this gate any LAN client that completes the TLS handshake could feed
    /// frames straight into the video decoder or inject reverse input.
    private(set) var authenticatedMirrorConnections: Set<String> = []
    /// Returns true if the 16-byte hello token matches a paired device (its
    /// public-key prefix). Checks ALL paired devices, so any connected phone —
    /// not just the first — can open the mirror.
    private var mirrorTokenValidator: (Data) -> Bool
    /// Backing store for per-mode quality — injected so tests can isolate
    /// state in a throwaway suite instead of leaking through `.standard`.
    private let defaults: UserDefaults
    private var decoder: VideoDecoder?
    /// The connection whose VIDEO_CONFIG set up `decoder`. A phone that lost
    /// Wi-Fi leaves its old connection behind for up to 30 s, so only this one
    /// may feed the decoder, and only its end stops the stream.
    private var forwardOwner: String?
    // Reverse mirror (Mac -> phone)
    private var reversePipeline: ReverseMirrorPipeline?
    /// The connection that started `reversePipeline`, and the phone behind it.
    private var reverseOwner: (connectionId: String, token: Data)?
    private var reverseSendCont: AsyncStream<Data>.Continuation?
    /// The display the active reverse stream is capturing — maps reverse input.
    private var reverseDisplayID: CGDirectDisplayID?
    private var frameCounter = 0
    private var bitrateWindowStartedAt = Date()
    private var bitrateByteCount = 0
    private var fpsWindowStartedAt = Date()
    private var fpsFrameCount = 0

    public init(port: UInt16 = 8767,
                mirrorTokenValidator: @escaping (Data) -> Bool = { _ in false },
                defaults: UserDefaults = .standard) {
        self.mirrorTokenValidator = mirrorTokenValidator
        self.server = WebSocketServer(port: port)
        self.defaults = defaults

        // Load per-mode quality, migrating legacy single-setting keys into the
        // forward slot on first run. Built into a local first (self isn't fully
        // initialized until the streams below are set).
        let d = defaults
        let legacyForward = MirrorQuality(
            fps: (d.object(forKey: Self.fpsKey) as? Int) ?? Self.defaultQuality.fps,
            bitrateBps: (d.object(forKey: Self.bitrateKey) as? Int) ?? Self.defaultQuality.bitrateBps,
            bitrateAuto: (d.object(forKey: Self.bitrateAutoKey) as? Bool) ?? Self.defaultQuality.bitrateAuto,
            resolutionScale: (d.object(forKey: Self.resolutionScaleKey) as? Double) ?? Self.defaultQuality.resolutionScale
        )
        var loadedQuality: [Int: MirrorQuality] = [:]
        for slot in MirrorSlot.allCases {
            let fallback = (slot == .forward) ? legacyForward : Self.defaultQuality
            loadedQuality[slot.rawValue] = Self.load(slot, from: d) ?? fallback
        }
        self.quality = loadedQuality
    }

    public func setMirrorTokenValidator(_ validator: @escaping (Data) -> Bool) {
        self.mirrorTokenValidator = validator
    }

    public func start() async throws {
        guard !DemoMode.isEnabled else { return }
        guard actualPort == nil else { return }
        guard let tlsIdentity else {
            // Programmer error: ConnectionService.provideMirrorTLSIdentity()
            // must run first. Don't start the mirror; main channels still work.
            Diag.log("Mirror", "mirror server NOT started: missing TLS identity")
            return
        }
        await server.setCallbacks(
            onMessage: nil,
            onBinaryMessage: { [weak self] data, connectionId in
                Task { @MainActor in self?.handleBinaryFrame(data, from: connectionId) }
            },
            onClientConnected: { _ in },
            onClientDisconnected: { [weak self] connectionId in
                Task { @MainActor in self?.handleDisconnect(connectionId) }
            }
        )
        try await server.start(tlsIdentity: tlsIdentity)
        actualPort = await server.actualPort
        Diag.log("Mirror", "mirror server started on port \(actualPort ?? 0)")
    }

    public func stop() async {
        // Fully stop the server (cancels connections AND the NWListener,
        // suspending until the listener reports .cancelled). Merely kicking
        // clients used to leave the listener alive: its handlers kept firing
        // during test teardown (sporadic signal 11) and the port stayed bound,
        // so a later start() on the fixed port failed with "address in use".
        await server.stop()
        authenticatedMirrorConnections.removeAll()
        stopReverseMirror()
        actualPort = nil
        stopForwardMirror()
        Diag.log("Mirror", "mirror server stopped")
    }

    /// A VideoDecoder wired to the forward (phone -> Mac) sample pipeline. Codec
    /// is selected by which configure(...) the caller invokes.
    private func makeForwardDecoder() -> VideoDecoder {
        VideoDecoder { [weak self] sample in
            let box = UncheckedSampleBuffer(value: sample)
            Task { @MainActor in
                guard let self else { return }
                self.frameCounter += 1
                self.updateDecodedFPS()
                if self.frameCounter <= 10 || self.frameCounter.isMultiple(of: 120) {
                    Diag.log("Mirror", "decoded sample #\(self.frameCounter) fps=\(String(format: "%.1f", self.decodedFramesPerSecond)) Mbps=\(String(format: "%.2f", self.incomingBitrateMbps)) video=\(Int(self.videoWidth))x\(Int(self.videoHeight))")
                }
                for continuation in self.sampleSubscribers.values {
                    continuation.yield(box.value)
                }
            }
        }
    }

    private func handleBinaryFrame(_ data: Data, from connectionId: String) {
        do {
            let msg = try MirrorMessage.decode(data)

            // Auth gate: only HELLO/REVERSE_HELLO may arrive on a connection
            // that hasn't validated its token yet; everything else is dropped
            // and the connection torn down.
            switch msg {
            case .hello, .reverseHello:
                break
            default:
                guard authenticatedMirrorConnections.contains(connectionId) else {
                    Diag.log("Mirror", "dropping pre-auth frame from \(connectionId)")
                    Task { await server.disconnectClient(connectionId) }
                    return
                }
            }

            switch msg {
            case let .hello(token, screenWidth, screenHeight, _):
                Diag.log("Mirror", "received HELLO tokenBytes=\(token.count)")
                guard mirrorTokenValidator(token) else {
                    Diag.log("Mirror", "HELLO rejected")
                    Task { await server.disconnectClient(connectionId) }
                    return
                }
                authenticatedMirrorConnections.insert(connectionId)
                remoteScreenWidth = CGFloat(screenWidth)
                remoteScreenHeight = CGFloat(screenHeight)
                let q = quality(.forward)
                let target = nativeStreamSize(for: CGSize(width: remoteScreenWidth, height: remoteScreenHeight), scale: q.resolutionScale)
                targetStreamWidth = Int(target.width)
                targetStreamHeight = Int(target.height)
                let ack = MirrorMessage.helloAck(
                    targetBitrateBps: UInt32(effectiveBitrateBps(width: targetStreamWidth, height: targetStreamHeight, quality: q)),
                    fps: UInt8(q.fps),
                    keyframeIntervalSeconds: 5,
                    targetWidth: UInt32(targetStreamWidth),
                    targetHeight: UInt32(targetStreamHeight),
                    codec: q.useHEVC ? 1 : 0
                )
                bitrateWindowStartedAt = Date()
                bitrateByteCount = 0
                fpsWindowStartedAt = Date()
                fpsFrameCount = 0
                Diag.log("Mirror", "sending HELLO_ACK fps=\(q.fps) size=\(targetStreamWidth)x\(targetStreamHeight) aspect=\(remoteScreenWidth)x\(remoteScreenHeight)")
                Task { try? await server.sendBinary(ack.encode(), connectionId: connectionId) }
            case let .videoConfig(sps, pps):
                Diag.log("Mirror", "received VIDEO_CONFIG H264 sps=\(sps.count) pps=\(pps.count)")
                let dec = makeForwardDecoder()
                let dims = try dec.configure(sps: sps, pps: pps)
                videoWidth = CGFloat(dims.width)
                videoHeight = CGFloat(dims.height)
                self.decoder?.invalidate()   // drain + free the replaced decoder's VT session
                self.decoder = dec
                self.forwardOwner = connectionId
                self.isStreaming = true

            case let .videoConfigHEVC(vps, sps, pps):
                Diag.log("Mirror", "received VIDEO_CONFIG HEVC vps=\(vps.count) sps=\(sps.count) pps=\(pps.count)")
                let dec = makeForwardDecoder()
                let dims = try dec.configureHEVC(vps: vps, sps: sps, pps: pps)
                videoWidth = CGFloat(dims.width)
                videoHeight = CGFloat(dims.height)
                self.decoder?.invalidate()   // drain + free the replaced decoder's VT session
                self.decoder = dec
                self.forwardOwner = connectionId
                self.isStreaming = true

            case let .videoFrame(pts, naluBytes):
                guard let decoder, connectionId == forwardOwner else { return }
                // MediaCodec may output a full access unit with multiple Annex-B NALUs.
                // Convert the whole payload to AVCC rather than assuming a single NALU.
                let avcc = NALUParser.accessUnitToAVCC(naluBytes)
                updateIncomingBitrate(frameBytes: naluBytes.count)
                if frameCounter < 5 {
                    Diag.log("Mirror", "received VIDEO_FRAME pts=\(pts) raw=\(naluBytes.count) avcc=\(avcc.count) prefix=\(Array(naluBytes.prefix(8)))")
                }
                try decoder.decode(avccFrame: avcc, presentationTimestampUs: pts)

            case let .reverseInput(type, x, y):
                if acceptsPhoneInput {
                    ReverseInputInjector.injectPointer(type: type, xNorm: x, yNorm: y,
                                                       displayID: reverseDisplayID ?? CGMainDisplayID())
                }

            case let .reverseScroll(dx, dy):
                if acceptsPhoneInput {
                    ReverseInputInjector.injectScroll(deltaX: dx, deltaY: dy)
                }

            case let .reverseText(text):
                if acceptsPhoneInput { ReverseInputInjector.injectText(text) }

            case let .reverseKey(code, modifiers):
                if acceptsPhoneInput { ReverseInputInjector.injectKey(code: code, modifiers: modifiers) }

            case let .reverseHello(token, w, h, mode):
                Diag.log("Mirror", "received REVERSE_HELLO tokenBytes=\(token.count) phone=\(w)x\(h) mode=\(mode)")
                guard mirrorTokenValidator(token) else {
                    Diag.log("Mirror", "REVERSE_HELLO rejected")
                    Task { await server.disconnectClient(connectionId) }
                    return
                }
                authenticatedMirrorConnections.insert(connectionId)
                Task {
                    // Checked before touching ScreenCaptureKit: a request from
                    // the phone must not bring up a system prompt on the Mac.
                    guard await canRecordScreen() else {
                        Diag.log("Mirror", "reverse mirror refused: no Screen Recording permission")
                        onScreenRecordingMissing?()
                        // Closing leaves the phone's viewer instead of a black screen.
                        await server.disconnectClient(connectionId)
                        return
                    }
                    guard authenticatedMirrorConnections.contains(connectionId) else { return }
                    startReverseMirror(for: connectionId, token: token, mode: mode, phoneWidth: Int(w), phoneHeight: Int(h))
                }

            case .status, .helloAck:
                // Status logging is in Plan B; HELLO_ACK is server→client only — ignore if received.
                break
            }
        } catch {
            Diag.log("Mirror", "mirror error: \(error)")
        }
    }

    /// Without full control macOS drops the events, so they are not sent at all.
    private var acceptsPhoneInput: Bool {
        isReverseStreaming && PermissionCenter.shared.allowsControl
    }

    private func handleDisconnect(_ connectionId: String) {
        authenticatedMirrorConnections.remove(connectionId)
        if connectionId == reverseOwner?.connectionId { stopReverseMirror() }
        if connectionId == forwardOwner { stopForwardMirror() }
        Diag.log("Mirror", "mirror client disconnected")
    }

    private func stopForwardMirror() {
        forwardOwner = nil
        isStreaming = false
        decoder?.invalidate()
        decoder = nil
        frameCounter = 0
        decodedFramesPerSecond = 0
        incomingBitrateMbps = 0
        videoWidth = remoteScreenWidth
        videoHeight = remoteScreenHeight
        bitrateWindowStartedAt = Date()
        bitrateByteCount = 0
        fpsWindowStartedAt = Date()
        fpsFrameCount = 0
    }

    // MARK: - Reverse mirror (Mac -> phone)

    /// Phone asked us to send our screen. Spin up capture+encode and pump the
    /// resulting packets through a single ordered queue so frames stay in order.
    private func startReverseMirror(for connectionId: String, token: Data, mode: UInt8 = 0, phoneWidth: Int = 0, phoneHeight: Int = 0) {
        if let owner = reverseOwner {
            // The same phone on a new connection has lost the old one, so it
            // takes the stream over. Another phone does not interrupt it.
            guard owner.token == token, owner.connectionId != connectionId else { return }
            Diag.log("Mirror", "reverse mirror taken over by a new connection")
            stopReverseMirror()
            authenticatedMirrorConnections.remove(owner.connectionId)
            Task { await server.disconnectClient(owner.connectionId) }
        }
        reverseOwner = (connectionId, token)
        let (stream, cont) = AsyncStream<Data>.makeStream(bufferingPolicy: .unbounded)
        reverseSendCont = cont
        let server = self.server
        // Off the main actor: the sender must not share the UI thread, and it
        // never waits for a frame to be processed before handing over the next.
        let sendGaps = GapStats()
        Task.detached(priority: .userInitiated) {
            var sent = 0
            for await packet in stream {
                sendGaps.record()
                await server.broadcastBinaryNoWait(packet)
                sent += 1
                if sent % 60 == 0 { Diag.log("Mirror", "reverse sent #\(sent) \(sendGaps.flush()) \(await server.sendLatencySummary())") }
            }
        }
        let slot: MirrorSlot = (mode == 1) ? .reverseVirtual : .reverseMirror
        let q = quality(slot)
        // UI scale: backing (and thus the "looks like" logical size) scales with
        // resolutionScale. >1 = more desktop space (supersampled, sharp), <1 =
        // bigger UI (slightly upscaled on the phone).
        let virtualSize: (Int, Int)? = (mode == 1 && phoneWidth > 0 && phoneHeight > 0)
            ? (Int(Double(phoneWidth) * q.resolutionScale), Int(Double(phoneHeight) * q.resolutionScale))
            : nil

        // Estimate the encoded size to derive an auto bitrate.
        let (bw, bh): (Int, Int)
        if let (pw, ph) = virtualSize {
            (bw, bh) = Self.fitCap(pw, ph, cap: 3200)
        } else {
            let main = CGMainDisplayID()
            (bw, bh) = Self.fitCap(CGDisplayPixelsWide(main), CGDisplayPixelsHigh(main), cap: 1920)
        }
        let bitrate = effectiveBitrateBps(width: bw, height: bh, quality: q)

        reverseSession += 1
        let session = reverseSession
        let pipeline = ReverseMirrorPipeline(
            fps: q.fps,
            bitrate: bitrate,
            useHEVC: q.useHEVC,
            virtualSize: virtualSize,
            onPacket: { packet in cont.yield(packet) },
            onLog: { msg in Diag.log("Mirror", msg) },
            onDisplayID: { [weak self] id in
                Task { @MainActor in self?.reverseDisplayID = id }
            },
            onCaptureStopped: { [weak self] in
                Task { @MainActor in await self?.reverseCaptureStopped(session: session, connectionId: connectionId) }
            }
        )
        reversePipeline = pipeline
        reverseSlot = slot
        Diag.log("Mirror", "reverse mirror starting slot=\(slot.rawValue) fps=\(q.fps) bitrate=\(bitrate) hevc=\(q.useHEVC)")
        Task {
            do {
                try await self.startCapture(pipeline)
            } catch {
                Diag.log("Mirror", "reverse mirror start failed: \(error)")
                // Only tear down if this pipeline is still the current one: a
                // stop and a new start may have happened while it was starting.
                await MainActor.run {
                    if self.reversePipeline === pipeline { self.stopReverseMirror() }
                }
                await self.server.disconnectClient(connectionId)
            }
        }
    }

    /// macOS ended the capture. The phone's viewer closes instead of keeping the
    /// last frame, and the user hears about it only if the permission is gone.
    private func reverseCaptureStopped(session: Int, connectionId: String) async {
        guard session == reverseSession, reversePipeline != nil else { return }
        stopReverseMirror()
        await server.disconnectClient(connectionId)
        if await !canRecordScreen() { onScreenRecordingMissing?() }
    }

    /// Takes this Mac's screen off the phone. Closing the connection is what
    /// closes the viewer there, in every version of the phone app.
    public func endReverseMirror() {
        guard let connectionId = reverseOwner?.connectionId else { return }
        stopReverseMirror()
        authenticatedMirrorConnections.remove(connectionId)
        Task { await server.disconnectClient(connectionId) }
    }

    /// Ends sharing in both directions. Without the main connection neither
    /// side has a button left to do it.
    func endAllSharing() {
        endReverseMirror()
        // The server reports no disconnect for a connection the Mac closed.
        for connectionId in authenticatedMirrorConnections { handleDisconnect(connectionId) }
        Task { await server.disconnectAllClients() }
    }

    private func stopReverseMirror() {
        guard reversePipeline != nil || reverseSendCont != nil else { return }
        reverseSendCont?.finish()
        reverseSendCont = nil
        let pipeline = reversePipeline
        reversePipeline = nil
        reverseOwner = nil
        reverseDisplayID = nil
        reverseSlot = nil
        Task { await pipeline?.stop() }
        Diag.log("Mirror", "reverse mirror stopped")
    }

    private static func fitCap(_ w: Int, _ h: Int, cap: Int) -> (Int, Int) {
        let longEdge = max(w, h)
        let scale = longEdge > cap ? Double(cap) / Double(longEdge) : 1.0
        func even(_ v: Double) -> Int { let r = Int(v.rounded()); return max(2, r - (r % 2)) }
        return (even(Double(w) * scale), even(Double(h) * scale))
    }

    private func nativeStreamSize(for remoteSize: CGSize, scale rawScale: Double) -> CGSize {
        let scale = max(0.25, min(1.0, rawScale))
        let width = max(remoteSize.width * scale, 1)
        let height = max(remoteSize.height * scale, 1)

        func even(_ value: CGFloat) -> Int {
            let rounded = Int(value.rounded(.toNearestOrAwayFromZero))
            return rounded - (rounded % 2)
        }

        let nativeWidth = max(320, even(width))
        let nativeHeight = max(320, even(height))
        return CGSize(width: nativeWidth, height: nativeHeight)
    }

    private func updateIncomingBitrate(frameBytes: Int) {
        bitrateByteCount += frameBytes
        let elapsed = Date().timeIntervalSince(bitrateWindowStartedAt)
        guard elapsed >= 1 else { return }

        incomingBitrateMbps = (Double(bitrateByteCount) * 8 / elapsed) / 1_000_000
        bitrateWindowStartedAt = Date()
        bitrateByteCount = 0
    }

    private func updateDecodedFPS() {
        fpsFrameCount += 1
        let elapsed = Date().timeIntervalSince(fpsWindowStartedAt)
        guard elapsed >= 1 else { return }

        decodedFramesPerSecond = Double(fpsFrameCount) / elapsed
        fpsWindowStartedAt = Date()
        fpsFrameCount = 0
    }
}
