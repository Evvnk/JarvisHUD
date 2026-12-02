import SwiftUI

struct Entry: Identifiable {
    enum Role { case user, jarvis }
    let id = UUID()
    let role: Role
    var text: String
    let date = Date()

    var time: String {
        let f = DateFormatter()
        f.dateFormat = "HH:mm"
        return f.string(from: date)
    }
}

/// Le cerveau de l'interface : écoute → transcription → réponse → voix.
@MainActor
final class Assistant: ObservableObject {
    @Published var state: AssistantState = .idle
    @Published var level: Double = 0
    @Published var subtitle = "Bonjour. Appuyez sur ⌥⌘J ou touchez le noyau pour me parler."
    @Published var journal: [Entry] = []
    @Published var lastLatency: Double?

    private let recorder = AudioRecorder()
    private let speaker = Speaker()
    /// Mémoire durable (faits + derniers échanges), sur ce Mac uniquement.
    private var memory = Memory.load()
    private var replyTask: Task<Void, Never>?

    init() {
        // Reprend la conversation là où elle s'était arrêtée.
        for m in memory.history.suffix(6) {
            journal.append(Entry(role: m.role == "user" ? .user : .jarvis, text: m.content))
        }
        recorder.onLevel = { [weak self] v in self?.push(level: Double(v)) }
        speaker.onLevel = { [weak self] v in self?.push(level: Double(v)) }
        speaker.onStart = { [weak self] in
            guard let self else { return }
            if self.state == .thinking { self.state = .speaking }
        }
        MacActions.announce = { [weak self] message in self?.say(message) }
        MusicHistory.start()
    }

    private func push(level v: Double) {
        level = level * 0.55 + v * 0.45
    }

    // MARK: - Actions

    /// Raccourci clavier ou clic sur le noyau.
    func toggleListening() {
        switch state {
        case .listening:
            recorder.stop()
        case .transcribing:
            break
        case .thinking, .speaking:
            interrupt()
            startListening()
        default:
            startListening()
        }
    }

    func interrupt() {
        replyTask?.cancel()
        replyTask = nil
        speaker.stop()
        state = .idle
        level = 0
    }

    // MARK: - Réveil (« Hey Jarvis », double claquement)

    static let greetings = [
        "Hey ! Comment ça va ? Qu'est-ce que je peux faire pour toi ?",
        "Oui, je suis là. Dis-moi tout.",
        "Salut ! Je t'écoute, qu'est-ce qu'il te faut ?",
    ]
    private var greetingFiles: [Int: URL] = [:]

    /// Prépare les salutations avec la voix de Jarvis, pour qu'elles partent instantanément.
    func prepareGreetings() {
        let dir = Config.home.appendingPathComponent(".openjarvis/voix/salutations")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        Task.detached { [weak self] in
            // Attendre que le serveur de voix soit prêt (sinon la salutation aurait la mauvaise voix).
            for _ in 0..<90 {
                if await JarvisAPI.isUp(Config.voiceServer.appendingPathComponent("health")) { break }
                try? await Task.sleep(nanoseconds: 2_000_000_000)
            }
            for (i, phrase) in Assistant.greetings.enumerated() {
                guard let tmp = await Speaker.synthesize(phrase) else { continue }
                let dest = dir.appendingPathComponent("salut-\(i).wav")
                try? FileManager.default.removeItem(at: dest)
                if (try? FileManager.default.moveItem(at: tmp, to: dest)) != nil {
                    await MainActor.run { self?.greetingFiles[i] = dest }
                }
            }
        }
    }

    /// Réveil : Jarvis salue, puis écoute.
    func wakeUp() {
        guard state == .idle || state.isFault else { return }
        let i = Int.random(in: 0..<Assistant.greetings.count)
        let phrase = Assistant.greetings[i]
        state = .speaking
        subtitle = phrase
        journal.append(Entry(role: .jarvis, text: phrase))
        Task {
            if let url = greetingFiles[i] {
                await speaker.playPrepared(url)
            } else {
                speaker.enqueue(phrase)        // salutations pas encore prêtes : synthèse à la volée
                await speaker.waitUntilIdle()
            }
            guard state == .speaking else { return }
            state = .idle
            startListening(chime: false)
        }
    }

