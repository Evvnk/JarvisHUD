import AppKit
import AVFoundation
import Speech
import Carbon
import Combine
import SwiftUI
import UserNotifications

@main
enum JarvisMain {
    static func main() {
        let args = CommandLine.arguments
        if let i = args.firstIndex(of: "--logo-terre"), i + 1 < args.count {
            MainActor.assumeIsolated {
                let dir = args[i + 1]
                Snapshot.saveLayer(EarthLogo.preview, to: dir + "/apercu.png")
                Snapshot.saveLayer(ZStack { EarthLogo.holograms; EarthLogo.ring(front: false) }, to: dir + "/arriere.png")
                Snapshot.saveLayer(EarthLogo.earth, to: dir + "/terre.png")
                Snapshot.saveLayer(EarthLogo.ring(front: true), to: dir + "/avant.png")
            }
            return
        }
        if let i = args.firstIndex(of: "--icon-layers"), i + 1 < args.count {
            MainActor.assumeIsolated {
                Snapshot.saveLayer(IconLayers.head, to: args[i + 1] + "/tete.png")
                Snapshot.saveLayer(IconLayers.face, to: args[i + 1] + "/visage.png")
            }
            return
        }
        if let i = args.firstIndex(of: "--icon"), i + 1 < args.count {
            MainActor.assumeIsolated { Snapshot.icon(to: args[i + 1]) }
            return
        }
        if let i = args.firstIndex(of: "--ask"), i + 1 < args.count {
            // Question tapée, chaîne complète sans voix : recherche éventuelle + modèle local.
            Task {
                let q = args[i + 1]
                var system = Memory.load().systemPrompt(cloud: false)
                let t = Date()
                if let query = WebSearch.query(for: q) {
                    let r = await WebSearch.run(query)
                    print(String(format: "Recherche web (%.1f s) : %d caractères trouvés", Date().timeIntervalSince(t), r.count))
                    system += "\n\nRésultats d'une recherche web pour « \(query) » :\n\(r)\n\nRéponds à partir de ces résultats, à l'oral, en citant la source en une phrase."
                }
                var reply = ""
                do {
                    for try await c in JarvisAPI.streamChat([ChatMessage(role: "system", content: system), ChatMessage(role: "user", content: q)]) { reply += c }
                    print(String(format: "Jarvis (%.1f s) : %@", Date().timeIntervalSince(t), reply))
                } catch { print("ÉCHEC : \(error.localizedDescription)") }
                exit(0)
            }
            dispatchMain()
        }
        if let i = args.firstIndex(of: "--action"), i + 1 < args.count {
            // Quelle action le modèle local choisit pour chaque phrase ; avec --exec, il l'exécute.
            let exec = args.contains("--exec")
            let phrases = args[(i + 1)...].filter { $0 != "--exec" }
            Task { @MainActor in
                for phrase in phrases {
                    let t = Date()
                    var call: ToolCall? = MacActions.quickAction(phrase), text = ""
                    if call == nil { call = await MusicQuick.action(for: phrase) }
                    if call == nil { do {
                        for try await e in JarvisAPI.stream(MacActions.routerMessages(for: phrase), tools: MacActions.tools) {
                            switch e { case .tool(let c): call = call ?? c; case .text(let s): text += s }
                        }
                    } catch { print("ÉCHEC : \(error.localizedDescription)") } }
                    let ms = Int(Date().timeIntervalSince(t) * 1000)
                    guard let call else { print("— (\(ms) ms) texte : \(text.prefix(80))  ← \(phrase)"); continue }
                    let argsText = (try? JSONSerialization.data(withJSONObject: call.arguments, options: [.sortedKeys]))
                        .map { String(decoding: $0, as: UTF8.self) } ?? ""
                    print("\(call.name) \(argsText) (\(ms) ms)  ← \(phrase)")
                    if exec {
                        switch await MacActions.run(call) {
                        case .done(let r): print("   → \(r)")
                        case .confirm(let q, _): print("   → (confirmation demandée) \(q)")
                        }
                    }
                }
                exit(0)
            }
            dispatchMain()
        }
        if args.contains("--musique-choix") {
            // Ce que le modèle comprend et ce que Jarvis jouerait, sans rien lancer.
            let phrases = args.drop(while: { $0 != "--musique-choix" }).dropFirst()
            Task { @MainActor in
                guard let lib = await MusicLibrary.load() else { print("Bibliothèque illisible"); exit(1) }
                print("\(lib.tracks.count) morceaux, playlists : \(lib.playlists)")
                for phrase in phrases {
                    var call: ToolCall? = await MusicQuick.action(for: phrase)
                    if call == nil {
                        for try await e in JarvisAPI.stream(MacActions.routerMessages(for: phrase), tools: MacActions.tools) {
                            if case .tool(let c) = e { call = call ?? c }
                        }
                    }
                    guard let call, call.name == "musique" else { print("— \(call?.name ?? "aucune action")  ← \(phrase)"); continue }
                    let args = call.arguments.map { "\($0.key)=\($0.value)" }.sorted().joined(separator: " ")
                    let latest = call.string("action") == "reprendre" || ["true", "1"].contains(call.string("derniere") ?? "")
                    let choice = MusicPicker.choose(title: call.string("titre"), artist: call.string("artiste"), album: call.string("album"),
                                                    playlist: call.string("playlist"), query: call.string("recherche"), latest: latest, in: lib)
                    let what: String
                    switch choice {
                    case .playlist(let p): what = "PLAYLIST « \(p) »"
                    case .track(let t, let r): what = "MORCEAU « \(t.name) » — \(t.artist)\(r.isEmpty ? "" : " (\(r))")"
                    case .none(let why): what = "RIEN : \(why)"
                    }
                    print("[\(args)]\n   → \(what)   ← \(phrase)")
                }
                exit(0)
            }
            dispatchMain()
        }
        if args.contains("--musique-diag") {
            // Playlists (nom, type, nombre de morceaux) et recherche d'artistes, sans rien jouer.
            let artists = args.drop(while: { $0 != "--musique-diag" }).dropFirst()
            Task { @MainActor in
                let pl = await MacActions.osa("""
                tell application "Music"
                    set out to ""
                    repeat with p in (every playlist)
                        set out to out & (name of p) & " | " & (class of p as text) & " | " & (count of tracks of p) & linefeed
                    end repeat
                    return out
                end tell
                """)
                print("PLAYLISTS :\n\(pl ?? "erreur")")
                for a in artists {
                    let r = await MacActions.osa("""
                    tell application "Music"
                        set found to (every track of library playlist 1 whose artist contains "\(a)")
                        set out to "" & (count of found) & " morceaux"
                        repeat with t in found
                            set out to out & linefeed & "  " & (name of t) & " — " & (artist of t)
                        end repeat
                        return out
                    end tell
                    """)
                    print("ARTISTE « \(a) » : \(r ?? "erreur")")
                }
                exit(0)
            }
            dispatchMain()
        }
        if args.contains("--test-projets") {
            // Quel dossier et quel éditeur Jarvis choisirait, sans rien ouvrir.
            MainActor.assumeIsolated {
                for phrase in args.drop(while: { $0 != "--test-projets" }).dropFirst() {
                    let parts = phrase.components(separatedBy: "|")
                    let folder = Projects.find(parts[0])?.path.replacingOccurrences(of: NSHomeDirectory(), with: "~") ?? "INTROUVABLE"
                    let editor = Projects.editor(named: parts.count > 1 ? parts[1] : nil)?.name ?? "aucun éditeur"
                    print("\(folder.padding(toLength: 40, withPad: " ", startingAt: 0)) \(editor.padding(toLength: 20, withPad: " ", startingAt: 0)) ← \(phrase)")
                }
            }
            return
        }
        if let i = args.firstIndex(of: "--ouvrir"), i + 1 < args.count {
            // Ouvre vraiment l'application demandée, comme le ferait la commande vocale.
            if let name = AppLauncher.requestedName(in: args[i + 1]), let app = AppLauncher.find(name) {
                AppLauncher.open(app); print("J'ouvre \(app.name)."); sleep(2)
            } else { print("Introuvable") }
            return
        }
        if args.contains("--test-apps") {
            let apps = AppLauncher.installedApps()
            print("\(Set(apps.map { $0.url }).count) applications trouvées")
            for phrase in args.drop(while: { $0 != "--test-apps" }).dropFirst() {
                guard let name = AppLauncher.requestedName(in: phrase) else { print("—                    ← \(phrase)"); continue }
                let app = AppLauncher.find(name, in: apps)
                print("\((app.map { "OUVRE " + $0.name } ?? "INTROUVABLE « \(name) »").padding(toLength: 22, withPad: " ", startingAt: 0)) ← \(phrase)")
            }
            return
        }
        if args.contains("--test-claquements") {
            // Rejoue des enregistrements dans le vrai détecteur de claquements de l'app.
            for path in args.drop(while: { $0 != "--test-claquements" }).dropFirst() {
                guard let file = try? AVAudioFile(forReading: URL(fileURLWithPath: path)),
                      let buf = AVAudioPCMBuffer(pcmFormat: file.processingFormat,
                                                 frameCapacity: AVAudioFrameCount(file.length)),
                      (try? file.read(into: buf)) != nil, let data = buf.floatChannelData?[0] else {
                    print("illisible : \(path)"); continue
                }
                var det = SnapOnsetDetector(rate: file.processingFormat.sampleRate)
                var onsets: [Double] = []
                var pos = 0
                while pos < Int(buf.frameLength) {
                    let n = min(1024, Int(buf.frameLength) - pos)
                    onsets += det.feed(data + pos, count: n, startTime: Double(pos) / file.processingFormat.sampleRate)
                    pos += n
                }
                let pairs = zip(onsets, onsets.dropFirst()).filter { $1 - $0 > 0.1 && $1 - $0 < 0.9 }
                print("\(URL(fileURLWithPath: path).lastPathComponent) : pics " + onsets.map { String(format: "%.2f", $0) }.joined(separator: " ")
                      + " → doubles claquements : " + (pairs.isEmpty ? "aucun" : pairs.map { String(format: "%.2f–%.2f", $0, $1) }.joined(separator: ", ")))
            }
            return
        }
        if args.contains("--test-recherche") {
            for phrase in args.drop(while: { $0 != "--test-recherche" }).dropFirst() {
                print("\(WebSearch.query(for: phrase).map { "CHERCHE « \($0) »" } ?? "—") ← \(phrase)")
            }
            return
        }
        if args.contains("--test-memoire") {
            for phrase in args.drop(while: { $0 != "--test-memoire" }).dropFirst() {
                switch Memory.command(in: phrase) {
                case .remember(let f)?: print("RETIENT  « \(f) »   ← \(phrase)")
                case .forgetAll?: print("OUBLIE   ← \(phrase)")
                case nil: print("—        \(phrase)")
                }
            }
            return
        }
        if args.contains("--test-reveil") {
            for phrase in args.drop(while: { $0 != "--test-reveil" }).dropFirst() {
                let wakeHit = WakeListener.match(WakeListener.wakeWords, in: phrase) != nil
                let stop = WakeListener.match(WakeListener.stopWords, in: phrase)
                print("\(wakeHit ? "RÉVEIL " : "       ") \(stop.map { "STOP(\($0))" } ?? "        ") \(phrase)")
            }
            return
        }
        if args.contains("--test-commandes") {
            for phrase in args.drop(while: { $0 != "--test-commandes" }).dropFirst() {
                let r = Assistant.modeIntent(phrase)
                print("\(r == nil ? "—      " : (r! ? "CLOUD  " : "LOCAL  ")) \(phrase)")
            }
            return
        }
        if let i = args.firstIndex(of: "--ask-cloud"), i + 1 < args.count {
            Task {
                let t = Date()
                do {
                    let r = try await CodexBridge.ask([ChatMessage(role: "user", content: args[i + 1])])
                    print(String(format: "ChatGPT (%.1f s) : %@", Date().timeIntervalSince(t), r))
                } catch { print("ÉCHEC : \(error.localizedDescription)") }
                exit(0)
            }
            dispatchMain()
        }
        if let i = args.firstIndex(of: "--faces"), i + 1 < args.count {
            MainActor.assumeIsolated { Snapshot.faces(to: args[i + 1]) }
            return
        }
        if let i = args.firstIndex(of: "--snapshot"), i + 1 < args.count {
            MainActor.assumeIsolated { Snapshot.render(to: args[i + 1], stateName: args.dropFirst(i + 2).first,
                                                       dark: args.contains("sombre"), frost: args.last.flatMap(Double.init)) }
            return
        }
        if let i = args.firstIndex(of: "--selftest"), i + 1 < args.count {
            Task { await SelfTest.run(wav: args[i + 1]); exit(0) }
            dispatchMain()
        }
        let app = NSApplication.shared
        let delegate = AppDelegate()
        app.delegate = delegate
        app.setActivationPolicy(.accessory)  // pas d'icône dans le Dock
        app.run()
    }
}

