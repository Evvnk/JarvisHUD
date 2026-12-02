import AppKit
import Combine
import SwiftUI

/// Le petit visage de Jarvis qui sort de la notch.
/// Il cligne des yeux, regarde autour de lui, ouvre grand les yeux quand il écoute,
/// lève les yeux quand il réfléchit, bouge la bouche quand il parle et sourit à la fin.
@MainActor
final class NotchCompanion: ObservableObject {
    /// Vrai : le visage reste visible même au repos (il dort à moitié sous la notch).
    @Published var alwaysVisible = UserDefaults.standard.bool(forKey: "companionAlwaysVisible") {
        didSet { UserDefaults.standard.set(alwaysVisible, forKey: "companionAlwaysVisible"); refresh() }
    }

    private let assistant: Assistant
    private var window: NSWindow!
    private var bag = Set<AnyCancellable>()
    static let size = CGSize(width: 360, height: 100)

    /// Dimensions de la vraie notch (hauteur de la barre des menus et largeur de la découpe).
    @Published var notchHeight: CGFloat = 32
    @Published var notchWidth: CGFloat = 185
    @Published var hasNotch = true

    /// Instance sans fenêtre, pour les captures.
    private init(previewing assistant: Assistant) { self.assistant = assistant }
    static func preview(assistant: Assistant) -> NotchCompanion { NotchCompanion(previewing: assistant) }

    init(assistant: Assistant, menu: NSMenu? = nil, onTap: @escaping () -> Void) {
        self.assistant = assistant
        let view = CompanionView(assistant: assistant, companion: self, onTap: onTap)
        window = NSWindow(contentRect: NSRect(origin: .zero, size: Self.size),
                          styleMask: [.borderless], backing: .buffered, defer: false)
        window.isOpaque = false
        window.backgroundColor = .clear
        window.hasShadow = false
        // Au-dessus de la barre des menus : la notch « grandit » vers le bas.
        window.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.mainMenuWindow)) + 2)
        window.collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle]
        let host = NSHostingView(rootView: view)
        host.menu = menu          // clic droit sur la notch : le menu complet de Jarvis
        window.contentView = host
        // La fenêtre reste cliquable : seule la forme noire (la notch) capte les clics,
        // les zones transparentes laissent passer vers la barre des menus.
        window.ignoresMouseEvents = false
        place()
        window.orderFrontRegardless()
        refresh()

        assistant.$state.combineLatest(assistant.$smiling)
            .sink { [weak self] _, _ in self?.refresh() }
            .store(in: &bag)
        NotificationCenter.default.publisher(for: NSApplication.didChangeScreenParametersNotification)
            .sink { [weak self] _ in self?.place() }
            .store(in: &bag)
    }

    /// Visible quand Jarvis est actif, juste après une réponse, ou si l'utilisateur le veut toujours.
    var isShown: Bool { assistant.state != .idle || assistant.smiling || alwaysVisible }

    private func refresh() {
        objectWillChange.send()
    }

    /// La fenêtre part du haut de l'écran, centrée sur la notch.
    private func place() {
        let screen = NSScreen.screens.first { $0.safeAreaInsets.top > 0 } ?? NSScreen.main ?? NSScreen.screens[0]
        hasNotch = screen.safeAreaInsets.top > 0
        notchHeight = hasNotch ? screen.safeAreaInsets.top : NSStatusBar.system.thickness
        if hasNotch, let left = screen.auxiliaryTopLeftArea, let right = screen.auxiliaryTopRightArea {
            notchWidth = screen.frame.width - left.width - right.width
        } else {
            notchWidth = 185
        }
        let f = screen.frame
        window.setFrame(NSRect(x: f.midX - Self.size.width / 2, y: f.maxY - Self.size.height,
                               width: Self.size.width, height: Self.size.height), display: true)
    }
}

struct CompanionView: View {
    @ObservedObject var assistant: Assistant
    @ObservedObject var companion: NotchCompanion
    var onTap: () -> Void = {}
    /// Pour les captures : état et temps figés.
    var frozen: (state: AssistantState, smiling: Bool, t: Double)?

    private var state: AssistantState { frozen?.state ?? assistant.state }
    private var smiling: Bool { frozen?.smiling ?? assistant.smiling }
    private var active: Bool { state != .idle || smiling }
    private var shown: Bool { frozen != nil || companion.isShown }
    private var top: CGFloat { companion.notchHeight }

