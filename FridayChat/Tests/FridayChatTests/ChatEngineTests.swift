import Combine
import Foundation
import Testing
@testable import FridayChat

final class ScriptedTurns: TurnTransport, @unchecked Sendable {
    private let lock = NSLock()
    private var streams: [[[String: Any]]]
    private(set) var calls: [(model: String, body: [String: Any])] = []

    init(_ streams: [[[String: Any]]]) {
        self.streams = streams
    }

    func events(model: String, body: Data) -> AsyncThrowingStream<Data, Error> {
        lock.lock()
        calls.append((model, (try? JSONSerialization.jsonObject(with: body) as? [String: Any]) ?? [:]))
        let chunks = streams.isEmpty ? [] : streams.removeFirst()
        lock.unlock()
        return AsyncThrowingStream { continuation in
            for chunk in chunks { continuation.yield(try! JSONSerialization.data(withJSONObject: chunk)) }
            continuation.finish()
        }
    }
}

@MainActor
final class NoTools: ChatTools {
    func declarations() async -> [[String: Any]] { [] }
    func label(_ name: String, _ arguments: [String: Any]) -> String { "Working" }
    func run(_ name: String, _ arguments: [String: Any]) async -> [String: Any] { [:] }
}

func chunk(_ parts: [[String: Any]], grounding: [String: Any]? = nil) -> [String: Any] {
    var candidate: [String: Any] = ["content": ["role": "model", "parts": parts]]
    if let grounding { candidate["groundingMetadata"] = grounding }
    return ["candidates": [candidate]]
}

let searched: [[String: Any]] = [
    chunk([["text": "**Looking it up**\nThe user wants the capital.", "thought": true]]),
    chunk([["toolCall": ["toolType": "GOOGLE_SEARCH_WEB", "args": ["queries": ["capital of norway"]]], "thoughtSignature": "sig1"]]),
    chunk([["toolResponse": ["response": ["ok": true]], "thoughtSignature": "sig2"]]),
    chunk([["text": "Oslo is the capital."]]),
    chunk([["text": " About 700k people live there."]], grounding: [
        "webSearchQueries": ["capital of norway"],
        "groundingChunks": [
            ["web": ["uri": "https://vertexaisearch.cloud.google.com/grounding-api-redirect/a", "title": "wikipedia.org"]],
            ["retrievedContext": ["uri": "gs://x"]],
            ["web": ["uri": "https://vertexaisearch.cloud.google.com/grounding-api-redirect/b", "title": "snl.no"]],
        ],
        "groundingSupports": [["segment": ["endIndex": 20, "text": "Oslo is the capital."], "groundingChunkIndices": [0, 2]]],
    ]),
]

@MainActor
func settle(_ engine: ChatEngine) async throws {
    struct Timeout: Error {}
    try await withThrowingTaskGroup(of: Void.self) { group in
        group.addTask { @MainActor in for await replying in engine.$replying.values where !replying { return } }
        group.addTask {
            try await Task.sleep(nanoseconds: 5_000_000_000)
            throw Timeout()
        }
        try await group.next()
        group.cancelAll()
    }
}

@MainActor
func engine(_ turns: ScriptedTurns, model: String? = nil, mode: ChatMode = .thinking) -> ChatEngine {
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent("fridaychat-\(UUID().uuidString)")
    let engine = ChatEngine(folder: folder, turns: turns, tools: NoTools(), model: model, context: { nil }, persona: { "You are Friday." })
    engine.mode = mode
    return engine
}

