import AppKit
import Vision

enum Engine: String, CaseIterable {
    case apple, gemini, llama, groq, scribe
    var name: String { ["apple": "On-device", "gemini": "Gemini", "llama": "LlamaParse", "groq": "Groq Whisper", "scribe": "ElevenLabs Scribe"][rawValue]! }
    static let ocr: [Engine] = [.apple, .gemini, .llama]   // the engines that read pictures

    /// Where a new API key for this service comes from.
    var keyPage: URL? {
        URL(string: ["gemini": "https://aistudio.google.com/apikey", "llama": "https://cloud.llamaindex.ai/api-key", "groq": "https://console.groq.com/keys",
                          "scribe": "https://elevenlabs.io/app/settings/api-keys"][rawValue] ?? "")
    }
}

/// Select a screen region, read its text, put it on the clipboard.
enum OCR {
    static var busy = false

    static func run(_ slot: Slot) {
        guard !busy else { return }
        guard Permissions.screen else { Permissions.askScreen(); return }
        busy = true
        let engine = Prefs.engine(slot)
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("umo-\(UUID().uuidString).png")
        let shot = Process()
        shot.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
        shot.arguments = ["-i", "-x", "-t", "png", file.path]   // -i region select, -x no sound
        shot.terminationHandler = { _ in
            defer { try? FileManager.default.removeItem(at: file) }
            guard let png = try? Data(contentsOf: file) else { busy = false; return }   // Esc pressed
            if engine != .apple { DispatchQueue.main.async { Toast.show("Reading…", symbol: "text.viewfinder", seconds: 60) } }
            let result = Result { try read(png, engine) }
            DispatchQueue.main.async {
                busy = false
                switch result {
                case .success(let text) where !text.isEmpty:
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(text, forType: .string)   // the clipboard watcher adds it to history
                    Toast.show(text, symbol: "checkmark.circle.fill")
                case .success: Toast.show("No text found", symbol: "exclamationmark.triangle.fill")
                case .failure(let e): Toast.show(e.localizedDescription, symbol: "exclamationmark.triangle.fill", seconds: 6, action: AppDelegate.showSettings)
                }
            }
        }
        do { try shot.run() } catch { busy = false; Toast.show(error.localizedDescription, symbol: "exclamationmark.triangle.fill", seconds: 5) }
    }

    static func read(_ png: Data, _ engine: Engine) throws -> String {
        switch engine {
        case .apple: return try vision(png)
        case .gemini: return try gemini(png)
        case .llama: return try llama(png)
        case .groq, .scribe: throw Failure("\(engine.name) reads speech, not pictures")
        }
    }

    // MARK: engines

    /// Apple Vision, on this Mac. No Bangla.
    private static func vision(_ png: Data) throws -> String {
        let req = VNRecognizeTextRequest()
        req.recognitionLevel = .accurate
        req.recognitionLanguages = ["en-US"]
        req.usesLanguageCorrection = true
        try VNImageRequestHandler(data: png).perform([req])
        return (req.results ?? []).compactMap { $0.topCandidates(1).first?.string }.joined(separator: "\n")
    }

    static let prompt = "Transcribe all text in this image exactly as written, keeping line breaks. Output only the text."

    private static func gemini(_ png: Data) throws -> String { try gemini(png, mime: "image/png", prompt: prompt) }

    /// Sends one file (a picture or a recording) and an instruction to Gemini.
    static func gemini(_ file: Data, mime: String, prompt: String, timeout: Double = 20) throws -> String {
        let body: [String: Any] = [
            "contents": [["parts": [["inline_data": ["mime_type": mime, "data": file.base64EncodedString()]], ["text": prompt]] as [[String: Any]]]],
            "generationConfig": ["temperature": 0],
        ]
        return try cloud(.gemini) { model, key in
            var req = URLRequest(url: URL(string: "https://generativelanguage.googleapis.com/v1beta/models/\(model):generateContent")!)
            req.httpMethod = "POST"
            req.setValue(key, forHTTPHeaderField: "x-goog-api-key")
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
            req.httpBody = try JSONSerialization.data(withJSONObject: body)
            let json = try call(.gemini, req, timeout: timeout)
            let parts = ((json["candidates"] as? [[String: Any]])?.first?["content"] as? [String: Any])?["parts"] as? [[String: Any]]
            return parts?.compactMap { $0["text"] as? String }.joined() ?? ""
        }
    }

