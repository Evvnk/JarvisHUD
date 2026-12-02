import AppKit

/// Index de la bibliothèque Musique, lu en une fois par AppleScript, pour retrouver un artiste,
/// un titre, un album ou une playlist même mal prononcé ou mal transcrit
/// (« dopelym » → « døpelym », « acoustique » → « Acoustique␣ »).
@MainActor
enum MusicLibrary {
    struct Track { let id: String; let name: String; let artist: String; let album: String; let plays: Int }

    private static var cache: (tracks: [Track], playlists: [String], at: Date)?

    /// Morceaux et playlists de la bibliothèque (gardés 10 minutes en mémoire).
    static func load() async -> (tracks: [Track], playlists: [String])? {
        if let c = cache, Date().timeIntervalSince(c.at) < 600 { return (c.tracks, c.playlists) }
        let r = await MacActions.osa("""
        set us to character id 31
        set rs to character id 30
        tell application "Music"
            set ns to name of every track of library playlist 1
            set ars to artist of every track of library playlist 1
            set als to album of every track of library playlist 1
            set pcs to played count of every track of library playlist 1
            set ids to persistent ID of every track of library playlist 1
            set pls to name of every playlist
        end tell
        set AppleScript's text item delimiters to us
        return (ns as text) & rs & (ars as text) & rs & (als as text) & rs & (pcs as text) & rs & (ids as text) & rs & (pls as text)
        """)
        guard let r else { return nil }
        let cols = r.components(separatedBy: "\u{1E}").map { $0.components(separatedBy: "\u{1F}") }
        guard cols.count == 6 else { return nil }
        let n = cols[0].count
        guard cols[1].count == n, cols[2].count == n, cols[3].count == n, cols[4].count == n else { return nil }
        let tracks = (0..<n).map { Track(id: cols[4][$0], name: cols[0][$0], artist: cols[1][$0], album: cols[2][$0],
                                         plays: Int(cols[3][$0]) ?? 0) }
        let playlists = cols[5].filter { !$0.isEmpty && $0 != "Bibliothèque" && $0 != "Library" }
        cache = (tracks, playlists, Date())
        return (tracks, playlists)
    }

    static func forget() { cache = nil }

    /// Joue un morceau par son identifiant ; vrai si la lecture a démarré.
    static func play(_ track: Track) async -> Bool {
        let r = await MacActions.osa("""
        tell application "Music"
            play (some track of library playlist 1 whose persistent ID is "\(track.id)")
            delay 0.6
            return player state is playing
        end tell
        """)
        return r == "true"
    }

    /// Joue une playlist par son nom exact (espaces compris) ; vrai si la lecture a démarré.
    static func play(playlist name: String, shuffle: Bool = false) async -> Bool {
        let safe = name.replacingOccurrences(of: "\\", with: "").replacingOccurrences(of: "\"", with: "\\\"")
        let r = await MacActions.osa("""
        tell application "Music"
            set p to playlist "\(safe)"
            set n to count of tracks of p
            if n = 0 then return false
            if \(shuffle) then
                play track (random number from 1 to n) of p
            else
                play p
            end if
            delay 0.6
            return player state is playing
        end tell
        """)
        return r == "true"
    }
}

// MARK: - Rapprochement tolérant des noms

enum MusicMatch {
    /// « Døpelym & Sidiki » → « dopelym sidiki » ; « Lamoula$ » → « lamoulas ».
    static func normalize(_ s: String) -> String {
        var t = s.lowercased()
        for (a, b) in [("ø", "o"), ("æ", "ae"), ("œ", "oe"), ("ß", "ss"), ("$", "s"), ("&", " "), ("’", "'")] {
            t = t.replacingOccurrences(of: a, with: b)
        }
        t = t.folding(options: .diacriticInsensitive, locale: Locale(identifier: "fr_FR"))
        let kept = t.map { $0.isLetter || $0.isNumber ? $0 : " " }
        return String(kept).split(separator: " ").joined(separator: " ")
    }

