import SwiftUI

struct HUDView: View {
    @ObservedObject var assistant: Assistant
    @ObservedObject var telemetry: Telemetry
    var onClose: () -> Void = {}
    /// Mode capture : fond opaque et animation figée.
    var snapshot = false

    @State private var input = ""

    var body: some View {
        ZStack {
            HUDBackground(snapshot: snapshot)
            VStack(spacing: 16) {
                TopBar(state: assistant.state, cloud: assistant.cloud, onClose: onClose)
                HStack(alignment: .top, spacing: 20) {
                    TelemetryPanel(telemetry: telemetry, latency: assistant.lastLatency,
                                   cloud: assistant.cloud, onToggleCloud: { assistant.toggleCloud() })
                        .frame(width: 220)
                    CoreView(state: assistant.state, level: assistant.level, frozenTime: snapshot ? 812.4 : nil)
                        .frame(width: 370, height: 370)
                        .contentShape(Circle())
                        .onTapGesture { assistant.toggleListening() }
                        .help("Touchez pour parler")
                    JournalPanel(entries: assistant.journal, snapshot: snapshot)
                        .frame(width: 250, height: 370)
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

// MARK: - Fond

struct HUDBackground: View {
    var snapshot: Bool

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 26, style: .continuous)
        ZStack {
            if !snapshot { VisualEffect().clipShape(shape) }
            shape.fill(LinearGradient(
                colors: [Theme.bgTop.opacity(snapshot ? 1 : 0.86), Theme.bgBottom.opacity(snapshot ? 1 : 0.93)],
                startPoint: .top, endPoint: .bottom))
            GridOverlay().clipShape(shape)
            RadialGradient(colors: [Theme.cyan.opacity(0.09), .clear], center: .center, startRadius: 20, endRadius: 460)
                .clipShape(shape)
            shape.strokeBorder(Theme.cyan.opacity(0.22), lineWidth: 1)
            CornerBrackets().stroke(Theme.cyan.opacity(0.75), lineWidth: 1.5).padding(9)
        }
    }
}

struct GridOverlay: View {
    var body: some View {
        Canvas { ctx, size in
            var p = Path()
            let step: CGFloat = 28
            for x in stride(from: 0, through: size.width, by: step) {
                p.move(to: CGPoint(x: x, y: 0)); p.addLine(to: CGPoint(x: x, y: size.height))
            }
            for y in stride(from: 0, through: size.height, by: step) {
                p.move(to: CGPoint(x: 0, y: y)); p.addLine(to: CGPoint(x: size.width, y: y))
            }
            ctx.stroke(p, with: .color(Theme.cyan.opacity(0.035)), lineWidth: 0.5)
        }
    }
}

struct CornerBrackets: Shape {
    func path(in r: CGRect) -> Path {
        let l: CGFloat = 24
        var p = Path()
        p.move(to: CGPoint(x: r.minX, y: r.minY + l)); p.addLine(to: CGPoint(x: r.minX, y: r.minY)); p.addLine(to: CGPoint(x: r.minX + l, y: r.minY))
        p.move(to: CGPoint(x: r.maxX - l, y: r.minY)); p.addLine(to: CGPoint(x: r.maxX, y: r.minY)); p.addLine(to: CGPoint(x: r.maxX, y: r.minY + l))
        p.move(to: CGPoint(x: r.maxX, y: r.maxY - l)); p.addLine(to: CGPoint(x: r.maxX, y: r.maxY)); p.addLine(to: CGPoint(x: r.maxX - l, y: r.maxY))
        p.move(to: CGPoint(x: r.minX + l, y: r.maxY)); p.addLine(to: CGPoint(x: r.minX, y: r.maxY)); p.addLine(to: CGPoint(x: r.minX, y: r.maxY - l))
        return p
    }
}

struct VisualEffect: NSViewRepresentable {
    func makeNSView(context: Context) -> NSVisualEffectView {
        let v = NSVisualEffectView()
        v.material = .hudWindow
        v.blendingMode = .behindWindow
        v.state = .active
        v.appearance = NSAppearance(named: .darkAqua)
        return v
    }
    func updateNSView(_ nsView: NSVisualEffectView, context: Context) {}
}

// MARK: - Barre du haut

struct TopBar: View {
    let state: AssistantState
    var cloud = false
    let onClose: () -> Void

    var body: some View {
        HStack(spacing: 16) {
            VStack(alignment: .leading, spacing: 3) {
                Text("JARVIS")
                    .font(Theme.display(24, .ultraLight))
                    .tracking(10)
                    .foregroundStyle(Theme.cyan)
                Text(cloud ? "MODE CLOUD · CHATGPT" : "ASSISTANT PERSONNEL · 100 % LOCAL")
                    .font(Theme.mono(9))
                    .tracking(2)
                    .foregroundStyle(cloud ? Theme.amber : Theme.cyan.opacity(0.5))
            }
            .frame(width: 260, alignment: .leading)
            Spacer()
            StatusPill(state: state)
            Spacer()
            HStack(spacing: 14) {
                Clock()
                Button(action: onClose) {
                    Image(systemName: "xmark").font(.system(size: 11, weight: .medium))
                }
                .buttonStyle(.plain)
                .foregroundStyle(Theme.cyan.opacity(0.6))
                .help("Masquer (⎋)")
            }
            .frame(width: 260, alignment: .trailing)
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
                .font(Theme.mono(16, .light))
                .monospacedDigit()
                .foregroundStyle(Theme.cyan.opacity(0.85))
        }
    }
}

struct StatusPill: View {
    let state: AssistantState

    var body: some View {
        HStack(spacing: 9) {
            Circle()
                .fill(state.color)
                .frame(width: 7, height: 7)
                .shadow(color: state.color, radius: 5)
            Text(state.label)
                .font(Theme.mono(11, .medium))
                .tracking(3.5)
        }
        .foregroundStyle(state.color)
        .padding(.horizontal, 16)
        .padding(.vertical, 7)
        .background(Capsule().fill(state.color.opacity(0.08)))
        .overlay(Capsule().strokeBorder(state.color.opacity(0.45), lineWidth: 1))
        .animation(.easeOut(duration: 0.25), value: state)
    }
}

// MARK: - Panneaux

struct Panel<Content: View>: View {
    let title: String
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 11) {
            HStack(spacing: 8) {
                Rectangle().fill(Theme.cyan).frame(width: 3, height: 10)
                Text(title).font(Theme.mono(10, .semibold)).tracking(3).foregroundStyle(Theme.cyan)
                Rectangle().fill(Theme.cyan.opacity(0.22)).frame(height: 1)
            }
            content
        }
        .padding(13)
        .background(RoundedRectangle(cornerRadius: 12).fill(Theme.cyan.opacity(0.035)))
        .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(Theme.cyan.opacity(0.16), lineWidth: 1))
    }
}