    func startListening(chime: Bool = true) {
        Task {
            guard await AudioRecorder.requestPermission() else {
                state = .error("micro")
                subtitle = "Le micro est refusé. Autorisez Jarvis dans Réglages Système › Confidentialité et sécurité › Micro."
                return
            }
            state = .listening
            subtitle = "À l'écoute…"
            // Petit signal sonore, puis on laisse le son s'éteindre avant de mesurer le bruit de fond.
            if chime {
                NSSound(named: "Tink")?.play()
                try? await Task.sleep(nanoseconds: 250_000_000)
            }
            guard state == .listening else { return }
            do {
                try recorder.start { [weak self] url in
                    Task { @MainActor in await self?.handleRecording(url) }
                }
            } catch {
                state = .error("micro")
                subtitle = "Micro indisponible : \(error.localizedDescription)"
            }
        }
    }

    private func handleRecording(_ url: URL?) async {
        level = 0
        guard let url else {
            state = .idle
            subtitle = "Je n'ai rien entendu."
            Notifier.clear()
            return
        }
        state = .transcribing
        subtitle = "Transcription…"
        do {
            let text = try await JarvisAPI.transcribe(url)
            guard !text.isEmpty else {
                state = .idle
                subtitle = "Je n'ai rien entendu."
                Notifier.clear()
                return
            }
            send(text)
        } catch {
            fail(error)
        }
    }

    func send(_ raw: String) {
        let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        replyTask?.cancel()
        speaker.stop()
        if handleConfirmation(text) { return }
        if handleAppCommand(text) { return }
        if handleModeCommand(text) { return }
        if handleMemoryCommand(text) { return }

        journal.append(Entry(role: .user, text: text))
        subtitle = text
        state = .thinking

        journal.append(Entry(role: .jarvis, text: ""))
        let index = journal.count - 1
        let started = Date()
        // Consigne (personnalité, date, faits retenus) + 12 derniers messages + la question.
        let system = memory.systemPrompt(cloud: cloud)
        let past = Array(memory.history.suffix(12))
        let searchQuery = WebSearch.query(for: text)

        replyTask = Task {
            // Recherche web si la question en a besoin : seule la question part sur internet.
            var context = system
            if let q = searchQuery {
                searching = true
                let results = await WebSearch.run(q)
                searching = false
                if Task.isCancelled { return }
                if !results.isEmpty {
                    context += "\n\nRésultats d'une recherche web faite à l'instant pour « \(q) » :\n\(results)\n\n"
                        + "Réponds à partir de ces résultats, à l'oral, sans lire d'adresse web. "
                        + "Si utile, cite la source en une phrase (par exemple : d'après Météo-France). "
                        + "S'ils ne répondent pas à la question, dis-le simplement."
                }
            }
            let messages = [ChatMessage(role: "system", content: context)] + past
                + [ChatMessage(role: "user", content: text)]
            var full = ""
            var pending = ""
            var first = true
            var spokeOnce = false
            var action: ToolCall?
            do {
                // Aiguillage : si la phrase ressemble à une demande d'action, le modèle local
                // (consigne courte, sans personnalité) décide s'il faut agir sur le Mac.
                // Il s'arrête au premier mot de texte, donc une simple question ne coûte presque rien.
                if let quick = MacActions.quickAction(text) {
                    action = quick
                } else if let fixed = MacActions.correction(text), let last = lastAction, Date().timeIntervalSince(last.at) < 300 {
                    action = last.call.correcting(with: fixed)   // « non, c'est Himra »
                } else if MacActions.isRetry(text), let last = lastAction, Date().timeIntervalSince(last.at) < 600 {
                    action = last.call                       // « réessaie », « ça n'a pas marché »…
                } else if let music = await MusicQuick.action(for: text) {
                    action = music                               // « la dernière de X », « ma playlist X »…
                } else if MacActions.mayBeAction(text) {
                    action = await firstLocalAction(MacActions.routerMessages(for: text))
                }
                let chunks: AsyncThrowingStream<String, Error> = action != nil ? AsyncThrowingStream { $0.finish() } : source(messages)
                for try await chunk in chunks {
                    if Task.isCancelled { return }
                    if first { first = false; lastLatency = Date().timeIntervalSince(started) }
                    full += chunk
                    pending += chunk
                    journal[index].text = full
                    subtitle = full
                    // La première phrase part le plus tôt possible (coupure à la virgule autorisée).
                    while let cut = Assistant.sentenceEnd(in: pending, firstChunk: !spokeOnce) {
                        speaker.enqueue(String(pending[..<cut]))
                        pending = String(pending[cut...])
                        spokeOnce = true
                    }
                }
                if Task.isCancelled { return }
                if let action, full.trimmingCharacters(in: .whitespacesAndNewlines).count < 3 {
                    lastLatency = Date().timeIntervalSince(started)
                    await perform(action, user: text, index: index)
                    return
                }
                if !pending.trimmingCharacters(in: .whitespaces).isEmpty { speaker.enqueue(pending) }
                memory.remember([ChatMessage(role: "user", content: text), ChatMessage(role: "assistant", content: full)])
                memory.save()
                await speaker.waitUntilIdle()
                if !Task.isCancelled {
                    state = .idle
                    level = 0
                    smile()
                }
            } catch {
                if !Task.isCancelled { fail(error) }
            }
        }
    }

