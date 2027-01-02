import Foundation
import Testing
@testable import AIDataOwnershipCore

// All Claude data here is fake: invented names, example.invalid emails, and
// the test SSNs 123-45-6789 / 234-56-7890.

func claudeFixture(_ name: String) throws -> URL {
    try #require(
        Bundle.module.url(forResource: name, withExtension: "json", subdirectory: "Fixtures"),
        "Missing fixture \(name).json"
    )
}

/// "2025-03-01T10:00:00Z" style date for expectations.
private func utc(_ year: Int, _ month: Int, _ day: Int, _ hour: Int, _ minute: Int, _ second: Double) -> Date {
    var parts = DateComponents()
    (parts.year, parts.month, parts.day, parts.hour, parts.minute) = (year, month, day, hour, minute)
    let whole = ScanReport.utcCalendar.date(from: parts)!
    return whole.addingTimeInterval(second)
}

@Suite("Claude export parser")
struct ClaudeExportParserTests {

    // MARK: Normal export

    @Test func simpleExport() throws {
        let export = try ClaudeExportParser.parse(contentsOf: claudeFixture("claude-simple"))
        #expect(export.conversations.map(\.id) == ["c-0001", "c-0002"])
        #expect(export.skippedBlockCount == 1) // the "thinking" block

        let trip = export.conversations[0]
        #expect(trip.title == "Trip planning for Alex Example")
        #expect(trip.createdAt == utc(2025, 3, 1, 10, 0, 0.123456))
        #expect(trip.updatedAt == utc(2025, 3, 1, 10, 5, 0.654321))
        #expect(trip.messages.map(\.id) == ["m-1", "m-2"])
        #expect(trip.messages.map(\.role) == [.user, .assistant])
        #expect(trip.messages[0].text == "Plan a trip to Example City.")
        // Text blocks are joined in order; the thinking block is not included.
        #expect(trip.messages[1].text == "Here is a plan.\nDay 1: walk around.")
        #expect(trip.messages[1].createdAt == utc(2025, 3, 1, 10, 0, 5.5))

        let ssnChat = export.conversations[1]
        // "Human" / "ASSISTANT": sender is matched in any letter case.
        #expect(ssnChat.messages.map(\.role) == [.user, .assistant])
        // Pasted attachment text is added to the message.
        #expect(ssnChat.messages[0].text == "Is it safe to share my SSN 123-45-6789 here?\nTax form notes. SSN: 234-56-7890")
        // No content blocks: the plain "text" field is used.
        #expect(ssnChat.messages[1].text == "No, please do not share it. Contact help@example.invalid instead.")
    }

    @Test func parseFileMatchesParseData() throws {
        let url = try claudeFixture("claude-simple")
        #expect(try ClaudeExportParser.parse(contentsOf: url) == ClaudeExportParser.parse(data: Data(contentsOf: url)))
    }

    // MARK: Blocks and attachments

    @Test func nonTextBlocksAreSkippedAndCounted() throws {
        let export = try ClaudeExportParser.parse(contentsOf: claudeFixture("claude-blocks"))
        let messages = try #require(export.conversations.first).messages
        // b-4 has only a tool call and no text, so it is left out.
        #expect(messages.map(\.id) == ["b-1", "b-2", "b-3"])
        // Only the text block; the "text" field is ignored when a text block exists.
        #expect(messages[0].text == "Visible text.")
        // No text block: falls back to "text".
        #expect(messages[1].text == "Fallback text.")
        // Empty text block: falls back to "text"; repeated attachment text is added once.
        #expect(messages[2].text == "Repeat me\nExtra note")
        // b-1: thinking, tool_use, tool_result, image, document, injected_prompt_block,
        // an unknown type, a string, null, and an object without a type = 10.
        // b-2 and b-4: one tool_use each = 2.
        #expect(export.skippedBlockCount == 12)
        // Skipped content never leaks into the text.
        for message in messages {
            for hidden in ["fake thought", "fake tool output", "fake document", "fake injected prompt", "from the future", "ZmFrZQ=="] {
                #expect(!message.text.contains(hidden))
            }
        }
    }

    // MARK: Branches

    @Test func allBranchesAreKeptInArrayOrder() throws {
        let chat = try #require(try ClaudeExportParser.parse(contentsOf: claudeFixture("claude-branches")).conversations.first)
        // Edits, retries, a missing parent, and a self-parent: all kept, in file order.
        #expect(chat.messages.map(\.id) == ["a", "b", "c", "d", "e"])
    }

