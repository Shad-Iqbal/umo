import AppKit
import AVFoundation

/// Speak, then the words are typed into the app you are in.
/// Tap the shortcut to start and again to stop, or hold it while speaking and let go.
enum Dictation {
    static let maxSeconds = 300.0
    static var onChange: (Bool) -> Void = { _ in }   // recording started or stopped, for the menu bar icon
    private(set) static var busy = false              // waiting for the transcript
    private static var recorder: AVAudioRecorder?
    private static var file: URL?
    private static var started = Date()
    private static var held = false                   // the shortcut is still down since it started a recording
    private static var limit: DispatchWorkItem?
    private static var clock: Timer?

    static var recording: Bool { recorder != nil }

    /// Shortcut pressed, or the menu item chosen.
    static func press() {
        if recording { if !held { stop() } } else { start() }   // a key held down can repeat; ignore that
    }

    /// Shortcut released. Letting go after holding it stops; a quick tap keeps listening.
    static func release() {
        guard held else { return }
        held = false
        if recording, Date().timeIntervalSince(started) > 0.6 { stop() }
    }

    private static func start() {
        guard !busy else { return }
        switch AVCaptureDevice.authorizationStatus(for: .audio) {
        case .authorized: break
        case .notDetermined:
            AVCaptureDevice.requestAccess(for: .audio) { ok in DispatchQueue.main.async { if ok { start() } } }
            return
        default: Permissions.askMicrophone(); return
        }
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("umo-\(UUID().uuidString).wav")
        let format: [String: Any] = [AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: 16_000, AVNumberOfChannelsKey: 1,
                                     AVLinearPCMBitDepthKey: 16, AVLinearPCMIsFloatKey: false, AVLinearPCMIsBigEndianKey: false]
        guard let r = try? AVAudioRecorder(url: url, settings: format), r.record() else {
            Toast.show("Couldn't start the microphone", symbol: "exclamationmark.triangle.fill", seconds: 4)
            return
        }
        recorder = r; file = url; started = Date(); held = true
        let work = DispatchWorkItem { stop() }
        limit = work
        DispatchQueue.main.asyncAfter(deadline: .now() + maxSeconds, execute: work)
        onChange(true)
        HotKeys.catchEscape(true)
        Toast.show(listening(), symbol: "mic.fill", seconds: maxSeconds + 1)
        clock = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { _ in Toast.update(listening()) }
    }

    /// "0:07", "1:05".
    static func timeLabel(_ seconds: Double) -> String { String(format: "%d:%02d", Int(seconds) / 60, Int(seconds) % 60) }

    private static func listening() -> String { "Listening \(timeLabel(Date().timeIntervalSince(started)))  ·  esc to cancel" }

    /// Stops the recorder and hands back the recording and its length.
    private static func end() -> (url: URL, seconds: Double)? {
        guard let r = recorder, let url = file else { return nil }
        let seconds = r.currentTime
        r.stop()
        recorder = nil; file = nil; held = false
        limit?.cancel(); clock?.invalidate(); clock = nil
        HotKeys.catchEscape(false)
        onChange(false)
        return (url, seconds)
    }

    /// Esc while listening: throw the recording away, send nothing.
    static func cancel() {
        guard let take = end() else { return }
        try? FileManager.default.removeItem(at: take.url)
        Toast.show("Cancelled", symbol: "xmark.circle.fill")
    }

    private static func stop() {
        guard let (url, seconds) = end() else { return }
        guard seconds > 0.5 else {
            try? FileManager.default.removeItem(at: url)
            Toast.show("Too short", symbol: "exclamationmark.triangle.fill")
            return
        }
        busy = true
        let engine = Prefs.engine(.dictate)
        Toast.show("Transcribing…", symbol: "waveform", seconds: 90)
        DispatchQueue.global().async {
            let result = Result { try transcribe(Data(contentsOf: url), engine) }
            try? FileManager.default.removeItem(at: url)
            DispatchQueue.main.async {
                busy = false
                switch result {
                case .success(let text) where !text.isEmpty:
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(text, forType: .string)   // also lands in clipboard history
                    Toast.show(text, symbol: "checkmark.circle.fill")
                    Paster.paste()
                case .success: Toast.show("No speech heard", symbol: "exclamationmark.triangle.fill")
                case .failure(let e): Toast.show(e.localizedDescription, symbol: "exclamationmark.triangle.fill", seconds: 6, action: AppDelegate.showSettings)
                }
            }
        }
    }

