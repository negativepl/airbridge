import AppKit
import SwiftUI

// How files come onto the shelf and the basket, and how they leave the shelf.
// Both are rare enough to be worth a little show, and neither holds anything
// up: buttons work and the other files move while it plays.

// MARK: - Landing

/// Where a file was let go: its tile sets off from there.
struct ShelfArrival: Equatable {
    /// A file shows on both; only the one it was dropped on lands it.
    enum Surface { case shelf, basket }

    let surface: Surface
    /// In the window, from its top-left corner.
    let point: CGPoint
    /// Its place among the files dropped together.
    let order: Int
    let date: Date

    /// A tile that comes up later (the shelf opened again) is simply there.
    func isFresh(on surface: Surface, at now: Date = .now) -> Bool {
        surface == self.surface && now.timeIntervalSince(date) < 1
    }
}

enum ShelfMotion {
    /// From the pointer to the slot. No bounce: it is put down, not thrown.
    static let landing: Animation = .spring(duration: 0.38, bounce: 0)
    /// Files dropped together follow one another; the last ones go as one.
    static func stagger(_ order: Int) -> Double { Double(min(order, 5)) * 0.045 }

    /// The others make room, or close the gap once the dust has begun to fly.
    static let makeRoom: Animation = .spring(duration: 0.3, bounce: 0)
    static let closeGap: Animation = .spring(duration: 0.32, bounce: 0).delay(0.12)
    /// Linear: each grain eases on its own.
    static let dissolve: Animation = .linear(duration: 0.55)
}

private struct ShelfFlight: ViewModifier, Animatable {
    nonisolated var progress: CGFloat
    let origin: CGPoint

    nonisolated var animatableData: CGFloat {
        get { progress }
        set { progress = newValue }
    }

    func body(content: Content) -> some View {
        let left = 1 - progress
        content
            .shadow(color: .black.opacity(0.45 * left), radius: 12 * left, y: 8 * left)
            .visualEffect { [origin] view, proxy in
                let slot = proxy.frame(in: .global)
                return view
                    // Held a little above the shelf, as it was under the pointer.
                    .scaleEffect(1 + 0.2 * left)
                    .offset(x: (origin.x - slot.midX) * left, y: (origin.y - slot.midY) * left)
            }
    }
}

private struct ShelfLanding: ViewModifier {
    @State private var arrival: ShelfArrival?
    @State private var progress: CGFloat
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    init(arrival: ShelfArrival?, surface: ShelfArrival.Surface) {
        let fresh = arrival.flatMap { $0.isFresh(on: surface) ? $0 : nil }
        _arrival = State(initialValue: fresh)
        _progress = State(initialValue: fresh == nil ? 1 : 0)
    }

    func body(content: Content) -> some View {
        content
            .opacity(reduceMotion ? progress : 1)
            .modifier(ShelfFlight(progress: reduceMotion ? 1 : progress, origin: arrival?.point ?? .zero))
            .onAppear {
                guard let arrival, progress == 0 else { return }
                if reduceMotion {
                    withAnimation(.easeOut(duration: 0.2)) { progress = 1 }
                    return
                }
                withAnimation(ShelfMotion.landing.delay(ShelfMotion.stagger(arrival.order))) { progress = 1 }
            }
    }
}

extension View {
    /// A file just dropped here travels from the pointer to its place.
    func landing(_ item: ShelfItem, on surface: ShelfArrival.Surface) -> some View {
        modifier(ShelfLanding(arrival: item.arrival, surface: surface))
    }
}

// MARK: - Dissolving

/// A thumbnail falling apart into grains, from its ✕ (the top-right corner)
/// across to the opposite one.
enum ShelfDust {
    static let side = 16
    private static let life = 0.48

    struct Grain: Equatable {
        /// Shift from its place, in points.
        var offset: CGSize
        var scale: Double
        var opacity: Double
    }

    /// The same grain always gets the same number, so nothing flickers.
    private static func noise(_ column: Int, _ row: Int, _ salt: Int) -> Double {
        let value = sin(Double(column * 127 + row * 311 + salt * 74) * 0.7) * 43758.5453
        return value - value.rounded(.down)
    }

    /// Nil: still part of the picture.
    static func grain(column: Int, row: Int, progress: Double) -> Grain? {
        let last = Double(side - 1)
        let distance = hypot(last - Double(column), Double(row)) / hypot(last, last)
        let start = distance * 0.42 + noise(column, row, 1) * (1 - life - 0.42)
        guard progress > start else { return nil }
        let t = min((progress - start) / life, 1)
        let eased = 1 - pow(1 - t, 3)
        return Grain(
            offset: CGSize(width: (noise(column, row, 2) - 0.4) * 30 * eased,
                           height: -(4 + noise(column, row, 3) * 20) * eased),
            scale: 1 - 0.65 * t,
            opacity: pow(1 - t, 1.5)
        )
    }

