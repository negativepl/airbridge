#if DEBUG
import Foundation
import CoreGraphics
import ImageIO
import UniformTypeIdentifiers

/// Pictures drawn in code for demo mode: soft landscapes, seascapes, dunes,
/// night lights and abstract colour fields. Deterministic per seed, so a
/// photo's thumbnail and its full preview show the same picture.
enum DemoImages {

    enum Scene: CaseIterable { case mountains, sea, dunes, lights, bloom, lake }

    struct Palette {
        let skyTop: (CGFloat, CGFloat, CGFloat)
        let skyBottom: (CGFloat, CGFloat, CGFloat)
        let sun: (CGFloat, CGFloat, CGFloat)
        let ground: (CGFloat, CGFloat, CGFloat)
    }

    static let palettes: [Palette] = [
        // Golden hour
        Palette(skyTop: (0.99, 0.80, 0.55), skyBottom: (0.97, 0.52, 0.40), sun: (1.0, 0.95, 0.80), ground: (0.35, 0.20, 0.30)),
        // Dusk violet
        Palette(skyTop: (0.27, 0.24, 0.52), skyBottom: (0.95, 0.56, 0.50), sun: (1.0, 0.86, 0.70), ground: (0.16, 0.13, 0.28)),
        // Clear morning
        Palette(skyTop: (0.47, 0.70, 0.93), skyBottom: (0.86, 0.93, 0.98), sun: (1.0, 0.99, 0.92), ground: (0.20, 0.36, 0.42)),
        // Mint and peach
        Palette(skyTop: (0.70, 0.90, 0.88), skyBottom: (0.99, 0.89, 0.78), sun: (1.0, 0.97, 0.88), ground: (0.27, 0.45, 0.43)),
        // Blue hour
        Palette(skyTop: (0.08, 0.15, 0.34), skyBottom: (0.42, 0.55, 0.78), sun: (0.95, 0.93, 0.85), ground: (0.05, 0.09, 0.20)),
        // Rose
        Palette(skyTop: (0.96, 0.72, 0.78), skyBottom: (0.99, 0.88, 0.80), sun: (1.0, 0.97, 0.92), ground: (0.46, 0.28, 0.38)),
        // Desert noon
        Palette(skyTop: (0.38, 0.62, 0.88), skyBottom: (0.93, 0.85, 0.74), sun: (1.0, 0.98, 0.90), ground: (0.78, 0.52, 0.32)),
    ]

    // MARK: - Encoding

