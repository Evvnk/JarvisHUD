import AppKit
import Combine
import SwiftUI

/// Apparence choisie par l'utilisateur : suivre macOS, ou forcer clair / sombre.
enum AppearanceMode: String, CaseIterable, Identifiable {
    case auto, light, dark
    var id: String { rawValue }

    var title: String {
        switch self {
        case .auto: return "Auto"
        case .light: return "Clair"
        case .dark: return "Sombre"
        }
    }

    var symbol: String {
        switch self {
        case .auto: return "circle.lefthalf.filled"
        case .light: return "sun.max.fill"
        case .dark: return "moon.fill"
        }
    }

    /// `nil` : on laisse macOS décider.
    var nsAppearance: NSAppearance? {
        switch self {
        case .auto: return nil
        case .light: return NSAppearance(named: .aqua)
        case .dark: return NSAppearance(named: .darkAqua)
        }
    }
}

/// Réglages du verre, partagés par toutes les fenêtres de Jarvis et mémorisés.
@MainActor
final class GlassStyle: ObservableObject {
    static let shared = GlassStyle()

    /// 0 : verre transparent (on voit le bureau) · 1 : verre teinté, très dépoli.
    @Published var frost: Double {
        didSet { UserDefaults.standard.set(frost, forKey: "glassFrost") }
    }
    @Published var mode: AppearanceMode {
        didSet { UserDefaults.standard.set(mode.rawValue, forKey: "appearanceMode") }
    }

    private init() {
        frost = UserDefaults.standard.object(forKey: "glassFrost") as? Double ?? 0.35
        mode = AppearanceMode(rawValue: UserDefaults.standard.string(forKey: "appearanceMode") ?? "") ?? .auto
    }

    /// Teinte neutre posée sur le verre, comme les widgets de macOS :
    /// voile blanc en clair, voile gris anthracite en sombre ; son opacité suit le curseur.
    func tint(dark: Bool) -> NSColor {
        dark ? NSColor(white: 0.10, alpha: 0.06 + 0.62 * frost)
             : NSColor(white: 0.98, alpha: 0.06 + 0.66 * frost)
    }

    func tintColor(dark: Bool) -> Color { Color(nsColor: tint(dark: dark)) }
}

/// Verre Liquid Glass « clair » (comme les widgets du bureau), teinté selon le curseur.
struct JarvisGlass<S: Shape>: ViewModifier {
    let shape: S
    var snapshot = false
    /// Un peu plus ou moins de voile que la fenêtre (cartes, pastilles).
    var extra: Double = 0
    @ObservedObject private var style = GlassStyle.shared
    @Environment(\.colorScheme) private var scheme

    func body(content: Content) -> some View {
        let dark = scheme == .dark
        let veil = Color(white: dark ? 0.12 : 0.98)
            .opacity(min(0.9, max(0, 0.04 + 0.30 * style.frost + extra)))
        content.background {
            if snapshot {
                shape.fill(veil).background(shape.fill(.ultraThinMaterial))
            } else if #available(macOS 26.0, *) {
                Color.clear.glassEffect(Glass.clear.tint(veil), in: shape)
            } else {
                shape.fill(veil).background(shape.fill(.ultraThinMaterial))
            }
        }
    }
}

extension View {
    func jarvisGlass<S: Shape>(in shape: S, snapshot: Bool = false, extra: Double = 0) -> some View {
        modifier(JarvisGlass(shape: shape, snapshot: snapshot, extra: extra))
    }
}

/// Les deux réglages, présentés comme dans le Centre de contrôle :
/// choix Auto / Clair / Sombre, puis un curseur système pour le verre.
struct AppearanceControls: View {
    @ObservedObject var style = GlassStyle.shared
    var compact = false

    var body: some View {
        VStack(alignment: .leading, spacing: compact ? 10 : 14) {
            Text("Apparence")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(.primary)

            HStack(spacing: 8) {
                ForEach(AppearanceMode.allCases) { mode in
                    ModeButton(mode: mode, selected: style.mode == mode) {
                        withAnimation(.snappy(duration: 0.25)) { style.mode = mode }
                    }
                }
            }

            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text("Verre")
                        .font(.system(size: 13, weight: .semibold))
                    Spacer()
                    Text(style.frost < 0.15 ? "Transparent" : style.frost > 0.85 ? "Teinté" : "\(Int(style.frost * 100)) %")
                        .font(.system(size: 11, weight: .medium))
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                }
                HStack(spacing: 10) {
                    Image(systemName: "circle.dotted")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(.secondary)
                    Slider(value: $style.frost, in: 0...1)
                        .controlSize(.regular)
                        .help("Transparence du verre de Jarvis")
                    Image(systemName: "circle.fill")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(.secondary)
                }
            }
        }
        .padding(compact ? 14 : 18)
        .frame(width: 260)
    }

    private struct ModeButton: View {
        let mode: AppearanceMode
        let selected: Bool
        let action: () -> Void

        var body: some View {
            Button(action: action) {
                VStack(spacing: 6) {
                    Image(systemName: mode.symbol)
                        .font(.system(size: 15, weight: .semibold))
                        .frame(width: 36, height: 36)
                        .foregroundStyle(selected ? Color.white : Color.primary.opacity(0.8))
                        .background(Circle().fill(selected ? Color.accentColor : Color.primary.opacity(0.10)))
                    Text(mode.title)
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(selected ? Color.primary : Color.secondary)
                }
                .frame(maxWidth: .infinity)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
    }
}
