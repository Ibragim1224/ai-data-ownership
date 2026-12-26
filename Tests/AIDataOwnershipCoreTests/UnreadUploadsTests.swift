import Foundation
import Testing
@testable import AIDataOwnershipCore

// Photos and files the user uploaded, which the scan does not read (issue #71).
// All data here is fake.

/// An image part, like the export stores it.
private func image(_ pointer: String) -> [String: Any] {
    ["content_type": "image_asset_pointer", "asset_pointer": pointer]
}

private func attachment(_ id: String, _ mimeType: String?) -> [String: Any] {
    var result: [String: Any] = ["id": id, "name": "fake-name-\(id)"]
    if let mimeType { result["mime_type"] = mimeType }
    return result
}

/// One fake message. `attachments` is `Any` so tests can pass wrong types.
private func message(
    role: String = "user", parts: [Any] = [], attachments: Any? = nil, hidden: Bool = false
) -> [String: Any] {
    var metadata: [String: Any] = [:]
    if let attachments { metadata["attachments"] = attachments }
    if hidden { metadata["is_visually_hidden_from_conversation"] = true }
    return [
        "author": ["role": role],
        "content": ["content_type": "multimodal_text", "parts": parts],
        "metadata": metadata,
    ]
}

/// A fake chat: `visible` messages in a row, `earlier` ones on other branches.
private func chat(_ visible: [[String: Any]], earlier: [[String: Any]] = [], id: String = "c1") -> [String: Any] {
    var mapping: [String: Any] = ["root": ["id": "root"]]
    var parent = "root"
    for (index, message) in visible.enumerated() {
        mapping["v\(index)"] = ["id": "v\(index)", "parent": parent, "message": message]
        parent = "v\(index)"
    }
    for (index, message) in earlier.enumerated() {
        mapping["e\(index)"] = ["id": "e\(index)", "parent": "root", "message": message]
    }
    return ["id": id, "title": "Fake chat", "current_node": parent, "mapping": mapping]
}

private func report(_ chats: [[String: Any]]) throws -> ScanReport {
    try AIDataOwnershipCore.scanChatGPTExport(data: JSONSerialization.data(withJSONObject: chats))
}

/// [photos, files] of one chat.
private func counts(_ visible: [[String: Any]], earlier: [[String: Any]] = []) throws -> [Int?] {
    let result = try report([chat(visible, earlier: earlier)])
    return [result.unreadPhotoCount, result.unreadFileCount]
}

/// The message from the issue: one photo listed twice, one PDF, one question.
private var example: [String: Any] {
    message(
        parts: [image("sediment://file_FAKE1"), "what is this?"],
        attachments: [attachment("file_FAKE1", "image/png"), attachment("file_FAKE2", "application/pdf")])
}

// MARK: - What is counted

@Suite("Unread uploads: counted")
struct UnreadUploadsCountedTests {

    @Test func exampleFromTheIssueIsOnePhotoAndOneFile() throws {
        #expect(try counts([example]) == [1, 1])
    }

    @Test(arguments: ["sediment://file_FAKE1", "file-service://file_FAKE1"])
    func pointerMatchesTheAttachmentWithTheSameID(pointer: String) throws {
        let same = message(parts: [image(pointer)], attachments: [attachment("file_FAKE1", "image/png")])
        #expect(try counts([same]) == [1, 0])
        let other = message(parts: [image(pointer)], attachments: [attachment("file_FAKE2", "image/png")])
        #expect(try counts([other]) == [2, 0])
    }

    @Test func mimeTypeDecidesPhotoOrFile() throws {
        let attachments = [
            attachment("p1", "image/png"), attachment("p2", "IMAGE/JPEG"),
            attachment("f1", "application/pdf"), attachment("f2", "text/image/png"), attachment("f3", nil),
        ]
        #expect(try counts([message(attachments: attachments)]) == [2, 3])
    }

    @Test func imagePointerWinsOverAnAttachmentWithoutType() throws {
        // The pointer already says it is a photo, so it must not also count as a file.
        for type in [nil, "application/octet-stream"] {
            let one = message(parts: [image("sediment://x")], attachments: [attachment("x", type)])
            #expect(try counts([one]) == [1, 0])
        }
    }

    @Test func messageWithOnlyAPhotoIsCountedButStaysSkipped() throws {
        let result = try report([chat([message(parts: [image("sediment://a")]), message(parts: ["hello"])])])
        #expect(result.unreadPhotoCount == 1)
        #expect(result.messageCount == 1)
        #expect(result.userMessageCount == 1)
    }

    @Test func uploadsInEarlierVersionsAreCounted() throws {
        let old = message(parts: [image("sediment://old"), "first try"], attachments: [attachment("doc", "text/csv")])
        #expect(try counts([message(parts: ["second try"])], earlier: [old]) == [1, 1])
    }

    @Test func missingEmptyOrNonTextIDsCountOnceEach() throws {
        let type = "image_asset_pointer"
        let parts: [Any] = [
            ["content_type": type],
            ["content_type": type, "asset_pointer": ""],
            ["content_type": type, "asset_pointer": "sediment://"],
            ["content_type": type, "asset_pointer": "sediment://"],
            ["content_type": type, "asset_pointer": "no separator"],
            ["content_type": type, "asset_pointer": "no separator"],
            ["content_type": type, "asset_pointer": 7],
            ["content_type": type, "asset_pointer": NSNull()],
        ]
        #expect(try counts([message(parts: parts)]) == [8, 0])

        let attachments: [Any] = [
            [String: Any](), ["id": ""], ["id": ""], ["id": " "], ["id": " "], ["id": 5], ["id": 5], ["id": NSNull()],
        ]
        #expect(try counts([message(attachments: attachments)]) == [0, 8])
    }

