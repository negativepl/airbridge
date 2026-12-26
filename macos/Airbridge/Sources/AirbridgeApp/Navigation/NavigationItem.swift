import Foundation

enum NavigationItem: String, CaseIterable, Identifiable, Hashable {
    case home
    case gallery
    case files
    case messages
    case mirror
    case settings

    var id: String { rawValue }

    var iconName: String {
        switch self {
        case .home: return "house.fill"
        case .gallery: return "photo.on.rectangle"
        case .files: return "folder.fill"
        case .messages: return "message.fill"
        case .mirror: return "iphone.gen3.radiowaves.left.and.right"
        case .settings: return "gearshape.fill"
        }
    }

    var title: String {
        switch self {
        case .home: return String(localized: "Home")
        case .gallery: return String(localized: "Gallery")
        case .files: return String(localized: "Files")
        case .messages: return String(localized: "Messages")
        case .mirror: return String(localized: "Screen Sharing")
        case .settings: return String(localized: "Settings")
        }
    }

    static var topItems: [NavigationItem] {
        [.home, .gallery, .files, .messages, .mirror, .settings]
    }
}
