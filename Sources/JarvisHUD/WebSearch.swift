import Foundation

/// Recherche web, via l'outil d'OpenJarvis (You.com sans clé, DuckDuckGo en secours).
/// Seule la question part sur internet ; la réponse est rédigée par le modèle local.
enum WebSearch {
    /// Recherche automatique quand la question en a manifestement besoin (désactivable).
    static var autoEnabled: Bool {
        get { !UserDefaults.standard.bool(forKey: "webSearchAutoOff") }
        set { UserDefaults.standard.set(!newValue, forKey: "webSearchAutoOff") }
    }

    /// La requête à chercher, ou nil si la question n'a pas besoin d'internet.
    static func query(for text: String) -> String? {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let lower = t.lowercased()
        // Demande explicite : « cherche … », « regarde sur internet … »
        let explicit = #"^(?:jarvis[, ]+)?(?:cherche|recherche|trouve(?:-moi)?|regarde|vérifie|verifie)(?: sur (?:internet|le web|google))?(?: moi)?\s+(.+)$"#
        if let regex = try? NSRegularExpression(pattern: explicit, options: [.caseInsensitive]),
           let m = regex.firstMatch(in: t, range: NSRange(t.startIndex..., in: t)),
           let r = Range(m.range(at: 1), in: t) {
            return String(t[r])
        }
        if lower.range(of: #"\b(sur|dans) (internet|le web)\b"#, options: .regularExpression) != nil { return t }
        guard autoEnabled else { return nil }
        // Une question sur l'utilisateur lui-même ne part jamais sur internet (sa mémoire suffit,
        // et ses informations personnelles restent sur le Mac).
        if lower.range(of: #"\b(je|j'|mon|ma|mes|moi|me|m')\b"#, options: .regularExpression) != nil,
           lower.range(of: #"\b(météo|meteo|pleuvoir|actualités?|actu|news|score|match|prix|bourse)\b"#, options: .regularExpression) == nil {
            return nil
        }
        // Questions d'actualité : la connaissance du modèle s'arrête à sa date d'entraînement.
        let fresh = #"\b(météo|meteo|temps qu'il fait|pleuvoir|actualités?|actu|news|aujourd'hui|ce soir|demain|cette semaine|en ce moment|récemment|recemment|dernières? nouvelles|prix (du|de la|des)|cours (du|de la|de l')|bourse|score|résultats? du match|qui a gagné|classement|sorti(e)? (le|en)|horaires?|ouvert|fermé)\b"#
        return lower.range(of: fresh, options: .regularExpression) != nil ? t : nil
    }

    /// Lance la recherche et renvoie un résumé des résultats (vide en cas d'échec).
    static func run(_ query: String) async -> String {
        let python = Config.home.appendingPathComponent(".openjarvis/.venv/bin/python")
        let script = """
        import sys
        from openjarvis.tools.web_search import WebSearchTool
        r = WebSearchTool().execute(query=sys.argv[1], max_results=4)
        print(r.content if getattr(r, "success", False) else "")
        """
        let process = Process()
        process.executableURL = python
        process.arguments = ["-c", script, query]
        let out = Pipe()
        process.standardOutput = out
        process.standardError = FileHandle.nullDevice
        do { try process.run() } catch { return "" }
        let data: Data = await withCheckedContinuation { c in
            DispatchQueue.global().async {
                let d = out.fileHandleForReading.readDataToEndOfFile()
                process.waitUntilExit()
                c.resume(returning: d)
            }
        }
        let text = String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        return String(text.prefix(2200))
    }
}