    static func key(_ s: String) -> String { normalize(s).replacingOccurrences(of: " ", with: "") }

    /// Titre sans « (feat. …) », « (version acoustique) », « - Live »…
    static func bareTitle(_ s: String) -> String {
        s.replacingOccurrences(of: #"\s*[\(\[][^\)\]]*[\)\]]"#, with: "", options: .regularExpression)
            .replacingOccurrences(of: #"\s+-\s+.*$"#, with: "", options: .regularExpression)
    }

    /// Artistes d'un champ « A, B & C feat. D ».
    static func artists(_ field: String) -> [String] {
        field.replacingOccurrences(of: #"\s+(feat\.?|ft\.?|x|avec|with)\s+"#, with: ",", options: [.regularExpression, .caseInsensitive])
            .components(separatedBy: CharacterSet(charactersIn: ",&"))
            .map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
    }

    /// 0 = identique, 1 = début ou petite faute, 2 = contenu, 3 = faute plus grande, nil = rien à voir.
    static func score(_ candidate: String, _ query: String) -> Int? {
        let c = key(candidate), q = key(query)
        guard !c.isEmpty, !q.isEmpty else { return nil }
        if c == q { return 0 }
        let tolerance = max(1, q.count / 4)
        if q.count >= 4, c.hasPrefix(q) || q.hasPrefix(c) && c.count >= 4 { return 1 }
        if q.count >= 5, distance(c, q) <= 1 { return 1 }
        if q.count >= 4, c.contains(q) { return 2 }
        if q.count >= 5, distance(c, q) <= tolerance { return 3 }
        return nil
    }

    static func distance(_ a: String, _ b: String) -> Int {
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

// MARK: - Choix de ce qu'il faut jouer

@MainActor
enum MusicPicker {
    enum Choice {
        case playlist(String)
        case track(MusicLibrary.Track, reason: String)
        case none(String)
    }

    /// Ce que l'utilisateur demande, avec rattrapage quand le modèle a mal rangé les mots :
    /// « Tout va bien de Dopelym » mis en artiste → titre + artiste ; un titre pris pour un artiste
    /// (« Verstappen ») → recherche partout.
    static func choose(title: String?, artist: String?, album: String?, playlist: String?, query: String?,
                       latest: Bool, in lib: (tracks: [MusicLibrary.Track], playlists: [String])) -> Choice {
        let first = strict(title: title, artist: artist, album: album, playlist: playlist, query: query, latest: latest, in: lib)
        guard case .none = first, playlist == nil else { return first }
        if let artist, title == nil,
           let r = artist.range(of: #"\s+(de|du|des|d'|par)\s+"#, options: [.regularExpression, .caseInsensitive]) {
            let t = String(artist[..<r.lowerBound]), a = String(artist[r.upperBound...])
            let split = strict(title: t, artist: a, album: album, playlist: nil, query: nil, latest: latest, in: lib)
            if case .none = split {} else { return split }
        }
        if let any = artist ?? title ?? album {
            let wide = strict(title: nil, artist: nil, album: nil, playlist: nil, query: any, latest: latest, in: lib)
            if case .none = wide {} else { return wide }
        }
        return first
    }

    private static func strict(title: String?, artist: String?, album: String?, playlist: String?, query: String?,
                               latest: Bool, in lib: (tracks: [MusicLibrary.Track], playlists: [String])) -> Choice {
        if let playlist {
            if let p = bestPlaylist(playlist, lib.playlists) { return .playlist(p) }
            let names = lib.playlists.map { $0.trimmingCharacters(in: .whitespaces) }.joined(separator: ", ")
            return .none("Je ne trouve pas de playlist « \(playlist) ». Tes playlists : \(names).")
        }
        var pool = lib.tracks
        if let artist {
            let scored = pool.compactMap { t -> (MusicLibrary.Track, Int)? in
                let parts = MusicMatch.artists(t.artist)
                guard let best = parts.compactMap({ MusicMatch.score($0, artist) }).min() else { return nil }
                return (t, best * 2 + (MusicMatch.score(parts.first ?? "", artist) == nil ? 1 : 0))   // artiste principal d'abord
            }
            guard let top = scored.map(\.1).min() else { return .none("Je ne trouve pas d'artiste « \(artist) » dans ta bibliothèque.") }
            pool = scored.filter { $0.1 <= top + 1 }.map(\.0)
        }
        if let album {
            let hits = pool.filter { MusicMatch.score($0.album, album) != nil }
            guard !hits.isEmpty else { return .none("Je ne trouve pas d'album « \(album) »\(artist.map { " de \($0)" } ?? "").") }
            pool = hits
        }
        if let title {
            let scored = pool.compactMap { t -> (MusicLibrary.Track, Int)? in
                guard let s = [MusicMatch.score(t.name, title), MusicMatch.score(MusicMatch.bareTitle(t.name), title)]
                    .compactMap({ $0 }).min() else { return nil }
                return (t, s)
            }
            guard let top = scored.map(\.1).min() else {
                return .none("Je ne trouve pas « \(title) »\(artist.map { " de \($0)" } ?? "") dans ta bibliothèque.")
            }
            pool = scored.filter { $0.1 == top }.map(\.0)
        }
        if let query, artist == nil, title == nil, album == nil {
            // Demande vague (« joue X ») : playlist, puis artiste, puis titre, puis album.
            if let p = bestPlaylist(query, lib.playlists, strict: true) { return .playlist(p) }
            for field in [\MusicLibrary.Track.artist, \.name, \.album] {
                let hits = pool.filter { t in
                    let v = t[keyPath: field]
                    let values = field == \MusicLibrary.Track.artist ? MusicMatch.artists(v) : [v, MusicMatch.bareTitle(v)]
                    return values.contains { (MusicMatch.score($0, query) ?? 9) <= 1 }
                }
                if !hits.isEmpty { pool = hits; break }
                if field == \MusicLibrary.Track.album { return .none("Je ne trouve pas « \(query) » dans ta bibliothèque Musique.") }
            }
        }
        guard pool.count < lib.tracks.count || latest else { return .none("Qu'est-ce que tu veux écouter ?") }

        // Parmi les candidats : le dernier écouté (carnet de Jarvis), sinon le plus écouté.
        if let heard = MusicHistory.entries.first(where: { e in
            pool.contains { $0.name == e.title && $0.artist == e.artist }
        }), let t = pool.first(where: { $0.name == heard.title && $0.artist == heard.artist }) {
            return .track(t, reason: latest ? "ta dernière écoute" : "")
        }
        let maxPlays = pool.map(\.plays).max() ?? 0
        let favourites = pool.filter { $0.plays == maxPlays }
        guard let t = favourites.randomElement() else { return .none("Je ne trouve rien à jouer.") }
        return .track(t, reason: latest ? "pas d'écoute notée" : "")
    }

    private static func bestPlaylist(_ query: String, _ names: [String], strict: Bool = false) -> String? {
        let q = query.replacingOccurrences(of: #"^(ma |mes |la |le |les )?(playlist|liste de lecture)s?( de| du| des)?\s+"#,
                                           with: "", options: [.regularExpression, .caseInsensitive])
        let scored = names.compactMap { n in MusicMatch.score(n, q).map { (n, $0) } }
            .filter { !strict || $0.1 <= 1 }
        return scored.min { $0.1 < $1.1 }?.0
    }
}

// MARK: - Carnet d'écoute

/// Musique n'expose pas son historique d'écoute (catalogue Apple Music) aux autres apps, mais elle
/// annonce chaque changement de morceau. Jarvis tient donc son propre carnet (100 derniers morceaux).
@MainActor
enum MusicHistory {
    struct Entry: Codable { let title: String; let artist: String; let playlist: String?; let date: Date }

    private static let key = "musicHistory"
    private static var observer: NSObjectProtocol?

    /// Du plus récent au plus ancien.
    static var entries: [Entry] {
        if let data = UserDefaults.standard.data(forKey: key),
           let list = try? JSONDecoder().decode([Entry].self, from: data) { return list }
        // Ancien format : un seul morceau.
        if let data = UserDefaults.standard.data(forKey: "lastMusic"),
           let one = try? JSONDecoder().decode(Entry.self, from: data) { return [one] }
        return []
    }

    static var last: Entry? { entries.first }

    static func start() {
        guard observer == nil else { return }
        observer = DistributedNotificationCenter.default().addObserver(
            forName: NSNotification.Name("com.apple.Music.playerInfo"), object: nil, queue: .main) { note in
            let info = note.userInfo ?? [:]
            guard info["Player State"] as? String == "Playing", let title = info["Name"] as? String else { return }
            let artist = info["Artist"] as? String ?? ""
            Task { @MainActor in
                if let previous = entries.first, previous.title == title, previous.artist == artist { return }
                // Musique tourne déjà : on peut lui demander dans quelle playlist on est.
                let playlist = await MacActions.osa(#"tell application "Music" to return name of current playlist"#)
                let entry = Entry(title: title, artist: artist, playlist: playlist, date: Date())
                let list = Array(([entry] + entries).prefix(100))
                if let data = try? JSONEncoder().encode(list) { UserDefaults.standard.set(data, forKey: key) }
                print("[\(Date())] Écoute notée : \(title) — \(artist) (\(playlist ?? "sans playlist"))")
                fflush(stdout)
            }
        }
    }
}

// MARK: - Demandes musicales claires, traitées sans modèle

@MainActor
enum MusicQuick {
    private static let verbs = #"\b(joue|jouer|mets|met|remets|lance|lancer|relance|écoute|ecoute|passe|envoie)\b"#

    /// « La dernière (musique) de X », « (ma) playlist X », ou le nom d'une playlist dans la phrase.
    static func action(for text: String) async -> ToolCall? {
        let t = text.lowercased()
        guard t.range(of: verbs, options: .regularExpression) != nil else { return nil }
        let tail = #"(?:\s+(?:que|qu'|sur|dans|de|d'un|d'une)\s+(?:j'ai|apple|l'app|mon|ma|l'appli).*)?[ .!?]*$"#

        if let x = capture(t, #"derni[eè]re?s?\s+(?:musique|chanson|morceau|son|titre|écoute|ecoute)s?\s+(?:de|du|des|d')\s*(.+?)"# + tail) {
            return ToolCall(name: "musique", arguments: ["action": "reprendre", "artiste": x, "derniere": true])
        }
        if let x = capture(t, #"playlists?\s+(.+?)"# + tail) {
            return ToolCall(name: "musique", arguments: ["action": "jouer", "playlist": x])
        }
        // Le nom d'une de ses playlists cité tel quel (« mets mes morceaux préférés »).
        guard let lib = await MusicLibrary.load() else { return nil }
        let phrase = " " + MusicMatch.normalize(text) + " "
        let hit = lib.playlists
            .filter { MusicMatch.key($0).count >= 4 && !["musique", "clipsvideo"].contains(MusicMatch.key($0)) }
            .filter { phrase.contains(" " + MusicMatch.normalize($0) + " ") }
            .max { $0.count < $1.count }
        return hit.map { ToolCall(name: "musique", arguments: ["action": "jouer", "playlist": $0]) }
    }

    private static func capture(_ text: String, _ pattern: String) -> String? {
        guard let re = try? NSRegularExpression(pattern: pattern),
              let m = re.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
              let r = Range(m.range(at: 1), in: text) else { return nil }
        let v = String(text[r]).trimmingCharacters(in: .whitespacesAndNewlines)
        return v.count >= 2 ? v : nil
    }
}
