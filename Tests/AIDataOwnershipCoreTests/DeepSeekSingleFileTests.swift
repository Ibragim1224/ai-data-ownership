import Foundation
import Testing
@testable import AIDataOwnershipCore

// The DeepSeek layout with one "conversations.json" for all chats (issue #95).
// All values are invented. The format is unverified.

// MARK: - Building fake files

/// The chat from the issue.
private let exampleChat = #"""
{"id": "00000000-0000-4000-8000-000000000001", "title": "Fake wifi chat",
 "inserted_at": "2026-10-02T10:00:00.000000+08:00", "updated_at": "2026-10-02T10:05:00.000000+08:00",
 "mapping": {
   "root": {"id": "root", "parent": null, "children": ["1"], "message": null},
   "1": {"id": "1", "parent": "root", "children": ["2"], "message": {"model": "deepseek-chat",
         "inserted_at": "2026-10-02T10:00:00.000000+08:00",
         "fragments": [{"type": "REQUEST", "content": "my password is River#22"}]}},
   "2": {"id": "2", "parent": "1", "children": [], "message": {"model": "deepseek-chat",
         "inserted_at": "2026-10-02T10:01:00.000000+08:00",
         "fragments": [{"type": "THINK", "content": "(fake)"}, {"type": "RESPONSE", "content": "Hello!"}]}}}}
