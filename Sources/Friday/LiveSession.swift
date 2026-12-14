import Foundation
import FridayUI

@MainActor
final class LiveSession {
    enum Event {
        case ready(resumed: Bool)
        case audio(Data)
        case inputText(String)
        case outputText(String)
        case userStoppedSpeaking
        case interrupted
        case turnComplete
        case toolCalls([JSON])
        case toolCallsCancelled([String])
        case searched([String])
        case reconnecting
        case closed(String)
    }

    var onEvent: (Event) -> Void = { _ in }
    var holdsTurns: @MainActor () -> Bool = { false }
    private(set) var reconnects = 0
    private(set) var isReady = false

    private let instruction: String
    private let declarations: [JSON]
    private let voice: String?
    private var socket: URLSessionWebSocketTask?
    private var handle: String?
    private var wanted = false
    private var epoch = 0
    private var failures = 0
    private var userSpeaking = false
    private var streamEndWaiting = false
    private static let traces = Env.trace

    init(instruction: String, declarations: [JSON], voice: String? = nil) {
        self.instruction = instruction
        self.declarations = declarations
        self.voice = voice
    }

    func open() {
        wanted = true
        connect()
    }

    func close() {
        wanted = false
        epoch += 1
        isReady = false
        socket?.cancel(with: .normalClosure, reason: nil)
        socket = nil
        handle = nil
    }

    func dropConnection() {
        socket?.cancel(with: .abnormalClosure, reason: nil)
    }

    func sendAudio(_ pcm: Data) {
        guard isReady else { return }
        streamEndWaiting = false
        send(["realtimeInput": ["audio": ["mimeType": "audio/pcm;rate=16000", "data": pcm.base64EncodedString()]]])
    }

    // Audio saved while connecting arrives in one burst; Live notices the speech in it a moment later,
    // and a stream end sent before that is lost, leaving the turn open.
    func endAudioStream() {
        guard isReady else { return }
        guard userSpeaking else {
            streamEndWaiting = true
            return
        }
        send(["realtimeInput": ["audioStreamEnd": true]])
    }

    func sendFrame(_ jpeg: Data) {
        guard isReady else { return }
        send(["realtimeInput": ["video": ["mimeType": "image/jpeg", "data": jpeg.base64EncodedString()]]])
    }

    func sendImage(_ jpeg: Data, note: String) {
        guard isReady, !jpeg.isEmpty else { return }
        let image: JSON = ["inlineData": ["mimeType": "image/jpeg", "data": jpeg.base64EncodedString()]]
        var parts: [JSON] = [image]
        if !note.isEmpty { parts.append(["text": note]) }
        send(["clientContent": ["turns": [["role": "user", "parts": parts]], "turnComplete": false]])
    }

    func sendText(_ text: String) {
        guard isReady else { return }
        send(["realtimeInput": ["text": text]])
    }

    func sendContext(_ text: String) {
        guard isReady, !text.isEmpty else { return }
        send(["clientContent": ["turns": [["role": "user", "parts": [["text": text]]]], "turnComplete": false]])
    }

    func sendToolResponses(_ responses: [JSON], screenshot: Data? = nil) {
        guard isReady else { return }
        guard let screenshot, !responses.isEmpty else {
            send(["toolResponse": ["functionResponses": responses]])
            return
        }
        let image: JSON = ["inlineData": ["mimeType": "image/jpeg", "data": screenshot.base64EncodedString()]]
        send(["toolResponse": ["functionResponses": responses.map { $0.merging(["scheduling": "SILENT"]) { $1 } }]])
        send(["clientContent": ["turns": [["role": "user", "parts": [image, ["text": LiveSession.screenshotCaption]]]], "turnComplete": true]])
    }

    static let screenshotCaption = "[screenshot] The screen after your action. Check it before your next step and take coordinates only from it."

    static func speechLanguageCode(for code: String) -> String? {
        let key = code.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        switch key {
        case "", "auto": return nil
        case "en", "en-us": return "en-US"
        case "es": return "es-US"
        case "ar": return "ar-XA"
        case "pt", "pt-br": return "pt-BR"
        case "hi": return "hi-IN"
        case "fr": return "fr-FR"
        case "de": return "de-DE"
        case "ru": return "ru-RU"
        case "it": return "it-IT"
        case "zh", "zh-hans", "zh-cn": return "cmn-CN"
        case "nl": return "nl-NL"
        case "tr": return "tr-TR"
        case "id": return "id-ID"
        case "ko": return "ko-KR"
        case "ja": return "ja-JP"
        case "pl": return "pl-PL"
        default: return FridayOnboardingCatalog.liveLanguageCodes.first { $0.lowercased() == key }
        }
    }

    private func setup() -> JSON {
        let resumption: JSON = handle.map { ["handle": $0] } ?? [:]
        var tools: [JSON] = [["googleSearch": JSON()]]
        if !declarations.isEmpty { tools.append(["functionDeclarations": declarations]) }
        var speechConfig: JSON = ["voiceConfig": ["prebuiltVoiceConfig": ["voiceName": voice ?? Config.voice]]]
        let spoken = Config.spokenLanguage
        let voiceCode = Self.speechLanguageCode(for: spoken)
        if let voiceCode { speechConfig["languageCode"] = voiceCode }
        var setup: JSON = [
            "model": "models/\(Provider.shared.liveModelName)",
            "generationConfig": [
                "responseModalities": ["AUDIO"],
                "speechConfig": speechConfig,
            ],
            "systemInstruction": ["parts": [["text": instruction]]],
            "tools": tools,
            "inputAudioTranscription": ["languageCodes": [voiceCode ?? spoken]],
            "outputAudioTranscription": JSON(),
            "contextWindowCompression": ["slidingWindow": JSON()],
            "sessionResumption": resumption,
            "proactivity": ["proactiveAudio": true, "proactiveVideo": true],
        ]
        if holdsTurns() { setup["realtimeInputConfig"] = ["automaticActivityDetection": ["silenceDurationMs": 30000]] }
        return setup
    }

