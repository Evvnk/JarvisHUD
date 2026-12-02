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

enum CoreRenderer {
    static func draw(_ ctx: GraphicsContext, size: CGSize, t: Double, state: AssistantState, level: Double) {
        let c = CGPoint(x: size.width / 2, y: size.height / 2)
        let R = min(size.width, size.height) / 2 - 4
        let accent = state.color
        let base = Theme.cyan
        let speed: Double = state.isBusy ? 3.2 : (state == .listening ? 1.7 : 1.0)
        let dim: Double = (state == .offline) ? 0.45 : 1.0

        func point(_ deg: Double, _ r: CGFloat) -> CGPoint {
            let a = deg * .pi / 180
            return CGPoint(x: c.x + cos(a) * r, y: c.y + sin(a) * r)
        }
        func circle(_ r: CGFloat) -> Path {
            Path(ellipseIn: CGRect(x: c.x - r, y: c.y - r, width: 2 * r, height: 2 * r))
        }
        func arc(_ r: CGFloat, _ start: Double, _ sweep: Double) -> Path {
            var p = Path()
            p.addArc(center: c, radius: r, startAngle: .degrees(start), endAngle: .degrees(start + sweep), clockwise: false)
            return p
        }

        // Halo de fond
        ctx.fill(circle(R), with: .radialGradient(
            Gradient(colors: [accent.opacity(0.10 * dim), .clear]),
            center: c, startRadius: R * 0.2, endRadius: R))

        // 1. Couronne graduée extérieure
        let rot1 = t * 4 * speed
        var ticks = Path()
        for i in 0..<120 {
            let deg = Double(i) * 3 + rot1
            let long = i % 10 == 0
            ticks.move(to: point(deg, R))
            ticks.addLine(to: point(deg, R - (long ? 13 : 5)))
        }
        ctx.stroke(ticks, with: .color(base.opacity(0.38 * dim)), lineWidth: 1)
        ctx.stroke(circle(R + 3), with: .color(base.opacity(0.16 * dim)), lineWidth: 1)

        // 2. Repère de balayage ambre
        ctx.stroke(arc(R * 0.935, t * 72 * speed, 14),
                   with: .color(Theme.amber.opacity(0.9 * dim)),
                   style: StrokeStyle(lineWidth: 2.2, lineCap: .round))

        // 3. Arcs segmentés principaux
        let rot2 = -t * 18 * speed
        for k in 0..<3 {
            ctx.stroke(arc(R * 0.86, rot2 + Double(k) * 120, 76),
                       with: .color(accent.opacity(0.9 * dim)),
                       style: StrokeStyle(lineWidth: 3.2, lineCap: .round))
        }
        for k in 0..<8 {
            ctx.stroke(arc(R * 0.80, -rot2 * 0.55 + Double(k) * 45, 24),
                       with: .color(base.opacity(0.34 * dim)), lineWidth: 1)
        }

        // 4. Anneau pointillé
        ctx.stroke(circle(R * 0.72), with: .color(base.opacity(0.45 * dim)),
                   style: StrokeStyle(lineWidth: 2, dash: [2, 7], dashPhase: t * 14 * speed))

        // 5. Satellites
        for k in 0..<6 {
            let p = point(Double(k) * 60 + t * 28 * speed, R * 0.65)
            ctx.fill(Path(ellipseIn: CGRect(x: p.x - 2, y: p.y - 2, width: 4, height: 4)),
                     with: .color(base.opacity(0.85 * dim)))
        }

        // 6. Spectre radial (réagit au micro et à la voix de Jarvis)
        let count = 96
        let activity = state == .idle || state == .offline ? 1.5 : 6.0
        var bars = Path()
        for i in 0..<count {
            let deg = Double(i) / Double(count) * 360 - 90
            let w1 = sin(Double(i) * 0.9 + t * 5.0) * 0.5 + 0.5
            let w2 = sin(Double(i) * 0.37 - t * 3.1) * 0.5 + 0.5
            let amp = 3 + (level * 40 + activity) * w1 * w2
            bars.move(to: point(deg, R * 0.47))
            bars.addLine(to: point(deg, R * 0.47 + amp))
        }
        ctx.stroke(bars, with: .color(accent.opacity(0.75 * dim)),
                   style: StrokeStyle(lineWidth: 2, lineCap: .round))

        // 7. Orbe central
        let pulse = 1 + level * 0.2 + sin(t * 2.1) * 0.025
        let orb = R * 0.33 * pulse
        var glow = ctx
        glow.addFilter(.blur(radius: 22))
        glow.fill(circle(orb * 1.15), with: .color(accent.opacity((0.35 + level * 0.35) * dim)))
        ctx.fill(circle(orb), with: .radialGradient(
            Gradient(colors: [.white.opacity(0.95 * dim), accent.opacity(0.85 * dim), accent.opacity(0.18 * dim), .clear]),
            center: c, startRadius: 0, endRadius: orb))
        ctx.stroke(circle(orb * 1.14), with: .color(accent.opacity(0.6 * dim)), lineWidth: 1)
        ctx.stroke(arc(orb * 1.3, -t * 40 * speed, 50), with: .color(accent.opacity(0.7 * dim)), lineWidth: 1.4)
        ctx.stroke(arc(orb * 1.3, -t * 40 * speed + 180, 50), with: .color(accent.opacity(0.7 * dim)), lineWidth: 1.4)

        // 8. Réticule
        var cross = Path()
        for deg in stride(from: 0.0, to: 360.0, by: 90.0) {
            cross.move(to: point(deg, R * 1.0 + 6))
            cross.addLine(to: point(deg, R * 1.0 + 16))
        }
        ctx.stroke(cross, with: .color(base.opacity(0.5 * dim)), lineWidth: 1)
    }
}
