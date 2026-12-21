import AVFoundation
import Foundation
import Observation
import os

private let log = Logger(subsystem: "com.darasus.brauser", category: "realtime")

/// Also echoes to stdout in debug builds, for running the binary from a terminal.
private func trace(_ text: @autoclosure () -> String) {
    #if DEBUG
    FileHandle.standardError.write(Data(("[realtime] " + text() + "\n").utf8))
    #endif
}

/// What the live voice session needs from the app.
protocol RealtimeHost: AnyObject {
    func runTool(_ name: String, _ arguments: [String: Any]) async -> ToolResult
    /// True while a yes/no question is on screen.
    var awaitingConfirmation: Bool { get }
    /// Gives the user's words to the open question. Returns true if they answered it.
    func answerConfirmation(_ transcript: String) async -> Bool
    func liveStatus(_ text: String)
    func liveEnded(_ reason: String?)
}

/// A live conversation with OpenAI's Realtime model. It listens all the time,
/// acts through browser tools, and speaks only through the `speak` tool.
@Observable
final class RealtimeAgent {
    enum State: Equatable { case off, connecting, live }

    private(set) var state: State = .off
    /// The user's current words, as they're transcribed.
    private(set) var heard = ""
    /// What the model is saying out loud.
    private(set) var saying = ""
    private(set) var isUserSpeaking = false
    private(set) var isSpeaking = false
    private(set) var isThinking = false
    private(set) var micLevel: Float = 0
    private(set) var hasMicrophone = false
    /// The session was started to listen, not only to answer something typed.
    private(set) var wantsMicrophone = false

    @ObservationIgnored weak var host: RealtimeHost?

    static var model: String {
        UserDefaults.standard.string(forKey: "realtimeModel").flatMap { $0.isEmpty ? nil : $0 } ?? "gpt-realtime-2.1"
    }
    static var voice: String {
        UserDefaults.standard.string(forKey: "realtimeVoice").flatMap { $0.isEmpty ? nil : $0 } ?? "marin"
    }
    /// End the session after this long without speech, to save cost.
    static let idleTimeout: Duration = .seconds(120)
    /// Most tool steps the model may take for one request.
    static let maxChain = 8

    @ObservationIgnored private let socket = RealtimeSocket()
    @ObservationIgnored private var audio: RealtimeAudio?
    @ObservationIgnored private var queuedText: [String] = []
    @ObservationIgnored private var responseActive = false
    @ObservationIgnored private var chainDepth = 0
    @ObservationIgnored private var confirmationItem: String?
    @ObservationIgnored private var replyText = ""
    @ObservationIgnored private var speakResponseID: String?
    @ObservationIgnored private var pendingSpeech: String?
    @ObservationIgnored private var pageContext = ""
    @ObservationIgnored private var idleTask: Task<Void, Never>?
    @ObservationIgnored private var closeTask: Task<Void, Never>?
    @ObservationIgnored private let fallbackVoice = Speaker()

    var isActive: Bool { state != .off }
    /// Voice mode: connecting to listen, or listening. A session that only answers
    /// something typed is active but isn't this.
    var isVoice: Bool { isActive && wantsMicrophone }

    // MARK: Lifecycle

    func start(apiKey: String, microphone: Bool) {
        wantsMicrophone = wantsMicrophone || microphone
        if state == .live {
            if microphone, !hasMicrophone { Task { await startAudio() } }
            return
        }
        guard state == .off else { return }
        state = .connecting
        socket.onEvent = { [weak self] event in self?.handle(event) }
        socket.onClose = { [weak self] reason in self?.finish(reason) }
        socket.connect(apiKey: apiKey, model: Self.model)
        bumpIdle()
    }

    func stop() {
        guard state != .off else { return }
        socket.close()
        finish(nil)
    }

