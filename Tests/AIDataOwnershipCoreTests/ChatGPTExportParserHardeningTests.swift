import Foundation
import Testing
@testable import AIDataOwnershipCore

private func fixtureURL(_ name: String) throws -> URL {
    try #require(
        Bundle.module.url(forResource: name, withExtension: "json", subdirectory: "Fixtures"),
        "Missing fixture \(name).json"
    )
}

/// Builds a big, completely fake export in memory: `conversations` chats,
/// each with `messagesPerConversation` messages in one simple thread.
func makeFakeExport(conversations: Int, messagesPerConversation: Int) throws -> Data {
    var list: [[String: Any]] = []
    for c in 0..<conversations {
        var mapping: [String: Any] = ["root": ["id": "root", "children": ["m0"]]]
        for m in 0..<messagesPerConversation {
            let id = "m\(m)"
            mapping[id] = [
                "id": id,
                "parent": m == 0 ? "root" : "m\(m - 1)",
                "children": m + 1 < messagesPerConversation ? ["m\(m + 1)"] : [],
                "message": [
                    "id": id,
                    "author": ["role": m % 2 == 0 ? "user" : "assistant"],
                    "create_time": 1_700_000_000 + c * 1_000 + m,
                    "content": ["content_type": "text", "parts": ["Fake message \(m) in fake chat \(c). " + String(repeating: "lorem ipsum ", count: 30)]],
                ] as [String: Any],
            ]
        }
        list.append([
            "id": "fake-\(c)",
            "title": "Fake chat \(c)",
            "create_time": 1_700_000_000 + c * 1_000,
            "mapping": mapping,
            "current_node": "m\(messagesPerConversation - 1)",
        ])
    }
    return try JSONSerialization.data(withJSONObject: list)
}

@Suite("ChatGPT export parser: hardening")
struct ChatGPTExportParserHardeningTests {

    // MARK: Large exports

    @Test func largeGeneratedExportIsParsedOneConversationAtATime() throws {
        let data = try makeFakeExport(conversations: 500, messagesPerConversation: 20)

        // Streaming: each conversation is handed over and can be dropped.
        var count = 0
        var totalMessages = 0
        try ChatGPTExportParser.forEachConversation(in: data) { conversation in
            #expect(conversation.id == "fake-\(count)")
            count += 1
            totalMessages += conversation.messages.count
        }
        #expect(count == 500)
        #expect(totalMessages == 500 * 20)

        // The normal API gives the same result.
        let all = try ChatGPTExportParser.parse(data: data)
        #expect(all.count == 500)
        #expect(all.last?.messages.last?.id == "m19")
    }

    @Test func parseFileMatchesParseData() throws {
        let url = try fixtureURL("simple")
        #expect(try ChatGPTExportParser.parse(contentsOf: url) == ChatGPTExportParser.parse(data: Data(contentsOf: url)))
    }

    // MARK: Cycles

    @Test(.timeLimit(.minutes(1)))
    func cyclesDoNotHang() throws {
        let conversations = try ChatGPTExportParser.parse(contentsOf: fixtureURL("parent-cycle"))
        #expect(conversations.count == 3)

        // x and y are each other's parent: each node is visited once.
        #expect(conversations[0].messages.map(\.id) == ["y", "x"])
        // b lists a as its child again: the loop is stopped after b.
        #expect(conversations[1].messages.map(\.id) == ["a", "b"])
        // Only a loop, no root and no current_node: nothing to show, but no hang.
        #expect(conversations[2].messages.isEmpty)
    }

    // MARK: Fallback ordering

    @Test func fallbackPicksTheNewestChild() throws {
        let chat = try #require(try ChatGPTExportParser.parse(contentsOf: fixtureURL("fallback-ordering")).first)
        // "new" is listed first but has the highest create_time, so it wins
        // over "old" and over "untimed" (listed last, but has no time).
        #expect(chat.messages.map(\.id) == ["new", "new-reply"])
    }

    // MARK: Splitter edge cases

    @Test func bracketsAndQuotesInsideTextDoNotConfuseTheSplitter() throws {
        let json = #"[{"id":"a","title":"tricky ] } [ { \" , text"}, {"id":"b","title":"back\\slash"}]"#
        let conversations = try ChatGPTExportParser.parse(data: Data(json.utf8))
        #expect(conversations.map(\.id) == ["a", "b"])
        #expect(conversations[0].title == #"tricky ] } [ { " , text"#)
        #expect(conversations[1].title == #"back\slash"#)
    }

    @Test func nonObjectEntriesAreSkipped() throws {
        let json = #"[1, "text", null, true, [1, 2], {"id": "kept"}, -2.5e3]"#
        #expect(try ChatGPTExportParser.parse(data: Data(json.utf8)).map(\.id) == ["kept"])
    }

    @Test func byteOrderMarkAndWhitespaceAreAccepted() throws {
        let data = Data([0xEF, 0xBB, 0xBF]) + Data(" \n [ {\"id\":\"a\"} ] \n".utf8)
        #expect(try ChatGPTExportParser.parse(data: data).map(\.id) == ["a"])
    }

    @Test(arguments: [
        "[",                       // truncated
        #"[{"id":"a"}"#,           // missing closing bracket
        #"[{"id":"a"},]"#,         // trailing comma
        #"[{"id":"a"} {"id":"b"}]"#, // missing comma
        #"[{"id":"a"}] extra"#,    // text after the array
        #"[{"id": }]"#,            // broken inside an element
        #"[{"id":"a]"#,            // string never closed
        "",                        // empty file
    ])
    func brokenJSONThrowsInvalidJSON(json: String) {
        #expect(throws: ChatGPTExportParserError.invalidJSON) {
            try ChatGPTExportParser.parse(data: Data(json.utf8))
        }
    }

    @Test func streamingDeliversConversationsBeforeABrokenOne() {
        var seen: [String] = []
        #expect(throws: ChatGPTExportParserError.invalidJSON) {
            try ChatGPTExportParser.forEachConversation(in: Data(#"[{"id":"a"}, {"id": oops}]"#.utf8)) {
                seen.append($0.id)
            }
        }
        #expect(seen == ["a"])
    }

    @Test func slicedDataWorks() throws {
        // Data slices don't start at index 0; the splitter must handle that.
        let full = Data(#"xx[{"id":"a"}]"#.utf8)
        let slice = full[full.startIndex + 2..<full.endIndex]
        #expect(try ChatGPTExportParser.parse(data: slice).map(\.id) == ["a"])
    }
}
