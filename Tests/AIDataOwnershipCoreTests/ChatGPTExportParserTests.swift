import Foundation
import Testing
@testable import AIDataOwnershipCore

/// Loads a fake export from the Fixtures folder and parses it.
private func parseFixture(_ name: String) throws -> [Conversation] {
    let url = try #require(
        Bundle.module.url(forResource: name, withExtension: "json", subdirectory: "Fixtures"),
        "Missing fixture \(name).json"
    )
    return try ChatGPTExportParser.parse(data: Data(contentsOf: url))
}

@Suite("ChatGPT export parser")
struct ChatGPTExportParserTests {

    @Test func simpleChat() throws {
        let conversations = try parseFixture("simple")
        let chat = try #require(conversations.first)
        #expect(conversations.count == 1)
        #expect(chat.id == "conv-simple")
        #expect(chat.title == "Fake simple chat")
        #expect(chat.createdAt == Date(timeIntervalSince1970: 1_700_000_000))
        #expect(chat.updatedAt == Date(timeIntervalSince1970: 1_700_000_100.5)) // fractional seconds

        // The empty root node and the hidden system message are skipped.
        #expect(chat.messages.map(\.role) == [.user, .assistant])
        #expect(chat.messages.map(\.text) == ["Hello! This is a fake test message.", "Hi! This is a fake reply."])
        #expect(chat.messages[0].id == "n2")
        #expect(chat.messages[1].createdAt == Date(timeIntervalSince1970: 1_700_000_020.25))
    }

    @Test func editedBranchReturnsOnlyCurrentBranch() throws {
        let chat = try #require(try parseFixture("edited-branch").first)
        // current_node points at the edited branch (b1 -> b2), so the
        // original question and answer (a1, a2) must not appear.
        #expect(chat.messages.map(\.id) == ["b1", "b2"])
        #expect(chat.messages.map(\.text) == ["What is 3 + 3?", "3 + 3 = 6."])
    }

    @Test func imagePartsAreIgnored() throws {
        let chat = try #require(try parseFixture("image-part").first)
        // i1: image + text -> text kept. i2: image only -> skipped as empty.
        #expect(chat.messages.map(\.id) == ["i1", "i3"])
        #expect(chat.messages[0].text == "What is in this picture?")
    }

    @Test func missingFieldsDoNotCrash() throws {
        let conversations = try parseFixture("missing-fields")
        // The entry "42" is not an object, so it is skipped.
        #expect(conversations.map(\.id) == ["conv-missing", "conv-no-mapping"])

        let chat = conversations[0]
        #expect(chat.title == "")
        #expect(chat.createdAt == nil)
        #expect(chat.updatedAt == Date(timeIntervalSince1970: 1_700_003_000.75))

        // No current_node: the parser follows the thread from the root.
        // m2 has null content, so it is skipped.
        #expect(chat.messages.count == 2)
        #expect(chat.messages[0] == Message(id: "m1", role: .unknown, text: "Message with no id, author, or time.", createdAt: nil))
        #expect(chat.messages[1] == Message(id: "m3", role: .unknown, text: "print(\"fake\")", createdAt: nil))

        #expect(conversations[1].messages.isEmpty)
        #expect(conversations[1].title == "")
    }

    @Test func emptyExport() throws {
        #expect(try ChatGPTExportParser.parse(data: Data("[]".utf8)).isEmpty)
    }

    @Test func invalidJSONThrows() {
        #expect(throws: ChatGPTExportParserError.invalidJSON) {
            try ChatGPTExportParser.parse(data: Data("this is not json".utf8))
        }
    }

    @Test func topLevelObjectThrows() {
        #expect(throws: ChatGPTExportParserError.notAConversationList) {
            try ChatGPTExportParser.parse(data: Data(#"{"title": "not a list"}"#.utf8))
        }
    }
}