    // MARK: - Mode cloud (ChatGPT via Codex)

    /// Faux = tout reste en local (par défaut). Vrai = ChatGPT répond via Codex.
    @Published var cloud: Bool = UserDefaults.standard.bool(forKey: "cloudMode") {
        didSet { UserDefaults.standard.set(cloud, forKey: "cloudMode") }
    }

    /// Commandes vocales traitées sur le Mac, sans passer par un modèle :
    /// « passe en mode ChatGPT », « active le cloud », « repasse en local », « coupe ChatGPT »…
    /// « Ouvre Safari », « lance le Terminal »… : traité ici, sans modèle.
    private func handleAppCommand(_ text: String) -> Bool {
        // « Lance la musique », « ouvre le projet X dans VS Code »… : c'est une action pour le modèle.
        guard let name = AppLauncher.requestedName(in: text), !MacActions.isRicherRequest(name),
              let app = AppLauncher.find(name) else { return false }
        AppLauncher.open(app)
        let reply = "J'ouvre \(app.name)."
        journal.append(Entry(role: .user, text: text))
        journal.append(Entry(role: .jarvis, text: reply))
        subtitle = reply
        state = .thinking
        speaker.enqueue(reply)
        Task {
            await speaker.waitUntilIdle()
            if state == .thinking || state == .speaking { state = .idle; level = 0; smile() }
        }
        return true
    }

    // MARK: - Actions sur le Mac

    /// Dernière action exécutée, pour « réessaie » (valable dix minutes).
    private var lastAction: (call: ToolCall, at: Date)?

    /// Action difficile à annuler, en attente d'un « oui » (valable une minute).
    private var pendingConfirmation: (perform: @MainActor () async -> String, asked: Date)?

    /// Exécute une action choisie par le modèle, puis le dit (ou demande confirmation).
    private func perform(_ call: ToolCall, user: String, index: Int) async {
        print("[\(Date())] Action : \(call.name) \(call.arguments)")
        lastAction = (call, Date())
        switch await MacActions.run(call) {
        case .done(let reply):
            finishReply(reply, user: user, index: index)
        case .confirm(let question, let action):
            pendingConfirmation = (action, Date())
            finishReply(question, user: user, index: index, listenAfter: true)
        }
    }

