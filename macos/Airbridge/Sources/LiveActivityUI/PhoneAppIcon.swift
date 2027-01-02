import AppKit
import BatteryWidgetUI

/// The phone app's icon, handed to the widget extension in the one folder its
/// sandbox may read.
public enum PhoneAppIcon {
    private static var folder: URL { BatterySnapshot.file.deletingLastPathComponent().appendingPathComponent("Icons", isDirectory: true) }

    /// Package names come from the phone: nothing in them may leave the folder.
    static func fileName(_ package: String) -> String? {
        let allowed = package.unicodeScalars.allSatisfy { CharacterSet.alphanumerics.contains($0) || "._".unicodeScalars.contains($0) }
        return allowed && !package.isEmpty && !package.hasPrefix(".") ? package + ".png" : nil
    }

    public static func save(_ png: Data, package: String, in folder: URL? = nil) throws {
        guard let name = fileName(package), !png.isEmpty else { return }
        let folder = folder ?? Self.folder
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        try png.write(to: folder.appendingPathComponent(name), options: .atomic)
    }

    public static func load(_ package: String, from folder: URL? = nil) -> NSImage? {
        guard let name = fileName(package) else { return nil }
        return NSImage(contentsOf: (folder ?? Self.folder).appendingPathComponent(name))
    }
}