    // MARK: Missing and odd fields

    @Test func missingAndNullFieldsAreTolerated() throws {
        let export = try ClaudeExportParser.parse(contentsOf: claudeFixture("claude-missing-fields"))
        // The two non-object entries (42 and a string) are skipped.
        #expect(export.conversations.map(\.id) == ["c-nulls", "c-empty-name", "conversation-2", "c-null-messages"])

        let nulls = export.conversations[0]
        #expect(nulls.title == "")
        #expect(nulls.createdAt == nil)
        #expect(nulls.updatedAt == nil)
        // Empty messages and the non-object entry are left out; a missing uuid gets a fallback id.
        #expect(nulls.messages.map(\.id) == ["n-1", "n-2", "message-2"])
        #expect(nulls.messages.map(\.role) == [.user, .unknown, .unknown])
        // Bad, impossible, and non-string dates give nil.
        #expect(nulls.messages.allSatisfy { $0.createdAt == nil })

        // Empty-name conversations are kept.
        #expect(export.conversations[1].title == "")
        #expect(export.conversations[1].createdAt == utc(2025, 1, 1, 0, 0, 0))
        #expect(export.conversations[1].messages.isEmpty)
        #expect(export.conversations[2].title == "No uuid and no chat_messages")
        #expect(export.conversations[3].messages.isEmpty)
    }

    @Test(arguments: [
        ("2025-03-01T10:00:00Z", 0.0),
        ("2025-03-01T10:00:00.5Z", 0.5),
        ("2025-03-01T10:00:00.123Z", 0.123),
        ("2025-03-01T10:00:00.123456Z", 0.123456),
        ("2025-03-01T12:00:00.250+02:00", 0.25),
        ("2025-03-01T10:00:00+00:00", 0.0),
    ])
    func isoDates(text: String, fraction: Double) throws {
        let date = try #require(ClaudeExportParser.date(text))
        #expect(abs(date.timeIntervalSince(utc(2025, 3, 1, 10, 0, fraction))) < 0.000_01)
    }

    @Test(arguments: ["", "not a date", "2025-03-01", "2025-03-01T10:00:00.Z", "2025-13-45T99:99:99Z",
                      "2025-03-01T10:00:00.12x", String(repeating: "9", count: 100)])
    func badDatesGiveNil(text: String) {
        #expect(ClaudeExportParser.date(text) == nil)
    }

    @Test func nonStringDatesGiveNil() {
        #expect(ClaudeExportParser.date(nil) == nil)
        #expect(ClaudeExportParser.date(NSNull()) == nil)
        #expect(ClaudeExportParser.date(1_735_689_600) == nil)
    }

    // MARK: Wrong or broken input