@MainActor
@Test func searchedReplyCarriesThoughtQueriesSourcesAndCitations() async throws {
    let turns = ScriptedTurns([searched])
    let engine = engine(turns)
    engine.send("What is the capital of Norway?")
    try await settle(engine)

    let reply = try #require(engine.chat.messages.last)
    #expect(reply.text == "Oslo is the capital. About 700k people live there.")
    #expect(reply.thought.hasPrefix("**Looking it up**"))
    #expect(reply.thoughtSeconds != nil)
    #expect(reply.queries == ["capital of norway"])
    #expect(reply.sources.map(\.site) == ["wikipedia.org", "snl.no"])
    #expect(reply.sources[1].url.hasSuffix("/b"))
    #expect(reply.citations == [ChatCitation(text: "Oslo is the capital.", sources: [0, 1])])
    #expect(reply.actions == ["Searching the web"])
    #expect(reply.mode == .thinking)

    let call = try #require(turns.calls.first)
    #expect(call.model == "gemini-4-hydrogen")
    let thinking = (call.body["generationConfig"] as? [String: Any])?["thinkingConfig"] as? [String: Any]
    #expect(thinking?["thinkingLevel"] as? String == "high")
    #expect(thinking?["includeThoughts"] as? Bool == true)
    #expect((call.body["toolConfig"] as? [String: Any])?["includeServerSideToolInvocations"] as? Bool == true)
    let tools = call.body["tools"] as? [[String: Any]] ?? []
    #expect(tools.first?["googleSearch"] != nil)
    #expect(tools.contains { $0["urlContext"] != nil })
    let declared = (tools.last?["functionDeclarations"] as? [[String: Any]])?.compactMap { $0["name"] as? String }
    #expect(declared == ["create_image", "ask_question"])
}

@MainActor
@Test func sourcesArriveWhileTheReplyStreams() async throws {
    let meta: [String: Any] = [
        "webSearchQueries": ["oslo weather"],
        "groundingChunks": [
            ["web": ["uri": "https://vertexaisearch.cloud.google.com/grounding-api-redirect/a", "title": "yr.no"]],
            ["web": ["uri": "https://vertexaisearch.cloud.google.com/grounding-api-redirect/b", "title": "met.no"]],
        ],
    ]
    let turns = ScriptedTurns([[
        chunk([["toolCall": ["toolType": "URL_CONTEXT"]]]),
        chunk([["toolCall": ["toolType": "GOOGLE_SEARCH_WEB"]]], grounding: meta),
        chunk([["text": "Sunny in Oslo."]], grounding: meta),
    ]])
    let engine = engine(turns)
    var sourcesBeforeText = false
    let watch = engine.$chat.sink { chat in
        if let reply = chat.messages.last, reply.role != .user, reply.text.isEmpty, !reply.sources.isEmpty {
            sourcesBeforeText = true
        }
    }
    engine.send("Weather in Oslo?")
    try await settle(engine)
    watch.cancel()

    let reply = try #require(engine.chat.messages.last)
    #expect(sourcesBeforeText)
    #expect(reply.text == "Sunny in Oslo.")
    #expect(reply.queries == ["oslo weather"])
    #expect(reply.sources.map(\.site) == ["yr.no", "met.no"])
    #expect(reply.actions == ["Reading the page", "Searching the web"])
}

@MainActor
@Test func explicitModelWinsAndFastThinksLow() async throws {
    let turns = ScriptedTurns([[chunk([["text": "Hi."]])]])
    let engine = engine(turns, model: "custom-model", mode: .fast)
    engine.send("Hello")
    try await settle(engine)
    let call = try #require(turns.calls.first)
    #expect(call.model == "custom-model")
    let thinking = (call.body["generationConfig"] as? [String: Any])?["thinkingConfig"] as? [String: Any]
    #expect(thinking?["thinkingLevel"] as? String == "low")
    #expect(thinking?["includeThoughts"] == nil)
}

