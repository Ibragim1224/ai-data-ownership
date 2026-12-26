import Foundation
import Testing
@testable import AIDataOwnershipCore

// All data here is fake. "River#22" only copies the shape of a real password,
// and the card number is a well-known test number.

/// One fake message node for `chat(_:)`: a role and the raw JSON of its `content`.
private struct FakeMessage {
    let role: String
    let content: String
    var hidden = false
}

/// The JSON of a content object with these raw JSON parts.
private func parts(_ items: String...) -> String {
    "{\"content_type\": \"multimodal_text\", \"parts\": [" + items.joined(separator: ", ") + "]}"
}

/// A spoken-text part with this raw JSON `text` value (pass "null", "5", "\"words\"", ...).
private func spoken(_ textJSON: String) -> String {
    "{\"content_type\": \"audio_transcription\", \"text\": " + textJSON + ", \"direction\": \"in\", \"decoding_id\": null}"
}

private let audioPointer = "{\"content_type\": \"audio_asset_pointer\", \"asset_pointer\": \"file-service://file-FAKE0001\", \"size_bytes\": 1234}"
private let videoPointer = "{\"content_type\": \"real_time_user_audio_video_asset_pointer\", \"frames_asset_pointers\": []}"
private let imagePointer = "{\"content_type\": \"image_asset_pointer\", \"asset_pointer\": \"file-service://file-FAKE0002\"}"

/// A fake export with one chat whose visible thread is the messages in order.
private func chat(_ messages: [FakeMessage]) -> Data {
    var nodes = ["\"root\": {\"id\": \"root\", \"children\": [\"m0\"]}"]
    for (index, message) in messages.enumerated() {
        let parent = index == 0 ? "root" : "m\(index - 1)"
        let child = index + 1 < messages.count ? "[\"m\(index + 1)\"]" : "[]"
        let metadata = message.hidden ? "{\"is_visually_hidden_from_conversation\": true}" : "{}"
        nodes.append("""
        "m\(index)": {"id": "m\(index)", "parent": "\(parent)", "children": \(child), "message": {
          "id": "m\(index)", "author": {"role": "\(message.role)"}, "create_time": \(1_700_000_000 + index),
          "metadata": \(metadata), "content": \(message.content)}}
        """)
    }
    let current = messages.isEmpty ? "root" : "m\(messages.count - 1)"
    return Data("""
    [{"id": "c1", "title": "Fake chat", "create_time": 1700000000, "current_node": "\(current)",
      "mapping": {\(nodes.joined(separator: ",\n"))}}]
    """.utf8)
}

private func messages(_ data: Data) throws -> [Message] {
    try #require(try ChatGPTExportParser.parse(data: data).first).messages
}

@Suite("ChatGPT export parser: spoken text")
struct ChatGPTSpokenTextTests {

    // MARK: Spoken text is read

    @Test func spokenOnlyMessageIsANormalMessage() throws {
        let data = chat([FakeMessage(role: "user", content: parts(spoken("\"my password is River#22\"")))])
        let list = try messages(data)
        #expect(list.count == 1)
        #expect(list.first?.text == "my password is River#22")
        #expect(list.first?.role == .user)
        #expect(list.first?.createdAt == Date(timeIntervalSince1970: 1_700_000_000))
    }

    @Test func spokenAndTypedPartsKeepTheirOrder() throws {
        let content = parts("\"typed text\"", spoken("\"spoken text\""), "\"more typed\"")
        let list = try messages(chat([FakeMessage(role: "user", content: content)]))
        #expect(list.map(\.text) == ["typed text\nspoken text\nmore typed"])
    }

    @Test func formatExampleFromTheIssue() throws {
        let content = parts(spoken("\"my card is 4111 1111 1111 1111\""), audioPointer, "\"and this part was typed\"")
        let list = try messages(chat([FakeMessage(role: "user", content: content)]))
        #expect(list.map(\.text) == ["my card is 4111 1111 1111 1111\nand this part was typed"])
    }

    @Test(arguments: ["user", "assistant"])
    func bothRolesAreRead(role: String) throws {
        let list = try messages(chat([FakeMessage(role: role, content: parts(spoken("\"fake spoken words\"")))]))
        #expect(list.map(\.text) == ["fake spoken words"])
        #expect(list.first?.role == Role(rawValue: role))
    }