/// Fenêtre sans bordure, translucide, au-dessus des autres.
final class HUDWindow: NSWindow {
    private var glassView: NSView?
    private var bag = Set<AnyCancellable>()
    private var appearanceWatch: NSKeyValueObservation?

    init<V: View>(root: V) {
        super.init(contentRect: NSRect(x: 0, y: 0, width: 980, height: 660),
                   styleMask: [.borderless, .fullSizeContentView],
                   backing: .buffered, defer: false)
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        level = .floating
        isMovableByWindowBackground = true
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        let host = NSHostingView(rootView: root)
        let frame = NSRect(x: 0, y: 0, width: 980, height: 660)
        host.frame = frame
        if #available(macOS 26.0, *) {
            // Verre Liquid Glass « clair », comme les widgets du bureau : un voile neutre
            // (blanc en clair, anthracite en sombre) dont l'opacité suit le curseur.
            let glass = NSGlassEffectView(frame: frame)
            glass.style = .clear
            glass.cornerRadius = 34
            glass.contentView = host
            contentView = glass
            glassView = glass
        } else {
            contentView = host
        }
        center()

        MainActor.assumeIsolated {
            let style = GlassStyle.shared
            style.$mode.combineLatest(style.$frost)
                .receive(on: RunLoop.main)
                .sink { [weak self] _, _ in MainActor.assumeIsolated { self?.applyStyle() } }
                .store(in: &bag)
        }
        // En mode Auto, suivre le passage clair ↔ sombre de macOS.
        appearanceWatch = observe(\.effectiveAppearance) { win, _ in
            DispatchQueue.main.async { MainActor.assumeIsolated { win.applyStyle() } }
        }
    }

    @MainActor func applyStyle() {
        let style = GlassStyle.shared
        if appearance?.name != style.mode.nsAppearance?.name { appearance = style.mode.nsAppearance }
        let dark = effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
        if #available(macOS 26.0, *), let glass = glassView as? NSGlassEffectView {
            glass.tintColor = style.tint(dark: dark)
        }
    }

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, UNUserNotificationCenterDelegate {
    let assistant = Assistant()
    let telemetry = Telemetry()
    private var window: HUDWindow!
    private var statusItem: NSStatusItem!
    private var hotKey: HotKey?
    private var cancellables = Set<AnyCancellable>()
    private var appMenu: NSMenu?

    func applicationDidFinishLaunching(_ notification: Notification) {
        UNUserNotificationCenter.current().delegate = self
        Notifier.setup()

        window = HUDWindow(root: HUDView(assistant: assistant, telemetry: telemetry, onClose: { [weak self] in self?.hide() }))
        setupStatusItem()
        telemetry.start()

        // ⌥⌘J : afficher Jarvis et parler
        hotKey = HotKey(keyCode: UInt32(kVK_ANSI_J), modifiers: UInt32(optionKey | cmdKey)) {
            DispatchQueue.main.async { MainActor.assumeIsolated { self.summon() } }
        }
        // Échap : masquer
        NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            if event.keyCode == UInt16(kVK_Escape) { self?.hide(); return nil }
            return event
        }
        assistant.$state.sink { [weak self] state in self?.updateIcon(state) }.store(in: &cancellables)

        // Le petit compagnon flottant ; un clic dessus ouvre Jarvis.
        companion = NotchCompanion(assistant: assistant, menu: appMenu) { [weak self] in self?.summon() }
        assistant.$cloud.sink { [weak self] on in self?.cloudItem?.state = on ? .on : .off }.store(in: &cancellables)
        companion?.$alwaysVisible.sink { [weak self] on in self?.companionItem?.state = on ? .on : .off }.store(in: &cancellables)

        // Réveil : « Hey Jarvis » ou double claquement → salutation puis écoute.
        wake.onWake = { [weak self] _ in self?.assistant.wakeUp() }
        wake.onBarge = { [weak self] resume in
            guard let self, self.assistant.state == .speaking else { return }
            self.assistant.interrupt()
            if resume { self.assistant.startListening(chime: false) }   // « attends » : il t'écoute
        }
        assistant.prepareGreetings()
        Task {
            print("[\(Date())] Démarrage : autorisation micro = \(AVCaptureDevice.authorizationStatus(for: .audio).rawValue), reconnaissance vocale = \(SFSpeechRecognizer.authorizationStatus().rawValue) (0 = pas encore demandée, 2 = refusée, 3 = accordée)")
            fflush(stdout)
            let mic = await AudioRecorder.requestPermission()
            let speech = await WakeListener.requestPermissions()
            print("[\(Date())] Autorisations : micro \(mic ? "OK" : "REFUSÉ"), reconnaissance vocale \(speech ? "OK" : "REFUSÉE")")
            fflush(stdout)
            self.startWake()
            self.assistant.$state.dropFirst().removeDuplicates()
                .sink { [weak self] s in self?.wakeFollow(s) }
                .store(in: &self.cancellables)
        }


        if !CommandLine.arguments.contains("--hidden") { show() }
    }

    /// Ouvrir Jarvis depuis le Finder ou Spotlight alors qu'il tourne déjà : afficher le HUD.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        show()
        return true
    }

    /// Raccourci, « Hey Jarvis » ou claquements : démarrer l'écoute sans ouvrir le HUD.
    func summon() {
        assistant.toggleListening()
    }

    func show() {
        NSApp.activate(ignoringOtherApps: true)
        window.alphaValue = 0
        window.makeKeyAndOrderFront(nil)
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.25
            window.animator().alphaValue = 1
        }
    }

    func hide() {
        NSAnimationContext.runAnimationGroup({ ctx in
            ctx.duration = 0.18
            window.animator().alphaValue = 0
        }, completionHandler: {
            MainActor.assumeIsolated { self.window.orderOut(nil) }
        })
    }

    private func setupStatusItem() {
        // Position mémorisée par macOS (en points depuis le bord droit) : près de l'horloge,
        // loin de la notch où les icônes en trop sont masquées.
        let key = "NSStatusItem Preferred Position JarvisStatus"
        if UserDefaults.standard.object(forKey: key) == nil { UserDefaults.standard.set(230, forKey: key) }
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        statusItem.autosaveName = "JarvisStatus"
        statusItem.isVisible = true
        updateIcon(.idle)
        let menu = NSMenu()
        menu.addItem(withTitle: "Afficher le HUD de Jarvis", action: #selector(menuShow), keyEquivalent: "").target = self
        menu.addItem(withTitle: "Parler (⌥⌘J)", action: #selector(menuTalk), keyEquivalent: "").target = self
        menu.addItem(.separator())
        // Apparence et curseur du verre, directement dans le menu (comme le Centre de contrôle).
        let looks = NSMenuItem()
        let controls = NSHostingView(rootView: AppearanceControls(compact: true))
        controls.frame = NSRect(origin: .zero, size: controls.fittingSize)
        looks.view = controls
        menu.addItem(looks)
        menu.addItem(.separator())
        cloudItem = menu.addItem(withTitle: "Répondre avec ChatGPT (cloud)", action: #selector(menuCloud), keyEquivalent: "")
        cloudItem?.target = self
        companionItem = menu.addItem(withTitle: "Compagnon toujours visible", action: #selector(menuCompanion), keyEquivalent: "")
        companionItem?.target = self
        menu.addItem(.separator())
        voiceWakeItem = menu.addItem(withTitle: "Réveil par « Hey Jarvis »", action: #selector(menuVoiceWake), keyEquivalent: "")
        voiceWakeItem?.target = self
        snapWakeItem = menu.addItem(withTitle: "Réveil par double claquement de doigts", action: #selector(menuSnapWake), keyEquivalent: "")
        snapWakeItem?.target = self
        searchItem = menu.addItem(withTitle: "Recherche web automatique (actualité, météo…)", action: #selector(menuSearch), keyEquivalent: "")
        searchItem?.target = self
        searchItem?.state = WebSearch.autoEnabled ? .on : .off
        menu.addItem(.separator())
        menu.addItem(withTitle: "Quitter Jarvis", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        statusItem.menu = menu
        appMenu = menu
    }

    private func updateIcon(_ state: AssistantState) {
        let symbol: String
        switch state {
        case .listening: symbol = "waveform.circle.fill"
        case .thinking, .transcribing: symbol = "circle.dotted.circle"
        case .speaking: symbol = "speaker.wave.2.circle.fill"
        case .offline, .error: symbol = "exclamationmark.circle"
        default: symbol = "circle.circle"
        }
        statusItem?.button?.image = NSImage(systemSymbolName: symbol, accessibilityDescription: "Jarvis")
    }

    private var companion: NotchCompanion?
    private let wake = WakeListener()
    private var voiceWakeItem: NSMenuItem?
    private var searchItem: NSMenuItem?
    private var snapWakeItem: NSMenuItem?
    private var resumeWake: DispatchWorkItem?
    private var cloudItem: NSMenuItem?
    private var companionItem: NSMenuItem?

    @objc private func menuCloud() { assistant.toggleCloud() }
    @objc private func menuCompanion() { companion?.alwaysVisible.toggle() }

    @objc private func menuShow() { show() }

    @objc private func menuSearch() {
        WebSearch.autoEnabled.toggle()
        searchItem?.state = WebSearch.autoEnabled ? .on : .off
    }

    @objc private func menuVoiceWake() { setWake(voice: !UserDefaults.standard.bool(forKey: "wakeVoiceOff") ? false : true, snap: nil) }
    @objc private func menuSnapWake() { setWake(voice: nil, snap: UserDefaults.standard.bool(forKey: "wakeSnapOff")) }

    /// Active ou coupe un mode de réveil, puis relance l'écoute de fond.
    private func setWake(voice: Bool?, snap: Bool?) {
        if let voice { UserDefaults.standard.set(!voice, forKey: "wakeVoiceOff") }
        if let snap { UserDefaults.standard.set(!snap, forKey: "wakeSnapOff") }
        wake.stop()
        startWake()
    }

    private func startWake() {
        let voiceOn = !UserDefaults.standard.bool(forKey: "wakeVoiceOff")
        let snapOn = !UserDefaults.standard.bool(forKey: "wakeSnapOff")
        wake.useVoice = voiceOn
        wake.useSnap = snapOn
        voiceWakeItem?.state = voiceOn ? .on : .off
        snapWakeItem?.state = snapOn ? .on : .off
        guard assistant.state == .idle else { return }
        wake.stop()
        wake.mode = .wake
        wake.start()
        if voiceOn, let problem = wake.voiceProblem {
            voiceWakeItem?.title = "Réveil par « Hey Jarvis » (indisponible)"
            voiceWakeItem?.toolTip = problem
            print("Réveil vocal indisponible : \(problem)")
        }
    }

    /// Le micro de fond se met en pause pendant que Jarvis écoute ou parle
    /// (il ne doit pas s'entendre dire « Jarvis »), puis reprend.
    private func wakeFollow(_ state: AssistantState) {
        resumeWake?.cancel()
        if state == .idle || state.isFault {
            let item = DispatchWorkItem { [weak self] in self?.startWake() }
            resumeWake = item
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.2, execute: item)
        } else if state == .speaking {
            // Pendant qu'il parle : on peut l'interrompre (« stop », « attends »…).
            wake.stop()
            wake.mode = .barge
            wake.start()
        } else {
            wake.stop()
        }
    }
    @objc private func menuTalk() { summon() }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter,
                                            willPresent notification: UNNotification) async -> UNNotificationPresentationOptions {
        [.banner, .list]
    }
}

// MARK: - Outils de vérification

/// `Jarvis --snapshot fichier.png [état]` : capture du HUD sans fenêtre ni permission.
@MainActor
enum Snapshot {
    static func render(to path: String, stateName: String?, dark: Bool = true, frost: Double? = nil) {
        if let frost { GlassStyle.shared.frost = frost }
        let assistant = Assistant()
        let states: [String: AssistantState] = ["idle": .idle, "listening": .listening, "thinking": .thinking,
                                                 "speaking": .speaking, "offline": .offline]
        assistant.state = states[stateName ?? "speaking"] ?? .speaking
        assistant.level = assistant.state == .idle ? 0.05 : 0.6
        assistant.lastLatency = 0.43
        assistant.journal = [
            Entry(role: .user, text: "Quel temps fera-t-il demain matin ?"),
            Entry(role: .jarvis, text: "Je n'ai pas encore accès à la météo, je le crains. Souhaitez-vous que je vous aide à brancher une source locale ?"),
            Entry(role: .user, text: "Rappelle-moi ce qu'est une liste chaînée."),
        ]
        assistant.subtitle = "Une liste chaînée est une suite d'éléments où chacun pointe vers le suivant, ce qui rend les insertions très rapides."
        let telemetry = Telemetry()
        telemetry.cpu = 0.27
        telemetry.cpuHistory = (0..<48).map { (i: Int) -> Double in
            let x = Double(i)
            let wave: Double = 0.12 * sin(x / 4)
            return 0.15 + wave + Double(i % 5) * 0.02
        }
        telemetry.memUsedGB = 11.4
        telemetry.mlxOnline = true
        telemetry.apiOnline = true

        // Faux fond d'écran coloré derrière, pour juger la transparence du verre.
        let scene = ZStack {
            LinearGradient(colors: [Color(red: 0.95, green: 0.55, blue: 0.35), Color(red: 0.45, green: 0.30, blue: 0.75),
                                    Color(red: 0.10, green: 0.35, blue: 0.55)], startPoint: .topLeading, endPoint: .bottomTrailing)
            Circle().fill(Color(red: 1.0, green: 0.85, blue: 0.4)).frame(width: 420).blur(radius: 60).offset(x: -300, y: -160)
            Circle().fill(Color(red: 0.2, green: 0.8, blue: 0.7)).frame(width: 380).blur(radius: 70).offset(x: 330, y: 200)
            HUDView(assistant: assistant, telemetry: telemetry, snapshot: true)
        }
        .frame(width: 1060, height: 740)
        .environment(\.colorScheme, dark ? .dark : .light)
        save(scene, scale: 2, to: path)
    }

    /// Planche des expressions du compagnon animé.
    static func faces(to path: String) {
        let assistant = Assistant()
        assistant.subtitle = "La capitale de l'Italie, c'est Rome."
        let companion = NotchCompanion.preview(assistant: assistant)
        let cases: [(AssistantState, Bool, Double)] = [
            (.idle, false, 1.0), (.listening, false, 2.0), (.thinking, false, 3.0),
            (.speaking, false, 4.0), (.idle, true, 5.0), (.offline, false, 6.0),
        ]
        let sheet = VStack(spacing: 14) {
            ForEach(Array(cases.enumerated()), id: \.offset) { _, c in
                CompanionView(assistant: assistant, companion: companion, frozen: (c.0, c.1, c.2))
            }
        }
        .padding(24)
        .background(Color(white: 0.16))
        save(sheet, scale: 2, to: path)
    }

    /// Icône 1024 px : le noyau dans un carré arrondi.
    static func icon(to path: String) {
        save(JarvisIcon().frame(width: 1024, height: 1024), scale: 1, to: path)
    }

    static func saveLayer<V: View>(_ view: V, to path: String) { save(view, scale: 1, to: path) }

    private static func save<V: View>(_ view: V, scale: CGFloat, to path: String) {
        let renderer = ImageRenderer(content: view)
        renderer.scale = scale
        renderer.isOpaque = false
        guard let image = renderer.nsImage, let tiff = image.tiffRepresentation,
              let rep = NSBitmapImageRep(data: tiff),
              let png = rep.representation(using: .png, properties: [:]) else {
            print("Échec du rendu"); return
        }
        try? png.write(to: URL(fileURLWithPath: path))
        print("Capture : \(path)")
    }
}

/// `Jarvis --selftest voix.wav` : transcription → réponse → voix, avec les temps.
enum SelfTest {
    static func run(wav: String) async {
        do {
            var t = Date()
            let text = try await JarvisAPI.transcribe(URL(fileURLWithPath: wav))
            print(String(format: "1. Transcription (%.2f s) : %@", Date().timeIntervalSince(t), text))

            t = Date()
            var reply = ""
            var firstChunk: Double?
            var firstSentence: Double?
            let messages = [ChatMessage(role: "system", content: Config.persona), ChatMessage(role: "user", content: text)]
            for try await chunk in JarvisAPI.streamChat(messages) {
                if firstChunk == nil { firstChunk = Date().timeIntervalSince(t) }
                reply += chunk
                if firstSentence == nil, Assistant.sentenceEnd(in: reply, firstChunk: true) != nil {
                    firstSentence = Date().timeIntervalSince(t)
                }
            }
            print(String(format: "2. Réponse (premier mot %.2f s, première phrase %.2f s, total %.2f s) : %@",
                         firstChunk ?? 0, firstSentence ?? 0, Date().timeIntervalSince(t), reply))

            t = Date()
            let first = Assistant.sentenceEnd(in: reply + " ", firstChunk: true).map { String((reply + " ")[..<$0]) } ?? reply
            let url = await Speaker.synthesize(Speaker.clean(first))
            print(String(format: "3. Voix (%.2f s) : %@", Date().timeIntervalSince(t), url?.path ?? "ÉCHEC"))
        } catch {
            print("ÉCHEC : \(error.localizedDescription)")
        }
    }
}
