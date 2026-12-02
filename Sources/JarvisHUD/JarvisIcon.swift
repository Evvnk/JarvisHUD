import SwiftUI

/// Logo de Jarvis, dans l'esprit des icônes macOS : carré arrondi clair,
/// un seul symbole fort au centre — le visage de Jarvis (le même que dans la notch).
struct JarvisIcon: View {
    private let cyanTop = Color(red: 0.55, green: 0.95, blue: 1.0)
    private let cyanBottom = Color(red: 0.12, green: 0.70, blue: 0.98)

    var body: some View {
        ZStack {
            // Plaque : grille d'icône macOS (824 px dans 1024), blanc légèrement dégradé
            RoundedRectangle(cornerRadius: 186, style: .continuous)
                .fill(LinearGradient(colors: [.white, Color(white: 0.925)], startPoint: .top, endPoint: .bottom))
                .overlay(
                    RoundedRectangle(cornerRadius: 186, style: .continuous)
                        .strokeBorder(LinearGradient(colors: [.white, Color(white: 0.82)], startPoint: .top, endPoint: .bottom),
                                      lineWidth: 3)
                )
                .frame(width: 824, height: 824)
                .shadow(color: .black.opacity(0.28), radius: 18, y: 12)

            // Ombre portée de la tête
            Ellipse()
                .fill(.black.opacity(0.22))
                .frame(width: 430, height: 46)
                .blur(radius: 22)
                .offset(y: 238)

            // Tête : un petit écran noir, brillant, comme la notch
            ZStack {
                RoundedRectangle(cornerRadius: 168, style: .continuous)
                    .fill(LinearGradient(colors: [Color(red: 0.17, green: 0.18, blue: 0.21),
                                                  Color(red: 0.02, green: 0.02, blue: 0.03)],
                                         startPoint: .top, endPoint: .bottom))
                // reflet du haut
                RoundedRectangle(cornerRadius: 150, style: .continuous)
                    .fill(LinearGradient(colors: [.white.opacity(0.16), .clear], startPoint: .top, endPoint: .center))
                    .padding(14)
                RoundedRectangle(cornerRadius: 168, style: .continuous)
                    .strokeBorder(LinearGradient(colors: [.white.opacity(0.28), .white.opacity(0.02)],
                                                 startPoint: .top, endPoint: .bottom), lineWidth: 4)

                // Yeux lumineux
                HStack(spacing: 118) {
                    eye
                    eye
                }
                .offset(y: -22)

                // Sourire
                SmileShape()
                    .stroke(LinearGradient(colors: [cyanTop, cyanBottom], startPoint: .top, endPoint: .bottom),
                            style: StrokeStyle(lineWidth: 26, lineCap: .round))
                    .frame(width: 110, height: 40)
                    .shadow(color: cyanBottom.opacity(0.7), radius: 14)
                    .offset(y: 112)
            }
            .frame(width: 560, height: 430)
            .shadow(color: .black.opacity(0.35), radius: 24, y: 16)
        }
    }

    private var eye: some View {
        Capsule()
            .fill(LinearGradient(colors: [cyanTop, cyanBottom], startPoint: .top, endPoint: .bottom))
            .frame(width: 74, height: 140)
            .overlay(alignment: .topLeading) {
                Circle().fill(.white.opacity(0.9)).frame(width: 24, height: 24).offset(x: 14, y: 18)
            }
            .shadow(color: cyanBottom.opacity(0.9), radius: 26)
            .shadow(color: cyanTop.opacity(0.6), radius: 8)
    }
}

struct SmileShape: Shape {
    func path(in r: CGRect) -> Path {
        var p = Path()
        p.move(to: CGPoint(x: r.minX, y: r.minY))
        p.addQuadCurve(to: CGPoint(x: r.maxX, y: r.minY), control: CGPoint(x: r.midX, y: r.maxY + r.height * 0.6))
        return p
    }
}


/// Calques séparés pour Icon Composer (Liquid Glass) : macOS ajoute lui-même
/// le verre, les reflets, l'ombre et les variantes sombre / teintée.
enum IconLayers {
    static let cyanTop = Color(red: 0.55, green: 0.95, blue: 1.0)
    static let cyanBottom = Color(red: 0.12, green: 0.70, blue: 0.98)