    @Test func extraKeysAreIgnored() throws {
        let part = "{\"content_type\": \"audio_transcription\", \"text\": \"fake words\", \"direction\": \"out\", \"decoding_id\": \"abc\", \"other\": [1, 2]}"
        let list = try messages(chat([FakeMessage(role: "user", content: parts(part))]))
        #expect(list.map(\.text) == ["fake words"])
    }

    // MARK: Bad or empty text is skipped

    /// Raw JSON values for `text` that hold no readable words.
    static let emptyTexts = ["null", "\"\"", "\"   \"", "\" \\n\\t \"", "5", "true", "[\"x\"]", "{\"a\": \"b\"}"]

    @Test(arguments: emptyTexts)
    func emptyOrNonStringTextIsSkipped(textJSON: String) throws {
        // Alone: no text, so the message is skipped like an empty one.
        #expect(try messages(chat([FakeMessage(role: "user", content: parts(spoken(textJSON)))])).isEmpty)
        // Next to typed text: only the typed text is read, without empty lines.
        let mixed = parts("\"typed\"", spoken(textJSON), "\"also typed\"")
        #expect(try messages(chat([FakeMessage(role: "user", content: mixed)])).map(\.text) == ["typed\nalso typed"])
    }

    @Test func missingTextIsSkipped() throws {
        let part = "{\"content_type\": \"audio_transcription\", \"direction\": \"in\"}"
        #expect(try messages(chat([FakeMessage(role: "user", content: parts(part))])).isEmpty)
    }

    // MARK: Other parts stay ignored

    @Test func assetPointerOnlyMessagesAreSkipped() throws {
        let data = chat([
            FakeMessage(role: "user", content: parts(audioPointer)),
            FakeMessage(role: "user", content: parts(videoPointer, audioPointer)),
            FakeMessage(role: "user", content: parts(imagePointer)),
        ])
        #expect(try messages(data).isEmpty)
    }

    @Test(arguments: ["foo", "text", "audio_asset_pointer", "image_asset_pointer", "AUDIO_TRANSCRIPTION", "audio_transcription "])
    func otherContentTypesWithTextAreNotRead(contentType: String) throws {
        let part = "{\"content_type\": \"\(contentType)\", \"text\": \"my password is River#22\"}"
        #expect(try messages(chat([FakeMessage(role: "user", content: parts(part))])).isEmpty)
        let mixed = parts("\"typed\"", part)
        #expect(try messages(chat([FakeMessage(role: "user", content: mixed)])).map(\.text) == ["typed"])
    }

    @Test func objectWithoutContentTypeIsNotRead() throws {
        let part = "{\"text\": \"my password is River#22\"}"
        #expect(try messages(chat([FakeMessage(role: "user", content: parts(part))])).isEmpty)
    }

    // MARK: Must keep working

    @Test func typedPartsCodeTextAndHiddenMessagesWorkAsBefore() throws {
        let data = chat([
            FakeMessage(role: "user", content: parts("\"first\"", "\"second\"")),
            FakeMessage(role: "assistant", content: "{\"content_type\": \"code\", \"text\": \"print(1)\"}"),
            FakeMessage(role: "user", content: parts(imagePointer, "\"about this image\"")),
            FakeMessage(role: "system", content: parts(spoken("\"hidden spoken words\"")), hidden: true),
            FakeMessage(role: "user", content: parts("\"\"")),
        ])
        #expect(try messages(data).map(\.text) == ["first\nsecond", "print(1)", "about this image"])
    }

    @Test func onlyTheVisibleThreadIsRead() throws {
        // "old" is an edited-away branch with spoken text; current_node points at "new".
        let data = Data("""
        [{"id": "c1", "title": "Fake chat", "current_node": "new",
          "mapping": {
            "root": {"id": "root", "children": ["old", "new"]},
            "old": {"id": "old", "parent": "root", "children": [], "message": {
              "id": "old", "author": {"role": "user"},
              "content": \(parts(spoken("\"my password is River#22\"")))}},
            "new": {"id": "new", "parent": "root", "children": [], "message": {
              "id": "new", "author": {"role": "user"},
              "content": \(parts(spoken("\"fake new words\"")))}}
          }}]
        """.utf8)
        #expect(try messages(data).map(\.text) == ["fake new words"])
    }