    var body: some View {
        // Replié : exactement la taille de la notch (invisible, il se confond avec elle).
        // Déplié : la notch s'élargit et descend, le visage apparaît dessous.
        let width: CGFloat = !shown ? companion.notchWidth : (active ? 320 : companion.notchWidth + 20)
        let height: CGFloat = !shown ? top : top + (active ? 50 : 26)
        let radius: CGFloat = !shown ? 10 : (active ? 24 : 13)

        ZStack(alignment: .top) {
            UnevenRoundedRectangle(bottomLeadingRadius: radius, bottomTrailingRadius: radius, style: .continuous)
                .fill(.black)
                .overlay(
                    UnevenRoundedRectangle(bottomLeadingRadius: radius, bottomTrailingRadius: radius, style: .continuous)
                        .strokeBorder(accent.opacity(active ? 0.35 : 0.12), lineWidth: 1)
                        .mask(LinearGradient(colors: [.clear, .clear, .white], startPoint: .top, endPoint: .bottom))
                )
                .frame(width: width, height: height)
                .shadow(color: accent.opacity(active ? 0.3 : 0), radius: 12, y: 4)

            if shown {
                HStack(spacing: 12) {
                    TimelineView(.animation(minimumInterval: 1.0 / 60)) { timeline in
                        Canvas { ctx, size in
                            let t = frozen?.t ?? timeline.date.timeIntervalSinceReferenceDate
                            FaceRenderer.draw(ctx, size: size, t: t, state: state,
                                              level: frozen == nil ? assistant.level : 0.5, smiling: smiling)
                        }
                    }
                    .frame(width: active ? 46 : 36, height: active ? 40 : 22)

                    if active {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(title)
                                .font(.system(size: 11, weight: .semibold, design: .rounded))
                                .foregroundStyle(accent)
                            Text(caption)
                                .font(.system(size: 11))
                                .foregroundStyle(.white.opacity(0.8))
                                .lineLimit(1)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
                .padding(.horizontal, active ? 20 : 0)
                .frame(width: width, height: height - top, alignment: active ? .leading : .center)
                .padding(.top, top)
                .transition(.opacity.combined(with: .scale(scale: 0.6, anchor: .top)))
            }
        }
        .frame(width: NotchCompanion.size.width, height: NotchCompanion.size.height, alignment: .top)
        .opacity(companion.hasNotch || shown ? 1 : 0)
        .animation(.spring(response: 0.42, dampingFraction: 0.74), value: active)
        .animation(.spring(response: 0.42, dampingFraction: 0.8), value: shown)
        .onTapGesture(perform: onTap)
    }

    private var accent: Color {
        if assistant.cloud && frozen == nil && state.isBusy { return Theme.amber }
        return smiling && state == .idle ? Color(red: 0.55, green: 1.0, blue: 0.75) : state.color
    }

    private var title: String {
        switch state {
        case .idle: return "C'est fait !"
        case .listening: return "J'écoute"
        case .transcribing: return "Je transcris"
        case .thinking: return assistant.cloud ? "ChatGPT" : "Je réfléchis"
        case .speaking: return "Jarvis"
        case .offline: return "Hors ligne"
        case .error: return "Petit souci"
        }
    }

    private var caption: String {
        switch state {
        case .listening: return "Je t'écoute…"
        case .transcribing: return "J'ai compris, une seconde…"
        case .thinking:
            if assistant.searching { return "Je cherche sur internet…" }
            return assistant.cloud ? "Je lui pose la question…" : "Une seconde…"
        case .speaking: return assistant.subtitle
        case .offline: return "Mon serveur local ne répond pas"
        case .error: return assistant.subtitle
        case .idle: return "Autre chose ?"
        }
    }
}

/// Le visage : deux yeux lumineux, une bouche, et de petites expressions.
enum FaceRenderer {
    static func draw(_ ctx: GraphicsContext, size: CGSize, t: Double, state: AssistantState,
                     level: Double, smiling: Bool) {
        let c = CGPoint(x: size.width / 2, y: size.height / 2)
        let scale = min(size.width / 46, size.height / 40)
        let color: Color = {
            if smiling && state == .idle { return Color(red: 0.55, green: 1.0, blue: 0.75) }
            return state.color
        }()

        // Où regardent les yeux
        var look = CGPoint(x: sin(t * 0.7) * 2.2 + sin(t * 1.9) * 0.8, y: 0)
        if state.isBusy { look = CGPoint(x: 2.5 + sin(t * 2) * 0.6, y: -3) }        // lève les yeux
        if state == .listening { look = CGPoint(x: sin(t * 1.3) * 0.8, y: 0.5) }

        // Clignement : toutes les ~3,7 s (jamais en souriant)
        let phase = (t + 0.3).truncatingRemainder(dividingBy: 3.7)
        let blink = (!smiling && phase < 0.13) ? max(0.08, abs(phase - 0.065) / 0.065) : 1.0

        // Respiration
        let breathe = 1 + sin(t * 2.2) * 0.03
        let eyeH: CGFloat = (state == .listening ? 13 : 10) * scale * breathe
        let eyeW: CGFloat = (state == .listening ? 7.5 : 6.5) * scale
        let spacing: CGFloat = 9 * scale
        let eyeY = c.y - 4 * scale + look.y * scale

        var glow = ctx
        glow.addFilter(.blur(radius: 5 * scale))

        for side in [-1.0, 1.0] {
            let ex = c.x + side * spacing + look.x * scale
            if smiling || state.isFault {
                var p = Path()
                if smiling && !state.isFault {
                    // yeux rieurs : ^ ^
                    p.move(to: CGPoint(x: ex - eyeW * 0.7, y: eyeY + 2 * scale))
                    p.addQuadCurve(to: CGPoint(x: ex + eyeW * 0.7, y: eyeY + 2 * scale),
                                   control: CGPoint(x: ex, y: eyeY - 6 * scale))
                } else {
                    // yeux en croix
                    let r = 3.5 * scale
                    p.move(to: CGPoint(x: ex - r, y: eyeY - r)); p.addLine(to: CGPoint(x: ex + r, y: eyeY + r))
                    p.move(to: CGPoint(x: ex + r, y: eyeY - r)); p.addLine(to: CGPoint(x: ex - r, y: eyeY + r))
                }
                let style = StrokeStyle(lineWidth: 2.6 * scale, lineCap: .round)
                glow.stroke(p, with: .color(color.opacity(0.8)), style: style)
                ctx.stroke(p, with: .color(color), style: style)
            } else {
                let h = eyeH * blink
                let rect = CGRect(x: ex - eyeW / 2, y: eyeY - h / 2, width: eyeW, height: h)
                let eye = Path(roundedRect: rect, cornerRadius: min(eyeW, h) / 2)
                glow.fill(eye, with: .color(color.opacity(0.9)))
                ctx.fill(eye, with: .color(color))
                // reflet
                if blink > 0.6 {
                    let s = 1.8 * scale
                    ctx.fill(Path(ellipseIn: CGRect(x: rect.minX + 1.2 * scale, y: rect.minY + 1.6 * scale, width: s, height: s)),
                             with: .color(.white.opacity(0.85)))
                }
            }
        }

        // Bouche
        let mouthY = c.y + 9 * scale
        var mouth = Path()
        switch state {
        case .speaking:
            let open = (2 + level * 7) * scale
            mouth.addRoundedRect(in: CGRect(x: c.x - 4 * scale, y: mouthY - open / 2, width: 8 * scale, height: open),
                                 cornerSize: CGSize(width: 3 * scale, height: 3 * scale))
            ctx.fill(mouth, with: .color(color.opacity(0.9)))
        case .listening:
            mouth.addEllipse(in: CGRect(x: c.x - 2 * scale, y: mouthY - 2 * scale, width: 4 * scale, height: 4 * scale))
            ctx.fill(mouth, with: .color(color.opacity(0.7)))
        default:
            let curve: CGFloat = state.isFault ? -3.5 : (smiling ? 5 : (state.isBusy ? -0.5 : 1.5))
            mouth.move(to: CGPoint(x: c.x - 5 * scale, y: mouthY))
            mouth.addQuadCurve(to: CGPoint(x: c.x + 5 * scale, y: mouthY),
                               control: CGPoint(x: c.x, y: mouthY + curve * scale))
            ctx.stroke(mouth, with: .color(color.opacity(0.85)), style: StrokeStyle(lineWidth: 2 * scale, lineCap: .round))
        }

        // Petits points qui tournent quand il réfléchit
        if state.isBusy {
            for k in 0..<3 {
                let a = t * 4 + Double(k) * 2.1
                let p = CGPoint(x: c.x + cos(a) * 19 * scale, y: c.y - 2 * scale + sin(a) * 15 * scale)
                ctx.fill(Path(ellipseIn: CGRect(x: p.x - 1.3 * scale, y: p.y - 1.3 * scale, width: 2.6 * scale, height: 2.6 * scale)),
                         with: .color(color.opacity(0.4 + 0.4 * sin(a))))
            }
        }
        // Ondes quand il écoute (suivent la voix)
        if state == .listening {
            for k in 0..<2 {
                let r = (16 + Double(k) * 5 + level * 6) * scale
                var arcL = Path(); arcL.addArc(center: c, radius: r, startAngle: .degrees(150), endAngle: .degrees(210), clockwise: false)
                var arcR = Path(); arcR.addArc(center: c, radius: r, startAngle: .degrees(-30), endAngle: .degrees(30), clockwise: false)
                let o = 0.25 + level * 0.6 - Double(k) * 0.15
                ctx.stroke(arcL, with: .color(color.opacity(o)), style: StrokeStyle(lineWidth: 1.5 * scale, lineCap: .round))
                ctx.stroke(arcR, with: .color(color.opacity(o)), style: StrokeStyle(lineWidth: 1.5 * scale, lineCap: .round))
            }
        }
    }
}
