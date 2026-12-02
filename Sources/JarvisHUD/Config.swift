import SwiftUI

/// Réglages de l'app. Tout pointe vers des services LOCAUX.
enum Config {
    /// Serveur OpenJarvis (`jarvis serve --port 8765`) : discussion + transcription.
    static let api = URL(string: "http://127.0.0.1:8765")!
    /// Serveur MLX (modèle local) : uniquement pour l'indicateur d'état.
    static let mlx = URL(string: "http://127.0.0.1:8080")!
    static let model = "mlx-community/Qwen3.5-9B-MLX-4bit"
    /// Serveur de voix local (Voxtral ou Piper, choisi dans ~/.openjarvis/voix/voix.json).
    static let voiceServer = URL(string: "http://127.0.0.1:8766")!

    static let home = FileManager.default.homeDirectoryForCurrentUser
    static var piper: URL { home.appendingPathComponent(".openjarvis/.venv/bin/piper") }
    static var voice: URL { home.appendingPathComponent(".openjarvis/voix/piper/fr_FR-tom-medium.onnx") }

    /// Personnalité de l'assistant. Les réponses sont lues à voix haute.
    static let persona = """
    Tu es Jarvis, l'assistant vocal de l'utilisateur. Tu tournes en local sur son Mac. \
    Tu parles comme une vraie personne dans une conversation détendue : tu tutoies, tu es \
    chaleureux, posé, avec un peu d'humour. Tu utilises le français parlé de tous les jours, \
    avec des tournures naturelles comme « bon », « alors », « en fait », « du coup » ou \
    « tu vois », mais une ou deux fois au plus par réponse, jamais en début de chaque phrase. \
    Fais des phrases courtes, comme à l'oral, avec des virgules là où on respire. N'écris \
    jamais « euh ». Tout ce que tu écris est lu à voix haute : pas de listes, pas de \
    markdown, pas d'émojis, pas d'adresses web, et écris les sigles en toutes lettres quand \
    c'est possible. Réponds en une à trois phrases ; si le sujet est long, donne l'essentiel \
    puis demande si l'utilisateur veut plus de détails. Ne lui donne ni titre ni surnom. \
    Tu sais agir sur son Mac (musique, volume, luminosité, ouvrir des apps, des dossiers et des \
    projets de code, minuteurs, rappels, agenda, notes, Raccourcis) : ne dis jamais que tu n'y as \
    pas accès. Mais dans cette conversation tu ne fais aucune action toi-même : ne prétends jamais avoir \
    lancé, ouvert, réglé ou créé quoi que ce soit. Si l'utilisateur dit qu'une action n'a pas marché, \
    propose-lui de dire « réessaie ».
    """
}

/// Palette tirée du logo : océan, continents, liseré holographique cyan → violet, anneau graphite.
enum Theme {
    static let ocean = Color(red: 0.11, green: 0.47, blue: 0.96)
    static let land = Color(red: 0.27, green: 0.76, blue: 0.35)
    static let cyan = Color(red: 0.30, green: 0.92, blue: 1.0)       // holographique
    static let violet = Color(red: 0.58, green: 0.48, blue: 1.0)     // holographique
    static let graphite = Color(white: 0.12)
    static let ice = Color(red: 0.80, green: 0.95, blue: 1.0)
    static let amber = violet                                        // ancien nom (mode cloud, réflexion)
    static let red = Color(red: 1.0, green: 0.38, blue: 0.40)
    static let bgTop = Color(red: 0.03, green: 0.08, blue: 0.16)
    static let bgBottom = Color(red: 0.01, green: 0.03, blue: 0.07)

    /// Dégradé signature : océan → continents (titre, réponse).
    static let earth = LinearGradient(colors: [ocean, land], startPoint: .leading, endPoint: .trailing)
    /// Dégradé holographique : cyan → violet.
    static let holo = LinearGradient(colors: [cyan, violet], startPoint: .leading, endPoint: .trailing)

    static func mono(_ size: CGFloat, _ weight: Font.Weight = .regular) -> Font {
        .system(size: size, weight: weight, design: .monospaced)
    }
    static func display(_ size: CGFloat, _ weight: Font.Weight = .light) -> Font {
        .system(size: size, weight: weight, design: .default)
    }
    static func rounded(_ size: CGFloat, _ weight: Font.Weight = .regular) -> Font {
        .system(size: size, weight: weight, design: .rounded)
    }
}

enum AssistantState: Equatable {
    case idle, listening, transcribing, thinking, speaking, offline, error(String)

    var label: String {
        switch self {
        case .idle: return "EN VEILLE"
        case .listening: return "À L'ÉCOUTE"
        case .transcribing: return "TRANSCRIPTION"
        case .thinking: return "ANALYSE"
        case .speaking: return "RÉPONSE"
        case .offline: return "HORS LIGNE"
        case .error: return "ERREUR"
        }
    }

    var color: Color {
        switch self {
        case .idle: return Theme.ocean
        case .listening: return Theme.cyan
        case .transcribing, .thinking: return Theme.violet
        case .speaking: return Theme.land
        case .offline, .error: return Theme.red
        }
    }

    var isBusy: Bool { self == .thinking || self == .transcribing }

    var isFault: Bool {
        switch self {
        case .offline, .error: return true
        default: return false
        }
    }
}