struct TelemetryPanel: View {
    @ObservedObject var telemetry: Telemetry
    let latency: Double?
    var cloud = false
    var onToggleCloud: () -> Void = {}

    var body: some View {
        VStack(spacing: 12) {
            Panel(title: "SYSTÈME") {
                Meter(label: "PROCESSEUR", value: telemetry.cpu, text: "\(Int(telemetry.cpu * 100)) %")
                Sparkline(values: telemetry.cpuHistory).frame(height: 30)
                Meter(label: "MÉMOIRE",
                      value: telemetry.memUsedGB / max(telemetry.memTotalGB, 1),
                      text: String(format: "%.1f / %.0f Go", telemetry.memUsedGB, telemetry.memTotalGB))
            }
            Panel(title: "NOYAU") {
                InfoRow(label: "MODÈLE", value: cloud ? "ChatGPT" : "Qwen3.5 · 9B")
                InfoRow(label: "MOTEUR", value: cloud ? "Codex · cloud" : "MLX · GPU")
                InfoRow(label: "VOIX", value: telemetry.voiceName)
                InfoRow(label: "LATENCE", value: latency.map { String(format: "%.2f s", $0) } ?? "—")
            }
            Panel(title: "LIAISONS") {
                LinkRow(label: "Modèle local", on: telemetry.mlxOnline)
                LinkRow(label: "Serveur Jarvis", on: telemetry.apiOnline)
                Button(action: onToggleCloud) {
                    LinkRow(label: "ChatGPT", on: cloud, onText: "ACTIF", offText: "COUPÉ", onColor: Theme.amber)
                }
                .buttonStyle(.plain)
                .help(cloud ? "Revenir en 100 % local" : "Faire répondre ChatGPT (les questions partent chez OpenAI)")
            }
        }
    }
}

