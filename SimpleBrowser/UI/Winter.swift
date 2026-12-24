import SwiftUI

/// Snow and a quiet landscape behind the start page (colors of the PC's winter.css).
struct WinterBackground: View {
    @Environment(\.palette) var p

    var body: some View {
        let c = WinterColors.make(bunt: p.bunt, dark: p.dark)
        ZStack {
            LinearGradient(colors: c.sky, startPoint: .top, endPoint: .bottom)
            Canvas { ctx, size in Landscape.draw(ctx, size, c) }
            SnowView(color: c.flake, rim: c.rim)
        }
        .ignoresSafeArea()
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

struct WinterColors {
    let sky: [Color]
    let back, front1, front2, tree, white, flake, rim: Color
    let lights: [Color]

    static func make(bunt: Bool, dark: Bool) -> WinterColors {
        let lights = dark ? [Color(hex: 0xCFC3F7), Color(hex: 0xF9CDB8), Color(hex: 0xBFE6D5)]
            : [Color(hex: 0xB9A9F2), Color(hex: 0xF0A585), Color(hex: 0x7FC9A9)]
        func make(_ sky: [UInt32], _ back: UInt32, _ f1: UInt32, _ f2: UInt32, _ tree: UInt32, _ white: UInt32,
                  _ flake: UInt32, _ rim: Color) -> WinterColors {
            WinterColors(sky: sky.map { Color(hex: $0) }, back: Color(hex: back), front1: Color(hex: f1), front2: Color(hex: f2),
                         tree: Color(hex: tree), white: Color(hex: white), flake: Color(hex: flake), rim: rim, lights: lights)
        }
        switch (bunt, dark) {
        case (true, false):
            return make([0xC6D6EE, 0xDBE6F5, 0xEEF3F9], 0xD3DFF0, 0xFFFFFF, 0xE9F0F9, 0xA9C0D8, 0xF8FAFD, 0xFFFFFF, Color(hex: 0x5872A0, alpha: 0.3))
        case (true, true):
            return make([0x0F1522, 0x151B28, 0x191D28], 0x1E2738, 0x35415A, 0x232C3F, 0x141C2A, 0x4A5B78, 0xF4F7FC, .clear)
        case (false, false):
            return make([0xD8D9DA, 0xE8E8E8, 0xF5F4F2], 0xDEDEDD, 0xFFFFFF, 0xF0EFED, 0xB9BABB, 0xFBFBFA, 0xFFFFFF, Color(hex: 0x5A5C62, alpha: 0.27))
        case (false, true):
            return make([0x131313, 0x181818, 0x1C1C1B], 0x242424, 0x383838, 0x2A2A29, 0x1A1A1A, 0x515151, 0xF8F7F5, .clear)
        }
    }
}

/// Two hills with a few firs at the bottom, one of them with lights. Drawn once, never animated.
private enum Landscape {
    /// x (0…1), height in points, with lights.
    static let firs: [(x: Double, h: Double, lights: Bool)] =
        [(0.07, 46, false), (0.16, 70, false), (0.27, 40, false), (0.72, 36, false), (0.83, 78, true), (0.94, 50, false)]

    static func draw(_ ctx: GraphicsContext, _ size: CGSize, _ c: WinterColors) {
        let w = Double(size.width), h = Double(size.height)
        let ground: Double = min(150, h * 0.2)
        let top: Double = h - ground

        var back = Path()
        back.move(to: CGPoint(x: 0, y: top + ground * 0.38))
        back.addCurve(to: CGPoint(x: w, y: top + ground * 0.2), control1: CGPoint(x: w * 0.3, y: top - ground * 0.05),
                      control2: CGPoint(x: w * 0.68, y: top + ground * 0.62))
        back.addLine(to: CGPoint(x: w, y: h))
        back.addLine(to: CGPoint(x: 0, y: h))
        back.closeSubpath()
        ctx.fill(back, with: .color(c.back))

        for f in firs { fir(ctx, w * f.x, top + ground * 0.62, f.h, c, lights: f.lights) }

        var front = Path()
        front.move(to: CGPoint(x: 0, y: top + ground * 0.62))
        front.addCurve(to: CGPoint(x: w, y: top + ground * 0.55), control1: CGPoint(x: w * 0.32, y: top + ground * 0.8),
                       control2: CGPoint(x: w * 0.7, y: top + ground * 0.42))
        front.addLine(to: CGPoint(x: w, y: h))
        front.addLine(to: CGPoint(x: 0, y: h))
        front.closeSubpath()
        ctx.fill(front, with: .linearGradient(Gradient(colors: [c.front1, c.front2]),
                                              startPoint: CGPoint(x: 0, y: top + ground * 0.5), endPoint: CGPoint(x: 0, y: h)))
    }

    /// A fir standing on x/y: three layers, each with a little snow on top.
    private static func fir(_ ctx: GraphicsContext, _ x: Double, _ y: Double, _ height: Double, _ c: WinterColors, lights: Bool) {
        let layers: [(top: Double, bottom: Double, half: Double)] = [(1, 0.62, 0.17), (0.78, 0.34, 0.25), (0.54, 0.02, 0.33)]
        for l in layers.reversed() {
            ctx.fill(cone(x, y, height, l.top, l.bottom, l.half), with: .color(c.tree))
            let mid: Double = l.top - (l.top - l.bottom) * 0.42
            ctx.fill(cone(x, y, height, l.top, mid, l.half * 0.42), with: .color(c.white.opacity(0.9)))
        }
        guard lights else { return }
        for (i, spot) in bulbs.enumerated() {
            dot(ctx, x + spot.x * height, y - spot.y * height, 1.8, c.lights[i % c.lights.count])
        }
        dot(ctx, x, y - height, 3.2, c.lights[1])
    }

    private static let bulbs: [(x: Double, y: Double)] =
        [(-0.06, 0.8), (0.07, 0.7), (-0.12, 0.55), (0.1, 0.48), (0, 0.38), (-0.2, 0.26), (0.2, 0.22), (0.04, 0.14)]

    private static func cone(_ x: Double, _ y: Double, _ height: Double, _ top: Double, _ bottom: Double, _ half: Double) -> Path {
        let tip = y - top * height, base = y - bottom * height, reach = half * height
        var path = Path()
        path.move(to: CGPoint(x: x, y: tip))
        path.addLine(to: CGPoint(x: x + reach, y: base))
        path.addQuadCurve(to: CGPoint(x: x - reach, y: base), control: CGPoint(x: x, y: base + 0.08 * height))
        path.closeSubpath()
        return path
    }

    private static func dot(_ ctx: GraphicsContext, _ x: Double, _ y: Double, _ r: Double, _ color: Color) {
        ctx.fill(Path(ellipseIn: CGRect(x: x - r, y: y - r, width: r * 2, height: r * 2)), with: .color(color))
    }
}

/// Where a flake is at a given time: a plain function, so nothing has to be stored or updated
/// between two pictures.
struct Flake {
    let x, y, depth, radius, speed, sway, phase: Double

    /// `count` flakes, always the same ones.
    static func field(_ count: Int) -> [Flake] {
        var seed: UInt64 = 0x51_4D_50_4C
        func random() -> Double { // xorshift
            seed ^= seed << 13
            seed ^= seed >> 7
            seed ^= seed << 17
            return Double(seed % 100_000) / 100_000
        }
        return (0..<count).map { _ in
            let z = pow(random(), 1.3)
            return Flake(x: random(), y: random(), depth: z, radius: 1.1 + z * 2, speed: 15 + z * 32 + random() * 8,
                         sway: 5 + random() * 11, phase: random() * 6.28)
        }
    }

    func position(at t: Double, in size: CGSize) -> CGPoint {
        let w = Double(size.width) + 24, h = Double(size.height) + 24
        let wind: Double = 26 * sin(t * 0.09) * (0.35 + 0.85 * depth)
        let swing: Double = sway * sin(phase + t * (0.5 + 0.5 * depth))
        let px: Double = x * w + swing + wind
        let py: Double = y * h + speed * t
        return CGPoint(x: Self.wrap(px, w) - 12, y: Self.wrap(py, h) - 12)
    }

    private static func wrap(_ v: Double, _ limit: Double) -> Double {
        guard limit > 0 else { return 0 }
        let r = v.truncatingRemainder(dividingBy: limit)
        return r < 0 ? r + limit : r
    }
}

/// Falling snow. It costs nothing while nobody looks: after a while it stands still, and with
/// Reduce Motion or Low Power Mode it never moves.
private struct SnowView: View {
    let color: Color
    let rim: Color
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var phase
    @State private var falling = true
    @State private var start = Date()

    private static let flakes = Flake.field(46)
    private static let seconds: UInt64 = 40

    var body: some View {
        let still = !falling || reduceMotion || phase != .active || ProcessInfo.processInfo.isLowPowerModeEnabled
        TimelineView(.animation(minimumInterval: 1.0 / 30, paused: still)) { tl in
            Canvas { ctx, size in
                let t = tl.date.timeIntervalSince(start)
                for f in Self.flakes {
                    let at = f.position(at: t, in: size)
                    let r = CGFloat(f.radius)
                    let dot = Path(ellipseIn: CGRect(x: at.x - r, y: at.y - r, width: r * 2, height: r * 2))
                    ctx.fill(dot, with: .color(color.opacity(0.45 + 0.5 * f.depth)))
                    if f.depth > 0.4 { ctx.stroke(dot, with: .color(rim), lineWidth: 0.5) }
                }
            }
        }
        .task(id: phase) {
            guard phase == .active else { return }
            falling = true
            try? await Task.sleep(nanoseconds: Self.seconds * 1_000_000_000)
            if !Task.isCancelled { falling = false }
        }
    }
}
