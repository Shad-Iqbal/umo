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
    private static var live: Live?                    // Scribe hearing the recording as it is made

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
        guard let r = try? AVAudioRecorder(url: url, settings: format), ({ r.isMeteringEnabled = true; return r.record() })() else {
            Toast.show("Couldn't start the microphone", symbol: "exclamationmark.triangle.fill", seconds: 4)
            return
        }
        recorder = r; file = url; started = Date(); held = true
        if Prefs.engine(.dictate) == .scribe { live = Live(languages: Prefs.languages, read: Live.tail(url)) }
        let work = DispatchWorkItem { stop() }
        limit = work
        DispatchQueue.main.asyncAfter(deadline: .now() + maxSeconds, execute: work)
        onChange(true)
        HotKeys.catchEscape(true)
        Toast.dismiss()
        Bars.show { r.updateMeters(); return r.averagePower(forChannel: 0) }
    }

    /// Stops the recorder and hands back the recording and its length.
    private static func end() -> (url: URL, seconds: Double)? {
        guard let r = recorder, let url = file else { return nil }
        let seconds = r.currentTime
        r.stop()
        recorder = nil; file = nil; held = false
        limit?.cancel()
        HotKeys.catchEscape(false)
        onChange(false)
        return (url, seconds)
    }

    /// Esc while listening: throw the recording away, send nothing.
    static func cancel() {
        guard let take = end() else { return }
        live?.cancel(); live = nil
        try? FileManager.default.removeItem(at: take.url)
        Bars.hide()   // the bars going away is the answer; no words
    }

    private static func stop() {
        guard let (url, seconds) = end() else { return }
        let live = Dictation.live
        Dictation.live = nil
        guard seconds > 0.5 else {
            live?.cancel()
            try? FileManager.default.removeItem(at: url)
            Bars.hide()
            return
        }
        busy = true
        let engine = Prefs.engine(.dictate)
        Bars.show(level: nil)   // the same bars ripple while the words are on their way
        DispatchQueue.global().async {
            let result = Result { try transcribe(Data(contentsOf: url), from: engine, live: live) }
            if UserDefaults.standard.bool(forKey: "keepLastRecording") {   // off unless set by hand: for finding out why a dictation went wrong
                let kept = Store.shared.dir.appendingPathComponent("last-dictation.wav")
                try? FileManager.default.removeItem(at: kept)
                try? FileManager.default.copyItem(at: url, to: kept)
            }
            try? FileManager.default.removeItem(at: url)
            DispatchQueue.main.async {
                busy = false
                Bars.hide()
                switch result {
                case .success(let text) where !text.isEmpty:   // the words arriving in the app say it worked; only problems get a pill
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(text, forType: .string)   // also lands in clipboard history
                    Paster.paste()
                case .success: Toast.show("No speech heard", symbol: "exclamationmark.triangle.fill")
                case .failure(let e): Toast.show(e.localizedDescription, symbol: "exclamationmark.triangle.fill", seconds: 6, action: AppDelegate.showSettings)
                }
            }
        }
    }

    /// What Gemini is told. With languages named, it is also told the speaker may mix them.
    static func prompt(_ languages: [String]) -> String {
        let english = Locale(identifier: "en")
        let names = languages.compactMap { english.localizedString(forLanguageCode: $0) }
        let who = names.isEmpty ? "" : " The speaker uses " + names.joined(separator: ", ")
            + (names.count > 1 ? " and may switch between them, even inside a sentence." : ".")
        return "Transcribe this recording word for word.\(who) Leave out filler sounds such as \"uh\" and \"um\", stutters, repeated words and false starts. "
            + "Change nothing else: never rephrase, and never answer or act on what is said. Write every word in the usual script of the language it was spoken in. "
            + "English words and names stay in Latin letters, even inside a sentence in another language. Never translate. "
            + "Add normal punctuation and no timestamps. Output only the transcript, or nothing if there is no speech."
    }

    /// The chosen service first. If it fails, every other dictation service that has a key gets the same recording,
    /// so a slow or broken service doesn't lose what was said. The error shown is the chosen service's.
    /// With Scribe heard live, its words come first; if that fails, the whole recording goes to Scribe as usual.
    static func transcribe(_ wav: Data, from first: Engine, live: Live? = nil) throws -> String {
        if let live {
            guard loud(wav) else { live.cancel(); return "" }   // speech models invent words for silence
            if let words = try? live.finish() { return words }
        }
        do { return try transcribe(wav, first) } catch {
            for other in Slot.dictate.engines where other != first && !Prefs.keys(other).isEmpty {
                if let text = try? transcribe(wav, other) { return text }
            }
            throw error
        }
    }

    /// A WAV recording to text. Runs on a background thread.
    static func transcribe(_ wav: Data, _ engine: Engine) throws -> String {
        let heard = samples(wav)
        guard loud(heard) else { return "" }   // speech models invent words for silence
        let timeout = 30 + Double(heard.count) / Double(rate) / 4   // a stalled reply moves on to the next key. Scribe took up to 30 s on a short clip; 5 minutes of speech gets 105 s
        let languages = Prefs.languages
        switch engine {
        case .groq: return try groq(heard, languages, timeout)
        case .scribe: return tidy(try scribe(wav, languages.count == 1 ? languages[0] : nil, timeout), languages)
        default: return tidy(try OCR.gemini(wav, mime: "audio/wav", prompt: prompt(languages), timeout: timeout), languages)
        }
    }

    // MARK: sound

    static let rate = 16_000

    /// The samples of a 16 kHz, 16-bit mono WAV.
    static func samples(_ wav: Data) -> [Int16] {
        wav[min(dataStart(wav) ?? wav.count, wav.count)...].withUnsafeBytes { Array($0.bindMemory(to: Int16.self)) }
    }

    /// Where the samples of a WAV begin, or nil if the header isn't all there.
    static func dataStart(_ wav: Data) -> Int? {
        var at = wav.startIndex + 12   // skip "RIFF", size, "WAVE", then walk the chunks to "data"
        while at + 8 <= wav.endIndex {
            let id = String(decoding: wav[at..<at + 4], as: UTF8.self)
            let size = wav[at + 4..<at + 8].enumerated().reduce(0) { $0 | Int($1.element) << (8 * $1.offset) }
            at += 8
            if id == "data" { return at - wav.startIndex }
            at += size + size % 2
        }
        return nil
    }

    /// A WAV file holding these samples.
    static func wav(_ samples: ArraySlice<Int16>) -> Data {
        func le<T: FixedWidthInteger>(_ v: T) -> Data { withUnsafeBytes(of: v.littleEndian) { Data($0) } }
        let bytes = UInt32(samples.count * 2)
        var d = Data("RIFF".utf8) + le(36 + bytes) + Data("WAVEfmt ".utf8) + le(UInt32(16)) + le(UInt16(1)) + le(UInt16(1))
        d += le(UInt32(rate)) + le(UInt32(rate * 2)) + le(UInt16(2)) + le(UInt16(16)) + Data("data".utf8) + le(bytes)
        samples.withUnsafeBytes { d.append(contentsOf: $0) }
        return d
    }

    /// How loud each 50 ms of the recording is (RMS).
    private static func loudness(_ samples: [Int16]) -> [Double] {
        stride(from: 0, to: samples.count, by: rate / 20).map { start in
            let window = samples[start..<min(start + rate / 20, samples.count)]
            return (window.reduce(0.0) { $0 + Double($1) * Double($1) } / Double(window.count)).squareRoot()
        }
    }

    /// True when some 50 ms stretch is louder than about -45 dBFS, so the recording may hold speech.
    static func loud(_ samples: [Int16]) -> Bool { loudness(samples).contains { $0 > 180 } }
    static func loud(_ wav: Data) -> Bool { loud(samples(wav)) }

    /// Cuts a recording at its pauses, so each stretch can be heard in its own language.
    /// A stretch shorter than `shortest` seconds joins the next one, and there are never more than `most`.
    static func pieces(_ samples: [Int16], pause: Double = 0.4, shortest: Double = 2.5, most: Int = 8) -> [Range<Int>] {
        let levels = loudness(samples), window = rate / 20
        guard !levels.isEmpty else { return [] }
        let quiet = max(100, levels.sorted()[levels.count * 9 / 10] * 0.08)
        var cuts: [Int] = [], run = 0
        for (i, level) in levels.enumerated() {
            if level < quiet { run += 1; continue }
            if run >= Int(pause * 20), i > run { cuts.append((i - run / 2) * window) }   // the middle of the pause; not the silence before the first word
            run = 0
        }
        let least = max(Int(shortest * Double(rate)), samples.count / most)
        var out: [Range<Int>] = [], start = 0
        for cut in cuts where cut - start >= least { out.append(start..<cut); start = cut }
        if samples.count - start < least, let last = out.popLast() { out.append(last.lowerBound..<samples.count) } else { out.append(start..<samples.count) }
        return out
    }

    // MARK: ElevenLabs Scribe

    /// Scribe hears a switch between languages inside one request, so the whole recording goes at once.
    /// (Cut into pieces sent together it was slower: the answer waits for the slowest piece, and Scribe's
    /// time per request swings from 7 to 30 seconds.) It is only told the language when exactly one is set.
    private static func scribe(_ wav: Data, _ language: String?, _ timeout: Double) throws -> String {
        try OCR.cloud(.scribe) { model, key in
            var fields = ["model_id": model, "tag_audio_events": "false", "no_verbatim": "true"]   // no "(laughs)"; no "uh", stutters or false starts
            if let language { fields["language_code"] = language }
            let json = try OCR.call(.scribe, upload("https://api.elevenlabs.io/v1/speech-to-text", fields, wav, auth: ("xi-api-key", key)), timeout: timeout)
            return json["text"] as? String ?? ""
        }
    }

    /// Settings' Test button for Scribe: a moment of silence goes through, so the key and the model are both checked.
    static func checkScribe() throws -> String {
        _ = try OCR.cloud(.scribe) { model, key in
            let silence = wav([Int16](repeating: 0, count: rate / 2)[...])
            let json = try OCR.call(.scribe, upload("https://api.elevenlabs.io/v1/speech-to-text", ["model_id": model], silence, auth: ("xi-api-key", key)))
            return json["text"] as? String ?? ""
        }
        return "umo"
    }

    /// A multipart POST carrying these fields and one WAV file.
    private static func upload(_ url: String, _ fields: [String: String], _ wav: Data, auth: (String, String)) -> URLRequest {
        let boundary = "umo-\(UUID().uuidString)"
        var body = Data()
        func part(_ head: String, _ data: Data) {
            body.append(Data("--\(boundary)\r\nContent-Disposition: form-data; \(head)\r\n\r\n".utf8)); body.append(data); body.append(Data("\r\n".utf8))
        }
        for (name, value) in fields.sorted(by: { $0.key < $1.key }) { part("name=\"\(name)\"", Data(value.utf8)) }
        part("name=\"file\"; filename=\"speech.wav\"\r\nContent-Type: audio/wav", wav)
        body.append(Data("--\(boundary)--\r\n".utf8))
        var req = URLRequest(url: URL(string: url)!)
        req.httpMethod = "POST"
        req.setValue(auth.1, forHTTPHeaderField: auth.0)
        req.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")
        req.httpBody = body
        return req
    }

    // MARK: Groq Whisper

    /// Whisper names the language it heard ("english", "bengali"). Settings holds codes ("en", "bn").
    static func code(for heard: String) -> String {
        let name = heard.lowercased()
        if name == "bengali" { return "bn" }   // Apple's name for it is Bangla
        let english = Locale(identifier: "en")
        return Locale.LanguageCode.isoLanguageCodes.map(\.identifier)
            .first { $0.count == 2 && english.localizedString(forLanguageCode: $0)?.lowercased() == name } ?? name
    }

    /// Whisper settles on one language for a whole request: given speech that switches, it drops, translates or
    /// garbles the other language. So when more than one language is set, every stretch between pauses is sent on its own.
    private static func groq(_ samples: [Int16], _ languages: [String], _ timeout: Double) throws -> String {
        if languages.count < 2 { return try whisper(wav(samples[...]), language: languages.first, timeout).text }
        let parts = pieces(samples)
        var texts = [Result<String, Error>](repeating: .success(""), count: parts.count)
        let lock = NSLock()
        DispatchQueue.concurrentPerform(iterations: parts.count) { i in
            let text = Result { try hear(wav(samples[parts[i]]), languages, timeout) }
            lock.lock(); texts[i] = text; lock.unlock()
        }
        return try texts.map { try $0.get() }.filter { !$0.isEmpty }.joined(separator: " ")
    }

    /// One stretch of speech, in whichever of the set languages it is.
    private static func hear(_ piece: Data, _ languages: [String], _ timeout: Double) throws -> String {
        let first = try whisper(piece, language: nil, timeout)
        if languages.contains(code(for: first.language)) { return first.text }
        // Heard as a language that isn't set, nearly always a close relative (Bangla taken for Hindi comes back in
        // Hindi script). English is rarely mistaken, so ask again in the first set language that isn't English.
        return try whisper(piece, language: languages.first { $0 != "en" } ?? languages[0], timeout).text
    }

    /// One request to Groq's Whisper endpoint (the OpenAI audio API). With no language given it finds one, and says which.
    private static func whisper(_ wav: Data, language: String?, _ timeout: Double) throws -> (language: String, text: String) {
        var heard = ""
        let text = try OCR.cloud(.groq) { model, key in
            var fields = ["model": model, "response_format": "verbose_json"]
            if let language { fields["language"] = language }
            let req = upload("https://api.groq.com/openai/v1/audio/transcriptions", fields, wav, auth: ("Authorization", "Bearer \(key)"))
            let json = try OCR.call(.groq, req, timeout: timeout)
            heard = json["language"] as? String ?? ""
            return json["text"] as? String ?? ""
        }
        return (heard, tidy(text, [code(for: heard)]))
    }

    /// Takes out the "uh"s and cut-off words a service left in: Whisper has no clean-up of its own, and Scribe and Gemini miss a few.
    /// Only sounds that aren't a word in any language go; "um" is a word in German and Portuguese, so it needs English without them.
    /// Repeated words stay, because "had had" and "that that" are real. "UH", "UM" and "uh-oh" stay too.
    /// A cut-off word goes when the next word starts with it: "tempera- temperature". Joined by the hyphen it needs four letters, so "re-read" stays.
    static func tidy(_ text: String, _ languages: [String]) -> String {
        let um = languages.contains("en") && !languages.contains("de") && !languages.contains("pt")
        let sounds = "[Uu]h+m*|[Uu]mm+|[Ee]rm|[Hh]mm+" + (um ? "|[Uu]m" : "")
        let word = "(?<![\\p{L}\\p{M}\\p{N}'’-])(?:\(sounds))(?![\\p{L}\\p{M}\\p{N}'’-])"
        // a filler that is a sentence of its own, one that ends a sentence, and any other
        let pattern = "(?<=^|[.?!।]\\s)\(word)[.?!…]+\\s*|(?<![.?!।,\\s])[,\\s]+\(word)(?=[.?!।…])|\(word)(?:,|\\.{3}|…)?\\s*"
            + "|(?i)(?<![\\p{L}\\p{M}\\p{N}'’-])(?:([\\p{L}\\p{M}]+)-\\s+(?=\\1[\\p{L}\\p{M}])|([\\p{L}\\p{M}]{4,})-(?=\\2[\\p{L}\\p{M}]))"
        var out = text
        while let found = out.range(of: pattern, options: .regularExpression) {
            let opened = out[found].contains { $0.isUppercase }   // "Um, so I think" -> "So I think"
            let rest = out[found.upperBound...]
            out = out[..<found.lowerBound] + (opened ? rest.prefix(1).uppercased() + rest.dropFirst() : String(rest))
        }
        return out.trimmingCharacters(in: .whitespacesAndNewlines)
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

/// The only sign on screen that umo is listening: a small capsule of five bars that move with your voice.
/// The same bars ripple while the words are being transcribed. No text, no clock, and it never takes a click.
enum Bars {
    private static let count = 5, barWidth: CGFloat = 3, gap: CGFloat = 3, low: CGFloat = 3, high: CGFloat = 14
    private static let size = NSSize(width: 46, height: 24)
    private static let weights: [CGFloat] = [0.55, 0.8, 1, 0.8, 0.55]   // tallest in the middle
    private static var panel: NSPanel?
    private static var bars: [CALayer] = []
    private static var timer: Timer?
    private static var level: CGFloat = 0, tick = 0.0
    private static var source: (() -> Float)?

    /// `level` gives the microphone's loudness in dB while listening. Pass nil while transcribing.
    static func show(level source: (() -> Float)?) {
        Bars.source = source
        if panel == nil { build() }
        guard timer == nil else { return }
        timer = Timer.scheduledTimer(withTimeInterval: 1.0 / 15, repeats: true) { _ in step() }
        step()
    }

    static func hide() {
        timer?.invalidate(); timer = nil
        panel?.orderOut(nil); panel = nil
        bars = []; source = nil; level = 0
    }

    /// 0…1 from a meter reading: silence in a quiet room is about -50 dB, close speech about -15 dB.
    static func loudness(_ dB: Float) -> CGFloat { CGFloat(max(0, min(1, (dB + 48) / 34))) }

    private static func build() {
        let fx = NSVisualEffectView(frame: NSRect(origin: .zero, size: size))
        fx.material = .hudWindow; fx.state = .active; fx.blendingMode = .behindWindow
        fx.wantsLayer = true; fx.layer?.cornerRadius = size.height / 2; fx.layer?.masksToBounds = true
        let host = NSView(frame: fx.bounds)
        host.wantsLayer = true
        fx.addSubview(host)
        bars = (0..<count).map { _ in
            let bar = CALayer()
            bar.cornerRadius = barWidth / 2
            host.layer?.addSublayer(bar)
            return bar
        }
        let p = NSPanel(contentRect: fx.frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        p.isOpaque = false; p.backgroundColor = .clear; p.hasShadow = true; p.level = .statusBar
        p.ignoresMouseEvents = true
        p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        p.contentView = fx
        let screen = (NSScreen.screens.first { $0.frame.contains(NSEvent.mouseLocation) } ?? NSScreen.main)?.visibleFrame ?? .zero
        p.setFrameOrigin(NSPoint(x: screen.midX - size.width / 2, y: screen.minY + 20))   // low, clear of what is being typed into
        p.orderFrontRegardless()
        panel = p
    }

    private static func step() {
        tick += 1
        let colour = (panel?.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .aqua ? NSColor.black : NSColor.white).withAlphaComponent(0.9).cgColor
        if let source { level = max(loudness(source()), level * 0.72) }   // rise at once, fall gently
        let left = (size.width - CGFloat(count) * barWidth - CGFloat(count - 1) * gap) / 2
        CATransaction.begin()
        CATransaction.setAnimationDuration(0.09)
        for (i, bar) in bars.enumerated() {
            let amount = source == nil ? 0.32 + 0.26 * CGFloat(sin(tick * 0.42 - Double(i) * 0.9))          // transcribing: a slow ripple
                                       : level * weights[i] * (level > 0.05 ? CGFloat.random(in: 0.72...1) : 1)
            let h = low + (high - low) * max(0, min(1, amount))
            bar.backgroundColor = colour
            bar.frame = CGRect(x: left + CGFloat(i) * (barWidth + gap), y: (size.height - h) / 2, width: barWidth, height: h)
        }
        CATransaction.commit()
    }

    /// Test hook (`umo --shot out.png --bars 0.7` or `--bars work`): picture of the capsule at a fixed loudness, or rippling.
    static func debugShot(to path: String, what: String) {
        let fixed = Float(what).map { Float(-48 + 34 * $0) }
        show(level: fixed.map { dB in { dB } })
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.7) {
            if let n = panel?.windowNumber, let cg = CGWindowListCreateImage(.null, .optionIncludingWindow, CGWindowID(n), [.bestResolution]) {
                try? NSBitmapImageRep(cgImage: cg).representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: path))
            }
            NSApp.terminate(nil)
        }
    }
}
