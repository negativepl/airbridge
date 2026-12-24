import SwiftUI

/// The permission rows of a grouped form, the same in the onboarding, in
/// Settings and on the screen sharing tab. Their state follows System Settings
/// live for as long as they are on screen.
struct PermissionRows: View {
    enum Kind: CaseIterable { case notifications, screenRecording, control }
    var kinds = Kind.allCases

    private let center = PermissionCenter.shared
    private var isPL: Bool { L10n.isPL }

    var body: some View {
        ForEach(kinds, id: \.self) { kind in
            switch kind {
            case .notifications: notificationsRow
            case .screenRecording: screenRecordingRow
            case .control: controlRow
            }
        }
    }

    // MARK: - Rows

    private var notificationsRow: some View {
        row(icon: "bell.badge",
            title: isPL ? "Powiadomienia" : "Notifications",
            why: isPL ? "Powiadomienia z telefonu na Macu" : "Phone notifications on your Mac") {
            switch center.notifications {
            case .unknown: EmptyView()
            case .granted: grantedMark
            case .notAsked: Button(isPL ? "Przyznaj…" : "Grant…") { center.requestNotifications() }
            case .denied: Button(openSettingsTitle) { center.requestNotifications() }
            }
        }
    }

    private var screenRecordingRow: some View {
        row(icon: "record.circle",
            title: isPL ? "Nagrywanie ekranu" : "Screen Recording",
            why: center.screenRecording == .needsRelaunch
                ? (isPL ? "Przyznano. Uruchom AirBridge ponownie." : "Granted. Relaunch AirBridge.")
                : (isPL ? "Wyświetlanie ekranu Maca na telefonie" : "Showing your Mac screen on your phone")) {
            switch center.screenRecording {
            case .unknown: EmptyView()
            case .granted: grantedMark
            case .missing:
                PermissionHelp(text: screenRecordingHelp)
                Button(isPL ? "Przyznaj…" : "Grant…") { center.requestScreenRecording() }
            case .needsRelaunch: Button(isPL ? "Uruchom ponownie" : "Relaunch") { AppRelauncher.relaunch() }
            }
        }
    }

    private var controlRow: some View {
        row(icon: "cursorarrow.click",
            title: isPL ? "Sterowanie Makiem" : "Mac Control",
            why: center.control == .limited
                ? (isPL ? "Dostęp tylko do wybranych aplikacji" : "Access to chosen apps only")
                : (isPL ? "Mysz i klawiatura Maca z telefonu" : "Your Mac's mouse and keyboard from the phone")) {
            switch center.control {
            case .unknown: EmptyView()
            case .granted: grantedMark
            case .missing, .limited:
                PermissionHelp(text: controlHelp)
                Button(isPL ? "Przyznaj…" : "Grant…") { center.requestControl() }
            }
        }
    }

    // MARK: - What to do in System Settings

    // Behind a help button: System Settings covers the window right after the
    // click, so text in the row would only push the others down unread.

    private var screenRecordingHelp: String {
        isPL ? "Włącz AirBridge na górnej liście w Ustawieniach systemowych. Jeśli go tam nie ma, kliknij + i wybierz AirBridge z folderu Aplikacje."
             : "Turn on AirBridge in the upper list in System Settings. If it is not there, click + and choose AirBridge from Applications."
    }

    private var controlHelp: String {
        if #available(macOS 27.3, *) {
            return isPL ? "W Ustawieniach systemowych kliknij +, wybierz AirBridge, a następnie „Obejście ochrony systemowej”. Daje to aplikacji kontrolę nad całym Makiem. Wyświetlanie ekranu działa bez tej zgody."
                        : "In System Settings, click +, choose AirBridge, then “Override System Protections”. This gives the app control of your whole Mac. Viewing the screen works without it."
        }
        return isPL ? "Włącz AirBridge na liście w Ustawieniach systemowych. Wyświetlanie ekranu działa bez tej zgody."
                    : "Turn on AirBridge in the list in System Settings. Viewing the screen works without it."
    }

    // MARK: - Pieces

    private var openSettingsTitle: String { isPL ? "Otwórz Ustawienia…" : "Open Settings…" }

    private var grantedMark: some View {
        Image(systemName: "checkmark.circle.fill")
            .foregroundStyle(.green)
            .accessibilityLabel(isPL ? "Przyznano" : "Granted")
    }

    private func row<Trailing: View>(icon: String, title: String, why: String,
                                     @ViewBuilder trailing: () -> Trailing) -> some View {
        LabeledContent {
            HStack { trailing() }
        } label: {
            Label {
                Text(title)
                Text(why)
            } icon: {
                Image(systemName: icon).foregroundStyle(.tint)
            }
        }
    }
}

/// The system help button, with the steps in a popover.
private struct PermissionHelp: View {
    let text: String
    @State private var isShown = false

    var body: some View {
        HelpLink { isShown = true }
            .popover(isPresented: $isShown, arrowEdge: .bottom) {
                // The row's value style would otherwise carry over: grey, to the right.
                Text(text)
                    .foregroundStyle(Color.primary)
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(width: 280, alignment: .leading)
                    .padding()
            }
    }
}
