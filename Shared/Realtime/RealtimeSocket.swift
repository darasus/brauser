import Foundation

/// The WebSocket to OpenAI's Realtime API. Events go out and come in as JSON dictionaries.
final class RealtimeSocket {
    var onEvent: (([String: Any]) -> Void)?
    var onClose: ((String?) -> Void)?

    private var task: URLSessionWebSocketTask?
    private(set) var uplink: AudioUplink?

    func connect(apiKey: String, model: String) {
        var request = URLRequest(url: URL(string: "wss://api.openai.com/v1/realtime?model=\(model)")!)
        request.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
        let task = URLSession.shared.webSocketTask(with: request)
        task.maximumMessageSize = 32 * 1024 * 1024
        self.task = task
        uplink = AudioUplink(task: task)
        task.resume()
        receive(on: task)
    }

    func send(_ event: [String: Any]) {
        guard let task, let data = try? JSONSerialization.data(withJSONObject: event),
              let text = String(data: data, encoding: .utf8) else { return }
        task.send(.string(text)) { _ in }
    }

    func close() {
        let task = self.task
        self.task = nil
        uplink = nil
        task?.cancel(with: .normalClosure, reason: nil)
    }

    private func receive(on task: URLSessionWebSocketTask) {
        Task { [weak self] in
            while true {
                do {
                    let message = try await task.receive()
                    let data: Data? = switch message {
                    case .string(let text): text.data(using: .utf8)
                    case .data(let data): data
                    @unknown default: nil
                    }
                    if let data, let event = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
                        self?.onEvent?(event)
                    }
                } catch {
                    guard let self, self.task === task else { return }
                    self.task = nil
                    self.uplink = nil
                    self.onClose?(Self.describe(error, task: task))
                    return
                }
            }
        }
    }

    private static func describe(_ error: Error, task: URLSessionWebSocketTask) -> String {
        if let http = task.response as? HTTPURLResponse {
            switch http.statusCode {
            case 401: return "OpenAI rejected the API key."
            case 403: return "This API key can't use the Realtime API."
            case 429: return "OpenAI rate limit or quota reached."
            default: break
            }
        }
        if task.closeCode != .invalid, let reason = task.closeReason, let text = String(data: reason, encoding: .utf8), !text.isEmpty {
            return text
        }
        return "Lost the connection to OpenAI."
    }
}

/// Sends microphone audio from the audio thread.
nonisolated final class AudioUplink: @unchecked Sendable {
    private let task: URLSessionWebSocketTask

    init(task: URLSessionWebSocketTask) { self.task = task }

    func send(_ pcm16: Data) {
        let event = #"{"type":"input_audio_buffer.append","audio":""# + pcm16.base64EncodedString() + #""}"#
        task.send(.string(event)) { _ in }
    }
}