    /// Réponse courte : écrite, dite, mémorisée ; éventuellement Jarvis réécoute ensuite.
    private func finishReply(_ reply: String, user: String?, index: Int? = nil, listenAfter: Bool = false) {
        if let index, journal.indices.contains(index) { journal[index].text = reply }
        else { journal.append(Entry(role: .jarvis, text: reply)) }
        subtitle = reply
        if state != .speaking { state = .thinking }
        speaker.enqueue(reply)
        if let user {
            memory.remember([ChatMessage(role: "user", content: user), ChatMessage(role: "assistant", content: reply)])
            memory.save()
        }
        replyTask = Task {
            await speaker.waitUntilIdle()
            guard !Task.isCancelled, state == .thinking || state == .speaking else { return }
            state = .idle
            level = 0
            if listenAfter { startListening(chime: false) } else { smile() }
        }
    }

    /// Annonce spontanée (fin d'un minuteur…), sans couper une réponse en cours.
    func say(_ message: String) {
        guard state == .idle || state.isFault else {
            Task { try? await Task.sleep(nanoseconds: 2_000_000_000); say(message) }
            return
        }
        finishReply(message, user: nil)
    }

    /// Réponse à « Tu confirmes ? » : oui → l'action part ; non → annulée ; autre chose → oubliée.
    private func handleConfirmation(_ text: String) -> Bool {
        guard let pending = pendingConfirmation else { return false }
        pendingConfirmation = nil
        guard Date().timeIntervalSince(pending.asked) < 60 else { return false }
        let t = AppLauncher.normalize(text)
        let yes = ["oui", "ouais", "ouaisvasy", "vasy", "confirme", "jeconfirme", "ok", "daccord", "biensur", "fais le", "faisle", "ouivasy", "ouiconfirme", "yes", "exactement", "cestca"]
        let no = ["non", "nonmerci", "annule", "laisse", "laissetomber", "stop", "attends", "pas maintenant", "pasmaintenant", "surtoutpas", "nan"]
        let isYes = yes.contains(t) || (t.hasPrefix("oui") && t.count < 20)
        let isNo = no.contains(t) || (t.hasPrefix("non") && t.count < 20)
        guard isYes || isNo else { return false }
        journal.append(Entry(role: .user, text: text))
        guard isYes else {
            finishReply("D'accord, j'annule.", user: text)
            return true
        }
        state = .thinking
        Task {
            let reply = await pending.perform()
            finishReply(reply, user: text)
        }
        return true
    }

    /// Le modèle local décide seulement s'il faut agir (s'arrête au premier mot de texte).
    private func firstLocalAction(_ messages: [ChatMessage]) async -> ToolCall? {
        do {
            for try await event in JarvisAPI.stream(messages, tools: MacActions.tools) {
                switch event {
                case .tool(let call): return call
                case .text(let t) where !t.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty: return nil
                default: continue
                }
            }
        } catch {}
        return nil
    }

    /// « Retiens que… », « oublie tout » : traité ici, sans modèle.
    private func handleMemoryCommand(_ text: String) -> Bool {
        guard let command = Memory.command(in: text) else { return false }
        let reply: String
        switch command {
        case .remember(let fact):
            memory.facts.append(fact)
            reply = "C'est noté, je m'en souviendrai."
        case .forgetAll:
            memory = Memory()
            journal.removeAll()
            journal.append(Entry(role: .user, text: text))
            reply = "C'est fait, j'ai tout oublié. On repart de zéro."
        }
        memory.save()
        if case .remember = command { journal.append(Entry(role: .user, text: text)) }
        journal.append(Entry(role: .jarvis, text: reply))
        subtitle = reply
        state = .thinking
        speaker.enqueue(reply)
        Task {
            await speaker.waitUntilIdle()
            if state == .thinking || state == .speaking { state = .idle; level = 0; smile() }
        }
        return true
    }

