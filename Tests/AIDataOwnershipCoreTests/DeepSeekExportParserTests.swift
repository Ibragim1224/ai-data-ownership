import Foundation
import Testing
@testable import AIDataOwnershipCore

// DeepSeek session files: fake data only. The format is unverified, so most
// tests check that odd input never crashes the parser.

func deepSeekFixture() throws -> Data {
    let url = try #require(Bundle.module.url(forResource: "deepseek-session", withExtension: "json", subdirectory: "Fixtures"))
    return try Data(contentsOf: url)
}

/// Parses one session from text and returns it with the counts.
private func parse(_ json: String) throws -> (Conversation?, DeepSeekExport) {
    var counts = DeepSeekExport()
    let conversation = try DeepSeekExportParser.parseSession(data: Data(json.utf8), counts: &counts)
    return (conversation, counts)
}

/// 2025-03-01T10:00:00Z
private let march1 = Date(timeIntervalSince1970: 1_740_823_200)

@Suite("DeepSeek session parser")
struct DeepSeekExportParserTests {

    // MARK: The fake fixture

    @Test func fixtureSession() throws {
        var counts = DeepSeekExport()
        let chat = try #require(try DeepSeekExportParser.parseSession(data: deepSeekFixture(), counts: &counts))

        #expect(chat.id == "ds-0001")
        #expect(chat.title == "Fake form help")
        #expect(chat.createdAt == march1)                       // no zone = UTC
        #expect(chat.updatedAt == march1.addingTimeInterval(300.25))
        // Tree order; the regenerated answer (3) is kept; THINK follows its answer.
        #expect(chat.messages.map(\.id) == ["1", "2", "2#thinking", "3", "4", "5"])
        #expect(chat.messages.map(\.role) == [.user, .assistant, .assistant, .assistant, .user, .assistant])
        #expect(chat.messages.filter(DeepSeekExportParser.isThinking).map(\.text) == ["The user pasted a social security number."])
        #expect(chat.messages[0].text == "Fake test: my SSN is 123-45-6789, can you fill the form?")
        #expect(chat.messages[5].text == "You're welcome.")       // TEMPLATE_RESPONSE
        #expect(chat.messages[5].createdAt == nil)                 // "not a date"
        #expect(chat.messages[3].createdAt == march1.addingTimeInterval(120))

        #expect(counts.thinkingFragmentCount == 1)
        #expect(counts.skippedFragmentCount == 2)                  // SEARCH + unknown type
        #expect(counts.attachmentFileNames == ["fake-form.pdf"])
        // The attachment's content is never read.
        #expect(!chat.messages.contains { $0.text.contains("234-56-7890") || $0.text.contains("ATTACHMENT") })
        // Search results are skipped.
        #expect(!chat.messages.contains { $0.text.contains("example.invalid") })
    }

    // MARK: Dates

    @Test func dateForms() {
        let d = DeepSeekExportParser.date
        #expect(d("2025-03-01T10:00:00") == march1)              // no zone = UTC
        #expect(d("2025-03-01T10:00:00Z") == march1)
        #expect(d("2025-03-01T12:00:00+02:00") == march1)
        #expect(d("2025-03-01T05:00:00-05:00") == march1)
        #expect(d("2025-03-01 10:00:00") == march1)              // space instead of T
        #expect(d("2025-03-01T10:00:00.5") == march1.addingTimeInterval(0.5))
        #expect(d(" 2025-03-01T10:00:00Z ") == march1)
        #expect(d(1_740_823_200) == march1)                       // seconds
        #expect(d(1_740_823_200_000) == march1)                   // milliseconds
        #expect(d(1_740_823_200.0) == march1)
        let bad: [Any?] = ["", "x", "not a date", "2025-03-01", "2025-13-45T99:99:99",
                           String(repeating: "9", count: 100), nil, NSNull(), [1], 1e300, Double.nan]
        for value in bad {
            #expect(d(value) == nil)
        }
    }

    // MARK: Ids

