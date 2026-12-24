import Testing
import Foundation
import CoreMedia
import CoreVideo
import Synchronization
@testable import Mirror
@testable import AirbridgeApp

/// A mirror stream belongs to the connection that started it. A phone that
/// drops off Wi-Fi leaves its old connection behind for up to 30 s, so the old
/// one closes while the stream of the new one is already running.
@Suite("Mirror integration: stream ownership", .serialized)
@MainActor
struct MirrorOwnershipTests {
    private static let phone = Data(repeating: 0xAB, count: 16)
    private static let otherPhone = Data(repeating: 0xCD, count: 16)

    // MARK: Phone -> Mac

    @Test("A stale connection closing leaves the new phone stream running")
    func staleConnectionKeepsForwardStream() async throws {
        let service = try await Self.startService()
        let portrait = try EncodedStream(width: 320, height: 640)
        let landscape = try EncodedStream(width: 640, height: 320)

        let old = try await Self.startForward(service, portrait)
        try await waitUntil { service.videoWidth == 320 }
        let new = try await Self.startForward(service, landscape)
        try await waitUntil { service.videoWidth == 640 }

        old.close()
        try await waitUntil { service.authenticatedMirrorConnections.count == 1 }
        #expect(service.isStreaming)
        #expect(service.videoWidth == 640)

        // The decoder survived too: the phone sends its config only once.
        let decoded = DecodedFrames(service)
        try await new.send(landscape.frame(pts: 1_000))
        try await waitUntil { !decoded.pts.isEmpty }
        #expect(decoded.pts == [1_000])

        // An ordinary end of sharing still clears the state.
        new.close()
        try await waitUntil { service.authenticatedMirrorConnections.isEmpty }
        #expect(!service.isStreaming)
        await service.stop()
    }

    @Test("Frames from an earlier connection do not reach the new stream's decoder")
    func staleFramesAreDropped() async throws {
        let service = try await Self.startService()
        let portrait = try EncodedStream(width: 320, height: 640)
        let landscape = try EncodedStream(width: 640, height: 320)

        let old = try await Self.startForward(service, portrait)
        try await waitUntil { service.videoWidth == 320 }
        let new = try await Self.startForward(service, landscape)
        try await waitUntil { service.videoWidth == 640 }

        let decoded = DecodedFrames(service)
        // Decodable by the new decoder, so only the sender can rule it out. The
        // HELLO_ACK that follows shows the Mac has read past it.
        try await old.send(landscape.frame(pts: 1_000))
        try await old.hello(Self.phone)
        try await new.send(landscape.frame(pts: 2_000))
        try await waitUntil { decoded.pts.contains(2_000) }
        #expect(decoded.pts == [2_000])

        old.close()
        new.close()
        await service.stop()
    }

    // MARK: Mac -> phone

    @Test("Another connection closing leaves the Mac's stream to the phone running")
    func otherConnectionKeepsReverseStream() async throws {
        let service = try await Self.startService()
        let captures = Self.stubCapture(service)

        let viewer = try Client(service)
        try await viewer.send(Self.reverseHello(Self.phone))
        try await waitUntil { captures.count == 1 }
        let other = try Client(service)
        try await other.send(Self.reverseHello(Self.otherPhone))
        try await waitUntil { service.authenticatedMirrorConnections.count == 2 }

        other.close()
        try await waitUntil { service.authenticatedMirrorConnections.count == 1 }
        #expect(service.isReverseStreaming)
        #expect(captures.count == 1)

        viewer.close()
        try await waitUntil { service.authenticatedMirrorConnections.isEmpty }
        #expect(!service.isReverseStreaming)
        await service.stop()
    }

    @Test("A phone that reconnects takes over the Mac's stream")
    func reconnectedPhoneTakesOverReverseStream() async throws {
        let service = try await Self.startService()
        let captures = Self.stubCapture(service)

        let old = try Client(service)
        try await old.send(Self.reverseHello(Self.phone))
        try await waitUntil { captures.count == 1 }
        let new = try Client(service)
        try await new.send(Self.reverseHello(Self.phone))
        try await waitUntil { captures.count == 2 }

        // The Mac drops the old connection instead of streaming into it.
        try await waitUntil { old.isClosed && service.authenticatedMirrorConnections.count == 1 }
        #expect(service.isReverseStreaming)

        new.close()
        try await waitUntil { service.authenticatedMirrorConnections.isEmpty }
        #expect(!service.isReverseStreaming)
        await service.stop()
    }

    // MARK: Setup

