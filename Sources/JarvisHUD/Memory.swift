import Foundation

/// Mémoire durable de Jarvis, stockée uniquement sur ce Mac
/// (~/.openjarvis/memoire/jarvis.json, lisible par l'utilisateur seul).
///  • les faits que l'utilisateur lui demande de retenir (« retiens que… ») ;
///  • les derniers échanges, pour reprendre la conversation après un redémarrage.
struct Memory: Codable {
    var facts: [String] = []
    var history: [ChatMessage] = []

    static let maxHistory = 20
    static var file: URL { Config.home.appendingPathComponent(".openjarvis/memoire/jarvis.json") }

    static func load() -> Memory {
        guard let data = try? Data(contentsOf: file),
              let memory = try? JSONDecoder().decode(Memory.self, from: data) else { return Memory() }
        return memory
    }

    func save() {
        let dir = Memory.file.deletingLastPathComponent()
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true,
                                                 attributes: [.posixPermissions: 0o700])
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted]
        guard let data = try? encoder.encode(self) else { return }
        try? data.write(to: Memory.file, options: .atomic)
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: Memory.file.path)
    }

    mutating func remember(_ exchange: [ChatMessage]) {
        history.append(contentsOf: exchange)
        if history.count > Memory.maxHistory { history.removeFirst(history.count - Memory.maxHistory) }
    }

    /// Consigne système du moment : personnalité + date et heure + faits retenus.
    func systemPrompt(cloud: Bool) -> String {
        var prompt = Config.persona
        if cloud {
            prompt = prompt.replacingOccurrences(of: "Tu tournes en local sur son Mac.",
                                                 with: "En ce moment, tu réponds via ChatGPT (mode cloud).")
        }
        let f = DateFormatter()
        f.locale = Locale(identifier: "fr_FR")
        f.dateFormat = "EEEE d MMMM yyyy, HH'h'mm"
        prompt += "\n\nNous sommes le \(f.string(from: Date()))."
        if !facts.isEmpty {
            prompt += "\n\nCe que tu sais de l'utilisateur (écrit à la première personne, « je » = l'utilisateur) :\n"
            prompt += facts.map { "- \($0)" }.joined(separator: "\n")
            prompt += "\nUtilise ces informations naturellement quand elles sont utiles."
        }
        return prompt
    }

    // MARK: - Commandes de mémoire (traitées sur le Mac, sans modèle)

    enum Command { case remember(String), forgetAll }

    static func command(in text: String) -> Command? {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let lower = t.lowercased()
        if lower.range(of: #"\b(oublie|efface|vide)\b.{0,20}\b(tout|ta memoire|ta mémoire|ce que tu sais)"#,
                       options: .regularExpression) != nil {
            return .forgetAll
        }
        let pattern = #"^(?:jarvis[, ]+)?(?:retiens|souviens[- ]toi|rappelle[- ]toi|n'oublie pas|note|mémorise|memorise)(?: bien)?(?: que| qu'| de)?\s*(.+)$"#
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]),
              let m = regex.firstMatch(in: t, range: NSRange(t.startIndex..., in: t)),
              let r = Range(m.range(at: 1), in: t) else { return nil }
        var fact = String(t[r]).trimmingCharacters(in: CharacterSet(charactersIn: " .!"))
        guard fact.count >= 3 else { return nil }
        fact = fact.prefix(1).uppercased() + fact.dropFirst()
        return .remember(fact)
    }
}