    /// LlamaParse (LlamaCloud): upload the picture as a parse job, then ask for the result until it is ready.
    /// The "model" here is the tier. On the test pictures "agentic" was exact, "cost_effective" read Bangla
    /// but garbled small code, and "fast" could not read Bangla at all.
    private static func llama(_ png: Data) throws -> String {
        let api = "https://api.cloud.llamaindex.ai/api/v2/parse"
        return try cloud(.llama) { tier, key in
            let boundary = "umo-\(UUID().uuidString)"
            var body = Data()
            func part(_ head: String, _ data: Data) {
                body.append(Data("--\(boundary)\r\nContent-Disposition: form-data; \(head)\r\n\r\n".utf8)); body.append(data); body.append(Data("\r\n".utf8))
            }
            part("name=\"configuration\"", try JSONSerialization.data(withJSONObject: ["tier": tier, "version": "latest"]))
            part("name=\"file\"; filename=\"screen.png\"\r\nContent-Type: image/png", png)
            body.append(Data("--\(boundary)--\r\n".utf8))
            var upload = URLRequest(url: URL(string: api + "/upload")!)
            upload.httpMethod = "POST"
            upload.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
            upload.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")
            upload.httpBody = body
            guard let id = try call(.llama, upload)["id"] as? String else { throw Failure("LlamaParse gave no job id") }

            var result = URLRequest(url: URL(string: api + "/\(id)?expand=text")!)
            result.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
            for _ in 0..<60 {   // up to 30 s
                Thread.sleep(forTimeInterval: 0.5)
                let json = try call(.llama, result)
                let job = json["job"] as? [String: Any] ?? [:]
                switch job["status"] as? String ?? "" {
                case "COMPLETED":
                    let pages = (json["text"] as? [String: Any])?["pages"] as? [[String: Any]] ?? []
                    return pages.compactMap { $0["text"] as? String }.joined(separator: "\n")
                        .replacingOccurrences(of: #"\n{2,}"#, with: "\n", options: .regularExpression)   // it puts a blank line between screen lines
                case "PENDING", "RUNNING": continue
                case let other: throw Failure("LlamaParse \(other.lowercased()): \(job["error_message"] as? String ?? "")")
                }
            }
            throw Failure("LlamaParse took too long")
        }
    }

    /// Tries every model (or tier) with every key until one answers. The error shown is the last one seen.
    static func cloud(_ engine: Engine, attempt: (String, String) throws -> String) throws -> String {
        let keys = Prefs.keys(engine), models = Prefs.models(engine)
        guard !keys.isEmpty else { throw Failure("Add a \(engine.name) key in Settings") }
        var last: Error = Failure("\(engine.name) did not answer")
        for model in models {
            for key in keys {
                do { return try attempt(model, key).trimmingCharacters(in: .whitespacesAndNewlines) } catch {
                    if (error as? Failure)?.timedOut == true { throw error }   // the service is slow, not the key: another try waits as long again
                    last = error
                }
            }
        }
        throw last
    }

    /// One request. Returns the JSON reply, or throws the provider's own message.
    static func call(_ engine: Engine, _ request: URLRequest, timeout: Double = 20) throws -> [String: Any] {
        var req = request
        req.timeoutInterval = timeout
        let done = DispatchSemaphore(value: 0)
        var out: (Data, Int, Error?) = (Data(), 0, nil)
        URLSession.shared.dataTask(with: req) { d, r, e in
            out = (d ?? Data(), (r as? HTTPURLResponse)?.statusCode ?? 0, e); done.signal()
        }.resume()
        done.wait()   // callers are on a background thread
        if let error = out.2 {
            if (error as? URLError)?.code == .timedOut { throw Failure("\(engine.name) took too long to answer", timedOut: true) }
            throw Failure(error.localizedDescription)
        }
        let json = (try? JSONSerialization.jsonObject(with: out.0)) as? [String: Any] ?? [:]
        guard (200..<300).contains(out.1) else {
            let said = (json["error"] as? [String: Any])?["message"] as? String ?? json["detail"] as? String
                ?? (json["detail"] as? [String: Any])?["message"] as? String ?? json["message"] as? String ?? ""
            throw Failure("\(engine.name) \(out.1): \(said)".trimmingCharacters(in: CharacterSet(charactersIn: ": ")))
        }
        return json
    }

    struct Failure: LocalizedError {
        let errorDescription: String?
        var timedOut = false
        init(_ m: String, timedOut: Bool = false) { errorDescription = m; self.timedOut = timedOut }
    }
}

/// Small pill at the bottom of the screen that says what happened.
/// With an `action` it shows a chevron and can be clicked, so a problem leads to where it is fixed.
enum Toast {
    private static var panel: NSPanel?
    private static var hide: DispatchWorkItem?
    private static var action: (() -> Void)?

