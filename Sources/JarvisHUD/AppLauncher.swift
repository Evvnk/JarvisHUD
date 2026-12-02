import AppKit

/// « Ouvre Safari », « lance Spotify », « démarre le Terminal »…
/// Jarvis cherche l'application parmi celles installées sur le Mac et l'ouvre.
/// Il ne fait qu'ouvrir : il ne ferme rien et ne touche à aucun fichier.
enum AppLauncher {
    struct App { let name: String; let url: URL; let key: String }

    private static let folders = [
        "/Applications", "/Applications/Utilities", "/System/Applications",
        "/System/Applications/Utilities", "/Applications/Xcode.app/Contents/Applications",
        NSHomeDirectory() + "/Applications",
    ]

    /// Applications installées, avec leur nom affiché (en français quand il existe).
    static func installedApps() -> [App] {
        var apps: [App] = []
        let fm = FileManager.default
        for folder in folders {
            guard let items = try? fm.contentsOfDirectory(atPath: folder) else { continue }
            for item in items where item.hasSuffix(".app") {
                let path = folder + "/" + item
                let url = URL(fileURLWithPath: path)
                // Nom français d'abord (Calendrier, Réglages Système…), puis nom affiché et nom du fichier.
                var names = frenchNames(of: url)
                for n in [fm.displayName(atPath: path).replacingOccurrences(of: ".app", with: ""), String(item.dropLast(4))]
                where !names.contains(n) { names.append(n) }
                for n in names { apps.append(App(name: names[0], url: url, key: normalize(n))) }
            }
        }
        return apps
    }

    /// Noms français déclarés par l'application (InfoPlist.loctable ou fr.lproj/InfoPlist.strings).
    private static func frenchNames(of app: URL) -> [String] {
        let res = app.appendingPathComponent("Contents/Resources")
        var dict: [String: Any] = [:]
        if let table = NSDictionary(contentsOf: res.appendingPathComponent("InfoPlist.loctable")) as? [String: Any],
           let fr = table["fr"] as? [String: Any] { dict = fr }
        else if let strings = NSDictionary(contentsOf: res.appendingPathComponent("fr.lproj/InfoPlist.strings")) as? [String: Any] {
            dict = strings
        }
        return ["CFBundleDisplayName", "CFBundleName"].compactMap { dict[$0] as? String }
    }

    /// Synonymes courants à l'oral.
    private static let aliases: [String: String] = [
        "reglages": "Réglages Système", "parametres": "Réglages Système", "preferencessysteme": "Réglages Système",
        "agenda": "Calendrier", "appareilphoto": "Photo Booth", "navigateur": "Safari",
        "mail": "Mail", "mails": "Mail", "messagerie": "Mail", "vscode": "Visual Studio Code",
        "musique": "Musique", "itunes": "Musique", "appstore": "App Store",
    ]

    /// Le nom d'application demandé, ou nil si la phrase n'est pas une demande d'ouverture.
    static func requestedName(in text: String) -> String? {
        let pattern = #"^(?:jarvis[, ]+)?(?:tu peux |peux[- ]tu |est-ce que tu peux )?(?:ouvre|ouvrir|lance|lancer|démarre|démarrer|demarre|ouvre-moi|lance-moi)(?: moi)?\s+(?:l'|le |la |les |mon |ma |mes )?(?:application |app |appli |logiciel )?(.+?)[\s.!?]*$"#
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]),
              let m = regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
              let r = Range(m.range(at: 1), in: text) else { return nil }
        let name = String(text[r]).trimmingCharacters(in: .whitespaces)
        return name.isEmpty || name.count > 40 ? nil : name
    }

    /// Trouve l'application la plus proche du nom demandé.
    static func find(_ name: String, in apps: [App] = installedApps()) -> App? {
        var q = normalize(name)
        guard !q.isEmpty else { return nil }
        if let alias = aliases[q] ?? aliases[q.replacingOccurrences(of: "systeme", with: "")] { q = normalize(alias) }
        if let exact = apps.first(where: { $0.key == q }) { return exact }
        if let prefix = apps.filter({ $0.key.hasPrefix(q) || q.hasPrefix($0.key) && $0.key.count >= 4 })
            .min(by: { $0.key.count < $1.key.count }) { return prefix }
        if let contains = apps.filter({ $0.key.contains(q) && q.count >= 4 }).min(by: { $0.key.count < $1.key.count }) {
            return contains
        }
        // Petites fautes de transcription (« safary », « spotifi »…)
        let close = apps.map { ($0, distance($0.key, q)) }
            .filter { $0.1 <= max(1, q.count / 4) }
            .min { $0.1 < $1.1 }
        return close?.0
    }

    static func open(_ app: App) {
        NSWorkspace.shared.openApplication(at: app.url, configuration: NSWorkspace.OpenConfiguration())
    }

    static func normalize(_ s: String) -> String {
        s.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: Locale(identifier: "fr_FR"))
            .lowercased()
            .filter { $0.isLetter || $0.isNumber }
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