@MainActor
@Test func regenerateKeepsVersionsAndEditAnswersAgain() async throws {
    let turns = ScriptedTurns([searched, [chunk([["text": "Second answer."]])], [chunk([["text": "Third answer."]])],
                               [chunk([["text": "Follow-up."]])]])
    let engine = engine(turns)
    let file = ChatFile(name: "notes.txt", mime: "text/plain", data: Data("Oslo notes".utf8))
    engine.send("What is the capital of Norway?", files: [file])
    try await settle(engine)
    let first = try #require(engine.chat.messages.last)

    engine.regenerate(first.id)
    try await settle(engine)
    var reply = try #require(engine.chat.messages.last)
    #expect(engine.chat.messages.count == 2)
    #expect(reply.id == first.id)
    #expect(reply.text == "Second answer.")
    #expect(reply.versions.map(\.text) == [first.text, "Second answer."])
    #expect(reply.version == 1)
    #expect(reply.sources.isEmpty)
    let regenerated = turns.calls[1].body["contents"] as? [[String: Any]] ?? []
    #expect(regenerated.count == 1)
    let sent = regenerated.first?["parts"] as? [[String: Any]] ?? []
    #expect((sent.first?["inlineData"] as? [String: Any])?["mimeType"] as? String == "text/plain")

    engine.showVersion(reply.id, 0)
    engine.rate(reply.id, 1)
    reply = try #require(engine.chat.messages.last)
    #expect(reply.text == first.text)
    #expect(reply.sources.count == 2)
    #expect(reply.versions[0].feedback == 1)
    #expect(reply.versions[1].feedback == 0)

    let question = try #require(engine.chat.messages.first)
    engine.edit(question.id, to: "And Sweden?")
    try await settle(engine)
    #expect(engine.chat.messages.map(\.text) == ["And Sweden?", "Third answer."])
    #expect(engine.chat.messages.last?.versions.isEmpty == true)

    engine.send("Thanks")
    try await settle(engine)
    let history = turns.calls[3].body["contents"] as? [[String: Any]] ?? []
    #expect(history.count == 3)
    #expect(history.allSatisfy { ($0["parts"] as? [[String: Any]] ?? []).allSatisfy { $0["thought"] == nil } })
}

@MainActor
@Test func createImageAddsTheImageToTheReply() async throws {
    let turns = ScriptedTurns([
        [chunk([["functionCall": ["name": "create_image", "args": ["prompt": "a red fox"]]]])],
        [chunk([["inlineData": ["mimeType": "image/jpeg", "data": "aW1hZ2U="]]])],
        [chunk([["text": "Here is your fox."]])],
    ])
    let engine = engine(turns, mode: .fast)
    engine.send("Draw a fox")
    try await settle(engine)
    let reply = try #require(engine.chat.messages.last)
    #expect(reply.images == ["aW1hZ2U="])
    #expect(reply.actions == ["Creating image"])
    #expect(reply.text == "Here is your fox.")
    #expect(turns.calls.map(\.model) == ["gemini-3.5-flash-lite", "gemini-3.1-flash-image", "gemini-3.5-flash-lite"])
}

@MainActor
@Test func searchRenameArchiveAndPin() async throws {
    let turns = ScriptedTurns([[chunk([["text": "Fjords are long, narrow inlets carved by glaciers over many thousands of years."]])],
                               [chunk([["text": "Pasta needs salted water."]])]])
    let engine = engine(turns)
    engine.send("Tell me about fjords")
    try await settle(engine)
    let fjords = engine.chat.id
    engine.newChat()
    engine.send("How do I cook pasta?")
    try await settle(engine)
    let pasta = engine.chat.id

    let hits = engine.search("GLACIERS")
    #expect(hits.map(\.chat) == [fjords])
    #expect(hits.first?.excerpt.lowercased().contains("glaciers") == true)
    #expect(engine.search("cook").map(\.chat) == [pasta])
    #expect(engine.search("").isEmpty)

    await engine.rename(fjords, "Norway trip")
    #expect(engine.search("norway trip").map(\.chat) == [fjords])
    await engine.pin(fjords, true)
    #expect(engine.summaries.first { $0.id == fjords }?.pinned == true)
    await engine.archive(pasta, true)
    #expect(engine.summaries.map(\.id) == [fjords])
    #expect(engine.archived.map(\.id) == [pasta])
    #expect(engine.chat.messages.isEmpty)
    #expect(engine.search("pasta").isEmpty)
}

