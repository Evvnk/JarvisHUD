import AppKit
import Combine
import SwiftUI

/// Le petit compagnon animé de Jarvis, affiché librement sur le bureau.
@MainActor
final class NotchCompanion: ObservableObject {
    /// Vrai : le compagnon reste visible même quand Jarvis est au repos.
    @Published var alwaysVisible = UserDefaults.standard.object(forKey: "companionAlwaysVisible") as? Bool ?? true {
        didSet { UserDefaults.standard.set(alwaysVisible, forKey: "companionAlwaysVisible"); refresh() }
    }

    private let assistant: Assistant
    private var window: NSWindow!
    private var bag = Set<AnyCancellable>()
    static let size = CGSize(width: 150, height: 160)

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
        window.level = .floating
        window.collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle]
        let host = NSHostingView(rootView: view)
        host.menu = menu          // clic droit sur le compagnon : le menu complet de Jarvis
        window.contentView = host
        window.ignoresMouseEvents = !isShown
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
        window?.ignoresMouseEvents = !isShown
        objectWillChange.send()
    }

    /// Position choisie par l'utilisateur (si elle tombe encore sur un écran),
    /// sinon près du coin inférieur droit de l'écran principal.
    private func place() {
        if let saved = UserDefaults.standard.string(forKey: Self.originKey) {
            let origin = NSPointFromString(saved)
            let rect = NSRect(origin: origin, size: Self.size)
            if NSScreen.screens.contains(where: { $0.visibleFrame.intersects(rect.insetBy(dx: 40, dy: 40)) }) {
                window.setFrameOrigin(origin); return
            }
        }
        let screen = NSScreen.main ?? NSScreen.screens.first ?? NSScreen.screens[0]
        let f = screen.visibleFrame
        window.setFrame(NSRect(x: f.maxX - Self.size.width - 20, y: f.minY + 20,
                               width: Self.size.width, height: Self.size.height), display: true)
    }

    // MARK: Déplacement à la souris

    private static let originKey = "companionOrigin"
    private var dragStart: (mouse: NSPoint, origin: NSPoint)?

    /// Suit la souris en coordonnées écran (stables même quand la fenêtre bouge).
    func dragMoved() {
        guard let window else { return }
        let mouse = NSEvent.mouseLocation
        if dragStart == nil {
            dragStart = (mouse, window.frame.origin)
            NSCursor.closedHand.push()
        }
        guard let start = dragStart else { return }
        window.setFrameOrigin(NSPoint(x: start.origin.x + mouse.x - start.mouse.x,
                                      y: start.origin.y + mouse.y - start.mouse.y))
    }

    func dragEnded() {
        guard let window, dragStart != nil else { return }
        dragStart = nil
        NSCursor.pop()
        UserDefaults.standard.set(NSStringFromPoint(window.frame.origin), forKey: Self.originKey)
    }

    func resetPosition() {
        UserDefaults.standard.removeObject(forKey: Self.originKey)
        NSAnimationContext.runAnimationGroup { _ in place() }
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
    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30)) { timeline in
            let t = frozen?.t ?? timeline.date.timeIntervalSinceReferenceDate
            JarvisBot(state: state, accent: accent, smiling: smiling,
                      level: frozen == nil ? assistant.level : 0.5, time: t)
                .scaleEffect(0.95)
                .frame(width: NotchCompanion.size.width, height: NotchCompanion.size.height)
                .contentShape(Rectangle())
                .onTapGesture(perform: onTap)
                // Glisser pour le déplacer n'importe où ; un simple clic ouvre toujours Jarvis.
                .gesture(DragGesture(minimumDistance: 3)
                    .onChanged { _ in companion.dragMoved() }
                    .onEnded { _ in companion.dragEnded() })
                .onHover { inside in inside ? NSCursor.openHand.push() : NSCursor.pop() }
                .contextMenu {
                    Button("Afficher Jarvis") { onTap() }
                    Button("Replacer dans le coin") { companion.resetPosition() }
                }
                .opacity(shown ? 1 : 0)
                .scaleEffect(shown ? 1 : 0.72, anchor: .bottomTrailing)
                .animation(.spring(response: 0.48, dampingFraction: 0.78), value: shown)
                .animation(.spring(response: 0.38, dampingFraction: 0.82), value: active)
                .allowsHitTesting(shown)
        }
    }

    private var accent: Color {
        if assistant.cloud && frozen == nil && state.isBusy { return Theme.amber }
        return smiling && state == .idle ? Color(red: 0.55, green: 1.0, blue: 0.75) : state.color
    }

}