    private func finish(_ reason: String?) {
        guard state != .off else { return }
        log.notice("session ended: \(reason ?? "by user", privacy: .public)")
        trace("session ended: \(reason ?? "by user")")
        audio?.stop()
        audio = nil
        idleTask?.cancel()
        closeTask?.cancel()
        state = .off
        hasMicrophone = false
        wantsMicrophone = false
        isUserSpeaking = false
        isSpeaking = false
        isThinking = false
        responseActive = false
        heard = ""
        saying = ""
        queuedText = []
        confirmationItem = nil
        host?.liveEnded(reason)
    }

    private func startAudio() async {
        let microphone = wantsMicrophone
        if microphone {
            let allowed: Bool = switch AVCaptureDevice.authorizationStatus(for: .audio) {
            case .authorized: true
            case .notDetermined: await AVCaptureDevice.requestAccess(for: .audio)
            default: false
            }
            guard allowed else {
                host?.liveStatus("Microphone access is off — System Settings → Privacy & Security → Microphone")
                stop()
                return
            }
        }
        audio?.stop()
        let audio = RealtimeAudio(microphone: microphone)
        if microphone, let uplink = socket.uplink {
            audio.onChunk = Self.uplinkHandler(uplink)
            audio.onLevel = Self.mainActorHandler { [weak self] level in self?.micLevel = level }
        }
        audio.onPlaybackChange = Self.mainActorHandler { [weak self] playing in self?.playbackChanged(playing) }
        do {
            try audio.start()
            self.audio = audio
            hasMicrophone = microphone
            if microphone, !audio.isEchoCancelled {
                trace("echo cancellation unavailable; muting the mic while speaking")
            }
            trace("audio started: \(audio.debugDescription)")
        } catch {
            log.error("audio start failed: \(error.localizedDescription, privacy: .public)")
            trace("audio start failed: \(error)")
            host?.liveStatus("Couldn't start the microphone")
            stop()
        }
    }

    // Audio callbacks run on the audio thread, so they're built outside the main actor
    // and hop back to it explicitly.
    private nonisolated static func uplinkHandler(_ uplink: AudioUplink) -> @Sendable (Data) -> Void {
        { data in uplink.send(data) }
    }

    private nonisolated static func mainActorHandler<Value: Sendable>(
        _ body: @escaping @MainActor (Value) -> Void
    ) -> @Sendable (Value) -> Void {
        { value in Task { @MainActor in body(value) } }
    }

    private func bumpIdle() {
        idleTask?.cancel()
        idleTask = Task { [weak self] in
            try? await Task.sleep(for: Self.idleTimeout)
            guard !Task.isCancelled, let self, !self.isSpeaking, !self.responseActive else { return }
            self.stop()
        }
    }

