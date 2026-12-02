import AVFoundation

/// Voix de Jarvis : Piper (voix française masculine « Tom »), 100 % locale.
/// Les phrases sont synthétisées une par une ; la suivante se prépare pendant
/// que la précédente est lue, pour réduire l'attente.
@MainActor
final class Speaker: NSObject, AVAudioPlayerDelegate {
    var onLevel: ((Float) -> Void)?
    var onStart: (() -> Void)?

    private var queue: [String] = []
    private var running = false
    private var stopped = false
    private var player: AVAudioPlayer?
    private var meter: Timer?
    private var playbackDone: CheckedContinuation<Void, Never>?
    private var idleWaiters: [CheckedContinuation<Void, Never>] = []

    func enqueue(_ text: String) {
        let clean = Speaker.clean(text)
        guard !clean.isEmpty else { return }
        queue.append(clean)
        if !running {
            running = true
            stopped = false
            Task { await loop() }
        }
    }

    func stop() {
        stopped = true
        queue.removeAll()
        player?.stop()
        playbackDone?.resume()
        playbackDone = nil
    }

    func waitUntilIdle() async {
        guard running else { return }
        await withCheckedContinuation { idleWaiters.append($0) }
    }

    private func loop() async {
        var prepared: Task<URL?, Never>?
        while !stopped {
            let current: Task<URL?, Never>
            if let next = prepared {
                current = next
                prepared = nil
            } else if !queue.isEmpty {
                let sentence = queue.removeFirst()
                current = Task.detached { await Speaker.synthesize(sentence) }
            } else {
                break
            }
            let url = await current.value
            if !queue.isEmpty, !stopped {
                let sentence = queue.removeFirst()
                prepared = Task.detached { await Speaker.synthesize(sentence) }
            }
            if let url, !stopped { await play(url) }
        }
        running = false
        onLevel?(0)
        let waiters = idleWaiters
        idleWaiters.removeAll()
        waiters.forEach { $0.resume() }
    }

    /// Joue un fichier déjà prêt (les salutations), sans le supprimer.
    func playPrepared(_ url: URL) async {
        stopped = false
        await play(url, keep: true)
        onLevel?(0)
    }

    private func play(_ url: URL, keep: Bool = false) async {
        defer { if !keep { try? FileManager.default.removeItem(at: url) } }
        guard let p = try? AVAudioPlayer(contentsOf: url) else { return }
        p.isMeteringEnabled = true
        p.delegate = self
        player = p
        onStart?()
        meter = Timer.scheduledTimer(withTimeInterval: 1.0 / 30, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, let p = self.player else { return }
                p.updateMeters()
                let db = p.averagePower(forChannel: 0)
                self.onLevel?(max(0, min(1, (db + 45) / 45)))
            }
        }
        await withCheckedContinuation { (c: CheckedContinuation<Void, Never>) in
            playbackDone = c
            p.play()
        }
        meter?.invalidate()
        meter = nil
        player = nil
    }

    nonisolated func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
        Task { @MainActor in
            self.playbackDone?.resume()
            self.playbackDone = nil
        }
    }

    /// Synthétise une phrase : serveur de voix local (voix choisie dans voix.json),
    /// sinon Piper en secours.
    nonisolated static func synthesize(_ text: String) async -> URL? {
        if let url = await viaVoiceServer(text) { return url }
        return await viaPiper(text)
    }

    nonisolated static func viaVoiceServer(_ text: String) async -> URL? {
        var req = URLRequest(url: Config.voiceServer.appendingPathComponent("tts"))
        req.httpMethod = "POST"
        req.timeoutInterval = 30
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.httpBody = try? JSONSerialization.data(withJSONObject: ["text": text])
        guard let (data, resp) = try? await URLSession.shared.data(for: req),
              (resp as? HTTPURLResponse)?.statusCode == 200, data.count > 44 else { return nil }
        let out = FileManager.default.temporaryDirectory
            .appendingPathComponent("jarvis-tts-\(UUID().uuidString).wav")
        return (try? data.write(to: out)) != nil ? out : nil
    }

    /// Secours : Piper en direct, avec la même correction de prononciation.
    nonisolated static func viaPiper(_ raw: String) async -> URL? {
        let text = raw.replacingOccurrences(of: #"\bJarvis\b"#, with: "Jarvisse", options: .regularExpression)
        let out = FileManager.default.temporaryDirectory
            .appendingPathComponent("jarvis-tts-\(UUID().uuidString).wav")
        let process = Process()
        process.executableURL = Config.piper
        process.arguments = ["-m", Config.voice.path, "-f", out.path, "--length-scale", "1.05",
                             "--noise-scale", "0.75", "--noise-w-scale", "1.0"]
        let input = Pipe()
        process.standardInput = input
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice

        let ok: Bool = await withCheckedContinuation { c in
            process.terminationHandler = { p in c.resume(returning: p.terminationStatus == 0) }
            do {
                try process.run()
                input.fileHandleForWriting.write(Data(text.utf8))
                try? input.fileHandleForWriting.close()
            } catch {
                c.resume(returning: false)
            }
        }
        return ok && FileManager.default.fileExists(atPath: out.path) ? out : nil
    }

    /// Retire ce qui ne se prononce pas : markdown, liens, émojis.
    nonisolated static func clean(_ text: String) -> String {
        var s = text.replacingOccurrences(of: #"https?://\S+"#, with: "", options: .regularExpression)
        s = s.replacingOccurrences(of: #"[*_#`>|~\[\]]"#, with: "", options: .regularExpression)
        s = String(String.UnicodeScalarView(s.unicodeScalars.filter {
            !($0.properties.isEmojiPresentation || ($0.properties.isEmoji && $0.value > 0x2000))
        }))
        s = s.replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
        return s.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
