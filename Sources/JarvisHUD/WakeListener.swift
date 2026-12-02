import AVFoundation
import SoundAnalysis
import Speech

/// Réveil de Jarvis, 100 % sur le Mac :
///  • « Hey Jarvis » : reconnaissance vocale Apple sur l'appareil (jamais sur les serveurs) ;
///  • double claquement de doigts : classificateur de sons Apple (catégorie « finger_snapping »)
///    confirmé par deux pics sonores brefs à moins de 0,8 s d'intervalle.
/// Rien n'est enregistré : l'audio est analysé au fil de l'eau puis oublié.
final class WakeListener: NSObject, SNResultsObserving {
    enum Reason: String { case voice = "Hey Jarvis", snap = "double claquement" }
    /// .wake : attend « Hey Jarvis » ou les claquements.
    /// .barge : pendant que Jarvis parle, attend « stop », « arrête », « attends »…
    enum Mode { case wake, barge }

    var onWake: ((Reason) -> Void)?
    /// Interruption : true si l'utilisateur veut reprendre la parole (« attends »).
    var onBarge: ((Bool) -> Void)?
    var mode: Mode = .wake
    var useVoice = true
    var useSnap = true
    /// Pourquoi « Hey Jarvis » est indisponible, le cas échéant.
    private(set) var voiceProblem: String?

    private let engine = AVAudioEngine()
    private let lock = NSLock()
    private var running = false

    // Claquements
    private var analyzer: SNAudioStreamAnalyzer?
    private let analysisQueue = DispatchQueue(label: "jarvis.wake.analysis")
    private var framePosition: AVAudioFramePosition = 0
    private var onsets: [TimeInterval] = []
    private var envelope: Float = 0.002
    private var lastOnset: TimeInterval = 0

    // Voix
    private let recognizer = SFSpeechRecognizer(locale: Locale(identifier: "fr-FR"))
    private var request: SFSpeechAudioBufferRecognitionRequest?
    private var task: SFSpeechRecognitionTask?
    private var restartTimer: Timer?

    private var lastWake = Date.distantPast
    /// « Hey Jarvis », « OK Jarvis », « Dis Jarvis »… mais plus le mot « Jarvis » tout seul
    /// (il se réveillait dès qu'on parlait de lui).
    static let wakeWords = try! NSRegularExpression(
        pattern: #"\b(h?ey|eh|hé|he|ok|okay|dis|salut|yo)[ ,!]*(jarvis+e?|jarvice|jervis|djarvis|jar vis|jarvy)\b"#,
        options: [.caseInsensitive])
    static let stopWords = try! NSRegularExpression(
        pattern: #"\b(stop+e?|arr[eê]te|tais[- ]toi|chut|silence|attends?|attendez|ça suffit|ca suffit|laisse tomber)\b"#,
        options: [.caseInsensitive])

    // MARK: - Démarrage / arrêt

    static func requestPermissions() async -> Bool {
        let speech: Bool = await withCheckedContinuation { c in
            SFSpeechRecognizer.requestAuthorization { c.resume(returning: $0 == .authorized) }
        }
        return speech
    }

    func start() {
        let voice = mode == .barge ? true : useVoice
        let snap = mode == .barge ? false : useSnap
        guard !running, voice || snap else { return }
        let input = engine.inputNode
        // Annulation d'écho quand Jarvis parle : il ne doit pas s'entendre lui-même.
        try? input.setVoiceProcessingEnabled(mode == .barge)
        let format = input.outputFormat(forBus: 0)
        guard format.sampleRate > 0 else { return }

        if snap {
            let analyzer = SNAudioStreamAnalyzer(format: format)
            if let req = try? SNClassifySoundRequest(classifierIdentifier: .version1) {
                req.windowDuration = CMTime(seconds: 0.5, preferredTimescale: 48_000)
                req.overlapFactor = 0.8
                try? analyzer.add(req, withObserver: self)
            }
            self.analyzer = analyzer
        }
        if voice { startRecognition() }

        input.installTap(onBus: 0, bufferSize: 2048, format: format) { [weak self] buffer, when in
            self?.process(buffer, when: when)
        }
        engine.prepare()
        do {
            try engine.start()
            running = true
        } catch {
            input.removeTap(onBus: 0)
            log("Réveil : micro indisponible (\(error.localizedDescription))")
        }
    }

    func stop() {
        guard running else { return }
        running = false
        engine.inputNode.removeTap(onBus: 0)
        engine.stop()
        analyzer?.removeAllRequests()
        analyzer = nil
        stopRecognition()
    }

    // MARK: - Audio

    private func process(_ buffer: AVAudioPCMBuffer, when: AVAudioTime) {
        if analyzer != nil {
            detectOnsets(buffer)
            let position = framePosition
            framePosition += AVAudioFramePosition(buffer.frameLength)
            analysisQueue.async { [weak self] in self?.analyzer?.analyze(buffer, atAudioFramePosition: position) }
        }
        request?.append(buffer)
    }

