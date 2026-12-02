import SwiftUI

/// Le HUD de Jarvis, en verre Liquid Glass : la fenêtre est en verre « clair » (on voit le
/// bureau au travers), les panneaux en verre dépoli, aux couleurs du logo.
struct HUDView: View {
    @ObservedObject var assistant: Assistant
    @ObservedObject var telemetry: Telemetry
    var onClose: () -> Void = {}
    /// Mode capture : le verre ne se dessine pas hors écran, on l'imite.
    var snapshot = false

    @State private var input = ""

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 34, style: .continuous)
        ZStack {
            WindowGlass(shape: shape, snapshot: snapshot)
            VStack(spacing: 16) {
                TopBar(state: assistant.state, cloud: assistant.cloud, snapshot: snapshot, onClose: onClose)
                HStack(alignment: .top, spacing: 18) {
                    TelemetryPanel(telemetry: telemetry, latency: assistant.lastLatency, cloud: assistant.cloud,
                                   snapshot: snapshot, onToggleCloud: { assistant.toggleCloud() })
                        .frame(width: 232)
                    CoreView(state: assistant.state, level: assistant.level, frozenTime: snapshot ? 812.4 : nil)
                        .frame(width: 372, height: 372)
                        .contentShape(Circle())
                        .onTapGesture { assistant.toggleListening() }
                        .help("Touche pour parler")
                    JournalPanel(entries: assistant.journal, snapshot: snapshot)
                        .frame(width: 262, height: 372)
                }
                SubtitleView(text: assistant.subtitle, state: assistant.state)
                InputBar(text: $input, snapshot: snapshot) {
                    assistant.send(input)
                    input = ""
                }
            }
            .padding(.horizontal, 26)
            .padding(.vertical, 22)
        }
        .frame(width: 980, height: 660)
    }
}

// MARK: - Verre

/// Fond de la fenêtre : verre clair Liquid Glass, légèrement teinté océan, liseré holographique.
struct WindowGlass<S: InsettableShape>: View {
    let shape: S
    var snapshot: Bool
    @ObservedObject private var style = GlassStyle.shared
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        ZStack {
            if snapshot {
                // Capture hors écran : on imite le verre (flou + voile du curseur).
                shape.fill(.ultraThinMaterial)
                shape.fill(style.tintColor(dark: scheme == .dark))
            } else if #available(macOS 26.0, *) {
                Color.clear   // le verre est porté par la fenêtre elle-même (NSGlassEffectView)
            } else {
                VisualEffect().clipShape(shape)
                shape.fill(style.tintColor(dark: scheme == .dark))
            }
            // Liseré lumineux discret, comme le bord des widgets.
            shape.strokeBorder(
                LinearGradient(colors: [Color.white.opacity(scheme == .dark ? 0.28 : 0.70), Color.white.opacity(0.06),
                                        Color.white.opacity(scheme == .dark ? 0.14 : 0.40)],
                               startPoint: .topLeading, endPoint: .bottomTrailing),
                lineWidth: 1)
        }
    }
}

/// Carte en verre dépoli (Liquid Glass « regular »).
struct GlassCard<Content: View>: View {
    var tint: Color = Theme.ocean
    var radius: CGFloat = 22
    var snapshot = false
    @ViewBuilder let content: Content

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        content
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .jarvisGlass(in: shape, snapshot: snapshot, extra: 0.06)
            .overlay(shape.strokeBorder(Color.white.opacity(0.16), lineWidth: 0.8))
    }
}

struct VisualEffect: NSViewRepresentable {
    func makeNSView(context: Context) -> NSVisualEffectView {
        let v = NSVisualEffectView()
        v.material = .hudWindow
        v.blendingMode = .behindWindow
        v.state = .active
        return v
    }
    func updateNSView(_ nsView: NSVisualEffectView, context: Context) {
        nsView.material = .hudWindow
        nsView.state = .active
    }
}

// MARK: - Barre du haut

struct TopBar: View {
    let state: AssistantState
    var cloud = false
    var snapshot = false
    let onClose: () -> Void
    @State private var showLooks = false