/// Petit robot nacré, visière sombre et yeux lumineux : son visage et ses gestes suivent l'état de Jarvis.
private struct JarvisBot: View {
    let state: AssistantState
    let accent: Color
    let smiling: Bool
    let level: Double
    let time: Double

    private var busy: Bool { state.isBusy }
    /// Flottement doux ; plus vif quand il réfléchit.
    private var bob: CGFloat { CGFloat(sin(time * (busy ? 3.0 : 1.7)) * (busy ? 4.5 : 3.0)) }
    /// Clignement : environ toutes les 4 s, pendant 0,14 s.
    private var blink: Bool {
        guard !state.isFault, !(smiling && state == .idle) else { return false }
        return time.truncatingRemainder(dividingBy: 4.3) < 0.14
    }

    // Matières
    private let pearl = LinearGradient(colors: [Color(white: 1.0), Color(red: 0.88, green: 0.91, blue: 0.97),
                                                Color(red: 0.70, green: 0.75, blue: 0.86)],
                                       startPoint: .topLeading, endPoint: .bottomTrailing)
    private let rim = Color(red: 0.55, green: 0.60, blue: 0.72).opacity(0.55)

    var body: some View {
        ZStack {
            // Ombre au sol : plus petite quand il monte.
            Ellipse()
                .fill(RadialGradient(colors: [Color.black.opacity(0.32), .clear], center: .center, startRadius: 0, endRadius: 34))
                .frame(width: 70 - bob * 2, height: 12)
                .offset(y: 70)
            Ellipse()
                .fill(accent.opacity(0.35))
                .frame(width: 46, height: 8)
                .blur(radius: 8)
                .offset(y: 66)

            VStack(spacing: -6) {
                antenna.zIndex(2)
                head
                    .rotationEffect(.degrees(headTilt))
                    .zIndex(1)
                torso
            }
            .offset(y: bob - 6)

            if busy {
                thinkingDots
                    .offset(x: 44, y: -58 + bob)
                    .transition(.scale.combined(with: .opacity))
            } else if state == .listening {
                Image(systemName: "waveform")
                    .font(.system(size: 13, weight: .bold))
                    .foregroundStyle(accent)
                    .shadow(color: accent.opacity(0.8), radius: 6)
                    .scaleEffect(1 + CGFloat(level) * 0.4)
                    .offset(x: 48, y: -50 + bob)
                    .transition(.scale.combined(with: .opacity))
            }
        }
        .frame(width: 130, height: 156)
        .accessibilityLabel("Jarvis, \(state.label.lowercased())")
    }

    private var headTilt: Double {
        switch state {
        case .listening: return 6 + sin(time * 1.4) * 2
        case .thinking, .transcribing: return sin(time * 1.6) * 5
        default: return sin(time * 0.9) * 1.6
        }
    }

    // MARK: Antenne

    private var antenna: some View {
        VStack(spacing: 0) {
            Circle()
                .fill(RadialGradient(colors: [.white, accent], center: .init(x: 0.35, y: 0.35), startRadius: 0, endRadius: 6))
                .frame(width: 11, height: 11)
                .shadow(color: accent.opacity(0.5 + 0.4 * (sin(time * 3) + 1) / 2), radius: 7)
            Capsule().fill(rim).frame(width: 2.5, height: 9)
        }
        .rotationEffect(.degrees(sin(time * 2.3) * (busy ? 12 : 5)), anchor: .bottom)
        .offset(y: 2)
    }

