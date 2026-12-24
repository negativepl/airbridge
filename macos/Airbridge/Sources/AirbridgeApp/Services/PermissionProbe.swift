import AppKit
import ApplicationServices
import CoreGraphics

/// Reads this app's privacy permissions in a fresh process of the same binary.
///
/// macOS answers these questions from caches inside the asking process: after
/// the user changes a switch in System Settings, a running app can keep getting
/// the old answer. A new process has no cache, so AirBridge runs its own binary
/// with `argument`; `Main` answers before anything else starts, and exits.
/// Nothing here shows a prompt.
struct PermissionProbe: Equatable, Sendable {
    static let argument = "--check-permissions"

    /// Screen Recording is allowed.
    var screenRecording: Bool
    /// Controlling every app, which phone control needs.
    var fullControl: Bool
    /// Controlling at least one app (macOS 27.3 lets the user pick apps).
    var someControl: Bool

    // MARK: Exit code

    /// Codes start here, so a crash or an ordinary exit is never read as an answer.
    private static let codeBase: Int32 = 64

    var exitCode: Int32 {
        Self.codeBase + (screenRecording ? 1 : 0) + (fullControl ? 2 : 0) + (someControl ? 4 : 0)
    }

    init(screenRecording: Bool, fullControl: Bool, someControl: Bool) {
        self.screenRecording = screenRecording
        self.fullControl = fullControl
        self.someControl = someControl
    }

    init?(exitCode: Int32) {
        let bits = exitCode - Self.codeBase
        guard (0..<8).contains(bits) else { return nil }
        self.init(screenRecording: bits & 1 != 0, fullControl: bits & 2 != 0, someControl: bits & 4 != 0)
    }

    // MARK: Reading

    /// The answers macOS gives the current process.
    static func readInThisProcess() -> PermissionProbe {
        let someControl = AXIsProcessTrusted()
        var fullControl = someControl
        if #available(macOS 27.3, *) {
            // From 27.3 the plain check is also true when only chosen apps are
            // allowed, where the input a phone sends is dropped.
            let options = [kAXTrustedCheckOptionTargetBundleIdentifier: kAXTrustedCheckTargetAllApplications] as CFDictionary
            fullControl = AXIsProcessTrustedWithOptions(options)
        }
        return PermissionProbe(screenRecording: CGPreflightScreenCaptureAccess(),
                               fullControl: fullControl, someControl: someControl)
    }

    /// Asks a new process. Nil means no answer (a timeout, a crash): keep the
    /// last known state, it never means "not allowed".
    @concurrent
    static func readInFreshProcess() async -> PermissionProbe? {
        // Only the app itself answers `argument`; a test runner would not.
        guard Bundle.main.bundleIdentifier?.hasPrefix("com.airbridge.macos") == true,
              let executable = Bundle.main.executableURL else { return nil }
        let process = Process()
        process.executableURL = executable
        process.arguments = [argument]
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        let exited = AsyncStream<Void> { continuation in
            process.terminationHandler = { _ in continuation.finish() }
        }
        do { try process.run() } catch { return nil }
        let timeout = Task {
            try await Task.sleep(for: .seconds(3))
            process.terminate()
        }
        for await _ in exited {}
        timeout.cancel()
        // A cancelled caller leaves the loop before the process has ended.
        guard !process.isRunning, process.terminationReason == .exit else { return nil }
        return PermissionProbe(exitCode: process.terminationStatus)
    }
}
