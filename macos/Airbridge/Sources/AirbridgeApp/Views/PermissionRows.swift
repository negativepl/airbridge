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
            why: isPL ? "Wyświetlanie ekranu Maca na telefonie" : "Showing your Mac screen on your phone",
            hint: screenRecordingHint) {
            switch center.screenRecording {
            case .unknown: EmptyView()
            case .granted: grantedMark
            case .missing: Button(center.askedScreenRecording ? openSettingsTitle : (isPL ? "Przyznaj…" : "Grant…")) { center.requestScreenRecording() }
            case .needsRelaunch: Button(isPL ? "Uruchom ponownie" : "Relaunch") { AppRelauncher.relaunch() }
            }
        }
    }

    private var controlRow: some View {
        row(icon: "cursorarrow.click",
            title: isPL ? "Sterowanie Makiem" : "Mac Control",
            why: isPL ? "Mysz i klawiatura Maca z telefonu" : "Your Mac's mouse and keyboard from the phone",
            hint: controlHint) {
            switch center.control {
            case .unknown: EmptyView()
            case .granted: grantedMark
            case .missing: Button(center.askedControl ? openSettingsTitle : (isPL ? "Przyznaj…" : "Grant…")) { center.requestControl() }
            case .limited: Button(openSettingsTitle) { center.requestControl() }
            }
        }
    }

    // MARK: - What to do in System Settings

    private var screenRecordingHint: String? {
        switch center.screenRecording {
        case .needsRelaunch:
            return isPL ? "Uprawnienie jest przyznane. Uruchom AirBridge ponownie, aby zaczęło działać."
                        : "Access is granted. Relaunch AirBridge for it to take effect."
        case .missing where center.askedScreenRecording:
            return isPL ? "Włącz AirBridge na górnej liście w Ustawieniach systemowych. Jeśli go tam nie ma, kliknij + i wybierz AirBridge z folderu Aplikacje."
                        : "Turn on AirBridge in the upper list in System Settings. If it is not there, click + and choose AirBridge from Applications."
        default:
            return nil
        }
    }

    private var controlHint: String? {
        switch center.control {
        case .limited:
            return isPL ? "AirBridge ma dostęp tylko do wybranych aplikacji. Sterowanie z telefonu wymaga dostępu do wszystkich."
                        : "AirBridge can control chosen apps only. Control from the phone needs access to all of them."
        case .missing where center.askedControl:
            if #available(macOS 27.3, *) {
                return isPL ? "W Ustawieniach systemowych kliknij +, wybierz AirBridge, a następnie „Obejście ochrony systemowej”. Daje to aplikacji kontrolę nad całym Makiem. Wyświetlanie ekranu działa bez tej zgody."
                            : "In System Settings, click +, choose AirBridge, then “Override System Protections”. This gives the app control of your whole Mac. Viewing the screen works without it."
            }
            return isPL ? "Włącz AirBridge na liście w Ustawieniach systemowych. Wyświetlanie ekranu działa bez tej zgody."
                        : "Turn on AirBridge in the list in System Settings. Viewing the screen works without it."
        default:
            return nil
        }
    }

    // MARK: - Pieces

    private var openSettingsTitle: String { isPL ? "Otwórz Ustawienia…" : "Open Settings…" }

    private var grantedMark: some View {
        Image(systemName: "checkmark.circle.fill")
            .foregroundStyle(.green)
            .accessibilityLabel(isPL ? "Przyznano" : "Granted")
    }

    private func row<Trailing: View>(icon: String, title: String, why: String, hint: String? = nil,
                                     @ViewBuilder trailing: () -> Trailing) -> some View {
        LabeledContent {
            trailing()
        } label: {
            Label {
                Text(title)
                Text(why)
                if let hint {
                    Text(hint).fixedSize(horizontal: false, vertical: true)
                }
            } icon: {
                Image(systemName: icon).foregroundStyle(.tint)
            }
        }
    }
}