    var body: some View {
        HStack(spacing: 14) {
            HStack(spacing: 12) {
                Image(nsImage: NSApp?.applicationIconImage ?? NSImage())
                    .resizable()
                    .frame(width: 40, height: 40)
                    .shadow(color: Theme.cyan.opacity(0.35), radius: 8)
                VStack(alignment: .leading, spacing: 1) {
                    Text("Jarvis")
                        .font(Theme.rounded(24, .semibold))
                        .foregroundStyle(Theme.earth)
                    Text(cloud ? "Mode cloud · ChatGPT" : "Assistant personnel · 100 % local")
                        .font(Theme.rounded(11, .medium))
                        .foregroundStyle(cloud ? Theme.violet : Color.primary.opacity(0.6))
                }
            }
            .frame(width: 300, alignment: .leading)
            Spacer()
            StatusPill(state: state, snapshot: snapshot)
            Spacer()
            HStack(spacing: 12) {
                Clock()
                Button { showLooks.toggle() } label: {
                    Image(systemName: "circle.lefthalf.filled")
                        .font(.system(size: 13, weight: .semibold))
                        .frame(width: 28, height: 28)
                }
                .buttonStyle(.plain)
                .foregroundStyle(Color.primary.opacity(0.75))
                .background(Circle().fill(Color.primary.opacity(0.10)))
                .help("Apparence et verre")
                .popover(isPresented: $showLooks, arrowEdge: .bottom) { AppearanceControls() }
                Button(action: onClose) {
                    Image(systemName: "xmark")
                        .font(.system(size: 11, weight: .bold))
                        .frame(width: 28, height: 28)
                }
                .buttonStyle(.plain)
                .foregroundStyle(Color.primary.opacity(0.75))
                .background(Circle().fill(Color.primary.opacity(0.10)))
                .help("Masquer (Échap)")
            }
            .frame(width: 300, alignment: .trailing)
        }
    }
}

struct Clock: View {
    private static let formatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "HH:mm:ss"
        return f
    }()

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { context in
            Text(Clock.formatter.string(from: context.date))
                .font(Theme.rounded(17, .medium))
                .monospacedDigit()
                .foregroundStyle(Color.primary.opacity(0.85))
        }
    }
}

struct StatusPill: View {
    let state: AssistantState
    var snapshot = false

    private var title: String {
        switch state {
        case .idle: return "En veille"
        case .listening: return "À l'écoute"
        case .transcribing: return "Transcription"
        case .thinking: return "Réflexion"
        case .speaking: return "Réponse"
        case .offline: return "Hors ligne"
        case .error: return "Erreur"
        }
    }

    var body: some View {
        HStack(spacing: 9) {
            Circle()
                .fill(state.color)
                .frame(width: 8, height: 8)
                .shadow(color: state.color, radius: 6)
            Text(title)
                .font(Theme.rounded(13, .semibold))
                .foregroundStyle(Color.primary)
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 9)
        .background {
            if !snapshot, #available(macOS 26.0, *) {
                Color.clear.glassEffect(Glass.regular.tint(state.color.opacity(0.25)), in: Capsule())
            } else {
                Capsule().fill(state.color.opacity(0.18))
            }
        }
        .animation(.easeOut(duration: 0.25), value: state)
    }
}

// MARK: - Panneaux

struct CardTitle: View {
    let text: String
    let symbol: String

    var body: some View {
        HStack(spacing: 7) {
            Image(systemName: symbol)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(Theme.holo)
            Text(text)
                .font(Theme.rounded(12, .semibold))
                .foregroundStyle(Color.primary.opacity(0.9))
        }
    }
}

struct TelemetryPanel: View {
    @ObservedObject var telemetry: Telemetry
    let latency: Double?
    var cloud = false
    var snapshot = false
    var onToggleCloud: () -> Void = {}

