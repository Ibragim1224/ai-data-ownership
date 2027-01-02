import Foundation
import Testing
@testable import AIDataOwnershipCore

// All Grok data here is fake: invented text, example.invalid links, and the
// test SSNs 123-45-6789 / 234-56-7890. The real format is unverified, so these
// fixtures are reconstructed, not copied from a real export.

func grokFixture(_ name: String = "grok-backend") throws -> URL {
    try #require(
        Bundle.module.url(forResource: name, withExtension: "json", subdirectory: "Fixtures"),
        "Missing fixture \(name).json"
    )
}

/// Seconds since 1970 as a date, for expectations.
private func at(_ seconds: Double) -> Date { Date(timeIntervalSince1970: seconds) }

private func parse(_ json: String) throws -> GrokExport {
    try GrokExportParser.parse(data: Data(json.utf8))
}

@Suite("Grok export parser")
struct GrokExportParserTests {

    // MARK: Normal export

    @Test func fixtureIsParsed() throws {
        let export = try GrokExportParser.parse(contentsOf: grokFixture())
        #expect(export.conversations.map(\.id) == ["g-0001", "g-0002"])
        #expect(export.conversations.map(\.title) == ["Trip planning", "My SSN 123-45-6789 question"])
        #expect(export.thinkingTraceCount == 1)
        // steps + web_search_results (r-2) and card_attachments_json (r-4).
        #expect(export.skippedFieldCount == 3)
        #expect(export.assetFileCount == 0)

        let trip = export.conversations[0]
        #expect(trip.createdAt == at(1_739_188_800))
        #expect(trip.updatedAt == at(1_739_188_804.5))
        // Sorted by time (r-3 comes before r-2 in the file); both branches of r-1 are kept;
        // the thinking trace follows its answer; r-4 (empty message) is left out.
        #expect(trip.messages.map(\.id) == ["r-1", "r-2", "r-2#thinking", "r-3"])
        #expect(trip.messages.map(\.role) == [.user, .assistant, .assistant, .assistant])
        #expect(trip.messages.map(\.createdAt) == [at(1_739_188_801), at(1_739_188_802), at(1_739_188_802), at(1_739_188_803)])
        #expect(trip.messages[2].text == "The user wants ideas for a short trip.")
        #expect(trip.messages.map(GrokExportParser.isThinkingTrace) == [false, false, true, false])

        let ssn = export.conversations[1]
        // ISO string and {"$date": {"$numberLong": ...}} on the conversation itself.
        #expect(ssn.createdAt == at(1_739_266_200))
        #expect(ssn.updatedAt == at(1_739_266_205))
        // "Human" (capital H) is the user; a missing sender is the assistant.
        // r-6 has a bad date, so it goes to the end; r-7's missing parent is fine.
        #expect(ssn.messages.map(\.id) == ["r-5", "r-7", "r-6"])
        #expect(ssn.messages.map(\.role) == [.user, .assistant, .assistant])
        #expect(ssn.messages[2].createdAt == nil)
    }

    @Test func parseFileMatchesParseData() throws {
        let url = try grokFixture()
        #expect(try GrokExportParser.parse(contentsOf: url) == GrokExportParser.parse(data: Data(contentsOf: url)))
    }

    @Test func shareLinksAndUserIDsNeverAppear() throws {
        let export = try GrokExportParser.parse(contentsOf: grokFixture())
        let report = try AIDataOwnershipCore.scanGrokExport(contentsOf: grokFixture(), includeAssistantMessages: true)
        var everything = String(decoding: try JSONEncoder().encode(report), as: UTF8.self)
        for chat in export.conversations {
            everything += chat.id + chat.title
            for message in chat.messages { everything += message.id + message.text }
        }
        #expect(!everything.contains("example.invalid"))
        #expect(!everything.contains("fake-user-1"))
        // Skipped fields are not in the messages either.
        #expect(!everything.contains("Fake step text"))
        #expect(!everything.contains("fake-image-card"))
    }

    @Test(arguments: ["human", "Human", "HUMAN", "hUmAn", "user", "User"])
    func humanSenderInAnyCaseIsTheUser(sender: String) throws {
        let json = #"{"conversations":[{"responses":[{"response":{"message":"hi","sender":"\#(sender)"}}]}]}"#
        #expect(try parse(json).conversations.first?.messages.first?.role == .user)
    }