    /// La tête : un écran noir arrondi, sans ombre (le système l'ajoute).
    static var head: some View {
        RoundedRectangle(cornerRadius: 210, style: .continuous)
            .fill(LinearGradient(colors: [Color(red: 0.20, green: 0.21, blue: 0.25),
                                          Color(red: 0.03, green: 0.03, blue: 0.05)],
                                 startPoint: .top, endPoint: .bottom))
            .frame(width: 700, height: 540)
            .frame(width: 1024, height: 1024)
    }

    /// Le visage : deux yeux et un sourire, en dégradé cyan.
    static var face: some View {
        ZStack {
            HStack(spacing: 150) {
                Capsule().fill(LinearGradient(colors: [cyanTop, cyanBottom], startPoint: .top, endPoint: .bottom))
                    .frame(width: 92, height: 176)
                Capsule().fill(LinearGradient(colors: [cyanTop, cyanBottom], startPoint: .top, endPoint: .bottom))
                    .frame(width: 92, height: 176)
            }
            .offset(y: -30)
            SmileShape()
                .stroke(LinearGradient(colors: [cyanTop, cyanBottom], startPoint: .top, endPoint: .bottom),
                        style: StrokeStyle(lineWidth: 32, lineCap: .round))
                .frame(width: 140, height: 50)
                .offset(y: 140)
        }
        .frame(width: 1024, height: 1024)
    }
}

// MARK: - Logo « Terre holographique » (dans l'esprit des icônes Vorssaint)

/// Terre inclinée, anneau sombre façon Vorssaint (liseré holographique),
/// et hologrammes d'IA autour : étoiles et petit réseau de neurones lumineux.
/// Calques pour Icon Composer : arrière (anneau du fond + hologrammes), Terre, avant (anneau de devant).
enum EarthLogo {
    static let tilt: Double = -17
    static let ringSize = CGSize(width: 720, height: 220)
    static let holoA = Color(red: 0.30, green: 0.92, blue: 1.0)
    static let holoB = Color(red: 0.58, green: 0.48, blue: 1.0)
    static let ocean = Color(red: 0.11, green: 0.47, blue: 0.96)
    static let land = Color(red: 0.27, green: 0.76, blue: 0.35)
    static let ringDark = LinearGradient(colors: [Color(white: 0.20), Color(white: 0.02)],
                                         startPoint: .top, endPoint: .bottom)

    /// La Terre : continents verts (sous la sphère), océans bleus, ombrage et atmosphère.
    static var earth: some View {
        ZStack {
            Circle()                                    // halo d'atmosphère
                .fill(RadialGradient(colors: [holoA.opacity(0.45), .clear], center: .center,
                                     startRadius: 215, endRadius: 262))
                .frame(width: 530, height: 530)
            Circle().fill(land).frame(width: 444, height: 444)          // continents (vus par les « trous »)
            Image(systemName: "globe.europe.africa.fill")               // océans
                .resizable()
                .foregroundStyle(ocean)
                .frame(width: 450, height: 450)
            Circle()                                    // ombrage : jour en haut à gauche, nuit en bas à droite
                .fill(RadialGradient(colors: [.white.opacity(0.30), .clear, .black.opacity(0.42)],
                                     center: UnitPoint(x: 0.32, y: 0.28), startRadius: 10, endRadius: 300))
                .frame(width: 450, height: 450)
        }
        .frame(width: 1024, height: 1024)
    }

    /// Une moitié de l'anneau : celle de derrière (haut) ou celle de devant (bas).
    /// Bandes en croissant (épaisses devant, fines derrière), comme sur l'icône de Vorssaint.
    static func ring(front: Bool) -> some View {
        ZStack {
            Crescent(inset: CGSize(width: 70, height: 58), lift: 16).fill(ringDark, style: FillStyle(eoFill: true))
            Crescent(inset: CGSize(width: 70, height: 58), lift: 16)
                .stroke(LinearGradient(colors: [holoA, holoB], startPoint: .leading, endPoint: .trailing), lineWidth: 3)
                .opacity(0.9)
            Crescent(inset: CGSize(width: 26, height: 22), lift: 7).fill(ringDark, style: FillStyle(eoFill: true))
                .padding(-48)
        }
        .frame(width: ringSize.width, height: ringSize.height)
        .mask(
            VStack(spacing: 0) {
                Rectangle().opacity(front ? 0 : 1)
                Rectangle().opacity(front ? 1 : 0)
            }
            .padding(-120)
        )
        .rotationEffect(.degrees(tilt))
        .offset(y: 26)
        .frame(width: 1024, height: 1024)
    }

