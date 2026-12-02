import AppKit
import EventKit

/// Une action demandée par le modèle (« appel d'outil »).
struct ToolCall {
    let name: String
    let arguments: [String: Any]

    init(name: String, arguments: [String: Any]) {
        self.name = name
        self.arguments = arguments
    }

    /// Même action, avec la valeur principale remplacée (« non, c'est Himra »).
    func correcting(with value: String) -> ToolCall {
        var args = arguments
        let main = ["artiste", "titre", "playlist", "album", "recherche", "nom", "projet", "cible", "texte"]
        if let k = main.first(where: { string($0) != nil }) { args[k] = value } else { args["recherche"] = value }
        if name == "raccourci", args["nom"] != nil, value.split(separator: " ").count <= 3 {
            // « Lance du Imra » pris pour un raccourci : la correction vise sûrement un artiste.
            return ToolCall(name: "musique", arguments: ["action": "jouer", "artiste": value])
        }
        return ToolCall(name: name, arguments: args)
    }

    init(name: String, json: String) {
        self.name = name
        let data = json.data(using: .utf8) ?? Data()
        arguments = (try? JSONSerialization.jsonObject(with: data) as? [String: Any]) ?? [:]
    }

    /// Le modèle nomme parfois les paramètres en anglais : on accepte les deux.
    private static let aliases = ["texte": "text", "quand": "when", "recherche": "query", "niveau": "level",
                                  "cible": "target", "projet": "project", "editeur": "editor", "nom": "name",
                                  "libelle": "label", "heure": "time", "jour": "day", "titre": "title"]

    func string(_ key: String) -> String? {
        guard let v = arguments[key] ?? Self.aliases[key].flatMap({ arguments[$0] }) else { return nil }
        let s = "\(v)".trimmingCharacters(in: .whitespacesAndNewlines)
        return s.isEmpty ? nil : s
    }

    func int(_ key: String) -> Int? {
        let raw = arguments[key] ?? Self.aliases[key].flatMap { arguments[$0] }
        if let i = raw as? Int { return i }
        if let d = raw as? Double { return Int(d) }
        return string(key).flatMap { Int($0.filter(\.isNumber)) }
    }
}

/// Résultat d'une action : la phrase à dire, ou une question de confirmation.
enum ActionResult {
    case done(String)
    /// Action difficile à annuler : Jarvis demande « Tu confirmes ? » et n'agit qu'après un oui.
    case confirm(question: String, perform: @MainActor () async -> String)
}

/// Ce que Jarvis sait faire sur le Mac. Liste fermée : le modèle choisit une action et ses
/// paramètres, mais n'exécute jamais de commande libre.
@MainActor
enum MacActions {
    /// Annonce à voix haute (fin d'un minuteur…), branchée par l'assistant.
    static var announce: (String) -> Void = { _ in }

    // MARK: - Catalogue donné au modèle

    static let tools: [[String: Any]] = [
        tool("musique", "Contrôle la musique dans l'app Musique. « Lance du X », « mets X », « joue X » où X est un chanteur ou un groupe = action jouer avec artiste X. « Relance ma musique » sans autre précision = action reprendre.",
             ["action": enumProp(["reprendre", "pause", "suivant", "precedent", "titre_en_cours", "jouer"],
                                 "reprendre = relancer la musique en cours ou la dernière écoutée ; jouer = jouer ce que l'utilisateur nomme"),
              "artiste": prop("string", "Chanteur ou groupe demandé, tel que dit (vide sinon)"),
              "titre": prop("string", "Titre du morceau demandé (vide sinon)"),
              "album": prop("string", "Album demandé (vide sinon)"),
              "playlist": prop("string", "Nom de la playlist demandée, sans le mot playlist (vide sinon)"),
              "derniere": prop("boolean", "true si l'utilisateur veut le morceau qu'il a écouté en dernier")], required: ["action"]),
        tool("volume", "Règle le volume du son du Mac.",
             ["action": enumProp(["regler", "monter", "baisser", "couper", "retablir", "lire"], nil),
              "niveau": prop("integer", "Volume voulu de 0 à 100 pour action=regler")], required: ["action"]),
        tool("luminosite", "Règle la luminosité de l'écran du Mac.",
             ["action": enumProp(["regler", "monter", "baisser"], nil),
              "niveau": prop("integer", "Luminosité de 0 à 100 pour action=regler")], required: ["action"]),
        tool("apparence", "Passe le Mac en mode sombre ou clair.",
             ["mode": enumProp(["sombre", "clair", "basculer"], nil)], required: ["mode"]),
        tool("ecran", "Verrouille l'écran ou fait une capture d'écran (enregistrée sur le Bureau).",
             ["action": enumProp(["verrouiller", "capture"], nil)], required: ["action"]),
        tool("alimentation", "Met le Mac en veille, le redémarre ou l'éteint.",
             ["action": enumProp(["veille", "redemarrer", "eteindre"], nil)], required: ["action"]),
        tool("batterie", "Donne le niveau de batterie et si le Mac est en charge.", [:], required: []),
        tool("ouvrir", "Ouvre un dossier (Bureau, Documents, Téléchargements, un dossier par son nom…), un site web, ou une application.",
             ["type": enumProp(["dossier", "site", "application"], nil),
              "cible": prop("string", "Nom du dossier, adresse ou nom du site, ou nom de l'application")], required: ["type", "cible"]),
        tool("ouvrir_projet", "Ouvre un projet de code (un dossier de projet) dans un éditeur de code : VS Code, WebStorm, IntelliJ, Xcode, Android Studio…",
             ["projet": prop("string", "Nom du projet"),
              "editeur": prop("string", "Éditeur demandé ; vide si l'utilisateur n'en précise pas")], required: ["projet"]),
        tool("minuteur", "Lance, annule ou consulte un minuteur, ou règle une alarme à une heure donnée.",
             ["action": enumProp(["lancer", "annuler", "restant"], nil),
              "minutes": prop("integer", "Durée en minutes"), "secondes": prop("integer", "Durée en secondes"),
              "heure": prop("string", "Pour une alarme : heure au format HH:MM"),
              "libelle": prop("string", "À quoi sert le minuteur (facultatif)")], required: ["action"]),
        tool("rappel", "Crée un rappel dans l'app Rappels, éventuellement à une date et une heure.",
             ["texte": prop("string", "Ce qu'il faut rappeler"),
              "quand": prop("string", "Date et heure au format AAAA-MM-JJTHH:MM, vide si aucune")], required: ["texte"]),
        tool("agenda", "Lit les événements du calendrier pour aujourd'hui ou demain.",
             ["jour": enumProp(["aujourd_hui", "demain"], nil)], required: ["jour"]),
        tool("note", "Crée une note dans l'app Notes.",
             ["texte": prop("string", "Contenu de la note"), "titre": prop("string", "Titre court (facultatif)")], required: ["texte"]),
        tool("raccourci", "Lance un des Raccourcis macOS de l'utilisateur par son nom. Seulement si l'utilisateur dit le mot « raccourci ».",
             ["nom": prop("string", "Nom du raccourci")], required: ["nom"]),
    ]