    /// true = passer sur ChatGPT, false = repasser en local, nil = phrase ordinaire.
    nonisolated static func modeIntent(_ text: String) -> Bool? {
        let t = text.lowercased().folding(options: .diacriticInsensitive, locale: Locale(identifier: "fr_FR"))
        func has(_ pattern: String) -> Bool { t.range(of: pattern, options: .regularExpression) != nil }
        let wantsCloud = has(#"\b(passe|mets|met|active|bascule|utilise|branche).{0,25}(chat ?gpt|chat g p t|cloud|codex)"#)
            || has(#"mode (chat ?gpt|cloud)"#) && !has("(coupe|desactive|quitte|sors)")
        let wantsLocal = has(#"(repasse|reviens|retourne|passe|mets|bascule).{0,25}local"#)
            || has(#"(coupe|desactive|quitte|sors|arrete).{0,25}(chat ?gpt|cloud|codex)"#)
            || has(#"mode local"#)
        guard wantsCloud != wantsLocal, t.count < 80 else { return nil }
        return wantsCloud
    }

    private func handleModeCommand(_ text: String) -> Bool {
        guard let wantsCloud = Assistant.modeIntent(text) else { return false }
        journal.append(Entry(role: .user, text: text))
        let reply: String
        if wantsCloud {
            guard CodexBridge.isAvailable else { return false }
            cloud = true
            reply = "C'est fait, je passe par ChatGPT maintenant. Tes questions partent chez OpenAI."
        } else {
            cloud = false
            reply = "C'est noté, je repasse en local. Plus rien ne sort de ton Mac."
        }
        journal.append(Entry(role: .jarvis, text: reply))
        subtitle = reply
        state = .thinking
        speaker.enqueue(reply)
        Task {
            await speaker.waitUntilIdle()
            if state == .thinking || state == .speaking { state = .idle; level = 0; smile() }
        }
        return true
    }

    func toggleCloud() {
        guard CodexBridge.isAvailable || cloud else {
            subtitle = "Codex n'est pas installé : impossible de passer par ChatGPT."
            return
        }
        cloud.toggle()
        subtitle = cloud
            ? "Mode ChatGPT activé : tes questions partent chez OpenAI via ton abonnement."
            : "Retour en local : plus rien ne sort de ton Mac."
    }

    /// Source des réponses : modèle local en continu, ou ChatGPT d'un bloc.
    private func source(_ messages: [ChatMessage]) -> AsyncThrowingStream<String, Error> {
        guard cloud else { return JarvisAPI.streamChat(messages) }
        return AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    continuation.yield(try await CodexBridge.ask(messages))
                    continuation.finish()
                } catch { continuation.finish(throwing: error) }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    // MARK: - Humeur (pour le compagnon animé)

    /// Vrai pendant une recherche web (affiché par le compagnon).
    @Published var searching = false

    /// Vrai pendant un court instant après une réponse : le visage sourit.
    @Published var smiling = false

    private func smile() {
        smiling = true
        Task {
            try? await Task.sleep(nanoseconds: 1_800_000_000)
            smiling = false
        }
    }

    private func fail(_ error: Error) {
        level = 0
        if (error as? URLError)?.code == .cannotConnectToHost || (error as? URLError)?.code == .timedOut {
            state = .offline
            subtitle = "Je ne joins pas mon serveur local. Vérifiez que « jarvis serve » tourne sur le port 8765."
        } else {
            state = .error("api")
            subtitle = error.localizedDescription
        }
        Notifier.status("Jarvis", subtitle)
    }

    /// Fin de phrase prononçable : ponctuation suivie d'un espace, ou retour à la ligne.
    nonisolated static func sentenceEnd(in s: String, firstChunk: Bool = false) -> String.Index? {
        var i = s.startIndex
        var length = 0
        while i < s.endIndex {
            let c = s[i]
            let next = s.index(after: i)
            length += 1
            if c == "\n", length > 2 { return next }
            if ".!?…;:".contains(c), next < s.endIndex, s[next].isWhitespace, length >= 8 { return next }
            if c == ",", next < s.endIndex, s[next].isWhitespace, length >= (firstChunk ? 15 : 90) { return next }
            i = next
        }
        return nil
    }
}
