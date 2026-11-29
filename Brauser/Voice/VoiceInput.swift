import AVFoundation
import Foundation
import Observation
import Speech

enum VoiceError: LocalizedError {
    case microphoneDenied
    case languageUnsupported(String)
    case noAudioFormat

    var errorDescription: String? {
        switch self {
        case .microphoneDenied: "Brauser needs microphone access. Turn it on in System Settings → Privacy & Security → Microphone."
        case .languageUnsupported(let name): "Speech recognition doesn't support \(name) yet."
        case .noAudioFormat: "Couldn't set up the microphone."
        }
    }
}

/// Live, on-device speech-to-text with `SpeechAnalyzer`, in the Mac's language.
@Observable
final class VoiceInput {
    private(set) var finalized = ""
    private(set) var volatile = ""
    private(set) var level: Float = 0
    private(set) var isRunning = false
    private(set) var preparing: String?

    var transcript: String {
        (finalized + volatile).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// The speech language: the user's choice in settings, else the Mac's language.
    var preferredLocale: Locale {
        if let id = UserDefaults.standard.string(forKey: "speechLocale"), !id.isEmpty { return Locale(identifier: id) }
        return Locale.current
    }

    private var engine: AVAudioEngine?
    private var analyzer: SpeechAnalyzer?
    private var input: AsyncStream<AnalyzerInput>.Continuation?
    private var resultsTask: Task<Void, Never>?
    private var onChange: (() -> Void)?

    func start(onChange: @escaping () -> Void) async throws {
        guard !isRunning else { return }
        finalized = ""
        volatile = ""
        self.onChange = onChange

        guard await Self.requestMicrophone() else { throw VoiceError.microphoneDenied }

        guard let locale = await SpeechTranscriber.supportedLocale(equivalentTo: preferredLocale) else {
            throw VoiceError.languageUnsupported(preferredLocale.localizedString(forIdentifier: preferredLocale.identifier) ?? preferredLocale.identifier)
        }
        let transcriber = SpeechTranscriber(
            locale: locale,
            transcriptionOptions: [],
            reportingOptions: [.volatileResults, .fastResults],
            attributeOptions: []
        )
        if let request = try await AssetInventory.assetInstallationRequest(supporting: [transcriber]) {
            preparing = "Downloading speech model…"
            defer { preparing = nil }
            try await request.downloadAndInstall()
        }

        let analyzer = SpeechAnalyzer(
            modules: [transcriber],
            options: .init(priority: .userInitiated, modelRetention: .lingering)
        )
        guard let format = await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith: [transcriber]) else {
            throw VoiceError.noAudioFormat
        }
        try await analyzer.prepareToAnalyze(in: format)

        let (stream, continuation) = AsyncStream.makeStream(of: AnalyzerInput.self)
        input = continuation
        self.analyzer = analyzer

        resultsTask = Task { [weak self] in
            do {
                for try await result in transcriber.results {
                    guard let self else { return }
                    let text = String(result.text.characters)
                    if result.isFinal {
                        self.finalized += text
                        self.volatile = ""
                    } else {
                        self.volatile = text
                    }
                    self.onChange?()
                }
            } catch {
                // Analysis ended or was cancelled; the transcript so far stands.
            }
        }
        try await analyzer.start(inputSequence: stream)

        let engine = AVAudioEngine()
        let node = engine.inputNode
        let naturalFormat = node.outputFormat(forBus: 0)
        let feeder = AudioFeeder(
            output: format,
            input: naturalFormat,
            continuation: continuation,
            onLevel: { [weak self] level in
                Task { @MainActor in self?.level = level }
            }
        )
        node.installTap(onBus: 0, bufferSize: 2048, format: naturalFormat, block: AudioFeeder.tapBlock(feeder))
        engine.prepare()
        try engine.start()
        self.engine = engine
        isRunning = true
    }

    /// Stops listening, waits for the last words to finalize, and returns the transcript.
    func stop() async -> String {
        guard isRunning else { return transcript }
        teardownAudio()
        try? await analyzer?.finalizeAndFinishThroughEndOfInput()
        await resultsTask?.value
        finishCleanup()
        return transcript
    }

    func cancel() async {
        guard isRunning else { return }
        teardownAudio()
        await analyzer?.cancelAndFinishNow()
        resultsTask?.cancel()
        finishCleanup()
        finalized = ""
        volatile = ""
    }

    private func teardownAudio() {
        engine?.inputNode.removeTap(onBus: 0)
        engine?.stop()
        engine = nil
        input?.finish()
        input = nil
        isRunning = false
        level = 0
    }

    private func finishCleanup() {
        analyzer = nil
        resultsTask = nil
        onChange = nil
    }

    private static func requestMicrophone() async -> Bool {
        switch AVCaptureDevice.authorizationStatus(for: .audio) {
        case .authorized: return true
        case .notDetermined: return await AVCaptureDevice.requestAccess(for: .audio)
        default: return false
        }
    }
}

/// Converts microphone buffers to the analyzer's format. Runs on the audio thread.
nonisolated final class AudioFeeder: @unchecked Sendable {
    private let output: AVAudioFormat
    private let converter: AVAudioConverter?
    private let continuation: AsyncStream<AnalyzerInput>.Continuation
    private let onLevel: @Sendable (Float) -> Void
    private var lastLevelReport = Date.distantPast

    init(output: AVAudioFormat, input: AVAudioFormat, continuation: AsyncStream<AnalyzerInput>.Continuation,
         onLevel: @escaping @Sendable (Float) -> Void) {
        self.output = output
        self.converter = input == output ? nil : AVAudioConverter(from: input, to: output)
        self.continuation = continuation
        self.onLevel = onLevel
    }

    static func tapBlock(_ feeder: AudioFeeder) -> AVAudioNodeTapBlock {
        { buffer, _ in feeder.process(buffer) }
    }

    func process(_ buffer: AVAudioPCMBuffer) {
        reportLevel(buffer)
        guard let converter else {
            continuation.yield(AnalyzerInput(buffer: buffer))
            return
        }
        let ratio = output.sampleRate / buffer.format.sampleRate
        let capacity = AVAudioFrameCount((Double(buffer.frameLength) * ratio).rounded(.up)) + 32
        guard let converted = AVAudioPCMBuffer(pcmFormat: output, frameCapacity: capacity) else { return }
        var consumed = false
        var error: NSError?
        converter.convert(to: converted, error: &error) { _, status in
            if consumed {
                status.pointee = .noDataNow
                return nil
            }
            consumed = true
            status.pointee = .haveData
            return buffer
        }
        if error == nil, converted.frameLength > 0 {
            continuation.yield(AnalyzerInput(buffer: converted))
        }
    }

    private func reportLevel(_ buffer: AVAudioPCMBuffer) {
        let now = Date()
        guard now.timeIntervalSince(lastLevelReport) > 0.05,
              let samples = buffer.floatChannelData?[0], buffer.frameLength > 0 else { return }
        lastLevelReport = now
        var sum: Float = 0
        for i in 0..<Int(buffer.frameLength) { sum += samples[i] * samples[i] }
        let rms = (sum / Float(buffer.frameLength)).squareRoot()
        // Map roughly -50 dB…0 dB to 0…1.
        let db = 20 * log10(max(rms, 0.000_01))
        onLevel(max(0, min(1, (db + 50) / 50)))
    }
}