    /// Passe « aiguillage » : consigne courte et neutre, pour que le modèle appelle l'outil
    /// au lieu de jouer la conversation (avec la personnalité, il fait semblant d'agir).
    static func routerMessages(for text: String) -> [ChatMessage] {
        let f = DateFormatter()
        f.locale = Locale(identifier: "fr_FR")
        f.dateFormat = "EEEE d MMMM yyyy, HH:mm"
        let iso = DateFormatter()
        iso.dateFormat = "yyyy-MM-dd'T'HH:mm"
        let system = """
        Tu es le module d'actions de Jarvis, l'assistant vocal d'un Mac. \
        Nous sommes le \(f.string(from: Date())) (\(iso.string(from: Date()))). \
        Si l'utilisateur te demande clairement de faire une chose que permet un de tes outils, appelle cet outil \
        avec les bons paramètres, sans rien écrire. Si la phrase est une question générale, une remarque, \
        une plainte, un reproche ou n'est pas claire, réponds uniquement : NON. \
        Une question sur l'état du Mac (titre en cours, volume, batterie, agenda, minuteur) se traite avec l'outil.
        """
        return [ChatMessage(role: "system", content: system), ChatMessage(role: "user", content: text)]
    }

    // MARK: - Exécution

    static func run(_ call: ToolCall) async -> ActionResult {
        switch call.name {
        case "musique": return .done(await music(call))
        case "volume": return .done(await volume(call))
        case "luminosite": return .done(brightness(call))
        case "apparence": return .done(await appearance(call))
        case "ecran": return .done(await screen(call))
        case "alimentation": return power(call)
        case "batterie": return .done(await battery())
        case "ouvrir": return .done(await open(call))
        case "ouvrir_projet": return .done(openProject(call))
        case "minuteur": return .done(timer(call))
        case "rappel": return .done(await reminder(call))
        case "agenda": return .done(await agenda(call))
        case "note": return .done(await note(call))
        case "raccourci": return .done(await shortcut(call))
        default: return .done("Je ne sais pas encore faire ça.")
        }
    }

    // MARK: Musique