@Test func deduplicatesResolvedURLsAndRemapsCitations() {
    let sources = [
        ChatSource(url: "https://www.swift.org/blog/swift-6.1/?utm_source=test#top", title: "swift.org", site: "swift.org"),
        ChatSource(url: "https://developer.apple.com/swiftui/", title: "SwiftUI", site: "developer.apple.com", image: "https://developer.apple.com/og.png"),
        ChatSource(url: "https://swift.org/blog/swift-6.1", title: "Swift 6.1 Released", site: "swift.org", image: "https://swift.org/og.png", snippet: "Package traits and concurrency."),
    ]
    let citations = [
        ChatCitation(text: "Swift 6.1 is out.", sources: [0, 2, 1, 0]),
        ChatCitation(text: "Swift 6.1 is out.", sources: [2]),
    ]

    let clean = deduplicatedSourcesAndCitations(sources: sources, citations: citations)
    #expect(clean.sources.count == 2)
    #expect(clean.sources[0].title == "Swift 6.1 Released")
    #expect(clean.sources[0].image == "https://swift.org/og.png")
    #expect(clean.sources[0].snippet == "Package traits and concurrency.")
    #expect(clean.sources[1].site == "developer.apple.com")
    #expect(clean.citations == [ChatCitation(text: "Swift 6.1 is out.", sources: [0, 1])])
}

@MainActor
@Test func groundingDeduplicatesRepeatedChunks() async throws {
    let duplicateTurn: [[String: Any]] = [
        chunk([["text": "Oslo is the capital."]], grounding: [
            "webSearchQueries": ["oslo"],
            "groundingChunks": [
                ["web": ["uri": "https://snl.no/Oslo/", "title": "snl.no"]],
                ["web": ["uri": "https://www.snl.no/Oslo#history", "title": "SNL Oslo"]],
                ["web": ["uri": "https://wikipedia.org/wiki/Oslo", "title": "wikipedia.org"]],
            ],
            "groundingSupports": [
                ["segment": ["text": "Oslo is the capital."], "groundingChunkIndices": [0, 1, 2]],
            ],
        ]),
    ]
    let turns = ScriptedTurns([duplicateTurn])
    let engine = engine(turns)
    engine.send("Tell me about Oslo")
    try await settle(engine)

    let reply = try #require(engine.chat.messages.last)
    #expect(reply.sources.count == 2)
    #expect(reply.sources.map(\.site) == ["snl.no", "wikipedia.org"])
    #expect(reply.citations == [ChatCitation(text: "Oslo is the capital.", sources: [0, 1])])
}

@Test func markdownAnnotationsCollapseSectionPillsAndPlaceSectionImages() {
    let markdown = """
    ## Swift 6.1

    **Swift 6.1** refines concurrency ergonomics across packages.

    - Package traits work in Swift 6.1.

    ## Fjord Pavilions

    Contemporary timber pavilions pair spruce with zinc roofs.
    """
    let sources = [
        ChatSource(url: "https://swift.org/6.1", title: "Swift 6.1", site: "swift.org", image: "https://swift.org/img.png"),
        ChatSource(url: "https://developer.apple.com/swift", title: "Apple Swift", site: "developer.apple.com", image: "https://apple.com/img.png"),
        ChatSource(url: "https://archdaily.com/fjords", title: "Fjord Pavilions", site: "archdaily.com", image: "https://archdaily.com/img.png"),
    ]
    let citations = [
        ChatCitation(text: "Swift 6.1 refines concurrency ergonomics", sources: [0, 1]),
        ChatCitation(text: "Package traits work in Swift 6.1", sources: [0]),
        ChatCitation(text: "Contemporary timber pavilions pair spruce", sources: [2, 0]),
    ]

    let blocks = Markdown.blocks(markdown)
    let annotations = Markdown.annotate(blocks: blocks, citations: citations, sources: sources)

    #expect(blocks.count == 5)
    #expect(annotations[0].pillSources.isEmpty)
    #expect(annotations[0].sectionImages.map(\.site) == ["swift.org", "developer.apple.com"])
    #expect(annotations[1].pillSources.map(\.site) == ["swift.org", "developer.apple.com"])
    #expect(annotations[1].sectionImages.isEmpty)
    #expect(annotations[2].pillSources.isEmpty)
    #expect(annotations[3].sectionImages.map(\.site) == ["archdaily.com"])
    #expect(annotations[4].pillSources.map(\.site) == ["archdaily.com", "swift.org"])
}