    /// Repère les pics sonores très brefs (attaque sèche typique d'un claquement).
    private func detectOnsets(_ buffer: AVAudioPCMBuffer) {
        guard let data = buffer.floatChannelData?[0] else { return }
        let count = Int(buffer.frameLength)
        let hop = max(1, Int(buffer.format.sampleRate / 100))  // fenêtres de 10 ms
        var i = 0
        let now = ProcessInfo.processInfo.systemUptime
        while i + hop <= count {
            var sum: Float = 0
            for k in i..<(i + hop) { sum += data[k] * data[k] }
            let rms = sqrt(sum / Float(hop))
            let t = now - Double(count - i) / buffer.format.sampleRate
            if rms > envelope * 7, rms > 0.03, t - lastOnset > 0.09 {
                lastOnset = t
                lock.lock(); onsets.append(t); onsets.removeAll { t - $0 > 2 }; lock.unlock()
            } else {
                envelope = envelope * 0.97 + rms * 0.03
            }
            i += hop
        }
    }

    func request(_ request: SNRequest, didProduce result: SNResult) {
        guard let result = result as? SNClassificationResult,
              let snap = result.classification(forIdentifier: "finger_snapping"),
              snap.confidence > 0.45 else { return }
        let now = ProcessInfo.processInfo.systemUptime
        lock.lock()
        let recent = onsets.filter { now - $0 < 1.6 }
        lock.unlock()
        // Exactement deux ou trois pics, espacés comme deux claquements (0,12 à 0,8 s).
        guard (2...3).contains(recent.count) else { return }
        let gaps = zip(recent.dropFirst(), recent).map { $0 - $1 }
        guard gaps.contains(where: { $0 > 0.12 && $0 < 0.8 }) else { return }
        log(String(format: "Réveil : double claquement (confiance %.2f)", snap.confidence))
        lock.lock(); onsets.removeAll(); lock.unlock()
        fire(.snap)
    }

    // MARK: - « Hey Jarvis »

    private func startRecognition() {
        guard let recognizer, recognizer.isAvailable else {
            voiceProblem = "La reconnaissance vocale française n'est pas disponible."
            useVoice = false
            return
        }
        guard recognizer.supportsOnDeviceRecognition else {
            // On refuse d'envoyer l'audio chez Apple : « Hey Jarvis » reste désactivé.
            voiceProblem = "Active la dictée en français (Réglages Système › Clavier › Dictée) pour que « Hey Jarvis » fonctionne sans internet."
            useVoice = false
            return
        }
        let req = SFSpeechAudioBufferRecognitionRequest()
        req.requiresOnDeviceRecognition = true
        req.shouldReportPartialResults = true
        req.contextualStrings = ["Jarvis", "Hey Jarvis"]
        request = req
        task = recognizer.recognitionTask(with: req) { [weak self] result, error in
            guard let self else { return }
            if let text = result?.bestTranscription.formattedString, self.mode == .barge,
               let word = Self.match(Self.stopWords, in: text) {
                self.log("Interruption : « \(word) »")
                let resume = word.lowercased().hasPrefix("attend")
                DispatchQueue.main.async { self.onBarge?(resume) }
            } else if let text = result?.bestTranscription.formattedString, self.mode == .wake,
                      Self.match(Self.wakeWords, in: text) != nil {
                self.log("Réveil : « \(text.suffix(40)) »")
                self.fire(.voice)
                DispatchQueue.main.async { self.restartRecognition() }
            } else if error != nil || result?.isFinal == true {
                DispatchQueue.main.async { if self.running { self.restartRecognition() } }
            }
        }
        // Une session de reconnaissance ne dure pas indéfiniment : on la relance régulièrement.
        DispatchQueue.main.async {
            self.restartTimer?.invalidate()
            self.restartTimer = Timer.scheduledTimer(withTimeInterval: 50, repeats: false) { [weak self] _ in
                self?.restartRecognition()
            }
        }
    }

    private func stopRecognition() {
        restartTimer?.invalidate()
        request?.endAudio()
        task?.cancel()
        task = nil
        request = nil
    }

    private func restartRecognition() {
        stopRecognition()
        if running, useVoice || mode == .barge { startRecognition() }
    }

    /// Cherche le motif dans la fin de la transcription ; renvoie le mot trouvé.
    static func match(_ regex: NSRegularExpression, in text: String) -> String? {
        let tail = String(text.suffix(60))
        guard let m = regex.firstMatch(in: tail, range: NSRange(tail.startIndex..., in: tail)),
              let r = Range(m.range, in: tail) else { return nil }
        return String(tail[r])
    }

    // MARK: -

    private func fire(_ reason: Reason) {
        DispatchQueue.main.async {
            guard Date().timeIntervalSince(self.lastWake) > 3 else { return }
            self.lastWake = Date()
            self.onWake?(reason)
        }
    }

    private func log(_ message: String) {
        print("[\(Date())] \(message)")
        fflush(stdout)
    }
}