    static let prompt = """
        Transcribe this recording exactly as spoken. The speaker may use English, Bangla or both: write Bangla in Bangla script \
        and English in Latin script. Add normal punctuation and no timestamps. Output only the transcript, or nothing if there is no speech.
        """

    /// A WAV recording to text. Runs on a background thread.
    static func transcribe(_ wav: Data, _ engine: Engine) throws -> String {
        guard loud(wav) else { return "" }   // speech models invent words for silence
        let timeout = 10 + Double(wav.count) / 32_000 / 10   // a stalled reply moves on to the next key; 5 minutes of speech gets 40 s
        return engine == .groq ? try groq(wav, timeout) : try OCR.gemini(wav, mime: "audio/wav", prompt: prompt, timeout: timeout)
    }

    /// True when some 50 ms stretch of a 16 kHz, 16-bit mono WAV is louder than about -45 dBFS, so it may hold speech.
    static func loud(_ wav: Data) -> Bool {
        var at = 12   // skip "RIFF", size, "WAVE", then walk the chunks to "data"
        while at + 8 <= wav.count {
            let id = String(decoding: wav[at..<at + 4], as: UTF8.self)
            let size = wav[at + 4..<at + 8].enumerated().reduce(0) { $0 | Int($1.element) << (8 * $1.offset) }
            at += 8
            guard id != "data" else { break }
            at += size + size % 2
        }
        let samples = wav[min(at, wav.count)...].withUnsafeBytes { Array($0.bindMemory(to: Int16.self)) }
        return stride(from: 0, to: samples.count, by: 800).contains { start in
            let window = samples[start..<min(start + 800, samples.count)]
            let power = window.reduce(0.0) { $0 + Double($1) * Double($1) } / Double(window.count)
            return power.squareRoot() > 180
        }
    }

    /// Groq's Whisper endpoint (the OpenAI audio API). It finds the language by itself.
    private static func groq(_ wav: Data, _ timeout: Double) throws -> String {
        try OCR.cloud(.groq) { model, key in
            let boundary = "umo-\(UUID().uuidString)"
            var body = Data()
            func part(_ head: String, _ data: Data) {
                body.append(Data("--\(boundary)\r\nContent-Disposition: form-data; \(head)\r\n\r\n".utf8)); body.append(data); body.append(Data("\r\n".utf8))
            }
            part("name=\"model\"", Data(model.utf8))
            part("name=\"response_format\"", Data("json".utf8))
            part("name=\"prompt\"", Data("আমি বাংলা আর English দুটোই বলি।".utf8))   // without it, Bangla can come back in Hindi script
            part("name=\"file\"; filename=\"speech.wav\"\r\nContent-Type: audio/wav", wav)
            body.append(Data("--\(boundary)--\r\n".utf8))
            var req = URLRequest(url: URL(string: "https://api.groq.com/openai/v1/audio/transcriptions")!)
            req.httpMethod = "POST"
            req.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
            req.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")
            req.httpBody = body
            return try OCR.call(.groq, req, timeout: timeout)["text"] as? String ?? ""
        }
    }

    /// Settings' Test button for Groq: the key works and lists the first model.
    static func checkGroq() throws -> String {
        try OCR.cloud(.groq) { model, key in
            var req = URLRequest(url: URL(string: "https://api.groq.com/openai/v1/models")!)
            req.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
            let ids = (try OCR.call(.groq, req)["data"] as? [[String: Any]] ?? []).compactMap { $0["id"] as? String }
            guard ids.contains(model) else { throw OCR.Failure("Groq has no model named \(model)") }
            return "umo"
        }
    }
}