@Test func chatQuestionAndAgentEventCodableRoundTrip() throws {
    let snakeJSON = Data("""
    {
      "id": "evt-1",
      "kind": "agent_question",
      "agent": "omo",
      "session_id": "sess-42",
      "session_title": "FRIDAY",
      "cwd": "/tmp/friday",
      "surface": "ios",
      "preview": "Pick a storage format",
      "summary": "Need your call on storage",
      "created_at": 1700000000,
      "questions": [
        {
          "id": "q1",
          "header": "Storage",
          "question": "Which format?",
          "multi_select": true,
          "options": [
            { "label": "JSON" },
            { "label": "SQLite", "description": "Faster indexing" }
          ]
        }
      ]
    }
    """.utf8)

    let decoded = try JSONDecoder().decode(AgentEventItem.self, from: snakeJSON)
    #expect(decoded.id == "evt-1")
    #expect(decoded.sessionId == "sess-42")
    #expect(decoded.sessionTitle == "FRIDAY")
    #expect(decoded.createdAt == 1_700_000_000)
    #expect(decoded.questions.count == 1)
    #expect(decoded.questions[0].multiSelect == true)
    #expect(decoded.questions[0].options == [
        ChatQuestionOption(label: "JSON", description: ""),
        ChatQuestionOption(label: "SQLite", description: "Faster indexing"),
    ])

    let reencoded = try JSONEncoder().encode(decoded)
    let roundTripped = try JSONDecoder().decode(AgentEventItem.self, from: reencoded)
    #expect(roundTripped == decoded)
}

@MainActor
@Test func askQuestionResolvesWhenAnswered() async throws {
    let turns = ScriptedTurns([
        [chunk([[
            "functionCall": [
                "name": "ask_question",
                "args": [
                    "title": "Rollout",
                    "questions": [[
                        "id": "mode",
                        "header": "Mode",
                        "question": "How should we ship?",
                        "multi_select": false,
                        "options": [
                            ["label": "Now", "description": "Ship immediately"],
                            ["label": "Later"],
                        ],
                    ]],
                ],
            ],
        ]])],
        [chunk([["text": "Shipping now."]])],
    ])
    let chatEngine = engine(turns, mode: .fast)
    var presented: PendingChatQuestion?
    chatEngine.onQuestionPresented = { pending in
        presented = pending
        Task { @MainActor in
            chatEngine.submitQuestionAnswer(
                ["mode": ChatQuestionAnswer(selected: ["Now"], text: "go ahead")],
                text: "go ahead"
            )
        }
    }

    chatEngine.send("Ship it")
    try await settle(chatEngine)

    #expect(presented?.title == "Rollout")
    #expect(presented?.questions.first?.id == "mode")
    #expect(chatEngine.pendingQuestion == nil)
    #expect(chatEngine.chat.messages.last?.text == "Shipping now.")

    let secondCall = try #require(turns.calls.dropFirst().first)
    let contents = secondCall.body["contents"] as? [[String: Any]] ?? []
    let lastParts = contents.last?["parts"] as? [[String: Any]] ?? []
    let fnResponse = lastParts.first?["functionResponse"] as? [String: Any]
    let response = fnResponse?["response"] as? [String: Any]
    #expect(fnResponse?["name"] as? String == "ask_question")
    #expect(response?["status"] as? String == "answered")
    #expect(response?["text"] as? String == "go ahead")
    let answers = response?["answers"] as? [String: [String: Any]]
    #expect(answers?["mode"]?["selected"] as? [String] == ["Now"])
}

