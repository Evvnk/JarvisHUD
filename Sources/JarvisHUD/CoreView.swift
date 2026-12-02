import SwiftUI

/// Le « noyau » : anneaux, graduations et spectre radial qui réagissent à la voix.
struct CoreView: View {
    let state: AssistantState
    let level: Double
    /// Temps figé pour les captures d'écran.
    var frozenTime: Double?

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 60)) { timeline in
            Canvas { ctx, size in
                let t = frozenTime ?? timeline.date.timeIntervalSinceReferenceDate
                CoreRenderer.draw(ctx, size: size, t: t, state: state, level: level)
            }
        }
    }
}

/// Le noyau = le logo vivant : la Terre, son anneau incliné, des nœuds de données qui
/// courent sur l'anneau, une atmosphère qui respire avec la voix, des étoiles qui scintillent.
enum CoreRenderer {
    static func draw(_ ctx: GraphicsContext, size: CGSize, t: Double, state: AssistantState, level: Double) {
        let c = CGPoint(x: size.width / 2, y: size.height / 2 + 6)
        let S = min(size.width, size.height)
        let accent = state.color
        let speed: Double = state.isBusy ? 3.0 : (state == .listening ? 1.6 : 1.0)
        let dim: Double = state.isFault ? 0.5 : 1.0
        let earthR = S * 0.27 * (1 + level * 0.06 + sin(t * 1.6) * 0.01)
        let tilt = -17.0 * .pi / 180
        let ringA = S * 0.47, ringB = S * 0.14

        func circle(_ r: CGFloat, at p: CGPoint = c) -> Path {
            Path(ellipseIn: CGRect(x: p.x - r, y: p.y - r, width: 2 * r, height: 2 * r))
        }
        // Point de l'anneau à l'angle a (dans le repère incliné)
        func ringPoint(_ a: Double, scale: CGFloat = 1) -> CGPoint {
            let x = cos(a) * ringA * scale, y = sin(a) * ringB * scale
            return CGPoint(x: c.x + x * cos(tilt) - y * sin(tilt), y: c.y + x * sin(tilt) + y * cos(tilt))
        }
        func ringPath(from a0: Double, to a1: Double, scale: CGFloat = 1) -> Path {
            var p = Path()
            let steps = 90
            for i in 0...steps {
                let pt = ringPoint(a0 + (a1 - a0) * Double(i) / Double(steps), scale: scale)
                i == 0 ? p.move(to: pt) : p.addLine(to: pt)
            }
            return p
        }

        // 1. Étoiles qui scintillent
        let stars: [(Double, Double, Double)] = [(-0.40, -0.36, 1.0), (0.38, -0.40, 0.7), (0.42, 0.34, 0.85),
                                                 (-0.42, 0.30, 0.55), (0.10, -0.46, 0.45), (-0.18, 0.44, 0.5)]
        for (k, s) in stars.enumerated() {
            let tw = 0.5 + 0.5 * sin(t * (1.3 + Double(k) * 0.37) + Double(k))
            let r = S * 0.022 * s.2 * (0.7 + 0.3 * tw)
            let p = CGPoint(x: c.x + s.0 * S, y: c.y + s.1 * S)
            var star = Path()
            star.move(to: CGPoint(x: p.x, y: p.y - r * 2)); star.addLine(to: CGPoint(x: p.x + r * 0.35, y: p.y - r * 0.35))
            star.addLine(to: CGPoint(x: p.x + r * 2, y: p.y)); star.addLine(to: CGPoint(x: p.x + r * 0.35, y: p.y + r * 0.35))
            star.addLine(to: CGPoint(x: p.x, y: p.y + r * 2)); star.addLine(to: CGPoint(x: p.x - r * 0.35, y: p.y + r * 0.35))
            star.addLine(to: CGPoint(x: p.x - r * 2, y: p.y)); star.addLine(to: CGPoint(x: p.x - r * 0.35, y: p.y - r * 0.35))
            star.closeSubpath()
            ctx.fill(star, with: .color(Theme.cyan.opacity((0.35 + 0.55 * tw) * dim)))
        }

        // 2. Spectre radial (micro et voix de Jarvis), derrière tout
        let count = 120
        let activity = state == .idle || state.isFault ? 1.0 : 5.0
        var bars = Path()
        for i in 0..<count {
            let a = Double(i) / Double(count) * 2 * .pi
            let w1 = sin(Double(i) * 0.8 + t * 5) * 0.5 + 0.5
            let w2 = sin(Double(i) * 0.33 - t * 2.7) * 0.5 + 0.5
            let amp = 2 + (level * 42 + activity) * w1 * w2
            let r0 = earthR * 1.16
            bars.move(to: CGPoint(x: c.x + cos(a) * r0, y: c.y + sin(a) * r0))
            bars.addLine(to: CGPoint(x: c.x + cos(a) * (r0 + amp), y: c.y + sin(a) * (r0 + amp)))
        }
        ctx.stroke(bars, with: .linearGradient(Gradient(colors: [Theme.cyan, Theme.violet]),
                                              startPoint: CGPoint(x: c.x - S / 2, y: c.y), endPoint: CGPoint(x: c.x + S / 2, y: c.y)),
                   style: StrokeStyle(lineWidth: 2, lineCap: .round))

        // 3. Moitié arrière de l'anneau (derrière la Terre)
        drawRing(ctx, back: true, ringPath: ringPath, dim: dim)

        // 4. Atmosphère qui respire avec la voix
        var glow = ctx
        glow.addFilter(.blur(radius: S * 0.04))
        glow.fill(circle(earthR * 1.08), with: .color(accent.opacity((0.35 + level * 0.45) * dim)))

        // 5. La Terre : continents verts, océans bleus (symbole Apple), ombrage jour/nuit
        ctx.fill(circle(earthR * 0.985), with: .color(Theme.land.opacity(dim)))
        var globe = ctx.resolve(Image(systemName: "globe.europe.africa.fill"))
        globe.shading = .color(Theme.ocean.opacity(dim))
        ctx.draw(globe, in: CGRect(x: c.x - earthR, y: c.y - earthR, width: 2 * earthR, height: 2 * earthR))
        ctx.fill(circle(earthR), with: .radialGradient(
            Gradient(colors: [.white.opacity(0.32), .clear, .black.opacity(0.45)]),
            center: CGPoint(x: c.x - earthR * 0.38, y: c.y - earthR * 0.45), startRadius: 0, endRadius: earthR * 1.35))

        // 6. Moitié avant de l'anneau + nœuds de données qui circulent
        drawRing(ctx, back: false, ringPath: ringPath, dim: dim)
        for k in 0..<3 {
            let a = (t * 0.45 * speed + Double(k) * 2.094).truncatingRemainder(dividingBy: 2 * .pi)
            guard sin(a) > 0 else { continue }                       // seulement devant
            let p = ringPoint(a)
            var g = ctx
            g.addFilter(.blur(radius: 6))
            g.fill(circle(9, at: p), with: .color(accent.opacity(0.9 * dim)))
            ctx.fill(circle(4.5, at: p), with: .color(.white.opacity(dim)))
        }
    }

    /// Anneau en croissant (épais devant, fin derrière), graphite avec liseré holographique.
    private static func drawRing(_ ctx: GraphicsContext, back: Bool, ringPath: (Double, Double, CGFloat) -> Path, dim: Double) {
        let range = back ? (Double.pi, 2 * Double.pi) : (0.0, Double.pi)
        for (scale, width) in [(CGFloat(1.0), CGFloat(back ? 7 : 15)), (1.13, back ? 3 : 6)] {
            let path = ringPath(range.0, range.1, scale)
            ctx.stroke(path, with: .color(Theme.graphite.opacity(0.92 * dim)),
                       style: StrokeStyle(lineWidth: width, lineCap: .round))
        }
        ctx.stroke(ringPath(range.0, range.1, 0.965),
                   with: .linearGradient(Gradient(colors: [Theme.cyan, Theme.violet]),
                                         startPoint: .zero, endPoint: CGPoint(x: 400, y: 0)),
                   style: StrokeStyle(lineWidth: 2, lineCap: .round))
    }
}
