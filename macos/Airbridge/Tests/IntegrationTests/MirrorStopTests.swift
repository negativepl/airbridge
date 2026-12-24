import Testing
import Foundation
import CoreVideo
import Synchronization
@testable import Mirror
@testable import AirbridgeApp

/// Ending the Mac's screen on the phone from the Mac.
@Suite("Mirror integration: stopping from the Mac", .serialized)
@MainActor
struct MirrorStopTests {
    @Test("Stop ends the Mac's stream and closes the phone's viewer", arguments: [
        (UInt8(0), MirrorSlot.reverseMirror), (UInt8(1), MirrorSlot.reverseVirtual),
    ])
    func stopClosesViewer(mode: UInt8, slot: MirrorSlot) async throws {
        let token = Data(repeating: 0xAB, count: 16)
        let suite = "MirrorStopTests"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defaults.removePersistentDomain(forName: suite)
        let service = MirrorService(port: 0, mirrorTokenValidator: { $0 == token }, defaults: defaults)
        service.tlsIdentity = TLSTestSupport.identity
        // Starts without the permission or a real capture.
        service.canRecordScreen = { true }
        service.startCapture = { _ in }
        try await service.start()
        #expect(service.reverseSlot == nil)

        let port = try #require(service.actualPort)
        let session = URLSession(configuration: .ephemeral, delegate: TrustAllDelegate(), delegateQueue: nil)
        let viewer = session.webSocketTask(with: try #require(URL(string: "wss://127.0.0.1:\(port)/")))
        viewer.resume()

        try await viewer.send(.data(MirrorMessage.reverseHello(token: token, screenWidth: 1080, screenHeight: 2376, mode: mode).encode()))
        try await waitUntil { service.reverseSlot == slot }
        #expect(service.isReverseStreaming)

        service.endReverseMirror()
        #expect(service.reverseSlot == nil)
        #expect(!service.isReverseStreaming)
        // The phone's viewer closes because its connection does.
        let closed = Closed()
        Task {
            while (try? await viewer.receive()) != nil {}
            closed.value = true
        }
        try await waitUntil { closed.value }

        session.invalidateAndCancel()
        await service.stop()
    }

    @Test("Disconnecting the phone ends sharing in both directions")
    func disconnectEndsSharing() async throws {
        let token = Data(repeating: 0xAB, count: 16)
        let suite = "MirrorStopTests.disconnect"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defaults.removePersistentDomain(forName: suite)
        let service = MirrorService(port: 0, mirrorTokenValidator: { $0 == token }, defaults: defaults)
        service.tlsIdentity = TLSTestSupport.identity
        service.canRecordScreen = { true }
        service.startCapture = { _ in }
        try await service.start()
        let connection = ConnectionService()
        connection.mirrorService = service

        let port = try #require(service.actualPort)
        let session = URLSession(configuration: .ephemeral, delegate: TrustAllDelegate(), delegateQueue: nil)
        let url = try #require(URL(string: "wss://127.0.0.1:\(port)/"))
        let phoneScreen = session.webSocketTask(with: url), viewer = session.webSocketTask(with: url)
        phoneScreen.resume()
        viewer.resume()
        try await phoneScreen.send(.data(MirrorMessage.hello(token: token, screenWidth: 320, screenHeight: 640, orientation: 0).encode()))
        try await viewer.send(.data(MirrorMessage.reverseHello(token: token, screenWidth: 1080, screenHeight: 2376, mode: 0).encode()))
        try await phoneScreen.send(.data(try videoConfig().encode()))
        try await waitUntil { service.isReverseStreaming && service.isStreaming }

        connection.disconnect()
        #expect(!service.isReverseStreaming)
        // Otherwise the phone's last frame would be back after a reconnect.
        #expect(!service.isStreaming)
        let phoneScreenClosed = Closed(), viewerClosed = Closed()
        Task {
            while (try? await phoneScreen.receive()) != nil {}
            phoneScreenClosed.value = true
        }
        Task {
            while (try? await viewer.receive()) != nil {}
            viewerClosed.value = true
        }
        try await waitUntil { phoneScreenClosed.value && viewerClosed.value }

        session.invalidateAndCancel()
        await service.stop()
    }
}

@MainActor
private final class Closed {
    var value = false
}

/// The parameter sets of the app's own H.264 encoder, as a phone sends them.
private func videoConfig() throws -> MirrorMessage {
    let sets = Mutex<[Data]>([])
    let encoder = try VideoEncoder(
        config: .init(width: 320, height: 640, fps: 60, bitrateBps: 6_000_000, keyframeIntervalSeconds: 5),
        onConfig: { config in sets.withLock { $0 = config } },
        onFrame: { _, _ in }
    )
    var buffer: CVPixelBuffer?
    CVPixelBufferCreate(nil, 320, 640, kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange,
                        [kCVPixelBufferIOSurfacePropertiesKey: [:]] as CFDictionary, &buffer)
    encoder.encode(pixelBuffer: try #require(buffer), ptsUs: 0)   // returns once the frame is out
    let config = sets.withLock { $0 }
    try #require(config.count == 2)
    return .videoConfig(sps: config[0], pps: config[1])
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