@MainActor
@Test func askQuestionCancelsCleanlyOnCancelAndStop() async throws {
    let cancelTurns = ScriptedTurns([
        [chunk([[
            "functionCall": [
                "name": "ask_question",
                "args": [
                    "questions": [[
                        "id": "q1",
                        "question": "Continue?",
                        "options": [["label": "Yes"]],
                    ]],
                ],
            ],
        ]])],
        [chunk([["text": "Okay, skipped."]])],
    ])
    let cancelEngine = engine(cancelTurns, mode: .fast)
    cancelEngine.onQuestionPresented = { _ in
        Task { @MainActor in cancelEngine.cancelQuestion() }
    }
    cancelEngine.send("Ask me")
    try await settle(cancelEngine)
    #expect(cancelEngine.pendingQuestion == nil)
    #expect(cancelEngine.chat.messages.last?.text == "Okay, skipped.")
    let cancelParts = (cancelTurns.calls[1].body["contents"] as? [[String: Any]])?.last?["parts"] as? [[String: Any]]
    let cancelResp = (cancelParts?.first?["functionResponse"] as? [String: Any])?["response"] as? [String: Any]
    #expect(cancelResp?["status"] as? String == "cancelled")

    let stopTurns = ScriptedTurns([
        [chunk([[
            "functionCall": [
                "name": "ask_question",
                "args": [
                    "questions": [[
                        "id": "q1",
                        "question": "Continue?",
                        "options": [["label": "Yes"]],
                    ]],
                ],
            ],
        ]])],
    ])
    let stopEngine = engine(stopTurns, mode: .fast)
    stopEngine.onQuestionPresented = { _ in
        Task { @MainActor in stopEngine.stop() }
    }
    stopEngine.send("Ask and stop")
    try await settle(stopEngine)
    #expect(stopEngine.pendingQuestion == nil)
    #expect(!stopEngine.replying)
}

@Test func facePreferencesRoundTripAndLastWriteWins() throws {
    let suite = "friday.test.face.\(UUID().uuidString)"
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }

    let initial = FaceSettings.current(defaults: defaults)
    #expect(initial.avatar == .classic)
    #expect(initial.color == .white)
    #expect(initial.mood == .happy)
    #expect(initial.updated == 0)

    let saved = FaceSettings.recordLocalChange(avatar: .sparkle, color: .lavender, mood: .playful, now: 100, defaults: defaults)
    let encoded = try JSONEncoder().encode(saved)
    let decoded = try JSONDecoder().decode(FacePreferences.self, from: encoded)
    #expect(decoded == saved)

    let older = FacePreferences(avatar: .pixel, color: .amber, mood: .calm, updated: 50)
    #expect(FaceSettings.applyRemote(older, defaults: defaults) == false)
    #expect(FaceSettings.current(defaults: defaults) == saved)

    let newer = FacePreferences(avatar: .glow, color: .sky, mood: .sassy, updated: 200)
    #expect(FaceSettings.applyRemote(newer, defaults: defaults) == true)
    #expect(FaceSettings.current(defaults: defaults) == newer)
}

@MainActor
final class ScreenTools: ChatTools {
    func declarations() async -> [[String: Any]] { [["name": "look_at_screen", "description": "Look"]] }
    func label(_ name: String, _ arguments: [String: Any]) -> String { "Looking" }
    func run(_ name: String, _ arguments: [String: Any]) async -> [String: Any] { ["status": "ok", "image": "c2hvdA=="] }
}

@MainActor
@Test func screenshotsGoAsUserImagesAndThePromptIsBuiltOncePerTurn() async throws {
    let turns = ScriptedTurns([[chunk([["functionCall": ["name": "look_at_screen", "args": [String: Any]()]]])], [chunk([["text": "I see it."]])]])
    var built = 0
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent("fridaychat-\(UUID().uuidString)")
    let glance: [[String: Any]] = [["inlineData": ["mimeType": "image/jpeg", "data": "Z2xhbmNl"]]]
    let engine = ChatEngine(folder: folder, turns: turns, tools: ScreenTools(), context: { nil }, attach: { glance },
                            persona: { built += 1; return "You are Friday." })
    engine.send("What is this?")
    try await settle(engine)

    #expect(engine.chat.messages.last?.text == "I see it.")
    #expect(built == 1)
    let asked = try #require((turns.calls.first?.body["contents"] as? [[String: Any]])?.last?["parts"] as? [[String: Any]])
    #expect(asked.first?["text"] as? String == "What is this?")
    #expect((asked.last?["inlineData"] as? [String: Any])?["data"] as? String == "Z2xhbmNl")
    let answered = try #require((turns.calls.last?.body["contents"] as? [[String: Any]])?.last)
    let parts = answered["parts"] as? [[String: Any]] ?? []
    #expect(answered["role"] as? String == "user")
    let response = (parts.first?["functionResponse"] as? [String: Any])?["response"] as? [String: Any]
    #expect(response?["status"] as? String == "ok")
    #expect(response?["image"] == nil)
    #expect((parts.last?["inlineData"] as? [String: Any])?["data"] as? String == "c2hvdA==")
    #expect(engine.chat.messages.first?.images.isEmpty == true)
}

