import SwiftUI
import AppKit

/// The phone as a round picture, like an account picture in System Settings:
/// its wallpaper when the phone has sent one (it does on connect), otherwise
/// the phone symbol on gray.
struct DeviceAvatar: View {
    let wallpaper: Data?
    var size: CGFloat = 64

    var body: some View {
        Group {
            if let wallpaper, let image = NSImage(data: wallpaper) {
                Image(nsImage: image)
                    .resizable()
                    .aspectRatio(contentMode: .fill)
            } else {
                Image(systemName: "smartphone")
                    .font(.system(size: size * 0.4, weight: .regular))
                    .foregroundStyle(.white)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(.gray)
            }
        }
        .frame(width: size, height: size)
        .clipShape(.circle)
    }
}