    private final class Pill: NSVisualEffectView {
        override func mouseDown(with event: NSEvent) { Toast.clicked() }
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    }

    static func show(_ text: String, symbol: String, seconds: Double = 1.6, action: (() -> Void)? = nil) {
        dismiss()
        Toast.action = action
        let icon = NSImageView(image: NSImage(systemSymbolName: symbol, accessibilityDescription: nil) ?? NSImage())
        icon.symbolConfiguration = .init(pointSize: 15, weight: .medium)
        icon.contentTintColor = symbol.hasPrefix("checkmark") ? .systemGreen : symbol.hasPrefix("exclamation") ? .systemOrange : .secondaryLabelColor
        let line = text.split(whereSeparator: \.isNewline).first.map(String.init) ?? text
        let label = NSTextField(labelWithString: line)
        label.font = .systemFont(ofSize: 13, weight: .medium)
        label.lineBreakMode = .byTruncatingTail
        label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        let stack = NSStackView(views: [icon, label])
        if action != nil {
            let go = NSImageView(image: NSImage(systemSymbolName: "chevron.right", accessibilityDescription: "Open") ?? NSImage())
            go.symbolConfiguration = .init(pointSize: 11, weight: .semibold)
            go.contentTintColor = .tertiaryLabelColor
            stack.addArrangedSubview(go)
        }
        stack.spacing = 8
        stack.edgeInsets = NSEdgeInsets(top: 10, left: 14, bottom: 10, right: 16)
        stack.widthAnchor.constraint(lessThanOrEqualToConstant: 460).isActive = true

        let fx = Pill()
        fx.material = .hudWindow; fx.state = .active; fx.blendingMode = .behindWindow
        fx.wantsLayer = true; fx.layer?.cornerRadius = 12; fx.layer?.masksToBounds = true
        fx.addSubview(stack)
        stack.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([stack.leadingAnchor.constraint(equalTo: fx.leadingAnchor), stack.trailingAnchor.constraint(equalTo: fx.trailingAnchor),
                                     stack.topAnchor.constraint(equalTo: fx.topAnchor), stack.bottomAnchor.constraint(equalTo: fx.bottomAnchor)])
        let size = stack.fittingSize
        let p = NSPanel(contentRect: NSRect(origin: .zero, size: size), styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        p.isOpaque = false; p.backgroundColor = .clear; p.hasShadow = true; p.level = .statusBar
        p.ignoresMouseEvents = action == nil
        p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        p.contentView = fx
        let screen = (NSScreen.screens.first { $0.frame.contains(NSEvent.mouseLocation) } ?? NSScreen.main)?.visibleFrame ?? .zero
        p.setFrameOrigin(NSPoint(x: screen.midX - size.width / 2, y: screen.minY + 96))
        p.orderFrontRegardless()
        panel = p
        let work = DispatchWorkItem { if panel === p { dismiss() } }
        hide = work
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds, execute: work)
    }

    static func dismiss() {
        hide?.cancel(); hide = nil
        panel?.orderOut(nil); panel = nil
        action = nil
    }

    private static func clicked() {
        let run = action
        dismiss()
        run?()
    }

    /// Test hook (`umo --shot out.png --toast "words" [--symbol name] [--go]`): picture of a pill.
    static func debugShot(to path: String, text: String, symbol: String, clickable: Bool) {
        show(text, symbol: symbol, seconds: 30, action: clickable ? {} : nil)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) {
            if let n = panel?.windowNumber, let cg = CGWindowListCreateImage(.null, .optionIncludingWindow, CGWindowID(n), [.bestResolution]) {
                try? NSBitmapImageRep(cgImage: cg).representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: path))
            }
            NSApp.terminate(nil)
        }
    }
}