    @Test func manifestGivesAClearError() throws {
        #expect(throws: ClaudeExportParserError.manifestInsteadOfData) {
            try ClaudeExportParser.parse(contentsOf: claudeFixture("claude-manifest"))
        }
        #expect(ClaudeExportParserError.manifestInsteadOfData.description.contains("download list, not the data"))
    }

    @Test(arguments: ["{}", #"{"uuid":"x"}"#, #""text""#, "42", "null"])
    func validJSONThatIsNotAListThrows(json: String) {
        #expect(throws: ClaudeExportParserError.notAConversationList) {
            try ClaudeExportParser.parse(data: Data(json.utf8))
        }
    }

    @Test(arguments: [
        "",                                                     // empty file
        "[",                                                    // truncated
        #"[{"uuid":"a","chat_messages":[{"uuid":"m","text":"hi"#, // cut inside a message
        #"[{"uuid":"a","chat_messages":[{"uuid":"m"}"#,         // cut inside the message list
        #"[{"uuid":"a","chat_messages":[{"uuid": oops}]}]"#,    // broken message
        #"[{"uuid":"a","chat_messages":[{"uuid":"m"},]}]"#,     // trailing comma in messages
        #"[{"uuid": oops}]"#,                                   // broken field
        #"[{"uuid" "a"}]"#,                                     // missing colon
        #"[{"uuid":"a",}]"#,                                    // trailing comma in object
        #"[{uuid:"a"}]"#,                                       // key without quotes
        #"[{"uuid":"a"} {"uuid":"b"}]"#,                        // missing comma
        #"[{"uuid":"a"}] extra"#,                               // text after the array
        #"[oops]"#,                                             // broken non-object entry
        "{not json",
    ])
    func brokenJSONThrowsInvalidJSON(json: String) {
        #expect(throws: ClaudeExportParserError.invalidJSON) {
            try ClaudeExportParser.parse(data: Data(json.utf8))
        }
    }

    @Test func emptyListGivesNoConversations() throws {
        #expect(try ClaudeExportParser.parse(data: Data(" [ ] ".utf8)) == ClaudeExport(conversations: [], skippedBlockCount: 0))
    }

    @Test func streamingDeliversConversationsBeforeABrokenOne() {
        var seen: [String] = []
        #expect(throws: ClaudeExportParserError.invalidJSON) {
            try ClaudeExportParser.forEachConversation(in: Data(#"[{"uuid":"a"}, {"uuid": oops}]"#.utf8)) {
                seen.append($0.id)
            }
        }
        #expect(seen == ["a"])
    }

    @Test func trickyTextAndEscapes() throws {
        // Brackets and quotes inside text, escaped keys, a BOM, and a sliced Data.
        let json = #"xx[{"uuid":"a","na\u006de":"tricky ] } [ { \" , text","chat_messages":[{"uuid":"m","sender":"human","text":"} ] \\ \"quoted\""}]}]"#
        let full = Data([0xEF, 0xBB, 0xBF]) + Data(json.utf8)
        let slice = full[full.startIndex + 5..<full.endIndex] // drops the BOM and "xx"
        let chat = try #require(try ClaudeExportParser.parse(data: slice).conversations.first)
        #expect(chat.title == #"tricky ] } [ { " , text"#)
        #expect(chat.messages.first?.text == #"} ] \ "quoted""#)
    }

    @Test func errorTextNeverContainsContent() {
        for error in [ClaudeExportParserError.invalidJSON, .notAConversationList, .manifestInsteadOfData] {
            #expect(!error.description.isEmpty)
            #expect(!error.description.contains("example.invalid"))
        }
    }

    // MARK: Report

    @Test func fakeSSNsInTextAttachmentAndTitleAreFoundAndMasked() throws {
        let report = try AIDataOwnershipCore.scanClaudeExport(data: Data(contentsOf: claudeFixture("claude-simple")))
        #expect(report.source == "claude")
        #expect(report.conversationCount == 2)
        #expect(report.messageCount == 4)
        #expect(report.userMessageCount == 2)
        #expect(report.firstMessageDate == utc(2025, 3, 1, 10, 0, 1))

        // In a text block (123-45-6789) and in an attachment (234-56-7890), both in m-3.
        let ssns = report.findings.filter { $0.kind == .ssn }
        #expect(ssns.map(\.messageId) == ["m-3", "m-3"])
        #expect(Set(ssns.map(\.maskedValue)) == ["***-**-6789", "***-**-7890"])
        // In the title: masked everywhere it appears.
        #expect(ssns.allSatisfy { $0.conversationTitle == "My SSN ***-**-6789 question" })
        #expect(report.topRedConversations.first?.title == "My SSN ***-**-6789 question")

        // The full numbers are nowhere in the cached report.
        let encoded = String(decoding: try JSONEncoder().encode(report), as: UTF8.self)
        #expect(!encoded.contains("123-45-6789"))
        #expect(!encoded.contains("234-56-7890"))
        #expect(encoded.contains(#""source":"claude""#))
    }

    @Test func chatGPTReportStillSaysChatGPT() throws {
        let report = try AIDataOwnershipCore.scanChatGPTExport(data: Data("[]".utf8))
        #expect(report.source == "chatgpt")
    }
}

// MARK: - Hardening

/// Builds a fake Claude export as JSON text: `conversations` chats with
/// `messages` messages each, every message about `textBytes` long.
func makeFakeClaudeExport(conversations: Int, messages: Int, textBytes: Int) -> Data {
    let filler = String(repeating: "lorem ipsum ", count: max(1, textBytes / 12))
    var out = "["
    out.reserveCapacity(conversations * messages * (textBytes + 200) + 16)
    for c in 0..<conversations {
        if c > 0 { out += "," }
        out += #"{"uuid":"fake-\#(c)","name":"Fake chat \#(c)","created_at":"2025-01-01T00:00:00.000000Z","chat_messages":["#
        for m in 0..<messages {
            if m > 0 { out += "," }
            let sender = m % 2 == 0 ? "human" : "assistant"
            out += #"{"uuid":"m\#(m)","sender":"\#(sender)","content":[{"type":"text","text":"Fake \#(m). \#(filler)"}],"created_at":"2025-01-01T00:00:01.000000Z"}"#
        }
        out += "]}"
    }
    out += "]"
    return Data(out.utf8)
}