struct Meter: View {
    let label: String
    let value: Double
    let text: String

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(label).font(Theme.mono(9)).tracking(1.5).foregroundStyle(Theme.cyan.opacity(0.6))
                Spacer()
                Text(text).font(Theme.mono(11, .medium)).monospacedDigit().foregroundStyle(Theme.cyan)
            }
            HStack(spacing: 2) {
                ForEach(0..<26, id: \.self) { i in
                    Rectangle()
                        .fill(Double(i) / 26 < value ? Theme.cyan : Theme.cyan.opacity(0.12))
                        .frame(height: 5)
                }
            }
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
            ctx.fill(area, with: .linearGradient(Gradient(colors: [Theme.cyan.opacity(0.3), .clear]),
                                                 startPoint: .zero, endPoint: CGPoint(x: 0, y: size.height)))
            ctx.stroke(line, with: .color(Theme.cyan.opacity(0.9)), lineWidth: 1.2)
        }
    }
}

struct InfoRow: View {
    let label: String
    let value: String

    var body: some View {
        HStack {
            Text(label).font(Theme.mono(9)).tracking(1.5).foregroundStyle(Theme.cyan.opacity(0.6))
            Spacer()
            Text(value).font(Theme.mono(11)).foregroundStyle(Theme.ice.opacity(0.9))
        }
    }
}

struct LinkRow: View {
    let label: String
    let on: Bool
    var onText = "EN LIGNE"
    var offText = "HORS LIGNE"
    var onColor = Theme.cyan

    var body: some View {
        HStack(spacing: 8) {
            Circle().fill(on ? onColor : Theme.red.opacity(0.8)).frame(width: 6, height: 6)
                .shadow(color: on ? onColor : .clear, radius: 4)
            Text(label).font(.system(size: 11)).foregroundStyle(.white.opacity(0.8))
            Spacer()
            Text(on ? onText : offText).font(Theme.mono(9)).tracking(1)
                .foregroundStyle(on ? onColor : Theme.red.opacity(0.85))
        }
    }
}

struct JournalPanel: View {
    let entries: [Entry]
    var snapshot = false

    var body: some View {
        Panel(title: "JOURNAL") {
            if entries.isEmpty {
                Text("Aucun échange pour l'instant.")
                    .font(Theme.mono(10))
                    .foregroundStyle(Theme.cyan.opacity(0.4))
            }
            if snapshot {
                list  // une capture ne sait pas dessiner une zone défilante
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

    private var list: some View {
        VStack(alignment: .leading, spacing: 13) {
            ForEach(entries) { entry in
                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Text(entry.role == .user ? "VOUS" : "JARVIS")
                            .font(Theme.mono(9, .semibold)).tracking(2)
                            .foregroundStyle(entry.role == .user ? Theme.amber : Theme.cyan)
                        Spacer()
                        Text(entry.time).font(Theme.mono(9)).foregroundStyle(Theme.cyan.opacity(0.4))
                    }
                    Text(entry.text.isEmpty ? "…" : entry.text)
                        .font(.system(size: 12))
                        .foregroundStyle(.white.opacity(0.86))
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
            .font(.system(size: 17, weight: .light))
            .foregroundStyle(state == .error("") ? Theme.red : .white.opacity(0.92))
            .multilineTextAlignment(.center)
            .lineLimit(3)
            .frame(maxWidth: 780, minHeight: 50)
            .animation(.easeOut(duration: 0.2), value: text)
    }
}

struct InputBar: View {
    @Binding var text: String
    var snapshot = false
    let onSubmit: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: "chevron.right").font(.system(size: 11, weight: .bold)).foregroundStyle(Theme.cyan)
            if snapshot {
                Text("Écrire à Jarvis…").font(Theme.mono(13)).foregroundStyle(.white.opacity(0.35))
                    .frame(maxWidth: .infinity, alignment: .leading)
            } else {
                TextField("Écrire à Jarvis…", text: $text)
                    .textFieldStyle(.plain)
                    .font(Theme.mono(13))
                    .foregroundStyle(.white)
                    .onSubmit(onSubmit)
            }
            Text("⌥⌘J  PARLER   ·   ⎋  MASQUER")
                .font(Theme.mono(9))
                .tracking(1.5)
                .foregroundStyle(Theme.cyan.opacity(0.45))
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 11)
        .background(RoundedRectangle(cornerRadius: 10).fill(Color.black.opacity(0.32)))
        .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(Theme.cyan.opacity(0.25), lineWidth: 1))
    }
}