@MainActor
@Test func aReplyWithoutTextFailsVisibly() async throws {
    let turns = ScriptedTurns([[chunk([["text": "Hmm.", "thought": true]])]])
    let engine = engine(turns)
    engine.send("Hello?")
    try await settle(engine)
    #expect(engine.failure == "Friday returned no answer")
    #expect(engine.chat.messages.map(\.role) == [.user])
}

@MainActor
@Test func autoAnswersOnFlashLiteAndHandsHardTurnsToHydrogen() async throws {
    let turns = ScriptedTurns([
        [chunk([["functionCall": ["name": "think_harder", "args": [String: Any]()]]])],
        [chunk([["text": "Here is the plan."]])],
    ])
    let engine = engine(turns, mode: .fast)
    engine.send("Plan a trip")
    try await settle(engine)

    #expect(engine.chat.messages.last?.text == "Here is the plan.")
    #expect(engine.chat.messages.last?.actions == ["Thinking harder"])
    #expect(turns.calls.map(\.model) == ["gemini-3.5-flash-lite", "gemini-4-hydrogen"])
    let levels = turns.calls.map { (($0.body["generationConfig"] as? [String: Any])?["thinkingConfig"] as? [String: Any])?["thinkingLevel"] as? String }
    #expect(levels == ["minimal", "high"])
    let declared = ((turns.calls[0].body["tools"] as? [[String: Any]])?.last?["functionDeclarations"] as? [[String: Any]])?.compactMap { $0["name"] as? String }
    #expect(declared?.contains("think_harder") == true)
}

@MainActor
final class BarrierTools: ChatTools {
    private var firstStarted: CheckedContinuation<Void, Never>?
    private var secondStarted: CheckedContinuation<Void, Never>?
    private(set) var overlapObserved = false

    func declarations() async -> [[String: Any]] {
        [["name": "first", "description": "First"], ["name": "second", "description": "Second"]]
    }

    func label(_ name: String, _ arguments: [String: Any]) -> String { name }

    func run(_ name: String, _ arguments: [String: Any]) async -> [String: Any] {
        if name == "first" {
            await withCheckedContinuation { (cont: CheckedContinuation<Void, Never>) in
                if let waiting = secondStarted {
                    secondStarted = nil
                    overlapObserved = true
                    waiting.resume()
                    cont.resume()
                } else {
                    firstStarted = cont
                }
            }
            return ["status": "ok", "order": 1]
        }
        if let waiting = firstStarted {
            firstStarted = nil
            overlapObserved = true
            waiting.resume()
        } else {
            await withCheckedContinuation { (cont: CheckedContinuation<Void, Never>) in
                secondStarted = cont
            }
        }
        return ["status": "ok", "order": 2]
    }
}

@MainActor
@Test func multipleToolCallsRunConcurrentlyAndPreserveOrder() async throws {
    let tools = BarrierTools()
    let turns = ScriptedTurns([
        [chunk([
            ["functionCall": ["id": "c1", "name": "first", "args": [String: Any]()]],
            ["functionCall": ["id": "c2", "name": "second", "args": [String: Any]()]],
        ])],
        [chunk([["text": "Both done."]])],
    ])
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent("fridaychat-\(UUID().uuidString)")
    let chatEngine = ChatEngine(folder: folder, turns: turns, tools: tools, context: { nil }, persona: { "You are Friday." })
    chatEngine.send("Run both")
    try await settle(chatEngine)

    #expect(tools.overlapObserved == true)
    #expect(chatEngine.chat.messages.last?.text == "Both done.")
    let parts = (turns.calls.last?.body["contents"] as? [[String: Any]])?.last?["parts"] as? [[String: Any]] ?? []
    let names = parts.compactMap { ($0["functionResponse"] as? [String: Any])?["name"] as? String }
    let ids = parts.compactMap { ($0["functionResponse"] as? [String: Any])?["id"] as? String }
    #expect(names == ["first", "second"])
    #expect(ids == ["c1", "c2"])
}
