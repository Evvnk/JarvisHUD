import Foundation

/// Mode cloud : Jarvis fait répondre ChatGPT via Codex, avec l'abonnement de l'utilisateur.
/// Codex gère lui-même la connexion (aucun jeton copié). Il tourne dans un dossier vide,
/// en lecture seule : il répond, il n'agit pas sur le Mac.
enum CodexBridge {
    static let codex = URL(fileURLWithPath: "/opt/homebrew/bin/codex")
    static var workdir: URL { Config.home.appendingPathComponent(".openjarvis/cloud-vide") }

    static var isAvailable: Bool { FileManager.default.isExecutableFile(atPath: codex.path) }

    static func ask(_ messages: [ChatMessage]) async throws -> String {
        try? FileManager.default.createDirectory(at: workdir, withIntermediateDirectories: true)
        let out = FileManager.default.temporaryDirectory.appendingPathComponent("jarvis-codex-\(UUID().uuidString).txt")
        defer { try? FileManager.default.removeItem(at: out) }

        let process = Process()
        process.executableURL = codex
        process.currentDirectoryURL = workdir
        process.arguments = [
            "exec", "--skip-git-repo-check", "--ephemeral",
            "--sandbox", "read-only", "--ignore-rules",
            "-C", workdir.path,
            "-c", "model_reasoning_effort=low",
            "-o", out.path,
            prompt(from: messages),
        ]
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice

        let status: Int32 = try await withCheckedThrowingContinuation { c in
            process.terminationHandler = { c.resume(returning: $0.terminationStatus) }
            do { try process.run() } catch { c.resume(throwing: error) }
        }
        let text = (try? String(contentsOf: out, encoding: .utf8))?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard status == 0, !text.isEmpty else {
            throw APIError.http(Int(status), "ChatGPT (Codex) n'a pas répondu. Vérifie que Codex est connecté : codex login")
        }
        return text
    }

    /// Codex reçoit une seule consigne : la personnalité + la conversation récente.
    private static func prompt(from messages: [ChatMessage]) -> String {
        var lines = [Config.persona.replacingOccurrences(of: "Tu tournes en local sur son Mac.",
                                                         with: "En ce moment, tu réponds via ChatGPT (mode cloud)."),
                     "",
                     "N'utilise aucun outil et ne lis aucun fichier : réponds directement.",
                     "",
                     "Conversation :"]
        for m in messages where m.role != "system" {
            lines.append("\(m.role == "user" ? "Utilisateur" : "Jarvis") : \(m.content)")
        }
        lines.append("")
        lines.append("Réponds maintenant au dernier message de l'utilisateur, en tant que Jarvis.")
        return lines.joined(separator: "\n")
    }
}
