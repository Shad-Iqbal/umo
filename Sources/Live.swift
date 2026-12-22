import Foundation

/// ElevenLabs Scribe, live: the recording streams to Scribe while you speak, so the words are ready about when you stop.
/// If anything goes wrong (no connection, an error, a slow answer), finish() throws and the caller sends the whole recording.
final class Live {
    static let model = "scribe_v3_live"   // the live model that follows a switch between languages, even mid-sentence
    private static let bytesPerSecond = Dictation.rate * 2

    private let socket: URLSessionWebSocketTask
    private let read: () -> Data          // the audio recorded since the last call: 16 kHz, 16-bit, mono
    private let queue = DispatchQueue(label: "umo.live")
    private var timer: DispatchSourceTimer?
    private var texts: [String] = []
    private var failure: String?
    private var commits = 0, committed = 0   // commits sent, committed transcripts back
    private var uncommitted = 0              // bytes sent since the last commit
    private var lastCommit = Date()

    init?(languages: [String], read: @escaping () -> Data) {
        guard let key = Prefs.keys(.scribe).first else { return nil }
        var query = ["model_id=\(Live.model)", "audio_format=pcm_16000", "commit_strategy=manual", "no_verbatim=true"]   // no "uh", stutters or false starts
        if languages.count == 1 { query.append("language_code=\(languages[0])") }
        else { query.append("multilang_mode=true"); query += languages.map { "secondary_languages=\($0)" } }   // the set languages steer the script
        var req = URLRequest(url: URL(string: "wss://api.elevenlabs.io/v1/speech-to-text/realtime?" + query.joined(separator: "&"))!)
        req.setValue(key, forHTTPHeaderField: "xi-api-key")
        socket = URLSession.shared.webSocketTask(with: req)
        self.read = read
        socket.resume()   // connecting takes a second or more; audio sent meanwhile waits in the queue
        receive()
        let t = DispatchSource.makeTimerSource(queue: queue)
        t.schedule(deadline: .now() + 0.25, repeating: 0.25)
        t.setEventHandler { [weak self] in self?.tick() }
        t.resume()
        timer = t
    }

    /// Sends what was recorded since the last tick. Every 20 seconds or so it commits at a quiet moment, so Scribe
    /// never cuts a word itself (it commits on its own after about 36 seconds).
    private func tick() {
        let audio = read()
        guard !audio.isEmpty else { return }
        let since = Date().timeIntervalSince(lastCommit)
        let quiet = Live.level(audio) < 150
        send(audio, commit: since > 30 || (since > 20 && quiet))
    }

    private func send(_ audio: Data, commit: Bool) {
        uncommitted += audio.count
        if commit { commits += 1; uncommitted = 0; lastCommit = Date() }
        let message: [String: Any] = ["message_type": "input_audio_chunk", "audio_base_64": audio.base64EncodedString(), "commit": commit, "sample_rate": Dictation.rate]
        guard let json = try? JSONSerialization.data(withJSONObject: message) else { return }
        socket.send(.string(String(decoding: json, as: UTF8.self))) { [weak self] error in
            if let error { self?.queue.async { self?.failure = self?.failure ?? error.localizedDescription } }
        }
    }

    private func receive() {
        socket.receive { [weak self] result in
            guard let self else { return }
            self.queue.async {
                switch result {
                case .success(.string(let text)): self.handle(text); self.receive()
                case .success: self.receive()
                case .failure(let error): self.failure = self.failure ?? error.localizedDescription   // closed
                }
            }
        }
    }

    private func handle(_ text: String) {
        guard let json = (try? JSONSerialization.jsonObject(with: Data(text.utf8))) as? [String: Any],
              let type = json["message_type"] as? String else { return }
        switch type {
        case "session_started", "partial_transcript", "warning": break
        case "committed_transcript":
            committed += 1
            if let words = (json["text"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines), !words.isEmpty { texts.append(words) }
        default:   // every other message is an error: auth_error, quota_exceeded, rate_limited, transcriber_error…
            failure = failure ?? "\(Engine.scribe.name): \(json["error"] as? String ?? type)"
        }
    }

    /// Recording stopped: send the rest, ask for the last words and wait for them.
    func finish(timeout: Double = 8) throws -> String {
        queue.sync {
            timer?.cancel()
            let rest = read()
            if uncommitted + rest.count > Live.bytesPerSecond * 3 / 10 { send(rest, commit: true) }   // under 0.3 s is the tail of a pause
        }
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            let (done, problem, words) = queue.sync { (committed >= commits, failure, texts) }
            if let problem { close(); throw OCR.Failure(problem) }
            if done { close(); return Dictation.tidy(words.joined(separator: " "), Prefs.languages) }
            Thread.sleep(forTimeInterval: 0.05)
        }
        close()
        throw OCR.Failure("\(Engine.scribe.name) took too long to answer", timedOut: true)
    }

    /// Esc: drop the connection, send nothing more.
    func cancel() { queue.sync { timer?.cancel() }; close() }

    private func close() { socket.cancel(with: .normalClosure, reason: nil) }

    /// How loud a stretch of 16-bit samples is (RMS).
    static func level(_ pcm: Data) -> Double {
        let samples = pcm.withUnsafeBytes { Array($0.bindMemory(to: Int16.self)) }
        guard !samples.isEmpty else { return 0 }
        return (samples.reduce(0.0) { $0 + Double($1) * Double($1) } / Double(samples.count)).squareRoot()
    }

    /// Reads a WAV file while the recorder is still writing it: each call returns the samples added since the last.
    static func tail(_ url: URL) -> () -> Data {
        var handle: FileHandle?, buffer = Data(), start: Int?
        return {
            if handle == nil { handle = try? FileHandle(forReadingFrom: url) }
            guard let handle else { return Data() }
            buffer += handle.readDataToEndOfFile()   // the read position stays put, so the next call gets only what is new
            if start == nil {
                guard let at = Dictation.dataStart(buffer) else { return Data() }   // the header isn't all there yet
                start = at
                buffer = buffer.subdata(in: at..<buffer.count)
            }
            let whole = buffer.count & ~1   // whole samples only; an odd byte waits for its other half
            defer { buffer = buffer.subdata(in: whole..<buffer.count) }
            return buffer.subdata(in: 0..<whole)
        }
    }

    /// For testing without a microphone: hands out a recording a quarter second at a time, as if it were being spoken.
    static func playing(_ wav: Data) -> () -> Data {
        var at = Dictation.dataStart(wav) ?? wav.count
        let step = bytesPerSecond / 4
        var next = Date()
        return {
            guard Date() >= next, at < wav.count else { return Data() }
            next = next.addingTimeInterval(0.25)
            let end = min(at + step, wav.count)
            defer { at = end }
            return wav.subdata(in: at..<end)
        }
    }
}