    /// Hologrammes d'IA : étoiles scintillantes et petit réseau de neurones lumineux.
    static var holograms: some View {
        ZStack {
            ForEach(Array(sparkles.enumerated()), id: \.offset) { _, s in
                Sparkle()
                    .fill(LinearGradient(colors: [.white, holoA], startPoint: .top, endPoint: .bottom))
                    .frame(width: s.2, height: s.2)
                    .shadow(color: holoA, radius: s.2 / 4)
                    .position(x: s.0, y: s.1)
            }
            // Réseau de neurones (en haut à droite)
            Path { p in
                for (a, b) in links { p.move(to: nodes[a]); p.addLine(to: nodes[b]) }
            }
            .stroke(LinearGradient(colors: [holoA, holoB], startPoint: .topLeading, endPoint: .bottomTrailing),
                    style: StrokeStyle(lineWidth: 5, lineCap: .round))
            .shadow(color: holoA.opacity(0.8), radius: 8)
            ForEach(Array(nodes.enumerated()), id: \.offset) { _, n in
                Circle().fill(.white).frame(width: 20, height: 20)
                    .overlay(Circle().stroke(holoA, lineWidth: 5))
                    .shadow(color: holoA, radius: 10)
                    .position(n)
            }
        }
        .frame(width: 1024, height: 1024)
    }

    private static let sparkles: [(CGFloat, CGFloat, CGFloat)] = [(250, 268, 90), (252, 752, 50), (790, 760, 66), (600, 176, 34)]
    private static let nodes: [CGPoint] = [CGPoint(x: 712, y: 196), CGPoint(x: 790, y: 226), CGPoint(x: 742, y: 282),
                                           CGPoint(x: 822, y: 296)]
    private static let links: [(Int, Int)] = [(0, 1), (0, 2), (1, 2), (1, 3), (2, 3)]

    /// Aperçu complet (sans le verre), pour vérifier l'assemblage.
    static var preview: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 186, style: .continuous)
                .fill(LinearGradient(colors: [.white, Color(white: 0.92)], startPoint: .top, endPoint: .bottom))
                .frame(width: 824, height: 824)
            holograms
            ring(front: false)
            earth
            ring(front: true)
        }
        .frame(width: 1024, height: 1024)
    }
}

/// Anneau en croissant : ellipse extérieure moins une ellipse intérieure remontée,
/// donc plus épais en bas (devant) qu'en haut (derrière).
struct Crescent: Shape {
    let inset: CGSize
    let lift: CGFloat
    func path(in r: CGRect) -> Path {
        var p = Path(ellipseIn: r)
        p.addEllipse(in: r.insetBy(dx: inset.width / 2, dy: inset.height / 2).offsetBy(dx: 0, dy: -lift))
        return p
    }
}

/// Étoile à quatre branches.
struct Sparkle: Shape {
    func path(in r: CGRect) -> Path {
        let c = CGPoint(x: r.midX, y: r.midY), w = r.width / 2, h = r.height / 2, k: CGFloat = 0.18
        var p = Path()
        p.move(to: CGPoint(x: c.x, y: c.y - h))
        p.addQuadCurve(to: CGPoint(x: c.x + w, y: c.y), control: CGPoint(x: c.x + w * k, y: c.y - h * k))
        p.addQuadCurve(to: CGPoint(x: c.x, y: c.y + h), control: CGPoint(x: c.x + w * k, y: c.y + h * k))
        p.addQuadCurve(to: CGPoint(x: c.x - w, y: c.y), control: CGPoint(x: c.x - w * k, y: c.y + h * k))
        p.addQuadCurve(to: CGPoint(x: c.x, y: c.y - h), control: CGPoint(x: c.x - w * k, y: c.y - h * k))
        return p
    }
}