    // MARK: Counts

    @Test func messageAndWordCountsIncludeSpokenText() throws {
        let data = chat([
            FakeMessage(role: "user", content: parts(spoken("\"one two three\""))),
            FakeMessage(role: "assistant", content: parts(spoken("\"four five\""), audioPointer)),
            FakeMessage(role: "user", content: parts("\"six\"", spoken("\"seven eight\""))),
            FakeMessage(role: "user", content: parts(audioPointer)),
        ])
        let list = try messages(data)
        #expect(list.count == 3)
        let words = list.reduce(0) { $0 + $1.text.split(whereSeparator: \.isWhitespace).count }
        #expect(words == 8)

        let report = try AIDataOwnershipCore.scanChatGPTExport(data: data)
        #expect(report.messageCount == 3)
        #expect(report.userMessageCount == 2)
        #expect(report.firstMessageDate == Date(timeIntervalSince1970: 1_700_000_000))
        #expect(report.lastMessageDate == Date(timeIntervalSince1970: 1_700_000_002))
    }

    // MARK: Scan level

    @Test func spokenPasswordIsReported() throws {
        let data = chat([FakeMessage(role: "user", content: parts(spoken("\"my password is River#22\"")))])
        let report = try AIDataOwnershipCore.scanChatGPTExport(data: data)
        #expect(report.messageCount == 1)
        #expect(report.findingsByKind.map(\.kind) == [.password])
        #expect(report.findingCount == 1)
        // The report shows a mask, never the spoken value.
        let json = String(decoding: try JSONEncoder().encode(report), as: UTF8.self)
        #expect(!json.contains("River#22"))
    }

    @Test func typedOnlyChatGivesTheSameReport() throws {
        // The same typed message, with and without extra non-text parts.
        // An image changes only the number of unread photos.
        let typed = chat([FakeMessage(role: "user", content: parts("\"my password is River#22\""))])
        let withAudio = chat([FakeMessage(role: "user", content: parts("\"my password is River#22\"", audioPointer))])
        let withImage = chat([FakeMessage(role: "user", content: parts("\"my password is River#22\"", audioPointer, imagePointer))])
        let a = try AIDataOwnershipCore.scanChatGPTExport(data: typed)
        let b = try AIDataOwnershipCore.scanChatGPTExport(data: withAudio)
        #expect(a.findingCount == 1)
        #expect(a.findingsByKind.map(\.kind) == [.password])
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        #expect(try encoder.encode(a) == encoder.encode(b))

        let c = try AIDataOwnershipCore.scanChatGPTExport(data: withImage)
        #expect(c.unreadPhotoCount == 1)
        let expected = String(decoding: try encoder.encode(a), as: UTF8.self)
            .replacingOccurrences(of: "\"unreadPhotoCount\":0", with: "\"unreadPhotoCount\":1")
        #expect(String(decoding: try encoder.encode(c), as: UTF8.self) == expected)
    }

    // MARK: Speed

    private static func manySpokenMessages(_ count: Int) -> Data {
        chat((0..<count).map { index in
            FakeMessage(role: index.isMultiple(of: 2) ? "user" : "assistant",
                        content: parts(spoken("\"fake spoken words number \(index)\""), audioPointer))
        })
    }

    private static func bestParseTime(_ data: Data) throws -> Double {
        var best = Double.infinity
        for _ in 0..<3 {
            let start = Date()
            _ = try ChatGPTExportParser.parse(data: data)
            best = min(best, Date().timeIntervalSince(start))
        }
        return best
    }

    @Test func twoThousandSpokenMessagesParseInLinearTime() throws {
        let small = Self.manySpokenMessages(500)
        let large = Self.manySpokenMessages(2_000)
        #expect(try messages(large).count == 2_000)
        let smallTime = try Self.bestParseTime(small)
        let largeTime = try Self.bestParseTime(large)
        // 4x the messages: linear is about 4x the time. Loose limits for slow CI runners.
        #expect(largeTime < 5)
        #expect(largeTime < smallTime * 12 + 0.2)
    }
}