    @Test func zeroMeansNoUploads() throws {
        #expect(try counts([message(parts: ["hello"])]) == [0, 0])
    }
}

// MARK: - What is not counted

@Suite("Unread uploads: not counted")
struct UnreadUploadsNotCountedTests {

    @Test func voiceChatPartsAreNotCounted() throws {
        let parts: [Any] = [
            ["content_type": "audio_transcription", "text": "hello there"],
            ["content_type": "audio_asset_pointer", "asset_pointer": "sediment://audio"],
            [
                "content_type": "real_time_user_audio_video_asset_pointer",
                "audio_asset_pointer": ["content_type": "audio_asset_pointer", "asset_pointer": "sediment://audio2"],
                "frames_asset_pointers": [image("sediment://frame")],
            ],
        ]
        #expect(try counts([message(parts: parts)]) == [0, 0])
    }

    @Test(arguments: ["assistant", "tool", "system", "someone"])
    func otherRolesAreNotCounted(role: String) throws {
        let made = message(
            role: role, parts: [image("sediment://made")], attachments: [attachment("made2", "application/pdf")])
        #expect(try counts([message(parts: ["draw a cat"]), made], earlier: [made]) == [0, 0])
    }

    @Test func messageWithoutAnAuthorIsNotCounted() throws {
        var unknown = example
        unknown["author"] = nil
        #expect(try counts([unknown]) == [0, 0])
    }

    @Test func hiddenMessagesAreNotCounted() throws {
        let hidden = message(
            parts: [image("sediment://h")], attachments: [attachment("h2", "application/pdf")], hidden: true)
        #expect(try counts([message(parts: ["hello"]), hidden], earlier: [hidden]) == [0, 0])
    }

    @Test func sameFileListedTwiceIsCountedOnce() throws {
        let pdf = attachment("doc", "application/pdf")
        #expect(try counts([message(attachments: [pdf, pdf])]) == [0, 1])
        #expect(try counts([message(parts: [image("sediment://a"), image("file-service://a")])]) == [1, 0])
    }

    @Test func uploadRepeatedInAnEditedVersionIsCountedOnce() throws {
        #expect(try counts([example], earlier: [example, example]) == [1, 1])
    }

    @Test func sameUploadInTwoChatsIsCountedOnce() throws {
        let result = try report([chat([example]), chat([example], id: "c2")])
        #expect(result.unreadPhotoCount == 1)
        #expect(result.unreadFileCount == 1)
    }
}

// MARK: - Report and broken data

@Suite("Unread uploads: report and broken data")
struct UnreadUploadsReportTests {

    @Test func wrongTypesDoNotCrash() throws {
        let wrongLists: [Any] = ["text", 5, true, NSNull(), ["id": "a"], [5, "text", NSNull(), [1]] as [Any]]
        for wrong in wrongLists {
            #expect(try counts([message(parts: ["hello"], attachments: wrong)]) == [0, 0])
        }
        // A wrong mime_type is like a missing one.
        #expect(try counts([message(attachments: [["id": "a", "mime_type": 5]])]) == [0, 1])

        var broken = message()
        broken["metadata"] = "text"
        broken["content"] = ["parts": "text"]
        #expect(try counts([broken]) == [0, 0])
        broken["content"] = 7
        #expect(try counts([broken]) == [0, 0])
    }

    @Test func otherReadersReportNotCounted() throws {
        let plain = Conversation(id: "c", title: "Fake", createdAt: nil, updatedAt: nil, messages: [])
        #expect(plain.uploads == nil)
        let result = ScanReport(conversations: [plain], findings: [])
        #expect(result.unreadPhotoCount == nil)
        #expect(result.unreadFileCount == nil)

        let claude = try #require(Bundle.module.url(forResource: "claude-simple", withExtension: "json", subdirectory: "Fixtures"))
        let claudeReport = try AIDataOwnershipCore.scanClaudeExport(data: Data(contentsOf: claude))
        #expect(claudeReport.conversationCount > 0)
        #expect(claudeReport.unreadPhotoCount == nil)
        #expect(claudeReport.unreadFileCount == nil)
    }

    @Test func oneCountedChatIsEnoughForANumber() {
        let chats = [nil, []].map { (uploads: [Upload]?) in
            Conversation(id: "c", title: "Fake", createdAt: nil, updatedAt: nil, messages: [], uploads: uploads)
        }
        #expect(ScanReport(conversations: chats, findings: []).unreadPhotoCount == 0)
    }

    @Test func otherResultsStayTheSame() throws {
        let secret = message(parts: ["my card is 4111 1111 1111 1111"])
        var withUploads = secret
        withUploads["content"] = ["parts": [image("sediment://a"), "my card is 4111 1111 1111 1111"]]
        withUploads["metadata"] = ["attachments": [attachment("b", "application/pdf")]]
        let before = try report([chat([secret])])
        let after = try report([chat([withUploads])])
        #expect(after.findings == before.findings)
        #expect(after.findingCount == 1)
        #expect(after.messageCount == before.messageCount)
        #expect(after.months == before.months)
        #expect(after.privacyScore == before.privacyScore)
    }

    @Test func reportHoldsNumbersOnly() throws {
        let result = try report([chat([example])])
        let data = try JSONEncoder().encode(result)
        let json = String(decoding: data, as: UTF8.self)
        for secret in ["FAKE1", "FAKE2", "fake-name", "sediment", "image/png"] {
            #expect(!json.contains(secret), "report JSON leaked an upload detail")
        }
        #expect(json.contains("\"unreadPhotoCount\":1"))
        #expect(try JSONDecoder().decode(ScanReport.self, from: data) == result)
    }
}
