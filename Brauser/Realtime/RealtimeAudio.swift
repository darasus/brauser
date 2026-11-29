import AVFoundation
import Foundation

/// Microphone in, model voice out, through one audio engine so macOS echo
/// cancellation keeps the model from hearing itself.
/// Runs its taps and callbacks on audio threads, so it is not tied to the main actor.
nonisolated final class RealtimeAudio: @unchecked Sendable {
    /// 24 kHz mono PCM16, little-endian: what the Realtime API takes and returns.
    static let wireFormat = AVAudioFormat(commonFormat: .pcmFormatInt16, sampleRate: 24_000, channels: 1, interleaved: true)!
    private static let playFormat = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 24_000, channels: 1, interleaved: false)!

    private var engine = AVAudioEngine()
    private let player = AVAudioPlayerNode()
    private let lock = NSLock()
    private var queuedBuffers = 0
    private var converter: AVAudioConverter?
    private var lastLevel = Date.distantPast
    let hasMicrophone: Bool
    /// False when macOS echo cancellation couldn't start on this audio setup. Then the
    /// microphone is muted while the model talks, so it can't hear itself.
    private(set) var isEchoCancelled = false

    var onChunk: (@Sendable (Data) -> Void)?
    var onLevel: (@Sendable (Float) -> Void)?
    var onPlaybackChange: (@Sendable (Bool) -> Void)?

    init(microphone: Bool) {
        hasMicrophone = microphone
    }

    func start() throws {
        guard hasMicrophone else {
            try startEngine(voiceProcessing: false)
            return
        }
        do {
            try startEngine(voiceProcessing: true)
            isEchoCancelled = true
        } catch {
            // Echo cancellation fails on some setups (e.g. different input and output devices).
            teardown()
            engine = AVAudioEngine()
            try startEngine(voiceProcessing: false)
            isEchoCancelled = false
        }
    }

    private func startEngine(voiceProcessing: Bool) throws {
        // Build the playback path first: voice processing initialises input and output together.
        engine.attach(player)
        engine.connect(player, to: engine.mainMixerNode, format: Self.playFormat)

        if hasMicrophone {
            let input = engine.inputNode
            if voiceProcessing {
                try input.setVoiceProcessingEnabled(true)
                input.voiceProcessingOtherAudioDuckingConfiguration =
                    AVAudioVoiceProcessingOtherAudioDuckingConfiguration(enableAdvancedDucking: false, duckingLevel: .min)
            }
            let format = input.outputFormat(forBus: 0)
            guard format.sampleRate > 0, format.channelCount > 0 else { throw AudioError.noInput }
            let converter = AVAudioConverter(from: format, to: Self.wireFormat)
            converter?.downmix = true
            self.converter = converter
            input.installTap(onBus: 0, bufferSize: 2048, format: format, block: Self.tap(self))
        }
        engine.prepare()
        try engine.start()
        player.play()
    }

    func stop() {
        teardown()
        setQueued(0)
    }

    private func teardown() {
        if hasMicrophone { engine.inputNode.removeTap(onBus: 0) }
        player.stop()
        engine.stop()
        if engine.attachedNodes.contains(player) { engine.detach(player) }
    }

    enum AudioError: Error { case noInput }

    private var chunksSent = 0
    var debugDescription: String {
        let input = hasMicrophone ? engine.inputNode.outputFormat(forBus: 0).description : "none"
        return "mic=\(hasMicrophone) echoCancelled=\(isEchoCancelled) converter=\(converter != nil) input=\(input)"
    }

    // MARK: Microphone

    private static func tap(_ audio: RealtimeAudio) -> AVAudioNodeTapBlock {
        { buffer, _ in audio.capture(buffer) }
    }

    private func capture(_ buffer: AVAudioPCMBuffer) {
        reportLevel(buffer)
        guard let converter else { return }
        let ratio = Self.wireFormat.sampleRate / buffer.format.sampleRate
        let capacity = AVAudioFrameCount((Double(buffer.frameLength) * ratio).rounded(.up)) + 32
        guard let out = AVAudioPCMBuffer(pcmFormat: Self.wireFormat, frameCapacity: capacity) else { return }
        var consumed = false
        var error: NSError?
        converter.convert(to: out, error: &error) { _, status in
            if consumed {
                status.pointee = .noDataNow
                return nil
            }
            consumed = true
            status.pointee = .haveData
            return buffer
        }
        guard error == nil, out.frameLength > 0, let samples = out.int16ChannelData?[0] else { return }
        if !isEchoCancelled, isPlayingBack { return }
        onChunk?(Data(bytes: samples, count: Int(out.frameLength) * 2))
        #if DEBUG
        chunksSent += 1
        if chunksSent == 1 || chunksSent % 100 == 0 {
            var peak: Int16 = 0
            for i in 0..<Int(out.frameLength) { peak = max(peak, abs(samples[i] == .min ? .max : samples[i])) }
            FileHandle.standardError.write(Data("[audio] sent \(chunksSent) chunks, last peak \(peak), frames \(out.frameLength)\n".utf8))
        }
        #endif
    }

    private func reportLevel(_ buffer: AVAudioPCMBuffer) {
        let now = Date()
        guard now.timeIntervalSince(lastLevel) > 0.05, let samples = buffer.floatChannelData?[0], buffer.frameLength > 0 else { return }
        lastLevel = now
        var sum: Float = 0
        for i in 0..<Int(buffer.frameLength) { sum += samples[i] * samples[i] }
        let db = 20 * log10(max((sum / Float(buffer.frameLength)).squareRoot(), 0.000_01))
        onLevel?(max(0, min(1, (db + 50) / 50)))
    }

    // MARK: Playback

    /// Plays a base64 chunk of 24 kHz PCM16 from the model.
    func play(base64: String) {
        guard let data = Data(base64Encoded: base64), data.count >= 2 else { return }
        let frames = data.count / 2
        guard let buffer = AVAudioPCMBuffer(pcmFormat: Self.playFormat, frameCapacity: AVAudioFrameCount(frames)),
              let out = buffer.floatChannelData?[0] else { return }
        buffer.frameLength = AVAudioFrameCount(frames)
        data.withUnsafeBytes { raw in
            let samples = raw.bindMemory(to: Int16.self)
            for i in 0..<frames { out[i] = Float(Int16(littleEndian: samples[i])) / 32768 }
        }
        adjustQueued(+1)
        player.scheduleBuffer(buffer, completionCallbackType: .dataPlayedBack) { [weak self] _ in
            self?.adjustQueued(-1)
        }
        if !player.isPlaying { player.play() }
    }

    /// Cuts the model off, for when the user starts talking.
    func stopPlayback() {
        player.stop()
        setQueued(0)
        player.play()
    }

    private var isPlayingBack: Bool {
        lock.lock()
        defer { lock.unlock() }
        return queuedBuffers > 0
    }

    private func adjustQueued(_ delta: Int) {
        lock.lock()
        let before = queuedBuffers
        queuedBuffers = max(0, queuedBuffers + delta)
        let after = queuedBuffers
        lock.unlock()
        if before == 0, after > 0 { onPlaybackChange?(true) }
        if before > 0, after == 0 { onPlaybackChange?(false) }
    }

    private func setQueued(_ value: Int) {
        lock.lock()
        let before = queuedBuffers
        queuedBuffers = value
        lock.unlock()
        if before > 0, value == 0 { onPlaybackChange?(false) }
    }
}
