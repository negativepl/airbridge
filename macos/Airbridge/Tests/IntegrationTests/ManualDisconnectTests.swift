import Testing
import Foundation
@testable import Networking
import Protocol
@testable import AirbridgeApp

/// Disconnect on the Mac keeps the phone away until the user reconnects.
@Suite("Disconnecting on the Mac", .serialized)
@MainActor
struct ManualDisconnectTests {
    /// A connection whose server listens on a free port and is not advertised:
    /// the real phone must not find it.
    private func makeConnection() async throws -> ConnectionService {
        let connection = ConnectionService(port: 0)
        connection.goOnline = { [weak connection] in
            try await connection?.server.start(tlsIdentity: TLSTestSupport.identity)
        }
        connection.reconnect()
        try await waitUntil { await connection.server.actualPort != nil && connection.phase == .listening }
        return connection
    }

    @Test("A phone that reconnects by itself is not let back in")
    func staysDisconnected() async throws {
        let connection = try await makeConnection()
        let port = try #require(await connection.server.actualPort)
        #expect(await canConnect(port))
        connection.upsertDevice(connectionId: "1.1.1.1:5", publicKey: "kA", name: "Phone A")

        connection.disconnect()
        #expect(connection.phase == .disconnected)
        #expect(!connection.isConnected)
        try await waitUntil { await connection.server.actualPort == nil }
        #expect(await !canConnect(port))
        #expect(connection.phase == .disconnected)
        #expect(connection.manuallyDisconnected)
    }

    @Test("Reconnect lets the phone in again")
    func reconnects() async throws {
        let connection = try await makeConnection()
        connection.disconnect()
        try await waitUntil { await connection.server.actualPort == nil }

        connection.reconnect()
        try await waitUntil { await connection.server.actualPort != nil && connection.phase == .listening }
        #expect(!connection.manuallyDisconnected)
        #expect(await canConnect(try #require(await connection.server.actualPort)))
        await connection.stopServer()
    }

    @Test("Disconnecting while the server restarts still wins")
    func disconnectDuringRestart() async throws {
        let connection = try await makeConnection()
        connection.reconnect()
        try await Task.sleep(for: .milliseconds(100))   // the restart is waiting for its ports
        connection.disconnect()
        try await Task.sleep(for: .seconds(1))
        #expect(await connection.server.actualPort == nil)
        #expect(connection.phase == .disconnected)
    }

    @Test("Reconnecting right after disconnecting wins")
    func reconnectRightAway() async throws {
        let connection = try await makeConnection()
        connection.disconnect()
        connection.reconnect()
        try await Task.sleep(for: .seconds(1))
        #expect(await connection.server.actualPort != nil)
        #expect(connection.phase == .listening)
        await connection.stopServer()
    }

    @Test("A sign-in that was under way does not bring the phone back")
    func lateSignIn() async throws {
        let connection = try await makeConnection()
        connection.disconnect()
        connection.finishSignIn(publicKey: "kA", connectionId: "1.1.1.1:5")
        #expect(!connection.isConnected)
        #expect(connection.phase == .disconnected)
    }

    @Test("A ringing call does not outlive the connection")
    func callEnds() async throws {
        let connection = try await makeConnection()
        connection.upsertDevice(connectionId: "1.1.1.1:5", publicKey: "kA", name: "Phone A")
        connection.incomingCall = .init(callId: "1", caller: "Test", canAnswer: true, canDecline: true, connectionId: "1.1.1.1:5")
        connection.disconnect()
        #expect(connection.incomingCall == nil)
        #expect(connection.phase == .disconnected)
    }

    @Test("A code that is no longer valid is answered, not ignored")
    func rejectedCode() async throws {
        let connection = try await makeConnection()
        let port = try #require(await connection.server.actualPort)
        await connection.server.setCallbacks(
            onMessage: { message, id in
                guard case .pairRequest(let name, let key, let token) = message else { return }
                Task { @MainActor in connection.handlePairRequest(deviceName: name, publicKey: key, token: token, from: id) }
            },
            onClientConnected: { _ in },
            onClientDisconnected: { _ in })

        let session = URLSession(configuration: .ephemeral, delegate: TrustAllDelegate(), delegateQueue: nil)
        defer { session.invalidateAndCancel() }
        let task = session.webSocketTask(with: try #require(URL(string: "wss://127.0.0.1:\(port)/")))
        task.resume()
        let request = Message.pairRequest(deviceName: "Phone", publicKey: "k", pairingToken: "stale")
        try await task.send(.string(String(decoding: JSONEncoder().encode(request), as: UTF8.self)))

        let answer = try await withThrowingTaskGroup(of: Message?.self) { group in
            group.addTask {
                while true {
                    guard case .string(let text) = try await task.receive() else { continue }
                    let message = try JSONDecoder().decode(Message.self, from: Data(text.utf8))
                    if case .pairResponse = message { return message }
                }
            }
            group.addTask { try await Task.sleep(for: .seconds(5)); return nil }
            defer { group.cancelAll() }
            return try await group.next() ?? nil
        }
        guard case .pairResponse(_, _, let accepted, _) = answer else {
            Issue.record("no answer")
            return
        }
        #expect(!accepted)
        #expect(!connection.isConnected)
        await connection.stopServer()
    }

    private func canConnect(_ port: UInt16) async -> Bool {
        let session = URLSession(configuration: .ephemeral, delegate: TrustAllDelegate(), delegateQueue: nil)
        defer { session.invalidateAndCancel() }
        guard let url = URL(string: "wss://127.0.0.1:\(port)/") else { return false }
        let task = session.webSocketTask(with: url)
        task.resume()
        // Goes out only once the connection is open.
        return (try? await task.send(.string("{}"))) != nil
    }
}

/// Polls until `condition` holds; fails the test after 5 s.
@MainActor
private func waitUntil(_ condition: () async -> Bool, sourceLocation: SourceLocation = #_sourceLocation) async throws {
    let deadline = ContinuousClock.now + .seconds(5)
    while await !condition() {
        try #require(ContinuousClock.now < deadline, "timed out", sourceLocation: sourceLocation)
        try await Task.sleep(for: .milliseconds(10))
    }
}
