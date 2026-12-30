import Foundation
import Testing
@testable import AIDataOwnershipCore

// A DeepSeek "conversations.json" given to the ChatGPT or Claude parser must
// give an error, not empty chats. All values here are invented.

/// One chat in DeepSeek's layout (the example from issue #96).
private let deepSeekChat = #"""
{"id": "00000000-0000-4000-8000-000000000001", "title": "Fake chat",
 "mapping": {
   "root": {"id": "root", "parent": null, "children": ["1"], "message": null},
   "1": {"id": "1", "parent": "root", "children": [],
         "message": {"inserted_at": "2026-10-02T10:00:00.000000+08:00",
                     "fragments": [{"type": "REQUEST", "content": "fake question"}]}}}}
"""#

private let chatGPTChat = #"""
{"id": "gpt-1", "title": "Fake ChatGPT chat", "current_node": "1",
 "mapping": {
   "root": {"id": "root", "parent": null, "children": ["1"], "message": null},
   "1": {"id": "1", "parent": "root", "children": [],
         "message": {"id": "1", "author": {"role": "user"},
                     "content": {"content_type": "text", "parts": ["fake text"]}}}}}
"""#

private let claudeChat = #"""
{"uuid": "claude-1", "name": "Fake Claude chat",
 "chat_messages": [{"uuid": "m1", "sender": "human", "text": "fake text"}]}
