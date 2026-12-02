import AVFoundation

/// Enregistre le micro jusqu'à ce que l'utilisateur se taise (détection de silence),
/// puis écrit un WAV mono 16 bits. Rien ne sort du Mac.
final class AudioRecorder {
    var onLevel: ((Float) -> Void)?

    private let engine = AVAudioEngine()
    private let lock = NSLock()
    private var samples: [Float] = []
    private var sampleRate: Double = 48_000
    private var completion: ((URL?) -> Void)?
    private var finished = true

    // État de la détection de voix (utilisé seulement sur le fil audio).
    private var startedAt = Date()
    private var noiseSum: Float = 0
    private var noiseCount = 0
    private var loudRun = 0
    private var speechStarted = false
    private var lastVoice = Date()

    static func requestPermission() async -> Bool {
        switch AVCaptureDevice.authorizationStatus(for: .audio) {
        case .authorized: return true
        case .notDetermined: return await AVCaptureDevice.requestAccess(for: .audio)
        default: return false
        }
    }

    func start(completion: @escaping (URL?) -> Void) throws {
        lock.lock()
        samples.removeAll(keepingCapacity: true)
        finished = false
        lock.unlock()
        self.completion = completion
        startedAt = Date(); noiseSum = 0; noiseCount = 0; loudRun = 0
        speechStarted = false; lastVoice = Date()

        let input = engine.inputNode
        // Format réel du micro (format: nil) ; la fréquence est lue sur les blocs reçus.
        sampleRate = input.inputFormat(forBus: 0).sampleRate
        input.installTap(onBus: 0, bufferSize: 1024, format: nil) { [weak self] buffer, _ in
            self?.sampleRate = buffer.format.sampleRate
            self?.process(buffer)
        }
        engine.prepare()
        try engine.start()
    }

    /// Arrêt manuel : garde ce qui a été dit.
    func stop() { finish(keep: true) }

    private func process(_ buffer: AVAudioPCMBuffer) {
        guard let channel = buffer.floatChannelData?[0] else { return }
        let count = Int(buffer.frameLength)
        var sum: Float = 0
        for i in 0..<count { sum += channel[i] * channel[i] }
        let rms = sqrt(sum / Float(max(count, 1)))

        lock.lock()
        samples.append(contentsOf: UnsafeBufferPointer(start: channel, count: count))
        lock.unlock()

        let level = min(1, rms * 14)
        DispatchQueue.main.async { self.onLevel?(level) }

        let elapsed = Date().timeIntervalSince(startedAt)
        if elapsed < 0.35 {  // mesure du bruit de fond
            noiseSum += rms; noiseCount += 1
            return
        }
        let floor = noiseCount > 0 ? noiseSum / Float(noiseCount) : 0.004
        let threshold = max(floor * 2.8, 0.012)
        if rms > threshold {
            loudRun += 1
            if loudRun >= 3 { speechStarted = true }
            lastVoice = Date()
        } else {
            loudRun = 0
        }

        if speechStarted && Date().timeIntervalSince(lastVoice) > 1.0 {
            finish(keep: true)          // fin de phrase
        } else if !speechStarted && elapsed > 7 {
            finish(keep: false)         // personne n'a parlé
        } else if elapsed > 25 {
            finish(keep: speechStarted) // durée maximale
        }
    }

    private func finish(keep: Bool) {
        lock.lock()
        if finished { lock.unlock(); return }
        finished = true
        let recorded = samples
        let spoke = speechStarted
        lock.unlock()

        DispatchQueue.main.async {
            self.engine.inputNode.removeTap(onBus: 0)
            self.engine.stop()
            let url = (keep && spoke) ? self.writeWAV(recorded) : nil
            let done = self.completion
            self.completion = nil
            done?(url)
        }
    }

    private func writeWAV(_ samples: [Float]) -> URL? {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("jarvis-voix.wav")
        let rate = UInt32(sampleRate)
        let dataSize = UInt32(samples.count * 2)
        var data = Data()
        data.reserveCapacity(Int(dataSize) + 44)
        func u32(_ v: UInt32) { withUnsafeBytes(of: v.littleEndian) { data.append(contentsOf: $0) } }
        func u16(_ v: UInt16) { withUnsafeBytes(of: v.littleEndian) { data.append(contentsOf: $0) } }
        data.append(contentsOf: Array("RIFF".utf8)); u32(36 + dataSize)
        data.append(contentsOf: Array("WAVE".utf8))
        data.append(contentsOf: Array("fmt ".utf8)); u32(16); u16(1); u16(1)
        u32(rate); u32(rate * 2); u16(2); u16(16)
        data.append(contentsOf: Array("data".utf8)); u32(dataSize)
        let pcm = samples.map { Int16(max(-1, min(1, $0)) * 32_767).littleEndian }
        pcm.withUnsafeBytes { data.append(contentsOf: $0) }
        do { try data.write(to: url); return url } catch { return nil }
    }
}