    @Test func idsCanBeNumbersOrStrings() {
        let id = DeepSeekExportParser.idString
        #expect(id(7) == "7")
        #expect(id(Int64(9_000_000_000)) == "9000000000")
        #expect(id(7.0) == "7")
        #expect(id("abc") == "abc")
        #expect(id("") == nil)
        #expect(id(1.5) == nil)
        #expect(id(nil) == nil)
        #expect(id(NSNull()) == nil)
        #expect(id(["x"]) == nil)
    }

    @Test func sessionWithoutIDIsSkippedAndCounted() throws {
        for json in [#"{"title": "no id", "messages": []}"#, #"{"id": null}"#, #"{"id": ""}"#, #"{"id": {"a": 1}}"#] {
            let (chat, counts) = try parse(json)
            #expect(chat == nil)
            #expect(counts.sessionsWithoutIDCount == 1)
        }
    }

    @Test func numericSessionID() throws {
        let (chat, _) = try parse(#"{"id": 42}"#)
        #expect(chat?.id == "42")
        #expect(chat?.messages.isEmpty == true)
        #expect(chat?.title == "")
    }

    @Test func duplicateMessageIDsStayUnique() throws {
        let (chat, _) = try parse(#"""
        {"id": "s", "messages": [
          {"id": 1, "role": "USER", "fragments": [{"type": "REQUEST", "content": "first"}]},
          {"id": 1, "role": "USER", "fragments": [{"type": "REQUEST", "content": "second"}]},
          {"id": 1, "role": "ASSISTANT", "fragments": [{"type": "THINK", "content": "hmm"}]}
        ]}
        """#)
        #expect(chat?.messages.map(\.id) == ["1", "1#2", "1#3#thinking"])
        #expect(chat?.messages.map(\.text) == ["first", "second", "hmm"])
    }

    // MARK: Odd input

    @Test func badDataThrowsClearErrors() {
        #expect(throws: DeepSeekExportError.invalidJSON) { try parse("") }
        #expect(throws: DeepSeekExportError.invalidJSON) { try parse(#"{"id": "s", "messages": [ "#) } // cut off
        #expect(throws: DeepSeekExportError.invalidJSON) { try parse("not json") }
        #expect(throws: DeepSeekExportError.notAChatSession) { try parse("[]") }
        #expect(throws: DeepSeekExportError.notAChatSession) { try parse("42") }
        #expect(throws: DeepSeekExportError.notAChatSession) { try parse("null") }
    }

    @Test func nonUTF8IsRejected() {
        // "café" with a Latin-1 é (0xE9): not valid UTF-8.
        var data = Data(#"{"id": "s", "title": "caf"#.utf8)
        data.append(0xE9)
        data.append(contentsOf: Data(#""}"#.utf8))
        var counts = DeepSeekExport()
        #expect(throws: DeepSeekExportError.invalidJSON) {
            try DeepSeekExportParser.parseSession(data: data, counts: &counts)
        }
    }

    @Test func byteOrderMarkIsSkipped() throws {
        var counts = DeepSeekExport()
        let data = Data([0xEF, 0xBB, 0xBF]) + Data(#"{"id": "bom"}"#.utf8)
        #expect(try DeepSeekExportParser.parseSession(data: data, counts: &counts)?.id == "bom")
    }

    @Test func oddShapesNeverCrash() throws {
        let shapes = [
            #"{"id": "s", "messages": null}"#,
            #"{"id": "s", "messages": "text"}"#,
            #"{"id": "s", "messages": [null, 1, "x", []]}"#,
            #"{"id": "s", "messages": [{"fragments": null}]}"#,
            #"{"id": "s", "messages": [{"fragments": [null, 1, {"type": null}, {"content": 5}]}]}"#,
            #"{"id": "s", "messages": [{"fragments": [{"type": "REQUEST", "content": null}]}]}"#,
            #"{"id": "s", "title": 5, "inserted_at": 1e300, "current_message_id": "nowhere"}"#,
        ]
        for json in shapes {
            let (chat, _) = try parse(json)
            #expect(chat?.id == "s")
            #expect(chat?.messages.isEmpty == true)
        }
    }

    @Test func missingRoleIsAssistantAndLowercaseFragmentTypesWork() throws {
        let (chat, _) = try parse(#"""
        {"id": "s", "messages": [
          {"id": "a", "fragments": [{"type": "response", "content": "no role"}]},
          {"id": "b", "role": "User", "fragments": [{"type": "Request", "content": "mixed case"}]}
        ]}
        """#)
        #expect(chat?.messages.map(\.role) == [.assistant, .user])
    }

    @Test func severalTextFragmentsAreJoined() throws {
        let (chat, _) = try parse(#"""
        {"id": "s", "messages": [{"id": 1, "role": "USER", "fragments": [
          {"type": "REQUEST", "content": "part one"}, {"type": "REQUEST", "content": "part two"}]}]}
        """#)
        #expect(chat?.messages.map(\.text) == ["part one\npart two"])
    }

    // MARK: Ordering

    @Test func siblingsAreOrderedByTimeNotFileOrder() throws {
        let (chat, _) = try parse(#"""
        {"id": "s", "messages": [
          {"id": 3, "parent_id": 1, "inserted_at": "2025-03-01T10:02:00", "fragments": [{"type": "RESPONSE", "content": "newer answer"}]},
          {"id": 2, "parent_id": 1, "inserted_at": "2025-03-01T10:01:00", "fragments": [{"type": "RESPONSE", "content": "older answer"}]},
          {"id": 1, "role": "USER", "inserted_at": "2025-03-01T10:00:00", "fragments": [{"type": "REQUEST", "content": "question"}]}
        ]}
        """#)
        #expect(chat?.messages.map(\.id) == ["1", "2", "3"])
    }

    @Test func cyclesAndSelfParentsKeepEveryMessage() throws {
        let (chat, _) = try parse(#"""
        {"id": "s", "messages": [
          {"id": 1, "parent_id": 2, "inserted_at": "2025-03-01T10:01:00", "fragments": [{"type": "REQUEST", "content": "a"}]},
          {"id": 2, "parent_id": 1, "inserted_at": "2025-03-01T10:00:00", "fragments": [{"type": "REQUEST", "content": "b"}]},
          {"id": 3, "parent_id": 3, "fragments": [{"type": "REQUEST", "content": "c"}]},
          {"id": 4, "parent_id": 99, "fragments": [{"type": "REQUEST", "content": "d"}]}
        ]}
        """#)
        // 3 (self-parent) and 4 (missing parent) are roots; 1 and 2 only form a cycle.
        #expect(chat?.messages.map(\.id) == ["3", "4", "2", "1"])
    }

    @Test func deepChainUsesNoRecursion() throws {
        // A 5,000-turn chat, every message the reply to the one before, in reverse file order.
        let count = 5_000
        let items = (0..<count).reversed().map { i in
            #"{"id": \#(i), "parent_id": \#(i == 0 ? "null" : String(i - 1)), "role": "\#(i % 2 == 0 ? "USER" : "ASSISTANT")", "fragments": [{"type": "REQUEST", "content": "turn \#(i)"}]}"#
        }
        let json = #"{"id": "deep", "messages": ["# + items.joined(separator: ",") + "]}"

        let start = Date()
        let (chat, _) = try parse(json)
        #expect(Date().timeIntervalSince(start) < 5) // loose: macOS CI runners are slow
        #expect(chat?.messages.count == count)
        #expect(chat?.messages.first?.text == "turn 0")
        #expect(chat?.messages.last?.text == "turn \(count - 1)")
    }

    @Test func veryLongMessageText() throws {
        let long = String(repeating: "fake text ", count: 300_000) + "SSN 123-45-6789"
        let (chat, _) = try parse(#"{"id": "s", "messages": [{"id": 1, "role": "USER", "fragments": [{"type": "REQUEST", "content": "\#(long)"}]}]}"#)
        #expect(chat?.messages.first?.text.count == long.count)
    }
}