    var body: some View {
        VStack(spacing: 12) {
            GlassCard(snapshot: snapshot) {
                VStack(alignment: .leading, spacing: 10) {
                    CardTitle(text: "Système", symbol: "cpu")
                    Meter(label: "Processeur", value: telemetry.cpu, text: "\(Int(telemetry.cpu * 100)) %")
                    Sparkline(values: telemetry.cpuHistory).frame(height: 26)
                    Meter(label: "Mémoire",
                          value: telemetry.memUsedGB / max(telemetry.memTotalGB, 1),
                          text: String(format: "%.1f / %.0f Go", telemetry.memUsedGB, telemetry.memTotalGB))
                }
            }
            GlassCard(snapshot: snapshot) {
                VStack(alignment: .leading, spacing: 8) {
                    CardTitle(text: "Noyau", symbol: "sparkles")
                    InfoRow(label: "Modèle", value: cloud ? "ChatGPT" : "Qwen3.5 · 9B")
                    InfoRow(label: "Moteur", value: cloud ? "Codex · cloud" : "MLX · GPU")
                    InfoRow(label: "Voix", value: telemetry.voiceName)
                    InfoRow(label: "Latence", value: latency.map { String(format: "%.2f s", $0) } ?? "—")
                }
            }
            GlassCard(snapshot: snapshot) {
                VStack(alignment: .leading, spacing: 8) {
                    CardTitle(text: "Liaisons", symbol: "point.3.connected.trianglepath.dotted")
                    LinkRow(label: "Modèle local", on: telemetry.mlxOnline)
                    LinkRow(label: "Serveur Jarvis", on: telemetry.apiOnline)
                    Button(action: onToggleCloud) {
                        LinkRow(label: "ChatGPT", on: cloud, onText: "Actif", offText: "Coupé", onColor: Theme.violet)
                    }
                    .buttonStyle(.plain)
                    .help(cloud ? "Revenir en 100 % local" : "Faire répondre ChatGPT (les questions partent chez OpenAI)")
                }
            }
        }
    }
}

struct Meter: View {
    let label: String
    let value: Double
    let text: String

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack {
                Text(label).font(Theme.rounded(11)).foregroundStyle(Color.primary.opacity(0.6))
                Spacer()
                Text(text).font(Theme.rounded(12, .semibold)).monospacedDigit().foregroundStyle(Color.primary)
            }
            GeometryReader { g in
                ZStack(alignment: .leading) {
                    Capsule().fill(Color.primary.opacity(0.10))
                    Capsule().fill(Theme.holo)
                        .frame(width: max(6, g.size.width * min(1, value)))
                        .shadow(color: Theme.cyan.opacity(0.6), radius: 4)
                }
            }
            .frame(height: 6)
        }
    }
}

struct Sparkline: View {
    let values: [Double]

    var body: some View {
        Canvas { ctx, size in
            guard values.count > 1 else { return }
            let step = size.width / CGFloat(values.count - 1)
            var line = Path()
            for (i, v) in values.enumerated() {
                let p = CGPoint(x: CGFloat(i) * step, y: size.height * (1 - CGFloat(min(1, v))))
                i == 0 ? line.move(to: p) : line.addLine(to: p)
            }
            var area = line
            area.addLine(to: CGPoint(x: size.width, y: size.height))
            area.addLine(to: CGPoint(x: 0, y: size.height))
            area.closeSubpath()
            ctx.fill(area, with: .linearGradient(Gradient(colors: [Theme.cyan.opacity(0.30), .clear]),
                                                 startPoint: .zero, endPoint: CGPoint(x: 0, y: size.height)))
            ctx.stroke(line, with: .linearGradient(Gradient(colors: [Theme.cyan, Theme.violet]),
                                                   startPoint: .zero, endPoint: CGPoint(x: size.width, y: 0)),
                       lineWidth: 1.6)
        }
    }
}

struct InfoRow: View {
    let label: String
    let value: String

    var body: some View {
        HStack {
            Text(label).font(Theme.rounded(11)).foregroundStyle(Color.primary.opacity(0.6))
            Spacer()
            Text(value).font(Theme.rounded(12, .medium)).foregroundStyle(Color.primary)
        }
    }
}

