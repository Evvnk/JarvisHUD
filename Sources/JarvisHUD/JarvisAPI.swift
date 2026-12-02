import Foundation

struct ChatMessage: Codable {
    let role: String
    let content: String
}

enum APIError: LocalizedError {
    case http(Int, String)

    var errorDescription: String? {
        switch self {
        case let .http(code, body): return "Le serveur Jarvis a répondu \(code). \(body.prefix(160))"
        }
    }
}

/// Client du serveur OpenJarvis local (`jarvis serve`).
enum JarvisAPI {
    /// Envoie un WAV à Whisper (local) et renvoie le texte reconnu.
    static func transcribe(_ wav: URL) async throws -> String {
        var req = URLRequest(url: Config.api.appendingPathComponent("v1/speech/transcribe"))
        req.httpMethod = "POST"
        req.timeoutInterval = 60
        let boundary = "jarvis-\(UUID().uuidString)"
        req.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")

        var body = Data()
        func field(_ name: String, _ value: String) {
            body.append("--\(boundary)\r\nContent-Disposition: form-data; name=\"\(name)\"\r\n\r\n\(value)\r\n".data(using: .utf8)!)
        }
        field("language", "fr")
        field("hotwords", "Jarvis")
        body.append("--\(boundary)\r\nContent-Disposition: form-data; name=\"file\"; filename=\"voix.wav\"\r\nContent-Type: audio/wav\r\n\r\n".data(using: .utf8)!)
        body.append(try Data(contentsOf: wav))
        body.append("\r\n--\(boundary)--\r\n".data(using: .utf8)!)
        req.httpBody = body

        let (data, resp) = try await URLSession.shared.data(for: req)
        let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
        guard code == 200 else { throw APIError.http(code, String(decoding: data, as: UTF8.self)) }
        struct Result: Decodable { let text: String }
        return try JSONDecoder().decode(Result.self, from: data).text
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Ce que renvoie le modèle au fil de l'eau : du texte, ou une action à exécuter.
    enum Event {
        case text(String)
        case tool(ToolCall)
    }

    /// Discussion en continu : renvoie les morceaux de texte au fil de l'eau.
    static func streamChat(_ messages: [ChatMessage]) -> AsyncThrowingStream<String, Error> {
        AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    for try await event in stream(messages, tools: nil) {
                        if case .text(let t) = event { continuation.yield(t) }
                    }
                    continuation.finish()
                } catch { continuation.finish(throwing: error) }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    /// Discussion en continu avec des actions possibles (`tools`, format OpenAI).
    static func stream(_ messages: [ChatMessage], tools: [[String: Any]]?) -> AsyncThrowingStream<Event, Error> {
        AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    // Directement le modèle MLX local : les mots arrivent au fil de l'eau
                    // (le serveur OpenJarvis, lui, renvoie la réponse d'un bloc).
                    var req = URLRequest(url: Config.mlx.appendingPathComponent("v1/chat/completions"))
                    req.httpMethod = "POST"
                    req.timeoutInterval = 180
                    req.setValue("application/json", forHTTPHeaderField: "Content-Type")
                    var payload: [String: Any] = [
                        "model": Config.model,
                        "stream": true,
                        "max_tokens": 400,
                        "temperature": 0.6,
                        "chat_template_kwargs": ["enable_thinking": false],
                        "messages": messages.map { ["role": $0.role, "content": $0.content] },
                    ]
                    if let tools { payload["tools"] = tools }
                    req.httpBody = try JSONSerialization.data(withJSONObject: payload)
                    // Les actions arrivent par morceaux (nom, puis arguments) : on les assemble par index.
                    var calls: [Int: (name: String, args: String)] = [:]

                    let (bytes, resp) = try await URLSession.shared.bytes(for: req)
                    let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
                    guard code == 200 else { throw APIError.http(code, "") }

                    for try await line in bytes.lines {
                        guard line.hasPrefix("data:") else { continue }
                        let json = line.dropFirst(5).trimmingCharacters(in: .whitespaces)
                        if json == "[DONE]" { break }
                        guard let data = json.data(using: .utf8),
                              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                              let choices = obj["choices"] as? [[String: Any]],
                              let delta = choices.first?["delta"] as? [String: Any]
                        else { continue }
                        for (n, call) in ((delta["tool_calls"] as? [[String: Any]]) ?? []).enumerated() {
                            let i = call["index"] as? Int ?? n
                            let f = call["function"] as? [String: Any] ?? [:]
                            var c = calls[i] ?? ("", "")
                            c.name += f["name"] as? String ?? ""
                            c.args += f["arguments"] as? String ?? ""
                            calls[i] = c
                        }
                        if let content = delta["content"] as? String, !content.isEmpty {
                            continuation.yield(.text(content))
                        }
                    }
                    for (_, c) in calls.sorted(by: { $0.key < $1.key }) where !c.name.isEmpty {
                        continuation.yield(.tool(ToolCall(name: c.name, json: c.args)))
                    }
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    /// Vrai si l'URL répond 200 en moins de 2 secondes.
    static func isUp(_ url: URL) async -> Bool {
        var req = URLRequest(url: url)
        req.timeoutInterval = 2
        guard let (_, resp) = try? await URLSession.shared.data(for: req) else { return false }
        return (resp as? HTTPURLResponse)?.statusCode == 200
    }
}