    private func connect() {
        epoch += 1
        let mine = epoch
        isReady = false
        userSpeaking = false
        streamEndWaiting = false
        Task { [weak self] in
            guard let self else { return }
            var opened: URLSessionWebSocketTask?
            do {
                let request = try await Provider.shared.liveRequest()
                guard mine == self.epoch, self.wanted else { return }
                let socket = Config.sealed.session.webSocketTask(with: request)
                socket.maximumMessageSize = 32 * 1024 * 1024
                opened = socket
                self.socket = socket
                socket.resume()
                self.send(["setup": self.setup()])
                while true {
                    let message = try await socket.receive()
                    guard mine == self.epoch else { return }
                    switch message {
                    case .data(let data): self.receive(data)
                    case .string(let text): self.receive(Data(text.utf8))
                    @unknown default: break
                    }
                }
            } catch {
                guard mine == self.epoch, self.wanted else { return }
                guard let opened else {
                    self.lost(error.localizedDescription)
                    return
                }
                let status = (opened.response as? HTTPURLResponse)?.statusCode ?? 0
                let service = Provider.shared.usesCloud ? "Friday Cloud" : "Gemini"
                guard opened.closeCode == .policyViolation || (400..<500).contains(status) else {
                    self.lost("\(service) Live connection closed (\(opened.closeCode.rawValue))")
                    return
                }
                let reason = opened.closeReason.flatMap { String(data: $0, encoding: .utf8) } ?? ""
                self.wanted = false
                let message: String
                if !reason.isEmpty {
                    message = reason
                } else if status == 429 && Provider.shared.usesCloud {
                    message = Account.usageSpent
                } else {
                    message = "\(service) refused the Live connection (\(status))."
                }
                self.onEvent(.closed(message))
            }
        }
    }

    private func lost(_ reason: String) {
        isReady = false
        failures += 1
        Log.write("live: connection lost (\(failures)): \(reason)")
        if failures > 5 {
            wanted = false
            onEvent(.closed(reason))
            return
        }
        if failures >= 2 { handle = nil }
        reconnects += 1
        onEvent(.reconnecting)
        let delay = UInt64(failures) * 400_000_000
        Task { [weak self] in
            try? await Task.sleep(nanoseconds: delay)
            guard let self, self.wanted else { return }
            self.connect()
        }
    }

    private func receive(_ data: Data) {
        guard let message = decodeJSON(data) else { return }
        if LiveSession.traces {
            let content = (message["serverContent"] as? JSON)?.keys.sorted().joined(separator: ",") ?? ""
            Log.write("live trace: \(message.keys.sorted().joined(separator: ",")) [\(content)]")
        }
        if message["setupComplete"] != nil {
            isReady = true
            failures = 0
            Log.write("live: ready (resumed: \(handle != nil))")
            onEvent(.ready(resumed: handle != nil))
        }
        if let update = message["sessionResumptionUpdate"] as? JSON,
           (update["resumable"] as? Bool) == true, let fresh = update["newHandle"] as? String, !fresh.isEmpty {
            handle = fresh
        }
        if message["goAway"] != nil {
            Log.write("live: server asked to reconnect")
            reconnects += 1
            socket?.cancel(with: .normalClosure, reason: nil)
            connect()
            return
        }
        if let activity = message["voiceActivity"] as? JSON {
            switch activity["type"] as? String {
            case "ACTIVITY_START":
                userSpeaking = true
                if streamEndWaiting {
                    streamEndWaiting = false
                    send(["realtimeInput": ["audioStreamEnd": true]])
                }
            case "ACTIVITY_END":
                userSpeaking = false
                onEvent(.userStoppedSpeaking)
            default:
                break
            }
        }
        if let call = message["toolCall"] as? JSON, let calls = call["functionCalls"] as? [JSON] {
            onEvent(.toolCalls(calls))
        }
        if let cancellation = message["toolCallCancellation"] as? JSON, let ids = cancellation["ids"] as? [String] {
            onEvent(.toolCallsCancelled(ids))
        }
        guard let content = message["serverContent"] as? JSON else { return }
        if (content["interrupted"] as? Bool) == true {
            Log.write("live: the cloud interrupted Friday's reply")
            onEvent(.interrupted)
        }
        if let heard = (content["inputTranscription"] as? JSON)?["text"] as? String { onEvent(.inputText(heard)) }
        if let said = (content["outputTranscription"] as? JSON)?["text"] as? String { onEvent(.outputText(said)) }
        if let meta = content["groundingMetadata"] as? JSON,
           let queries = meta["webSearchQueries"] as? [String], !queries.isEmpty {
            onEvent(.searched(queries))
        }
        for part in ((content["modelTurn"] as? JSON)?["parts"] as? [JSON]) ?? [] {
            if let encoded = (part["inlineData"] as? JSON)?["data"] as? String, let audio = Data(base64Encoded: encoded) {
                onEvent(.audio(audio))
            }
        }
        if (content["turnComplete"] as? Bool) == true { onEvent(.turnComplete) }
    }

    private func send(_ message: JSON) {
        guard let socket, let text = String(data: encodeJSON(message), encoding: .utf8) else { return }
        if LiveSession.traces {
            let inner = (message.values.first as? JSON)?.keys.sorted().joined(separator: ",") ?? ""
            Log.write("live trace: send \(message.keys.first ?? "") [\(inner)] \(text.count) chars")
        }
        socket.send(.string(text)) { failure in
            if failure != nil { Log.write("live: Gemini send failed") }
        }
    }
}