    // MARK: Tête

    private var head: some View {
        ZStack {
            // Oreilles
            HStack(spacing: 96) {
                ear
                ear
            }
            RoundedRectangle(cornerRadius: 34, style: .continuous)
                .fill(pearl)
                .overlay(RoundedRectangle(cornerRadius: 34, style: .continuous).strokeBorder(rim, lineWidth: 1))
                .overlay(alignment: .top) {
                    // Reflet du haut
                    Capsule()
                        .fill(LinearGradient(colors: [.white.opacity(0.9), .white.opacity(0)], startPoint: .top, endPoint: .bottom))
                        .frame(width: 60, height: 12)
                        .padding(.top, 4)
                }
                .frame(width: 104, height: 82)
                .shadow(color: Color(red: 0.2, green: 0.25, blue: 0.45).opacity(0.25), radius: 3, y: 2)
            visor
        }
        .frame(width: 118, height: 82)
    }

    private var ear: some View {
        Capsule()
            .fill(LinearGradient(colors: [accent.opacity(0.95), accent.opacity(0.55)], startPoint: .top, endPoint: .bottom))
            .overlay(Capsule().strokeBorder(.white.opacity(0.5), lineWidth: 0.8))
            .frame(width: 9, height: 26)
            .shadow(color: accent.opacity(0.6), radius: 4)
    }

    private var visor: some View {
        RoundedRectangle(cornerRadius: 24, style: .continuous)
            .fill(LinearGradient(colors: [Color(red: 0.07, green: 0.09, blue: 0.20), Color(red: 0.02, green: 0.03, blue: 0.09)],
                                 startPoint: .top, endPoint: .bottom))
            .overlay(
                // Lueur des yeux qui se diffuse dans la visière
                RadialGradient(colors: [accent.opacity(0.22), .clear], center: .center, startRadius: 2, endRadius: 46)
            )
            .overlay(alignment: .topLeading) {
                // Reflet vitré
                Capsule()
                    .fill(LinearGradient(colors: [.white.opacity(0.35), .white.opacity(0)], startPoint: .leading, endPoint: .trailing))
                    .frame(width: 26, height: 5)
                    .rotationEffect(.degrees(-18))
                    .offset(x: 10, y: 8)
            }
            .overlay(RoundedRectangle(cornerRadius: 24, style: .continuous).strokeBorder(Color.black.opacity(0.35), lineWidth: 1.5))
            .frame(width: 84, height: 54)
            .overlay(face)
            .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
    }

    // MARK: Visage

    private var gaze: CGSize {
        switch state {
        case .thinking, .transcribing: return CGSize(width: sin(time * 1.8) * 5, height: -3)
        case .listening: return CGSize(width: 0, height: -1)
        default: return CGSize(width: sin(time * 0.5) * 2, height: 0)
        }
    }

    private var face: some View {
        VStack(spacing: 5) {
            HStack(spacing: 20) {
                eye
                eye
            }
            .offset(gaze)
            mouth
        }
        .offset(y: 3)
    }

    @ViewBuilder private var eye: some View {
        if state.isFault {
            Image(systemName: "xmark")
                .font(.system(size: 13, weight: .heavy))
                .foregroundStyle(Theme.red)
                .shadow(color: Theme.red.opacity(0.8), radius: 5)
                .frame(width: 14, height: 20)
        } else if smiling && state == .idle {
            HappyEye()
                .stroke(accent, style: StrokeStyle(lineWidth: 4, lineCap: .round))
                .frame(width: 14, height: 8)
                .shadow(color: accent.opacity(0.9), radius: 5)
                .frame(width: 14, height: 20)
        } else {
            let big = state == .listening
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .fill(LinearGradient(colors: [.white, accent], startPoint: .top, endPoint: .bottom))
                .frame(width: big ? 15 : 13,
                       height: blink ? 2.5 : (big ? 21 + CGFloat(sin(time * 5)) * 1.5 : 18))
                .shadow(color: accent.opacity(0.95), radius: 6)
                .frame(width: 15, height: 22)
        }
    }