struct LinkRow: View {
    let label: String
    let on: Bool
    var onText = "En ligne"
    var offText = "Hors ligne"
    var onColor = Theme.land

    var body: some View {
        HStack(spacing: 8) {
            Circle().fill(on ? onColor : Theme.red.opacity(0.85)).frame(width: 7, height: 7)
                .shadow(color: on ? onColor : .clear, radius: 4)
            Text(label).font(Theme.rounded(12)).foregroundStyle(Color.primary.opacity(0.88))
            Spacer()
            Text(on ? onText : offText).font(Theme.rounded(11, .semibold))
                .foregroundStyle(on ? onColor : Theme.red.opacity(0.9))
        }
    }
}

struct JournalPanel: View {
    let entries: [Entry]
    var snapshot = false

    var body: some View {
        GlassCard(snapshot: snapshot) {
            VStack(alignment: .leading, spacing: 10) {
                CardTitle(text: "Conversation", symbol: "bubble.left.and.bubble.right")
                if entries.isEmpty {
                    Text("Aucun échange pour l'instant.")
                        .font(Theme.rounded(12))
                        .foregroundStyle(Color.primary.opacity(0.5))
                }
                if snapshot {
                    list
                } else {
                    ScrollViewReader { proxy in
                        ScrollView(showsIndicators: false) { list }
                            .onChange(of: entries.last?.text) { _, _ in
                                if let id = entries.last?.id { proxy.scrollTo(id, anchor: .bottom) }
                            }
                    }
                }
            }
            .frame(maxHeight: .infinity, alignment: .top)
        }
        .frame(maxHeight: .infinity, alignment: .top)
    }

    private var list: some View {
        VStack(alignment: .leading, spacing: 12) {
            ForEach(entries) { entry in
                VStack(alignment: .leading, spacing: 3) {
                    HStack {
                        Text(entry.role == .user ? "Toi" : "Jarvis")
                            .font(Theme.rounded(11, .bold))
                            .foregroundStyle(entry.role == .user ? Theme.cyan : Theme.land)
                        Spacer()
                        Text(entry.time).font(Theme.rounded(10)).foregroundStyle(Color.primary.opacity(0.45))
                    }
                    Text(entry.text.isEmpty ? "…" : entry.text)
                        .font(Theme.rounded(12.5))
                        .foregroundStyle(Color.primary.opacity(0.92))
                        .fixedSize(horizontal: false, vertical: true)
                }
                .id(entry.id)
            }
        }
    }
}

// MARK: - Bas de l'écran

struct SubtitleView: View {
    let text: String
    let state: AssistantState

    var body: some View {
        Text(text.count > 260 ? "…" + text.suffix(260) : text)
            .font(Theme.rounded(18, .medium))
            .foregroundStyle(state.isFault ? Theme.red : Color.primary)
            .shadow(color: .black.opacity(0.18), radius: 4)
            .multilineTextAlignment(.center)
            .lineLimit(3)
            .frame(maxWidth: 800, minHeight: 50)
            .animation(.easeOut(duration: 0.2), value: text)
    }
}

struct InputBar: View {
    @Binding var text: String
    var snapshot = false
    let onSubmit: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: "sparkle")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(Theme.holo)
            if snapshot {
                Text("Écrire à Jarvis…").font(Theme.rounded(14)).foregroundStyle(Color.primary.opacity(0.45))
                    .frame(maxWidth: .infinity, alignment: .leading)
            } else {
                TextField("Écrire à Jarvis…", text: $text)
                    .textFieldStyle(.plain)
                    .font(Theme.rounded(14))
                    .foregroundStyle(Color.primary)
                    .onSubmit(onSubmit)
            }
            Text("⌥⌘J pour parler  ·  Échap pour masquer")
                .font(Theme.rounded(11))
                .foregroundStyle(Color.primary.opacity(0.5))
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 12)
        .jarvisGlass(in: Capsule(), snapshot: snapshot, extra: 0.04)
        .overlay(Capsule().strokeBorder(Color.white.opacity(0.16), lineWidth: 0.8))
    }
}
