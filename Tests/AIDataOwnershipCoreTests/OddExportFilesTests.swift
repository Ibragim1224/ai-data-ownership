import Foundation
import Testing
@testable import AIDataOwnershipCore

// All data here is fake. Files that are a little broken, or a little different
// from what the readers expect.

@Suite("Odd export files")
struct OddExportFilesTests {

    private static let secret = "my ssn is 326-78-1234"

    /// Two chats of each service: the first one has the title, the second one the secret.
    private static func exports(title: String) -> [(name: String, json: String, read: (Data) throws -> [Conversation])] {
        func gpt(_ id: String, _ title: String, _ text: String) -> String {
            #"{"id":"\#(id)","title":"\#(title)","current_node":"m","mapping":{"m":{"message":{"author":{"role":"user"},"content":{"parts":["\#(text)"]}}}}}"#
        }
        func claude(_ id: String, _ title: String, _ text: String) -> String {
            #"{"uuid":"\#(id)","name":"\#(title)","chat_messages":[{"uuid":"m","sender":"human","text":"\#(text)"}]}"#
        }
        func grok(_ id: String, _ title: String, _ text: String) -> String {
            #"{"conversation":{"id":"\#(id)","title":"\#(title)"},"responses":[{"response":{"_id":"r","sender":"human","message":"\#(text)"}}]}"#
        }
        func gemini(_ time: String, _ text: String) -> String {
            #"{"header":"Gemini Apps","title":"Prompted \#(text)","time":"\#(time)","products":["Gemini Apps"]}"#
        }
        func deepSeek(_ id: String, _ title: String, _ text: String) -> String {
            #"{"id":"\#(id)","title":"\#(title)","mapping":{"1":{"parent":null,"message":{"fragments":[{"type":"REQUEST","content":"\#(text)"}]}}}}"#
        }
        return [
            ("ChatGPT", "[\(gpt("a", title, "hi")),\(gpt("b", "two", secret))]", { try ChatGPTExportParser.parse(data: $0) }),
            ("Claude", "[\(claude("a", title, "hi")),\(claude("b", "two", secret))]", { try ClaudeExportParser.parse(data: $0).conversations }),
            ("Grok", #"{"conversations":[\#(grok("a", title, "hi")),\#(grok("b", "two", secret))]}"#, { try GrokExportParser.parse(data: $0).conversations }),
            ("Gemini", "[\(gemini("2026-01-05T10:00:00Z", title)),\(gemini("2026-01-06T10:00:00Z", secret))]", { try GeminiExportParser.parse(data: $0).conversations }),
            ("DeepSeek", "[\(deepSeek("a", title, "hi")),\(deepSeek("b", "two", secret))]", { data in
                let folder = try makeZipTestFolder()
                defer { try? FileManager.default.removeItem(at: folder) }
                let url = folder.appendingPathComponent("conversations.json")
                try data.write(to: url)
                return try DeepSeekExportReader.read(url).conversations
            }),
        ]
    }

    private func kinds(_ chats: [Conversation]) -> [FindingKind] {
        Scanner(detectors: AIDataOwnershipCore.defaultDetectors).scan(chats).map(\.kind)
    }

    // MARK: Half an emoji

    @Test(arguments: [#"Beach trip \ud83d"#, #"\uDE00 smile"#, #"\ud83d\ud83d\ude00"#, #"\ud83dA"#, #"a\\\ud83d"#])
    func halfAnEmojiDoesNotBreakTheExport(title: String) throws {
        for export in Self.exports(title: title) {
            let chats = try export.read(Data(export.json.utf8))
            #expect(chats.count == 2, "\(export.name)")
            #expect(kinds(chats) == [.ssn], "\(export.name)")
            #expect(chats[0].title.contains("\u{FFFD}"), "\(export.name)")
        }
    }

    @Test func badLetterDoesNotBreakTheExport() throws {
        for export in Self.exports(title: "caf#") {
            var data = Data(export.json.utf8)
            data[try #require(data.firstIndex(of: UInt8(ascii: "#")))] = 0xE9
            let chats = try export.read(data)
            #expect(chats[0].title == "caf\u{FFFD}", "\(export.name)")
            #expect(kinds(chats) == [.ssn], "\(export.name)")
        }
    }

    @Test func cutFilesAreStillAnError() {
        for export in Self.exports(title: #"Beach \ud83d"#) {
            let data = Data(export.json.utf8)
            for length in [data.count - 1, data.count - 20, data.count / 2] {
                #expect(throws: (any Error).self, "\(export.name)") { try export.read(data.prefix(length)) }
            }
        }
    }

    /// Without the name of the field, its messages would be missing and the chat would look clean.
    @Test func badLetterInANameIsAnError() throws {
        let exports = Self.exports(title: "x")
        for (export, name) in zip(exports, ["mapping", "chat_messages", "responses", "title", "fragments"]) {
            var broken = Data(export.json.utf8)
            broken[try #require(broken.range(of: Data("\"\(name)\"".utf8))).lowerBound + 2] = 0xE9
            #expect(throws: (any Error).self, "\(export.name)") { try export.read(broken) }
        }
    }

    /// With a broken sender or type, the message would be missing and the report would look clean.
    @Test func badLetterInAWordThatDecidesIsAnError() throws {
        for (export, word) in zip(Self.exports(title: "x"), ["user", "human", "human", "Gemini Apps", "REQUEST"]) {
            var broken = Data(export.json.utf8)
            let place = try #require(broken.range(of: Data(word.utf8), options: .backwards))
            broken[place.lowerBound + 2] = 0xE9
            #expect(throws: (any Error).self, "\(export.name)") { try export.read(broken) }
        }
        for field in ["role", "sender", "type", "content_type", "header", "products", "parent", "parent_id", "children", "current_node"] {
            for value in [#""a\ud83d""#, #"["b","a\ud83d"]"#] { #expect(throws: (any Error).self) { try LenientJSON.object(with: Data(#"{"\#(field)":\#(value)}"#.utf8)) } }
        }
    }

    /// A part of the file was overwritten, maybe with whole chats in it.
    @Test(arguments: [0xFF, 0x80, 0xE9] as [UInt8])
    func damagedBlockIsAnError(byte: UInt8) throws {
        for export in Self.exports(title: "x#") {
            var data = Data(export.json.utf8)
            let place = try #require(data.firstIndex(of: UInt8(ascii: "#")))
            data.replaceSubrange(place...place, with: [UInt8](repeating: byte, count: 32))
            #expect(throws: (any Error).self, "\(export.name)") { try export.read(data) }
            data.replaceSubrange(place..<place + 32, with: [UInt8](repeating: byte, count: 31))
            #expect(try export.read(data).count == 2, "\(export.name)")
        }
    }

    @Test func onlyTheTwoMistakesAreRepaired() {
        func repaired(_ json: String) -> String? { LenientJSON.repaired(Data(json.utf8)).map { String(decoding: $0, as: UTF8.self) } }
        #expect(repaired(#""\ud83d\ude00 ok \\ud83d \n""#) == nil)          // a whole emoji, and a backslash as text
        #expect(repaired(#""\ud83d x""#) == #""\ufffd x""#)
        #expect(repaired(#""\ud83d\ud83d\ude00""#) == #""\ufffd\ud83d\ude00""#)
        #expect(repaired(#""\ude00\ud83d""#) == #""\ufffd\ufffd""#)
        #expect(repaired(#""\ud8"#) == nil)                                  // cut off
        #expect(repaired(#"{"a": 1,}"#) == nil)
        let tooBig = Data(#"["\ud83d"]"#.utf8) + Data(count: LenientJSON.largestRepair)
        #expect(LenientJSON.repaired(tooBig) == nil)
        #expect(LenientJSON.repaired(Data([0xFF, 0xD8, 0xFF, 0xE0])) == nil)   // a photo
        #expect(LenientJSON.repaired(Data([0x20, 0x0A, 0x5B, 0x22, 0xE9, 0x22, 0x5D])) != nil)
    }

    // MARK: Dates

    @Test(arguments: ["0001-01-01T00:00:00Z", "1970-01-01T00:00:00Z", "1999-12-31T23:59:59Z", "2026000-03-01T10:00:00Z"])
    func datesThatCanNotBeReal(text: String) {
        #expect(ClaudeExportParser.date(text) == nil)
        #expect(GrokExportParser.date(text) == nil)
        #expect(DeepSeekExportParser.date(text) == nil)
        #expect(GeminiExportParser.DateParser().date(text) == nil)
    }

    @Test func realDatesStay() {
        let first = Date(timeIntervalSince1970: 946_684_800)
        let text = "2000-01-01T00:00:00Z"
        #expect(ClaudeExportParser.date(text) == first)
        #expect(GrokExportParser.date(text) == first)
        #expect(DeepSeekExportParser.date(text) == first)
        #expect(GeminiExportParser.DateParser().date(text) == first)
        #expect(GrokExportParser.date(["$date": ["$numberLong": "-62135596800000"]]) == nil)
        #expect(GrokExportParser.date(["$date": ["$numberLong": "946684800000"]]) == first)
        #expect(DeepSeekExportParser.date(0) == nil)
        #expect(DeepSeekExportParser.date(946_684_800) == first)
    }

    // MARK: Ids and senders

    /// Without an own id, both findings had the title of the second chat.
    @Test func chatsWithoutAnIdStayTwoChats() throws {
        let gpt = #"[{"title":"Bank","current_node":"m","mapping":{"m":{"message":{"author":{"role":"user"},"content":{"parts":["my ssn is 326-78-1234"]}}}}},{"id":"","title":"Cooking","current_node":"m","mapping":{"m":{"message":{"author":{"role":"user"},"content":{"parts":["my ssn is 327-78-1234"]}}}}}]"#
        let claude = #"[{"name":"Bank","chat_messages":[{"sender":"human","text":"my ssn is 326-78-1234"}]},{"uuid":"","name":"Cooking","chat_messages":[{"sender":"human","text":"my ssn is 327-78-1234"}]}]"#
        for chats in [try ChatGPTExportParser.parse(data: Data(gpt.utf8)), try ClaudeExportParser.parse(data: Data(claude.utf8)).conversations] {
            let report = ScanReport(conversations: chats, findings: Scanner(detectors: AIDataOwnershipCore.defaultDetectors).scan(chats))
            #expect(Set(report.findings.map(\.conversationTitle)) == ["Bank", "Cooking"])
        }
    }

    /// Every file starts to count again, and the same id would be the same chat.
    @Test func chatsWithoutAnIdInTwoFiles() throws {
        let folder = try makeZipTestFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        func claude(_ name: String, _ ssn: String, _ year: Int) -> String {
            #"[{"name":"\#(name)","updated_at":"\#(year)-01-01T00:00:00Z","chat_messages":[{"sender":"human","text":"my ssn is \#(ssn)"}]},{"uuid":"","name":"Dog \#(year)","chat_messages":[{"sender":"human","text":"hi"}]}]"#
        }
        let files = [claude("Bank", "326-78-1234", 2024), claude("Taxes", "327-78-1234", 2025)]
        let zip = try FakeZip(files.enumerated().map { .stored("conversations-00\($0.offset).json", $0.element) }).write(in: folder, name: "a.zip")
        let urls = try files.enumerated().map { file in
            let url = folder.appendingPathComponent("\(file.offset).json")
            try Data(file.element.utf8).write(to: url)
            return url
        }
        for input in [[zip], urls] {
            let chats = try ClaudeExportReader.read(input, tempDirectory: folder.appendingPathComponent("t")).conversations
            #expect(chats.map(\.title) == ["Bank", "Dog 2024", "Taxes", "Dog 2025"])
            #expect(Set(chats.map(\.id)).count == 4)
            #expect(kinds(chats) == [.ssn, .ssn])
        }
        // The same for lists that were read one by one, and a real uuid is not taken for a number.
        let lists = try files.map { try ClaudeExportParser.parse(data: Data($0.utf8)).conversations }
        let real = Conversation(id: "conversation-1", title: "Real", createdAt: nil, updatedAt: nil, messages: [])
        let merged = ClaudeExportReader.merge(lists + [[real]])
        #expect(merged.map(\.title) == ["Bank", "Dog 2024", "Taxes", "Dog 2025", "Real"])
        #expect(Set(merged.map(\.id)).count == 5)
        var ids: [String] = []
        for _ in 0..<2 { try ChatGPTExportParser.forEachConversation(in: Data(#"[null,{"title":"a"},{"id":"","conversation_id":"real"}]"#.utf8), firstNumber: ids.count) { ids.append($0.id) } }
        #expect(ids == ["conversation-0", "real", "conversation-2", "real"])
    }

    /// If a service renames its senders, the report may not say that all is clean.
    @Test func chatWithoutAKnownUserIsScanned() {
        func chat(_ roles: [Role]) -> [Conversation] {
            [Conversation(id: "c", title: "", createdAt: nil, updatedAt: nil, messages: roles.enumerated().map {
                Message(id: "\($0.offset)", role: $0.element, text: $0.element == .unknown ? Self.secret : "hi", createdAt: nil)
            })]
        }
        #expect(kinds(chat([.unknown, .assistant])) == [.ssn])
        #expect(kinds(chat([.unknown])) == [.ssn])
        #expect(kinds(chat([.user, .unknown, .assistant])).isEmpty)
        #expect(kinds(chat([.unknown, .system, .tool])) == [.ssn])
        for role in [Role.system, .tool] {
            let other = Conversation(id: "c", title: "", createdAt: nil, updatedAt: nil, messages: [Message(id: "1", role: role, text: Self.secret, createdAt: nil)])
            #expect(kinds([other]).isEmpty)
        }
        let edited = Conversation(id: "c", title: "", createdAt: nil, updatedAt: nil, messages: [Message(id: "1", role: .unknown, text: Self.secret, createdAt: nil)],
                                  earlierMessages: [Message(id: "0", role: .user, text: "hi", createdAt: nil)])
        #expect(kinds([edited]).isEmpty)
        // The report counts the same messages. Without them there would be a finding, but no score.
        func report(_ chats: [Conversation]) -> ScanReport {
            ScanReport(conversations: chats, findings: Scanner(detectors: AIDataOwnershipCore.defaultDetectors).scan(chats))
        }
        #expect(report(chat([.unknown, .assistant])).scannedMessageCount == 1)
        #expect(report(chat([.unknown, .assistant])).privacyScore == 59)
        #expect(report(chat([.user, .unknown, .assistant])).scannedMessageCount == 1)
    }

    /// A message of the user with only a photo has no text. The chat still has a user.
    @Test func userWithOnlyAPhotoIsKnown() throws {
        let gpt = #"[{"id":"a","current_node":"n","mapping":{"m":{"message":{"author":{"role":"User"},"content":{"parts":[{"content_type":"image_asset_pointer","asset_pointer":"sediment://file_1"}]}}},"n":{"parent":"m","message":{"author":{"role":"critic"},"content":{"parts":["my ssn is 326-78-1234"]}}}}}]"#
        let chats = try ChatGPTExportParser.parse(data: Data(gpt.utf8))
        #expect(chats[0].messages.map(\.role) == [.unknown])
        #expect(chats[0].uploads?.count == 1)   // also with a capital "User"
        #expect(kinds(chats).isEmpty)
        let claude = #"[{"uuid":"a","chat_messages":[{"sender":"human","text":"","files":[{}]},{"sender":"critic","text":"my ssn is 326-78-1234"}]}]"#
        #expect(kinds(try ClaudeExportParser.parse(data: Data(claude.utf8)).conversations).isEmpty)
        let helpers = #"[{"uuid":"a","chat_messages":[{"sender":"system","text":"my ssn is 326-78-1234"},{"sender":"Tool","text":"my ssn is 326-78-1234"}]}]"#
        #expect(try ClaudeExportParser.parse(data: Data(helpers.utf8)).conversations[0].messages.map(\.role) == [.system, .tool])
    }

    @Test func sendersInOtherLetters() throws {
        let gpt = #"[{"id":"a","current_node":"m","mapping":{"m":{"message":{"author":{"role":"User"},"content":{"parts":["hi"]}}}}}]"#
        #expect(try ChatGPTExportParser.parse(data: Data(gpt.utf8))[0].messages.map(\.role) == [.user])
        var counts = DeepSeekExport()
        let noRole = #"{"id":"s","messages":[{"id":1,"fragments":[{"type":"REQUEST","content":"hi"}]},{"id":2,"fragments":[{"type":"RESPONSE","content":"yes"}]}]}"#
        #expect(try DeepSeekExportParser.parseSession(data: Data(noRole.utf8), counts: &counts)?.messages.map(\.role) == [.user, .assistant])
        // With the answer in the same message it is not clear who wrote it.
        let both = #"{"id":"s","messages":[{"id":1,"fragments":[{"type":"REQUEST","content":"hi"},{"type":"RESPONSE","content":"yes"}]}]}"#
        #expect(try DeepSeekExportParser.parseSession(data: Data(both.utf8), counts: &counts)?.messages.map(\.role) == [.assistant])
    }

    // MARK: Claude attachments

    private func claudeText(_ attachments: [String]) throws -> String {
        let message: [String: Any] = ["sender": "human", "text": "see files", "attachments": attachments.map { ["extracted_content": $0] }]
        let data = try JSONSerialization.data(withJSONObject: [["uuid": "a", "chat_messages": [message]] as [String: Any]])
        return try ClaudeExportParser.parse(data: data).conversations[0].messages[0].text
    }

    @Test func pastedTextIsAddedOnce() throws {
        #expect(try claudeText(["one two", "two", "three", " see files "]) == "see files\none two\nthree")
        #expect(try claudeText(["Ёлка", "лка", "ЁЁ"]) == "see files\nЁлка\nЁЁ")
        // The same word with the accent as a character of its own.
        #expect(try claudeText(["caf\u{E9}", "cafe\u{301}"]) == "see files\ncaf\u{E9}")
        #expect(try claudeText(["cafe\u{301}", "cafe"]) == "see files\ncafe\u{301}\ncafe")
    }

    /// Compared letter by letter, because `String.contains` is not the same on Linux.
    @Test func searchFindsTheSameLetters() {
        var seed: UInt64 = 7
        func random(_ n: Int) -> Int { seed = seed &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407; return Int(seed >> 33) % n }
        for _ in 0..<3_000 {
            let text = String((0..<random(24)).map { _ in ["a", "b", "\u{E9}", "e\u{301}", "e"][random(5)] as Character })
            let part = String((0..<1 + random(5)).map { _ in ["a", "b", "\u{E9}", "e\u{301}", "e"][random(5)] as Character })
            let letters = Array(text), wanted = Array(part)
            let expected = letters.indices.contains { letters[$0...].starts(with: wanted) }
            #expect(TextSearch.contains(part, in: text) == expected, "\(part) in \(text)")
        }
    }

    /// Two files with the same long line of dots, or the same empty rows.
    @Test func longAttachmentsAreFast() throws {
        for piece in [".", ",,,,\n"] {
            let first = "start\n" + String(repeating: piece, count: 200_000) + "ok"
            let second = String(repeating: piece, count: 100_000) + "failed"
            var text = ""
            let time = try ContinuousClock().measure { text = try claudeText([first, second]) }
            #expect(text.hasSuffix("failed"))
            #expect(time < .seconds(10))
        }
    }
}

@Suite("Gemini: other languages, tables and other files in the ZIP")
struct OddGeminiFilesTests {

    private static func record(_ heading: String = "Gemini Apps", title: String = "Prompted my ssn is 326-78-1234", html: String? = nil) -> String {
        let reply = html.map { #","safeHtmlItem":[{"html":"\#($0)"}]"# } ?? ""
        return #"{"header":"\#(heading)","title":"\#(title)","time":"2026-01-05T10:00:00Z","products":["\#(heading)"]\#(reply)}"#
    }

    @Test(arguments: ["Gemini Apps", "Gemini-Apps", "Aplicaciones de Gemini", "Приложения Gemini", "Applications Gemini", "Bard"])
    func headingInOtherLanguages(heading: String) throws {
        let export = try GeminiExportParser.parse(data: Data("[\(Self.record(heading))]".utf8))
        #expect(export.conversations.count == 1)
        #expect(export.skippedRecordCount == 0)
    }

    @Test(arguments: ["Search", "YouTube", "Bardolino", "Maps"])
    func otherProductsAreSkipped(heading: String) throws {
        let export = try GeminiExportParser.parse(data: Data("[\(Self.record(heading))]".utf8))
        #expect(export.conversations.isEmpty)
        #expect(export.skippedRecordCount == 1)
    }

    @Test func cellsOfATableStayApart() {
        let html = "<table><tr><th>Site</th><th>Password</th></tr><tr><td>Mail</td><td>River#22x</td></tr></table>"
        #expect(GeminiExportParser.plainText(fromHTML: html) == "Site Password\n\nMail River#22x")
        #expect(GeminiExportParser.plainText(fromHTML: "<p>password &ldquo;River#22x&rdquo; &ndash; ok&hellip;</p>") == "password “River#22x” – ok…")
    }

    // MARK: ZIP

    private func read(_ entries: [FakeZip.Entry], limits: ZipLimits = .init()) throws -> GeminiExport {
        let folder = try makeZipTestFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        return try GeminiExportReader.read(try FakeZip(entries).write(in: folder, name: "takeout.zip"), tempDirectory: folder.appendingPathComponent("t"), limits: limits)
    }
    private let activity = FakeZip.Entry.stored("Takeout/My Activity/Gemini Apps/MyActivity.json", "[\(OddGeminiFilesTests.record())]")

    @Test(arguments: ["{ // a comment\n}", "", "{\"a\":1}\n{\"a\":2}", "\u{0}\u{5}binary"])
    func brokenFileOfAnotherServiceIsSkipped(text: String) throws {
        for path in ["Takeout/Drive/app/tsconfig.json", "Takeout/A/first.json", "Takeout/Z/last.json"] {
            #expect(try read([.stored(path, text), activity]).conversations.count == 1)
            // Without a Gemini file the problem is not hidden.
            #expect(throws: GeminiExportError.invalidJSON) { try read([.stored(path, text)]) }
        }
    }

    @Test func brokenGeminiFileIsStillAnError() {
        let broken = #"[{"header":"Gemini Apps","ti"#
        #expect(throws: GeminiExportError.invalidJSON) { try read([activity, .stored("Takeout/My Activity/Gemini Apps/MyActivity-2.json", "[")]) }
        #expect(throws: GeminiExportError.invalidJSON) { try read([activity, .stored("Takeout/part-2.json", broken)]) }
    }

    @Test func tooBigFileOfAnotherServiceIsSkipped() throws {
        let big = FakeZip.Entry.stored("Takeout/Location History/Records.json", "[" + String(repeating: " ", count: 5_000) + "]")
        #expect(try read([big, activity], limits: ZipLimits(maxEntryBytes: 2_000)).conversations.count == 1)
        #expect(throws: ZipError.tooLarge) { try read([big], limits: ZipLimits(maxEntryBytes: 2_000)) }
    }

    /// HTML for Gemini and JSON for something else: the hint to export as JSON must come.
    @Test func htmlNextToOtherJSON() {
        let html = FakeZip.Entry.stored("Takeout/My Activity/Gemini Apps/MyActivity.html", "<html>Gemini Apps</html>")
        for json in ["[]", "[\(Self.record("Search"))]"] {
            #expect(throws: GeminiExportError.htmlExportNotSupported) { try read([.stored("Takeout/My Activity/Search/MyActivity.json", json), html]) }
        }
    }

    /// Every Takeout has web pages that name all products. They are no reason for the hint.
    @Test func otherPagesAreNotTheActivity() throws {
        let pages = [FakeZip.Entry.stored("Takeout/archive_browser.html", "<html>Gemini</html>"), .stored("Takeout/Gemini/gemini_gems_data.html", "<html>Gemini</html>"),
                     .stored("Takeout/Drive/note.html", "<p>I like Gemini</p>")]
        #expect(try read([.stored("Takeout/My Activity/Gemini Apps/MyActivity.json", "[]")] + pages).conversations.isEmpty)
        #expect(throws: GeminiExportError.noActivityFile) { try read([.stored("Takeout/My Activity/Search/MyActivity.json", "[\(Self.record("Search"))]")] + pages) }
        let packedAgain = FakeZip.Entry.stored("MyActivity.html", #"<div class="content-cell">Gemini Apps</div>"#)
        #expect(throws: GeminiExportError.htmlExportNotSupported) { try read([packedAgain]) }
    }

    /// A big Takeout comes in several ZIPs. Only one of them has the chats.
    @Test func severalZIPs() throws {
        let folder = try makeZipTestFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        func zip(_ name: String, _ entries: [FakeZip.Entry]) throws -> URL { try FakeZip(entries).write(in: folder, name: name) }
        func read(_ urls: [URL]) throws -> Int { try GeminiExportReader.read(urls, tempDirectory: folder.appendingPathComponent("t")).conversations.count }
        let chats = try zip("1.zip", [activity])
        let search = try zip("2.zip", [.stored("Takeout/My Activity/Search/MyActivity.json", "[\(Self.record("Search"))]")])
        let photos = try zip("3.zip", [.stored("Takeout/Google Photos/1.jpg", "x")])
        let broken = try zip("4.zip", [.stored("Takeout/Drive/a.json", "{")])
        let html = try zip("5.zip", [.stored("Takeout/My Activity/Gemini Apps/MyActivity.html", "<html>Gemini Apps</html>")])
        for other in [search, photos, broken] {
            #expect(try read([chats, other]) == 1)
            #expect(try read([other, chats]) == 1)
        }
        // Another account or an older download as a web page: its chats would be missing.
        let searchFile = folder.appendingPathComponent("MyActivity.json"), list = folder.appendingPathComponent("list.json")
        try Data("[\(Self.record("Search"))]".utf8).write(to: searchFile)
        try Data("[]".utf8).write(to: list)
        for other in [chats, searchFile, list, try zip("6.zip", [.stored("Takeout/Drive/gemini-bot/history.json", "[]")])] {
            for files in [[other, html], [html, other]] { #expect(throws: GeminiExportError.htmlExportNotSupported) { try read(files) } }
        }
        #expect(throws: GeminiExportError.noActivityFile) { try read([search, photos]) }
        #expect(throws: GeminiExportError.invalidJSON) { try read([photos, broken]) }
        #expect(throws: GeminiExportError.htmlExportNotSupported) { try read([broken, html, photos]) }
    }

    /// The list of apps used on the phone is no chat, and neither is "Used Gemini Apps" in other languages.
    @Test func usedAppsAreNoChats() throws {
        func count(_ title: String, header: String, product: String) throws -> Int {
            try GeminiExportParser.parse(data: Data(#"[{"header":"\#(header)","title":"\#(title)","time":"2026-01-05T10:00:00Z","products":["\#(product)"]}]"#.utf8)).conversations.count
        }
        #expect(try count("Gemini verwendet", header: "Gemini", product: "Android") == 0)
        #expect(try count("Gemini-Apps verwendet", header: "Gemini-Apps", product: "Gemini-Apps") == 0)
        #expect(try count("Se usó Aplicaciones de Gemini", header: "Gemini", product: "Aplicaciones de Gemini") == 0)
        #expect(try count("Использовался продукт «Приложения Gemini»", header: "", product: "Приложения Gemini") == 0)
        #expect(try count("Gemini Apps password River22x", header: "", product: "Gemini Apps") == 1)
        #expect(try count("is Gemini Apps free to use", header: "", product: "Gemini Apps") == 1)
        // With an answer there was a question too.
        let withAnswer = try GeminiExportParser.parse(data: Data("[\(Self.record(title: "Used Gemini Apps", html: "Your ssn is 326-78-1234"))]".utf8))
        #expect(withAnswer.conversations.count == 1)
        #expect(try count("Prompted is Gemini Apps down", header: "Gemini Apps", product: "Gemini Apps") == 1)
        #expect(try count("Prompted Gemini Apps help", header: "Gemini Apps", product: "Gemini Apps") == 1)
        #expect(try count("hola", header: "", product: "gemini") == 1)
        #expect(try count("hola", header: "", product: " bard ") == 1)
        #expect(try count("hola", header: "Gemini Apps", product: "") == 1)
        let noProducts = #"[{"header":"Gemini Apps","title":"hola"}]"#
        #expect(try GeminiExportParser.parse(data: Data(noProducts.utf8)).conversations.count == 1)
    }

    /// A damaged file with chats must not be left out without a word.
    @Test func damagedActivityFilesAreAnError() throws {
        for path in ["Takeout/Bard/MyActivity.json", "Mi actividad/Aplicaciones de Gemini/MiActividad.json"] {
            #expect(throws: GeminiExportError.invalidJSON) { try read([activity, .stored(path, "[{")]) }
        }
        #expect(throws: ZipError.tooLarge) {
            try read([.stored("MyActivity.json", "[\(Self.record())]"), .stored("MyActivity 2.json", "[" + String(repeating: " ", count: 5_000) + "]")], limits: ZipLimits(maxEntryBytes: 2_000))
        }
    }

    /// Without a folder named "Gemini Apps", any file could be the activity.
    @Test func fileThatCanNotBeUnpacked() throws {
        let big = "[" + String(repeating: " ", count: 5_000) + "]", limits = ZipLimits(maxEntryBytes: 2_000)
        for path in ["MiActividad 2.json", "Gemini 2025.json", "Meine Aktivitäten/Gemini/MeineAktivitäten.json"] {
            #expect(throws: ZipError.tooLarge, "\(path)") { try read([.stored("MiActividad.json", "[\(Self.record())]"), .stored(path, big)], limits: limits) }
        }
        for path in ["Takeout/My Activity/Gemini Apps/MyActivity-2.json", "Takeout/Meine Aktivitäten/Gemini-Apps/MeineAktivitäten.json"] {
            #expect(throws: ZipError.tooLarge, "\(path)") { try read([activity, .stored(path, big)], limits: limits) }
        }
        #expect(try read([activity, .stored("._MyActivity.json", "\u{0}\u{5}"), .stored("Takeout/My Activity/Gemini Apps/._MyActivity.json", "\u{0}\u{5}")]).conversations.count == 1)
    }

    /// A broken file counts too, so many of them can not fill the phone.
    @Test func brokenFilesUseUpTheLimit() throws {
        let broken = (1...5).map { number in
            var entry = FakeZip.Entry.stored("Takeout/Drive/\(number).json", "[" + String(repeating: " ", count: 900) + "]")
            entry.crc32 ^= 1
            return entry
        }
        let limits = ZipLimits(maxTotalBytes: 2_000)
        let folder = try makeZipTestFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let zip = try FakeZip(broken).write(in: folder, name: "a.zip")
        let handle = try ZipExtractor.open(zip)
        defer { try? handle.close() }
        var budget = limits.maxTotalBytes
        for (number, entry) in try ZipExtractor.readCentralDirectory(handle, limits: limits).enumerated() {
            #expect(throws: (any Error).self) { try ZipExtractor.extract(entry, from: handle, to: folder.appendingPathComponent("x\(number)"), limits: limits, totalBudget: &budget) }
        }
        #expect(budget < 300)
    }

    /// The files of Gemini are unpacked before all others, so a big Drive can not use up the limit.
    @Test func geminiComesFirst() throws {
        let drive = (1...5).map { FakeZip.Entry.stored("Takeout/Drive/\($0).json", "[" + String(repeating: " ", count: 900) + "]") }
        #expect(try read(drive + [activity], limits: ZipLimits(maxTotalBytes: 2_000)).conversations.count == 1)
    }

    @Test func damagedFilesInOtherShapes() throws {
        // The older name, in a file without a known folder.
        #expect(throws: GeminiExportError.invalidJSON) { try read([activity, .stored("Takeout/part-2.json", #"[{"header":"Bard","ti"#)]) }
        // Records in an object, with half an emoji.
        let object = #"{"conversations":[\#(Self.record()),{"header":"Gemini Apps","title":"Prompted a \ud83d","time":"2026-02-05T10:00:00Z","products":["Gemini Apps"]}]}"#
        #expect(try GeminiExportParser.parse(data: Data(object.utf8)).conversations.count == 2)
    }

    @Test func emptyGeminiFileIsNoError() throws {
        #expect(try read([.stored("Takeout/My Activity/Gemini Apps/MyActivity.json", "[]")]).conversations.isEmpty)
    }
}