    @ViewBuilder private var mouth: some View {
        if state == .speaking {
            HStack(spacing: 2.5) {
                ForEach(0..<5, id: \.self) { i in
                    Capsule().fill(accent)
                        .frame(width: 2.5, height: 2.5 + CGFloat((sin(time * 13 + Double(i) * 1.3) + 1) * (1.5 + level * 4)))
                }
            }
            .frame(height: 12)
            .shadow(color: accent.opacity(0.8), radius: 4)
        } else if state.isFault {
            Capsule().fill(Theme.red.opacity(0.8)).frame(width: 12, height: 2.5).frame(height: 12)
        } else {
            HappyEye()
                .rotation(.degrees(180))
                .stroke(accent.opacity(0.9), style: StrokeStyle(lineWidth: 2.5, lineCap: .round))
                .frame(width: smiling ? 16 : 11, height: smiling ? 6 : 4)
                .shadow(color: accent.opacity(0.8), radius: 4)
                .frame(height: 12)
        }
    }

    // MARK: Corps

    private var torso: some View {
        ZStack {
            HStack(spacing: 58) {
                arm(left: true)
                arm(left: false)
            }
            .offset(y: -2)
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .fill(pearl)
                .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous).strokeBorder(rim, lineWidth: 1))
                .frame(width: 60, height: 46)
                .overlay {
                    // Cœur lumineux, qui bat avec la voix
                    Circle()
                        .fill(RadialGradient(colors: [.white, accent, accent.opacity(0.6)], center: .center, startRadius: 0, endRadius: 8))
                        .frame(width: 13, height: 13)
                        .scaleEffect(1 + CGFloat(level) * 0.35 + CGFloat(sin(time * 2.2)) * 0.05)
                        .shadow(color: accent, radius: 6 + level * 6)
                        .offset(y: 2)
                }
        }
        .frame(width: 100, height: 48)
    }

    private func arm(left: Bool) -> some View {
        let sign: Double = left ? 1 : -1
        let angle: Double
        switch state {
        case .listening where !left: angle = -150 + sin(time * 6) * 18           // il fait coucou
        case .speaking: angle = sign * (14 + sin(time * 4 + (left ? 0 : 1.6)) * 12)
        default: angle = sign * (10 + sin(time * 1.8) * 4)
        }
        return Capsule()
            .fill(pearl)
            .overlay(Capsule().strokeBorder(rim, lineWidth: 1))
            .frame(width: 12, height: 30)
            .rotationEffect(.degrees(angle), anchor: .top)
            .offset(y: 8)
            .animation(.spring(response: 0.5, dampingFraction: 0.7), value: state)
    }

    private var thinkingDots: some View {
        HStack(spacing: 4) {
            ForEach(0..<3, id: \.self) { i in
                Circle().fill(accent)
                    .frame(width: 6, height: 6)
                    .opacity(0.35 + 0.65 * max(0, sin(time * 5 - Double(i) * 0.9)))
                    .shadow(color: accent.opacity(0.8), radius: 4)
            }
        }
        .padding(.horizontal, 8).padding(.vertical, 6)
        .background(Capsule().fill(Color(white: 0.98).opacity(0.85)))
        .overlay(Capsule().strokeBorder(rim, lineWidth: 0.8))
    }
}

/// Œil rieur « ∩ » (retourné, il sert aussi de sourire).
private struct HappyEye: Shape {
    func path(in r: CGRect) -> Path {
        var p = Path()
        p.move(to: CGPoint(x: r.minX, y: r.maxY))
        p.addQuadCurve(to: CGPoint(x: r.maxX, y: r.maxY), control: CGPoint(x: r.midX, y: r.minY - r.height * 0.9))
        return p
    }
}