"""#

/// A chat whose only message is `message` (JSON), in the shared mapping layout.
private func chat(message: String) -> String {
    #"{"id": "x", "uuid": "x", "mapping": {"1": {"id": "1", "parent": null, "children": [], "message": \#(message)}}}"#
}

private func list(_ chats: String...) -> Data {
    Data("[\(chats.joined(separator: ","))]".utf8)
}

/// Calls `body` with a ZIP that holds `files`, and an empty folder for temp files.
private func withZip(_ files: [(name: String, data: Data)], _ body: (_ zip: URL, _ out: URL) throws -> Void) throws {
    let temp = try makeZipTestFolder()
    defer { try? FileManager.default.removeItem(at: temp) }
    let zip = try FakeZip(files.map { .stored($0.name, $0.data) }).write(in: temp)
    try body(zip, temp.appendingPathComponent("out"))
}

@Suite("DeepSeek file given to the wrong parser")
struct DeepSeekWrongFileTests {

    // MARK: Rejected

    @Test func chatGPTParserRejectsIt() {
        #expect(throws: ChatGPTExportParserError.notAConversationList) {
            try ChatGPTExportParser.parse(data: list(deepSeekChat))
        }
        #expect(throws: ChatGPTExportParserError.notAConversationList) {
            try AIDataOwnershipCore.scanChatGPTExport(data: list(deepSeekChat))
        }
    }

    @Test func claudeParserRejectsIt() {
        #expect(throws: ClaudeExportParserError.notAConversationList) {
            try ClaudeExportParser.parse(data: list(deepSeekChat))
        }
        #expect(throws: ClaudeExportParserError.notAConversationList) {
            try AIDataOwnershipCore.scanClaudeExport(data: list(deepSeekChat))
        }
    }

    /// The proof may be in a later chat. The chats before it were already handed over.
    @Test func matchingChatInTheMiddle() {
        var seen: [String] = []
        #expect(throws: ChatGPTExportParserError.notAConversationList) {
            try ChatGPTExportParser.forEachConversation(in: list(chatGPTChat, deepSeekChat, chatGPTChat)) {
                seen.append($0.id)
            }
        }
        #expect(seen == ["gpt-1"])

        seen = []
        #expect(throws: ClaudeExportParserError.notAConversationList) {
            try ClaudeExportParser.forEachConversation(in: list(claudeChat, deepSeekChat, claudeChat)) {
                seen.append($0.id)
            }
        }
        #expect(seen == ["claude-1"])
    }

    /// An empty DeepSeek chat proves nothing, but the next chat does.
    @Test func emptyChatBeforeTheMatch() {
        let empty = #"{"id": "e", "title": "Fake empty", "mapping": {}}"#
        #expect(throws: ChatGPTExportParserError.notAConversationList) {
            try ChatGPTExportParser.parse(data: list(empty, deepSeekChat))
        }
        #expect(throws: ClaudeExportParserError.notAConversationList) {
            try ClaudeExportParser.parse(data: list(empty, deepSeekChat))
        }
    }

    @Test func emptyFragmentsListIsProofToo() {
        let data = list(chat(message: #"{"fragments": []}"#))
        #expect(throws: ChatGPTExportParserError.notAConversationList) { try ChatGPTExportParser.parse(data: data) }
        #expect(throws: ClaudeExportParserError.notAConversationList) { try ClaudeExportParser.parse(data: data) }
    }

    /// One matching message is enough, wherever it is among messages that don't match.
    @Test func oneMatchingMessageAmongOthers() {
        let normal = #"{"message": {"author": {"role": "user"}, "content": {"parts": ["fake text"]}}}"#
        let match = #"{"message": {"fragments": []}}"#
        for matchIndex in 0..<5 {
            let nodes = (0..<5).map { "\"\($0)\": \($0 == matchIndex ? match : normal)" }
            let data = list("{\"id\": \"x\", \"mapping\": {\(nodes.joined(separator: ", "))}}")
            #expect(throws: ChatGPTExportParserError.notAConversationList) { try ChatGPTExportParser.parse(data: data) }
            #expect(throws: ClaudeExportParserError.notAConversationList) { try ClaudeExportParser.parse(data: data) }
        }
    }

    @Test func chatGPTZip() throws {
        for data in [list(deepSeekChat), list(chatGPTChat, deepSeekChat, chatGPTChat)] {
            try withZip([("fake/conversations.json", data)]) { zip, out in
                #expect(throws: ChatGPTExportParserError.notAConversationList) {
                    try ExportZipReader.withConversationFiles(from: zip, tempDirectory: out) { files in
                        try files.map { try ChatGPTExportParser.parse(contentsOf: $0) }
                    }
                }
                #expect(filesIn(out).isEmpty) // temp files are deleted after the error
            }
        }
    }

    @Test func claudeZip() throws {
        for data in [list(deepSeekChat), list(claudeChat, deepSeekChat, claudeChat)] {
            try withZip([("fake/conversations.json", data)]) { zip, out in
                #expect(throws: ClaudeExportParserError.notAConversationList) {
                    try ClaudeExportReader.read(zip, tempDirectory: out)
                }
                #expect(filesIn(out).isEmpty)
            }
        }
    }

    // MARK: Not rejected

    /// Chats that both parsers must keep reading, as one chat each.
    static let keptByBoth: [String] = [
        #"{}"#,                                                   // every field missing
        #"{"id": "x", "title": "Fake empty chat"}"#,              // no mapping
        #"{"id": "x", "mapping": {}}"#,                           // empty mapping
        #"{"id": "x", "mapping": null}"#,
        #"{"id": "x", "mapping": [{"message": {"fragments": []}}]}"#, // mapping is not a tree
        #"{"id": "x", "mapping": {"root": {"id": "root", "parent": null, "children": [], "message": null}}}"#,
        #"{"id": "x", "mapping": {"root": {"id": "root"}, "odd": 5}}"#, // no message, odd node
        #"{"id": "x", "fragments": [], "extra": {"fragments": []}, "mapping": {}}"#, // fragments elsewhere
        #"{"id": "x", "mapping": {"1": {"fragments": [], "message": {"id": "1"}}}}"#,
        chat(message: #"{}"#),
        chat(message: #"{"id": "1", "inserted_at": "2026-10-02T10:00:00Z"}"#), // no author, no content
        chat(message: #"{"id": "1", "unknown_key": [1, 2]}"#),
        chat(message: #"{"fragments": null}"#),                   // fragments is not a list
        chat(message: #"{"fragments": "fake"}"#),
        chat(message: #"{"fragments": {"type": "REQUEST"}}"#),
        chat(message: #"{"fragments": [], "author": {"role": "user"}}"#),
        chat(message: #"{"fragments": [], "content": {"parts": ["fake"]}}"#),
        chat(message: #"{"fragments": [], "author": null}"#),     // the key is there: not sure, so keep
        chat(message: #"{"fragments": [], "content": null}"#),
    ]

    @Test(arguments: keptByBoth.indices)
    func keptByBothParsers(index: Int) throws {
        let data = list(Self.keptByBoth[index])
        #expect(try ChatGPTExportParser.parse(data: data).count == 1)
        #expect(try ClaudeExportParser.parse(data: data).conversations.count == 1)
    }

    @Test func emptyListIsKept() throws {
        #expect(try ChatGPTExportParser.parse(data: list()).isEmpty)
        #expect(try ClaudeExportParser.parse(data: list()).conversations.isEmpty)
    }

    /// Unknown keys, also "fragments", don't change how a real ChatGPT message is read.
    @Test func chatGPTMessageWithFragmentsIsRead() throws {
        let message = #"""
        {"id": "1", "author": {"role": "user"}, "fragments": [{"type": "REQUEST", "content": "other"}],
         "content": {"content_type": "text", "parts": ["fake text"]}, "unknown_key": {"a": 1}}
        """#
        let chats = try ChatGPTExportParser.parse(data: list(chat(message: message)))
        #expect(chats.first?.messages.map(\.text) == ["fake text"])
    }

    @Test func chatGPTChatWithOnlyImagesIsKept() throws {
        let message = #"""
        {"id": "1", "author": {"role": "user"}, "content": {"content_type": "multimodal_text",
         "parts": [{"content_type": "image_asset_pointer", "asset_pointer": "sediment://fake_file"}]}}
        """#
        let chats = try ChatGPTExportParser.parse(data: list(chat(message: message)))
        #expect(chats.count == 1)
        #expect(chats.first?.messages.isEmpty == true)
        #expect(chats.first?.uploads?.count == 1)
    }

    /// Claude chats: no messages, null messages, only images, unknown keys. An empty
    /// or null `chat_messages` still means Claude, also next to a DeepSeek-like `mapping`.
    @Test(arguments: [
        #"{"uuid": "c", "name": "Fake", "chat_messages": []}"#,
        #"{"uuid": "c", "name": "Fake", "chat_messages": null}"#,
        #"{"uuid": "c", "name": "Fake"}"#,
        #"{"uuid": "c", "chat_messages": [{"uuid": "m", "sender": "human", "content": [{"type": "image"}]}]}"#,
        #"{"uuid": "c", "chat_messages": [{"uuid": "m", "fragments": []}], "fragments": [], "unknown_key": 1}"#,
        #"{"uuid": "c", "chat_messages": [], "mapping": {"1": {"message": {"fragments": []}}}}"#,
        #"{"uuid": "c", "chat_messages": null, "mapping": {"1": {"message": {"fragments": []}}}}"#,
    ])
    func claudeShapesAreKept(json: String) throws {
        let export = try ClaudeExportParser.parse(data: list(json))
        #expect(export.conversations.map(\.id) == ["c"])
        #expect(export.conversations.first?.messages.isEmpty == true)
    }

    /// A chat with `chat_messages` is a Claude chat, whatever else is in it.
    @Test func claudeChatWithAMappingIsRead() throws {
        let json = #"""
        {"uuid": "c", "chat_messages": [{"uuid": "m", "sender": "human", "text": "fake text"}],
         "mapping": {"1": {"message": {"fragments": []}}}}
        """#
        let export = try ClaudeExportParser.parse(data: list(json))
        #expect(export.conversations.first?.messages.map(\.text) == ["fake text"])
    }

    @Test func normalZipsAreKept() throws {
        try withZip([("conversations.json", list(chatGPTChat))]) { zip, out in
            let chats = try ExportZipReader.withConversationFiles(from: zip, tempDirectory: out) { files in
                try files.flatMap { try ChatGPTExportParser.parse(contentsOf: $0) }
            }
            #expect(chats.map(\.id) == ["gpt-1"])
        }
        try withZip([("conversations.json", list(claudeChat))]) { zip, out in
            let export = try ClaudeExportReader.read(zip, tempDirectory: out)
            #expect(export.conversations.map(\.id) == ["claude-1"])
        }
    }
}
