import AppKit

/// "Send to Phone" in Finder's context menu: a macOS service, declared under
/// `NSServices` in Info.plist and named in ServicesMenu.strings.
@MainActor
final class FinderSendService: NSObject {
    private let fileTransferService: FileTransferService
    private let isConnected: () -> Bool
    /// A click may start the app itself, and the phone needs a moment to
    /// connect then. Internal so tests can shorten it.
    var connectionGrace: TimeInterval = 15
    private let startedAt = Date()

    init(fileTransferService: FileTransferService, isConnected: @escaping () -> Bool) {
        self.fileTransferService = fileTransferService
        self.isConnected = isConnected
    }

    /// Finder finds the app under the port name from Info.plist. Only once the
    /// app has launched: before that AppKit is not ready for services.
    func register() {
        guard let services = Bundle.main.object(forInfoDictionaryKey: "NSServices") as? [[String: Any]],
              let port = services.first?["NSPortName"] as? String else { return }
        NSRegisterServicesProvider(self, port)
    }

    /// The name and shape are given by `NSMessage` in Info.plist.
    @objc func sendToPhone(_ pasteboard: NSPasteboard, userData: String?, error: AutoreleasingUnsafeMutablePointer<NSString>?) {
        send(Self.files(on: pasteboard))
    }

    /// What was selected; an alias stands for what it points to.
    static func files(on pasteboard: NSPasteboard) -> [URL] {
        let urls = pasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL] ?? []
        return urls.map { url in
            let isAlias = (try? url.resourceValues(forKeys: [.isAliasFileKey]).isAliasFile) == true
            guard isAlias else { return url }
            return (try? URL(resolvingAliasFileAt: url, options: [.withoutUI, .withoutMounting])) ?? url
        }
    }

    func send(_ urls: [URL]) {
        guard !urls.isEmpty else { return }
        // Finder waits for the service to return, so the work goes on after it.
        Task {
            let deadline = startedAt.addingTimeInterval(connectionGrace)
            while !isConnected(), Date() < deadline { try? await Task.sleep(for: .milliseconds(200)) }
            fileTransferService.sendPacked(urls)
        }
    }
}

/// Why something could not be sent to the phone at all.
enum SendProblem: Equatable {
    case notConnected
    case notPacked(folder: String)

    var message: String {
        let isPL = L10n.isPL
        return switch self {
        case .notConnected: isPL ? "Telefon nie jest połączony" : "The phone is not connected"
        case .notPacked(let folder): isPL ? "Nie udało się spakować folderu „\(folder)”" : "The folder “\(folder)” could not be packed"
        }
    }
}
