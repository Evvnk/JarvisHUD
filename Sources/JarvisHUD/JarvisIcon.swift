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