    static func jpeg(width: Int, height: Int, seed: UInt64, scene: Scene? = nil, palette: Int? = nil, quality: CGFloat = 0.86) -> Data? {
        guard let image = draw(width: width, height: height, seed: seed, scene: scene, palette: palette) else { return nil }
        let data = NSMutableData()
        guard let dest = CGImageDestinationCreateWithData(data, UTType.jpeg.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(dest, image, [kCGImageDestinationLossyCompressionQuality: quality] as CFDictionary)
        guard CGImageDestinationFinalize(dest) else { return nil }
        return data as Data
    }

    // MARK: - Drawing

    static func draw(width: Int, height: Int, seed: UInt64, scene: Scene? = nil, palette paletteIndex: Int? = nil) -> CGImage? {
        guard let ctx = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        var rng = DemoRNG(seed: seed)
        let w = CGFloat(width), h = CGFloat(height)
        let kind = scene ?? Scene.allCases[Int(rng.next() % UInt64(Scene.allCases.count))]
        let picked = Int(rng.next() % UInt64(palettes.count))
        let palette = palettes[paletteIndex ?? picked]
        switch kind {
        case .mountains: mountains(ctx, w, h, palette, &rng)
        case .sea: sea(ctx, w, h, palette, &rng)
        case .dunes: dunes(ctx, w, h, palette, &rng)
        case .lights: lights(ctx, w, h, &rng)
        case .bloom: bloom(ctx, w, h, palette, &rng)
        case .lake: lake(ctx, w, h, palette, &rng)
        }
        return ctx.makeImage()
    }

    private static func color(_ c: (CGFloat, CGFloat, CGFloat), _ a: CGFloat = 1) -> CGColor {
        CGColor(srgbRed: c.0, green: c.1, blue: c.2, alpha: a)
    }

    private static func mix(_ a: (CGFloat, CGFloat, CGFloat), _ b: (CGFloat, CGFloat, CGFloat), _ t: CGFloat) -> (CGFloat, CGFloat, CGFloat) {
        (a.0 + (b.0 - a.0) * t, a.1 + (b.1 - a.1) * t, a.2 + (b.2 - a.2) * t)
    }

    private static func linear(_ ctx: CGContext, from top: (CGFloat, CGFloat, CGFloat), to bottom: (CGFloat, CGFloat, CGFloat),
                               rect: CGRect) {
        let colors = [color(top), color(bottom)] as CFArray
        guard let gradient = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB), colors: colors, locations: [0, 1]) else { return }
        ctx.saveGState()
        ctx.clip(to: rect)
        ctx.drawLinearGradient(gradient, start: CGPoint(x: rect.midX, y: rect.maxY), end: CGPoint(x: rect.midX, y: rect.minY), options: [])
        ctx.restoreGState()
    }

    private static func glow(_ ctx: CGContext, at p: CGPoint, radius: CGFloat, _ c: (CGFloat, CGFloat, CGFloat), alpha: CGFloat) {
        let colors = [color(c, alpha), color(c, 0)] as CFArray
        guard let gradient = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB), colors: colors, locations: [0, 1]) else { return }
        ctx.drawRadialGradient(gradient, startCenter: p, startRadius: 0, endCenter: p, endRadius: radius, options: [])
    }

    private static func disc(_ ctx: CGContext, at p: CGPoint, radius: CGFloat, _ c: (CGFloat, CGFloat, CGFloat), alpha: CGFloat = 1) {
        ctx.setFillColor(color(c, alpha))
        ctx.fillEllipse(in: CGRect(x: p.x - radius, y: p.y - radius, width: radius * 2, height: radius * 2))
    }

    /// A smooth ridge line across the picture, filled down to the bottom.
    private static func ridge(_ ctx: CGContext, w: CGFloat, base: CGFloat, amplitude: CGFloat, roughness: Int,
                              _ c: (CGFloat, CGFloat, CGFloat), _ rng: inout DemoRNG) {
        var points: [CGPoint] = []
        var y = base
        for i in 0...roughness {
            y += (rng.unit() - 0.5) * amplitude
            y = min(max(y, base - amplitude * 1.6), base + amplitude * 1.6)
            points.append(CGPoint(x: w * CGFloat(i) / CGFloat(roughness), y: y))
        }
        let path = CGMutablePath()
        path.move(to: CGPoint(x: 0, y: 0))
        path.addLine(to: points[0])
        for i in 1..<points.count {
            let mid = CGPoint(x: (points[i - 1].x + points[i].x) / 2, y: (points[i - 1].y + points[i].y) / 2)
            path.addQuadCurve(to: mid, control: points[i - 1])
        }
        path.addLine(to: points[points.count - 1])
        path.addLine(to: CGPoint(x: w, y: 0))
        path.closeSubpath()
        ctx.setFillColor(color(c))
        ctx.addPath(path)
        ctx.fillPath()
    }

    private static func mountains(_ ctx: CGContext, _ w: CGFloat, _ h: CGFloat, _ p: Palette, _ rng: inout DemoRNG) {
        linear(ctx, from: p.skyTop, to: p.skyBottom, rect: CGRect(x: 0, y: 0, width: w, height: h))
        let sun = CGPoint(x: w * (0.25 + rng.unit() * 0.5), y: h * (0.5 + rng.unit() * 0.2))
        let r = min(w, h) * 0.08
        glow(ctx, at: sun, radius: r * 6, p.sun, alpha: 0.55)
        disc(ctx, at: sun, radius: r, p.sun)
        let layers = 4
        for i in 0..<layers {
            let t = CGFloat(i) / CGFloat(layers - 1)
            let c = mix(mix(p.skyBottom, p.ground, 0.35), p.ground, t)
            ridge(ctx, w: w, base: h * (0.52 - 0.11 * CGFloat(i)), amplitude: h * (0.10 - 0.012 * CGFloat(i)),
                  roughness: 9 + i * 3, c, &rng)
        }
    }

    private static func sea(_ ctx: CGContext, _ w: CGFloat, _ h: CGFloat, _ p: Palette, _ rng: inout DemoRNG) {
        let horizon = h * (0.36 + rng.unit() * 0.12)
        linear(ctx, from: p.skyTop, to: p.skyBottom, rect: CGRect(x: 0, y: horizon, width: w, height: h - horizon))
        let sun = CGPoint(x: w * (0.3 + rng.unit() * 0.4), y: horizon + h * (0.08 + rng.unit() * 0.12))
        let r = min(w, h) * 0.07
        glow(ctx, at: sun, radius: r * 7, p.sun, alpha: 0.5)
        disc(ctx, at: sun, radius: r, p.sun)
        // A far headland; the water is drawn over its lower part.
        ridge(ctx, w: w * 0.45, base: horizon + h * 0.025, amplitude: h * 0.03, roughness: 6, mix(p.skyBottom, p.ground, 0.5), &rng)
        let water = mix(p.skyTop, p.ground, 0.55)
        linear(ctx, from: mix(p.skyBottom, water, 0.55), to: water, rect: CGRect(x: 0, y: 0, width: w, height: horizon))
        // The sun's path on the water.
        for i in 0..<18 {
            let y = horizon - CGFloat(i + 1) * horizon / 20
            let half = r * (0.6 + CGFloat(i) * 0.12) * (0.6 + rng.unit() * 0.8)
            ctx.setFillColor(color(p.sun, 0.55 - CGFloat(i) * 0.025))
            ctx.fill(CGRect(x: sun.x - half, y: y, width: half * 2, height: max(2, h * 0.006)))
        }
    }

    private static func dunes(_ ctx: CGContext, _ w: CGFloat, _ h: CGFloat, _ p: Palette, _ rng: inout DemoRNG) {
        linear(ctx, from: p.skyTop, to: p.skyBottom, rect: CGRect(x: 0, y: 0, width: w, height: h))
        let sun = CGPoint(x: w * (0.2 + rng.unit() * 0.6), y: h * 0.72)
        glow(ctx, at: sun, radius: min(w, h) * 0.4, p.sun, alpha: 0.5)
        let sand: [(CGFloat, CGFloat, CGFloat)] = [(0.95, 0.76, 0.55), (0.88, 0.62, 0.42), (0.80, 0.50, 0.34), (0.66, 0.38, 0.28)]
        for (i, c) in sand.enumerated() {
            let base = h * (0.5 - 0.12 * CGFloat(i))
            let amp = h * 0.05
            let phase = rng.unit() * .pi * 2
            let freq = 1.2 + rng.unit() * 1.5
            let path = CGMutablePath()
            path.move(to: CGPoint(x: 0, y: 0))
            for s in 0...60 {
                let x = w * CGFloat(s) / 60
                let y = base + sin(CGFloat(s) / 60 * .pi * freq + phase) * amp
                path.addLine(to: CGPoint(x: x, y: y))
            }
            path.addLine(to: CGPoint(x: w, y: 0))
            path.closeSubpath()
            ctx.setFillColor(color(mix(c, p.skyBottom, 0.15)))
            ctx.addPath(path)
            ctx.fillPath()
        }
    }

    private static func lights(_ ctx: CGContext, _ w: CGFloat, _ h: CGFloat, _ rng: inout DemoRNG) {
        linear(ctx, from: (0.06, 0.06, 0.16), to: (0.20, 0.10, 0.24), rect: CGRect(x: 0, y: 0, width: w, height: h))
        let warm: [(CGFloat, CGFloat, CGFloat)] = [(1.0, 0.75, 0.40), (1.0, 0.55, 0.45), (0.95, 0.85, 0.60), (0.55, 0.70, 1.0), (0.95, 0.45, 0.70)]
        for _ in 0..<46 {
            let c = warm[Int(rng.next() % UInt64(warm.count))]
            let p = CGPoint(x: rng.unit() * w, y: rng.unit() * h)
            let r = min(w, h) * (0.02 + rng.unit() * 0.08)
            glow(ctx, at: p, radius: r * 1.6, c, alpha: 0.18)
            disc(ctx, at: p, radius: r, c, alpha: 0.10 + rng.unit() * 0.25)
        }
    }

    private static func bloom(_ ctx: CGContext, _ w: CGFloat, _ h: CGFloat, _ p: Palette, _ rng: inout DemoRNG) {
        linear(ctx, from: p.skyBottom, to: mix(p.skyTop, p.ground, 0.3), rect: CGRect(x: 0, y: 0, width: w, height: h))
        let colors = [p.skyTop, p.sun, p.skyBottom, mix(p.ground, p.skyTop, 0.4)]
        for i in 0..<7 {
            let c = colors[i % colors.count]
            let pt = CGPoint(x: rng.unit() * w, y: rng.unit() * h)
            glow(ctx, at: pt, radius: max(w, h) * (0.25 + rng.unit() * 0.35), c, alpha: 0.65)
        }
    }

    private static func lake(_ ctx: CGContext, _ w: CGFloat, _ h: CGFloat, _ p: Palette, _ rng: inout DemoRNG) {
        let shore = (h * 0.42).rounded()
        linear(ctx, from: p.skyTop, to: p.skyBottom, rect: CGRect(x: 0, y: shore, width: w, height: h - shore))
        let sun = CGPoint(x: w * (0.3 + rng.unit() * 0.4), y: shore + h * 0.22)
        glow(ctx, at: sun, radius: min(w, h) * 0.35, p.sun, alpha: 0.5)
        disc(ctx, at: sun, radius: min(w, h) * 0.05, p.sun)
        let greens: [(CGFloat, CGFloat, CGFloat)] = [(0.42, 0.58, 0.52), (0.26, 0.44, 0.40), (0.16, 0.30, 0.30)]
        ctx.saveGState()
        ctx.clip(to: CGRect(x: 0, y: shore, width: w, height: h - shore))
        ctx.translateBy(x: 0, y: shore)
        for (i, c) in greens.enumerated() {
            ridge(ctx, w: w, base: h * (0.2 - 0.06 * CGFloat(i)), amplitude: h * 0.06, roughness: 8 + i * 2, mix(c, p.skyBottom, 0.25), &rng)
        }
        ctx.restoreGState()
        // The water mirrors the land above it, a little darker.
        if let snapshot = ctx.makeImage(),
           let above = snapshot.cropping(to: CGRect(x: 0, y: 0, width: w, height: h - shore)) {
            ctx.saveGState()
            ctx.translateBy(x: 0, y: shore)
            ctx.scaleBy(x: 1, y: -1)
            ctx.draw(above, in: CGRect(x: 0, y: 0, width: w, height: h - shore))
            ctx.restoreGState()
        }
        ctx.setFillColor(color(p.ground, 0.35))
        ctx.fill(CGRect(x: 0, y: 0, width: w, height: shore))
        for _ in 0..<14 {
            let y = rng.unit() * shore
            let x = rng.unit() * w * 0.8
            ctx.setFillColor(color(p.sun, 0.12))
            ctx.fill(CGRect(x: x, y: y, width: w * (0.1 + rng.unit() * 0.3), height: max(1, h * 0.003)))
        }
    }
}

/// SplitMix64: a tiny deterministic generator, so a seed always draws the
/// same picture.
struct DemoRNG {
    private var state: UInt64
    init(seed: UInt64) { state = seed &+ 0x9E37_79B9_7F4A_7C15 }
    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
    mutating func unit() -> CGFloat { CGFloat(next() >> 11) / CGFloat(1 << 53) }
}
#endif
