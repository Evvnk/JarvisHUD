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
    puis demande si l'utilisateur veut plus de détails. Ne lui donne ni titre ni surnom.
    """
}

enum Theme {
    static let cyan = Color(red: 0.36, green: 0.89, blue: 1.0)
    static let ice = Color(red: 0.78, green: 0.96, blue: 1.0)
    static let amber = Color(red: 1.0, green: 0.71, blue: 0.28)
    static let red = Color(red: 1.0, green: 0.36, blue: 0.36)
    static let bgTop = Color(red: 0.02, green: 0.07, blue: 0.10)
    static let bgBottom = Color(red: 0.005, green: 0.025, blue: 0.045)

    static func mono(_ size: CGFloat, _ weight: Font.Weight = .regular) -> Font {
        .system(size: size, weight: weight, design: .monospaced)
    }
    static func display(_ size: CGFloat, _ weight: Font.Weight = .light) -> Font {
        .system(size: size, weight: weight, design: .default)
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
        case .idle, .listening: return Theme.cyan
        case .transcribing, .thinking: return Theme.amber
        case .speaking: return Theme.ice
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
