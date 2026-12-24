import Foundation
import Testing
import UserNotifications
@testable import AirbridgeApp

@MainActor
private final class FakeSystem: PermissionSystem {
    var answer: PermissionProbe? = PermissionProbe(screenRecording: false, fullControl: false, someControl: false)
    var titles = false
    var status = UNAuthorizationStatus.notDetermined
    var captureWorks = true
    private(set) var captureCalls = 0

    func probe() async -> PermissionProbe? { answer }
    func seesOtherWindowTitles() -> Bool { titles }
    func notificationStatus() async -> UNAuthorizationStatus { status }
    func canCapture() async -> Bool { captureCalls += 1; return captureWorks }
}

@MainActor
struct PermissionCenterTests {
    private let system = FakeSystem()

    @Test func probeSurvivesTheExitCode() {
        for bits in 0..<8 {
            let probe = PermissionProbe(screenRecording: bits & 1 != 0, fullControl: bits & 2 != 0, someControl: bits & 4 != 0)
            #expect(PermissionProbe(exitCode: probe.exitCode) == probe)
        }
        // A normal exit, a failure and a signal are not answers.
        for code: Int32 in [0, 1, 15, 63, 72] { #expect(PermissionProbe(exitCode: code) == nil) }
    }

    @Test func grantsAndRevocationsShowUpLive() async {
        let center = PermissionCenter(system: system)
        await center.refresh()
        #expect(center.screenRecording == .missing)
        #expect(center.control == .missing)
        #expect(center.notifications == .notAsked)

        system.answer = PermissionProbe(screenRecording: true, fullControl: true, someControl: true)
        system.status = .authorized
        await center.refresh()
        #expect(center.screenRecording == .granted)
        #expect(center.allowsControl)
        #expect(center.notifications == .granted)

        system.answer = PermissionProbe(screenRecording: false, fullControl: false, someControl: false)
        system.status = .denied
        await center.refresh()
        #expect(center.screenRecording == .missing)
        #expect(!center.allowsControl)
        #expect(center.notifications == .denied)
    }

    @Test func accessToChosenAppsIsNotControl() async {
        system.answer = PermissionProbe(screenRecording: false, fullControl: false, someControl: true)
        let center = PermissionCenter(system: system)
        await center.refresh()
        #expect(center.control == .limited)
        #expect(!center.allowsControl)
    }

    @Test func relaunchIsOfferedOnlyWhenCaptureStillFails() async {
        system.captureWorks = false
        let center = PermissionCenter(system: system)
        await center.refresh()
        #expect(center.screenRecording == .missing)

        system.answer?.screenRecording = true
        await center.refresh()
        #expect(center.screenRecording == .needsRelaunch)
        #expect(await center.canRecordScreen() == false)

        // Not retried on every read, only once something may have changed.
        #expect(system.captureCalls == 1)
        system.captureWorks = true
        center.setNeedsRefresh()
        await center.refresh()
        #expect(await center.canRecordScreen())
    }

    @Test func shortcutsThatWouldBlockOtherAppsAreRefused() {
        #expect(!GlobalHotkeyService.isAllowed(.command))
        #expect(!GlobalHotkeyService.isAllowed([.command, .shift]))
        #expect(GlobalHotkeyService.isAllowed([.command, .option]))
        #expect(GlobalHotkeyService.isAllowed([.control, .option, .command]))
    }

    @Test func wallpaperInAProtectedFolderIsNotRead() {
        let home = FileManager.default.homeDirectoryForCurrentUser
        #expect(MacSystemInfo.isInPromptingFolder(home.appendingPathComponent("Desktop/a.jpg")))
        #expect(!MacSystemInfo.isInPromptingFolder(URL(fileURLWithPath: "/System/Library/Desktop Pictures/a.heic")))
    }

    /// Capturing without access makes macOS show a prompt.
    @Test func checkingNeverCapturesWithoutAccess() async {
        let center = PermissionCenter(system: system)
        for _ in 0..<3 { await center.refresh() }
        #expect(await center.canRecordScreen() == false)
        #expect(system.captureCalls == 0)
    }

    @Test func noAnswerKeepsTheLastState() async {
        system.answer = PermissionProbe(screenRecording: true, fullControl: true, someControl: true)
        let center = PermissionCenter(system: system)
        await center.refresh()
        system.answer = nil
        await center.refresh()
        #expect(center.screenRecording == .granted)
        #expect(center.control == .granted)
    }

    @Test func instanceGuardWaitsForAnExitingCopy() throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/sleep")
        process.arguments = ["0.3"]
        try process.run()
        // A child stays a zombie until reaped, unlike an app launchd owns.
        Thread.detachNewThread { process.waitUntilExit() }
        #expect(InstanceGuard.waitForExit(of: process.processIdentifier, timeout: 5))
        #expect(!InstanceGuard.waitForExit(of: ProcessInfo.processInfo.processIdentifier, timeout: 0.1))
    }
}