    /// The picture's colours, one a grain, row by row from the top.
    static func colors(of image: NSImage) -> [Color] {
        var pixels = [UInt8](repeating: 0, count: side * side * 4)
        let drawn = pixels.withUnsafeMutableBytes { buffer -> Bool in
            guard let space = CGColorSpace(name: CGColorSpace.sRGB),
                  let context = CGContext(data: buffer.baseAddress, width: side, height: side, bitsPerComponent: 8,
                                          bytesPerRow: side * 4, space: space,
                                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
            context.interpolationQuality = .medium
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)
            image.draw(in: fill(image.size, in: CGSize(width: side, height: side)))
            NSGraphicsContext.restoreGraphicsState()
            return true
        }
        guard drawn else { return [] }
        return stride(from: 0, to: pixels.count, by: 4).map { i in
            let alpha = Double(pixels[i + 3]) / 255
            guard alpha > 0 else { return .clear }
            return Color(.sRGB, red: Double(pixels[i]) / 255 / alpha, green: Double(pixels[i + 1]) / 255 / alpha,
                         blue: Double(pixels[i + 2]) / 255 / alpha, opacity: alpha)
        }
    }

    /// Where a picture goes to fill `size`, as `scaledToFill` lays it out.
    static func fill(_ picture: CGSize, in size: CGSize) -> CGRect {
        guard picture.width > 0, picture.height > 0 else { return CGRect(origin: .zero, size: size) }
        let scale = max(size.width / picture.width, size.height / picture.height)
        let width = picture.width * scale, height = picture.height * scale
        return CGRect(x: (size.width - width) / 2, y: (size.height - height) / 2, width: width, height: height)
    }
}

struct ShelfDustView: View {
    let image: NSImage
    let colors: [Color]
    let size: CGFloat
    let cornerRadius: CGFloat
    let progress: Double
    /// Room for the grains around the picture.
    private static let margin: CGFloat = 30

    var body: some View {
        Canvas { context, _ in
            context.translateBy(x: Self.margin, y: Self.margin)
            let square = CGSize(width: size, height: size)
            context.clip(to: Path(CGRect(origin: .zero, size: square).insetBy(dx: -Self.margin, dy: -Self.margin)))
            let cell = size / CGFloat(ShelfDust.side)
            let outline = Path(roundedRect: CGRect(origin: .zero, size: square), cornerRadius: cornerRadius, style: .continuous)
            var whole = Path()
            var grains: [(CGRect, Color)] = []
            for row in 0..<ShelfDust.side {
                for column in 0..<ShelfDust.side {
                    let rect = CGRect(x: CGFloat(column) * cell, y: CGFloat(row) * cell, width: cell, height: cell)
                    guard let grain = ShelfDust.grain(column: column, row: row, progress: progress) else {
                        whole.addRect(rect)
                        continue
                    }
                    let index = row * ShelfDust.side + column
                    guard grain.opacity > 0.01, index < colors.count, outline.contains(CGPoint(x: rect.midX, y: rect.midY)) else { continue }
                    let side = cell * grain.scale
                    grains.append((CGRect(x: rect.midX - side / 2 + grain.offset.width, y: rect.midY - side / 2 + grain.offset.height,
                                          width: side, height: side), colors[index].opacity(grain.opacity)))
                }
            }
            context.drawLayer { layer in
                layer.clip(to: outline)
                layer.clip(to: whole)
                layer.draw(Image(nsImage: image), in: ShelfDust.fill(image.size, in: square))
            }
            for (rect, color) in grains { context.fill(Path(ellipseIn: rect), with: .color(color)) }
        }
        .padding(-Self.margin)
        .frame(width: size, height: size)
        .allowsHitTesting(false)
    }
}

/// The tile on its way out. Drawn here, not in the tile: a view being removed
/// no longer hears of changes, only its transition does.
private struct ShelfDissolve: ViewModifier, Animatable {
    nonisolated var progress: Double
    let item: ShelfItem
    let size: CGFloat
    let cornerRadius: CGFloat

    nonisolated var animatableData: Double {
        get { progress }
        set { progress = newValue }
    }

    func body(content: Content) -> some View {
        content
            .opacity(progress > 0 ? 0 : 1)
            .overlay(alignment: .top) {
                if progress > 0 {
                    VStack(spacing: ShelfTile.nameSpacing) {
                        ShelfDustView(image: item.picture, colors: item.dustColors, size: size,
                                      cornerRadius: cornerRadius, progress: progress)
                        ShelfTileName(item: item, width: size)
                            .opacity(1 - min(progress * 4, 1))
                    }
                }
            }
            // The swap to the dust is a cut. Animated, the whole picture stayed
            // behind the grains and faded.
            .transaction { if progress > 0 { $0.animation = nil } }
    }
}

extension AnyTransition {
    @MainActor static func shelfDissolve(_ item: ShelfItem, size: CGFloat, cornerRadius: CGFloat) -> AnyTransition {
        .modifier(active: ShelfDissolve(progress: 1, item: item, size: size, cornerRadius: cornerRadius),
                  identity: ShelfDissolve(progress: 0, item: item, size: size, cornerRadius: cornerRadius))
        .animation(ShelfMotion.dissolve)
    }
}