"""#

/// 2026-10-02T10:00:00+08:00
private let october2 = Date(timeIntervalSince1970: 1_790_906_400)

/// One node of "mapping". minute = nil gives a message without a date.
private func node(_ key: String, parent: String?, minute: Int? = nil, _ fragments: String) -> String {
    let parent = parent.map { "\"\($0)\"" } ?? "null"
    let date = minute.map { "\"inserted_at\": \"2026-10-02T10:\($0 < 10 ? "0" : "")\($0):00+08:00\", " } ?? ""
    return #""\#(key)": {"id": "\#(key)", "parent": \#(parent), "children": [], "message": {\#(date)"fragments": [\#(fragments)]}}"#
}

private func request(_ text: String) -> String { #"{"type": "REQUEST", "content": "\#(text)"}"# }
private func response(_ text: String) -> String { #"{"type": "RESPONSE", "content": "\#(text)"}"# }

private func chat(_ id: String, updated: String? = nil, _ nodes: String...) -> String {
    let date = updated.map { #""updated_at": "\#($0)", "# } ?? ""
    return #"{"id": "\#(id)", "title": "Fake", \#(date)"mapping": {\#(nodes.joined(separator: ","))}}"#
}

/// A chat with one user message.
private func smallChat(_ id: String, _ text: String, updated: String? = nil) -> String {
    chat(id, updated: updated, node("1", parent: nil, request(text)))
}

/// The same chat as a chat_sessions/<id>.json file.
private func session(_ id: String, _ text: String, updated: String? = nil) -> String {
    let date = updated.map { #""updated_at": "\#($0)", "# } ?? ""
    return #"{"id": "\#(id)", \#(date)"messages": [{"id": 1, "role": "USER", "fragments": [\#(request(text))]}]}"#
}

private func list(_ chats: String...) -> String { "[\(chats.joined(separator: ",\n"))]" }

private func parse(_ json: String) throws -> DeepSeekExport {
    try withFile(Data(json.utf8)) { try DeepSeekExportReader.read($0) }
}

private func withFile<T>(_ data: Data, name: String = "conversations.json", _ body: (URL) throws -> T) throws -> T {
    let temp = try makeZipTestFolder()
    defer { try? FileManager.default.removeItem(at: temp) }
    let url = temp.appendingPathComponent(name)
    try data.write(to: url)
    return try body(url)
}

/// Calls body twice: with the files as a ZIP and as an unzipped folder.
/// Checks that no temp file is left, also after an error.
private func withZipAndFolder(
    _ files: KeyValuePairs<String, String>, limits: ZipLimits = .default,
    _ body: (_ read: () throws -> DeepSeekExport) throws -> Void
) throws {
    let temp = try makeZipTestFolder()
    defer { try? FileManager.default.removeItem(at: temp) }
    let zip = try FakeZip(files.map { .stored($0.key, $0.value) }).write(in: temp)
    let folder = temp.appendingPathComponent("folder")
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    for (path, text) in files {
        let url = folder.appendingPathComponent(path)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(text.utf8).write(to: url)
    }
    let out = temp.appendingPathComponent("out")
    for url in [zip, folder] {
        try body { try DeepSeekExportReader.read(url, tempDirectory: out, limits: limits) }
        #expect(filesIn(out).isEmpty)
    }
}

private func fixture(_ name: String) throws -> Data {
    try Data(contentsOf: #require(Bundle.module.url(forResource: name, withExtension: "json", subdirectory: "Fixtures")))
}

// MARK: - Reading the layout

@Suite("DeepSeek conversations.json: chats and messages")
struct DeepSeekSingleFileParserTests {

    @Test func exampleFromTheIssue() throws {
        let export = try parse(list(exampleChat))
        let chat = try #require(export.conversations.first)
        #expect(export.conversations.count == 1)
        #expect(chat.id == "00000000-0000-4000-8000-000000000001")
        #expect(chat.title == "Fake wifi chat")
        #expect(chat.createdAt == october2)
        #expect(chat.updatedAt == october2.addingTimeInterval(300))
        #expect(chat.messages.map(\.id) == ["1", "2", "2#thinking"])
        #expect(chat.messages.map(\.role) == [.user, .assistant, .assistant])
        #expect(chat.messages.map(\.text) == ["my password is River#22", "Hello!", "(fake)"])
        #expect(chat.messages.map(\.createdAt) == [0, 60, 60].map { october2.addingTimeInterval($0) })
        #expect(chat.messages.filter(DeepSeekExportParser.isThinking).map(\.text) == ["(fake)"])
        #expect(export.thinkingFragmentCount == 1)
        #expect(export.skippedFragmentCount == 0)
        #expect(export.unreadableFileCount == 0)
        #expect(export.sessionsWithoutIDCount == 0)
    }

    /// Edited questions and regenerated answers are siblings. All are kept, oldest first.
    @Test func everyBranchIsRead() throws {
        let export = try parse(list(chat("a",
            node("1", parent: nil, minute: 0, request("question")),
            node("2", parent: "1", minute: 3, response("second answer")),
            node("3", parent: "1", minute: 1, response("first answer")),
            node("4", parent: "3", minute: 2, request("follow-up")),
            node("5", parent: nil, minute: 5, request("edited question")),
            node("6", parent: "5", minute: 6, #"{"type": "TEMPLATE_RESPONSE", "content": "template"}"#))))
        let messages = try #require(export.conversations.first?.messages)
        #expect(messages.map(\.text) == ["question", "first answer", "follow-up", "second answer", "edited question", "template"])
        #expect(messages.map(\.role) == [.user, .assistant, .user, .assistant, .user, .assistant])
    }

    /// With no dates, or the same date, the keys decide. "2" comes before "10".
    @Test(arguments: [nil, 7])
    func keyOrderWithMissingOrEqualDates(minute: Int?) throws {
        let keys = ["b", "10", "a", "9", "100", "1", "2", "11", "20", "3"]
        let nodes = keys.map { node($0, parent: nil, minute: minute, request("text \($0)")) }.joined(separator: ",")
        let export = try parse(#"[{"id": "a", "mapping": {\#(nodes)}}]"#)
        #expect(export.conversations.first?.messages.map(\.id) == ["1", "2", "3", "9", "10", "11", "20", "100", "a", "b"])
    }

    @Test func sortedKeysHandlesOddKeys() {
        // Too big for Int, leading zeros, a minus sign, an empty key, non-ASCII digits.
        let keys = ["99999999999999999999999", "100000000000000000000000", "01", "1", "0", "-1", "", "٣", "2a", "root"]
        let sorted = DeepSeekExportParser.sortedKeys(Dictionary(uniqueKeysWithValues: keys.map { ($0, 0) }))
        #expect(sorted == ["0", "01", "1", "99999999999999999999999", "100000000000000000000000", "", "-1", "2a", "root", "٣"])
    }

    /// The key is the id, not the "id" field. A number as parent works too.
    @Test func theKeyIsTheMessageID() throws {
        let export = try parse(#"""
        [{"id": 7, "mapping": {
          "2": {"id": "other", "parent": 1, "message": {"fragments": [{"type": "RESPONSE", "content": "answer"}]}},
          "1": {"message": {"fragments": [{"type": "REQUEST", "content": "question"}]}}}}]
        """#)
        #expect(export.conversations.first?.id == "7")
        #expect(export.conversations.first?.messages.map(\.id) == ["1", "2"])
    }

    /// An empty node still links its replies: "3" stays below "1", before "4".
    @Test func nullMessageInTheMiddle() throws {
        let export = try parse(list(chat("a",
            node("1", parent: nil, minute: 0, request("question")),
            #""2": {"id": "2", "parent": "1", "children": ["3"], "message": null}"#,
            node("3", parent: "2", minute: 9, response("late answer")),
            node("4", parent: nil, minute: 5, request("other branch")))))
        #expect(export.conversations.first?.messages.map(\.id) == ["1", "3", "4"])
    }

    @Test func parentCycleKeepsEveryMessage() throws {
        let export = try parse(list(chat("a",
            node("1", parent: "2", minute: 1, request("a")),
            node("2", parent: "1", minute: 0, response("b")),
            node("3", parent: "3", request("own parent")),
            node("4", parent: "missing", request("lost parent")))))
        #expect(export.conversations.first?.messages.map(\.id) == ["3", "4", "2", "1"])
    }

    @Test func deepChainUsesNoRecursion() throws {
        let nodes = (0..<20_000).map { node("\($0)", parent: $0 == 0 ? nil : "\($0 - 1)", request("turn \($0)")) }
        let export = try parse(#"[{"id": "deep", "mapping": {\#(nodes.joined(separator: ","))}}]"#)
        #expect(export.conversations.first?.messages.map(\.id) == (0..<20_000).map(String.init))
    }

    /// Only file names are kept. Search, tool and unknown fragments are counted.
    @Test func fileSearchAndToolFragments() throws {
        let export = try parse(list(chat("a", node("1", parent: nil, #"""
        {"type": "FILE", "content": "SECRET", "files": [
          {"file_id": "SECRET", "file_name": "one.pdf", "file_size": 10, "content": "SECRET"},
          {"file_name": "two.txt"}, {"file_name": null}, {"file_id": "SECRET"}, "SECRET", 5]},
        {"type": "FILE", "file_id": "SECRET", "file_name": "three.png"},
        {"type": "FILE", "file_name": "four.pdf", "files": [{"file_name": "four.pdf"}]},
        {"type": "FILE", "files": "SECRET"},
        {"type": "FILE", "files": null},
        {"type": "SEARCH", "content": "SECRET", "results": [{"title": "SECRET"}]},
        {"type": "TOOL_CALL", "content": "SECRET"},
        {"type": "SOMETHING_NEW", "content": "SECRET"},
        {"content": "SECRET"}, "SECRET",
        {"type": "REQUEST", "content": "see the files"}
        """#))))
        #expect(export.attachmentFileNames == ["one.pdf", "two.txt", "three.png", "four.pdf"])
        #expect(export.skippedFragmentCount == 5)
        #expect(export.conversations.first?.messages.map(\.text) == ["see the files"])
    }

    /// The files list is only known from this layout. Session files read as before.
    @Test func sessionFilesIgnoreTheFilesList() throws {
        let json = #"{"id": "s", "messages": [{"id": 1, "fragments": [{"type": "FILE", "files": [{"file_name": "one.pdf"}]}]}]}"#
        var counts = DeepSeekExport()
        _ = try DeepSeekExportParser.parseSession(data: Data(json.utf8), counts: &counts)
        #expect(counts == DeepSeekExport())
    }

    @Test func severalFragmentsInOneMessage() throws {
        let export = try parse(list(chat("a",
            node("1", parent: nil, [response("answer 1"), request("part 1"), request("part 2"), response("answer 2"),
                                    #"{"type": "THINK", "content": "hmm"}"#].joined(separator: ",")),
            node("2", parent: "1", [request(" "), response("only an answer")].joined(separator: ",")))))
        let messages = try #require(export.conversations.first?.messages)
        #expect(messages.map(\.id) == ["1", "1#response", "1#thinking", "2"])
        #expect(messages.map(\.role) == [.user, .assistant, .assistant, .assistant])
        #expect(messages.map(\.text) == ["part 1\npart 2", "answer 1\nanswer 2", "hmm", "only an answer"])
    }

    /// A chat without an id is still read, so its text is scanned. Only one with no text is skipped.
    @Test func chatsWithoutAnID() throws {
        let one = #"{"mapping": {\#(node("1", parent: nil, request("first")))}}"#
        let two = #"{"id": null, "mapping": {\#(node("1", parent: nil, request("second")))}}"#
        let export = try parse(list(one, two, #"{"title": "nothing in it"}"#))
        #expect(export.conversations.map(\.messages.first?.text) == ["first", "second"])
        #expect(Set(export.conversations.map(\.id)).count == 2)
        #expect(export.sessionsWithoutIDCount == 1)

        // A real id that looks like our made-up one is another chat. Both are kept.
        let madeUp = try #require(export.conversations.first?.id)
        #expect(try parse(list(one, smallChat(madeUp, "real"))).conversations.map(\.messages.first?.text) == ["first", "real"])
    }

    /// Chats with no messages are kept next to a real one, like in the other layout.
    @Test func emptyChatNextToARealOne() throws {
        let empty = #"{"id": "empty", "mapping": {"root": {"id": "root", "parent": null, "children": [], "message": null}}}"#
        let export = try parse(list(empty, "null", "5", smallChat("a", "hi")))
        #expect(export.conversations.map(\.id) == ["empty", "a"])
    }

    @Test func oddShapesNeverCrash() throws {
        let odd = [
            #"{"id": "x"}"#, #"{"id": "x", "mapping": null}"#, #"{"id": "x", "mapping": []}"#,
            #"{"id": "x", "title": 5, "inserted_at": 1e300, "updated_at": [], "mapping": {"1": null, "2": 5, "3": []}}"#,
            #"{"id": "x", "mapping": {"1": {"parent": {}, "message": 5}, "2": {"message": {"fragments": null}}}}"#,
            #"{"id": "x", "mapping": {"1": {"message": {"fragments": [null, 1, {"type": null}, {"type": "REQUEST", "content": 5}]}}}}"#,
        ]
        for json in odd {
            let export = try parse(list(json, smallChat("a", "hi")))
            #expect(export.conversations.map(\.id) == ["x", "a"])
            #expect(export.conversations.first?.messages.isEmpty == true)
        }
    }
}

// MARK: - Finding the file

@Suite("DeepSeek conversations.json: ZIP, folder, single file")
struct DeepSeekSingleFileReaderTests {

    /// It looks like a chat list, so a test fails if it is ever read.
    static let userFile = list(smallChat("fake-user", "SECRET alex@example.invalid", updated: "2027-01-01T00:00:00Z"))

    @Test(arguments: ["", "export/", "Fake Export 2026/data/"])
    func zipAndFolder(root: String) throws {
        try withZipAndFolder([
            "\(root)user.json": Self.userFile,
            "\(root)conversations.json": list(exampleChat, smallChat("b", "hi")),
            "__MACOSX/\(root)conversations.json": Self.userFile,
            "\(root)._conversations.json": "junk",
        ]) { read in
            let export = try read()
            #expect(export.conversations.map(\.id) == ["00000000-0000-4000-8000-000000000001", "b"])
            #expect(export.conversations.map(\.messages.count) == [3, 1])
            #expect(export.unreadableFileCount == 0)
        }
    }

    @Test func userFileIsNeverRead() throws {
        // Alone: no chats. Next to chats: not read, also when it is broken.
        try withZipAndFolder(["export/user.json": Self.userFile]) { read in
            #expect(throws: DeepSeekExportError.noChatSessions) { try read() }
        }
        try withZipAndFolder(["export/user.json": "{ broken", "export/conversations.json": list(exampleChat)]) { read in
            let export = try read()
            #expect(export.unreadableFileCount == 0)
        }
    }

    @Test func macMetadataIsNeverRead() throws {
        try withZipAndFolder([
            "__MACOSX/conversations.json": list(exampleChat), "export/__MACOSX/conversations.json": list(exampleChat),
        ]) { read in
            #expect(throws: DeepSeekExportError.noChatSessions) { try read() }
        }
    }

    /// A byte order mark, spaces, or another name (a second download gets "(1)") are fine.
    @Test func singleFileNames() throws {
        let json = list(exampleChat)
        let files: [(String, Data)] = [
            ("conversations.json", Data(json.utf8)),
            ("Conversations.JSON", Data(json.utf8)),
            ("conversations (1).json", Data("\r\n\t \(json)\n".utf8)),
            ("fake", Data([0xEF, 0xBB, 0xBF]) + Data(json.utf8)),
        ]
        for (name, data) in files {
            #expect(try withFile(data, name: name) { try DeepSeekExportReader.read($0) }.conversations.count == 1, "\(name)")
        }
        // A ZIP with the wrong name is still read as a ZIP.
        let zip = FakeZip([.stored("conversations.json", json)]).data()
        #expect(try withFile(zip) { try DeepSeekExportReader.read($0) }.conversations.count == 1)
    }

    /// The backup has another chat, a newer copy, or is broken: it is not read at all.
    @Test func topMostCopyWins() throws {
        for backup in [list(smallChat("a", "backup", updated: "2027-01-01T00:00:00Z"), smallChat("extra", "x")), "[{ broken"] {
            try withZipAndFolder([
                "export/a backup/conversations.json": backup,
                "export/conversations.json": list(smallChat("a", "top", updated: "2026-01-01T00:00:00Z")),
                "export/backup/old/conversations.json": backup,
            ]) { read in
                let export = try read()
                #expect(export.conversations.map(\.messages.first?.text) == ["top"])
                #expect(export.unreadableFileCount == 0)
            }
        }
    }

    /// A ChatGPT file in front does not hide the DeepSeek file. A broken one is counted.
    @Test func theNextCopyIsTriedWhenTheFirstHasNoDeepSeekChats() throws {
        let chatGPT = String(decoding: try fixture("simple"), as: UTF8.self)
        for (first, unreadable) in [(chatGPT, 0), ("[]", 0), ("[{ broken", 1)] {
            try withZipAndFolder([
                "conversations.json": first, "deepseek/conversations.json": list(smallChat("a", "hi")),
            ]) { read in
                let export = try read()
                #expect(export.conversations.map(\.id) == ["a"])
                #expect(export.unreadableFileCount == unreadable)
            }
        }
    }

    // MARK: Both layouts

    /// "file" = conversations.json wins, "session" = chat_sessions wins.
    @Test(arguments: [
        ("2026-01-01T00:00:00Z", "2026-01-02T00:00:00Z", "file"),
        ("2026-01-02T00:00:00Z", "2026-01-01T00:00:00Z", "session"),
        ("2026-01-01T08:00:00+08:00", "2026-01-01T00:00:00Z", "session"), // the same moment
        (nil, "2026-01-02T00:00:00Z", "session"),
        ("2026-01-01T00:00:00Z", nil, "session"),
        (nil, nil, "session"),
        ("not a date", "2026-01-02T00:00:00Z", "session"),
    ] as [(String?, String?, String)])
    func bothLayoutsCountEachChatOnce(sessionDate: String?, fileDate: String?, winner: String) throws {
        try withZipAndFolder([
            "x/chat_sessions/a.json": session("a", "session", updated: sessionDate),
            "x/chat_sessions/b.json": session("b", "only a session"),
            "x/conversations.json": list(smallChat("c", "only in the file"), smallChat("a", "file", updated: fileDate)),
        ]) { read in
            let export = try read()
            #expect(export.conversations.map(\.id) == ["a", "b", "c"])
            #expect(export.conversations.map(\.messages.first?.text) == [winner, "only a session", "only in the file"])
        }
    }

    /// Counts and file names come from the copy that won, never from both.
    @Test func countsComeFromTheWinner() throws {
        let fragments = { (name: String) in
            #"{"type": "THINK", "content": "hm"}, {"type": "SEARCH"}, {"type": "FILE", "file_name": "\#(name)"}"#
        }
        for (date, name) in [("2026-01-02T00:00:00Z", "file.pdf"), ("2025-01-02T00:00:00Z", "session.pdf")] {
            try withZipAndFolder([
                "chat_sessions/a.json": #"{"id": "a", "updated_at": "2026-01-01T00:00:00Z", "messages": [{"id": 1, "fragments": [\#(fragments("session.pdf"))]}]}"#,
                "conversations.json": list(chat("a", updated: date, node("1", parent: nil, fragments("file.pdf")))),
            ]) { read in
                let export = try read()
                #expect(export.conversations.count == 1)
                #expect(export.thinkingFragmentCount == 1)
                #expect(export.skippedFragmentCount == 1)
                #expect(export.attachmentFileNames == [name])
            }
        }
    }

    /// The index gives the session file its missing date and title before the copies are compared.
    /// It never fills in chats from conversations.json.
    @Test func indexBelongsToSessionFiles() throws {
        try withZipAndFolder([
            "chat_session_index.json": #"[{"id": "a", "title": "From the index", "updated_at": "2026-01-01T00:00:00Z"}, {"id": "b", "title": "From the index"}]"#,
            "chat_sessions/a.json": session("a", "session"),
            "conversations.json": list(smallChat("a", "file", updated: "2026-01-02T00:00:00Z"), #"{"id": "b"}"#),
        ]) { read in
            let export = try read()
            #expect(export.conversations.map(\.messages.first?.text) == ["file", nil])
            #expect(export.conversations.map(\.title) == ["Fake", ""])
        }
    }

    /// Two session files with the same id both stay, also next to a conversations.json.
    @Test func sessionFilesAreNeverMergedWithEachOther() throws {
        try withZipAndFolder([
            "chat_sessions/a.json": session("a", "my password is Alpha#11"),
            "chat_sessions/a2.json": session("a", "my password is Beta#22"),
            "conversations.json": list(smallChat("c", "hi")),
        ]) { read in
            let export = try read()
            #expect(export.conversations.map(\.id) == ["a", "a", "c"])
            let texts = export.conversations.map(\.messages.first?.text)
            #expect(texts == ["my password is Alpha#11", "my password is Beta#22", "hi"])
            #expect(Scanner(detectors: AIDataOwnershipCore.defaultDetectors).scan(export.conversations).filter { $0.kind == .password }.count == 2)
        }
    }

    /// The copy in conversations.json is compared with the newest session file
    /// of that id, and never replaces more than that one.
    @Test(arguments: [
        ("2026-01-01T00:00:00Z", "2026-01-03T00:00:00Z", "2026-01-04T00:00:00Z", ["one", "file"]),
        ("2026-01-03T00:00:00Z", "2026-01-01T00:00:00Z", "2026-01-04T00:00:00Z", ["file", "two"]),
        ("2026-01-01T00:00:00Z", "2026-01-03T00:00:00Z", "2026-01-02T00:00:00Z", ["one", "two"]),
        ("2026-01-01T00:00:00Z", nil, "2026-01-04T00:00:00Z", ["one", "two"]),
        (nil, "2026-01-01T00:00:00Z", "2026-01-04T00:00:00Z", ["one", "two"]),
    ] as [(String?, String?, String, [String])])
    func sameIDInTwoSessionFilesAndTheSingleFile(one: String?, two: String?, file: String, expected: [String]) throws {
        try withZipAndFolder([
            "chat_sessions/a.json": session("a", "one", updated: one),
            "chat_sessions/a2.json": session("a", "two", updated: two),
            "conversations.json": list(smallChat("a", "file", updated: file)),
        ]) { read in
            let export = try read()
            #expect(export.conversations.map(\.messages.first?.text) == expected)
        }
    }

    /// All three copies are compared: the newest wins, also when an older one comes after it.
    @Test func sameIDTwiceInTheSingleFileAndInASession() throws {
        try withZipAndFolder([
            "chat_sessions/a.json": session("a", "session", updated: "2026-01-01T00:00:00Z"),
            "conversations.json": list(smallChat("a", "newest", updated: "2026-01-03T00:00:00Z"),
                                       smallChat("a", "older", updated: "2026-01-02T00:00:00Z")),
        ]) { read in
            let export = try read()
            #expect(export.conversations.map(\.messages.first?.text) == ["newest"])
        }
    }

    @Test func sameIDTwiceInOneFile() throws {
        let export = try parse(list(
            smallChat("a", "old", updated: "2026-01-01T00:00:00Z"), smallChat("b", "first"),
            smallChat("a", "new", updated: "2026-01-02T00:00:00Z"), smallChat("b", "second")))
        #expect(export.conversations.map(\.messages.first?.text) == ["new", "first"])
    }

    /// A chat_sessions export next to another app's conversations.json reads exactly as before.
    @Test func otherAppsFileNextToSessionFiles() throws {
        let sessionFile = session("a", "hi")
        var expected: DeepSeekExport?
        try withZipAndFolder(["chat_sessions/a.json": sessionFile]) { expected = try $0() }
        for name in ["simple", "claude-simple", "claude-manifest"] {
            let other = String(decoding: try fixture(name), as: UTF8.self)
            try withZipAndFolder(["chat_sessions/a.json": sessionFile, "conversations.json": other]) { read in
                let export = try read()
                #expect(export == expected)
            }
        }
        // Without a conversations.json, session files with the same id all stay, as before.
        try withZipAndFolder(["chat_sessions/a.json": sessionFile, "chat_sessions/b.json": sessionFile]) { read in
            let export = try read()
            #expect(export.conversations.map(\.id) == ["a", "a"])
        }
        // Inside chat_sessions it is a session file with the wrong shape, as before.
        try withZipAndFolder(["chat_sessions/a.json": sessionFile, "chat_sessions/conversations.json": list(exampleChat)]) { read in
            let export = try read()
            #expect(export.conversations.map(\.id) == ["a"])
            #expect(export.unreadableFileCount == 1)
        }
    }

    // MARK: Broken files and other apps

    /// Cut off in different places, empty, not JSON, or broken inside the last chat.
    static let brokenFiles: [String] = [
        String(list(exampleChat).dropLast()), String(list(exampleChat).dropLast(40)), String(exampleChat.prefix(60)),
        "[", "", "  ", "not json", "[{ broken", list(exampleChat) + "]", list(exampleChat, #"{"id": tru}"#),
    ]

    @Test(arguments: brokenFiles.indices)
    func brokenFile(index: Int) throws {
        let broken = Self.brokenFiles[index]
        // Alone: an error, never an empty or half report.
        #expect(throws: DeepSeekExportError.invalidJSON) { try parse(broken) }
        try withZipAndFolder(["x/conversations.json": broken, "x/user.json": Self.userFile]) { read in
            #expect(throws: DeepSeekExportError.invalidJSON) { try read() }
        }
        // Next to a session file: counted, and the rest is read.
        try withZipAndFolder(["x/conversations.json": broken, "x/chat_sessions/a.json": session("a", "hi")]) { read in
            let export = try read()
            #expect(export.conversations.map(\.id) == ["a"])
            #expect(export.unreadableFileCount == 1)
        }
        // Next to only broken session files: still an error.
        try withZipAndFolder(["conversations.json": broken, "chat_sessions/a.json": "{"]) { read in
            #expect(throws: DeepSeekExportError.invalidJSON) { try read() }
        }
    }

    @Test func goodFileNextToABrokenSessionFile() throws {
        try withZipAndFolder(["conversations.json": list(smallChat("a", "hi")), "chat_sessions/a.json": "{"]) { read in
            let export = try read()
            #expect(export.conversations.map(\.id) == ["a"])
            #expect(export.unreadableFileCount == 1)
        }
    }

    @Test func badLetterIsReplaced() throws {
        var data = Data(list(smallChat("a", "caf#")).utf8)
        data[try #require(data.firstIndex(of: UInt8(ascii: "#")))] = 0xE9
        let export = try withFile(data) { try DeepSeekExportReader.read($0) }
        #expect(export.conversations.map { $0.messages.map(\.text) } == [["caf\u{FFFD}"]])
    }

    /// Valid JSON, but no DeepSeek chat in it.
    static let otherContent: [String] = [
        "[]", "{}", "null", "[1, null, []]", #"{"id": "a", "mapping": {}}"#,
        #"[{"id": "a", "mapping": {"root": {"id": "root", "parent": null, "children": [], "message": null}}}]"#,
        #"[{"id": "a", "mapping": {"1": {"message": {"inserted_at": "2026-10-02T10:00:00Z"}}}}]"#,
        #"[{"id": "a", "fragments": [], "mapping": {"1": {"fragments": [], "message": {"fragments": null}}}}]"#,
        // ChatGPT messages with an unknown "fragments" key.
        #"[{"id": "a", "mapping": {"1": {"message": {"author": {"role": "user"}, "fragments": []}}}}]"#,
        #"[{"id": "a", "mapping": {"1": {"message": {"content": {"parts": ["hi"]}, "fragments": []}}}}]"#,
    ]

    @Test func otherContentIsNeverAnEmptyReport() throws {
        let names = ["simple", "fake-conversations", "edited-branch", "missing-fields", "image-part", "parent-cycle",
                     "claude-simple", "claude-blocks", "claude-branches", "claude-missing-fields", "claude-manifest"]
        let files = Self.otherContent + (try names.map { String(decoding: try fixture($0), as: UTF8.self) })
        for json in files {
            #expect(throws: DeepSeekExportError.noChatSessions, "\(json.prefix(80))") { try parse(json) }
            try withZipAndFolder(["x/conversations.json": json]) { read in
                #expect(throws: DeepSeekExportError.noChatSessions) { try read() }
            }
        }
    }

    // MARK: Safety

    @Test func sizeLimits() throws {
        let json = list(exampleChat)
        let small = ZipLimits(maxEntryBytes: 100, maxTotalBytes: 1_000_000)
        let smallTotal = ZipLimits(maxEntryBytes: 1_000_000, maxTotalBytes: 100)
        for limits in [small, smallTotal] {
            #expect(throws: ZipError.tooLarge) {
                try withFile(Data(json.utf8)) { try DeepSeekExportReader.read($0, limits: limits) }
            }
            try withZipAndFolder(["conversations.json": json], limits: limits) { read in
                #expect(throws: ZipError.tooLarge) { try read() }
            }
            // Session files that fit are still read. The big file is not.
            let sessionFile = #"{"id": "s"}"#
            try withZipAndFolder(["conversations.json": json, "chat_sessions/s.json": sessionFile], limits: limits) { read in
                let export = try read()
                #expect(export.conversations.map(\.id) == ["s"])
                #expect(export.unreadableFileCount == 1)
            }
        }
    }

    /// A file of exactly the limit is read. One byte more is too large.
    @Test func exactSizeLimit() throws {
        let json = list(smallChat("a", "hi"))
        let padded = json + String(repeating: " ", count: 700 - json.utf8.count)
        #expect(padded.utf8.count == 700)
        func bothLimits(_ size: UInt64) -> [ZipLimits] {
            [ZipLimits(maxEntryBytes: size, maxTotalBytes: 1_000_000), ZipLimits(maxEntryBytes: 1_000_000, maxTotalBytes: size)]
        }
        for limits in bothLimits(700) {
            let export = try withFile(Data(padded.utf8)) { try DeepSeekExportReader.read($0, limits: limits) }
            #expect(export.conversations.map(\.id) == ["a"])
            try withZipAndFolder(["conversations.json": padded], limits: limits) { read in
                let export = try read()
                #expect(export.conversations.map(\.id) == ["a"])
            }
        }
        for limits in bothLimits(699) {
            #expect(throws: ZipError.tooLarge) {
                try withFile(Data(padded.utf8)) { try DeepSeekExportReader.read($0, limits: limits) }
            }
            try withZipAndFolder(["conversations.json": padded], limits: limits) { read in
                #expect(throws: ZipError.tooLarge) { try read() }
            }
        }
    }

    /// Session files and conversations.json share one total size limit.
    @Test func bothLayoutsShareTheTotalSizeLimit() throws {
        let sessionFile = session("a", "hi")
        let singleFile = list(smallChat("b", "hello"))
        let total = UInt64(sessionFile.utf8.count + singleFile.utf8.count)
        for (maxTotalBytes, ids, unreadable) in [(total, ["a", "b"], 0), (total - 1, ["a"], 1)] {
            try withZipAndFolder(
                ["chat_sessions/a.json": sessionFile, "conversations.json": singleFile],
                limits: ZipLimits(maxEntryBytes: 1_000_000, maxTotalBytes: maxTotalBytes)
            ) { read in
                let export = try read()
                #expect(export.conversations.map(\.id) == ids)
                #expect(export.unreadableFileCount == unreadable)
            }
        }
    }

    @Test func zipBombUnsafePathsAndSymlinks() throws {
        let temp = try makeZipTestFolder()
        defer { try? FileManager.default.removeItem(at: temp) }
        let out = temp.appendingPathComponent("out")
        let json = list(exampleChat)
        var link = FakeZip.Entry.stored("export/conversations.json", json)
        link.isSymlink = true
        var damaged = FakeZip.Entry.stored("conversations.json", json)
        damaged.crc32 ^= 1

        let cases: [(FakeZip.Entry, any Error)] = [
            (.deflateRaw("conversations.json", compressed: Data(count: 10), uncompressedSize: 1 << 30), ZipError.compressionRatioTooHigh),
            (damaged, ZipError.badChecksum),
            (link, DeepSeekExportError.noChatSessions),
            (.stored("../conversations.json", json), DeepSeekExportError.noChatSessions),
            (.stored("/conversations.json", json), DeepSeekExportError.noChatSessions),
        ]
        for (number, (entry, expected)) in cases.enumerated() {
            let zip = try FakeZip([entry]).write(in: temp, name: "\(number).zip")
            #expect(performing: { try DeepSeekExportReader.read(zip, tempDirectory: out) },
                    throws: { "\($0)" == "\(expected)" })
            #expect(filesIn(out).isEmpty)
        }
    }

    // MARK: Report

    @Test func scanReport() throws {
        let secretThought = #"{"type": "THINK", "content": "the password is Lake#4477"}"#
        let json = list(exampleChat, chat("b", node("1", parent: nil, secretThought)))
        try withFile(Data(json.utf8)) { url in
            let report = try AIDataOwnershipCore.scanDeepSeekExport(contentsOf: url)
            #expect(report.source == "deepseek")
            #expect(report.findings.map(\.kind) == [.password])
            #expect(report.findings.map(\.messageId) == ["1"])
            // Thinking text is only scanned together with the assistant's messages.
            let all = try AIDataOwnershipCore.scanDeepSeekExport(contentsOf: url, includeAssistantMessages: true)
            #expect(all.findings.contains { $0.messageId == "1#thinking" })
            let encoded = String(decoding: try JSONEncoder().encode(all), as: UTF8.self)
            #expect(!encoded.contains("River#22"))
            #expect(!encoded.contains("Lake#4477"))
        }
    }
}

// MARK: - Speed

@Suite("DeepSeek conversations.json: speed", .serialized)
struct DeepSeekSingleFileSpeedTests {

    /// Seconds of work done by this thread. Waiting for a free processor does not count.
    private func threadTime() -> Double {
        var now = timespec()
        clock_gettime(CLOCK_THREAD_CPUTIME_ID, &now)
        return Double(now.tv_sec) + Double(now.tv_nsec) / 1_000_000_000
    }

    /// 8 times more should take about 8 times longer. Quadratic code takes 64 times.
    private func expectLinear(_ size: Int, messages: (DeepSeekExport) -> Int, _ make: (Int) -> String) throws {
        var best = [size: Double.infinity, size * 8: Double.infinity]
        let files = [size, size * 8].map { (count: $0, json: make($0)) }
        for _ in 0..<3 { // the best of three, taking turns
            for file in files {
                try withFile(Data(file.json.utf8)) { url in
                    let start = threadTime()
                    let export = try DeepSeekExportReader.read(url)
                    best[file.count] = min(best[file.count]!, threadTime() - start)
                    #expect(messages(export) == file.count)
                }
            }
        }
        #expect(best[size * 8]! < max(best[size]!, 0.002) * 24, "\(best)")
    }

    @Test(.timeLimit(.minutes(2))) func manyChats() throws {
        try expectLinear(500, messages: \.conversations.count) { count in
            "[" + (0..<count).map { smallChat("chat-\($0)", "fake text \($0)", updated: "2026-01-01T00:00:00Z") }.joined(separator: ",") + "]"
        }
    }

    @Test(.timeLimit(.minutes(2))) func oneChatWithManyMessages() throws {
        try expectLinear(1_000, messages: { $0.conversations[0].messages.count }) { count in
            let nodes = (0..<count).map { node("\($0)", parent: $0 == 0 ? nil : "\($0 - 1)", minute: 1, request("fake \($0)")) }
            return #"[{"id": "a", "mapping": {\#(nodes.joined(separator: ","))}}]"#
        }
    }
}