    private static func music(_ call: ToolCall) async -> String {
        switch call.string("action") ?? "reprendre" {
        case "pause":
            _ = await osa(#"tell application "Music" to pause"#)
            return "Je mets la musique en pause."
        case "suivant":
            _ = await osa(#"tell application "Music" to next track"#)
            return await nowPlaying(prefix: "Titre suivant")
        case "precedent":
            _ = await osa(#"tell application "Music" to previous track"#)
            return await nowPlaying(prefix: "Titre précédent")
        case "titre_en_cours":
            let r = await osa(#"tell application "Music" to if player state is playing then return (name of current track) & "|" & (artist of current track)"#)
            guard let r, r.contains("|") else { return "Rien ne joue en ce moment." }
            let p = r.components(separatedBy: "|")
            return "C'est \(p[0]), de \(p[1])."
        case "jouer":
            return await play(call)
        default:
            // « Relance la dernière de Døpelym » : reprendre, mais pour un artiste ou une playlist précis.
            if ["artiste", "titre", "album", "playlist", "recherche"].contains(where: { call.string($0) != nil }) {
                return await play(call, latest: true)
            }
            return await resume()
        }
    }

    /// Joue ce que l'utilisateur nomme, retrouvé dans la bibliothèque (noms approximatifs acceptés).
    private static func play(_ call: ToolCall, latest: Bool = false) async -> String {
        guard let lib = await MusicLibrary.load() else {
            return "Je n'arrive pas à lire ta bibliothèque Musique. Autorise Jarvis dans Réglages Système, Confidentialité, Automatisation."
        }
        let wantsLatest = latest || ["true", "1", "oui"].contains(call.string("derniere")?.lowercased() ?? "")
        let choice = MusicPicker.choose(title: call.string("titre"), artist: call.string("artiste"), album: call.string("album"),
                                        playlist: call.string("playlist"), query: call.string("recherche"),
                                        latest: wantsLatest, in: lib)
        switch choice {
        case .none(let why):
            return why
        case .playlist(let name):
            let shown = name.trimmingCharacters(in: .whitespaces)
            guard await MusicLibrary.play(playlist: name) else { return "Musique n'a pas réussi à lancer ta playlist \(shown)." }
            return await nowPlaying(prefix: "C'est parti pour ta playlist \(shown)")
        case .track(let track, let reason):
            guard await MusicLibrary.play(track) else {
                return "Musique n'a pas réussi à lancer \(track.name). Le morceau est peut-être indisponible."
            }
            let who = track.artist.isEmpty ? "" : ", de \(track.artist)"
            switch reason {
            case "ta dernière écoute": return "Je relance ta dernière écoute : \(track.name)\(who)."
            case "pas d'écoute notée": return "Je n'ai pas noté ta dernière écoute, alors je te mets \(track.name)\(who)."
            default: return "C'est parti : \(track.name)\(who)."
            }
        }
    }

    /// Relance la dernière musique écoutée, en trois essais :
    /// 1. reprendre ce que Musique a en cours (ou en pause) ;
    /// 2. le dernier morceau noté par le carnet d'écoute de Jarvis, dans sa playlist ;
    /// 3. le morceau de la bibliothèque joué le plus récemment.
    private static func resume() async -> String {
        let first = await osa("""
        tell application "Music"
            if player state is not playing then
                try
                    play
                end try
                delay 0.8
            end if
            if player state is playing then return "ok"
            return "arret"
        end tell
        """)
        guard let first else {
            return "Je n'arrive pas à piloter l'app Musique. Autorise Jarvis dans Réglages Système, Confidentialité, Automatisation."
        }
        if first == "ok" { return await nowPlaying(prefix: "Je relance ta musique") }

        // Le dernier morceau noté par Jarvis : rejoué dans sa playlist si possible.
        if let entry = MusicHistory.last {
            func esc(_ x: String) -> String { x.replacingOccurrences(of: "\\", with: "").replacingOccurrences(of: "\"", with: "\\\"") }
            let r = await osa("""
            tell application "Music"
                set n to "\(esc(entry.title))"
                try
                    set p to playlist "\(esc(entry.playlist ?? ""))"
                    set found to (tracks of p whose name is n)
                    if found is not {} then
                        play item 1 of found
                    else
                        play p
                    end if
                on error
                    set found to (search library playlist 1 for n only songs)
                    if found is {} then return "rien"
                    play item 1 of found
                end try
                delay 0.6
                if player state is playing then return "ok"
                return "arret"
            end tell
            """)
            if r == "ok" { return await nowPlaying(prefix: "Je relance ta dernière écoute") }
            print("[\(Date())] Carnet d'écoute : impossible de rejouer « \(entry.title) » (\(r ?? "erreur"))")
        }

        let last = await osa("""
        tell application "Music"
            set dates to played date of every track of library playlist 1
            set best to 0
            set bestDate to missing value
            repeat with i from 1 to count of dates
                set d to item i of dates
                if d is not missing value then
                    if bestDate is missing value or d > bestDate then
                        set bestDate to d
                        set best to i
                    end if
                end if
            end repeat
            if best is 0 then return "vide"
            play track best of library playlist 1
            delay 0.5
            if player state is playing then return "ok"
            return "arret"
        end tell
        """)
        if last == "ok" { return await nowPlaying(prefix: "Je relance ta musique") }
        return "Je ne trouve pas ta dernière écoute dans Musique. Dis-moi un titre, un artiste ou une playlist à jouer."
    }

    private static func isPlaying() async -> Bool {
        await osa(#"tell application "Music" to return player state is playing"#) == "true"
    }

    private static func nowPlaying(prefix: String) async -> String {
        try? await Task.sleep(nanoseconds: 400_000_000)
        let r = await osa(#"tell application "Music" to if player state is playing then return (name of current track) & "|" & (artist of current track)"#)
        guard let r, r.contains("|") else { return prefix + "." }
        let p = r.components(separatedBy: "|")
        return p[1].isEmpty ? "\(prefix) : \(p[0])." : "\(prefix) : \(p[0]), de \(p[1])."
    }

    // MARK: Son et écran

    private static func volume(_ call: ToolCall) async -> String {
        let current = Int(await osa("output volume of (get volume settings)") ?? "") ?? 50
        switch call.string("action") ?? "regler" {
        case "lire": return "Le volume est à \(current) pour cent."
        case "couper":
            _ = await osa("set volume with output muted")
            return "Je coupe le son."
        case "retablir":
            _ = await osa("set volume without output muted")
            return "Le son est revenu."
        case "monter", "baisser":
            let step = call.int("niveau").map { min(100, max(5, $0)) } ?? 15
            let v = min(100, max(0, current + (call.string("action") == "monter" ? step : -step)))
            _ = await osa("set volume output volume \(v) without output muted")
            return "Volume à \(v) pour cent."
        default:
            let v = min(100, max(0, call.int("niveau") ?? current))
            _ = await osa("set volume output volume \(v) without output muted")
            return "Volume à \(v) pour cent."
        }
    }

    private static func brightness(_ call: ToolCall) -> String {
        guard let current = Display.brightness else {
            return "Je ne peux pas régler la luminosité de cet écran."
        }
        let now = Int((current * 100).rounded())
        let target: Int
        switch call.string("action") ?? "regler" {
        case "monter": target = now + (call.int("niveau") ?? 15)
        case "baisser": target = now - (call.int("niveau") ?? 15)
        default: target = call.int("niveau") ?? now
        }
        let v = min(100, max(3, target))
        Display.brightness = Float(v) / 100
        return "Luminosité à \(v) pour cent."
    }

    private static func appearance(_ call: ToolCall) async -> String {
        let value: String
        switch call.string("mode") ?? "basculer" {
        case "sombre": value = "true"
        case "clair": value = "false"
        default: value = "not dark mode"
        }
        let r = await osa("tell application \"System Events\" to tell appearance preferences\nset dark mode to \(value)\nreturn dark mode\nend tell")
        guard let r else { return "Je n'ai pas pu changer l'apparence. Autorise Jarvis à piloter « Événements système » dans Réglages Système, Automatisation." }
        return r == "true" ? "Mode sombre activé." : "Mode clair activé."
    }

    private static func screen(_ call: ToolCall) async -> String {
        if call.string("action") == "capture" {
            let f = DateFormatter()
            f.dateFormat = "yyyy-MM-dd 'à' HH.mm.ss"
            let url = FileManager.default.homeDirectoryForCurrentUser
                .appendingPathComponent("Desktop/Capture Jarvis \(f.string(from: Date())).png")
            let ok = await run("/usr/sbin/screencapture", ["-x", url.path]) != nil
                && FileManager.default.fileExists(atPath: url.path)
            return ok ? "C'est fait, la capture est sur ton Bureau."
                      : "La capture a échoué. Autorise Jarvis dans Réglages Système, Confidentialité, Enregistrement de l'écran."
        }
        Display.lock()
        return "Écran verrouillé."
    }

    private static func power(_ call: ToolCall) -> ActionResult {
        switch call.string("action") ?? "veille" {
        case "redemarrer":
            return .confirm(question: "Tu confirmes que je redémarre le Mac ? Les apps ouvertes vont se fermer.") {
                _ = await osa(#"tell application "System Events" to restart"#)
                return "Je redémarre le Mac. À tout de suite."
            }
        case "eteindre":
            return .confirm(question: "Tu confirmes que j'éteins le Mac ?") {
                _ = await osa(#"tell application "System Events" to shut down"#)
                return "J'éteins le Mac. Bonne journée."
            }
        default:
            Task {
                try? await Task.sleep(nanoseconds: 2_500_000_000)   // le temps de dire la phrase
                _ = await run("/usr/bin/pmset", ["sleepnow"])
            }
            return .done("Je mets le Mac en veille.")
        }
    }

    private static func battery() async -> String {
        guard let out = await run("/usr/bin/pmset", ["-g", "batt"]),
              let pct = out.range(of: #"\d+%"#, options: .regularExpression) else {
            return "Je ne trouve pas d'information de batterie sur ce Mac."
        }
        let level = out[pct].dropLast()
        if out.contains("charged") || out.contains("finishing charge") { return "La batterie est à \(level) pour cent, et elle est chargée." }
        if out.contains("; charging") { return "La batterie est à \(level) pour cent, en charge." }
        return "La batterie est à \(level) pour cent."
    }

    // MARK: Ouvrir

    private static let home = FileManager.default.homeDirectoryForCurrentUser
    private static let knownFolders: [String: String] = [
        "bureau": "Desktop", "desktop": "Desktop", "documents": "Documents", "document": "Documents",
        "telechargements": "Downloads", "telechargement": "Downloads", "downloads": "Downloads",
        "images": "Pictures", "photos": "Pictures", "musique": "Music", "videos": "Movies", "films": "Movies",
        "projets": "Projects", "projects": "Projects", "maison": "", "dossierpersonnel": "", "accueil": "",
    ]
    private static let knownSites: [String: String] = [
        "youtube": "https://www.youtube.com", "gmail": "https://mail.google.com", "github": "https://github.com",
        "netflix": "https://www.netflix.com", "google": "https://www.google.com", "chatgpt": "https://chatgpt.com",
        "maps": "https://maps.google.com", "googlemaps": "https://maps.google.com", "deepl": "https://www.deepl.com/translator",
        "wikipedia": "https://fr.wikipedia.org", "linkedin": "https://www.linkedin.com", "instagram": "https://www.instagram.com",
        "twitter": "https://x.com", "x": "https://x.com", "amazon": "https://www.amazon.fr", "leboncoin": "https://www.leboncoin.fr",
    ]

    private static func open(_ call: ToolCall) async -> String {
        let target = call.string("cible") ?? ""
        let key = AppLauncher.normalize(target.replacingOccurrences(of: "dossier", with: ""))
        switch call.string("type") ?? "dossier" {
        case "site":
            let url: URL?
            if let known = knownSites[key] { url = URL(string: known) }
            else if target.contains("."), !target.contains(" ") {
                url = URL(string: target.hasPrefix("http") ? target : "https://" + target)
            } else {
                var c = URLComponents(string: "https://www.google.com/search")!
                c.queryItems = [URLQueryItem(name: "q", value: target)]
                url = c.url
            }
            guard let url else { return "Je ne comprends pas l'adresse \(target)." }
            NSWorkspace.shared.open(url)
            return "J'ouvre \(target)."
        case "application":
            guard let app = AppLauncher.find(target) else { return "Je ne trouve pas d'application qui s'appelle \(target)." }
            AppLauncher.open(app)
            return "J'ouvre \(app.name)."
        default:
            let url: URL?
            if let sub = knownFolders[key] { url = sub.isEmpty ? home : home.appendingPathComponent(sub) }
            else { url = Projects.find(target, foldersOnly: true) }
            guard let url else { return "Je ne trouve pas de dossier qui s'appelle \(target)." }
            NSWorkspace.shared.open(url)
            return "J'ouvre le dossier \(url.lastPathComponent)."
        }
    }

    private static func openProject(_ call: ToolCall) -> String {
        guard let name = call.string("projet") else { return "Quel projet veux-tu ouvrir ?" }
        guard let folder = Projects.find(name) else { return "Je ne trouve pas de projet qui s'appelle \(name)." }
        let asked = call.string("editeur")
        guard let editor = Projects.editor(named: asked) else {
            return asked.map { "Je ne trouve pas l'éditeur \($0) sur ton Mac." } ?? "Je ne trouve aucun éditeur de code sur ton Mac."
        }
        UserDefaults.standard.set(editor.name, forKey: "lastEditor")
        NSWorkspace.shared.open([folder], withApplicationAt: editor.url, configuration: NSWorkspace.OpenConfiguration())
        return "J'ouvre \(folder.lastPathComponent) dans \(editor.name)."
    }

    // MARK: Minuteurs

    private struct RunningTimer { let end: Date; let label: String; let task: Task<Void, Never> }
    private static var timers: [RunningTimer] = []

    private static func timer(_ call: ToolCall) -> String {
        switch call.string("action") ?? "lancer" {
        case "annuler":
            guard !timers.isEmpty else { return "Il n'y a aucun minuteur en cours." }
            timers.forEach { $0.task.cancel() }
            let n = timers.count
            timers.removeAll()
            return n == 1 ? "Minuteur annulé." : "J'ai annulé les \(n) minuteurs."
        case "restant":
            guard let next = timers.min(by: { $0.end < $1.end }) else { return "Il n'y a aucun minuteur en cours." }
            return "Il reste \(duration(next.end.timeIntervalSinceNow))."
        default:
            let label = call.string("libelle")
            var end: Date?
            if let h = call.string("heure"), let at = time(h) { end = at }
            let seconds = (call.int("minutes") ?? 0) * 60 + (call.int("secondes") ?? 0)
            if end == nil, seconds > 0 { end = Date().addingTimeInterval(TimeInterval(seconds)) }
            guard let end else { return "Pour combien de temps ?" }
            let isAlarm = call.string("heure") != nil
            let message = isAlarm ? "Il est \(clock(end)), c'est l'heure\(label.map { " : \($0)" } ?? "")."
                                  : "Ton minuteur\(label.map { " pour \($0)" } ?? "") est terminé."
            let task = Task { @MainActor in
                try? await Task.sleep(nanoseconds: UInt64(max(0, end.timeIntervalSinceNow) * 1_000_000_000))
                guard !Task.isCancelled else { return }
                timers.removeAll { $0.end == end }
                NSSound(named: "Glass")?.play()
                Notifier.status("Jarvis", message)
                announce(message)
            }
            timers.append(RunningTimer(end: end, label: label ?? "", task: task))
            return isAlarm ? "Alarme réglée pour \(clock(end))." : "C'est parti pour \(duration(end.timeIntervalSinceNow + 0.5))."
        }
    }

    /// « 7:30 » → prochaine occurrence de 7 h 30.
    private static func time(_ s: String) -> Date? {
        let parts = s.split(whereSeparator: { !$0.isNumber }).compactMap { Int($0) }
        guard let h = parts.first, h < 24 else { return nil }
        var c = Calendar.current.dateComponents([.year, .month, .day], from: Date())
        c.hour = h; c.minute = parts.count > 1 ? parts[1] : 0
        guard var d = Calendar.current.date(from: c) else { return nil }
        if d < Date() { d = d.addingTimeInterval(86_400) }
        return d
    }

    private static func clock(_ d: Date) -> String {
        let c = Calendar.current.dateComponents([.hour, .minute], from: d)
        return c.minute == 0 ? "\(c.hour!) heures" : "\(c.hour!) heures \(c.minute!)"
    }

    private static func duration(_ t: TimeInterval) -> String {
        let s = max(0, Int(t))
        let h = s / 3600, m = (s % 3600) / 60, sec = s % 60
        var parts: [String] = []
        if h > 0 { parts.append("\(h) heure\(h > 1 ? "s" : "")") }
        if m > 0 { parts.append("\(m) minute\(m > 1 ? "s" : "")") }
        if sec > 0 && h == 0 { parts.append("\(sec) seconde\(sec > 1 ? "s" : "")") }
        return parts.isEmpty ? "moins d'une seconde" : parts.joined(separator: " et ")
    }

    // MARK: Rappels, agenda, notes

    private static let store = EKEventStore()

    private static func reminder(_ call: ToolCall) async -> String {
        guard let text = call.string("texte") else { return "Qu'est-ce que je dois te rappeler ?" }
        guard (try? await store.requestFullAccessToReminders()) == true else {
            return "Je n'ai pas accès à tes rappels. Autorise Jarvis dans Réglages Système, Confidentialité, Rappels."
        }
        let r = EKReminder(eventStore: store)
        r.title = text
        r.calendar = store.defaultCalendarForNewReminders()
        var when: Date?
        if let q = call.string("quand") {
            let f = DateFormatter()
            f.locale = Locale(identifier: "en_US_POSIX")
            for format in ["yyyy-MM-dd'T'HH:mm", "yyyy-MM-dd'T'HH:mm:ss", "yyyy-MM-dd HH:mm", "yyyy-MM-dd"] {
                f.dateFormat = format
                if let d = f.date(from: q) { when = d; break }
            }
        }
        if let when {
            r.dueDateComponents = Calendar.current.dateComponents([.year, .month, .day, .hour, .minute], from: when)
            r.addAlarm(EKAlarm(absoluteDate: when))
        }
        do { try store.save(r, commit: true) } catch { return "Je n'ai pas pu créer le rappel." }
        guard let when else { return "C'est noté dans tes rappels : \(text)." }
        let f = DateFormatter()
        f.locale = Locale(identifier: "fr_FR")
        f.dateFormat = Calendar.current.isDateInToday(when) ? "'aujourd’hui à' H'h'mm"
            : Calendar.current.isDateInTomorrow(when) ? "'demain à' H'h'mm" : "EEEE d MMMM 'à' H'h'mm"
        return "Je te le rappellerai \(f.string(from: when).replacingOccurrences(of: "h00", with: " heures")) : \(text)."
    }

    private static func agenda(_ call: ToolCall) async -> String {
        guard (try? await store.requestFullAccessToEvents()) == true else {
            return "Je n'ai pas accès à ton calendrier. Autorise Jarvis dans Réglages Système, Confidentialité, Calendriers."
        }
        let tomorrow = call.string("jour") == "demain"
        let start = Calendar.current.startOfDay(for: Date().addingTimeInterval(tomorrow ? 86_400 : 0))
        let end = start.addingTimeInterval(86_400)
        let events = store.events(matching: store.predicateForEvents(withStart: start, end: end, calendars: nil))
            .filter { !tomorrow ? $0.endDate > Date() || $0.isAllDay : true }
            .sorted { $0.startDate < $1.startDate }
        let day = tomorrow ? "Demain" : "Aujourd'hui"
        guard !events.isEmpty else { return "\(day), tu n'as rien de prévu\(tomorrow ? "" : " d'ici la fin de la journée")." }
        let items = events.prefix(6).map { e -> String in
            if e.isAllDay { return "toute la journée, \(e.title ?? "un événement")" }
            return "à \(clock(e.startDate)), \(e.title ?? "un événement")"
        }
        let count = events.count == 1 ? "un événement" : "\(events.count) événements"
        return "\(day), tu as \(count) : " + items.joined(separator: " ; ") + "."
    }

    private static func note(_ call: ToolCall) async -> String {
        guard let text = call.string("texte") else { return "Qu'est-ce que je dois noter ?" }
        let title = call.string("titre") ?? String(text.prefix(40))
        func esc(_ s: String) -> String {
            s.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"")
                .replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;")
        }
        let r = await osa(#"tell application "Notes" to make new note with properties {name:"\#(esc(title))", body:"<h1>\#(esc(title))</h1><p>\#(esc(text))</p>"}"#)
        return r == nil ? "Je n'ai pas pu créer la note. Autorise Jarvis à piloter Notes dans Réglages Système, Automatisation."
                        : "C'est noté dans Notes."
    }

    // MARK: Raccourcis

    private static func shortcut(_ call: ToolCall) async -> String {
        guard let asked = call.string("nom") else { return "Quel raccourci veux-tu lancer ?" }
        let names = (await run("/usr/bin/shortcuts", ["list"]) ?? "")
            .split(separator: "\n").map(String.init).filter { !$0.isEmpty }
        let q = AppLauncher.normalize(asked)
        let match = names.first { AppLauncher.normalize($0) == q }
            ?? names.filter { AppLauncher.normalize($0).contains(q) || q.contains(AppLauncher.normalize($0)) }
                .min { $0.count < $1.count }
        guard let name = match else { return "Je ne trouve pas de raccourci qui s'appelle \(asked)." }
        Task.detached { _ = await run("/usr/bin/shortcuts", ["run", name]) }
        return "Je lance ton raccourci \(name)."
    }

    // MARK: - Outils internes

    /// AppleScript via osascript, hors du fil principal. nil en cas d'échec (refus d'autorisation…).
    @discardableResult
    nonisolated static func osa(_ script: String) async -> String? {
        await run("/usr/bin/osascript", ["-e", script])
    }

    /// Lance un programme système et renvoie sa sortie (nil s'il échoue).
    nonisolated static func run(_ path: String, _ args: [String]) async -> String? {
        await withCheckedContinuation { c in
            // La sortie est lue pendant que le programme tourne : au-delà de 64 Ko (toute la
            // bibliothèque Musique, par exemple), attendre la fin avant de lire bloquerait les deux.
            DispatchQueue.global(qos: .userInitiated).async {
                let p = Process()
                p.executableURL = URL(fileURLWithPath: path)
                p.arguments = args
                let out = Pipe()
                p.standardOutput = out
                p.standardError = FileHandle.nullDevice
                do { try p.run() } catch { c.resume(returning: nil); return }
                let data = out.fileHandleForReading.readDataToEndOfFile()
                p.waitUntilExit()
                let s = String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
                c.resume(returning: p.terminationStatus == 0 ? s : nil)
            }
        }
    }

    private static func tool(_ name: String, _ description: String, _ props: [String: Any], required: [String]) -> [String: Any] {
        ["type": "function", "function": ["name": name, "description": description,
                                          "parameters": ["type": "object", "properties": props, "required": required]]]
    }
    private static func prop(_ type: String, _ description: String) -> [String: Any] { ["type": type, "description": description] }
    private static func enumProp(_ values: [String], _ description: String?) -> [String: Any] {
        var p: [String: Any] = ["type": "string", "enum": values]
        if let description { p["description"] = description }
        return p
    }
}

// MARK: - Projets de code

enum Projects {
    /// Dossiers où l'on range habituellement ses projets.
    private static let roots = ["Projects", "Developer", "code", "dev", "WebstormProjects", "IdeaProjects",
                                "PycharmProjects", "AndroidStudioProjects", "Projects/WebstormProjects", "Desktop", "Documents", ""]
    private static let skip: Set<String> = ["Library", "Applications", "Movies", "Music", "Pictures", "Public", "node_modules", "build", "dist"]

    /// Tous les dossiers candidats (un niveau sous chaque racine).
    static func folders() -> [URL] {
        let home = FileManager.default.homeDirectoryForCurrentUser
        var seen = Set<String>(), result: [URL] = []
        for root in roots {
            let dir = root.isEmpty ? home : home.appendingPathComponent(root)
            guard let items = try? FileManager.default.contentsOfDirectory(
                at: dir, includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsHiddenFiles]) else { continue }
            for url in items where !skip.contains(url.lastPathComponent) && !url.pathExtension.hasSuffix("app") {
                guard (try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true,
                      seen.insert(url.standardizedFileURL.path).inserted else { continue }
                result.append(url)
            }
        }
        return result
    }

    /// Le dossier dont le nom ressemble le plus à `name` (tolère les fautes de transcription).
    static func find(_ name: String, foldersOnly: Bool = false) -> URL? {
        let q = AppLauncher.normalize(name.replacingOccurrences(of: "projet", with: "", options: .caseInsensitive))
        guard q.count >= 2 else { return nil }
        let all = folders().map { ($0, AppLauncher.normalize($0.lastPathComponent)) }
        if let exact = all.first(where: { $0.1 == q }) { return exact.0 }
        if let prefix = all.filter({ $0.1.hasPrefix(q) || (q.hasPrefix($0.1) && $0.1.count >= 4) })
            .min(by: { $0.1.count < $1.1.count }) { return prefix.0 }
        if let contains = all.filter({ $0.1.contains(q) && q.count >= 4 }).min(by: { $0.1.count < $1.1.count }) { return contains.0 }
        // Fautes de transcription (« sigia » pour « sicgia-app ») : on compare aussi au début du nom.
        guard q.count >= 5 else { return nil }   // trop court : une faute changerait tout le mot
        let tolerance = max(1, q.count / 4)
        let close = all.map { folder -> (url: URL, score: Int, length: Int) in
            let starts = (max(1, q.count - 1)...(q.count + 1)).map { distance(String(folder.1.prefix($0)), q) }
            return (folder.0, min(distance(folder.1, q), starts.min() ?? 99), folder.1.count)
        }
        .filter { $0.score <= tolerance }
        .min { ($0.score, $0.length) < ($1.score, $1.length) }
        return close?.url
    }

    /// Éditeurs reconnus à l'oral → nom de l'application.
    private static let editors: [(spoken: [String], app: String)] = [
        (["vscode", "visualstudiocode", "visualcode", "code", "vs"], "Visual Studio Code"),
        (["webstorm", "webstore"], "WebStorm"), (["intellij", "intellijidea", "idea"], "IntelliJ IDEA"),
        (["xcode"], "Xcode"), (["androidstudio", "android"], "Android Studio"), (["cursor"], "Cursor"),
        (["zed"], "Zed"), (["sublime", "sublimetext"], "Sublime Text"), (["pycharm"], "PyCharm"),
        (["windsurf"], "Windsurf"), (["fleet"], "Fleet"), (["nova"], "Nova"),
    ]

    /// L'éditeur demandé ; sans précision, le dernier utilisé, sinon le premier installé.
    static func editor(named spoken: String?) -> AppLauncher.App? {
        let apps = AppLauncher.installedApps()
        if let spoken {
            let q = AppLauncher.normalize(spoken)
            if let e = editors.first(where: { $0.spoken.contains(q) }), let app = AppLauncher.find(e.app, in: apps) { return app }
            return AppLauncher.find(spoken, in: apps)
        }
        if let last = UserDefaults.standard.string(forKey: "lastEditor"), let app = AppLauncher.find(last, in: apps) { return app }
        return editors.lazy.compactMap { AppLauncher.find($0.app, in: apps) }.first
    }

    private static func distance(_ a: String, _ b: String) -> Int {
        let a = Array(a), b = Array(b)
        guard !a.isEmpty, !b.isEmpty else { return max(a.count, b.count) }
        var row = Array(0...b.count)
        for i in 1...a.count {
            var prev = row[0]; row[0] = i
            for j in 1...b.count {
                let cur = row[j]
                row[j] = min(row[j] + 1, row[j - 1] + 1, prev + (a[i - 1] == b[j - 1] ? 0 : 1))
                prev = cur
            }
        }
        return row[b.count]
    }
}

// MARK: - Écran (luminosité, verrouillage) via les frameworks système

enum Display {
    private typealias GetFn = @convention(c) (UInt32, UnsafeMutablePointer<Float>) -> Int32
    private typealias SetFn = @convention(c) (UInt32, Float) -> Int32
    private static let services = dlopen("/System/Library/PrivateFrameworks/DisplayServices.framework/DisplayServices", RTLD_LAZY)

    /// Luminosité de l'écran intégré (0…1), nil si l'écran ne la gère pas.
    static var brightness: Float? {
        get {
            guard let sym = dlsym(services, "DisplayServicesGetBrightness") else { return nil }
            var v: Float = 0
            return unsafeBitCast(sym, to: GetFn.self)(CGMainDisplayID(), &v) == 0 ? v : nil
        }
        set {
            guard let newValue, let sym = dlsym(services, "DisplayServicesSetBrightness") else { return }
            _ = unsafeBitCast(sym, to: SetFn.self)(CGMainDisplayID(), newValue)
        }
    }

    /// Verrouille la session (comme ⌃⌘Q).
    static func lock() {
        let login = dlopen("/System/Library/PrivateFrameworks/login.framework/Versions/Current/login", RTLD_LAZY)
        if let sym = dlsym(login, "SACLockScreenImmediate") {
            typealias LockFn = @convention(c) () -> Int32
            _ = unsafeBitCast(sym, to: LockFn.self)()
        } else {
            Task { _ = await MacActions.run("/usr/bin/pmset", ["displaysleepnow"]) }
        }
    }
}

// MARK: - Repérage rapide des demandes d'action (sans modèle)

extension MacActions {
    private static let actionWords = try! NSRegularExpression(pattern:
        #"\b(lance|lancer|mets|met|joue|jouer|reprends|relance|pause|suivant|suivante|précédent|precedent|musique|chanson|morceau|titre|playlist|volume|son|monte|baisse|coupe|luminosit|sombre|clair|verrouille|capture|veille|redémarre|redemarre|éteins|eteins|batterie|ouvre|ouvrir|dossier|site|projet|minuteur|chrono|alarme|réveille|reveille|rappel|rappelle|agenda|calendrier|rendez-vous|note|raccourci)"#,
        options: [.caseInsensitive])

    /// Vrai si la phrase ressemble à une demande d'action (sert en mode ChatGPT).
    nonisolated static func mayBeAction(_ text: String) -> Bool {
        actionWords.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)) != nil
    }

    /// Questions évidentes traitées sans modèle : « c'est quoi ce titre ? », « qu'est-ce qui joue ? »…
    nonisolated static func quickAction(_ text: String) -> ToolCall? {
        let t = text.lowercased()
        if t.count < 70, t.range(of: #"(c'est quoi|quel est|qu'est-ce que c'est|c'est qui).{0,12}(ce|cette|le|la) (titre|son|musique|chanson|morceau)|qu'est-ce qui (joue|passe)|qui chante"#,
                                 options: .regularExpression) != nil {
            return ToolCall(name: "musique", json: #"{"action":"titre_en_cours"}"#)
        }
        return nil
    }

    /// « Non, c'est Himra », « je voulais dire Gospel » → la valeur corrigée.
    nonisolated static func correction(_ text: String) -> String? {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard t.count < 60,
              let r = t.range(of: #"^(?:non|nan|pas ça|non non)?[ ,.!]*(?:c'est|plutôt|je voulais dire|j'ai dit|je parlais de)\s+(.+?)[ .!?]*$"#,
                              options: [.regularExpression, .caseInsensitive]),
              t.lowercased().hasPrefix("non") || t.lowercased().hasPrefix("nan") || t.lowercased().hasPrefix("je voulais")
                || t.lowercased().hasPrefix("plutôt") || t.lowercased().hasPrefix("j'ai dit") else { return nil }
        let whole = String(t[r])
        guard let m = whole.range(of: #"(?:c'est|plutôt|je voulais dire|j'ai dit|je parlais de)\s+(.+?)[ .!?]*$"#,
                                  options: [.regularExpression, .caseInsensitive]) else { return nil }
        let tail = String(whole[m]).replacingOccurrences(of: #"^(?:c'est|plutôt|je voulais dire|j'ai dit|je parlais de)\s+"#,
                                                          with: "", options: [.regularExpression, .caseInsensitive])
        let value = tail.trimmingCharacters(in: CharacterSet(charactersIn: " .!?"))
        return value.isEmpty ? nil : value
    }

    /// « Réessaie », « recommence », « ça n'a pas marché », « tu ne l'as pas lancé »… : refaire la dernière action.
    nonisolated static func isRetry(_ text: String) -> Bool {
        let t = text.lowercased()
        return t.count < 90 && t.range(of: #"(r[ée]?essa[iy]|recommence|refais|encore une fois|une autre fois|(ça|ca|cela) (n'a pas|a pas|ne) march|(ça|ca) marche pas|tu (ne l'as|l'as|n'as|as) pas\b|rien ne (se passe|joue|marche)|il ne se passe rien)"#,
                                options: .regularExpression) != nil
    }

    /// Vrai si « ouvre … » vise plus qu'une application (musique, projet, dossier, site…).
    nonisolated static func isRicherRequest(_ name: String) -> Bool {
        name.range(of: #"(musique|chanson|morceau|titre|playlist|album|projet|dossier|site|raccourci|minuteur|alarme|rappel|note|capture|\bdans\b|\bsur\b|\bavec\b)"#,
                   options: [.regularExpression, .caseInsensitive]) != nil
    }
}