@Suite("Claude export parser: hardening")
struct ClaudeExportParserHardeningTests {

    @Test(.timeLimit(.minutes(2)))
    func manyConversations() throws {
        let data = makeFakeClaudeExport(conversations: 500, messages: 20, textBytes: 300)
        var count = 0
        var total = 0
        let skipped = try ClaudeExportParser.forEachConversation(in: data) { chat in
            #expect(chat.id == "fake-\(count)")
            count += 1
            total += chat.messages.count
        }
        #expect(count == 500)
        #expect(total == 500 * 20)
        #expect(skipped == 0)
    }

    /// One 64 MB conversation is read message by message, and nothing is dropped.
    @Test(.timeLimit(.minutes(2)))
    func hugeSingleConversation() throws {
        let data = makeFakeClaudeExport(conversations: 1, messages: 1_000, textBytes: 64 * 1024)
        #expect(data.count > 60_000_000)

        let start = ContinuousClock.now
        let chat = try #require(try ClaudeExportParser.parse(data: data).conversations.first)
        let seconds = Double((ContinuousClock.now - start).components.seconds)
        #expect(chat.messages.count == 1_000)
        #expect(chat.messages.last?.id == "m999")
        #expect(chat.messages.allSatisfy { $0.text.utf8.count > 60_000 })
        // Loose limit: GitHub's macOS runners are slow; this only catches hangs or quadratic work.
        #expect(seconds < 60)
    }

    /// A single 8 MB message (and an 8 MB pasted attachment) is kept whole.
    @Test func hugeSingleMessageIsNotSkipped() throws {
        let big = String(repeating: "x", count: 8 * 1024 * 1024)
        let json = #"[{"uuid":"big","chat_messages":[{"uuid":"m","sender":"human","text":"\#(big)","attachments":[{"extracted_content":"SSN 123-45-6789 \#(big)y"}]}]}]"#
        let message = try #require(try ClaudeExportParser.parse(data: Data(json.utf8)).conversations.first?.messages.first)
        #expect(message.text.utf8.count == big.utf8.count + 1 + "SSN 123-45-6789 ".utf8.count + big.utf8.count + 1)
        #expect(message.text.hasSuffix("y"))
    }

    @Test func longTitleAndManyBlocks() throws {
        // 20,000-character title and 5,000 skipped blocks in one message.
        let title = String(repeating: "t", count: 20_000)
        let blocks = Array(repeating: #"{"type":"tool_use","input":{}}"#, count: 5_000).joined(separator: ",")
        let json = #"[{"uuid":"a","name":"\#(title)","chat_messages":[{"uuid":"m","text":"hi","content":[\#(blocks)]}]}]"#
        let export = try ClaudeExportParser.parse(data: Data(json.utf8))
        #expect(export.conversations.first?.title.count == 20_000)
        #expect(export.skippedBlockCount == 5_000)
        #expect(export.conversations.first?.messages.first?.text == "hi")
    }

    @Test func deepNestingDoesNotCrash() {
        // Very deep brackets in an unknown field: an error or a result, but no crash.
        let deep = String(repeating: "[", count: 10_000) + String(repeating: "]", count: 10_000)
        let json = #"[{"uuid":"a","extra":\#(deep),"chat_messages":[]}]"#
        _ = try? ClaudeExportParser.parse(data: Data(json.utf8))
    }

    @Test func truncatedAtEveryPointFailsCleanly() throws {
        // Cut the simple fixture at many points: always invalidJSON, never a crash.
        let data = try Data(contentsOf: claudeFixture("claude-simple"))
        let end = data.count - 2 // every cut is before the closing "]"
        for cut in stride(from: 1, to: end, by: 7) {
            #expect(throws: ClaudeExportParserError.invalidJSON) {
                try ClaudeExportParser.parse(data: data.prefix(cut))
            }
        }
    }
}