    private static func startService() async throws -> MirrorService {
        let suite = "MirrorOwnershipTests"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defaults.removePersistentDomain(forName: suite)
        let service = MirrorService(port: 0,
                                    mirrorTokenValidator: { $0 == phone || $0 == otherPhone },
                                    defaults: defaults)
        service.tlsIdentity = TLSTestSupport.identity
        try await service.start()
        return service
    }

    /// Lets the Mac's stream start without a permission or a real capture.
    private static func stubCapture(_ service: MirrorService) -> CaptureStarts {
        let starts = CaptureStarts()
        service.canRecordScreen = { true }
        service.startCapture = { _ in starts.count += 1 }
        return starts
    }

    private static func startForward(_ service: MirrorService, _ stream: EncodedStream) async throws -> Client {
        let client = try Client(service)
        try await client.hello(phone)
        try await client.send(stream.config)
        return client
    }

    private static func reverseHello(_ token: Data) -> MirrorMessage {
        .reverseHello(token: token, screenWidth: 1080, screenHeight: 2376, mode: 0)
    }
}

// MARK: - Helpers

@MainActor
private final class CaptureStarts {
    var count = 0
}

/// One phone connection to the mirror server.
@MainActor
private final class Client {
    private let session: URLSession
    private let task: URLSessionWebSocketTask

    init(_ service: MirrorService) throws {
        let port = try #require(service.actualPort)
        session = URLSession(configuration: .ephemeral, delegate: TrustAllDelegate(), delegateQueue: nil)
        task = session.webSocketTask(with: try #require(URL(string: "wss://127.0.0.1:\(port)/")))
        task.resume()
        Task { [weak self, task] in
            while let message = try? await task.receive() {
                guard case .data(let data) = message,
                      case .helloAck? = try? MirrorMessage.decode(data) else { continue }
                self?.acks += 1
            }
            self?.isClosed = true
        }
    }

    private(set) var isClosed = false
    private var acks = 0

    func send(_ message: MirrorMessage) async throws {
        try await task.send(.data(message.encode()))
    }

    /// Sends HELLO and waits for its HELLO_ACK.
    func hello(_ token: Data) async throws {
        let before = acks
        try await send(.hello(token: token, screenWidth: 320, screenHeight: 640, orientation: 0))
        try await waitUntil { self.acks > before }
    }

    func close() {
        task.cancel(with: .normalClosure, reason: nil)
        session.finishTasksAndInvalidate()
    }
}

/// The parameter sets and one keyframe from the app's own H.264 encoder.
private struct EncodedStream {
    let config: MirrorMessage
    private let keyframe: Data

    init(width: Int, height: Int) throws {
        let output = Mutex<(sets: [Data], frame: Data?)>(([], nil))
        let encoder = try VideoEncoder(
            config: .init(width: Int32(width), height: Int32(height), fps: 60, bitrateBps: 6_000_000, keyframeIntervalSeconds: 5),
            onConfig: { sets in output.withLock { $0.sets = sets } },
            onFrame: { data, _ in output.withLock { $0.frame = data } }
        )
        var buffer: CVPixelBuffer?
        CVPixelBufferCreate(nil, width, height, kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange,
                            [kCVPixelBufferIOSurfacePropertiesKey: [:]] as CFDictionary, &buffer)
        encoder.encode(pixelBuffer: try #require(buffer), ptsUs: 0)   // returns once the frame is out
        let (sets, frame) = output.withLock { $0 }
        try #require(sets.count == 2)
        config = .videoConfig(sps: sets[0], pps: sets[1])
        keyframe = try #require(frame)
    }

    func frame(pts: UInt64) -> MirrorMessage {
        .videoFrame(presentationTimestampUs: pts, naluBytes: keyframe)
    }
}

/// Timestamps of the frames the service hands to a renderer.
@MainActor
private final class DecodedFrames {
    private(set) var pts: [Int64] = []

    init(_ service: MirrorService) {
        let stream = service.makeSampleBufferStream()
        Task { [weak self] in
            for await sample in stream {
                self?.pts.append(CMSampleBufferGetPresentationTimeStamp(sample).value)
            }
        }
    }
}

/// Polls until `condition` holds; fails the test after 5 s.
@MainActor
private func waitUntil(_ condition: () -> Bool, sourceLocation: SourceLocation = #_sourceLocation) async throws {
    let deadline = ContinuousClock.now + .seconds(5)
    while !condition() {
        try #require(ContinuousClock.now < deadline, "timed out", sourceLocation: sourceLocation)
        try await Task.sleep(for: .milliseconds(10))
    }
}