    @Test(arguments: [#""assistant""#, #""grok""#, #""""#, "null", "42"])
    func anyOtherSenderIsTheAssistant(sender: String) throws {
        let json = #"{"conversations":[{"responses":[{"response":{"message":"hi","sender":\#(sender)}}]}]}"#
        #expect(try parse(json).conversations.first?.messages.first?.role == .assistant)
    }

    // MARK: Dates

    /// (JSON value, expected seconds since 1970). Both timestamp forms, and variants.
    static let goodDates: [(String, Double)] = [
        (#""2025-02-10T12:00:01Z""#, 1_739_188_801),
        (#""2025-02-10T12:00:01.250Z""#, 1_739_188_801.25),
        (#"{"$date":{"$numberLong":"1739188801000"}}"#, 1_739_188_801),
        (#"{"$date":{"$numberLong":1739188801000}}"#, 1_739_188_801),
        (#"{"$date":{"$numberLong":"1739188801500"}}"#, 1_739_188_801.5),
        (#"{"$date":"2025-02-10T12:00:01Z"}"#, 1_739_188_801),
        (#"{"$date":1739188801000}"#, 1_739_188_801),
    ]

    @Test(arguments: goodDates.indices)
    func dateForms(index: Int) throws {
        let (json, seconds) = Self.goodDates[index]
        let value = try JSONSerialization.jsonObject(with: Data(json.utf8), options: .fragmentsAllowed)
        #expect(GrokExportParser.date(value) == at(seconds))
    }

    @Test(arguments: [
        "null", "{}", "[1]", "42", #""""#, #""not a date""#, #""2025-02-10""#,
        #"{"$date":null}"#, #"{"$date":{}}"#, #"{"$date":"soon"}"#,
        #"{"$date":{"$numberLong":"abc"}}"#, #"{"$date":{"$numberLong":""}}"#,
        #"{"$date":{"$numberLong":"1.5"}}"#, #"{"$date":{"$numberLong":null}}"#,
        #"{"$date":{"$numberLong":"99999999999999999999999"}}"#,
        #"{"$date":{"$numberLong":"9999999999999999"}}"#, // past the year 9999
        #"{"$numberLong":"1739188801000"}"#, // no $date
        #"{"$date":true}"#, #"{"$date":false}"#, // booleans are not dates
        #"{"$date":{"$numberLong":true}}"#, #"{"$date":{"$numberLong":false}}"#,
    ])
    func badDatesGiveNil(json: String) throws {
        let value = try JSONSerialization.jsonObject(with: Data(json.utf8), options: .fragmentsAllowed)
        #expect(GrokExportParser.date(value) == nil)
    }

    /// `{"$date": true}` must not become 1 ms after 1970 (review feedback on #45).
    @Test func booleansAndZeroAreNoDates() throws {
        let values = try JSONSerialization.jsonObject(
            with: Data(#"[{"$date":true},{"$date":false},{"$date":0},{"$date":1000}]"#.utf8)) as? [Any]
        let dates = try #require(values).map { GrokExportParser.date($0) }
        #expect(dates == [nil, nil, nil, nil])   // 1970 is no real chat date

        let flags = try #require(try JSONSerialization.jsonObject(with: Data("[true, false, 0, 1, 1.5]".utf8)) as? [NSNumber])
        #expect(flags.map(GrokExportParser.isJSONBoolean) == [true, true, false, false, false])
    }

    /// The same inside a whole export: the message keeps no date at all.
    @Test func booleanDateInAnExportGivesNoDate() throws {
        let json = #"{"conversations":[{"conversation":{"id":"c1","create_time":{"$date":true}},"responses":[{"response":{"_id":"r1","sender":"human","message":"Fake hi","create_time":{"$date":true}}}]}]}"#
        let chat = try #require(try GrokExportParser.parse(data: Data(json.utf8)).conversations.first)
        #expect(chat.createdAt == nil)
        #expect(chat.messages.map(\.createdAt) == [nil])
    }

    @Test func missingDateGivesNil() {
        #expect(GrokExportParser.date(nil) == nil)
    }

    // MARK: Odd shapes

    @Test func emptyAndImageOnlyResponsesDoNotCrash() throws {
        let json = #"""
        {"conversations":[{"conversation":{"id":"c"},"responses":[
          {"response":{"_id":"a","message":"","sender":"assistant"}},
          {"response":{"_id":"b","message":"   \n ","sender":"assistant"}},
          {"response":{"_id":"c","sender":"assistant","generated_image_urls":["x"]}},
          {"response":{"_id":"d","message":null}},
          {"response":{"_id":"e","message":42}},
          {"response":{"_id":"f","message":"","thinking_trace":"only thinking"}}
        ]}]}
        """#
        let chat = try #require(try parse(json).conversations.first)
        #expect(chat.messages.map(\.id) == ["f#thinking"])
    }

    @Test func missingFieldsGetFallbacks() throws {
        // No conversation object, no ids, no title, no dates.
        let json = #"{"conversations":[{"responses":[{"response":{"message":"one"}},{"response":{"message":"two"}}]}]}"#
        let chat = try #require(try parse(json).conversations.first)
        #expect(chat.id == "conversation-0")
        #expect(chat.title == "")
        #expect(chat.createdAt == nil && chat.updatedAt == nil)
        #expect(chat.messages.map(\.id) == ["response-0", "response-1"])
        #expect(chat.messages.map(\.text) == ["one", "two"])
    }

    @Test(arguments: [
        #"{"conversations":[]}"#,
        #"{"conversations":null}"#,
        #"{"conversations":[], "projects":[{"x":1}], "tasks":null, "media_posts":"?"}"#,
    ])
    func noConversations(json: String) throws {
        #expect(try parse(json).conversations.isEmpty)
    }

    @Test func oddEntriesAreSkipped() throws {
        let json = #"""
        {"conversations":[1, null, "x", [], {},
          {"conversation":"not an object","responses":null},
          {"conversation":{"id":"ok","title":42},"responses":[1, null, {}, {"response":"x"}, {"response":{"message":"kept"}}],
           "unknown_key":{"deep":[1,2,3]}}
        ]}
        """#
        let export = try parse(json)
        #expect(export.conversations.map(\.id) == ["conversation-4", "conversation-5", "ok"])
        #expect(export.conversations.map(\.messages.count) == [0, 0, 1])
        #expect(export.conversations[2].title == "")
    }

    @Test(arguments: ["{}", #"{"projects":[]}"#, "[]", #"[{"conversations":[]}]"#, #""text""#, "42", "null",
                      #"{"conversations":5}"#, #"{"conversations":"x"}"#, #"{"conversations":{}}"#])
    func validJSONOfAnotherShapeThrows(json: String) {
        #expect(throws: GrokExportError.notAGrokExport) { try parse(json) }
    }

    @Test(arguments: ["", "   ", "nope", "{", #"{"conversations":["#, #"{"conversations":[{"a":}]}"#,
                      #"{"conversations":[]} extra"#, #"{"conversations":[{"responses":[{"response":{]}]}"#])
    func brokenJSONThrowsInvalidJSON(json: String) {
        #expect(throws: GrokExportError.invalidJSON) { try parse(json) }
    }

    @Test func truncatedAtEveryPointFailsCleanly() throws {
        let data = try Data(contentsOf: grokFixture())
        let end = data.count - 2 // every cut is before the closing "}"
        for cut in stride(from: 0, to: end, by: 5) {
            #expect(throws: GrokExportError.invalidJSON) {
                try GrokExportParser.parse(data: data.prefix(cut))
            }
        }
    }

    @Test func errorTextNeverContainsContent() {
        for error in [GrokExportError.invalidJSON, .notAGrokExport, .conversationFileNotFound, .fileNotFound] {
            #expect(!error.description.isEmpty)
            #expect(!error.description.contains("example.invalid"))
        }
    }

    // MARK: Report

    @Test func fakeSSNsInUserMessageAndReplyAreFoundAndMasked() throws {
        let data = try Data(contentsOf: grokFixture())

        // Default: only the user's own messages are scanned.
        let userOnly = try AIDataOwnershipCore.scanGrokExport(data: data)
        #expect(userOnly.source == "grok")
        #expect(userOnly.conversationCount == 2)
        #expect(userOnly.messageCount == 7)
        #expect(userOnly.userMessageCount == 2)
        #expect(userOnly.firstMessageDate == at(1_739_188_801))
        #expect(userOnly.findings.filter { $0.kind == .ssn }.map(\.messageId) == ["r-5"])

        // With replies: the SSN in Grok's reply is found too.
        let report = try AIDataOwnershipCore.scanGrokExport(data: data, includeAssistantMessages: true)
        let ssns = report.findings.filter { $0.kind == .ssn }
        #expect(ssns.map(\.messageId) == ["r-5", "r-6"])
        #expect(ssns.map(\.maskedValue) == ["***-**-6789", "***-**-7890"])
        // The title is masked too.
        #expect(ssns.allSatisfy { $0.conversationTitle == "My SSN ***-**-6789 question" })

        let encoded = String(decoding: try JSONEncoder().encode(report), as: UTF8.self)
        #expect(!encoded.contains("123-45-6789"))
        #expect(!encoded.contains("234-56-7890"))
        #expect(encoded.contains(#""source":"grok""#))
    }

    @Test func thinkingTraceIsScannedWithReplies() throws {
        let json = #"{"conversations":[{"responses":[{"response":{"_id":"r","message":"ok","sender":"assistant","thinking_trace":"They said their SSN is 123-45-6789."}}]}]}"#
        let report = try AIDataOwnershipCore.scanGrokExport(data: Data(json.utf8), includeAssistantMessages: true)
        #expect(report.findings.filter { $0.kind == .ssn }.map(\.messageId) == ["r#thinking"])
        let userOnly = try AIDataOwnershipCore.scanGrokExport(data: Data(json.utf8))
        #expect(userOnly.findings.isEmpty)
    }

    @Test func otherReportsKeepTheirSource() throws {
        #expect(try AIDataOwnershipCore.scanChatGPTExport(data: Data("[]".utf8)).source == "chatgpt")
        #expect(try AIDataOwnershipCore.scanClaudeExport(data: Data("[]".utf8)).source == "claude")
    }
}

// MARK: - Hardening

/// Builds a fake Grok export: `conversations` chats with `responses` responses
/// each, every message about `textBytes` long.
func makeFakeGrokExport(conversations: Int, responses: Int, textBytes: Int) -> Data {
    let filler = String(repeating: "lorem ipsum ", count: max(1, textBytes / 12))
    var out = #"{"conversations":["#
    out.reserveCapacity(conversations * responses * (textBytes + 200) + 64)
    for c in 0..<conversations {
        if c > 0 { out += "," }
        out += #"{"conversation":{"id":"fake-\#(c)","title":"Fake chat \#(c)","create_time":"2025-01-01T00:00:00Z"},"responses":["#
        for r in 0..<responses {
            if r > 0 { out += "," }
            let sender = r % 2 == 0 ? "human" : "assistant"
            out += #"{"response":{"_id":"m\#(r)","sender":"\#(sender)","message":"Fake \#(r). \#(filler)","create_time":{"$date":{"$numberLong":"\#(1_735_689_600_000 + r)"}}},"share_link":null}"#
        }
        out += "]}"
    }
    out += #"],"projects":[],"tasks":[],"media_posts":[]}"#
    return Data(out.utf8)
}

@Suite("Grok export parser: hardening")
struct GrokExportParserHardeningTests {

    @Test(.timeLimit(.minutes(2)))
    func manyConversations() throws {
        let data = makeFakeGrokExport(conversations: 500, responses: 20, textBytes: 300)
        let export = try GrokExportParser.parse(data: data)
        #expect(export.conversations.count == 500)
        #expect(export.conversations.map(\.messages.count).reduce(0, +) == 500 * 20)
        #expect(export.conversations.last?.id == "fake-499")
    }

    /// One 64 MB conversation is read response by response, and nothing is dropped.
    @Test(.timeLimit(.minutes(2)))
    func hugeSingleConversation() throws {
        let data = makeFakeGrokExport(conversations: 1, responses: 1_000, textBytes: 64 * 1024)
        #expect(data.count > 60_000_000)

        let start = ContinuousClock.now
        let chat = try #require(try GrokExportParser.parse(data: data).conversations.first)
        let seconds = Double((ContinuousClock.now - start).components.seconds)
        #expect(chat.messages.count == 1_000)
        #expect(chat.messages.last?.id == "m999")
        #expect(chat.messages.allSatisfy { $0.text.utf8.count > 60_000 })
        // Loose limit: GitHub's macOS runners are slow; this only catches hangs or quadratic work.
        #expect(seconds < 60)
    }

    /// A single 8 MB message is kept whole.
    @Test func hugeSingleMessageIsNotSkipped() throws {
        let big = String(repeating: "x", count: 8 * 1024 * 1024)
        let json = #"{"conversations":[{"responses":[{"response":{"message":"SSN 123-45-6789 \#(big)y","sender":"human"}}]}]}"#
        let message = try #require(try parse(json).conversations.first?.messages.first)
        #expect(message.text.utf8.count == "SSN 123-45-6789 ".utf8.count + big.utf8.count + 1)
        #expect(message.text.hasSuffix("y"))
    }

    @Test func longTitleAndManySkippedFields() throws {
        // 20,000-character title and 5,000 responses with only skipped fields.
        let title = String(repeating: "t", count: 20_000)
        let skipped = Array(repeating: #"{"response":{"message":"","steps":[{"text":"s"}]}}"#, count: 5_000).joined(separator: ",")
        let json = #"{"conversations":[{"conversation":{"id":"a","title":"\#(title)"},"responses":[\#(skipped),{"response":{"message":"hi"}}]}]}"#
        let export = try parse(json)
        #expect(export.conversations.first?.title.count == 20_000)
        #expect(export.skippedFieldCount == 5_000)
        #expect(export.conversations.first?.messages.map(\.text) == ["hi"])
    }

    @Test func deepNestingDoesNotCrash() {
        // Very deep brackets in unknown fields: an error or a result, but no crash.
        let deep = String(repeating: "[", count: 10_000) + String(repeating: "]", count: 10_000)
        _ = try? parse(#"{"conversations":[{"extra":\#(deep),"responses":[]}]}"#)
        _ = try? parse(#"{"conversations":[{"responses":[{"response":{"steps":\#(deep)}}]}]}"#)
        _ = try? parse(#"{"projects":\#(deep),"conversations":[]}"#)
    }
}
