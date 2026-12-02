import AVFoundation
import Network
import SoundAnalysis
import Speech

/// Réveil de Jarvis, 100 % sur le Mac :
///  • « Hey Jarvis » : détecteur dédié openWakeWord (service local 127.0.0.1:8767), avec la
///    reconnaissance vocale Apple sur l'appareil en secours si le service est absent ;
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

    /// Recréé à chaque démarrage : changer l'annulation d'écho sur un moteur existant
    /// change le format du micro et faisait planter l'app.
    private var engine = AVAudioEngine()
    private let lock = NSLock()
    private var running = false

    // Claquements
    private var analyzer: SNAudioStreamAnalyzer?
    private let analysisQueue = DispatchQueue(label: "jarvis.wake.analysis")
    private var framePosition: AVAudioFramePosition = 0
    private var onsets: [TimeInterval] = []
    private var snapDetector = SnapOnsetDetector(rate: 48_000)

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
        engine = AVAudioEngine()
        let input = engine.inputNode
        // Annulation d'écho quand Jarvis parle : il ne doit pas s'entendre lui-même.
        if mode == .barge { try? input.setVoiceProcessingEnabled(true) }
        // Format réel du micro : on laisse le moteur le choisir (format: nil) et on lit celui
        // des blocs reçus. Imposer un format périmé donnait un son illisible (« No speech »).
        let hw = input.inputFormat(forBus: 0)
        guard hw.sampleRate > 0, hw.channelCount > 0 else {
            log("Réveil : micro sans format valide, nouvel essai plus tard")
            return
        }
        wantSnap = snap
        analyzer = nil
        if voice {
            if mode == .wake { connectDetector() } else { startRecognition() }
        }

        input.installTap(onBus: 0, bufferSize: 2048, format: nil) { [weak self] buffer, when in
            self?.process(buffer, when: when)
        }
        engine.prepare()
        do {
            try engine.start()
            running = true
            // Si macOS change la configuration audio (micro, format), le moteur s'arrête
            // sans prévenir : on relance l'écoute.
            if let token = configObserver { NotificationCenter.default.removeObserver(token) }
            configObserver = NotificationCenter.default.addObserver(
                forName: .AVAudioEngineConfigurationChange, object: engine, queue: .main) { [weak self] _ in
                guard let self, self.running else { return }
                self.log("Configuration audio modifiée : relance de l'écoute")
                self.running = false
                self.engine.inputNode.removeTap(onBus: 0)
                self.stopRecognition()
                self.analyzer = nil
                self.start()
            }
            let engineRef = engine
            DispatchQueue.main.asyncAfter(deadline: .now() + 3) { [weak self] in
                guard let self, ProcessInfo.processInfo.environment["JARVIS_DEBUG_WAKE"] != nil else { return }
                self.log("Moteur audio : en marche = \(engineRef.isRunning), blocs reçus = \(self.debugBuffers)")
            }
            log("Écoute de fond : mode \(mode == .wake ? "réveil" : "interruption"), voix \(voice ? "oui" : "non"), claquements \(snap ? "oui" : "non")\(voiceProblem.map { " — " + $0 } ?? "")")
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
        detector?.cancel()
        detector = nil
        converter = nil
    }

    // MARK: - Audio

    private var configObserver: NSObjectProtocol?
    private var debugBuffers = 0
    private var debugPeak: Float = 0

    private var wantSnap = false

    // Débogage : 3 dernières secondes de son, écrites quand le classificateur entend un claquement.
    private var ring: [Float] = []
    private var ringRate: Double = 48_000
    private var lastDump = Date.distantPast
    private var dumpCount = 0
    private static let debug = ProcessInfo.processInfo.environment["JARVIS_DEBUG_WAKE"] != nil

    private func dumpRing() {
        guard Date().timeIntervalSince(lastDump) > 3 else { return }
        lastDump = Date()
        dumpCount += 1
        lock.lock(); let samples = ring; let rate = ringRate; lock.unlock()
        let url = URL(fileURLWithPath: "/tmp/claquement-\(dumpCount).wav")
        guard let fmt = AVAudioFormat(standardFormatWithSampleRate: rate, channels: 1),
              let buf = AVAudioPCMBuffer(pcmFormat: fmt, frameCapacity: AVAudioFrameCount(samples.count)),
              let file = try? AVAudioFile(forWriting: url, settings: fmt.settings) else { return }
        buf.frameLength = AVAudioFrameCount(samples.count)
        samples.withUnsafeBufferPointer { buf.floatChannelData![0].update(from: $0.baseAddress!, count: samples.count) }
        try? file.write(from: buf)
        log("Enregistrement de contrôle : \(url.path)")
    }

    private func makeAnalyzer(for format: AVAudioFormat) {
        let analyzer = SNAudioStreamAnalyzer(format: format)
        if let req = try? SNClassifySoundRequest(classifierIdentifier: .version1) {
            req.windowDuration = CMTime(seconds: 0.5, preferredTimescale: CMTimeScale(format.sampleRate))
            req.overlapFactor = 0.8
            try? analyzer.add(req, withObserver: self)
        }
        self.analyzer = analyzer
        // Nouveau flux : positions remises à zéro, donc on oublie les anciens pics.
        framePosition = 0
        snapDetector = SnapOnsetDetector(rate: format.sampleRate)
        lock.lock(); onsets.removeAll(); lock.unlock()
    }

    private func process(_ buffer: AVAudioPCMBuffer, when: AVAudioTime) {
        if wantSnap && analyzer == nil { makeAnalyzer(for: buffer.format) }
        if Self.debug, let d = buffer.floatChannelData?[0] {
            lock.lock()
            ringRate = buffer.format.sampleRate
            ring.append(contentsOf: UnsafeBufferPointer(start: d, count: Int(buffer.frameLength)))
            let maxCount = Int(ringRate * 3)
            if ring.count > maxCount { ring.removeFirst(ring.count - maxCount) }
            lock.unlock()
        }
        if ProcessInfo.processInfo.environment["JARVIS_DEBUG_WAKE"] != nil, let d = buffer.floatChannelData?[0] {
            debugBuffers += 1
            for i in 0..<Int(buffer.frameLength) { debugPeak = max(debugPeak, abs(d[i])) }
            if debugBuffers % 200 == 0 {
                log("Micro : \(debugBuffers) blocs reçus, pic \(String(format: "%.3f", debugPeak)), format \(buffer.format.sampleRate) Hz \(buffer.format.channelCount) canaux, reconnaissance \(request == nil ? "absente" : "active")")
                debugPeak = 0
            }
        }
        if analyzer != nil {
            detectOnsets(buffer, at: framePosition)
            let position = framePosition
            framePosition += AVAudioFramePosition(buffer.frameLength)
            analysisQueue.async { [weak self] in self?.analyzer?.analyze(buffer, atAudioFramePosition: position) }
        }
        request?.append(buffer)
        if detectorReady { sendToDetector(buffer) }
    }

    // MARK: - Détecteur « Hey Jarvis » (openWakeWord)

    private var detector: NWConnection?
    private var detectorReady = false
    private let detectorQueue = DispatchQueue(label: "jarvis.wake.detector")
    private var converter: AVAudioConverter?
    private let detectorFormat = AVAudioFormat(commonFormat: .pcmFormatInt16, sampleRate: 16_000,
                                               channels: 1, interleaved: true)!

    private func connectDetector() {
        detectorReady = false
        let conn = NWConnection(host: "127.0.0.1", port: 8767, using: .tcp)
        detector = conn
        conn.stateUpdateHandler = { [weak self] state in
            guard let self, conn === self.detector else { return }
            switch state {
            case .ready:
                self.detectorReady = true
                self.log("Détecteur « Hey Jarvis » connecté")
                self.receiveFromDetector(conn)
            case .failed, .waiting:
                // Service absent : on retombe sur la reconnaissance vocale d'Apple.
                self.detectorReady = false
                conn.cancel()
                DispatchQueue.main.async {
                    guard self.running, self.mode == .wake, conn === self.detector else { return }
                    self.detector = nil
                    self.log("Détecteur indisponible : secours avec la reconnaissance d'Apple")
                    self.startRecognition()
                }
            default: break
            }
        }
        conn.start(queue: detectorQueue)
    }

    private func receiveFromDetector(_ conn: NWConnection) {
        conn.receive(minimumIncompleteLength: 1, maximumLength: 256) { [weak self] data, _, done, error in
            guard let self else { return }
            if let data, let line = String(data: data, encoding: .utf8), line.contains("WAKE") {
                self.log("Réveil : « Hey Jarvis » (\(line.trimmingCharacters(in: .whitespacesAndNewlines)))")
                self.fire(.voice)
            }
            if !done && error == nil { self.receiveFromDetector(conn) }
        }
    }

    /// Convertit le son du micro en 16 kHz mono 16 bits et l'envoie au détecteur.
    private func sendToDetector(_ buffer: AVAudioPCMBuffer) {
        if converter == nil || converter?.inputFormat != buffer.format {
            converter = AVAudioConverter(from: buffer.format, to: detectorFormat)
        }
        guard let converter, let detector else { return }
        let capacity = AVAudioFrameCount(Double(buffer.frameLength) * 16_000 / buffer.format.sampleRate) + 32
        guard let out = AVAudioPCMBuffer(pcmFormat: detectorFormat, frameCapacity: capacity) else { return }
        var given = false
        var error: NSError?
        converter.convert(to: out, error: &error) { _, status in
            if given { status.pointee = .noDataNow; return nil }
            given = true
            status.pointee = .haveData
            return buffer
        }
        guard error == nil, out.frameLength > 0, let samples = out.int16ChannelData?[0] else { return }
        let data = Data(bytes: samples, count: Int(out.frameLength) * 2)
        detector.send(content: data, completion: .contentProcessed { _ in })
    }

    /// Repère les pics sonores très brefs (attaque sèche typique d'un claquement).
    /// Les instants sont en secondes **dans le flux audio** (position / fréquence), la même
    /// échelle que les résultats du classificateur : son retard ne fausse plus rien.
    private func detectOnsets(_ buffer: AVAudioPCMBuffer, at position: AVAudioFramePosition) {
        guard let data = buffer.floatChannelData?[0] else { return }
        if snapDetector.rate != buffer.format.sampleRate { snapDetector = SnapOnsetDetector(rate: buffer.format.sampleRate) }
        let found = snapDetector.feed(data, count: Int(buffer.frameLength),
                                      startTime: Double(position) / buffer.format.sampleRate)
        guard !found.isEmpty else { return }
        lock.lock()
        onsets.append(contentsOf: found)
        if let last = onsets.last { onsets.removeAll { last - $0 > 3 } }
        lock.unlock()
    }

    func request(_ request: SNRequest, didProduce result: SNResult) {
        guard let result = result as? SNClassificationResult,
              let snap = result.classification(forIdentifier: "finger_snapping") else { return }
        if ProcessInfo.processInfo.environment["JARVIS_DEBUG_WAKE"] != nil, snap.confidence > 0.15 {
            lock.lock(); let n = onsets.count; lock.unlock()
            log(String(format: "Claquement ? confiance %.2f, pics récents %d", snap.confidence, n))
        }
        // Vrais claquements : 0,74 à 0,94 ; bruits de fond (vidéo) : 0,15 à 0,3.
        // Les deux pics sonores secs sont vérifiés juste après.
        guard snap.confidence > 0.5 else { return }
        if Self.debug { DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { self.dumpRing() } }
        // Fenêtre analysée par le classificateur, en secondes dans le flux audio.
        let end = result.timeRange.start.seconds + result.timeRange.duration.seconds
        lock.lock()
        let recent = onsets.filter { $0 > end - 2.0 && $0 < end + 0.3 }
        lock.unlock()
        // Exactement deux ou trois pics, espacés comme deux claquements (0,12 à 0,8 s).
        if ProcessInfo.processInfo.environment["JARVIS_DEBUG_WAKE"] != nil, snap.confidence > 0.5 {
            let g = zip(recent.dropFirst(), recent).map { String(format: "%.2f", $0 - $1) }.joined(separator: ", ")
            lock.lock(); let all = onsets.suffix(4).map { String(format: "%.2f", $0) }.joined(separator: " "); let n = onsets.count; lock.unlock()
            log("Claquement fort : \(recent.count) pics sur 2 s, écarts [\(g)] | fenêtre fin \(String(format: "%.2f", end)) s, flux \(String(format: "%.2f", Double(framePosition) / 48000)) s, pics connus \(n) : \(all) | bruit HF \(String(format: "%.4f", snapDetector.noise))")
        }
        guard (2...4).contains(recent.count) else { return }
        let gaps = zip(recent.dropFirst(), recent).map { $0 - $1 }
        if ProcessInfo.processInfo.environment["JARVIS_DEBUG_WAKE"] != nil {
            log("Claquement : écarts entre pics " + gaps.map { String(format: "%.2f s", $0) }.joined(separator: ", "))
        }
        guard gaps.contains(where: { $0 > 0.1 && $0 < 0.9 }) else { return }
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
        generation += 1
        let gen = generation
        if ProcessInfo.processInfo.environment["JARVIS_DEBUG_WAKE"] != nil { log("Session de reconnaissance n°\(gen)") }
        task = recognizer.recognitionTask(with: req) { [weak self] result, error in
            // Les notifications d'une session déjà remplacée sont ignorées : sinon
            // l'annulation tardive d'une ancienne session coupait la nouvelle.
            guard let self, gen == self.generation else { return }
            if ProcessInfo.processInfo.environment["JARVIS_DEBUG_WAKE"] != nil,
               let text = result?.bestTranscription.formattedString {
                self.log("Entendu : « \(text.suffix(50)) »")
            }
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
                if let error, (error as NSError).code != 1110 || ProcessInfo.processInfo.environment["JARVIS_DEBUG_WAKE"] != nil { self.log("Reconnaissance : erreur \((error as NSError).domain) \((error as NSError).code) — \(error.localizedDescription)") }
                // Pause avant de relancer : sinon une erreur répétée tourne en boucle.
                // « No speech detected » (1110) est normal pendant un silence : relance immédiate.
                let code = (error as NSError?)?.code
                let delay = (error == nil || code == 1110) ? 0.05 : 1.5
                DispatchQueue.main.asyncAfter(deadline: .now() + delay) {
                    if self.running { self.restartRecognition() }
                }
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

    private var generation = 0

    private func stopRecognition() {
        generation += 1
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


/// Détecte les claquements de doigts : une salve très aiguë et très brève.
/// On mesure l'énergie « aiguë » (différence entre échantillons successifs) sur des
/// fenêtres de 5 ms, comparée à la médiane des 200 ms précédentes. Sur de vrais
/// enregistrements : claquements 18 à 166 fois au-dessus du bruit, voix et vidéo ≤ 4,5.
struct SnapOnsetDetector {
    let rate: Double
    static let ratio: Float = 12
    static let floor: Float = 0.015
    private var previous: Float = 0
    private var history: [Float] = []
    private var lastOnset: Double = -1
    private(set) var noise: Float = 0

    init(rate: Double) { self.rate = rate }

    /// Renvoie les instants (en secondes dans le flux) des claquements repérés dans ce bloc.
    mutating func feed(_ data: UnsafePointer<Float>, count: Int, startTime: Double) -> [Double] {
        let hop = max(1, Int(rate * 0.005))
        var found: [Double] = []
        var i = 0
        while i + hop <= count {
            var sum: Float = 0
            for k in i..<(i + hop) {
                let d = data[k] - previous
                previous = data[k]
                sum += d * d
            }
            let hf = sqrt(sum / Float(hop))
            let t = startTime + Double(i) / rate
            if history.count >= 8 {
                noise = history.sorted()[history.count / 2]
                if hf > max(noise, 1e-5) * Self.ratio, hf > Self.floor, t - lastOnset > 0.08 {
                    found.append(t)
                    lastOnset = t
                    history.append(noise)      // un claquement ne doit pas gonfler le bruit de fond
                } else {
                    history.append(hf)
                }
            } else {
                history.append(hf)
            }
            if history.count > 40 { history.removeFirst(history.count - 40) }
            i += hop
        }
        return found
    }
}