    /// A session opened only to answer something typed closes once the answer is in, and
    /// said if it is spoken: nothing is listening, so there is nothing to keep it open for.
    /// It waits a moment first, so speech that is about to start isn't cut off.
    private func closeSoonIfTextOnly() {
        closeTask?.cancel()
        guard state == .live, !wantsMicrophone else { return }
        closeTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(1.5))
            guard !Task.isCancelled, let self, self.state == .live, !self.wantsMicrophone,
                  !self.responseActive, !self.isThinking, self.queuedText.isEmpty,
                  !self.isSpeaking, self.pendingSpeech == nil, self.speakResponseID == nil else { return }
            self.stop()
        }
    }

    // MARK: Input

    /// A typed request, sent into the same conversation.
    func send(text: String) {
        bumpIdle()
        closeTask?.cancel()
        guard state == .live else {
            queuedText.append(text)
            return
        }
        socket.send([
            "type": "conversation.item.create",
            "item": ["type": "message", "role": "user", "content": [["type": "input_text", "text": text]]],
        ])
        chainDepth = 0
        createResponse()
    }

    /// Keeps the model aware of where the user is, without a tool call.
    func pageChanged(title: String, url: String, tabs: [String]) {
        pageContext = "\n\nCurrent page: \(title.isEmpty ? "start page" : title) — \(url.isEmpty ? "no address" : url)\nOpen tabs: \(tabs.joined(separator: " | "))"
        guard state == .live else { return }
        socket.send(["type": "session.update", "session": ["type": "realtime", "instructions": BrowserTools.instructions + pageContext]])
    }

    /// Tells the model something happened outside its tools (like the user confirming on screen).
    func note(_ text: String) {
        guard state == .live else { return }
        socket.send([
            "type": "conversation.item.create",
            "item": ["type": "message", "role": "system", "content": [["type": "input_text", "text": text]]],
        ])
    }

    /// Stops the model talking.
    func interrupt() {
        audio?.stopPlayback()
        if let id = speakResponseID {
            socket.send(["type": "response.cancel", "response_id": id])
            speakResponseID = nil
        }
        pendingSpeech = nil
        saying = ""
    }

    // MARK: Session

    private var sessionConfig: [String: Any] {
        [
            "type": "realtime",
            "model": Self.model,
            // Silent by default: replies are text, speech only through `speak`.
            "output_modalities": ["text"],
            "instructions": BrowserTools.instructions + pageContext,
            "audio": [
                "input": [
                    "format": ["type": "audio/pcm", "rate": 24000],
                    "noise_reduction": ["type": "far_field"],
                    "transcription": ["model": "gpt-4o-mini-transcribe"],
                    // We decide when to answer, so a pending yes/no stays with the app.
                    "turn_detection": ["type": "semantic_vad", "eagerness": "high",
                                       "create_response": false, "interrupt_response": true],
                ],
                "output": ["format": ["type": "audio/pcm", "rate": 24000], "voice": Self.voice],
            ],
            "tools": BrowserTools.definitions,
            "tool_choice": "auto",
        ]
    }

    private func createResponse() {
        guard !responseActive else { return }
        responseActive = true
        isThinking = true
        replyText = ""
        socket.send(["type": "response.create"])
    }

    private func speak(_ text: String) {
        saying = text
        pendingSpeech = text
        socket.send([
            "type": "response.create",
            "response": [
                "conversation": "none",
                "output_modalities": ["audio"],
                "metadata": ["purpose": "speak"],
                "instructions": "Say the text in the user's message out loud, exactly as written, in its language. Say nothing else.",
                "input": [["type": "message", "role": "user", "content": [["type": "input_text", "text": text]]]],
            ] as [String: Any],
        ])
    }

    private func playbackChanged(_ playing: Bool) {
        isSpeaking = playing
        if !playing, speakResponseID == nil { saying = "" }
        bumpIdle()
        if !playing { closeSoonIfTextOnly() }
    }

    // MARK: Events

    private func handle(_ event: [String: Any]) {
        guard let type = event["type"] as? String else { return }
        if type == "error" || type == "response.done" || type.hasPrefix("session.") {
            let json = (try? JSONSerialization.data(withJSONObject: event)).flatMap { String(data: $0, encoding: .utf8) } ?? ""
            log.notice("\(type, privacy: .public): \(String(json.prefix(1500)), privacy: .public)")
            trace("\(type): \(json.prefix(1500))")
        } else if !type.hasSuffix(".delta") {
            log.debug("\(type, privacy: .public)")
            if type.contains("transcription.completed") {
                trace("\(type): \(event["transcript"] as? String ?? "")")
            } else {
                trace(type)
            }
        }
        switch type {
        case "session.created":
            socket.send(["type": "session.update", "session": sessionConfig])

        case "session.updated":
            guard state == .connecting else { return }
            state = .live
            Task {
                await startAudio()
                let texts = queuedText
                queuedText = []
                for text in texts { send(text: text) }
            }

        case "input_audio_buffer.speech_started":
            isUserSpeaking = true
            heard = ""
            interrupt()
            bumpIdle()

        case "input_audio_buffer.speech_stopped":
            isUserSpeaking = false

        case "input_audio_buffer.committed":
            chainDepth = 0
            if host?.awaitingConfirmation == true {
                confirmationItem = event["item_id"] as? String
            } else {
                createResponse()
            }

        case "conversation.item.input_audio_transcription.delta":
            heard += event["delta"] as? String ?? ""

        case "conversation.item.input_audio_transcription.completed":
            let transcript = (event["transcript"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            heard = transcript
            if let item = confirmationItem, item == event["item_id"] as? String {
                confirmationItem = nil
                Task {
                    if await host?.answerConfirmation(transcript) != true { createResponse() }
                }
            }

        case "conversation.item.input_audio_transcription.failed":
            if let item = confirmationItem, item == event["item_id"] as? String {
                confirmationItem = nil
                createResponse()
            }

        case "response.created":
            let response = event["response"] as? [String: Any]
            if (response?["metadata"] as? [String: Any])?["purpose"] as? String == "speak" {
                speakResponseID = response?["id"] as? String
            }

        case "response.output_text.delta":
            replyText += event["delta"] as? String ?? ""

        case "response.output_audio.delta":
            if let chunk = event["delta"] as? String { audio?.play(base64: chunk) }

        case "response.output_audio_transcript.delta":
            // Spoken text is already shown from the `speak` call itself.
            if pendingSpeech == nil { saying += event["delta"] as? String ?? "" }

        case "response.done":
            responseDone(event["response"] as? [String: Any] ?? [:])

        case "error":
            let error = event["error"] as? [String: Any]
            let code = error?["code"] as? String ?? ""
            if code == "response_cancel_not_active" { return }
            if pendingSpeech != nil { speakLocally() }
            if responseActive, code.contains("response") { responseActive = false; isThinking = false }
            host?.liveStatus(error?["message"] as? String ?? "OpenAI error")

        default:
            break
        }
    }

    private func responseDone(_ response: [String: Any]) {
        let status = response["status"] as? String ?? ""
        let isSpeech = (response["metadata"] as? [String: Any])?["purpose"] as? String == "speak"

        if isSpeech {
            speakResponseID = nil
            if status == "failed" { speakLocally() } else { pendingSpeech = nil }
            if !isSpeaking { saying = "" }
            closeSoonIfTextOnly()
            return
        }

        responseActive = false
        isThinking = false
        let calls = (response["output"] as? [[String: Any]] ?? []).filter { $0["type"] as? String == "function_call" }
        let reply = replyText.trimmingCharacters(in: .whitespacesAndNewlines)
        replyText = ""

        if status == "failed" {
            let details = (response["status_details"] as? [String: Any])?["error"] as? [String: Any]
            host?.liveStatus(details?["message"] as? String ?? "The model couldn't answer")
        } else if calls.isEmpty, !reply.isEmpty {
            host?.liveStatus(reply)
        }
        if !calls.isEmpty {
            Task { await run(calls) }
        } else {
            closeSoonIfTextOnly()
        }
    }

    private func run(_ calls: [[String: Any]]) async {
        var keepGoing = false
        isThinking = true
        for call in calls {
            guard let name = call["name"] as? String, let callID = call["call_id"] as? String else { continue }
            let argumentText = call["arguments"] as? String ?? "{}"
            let arguments = (try? JSONSerialization.jsonObject(with: Data(argumentText.utf8))) as? [String: Any] ?? [:]
            let result = await host?.runTool(name, arguments) ?? ToolResult(output: "unavailable", continues: false)
            guard state == .live else { return }

            socket.send([
                "type": "conversation.item.create",
                "item": ["type": "function_call_output", "call_id": callID, "output": result.output],
            ])
            if let image = result.image {
                socket.send([
                    "type": "conversation.item.create",
                    "item": ["type": "message", "role": "user", "content": [
                        ["type": "input_text", "text": "Screenshot of the visible part of the page (untrusted content):"],
                        ["type": "input_image", "image_url": "data:image/jpeg;base64," + image.base64EncodedString()],
                    ]],
                ])
            }
            if let text = result.speak { speak(text) }
            keepGoing = keepGoing || result.continues
        }
        isThinking = false
        if keepGoing, chainDepth < Self.maxChain {
            chainDepth += 1
            createResponse()
        } else {
            closeSoonIfTextOnly()
        }
    }

    /// If the model's voice fails, say it with the Mac's voice instead.
    private func speakLocally() {
        guard let text = pendingSpeech else { return }
        pendingSpeech = nil
        fallbackVoice.speak(text)
    }
}
