import Foundation
import Testing
@testable import AIDataOwnershipCore

// Fake Gemini (Google Takeout My Activity) data only: invented text,
// example.invalid links, the test SSN 123-45-6789.

func geminiFixture(_ name: String) throws -> URL {
    try #require(
        Bundle.module.url(forResource: name, withExtension: "json", subdirectory: "Fixtures"),
        "Missing fixture \(name).json"
    )
}

/// One fake activity record as JSON text.
func geminiRecord(_ title: String, time: String, reply: String? = nil, titleUrl: String? = nil) -> [String: Any] {
    var record: [String: Any] = ["header": "Gemini Apps", "title": title, "time": time, "products": ["Gemini Apps"]]
    if let reply { record["safeHtmlItem"] = [["html": reply]] }
    if let titleUrl { record["titleUrl"] = titleUrl }
    return record
}

func geminiJSON(_ records: [Any]) throws -> Data {
    try JSONSerialization.data(withJSONObject: records)
}

private func iso(_ text: String) -> Date {
    let formatter = ISO8601DateFormatter()
    formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
    return formatter.date(from: text) ?? ISO8601DateFormatter().date(from: text)!
}

@Suite("Gemini export parser")
struct GeminiExportParserTests {

    // MARK: The fixture

    @Test func parsesFixtureIntoInferredAndLinkedChats() throws {
        let export = try GeminiExportParser.parse(contentsOf: try geminiFixture("gemini-activity"))

        #expect(export.conversations.map(\.id) == [
            "gemini-inferred-1", "gemini-inferred-2", "gemini-inferred-3", "gemini-inferred-4",
            "gemini-abc123def456", "gemini-inferred-5",
        ])
        #expect(export.inferredConversationCount == 5)
        // "Used ...", another product, a record with no text, and a non-object.
        #expect(export.skippedRecordCount == 4)
        #expect(export.duplicateRecordCount == 0)
        #expect(export.conversations.flatMap(\.messages).count == 12)

        // Two records 20 minutes apart on the same day: one chat, oldest first.
        let picnic = export.conversations[0]
        #expect(picnic.title == "Plan a fake picnic at Example Park")
        #expect(picnic.messages.map(\.role) == [.user, .assistant, .user, .assistant])
        #expect(picnic.messages.map(\.text) == [
            "Plan a fake picnic at Example Park",
            "Sure! Bring sandwiches & juice.\n\nBlanket\n\nHat",
            "What about rain?",
            "Pack an umbrella.",
        ])
        #expect(picnic.createdAt == iso("2026-01-05T14:00:00.123Z"))
        #expect(picnic.updatedAt == iso("2026-01-05T14:20:00Z"))
        #expect(picnic.messages[1].createdAt == iso("2026-01-05T14:00:00.123Z"))
        #expect(Set(picnic.messages.map(\.id)).count == 4)

        // Prompt-only record (40 minutes later: a new chat).
        let poem = export.conversations[1]
        #expect(poem.messages.map(\.role) == [.user])
        #expect(poem.messages[0].text == "Write a fake poem about example.invalid")

        // 23:50 and 00:10 are 20 minutes apart but on different days.
        #expect(export.conversations[2].title == "Late night fake question")
        #expect(export.conversations[3].title == "Next day fake question")

        // The same chat id in titleUrl keeps records 3 hours apart together.
        let linked = export.conversations[4]
        #expect(linked.messages.map(\.text) == [
            "First turn in a linked chat", "First fake reply",
            "Second turn in the linked chat", "Second fake reply",
        ])

        // Missing fields: no "Prompted " prefix (kept as is), bad time -> nil date.
        let undated = export.conversations[5]
        #expect(undated.title == "Asked without the verb prefix")
        #expect(undated.createdAt == nil)
        #expect(undated.messages[0].createdAt == nil)
    }

    @Test func objectFormIsReadToo() throws {
        let export = try GeminiExportParser.parse(contentsOf: try geminiFixture("gemini-object-form"))
        #expect(export.conversations.count == 1)
        #expect(export.conversations[0].messages.map(\.text) == ["Object form fake prompt", "Object form fake reply"])
        #expect(export.skippedRecordCount == 1)
    }

    // MARK: Errors and odd input

    @Test func emptyListGivesEmptyExport() throws {
        let export = try GeminiExportParser.parse(data: Data("[]".utf8))
        #expect(export.conversations.isEmpty)
        #expect(export.skippedRecordCount == 0)
    }

    @Test(arguments: [0, 1, 2, 3, 4])
    func brokenJSONThrowsInvalidJSON(index: Int) throws {
        let inputs = ["", "not json", "[{\"header\": \"Gemini Apps\", \"title\": \"Prompted cut", "[{}", "{\"conversations\": ["]
        #expect(throws: GeminiExportError.invalidJSON) {
            try GeminiExportParser.parse(data: Data(inputs[index].utf8))
        }
    }

    @Test func truncatedFixtureThrowsInvalidJSON() throws {
        let data = try Data(contentsOf: try geminiFixture("gemini-activity"))
        #expect(throws: GeminiExportError.invalidJSON) {
            try GeminiExportParser.parse(data: data.prefix(data.count / 2))
        }
    }

    @Test(arguments: [0, 1, 2, 3])
    func wrongShapeThrowsUnsupportedShape(index: Int) throws {
        let inputs = [
            #"{"something": []}"#,                                  // object without "conversations"
            #"{"conversations": [{"id": "x", "mapping": {}}]}"#,    // object form, not activity records
            #"[{"id": "fake-1", "title": "Fake chat", "mapping": {}}]"#, // a ChatGPT-style file
            #"[1, 2, 3]"#,
        ]
        #expect(throws: GeminiExportError.unsupportedShape) {
            try GeminiExportParser.parse(data: Data(inputs[index].utf8))
        }
    }

    @Test func oddFieldTypesDoNotCrash() throws {
        let records: [Any] = [
            ["header": 5, "products": "Gemini Apps", "title": "Prompted no"],     // wrong types: not a chat
            ["header": "Gemini Apps", "title": 12, "time": 99, "safeHtmlItem": "x"], // nothing usable
            ["header": "Gemini Apps", "title": "Prompted ok", "safeHtmlItem": [1, ["html": 3], ["html": "<b>fine</b>"]],
             "titleUrl": 7, "products": [1, NSNull()]],
            NSNull(), "text", [1, 2],
        ]
        let export = try GeminiExportParser.parse(data: try geminiJSON(records))
        #expect(export.conversations.count == 1)
        #expect(export.conversations[0].messages.map(\.text) == ["ok", "fine"])
        #expect(export.skippedRecordCount == 5)
    }

    @Test func replyOnlyRecordKeepsTheReply() throws {
        let data = try geminiJSON([geminiRecord("", time: "2026-01-01T00:00:00Z", reply: "Fake reply only")])
        let export = try GeminiExportParser.parse(data: data)
        #expect(export.conversations[0].messages.map(\.role) == [.assistant])
        #expect(export.conversations[0].title == "Gemini chat")
    }

    // MARK: Small pieces

    @Test func promptPrefixIsRemovedOnlyWhenItMatches() {
        #expect(GeminiExportParser.promptText(fromTitle: "Prompted hello") == "hello")
        #expect(GeminiExportParser.promptText(fromTitle: "Prompted") == "Prompted")
        #expect(GeminiExportParser.promptText(fromTitle: "prompted hello") == "prompted hello")
        #expect(GeminiExportParser.promptText(fromTitle: "Hat gefragt: hallo") == "Hat gefragt: hallo")
        #expect(GeminiExportParser.promptText(fromTitle: "Prompted Prompted twice") == "Prompted twice")
    }

    @Test func htmlIsTurnedIntoPlainText() {
        let cases: [(String, String)] = [
            ("<p>Hello <b>fake</b> world</p>", "Hello fake world"),
            ("a<br>b<BR/>c<br />d", "a\nb\nc\nd"),
            ("Tom &amp; Jerry &lt;3 &quot;hi&quot; &#39;x&#39; &apos;y&apos; &#x41;&#66;", "Tom & Jerry <3 \"hi\" 'x' 'y' AB"),
            ("&unknown; & alone &#xZZ; &#0; &;", "&unknown; & alone &#xZZ; &#0; &;"),
            ("1 < 2 and no closing", "1 < 2 and no closing"),
            ("<script>alert('fake')</script>Safe<style>p{color:red}</style> text", "Safe text"),
            ("<SCRIPT>never closed", ""),
            ("<p></p><p></p><p>   spaced   </p>", "spaced"),
            ("<a href=\"https://example.invalid\">link</a>", "link"),
            ("caf&eacute; stays", "caf&eacute; stays"),
            ("emoji &#x1F600;", "emoji \u{1F600}"),
            ("", ""),
        ]
        for (html, expected) in cases {
            #expect(GeminiExportParser.plainText(fromHTML: html) == expected, "\(html)")
        }
    }

    @Test func chatIDIsTakenOnlyFromClearGeminiLinks() {
        #expect(GeminiExportParser.chatID(fromTitleURL: "https://gemini.google.com/app/abc123def456") == "abc123def456")
        #expect(GeminiExportParser.chatID(fromTitleURL: "https://gemini.google.com/app") == nil)
        #expect(GeminiExportParser.chatID(fromTitleURL: "https://gemini.google.com/app/short") == nil)
        #expect(GeminiExportParser.chatID(fromTitleURL: "https://gemini.google.com/app/abc123def456/extra") == nil)
        #expect(GeminiExportParser.chatID(fromTitleURL: "http://gemini.google.com/app/abc123def456") == nil)
        #expect(GeminiExportParser.chatID(fromTitleURL: "https://example.invalid/app/abc123def456") == nil)
        #expect(GeminiExportParser.chatID(fromTitleURL: "https://gemini.google.com/app/abc-123-def-456") == nil)
        #expect(GeminiExportParser.chatID(fromTitleURL: nil) == nil)
        #expect(GeminiExportParser.chatID(fromTitleURL: "not a url at all") == nil)
    }

    @Test func timestamps() throws {
        let data = try geminiJSON([
            geminiRecord("Prompted a", time: "2026-01-05T14:00:00.123Z"),
            geminiRecord("Prompted b", time: "2026-01-06T14:00:00Z"),
            geminiRecord("Prompted c", time: "yesterday"),
            ["header": "Gemini Apps", "title": "Prompted d"],
        ])
        let dates = try GeminiExportParser.parse(data: data).conversations.map(\.createdAt)
        #expect(dates == [iso("2026-01-05T14:00:00.123Z"), iso("2026-01-06T14:00:00Z"), nil, nil])
    }

    @Test func gapOfExactly30MinutesStaysInTheSameChat() throws {
        let data = try geminiJSON([
            geminiRecord("Prompted one", time: "2026-01-05T10:00:00Z"),
            geminiRecord("Prompted two", time: "2026-01-05T10:30:00Z"),     // exactly 30 min: same chat
            geminiRecord("Prompted three", time: "2026-01-05T11:00:01Z"),   // 30 min 1 s: new chat
        ])
        let export = try GeminiExportParser.parse(data: data)
        #expect(export.conversations.map { $0.messages.count } == [2, 1])
    }

    @Test func longPromptGivesShortTitle() throws {
        let long = String(repeating: "fake words ", count: 2_000)
        let export = try GeminiExportParser.parse(data: try geminiJSON([geminiRecord("Prompted " + long, time: "2026-01-05T10:00:00Z")]))
        #expect(export.conversations[0].title.count == 81) // 80 + "…"
        #expect(export.conversations[0].messages[0].text == long.trimmingCharacters(in: .whitespaces))
    }

    // MARK: Hardening (timing limits are loose: macOS CI runners are slow)

    @Test func manyRecordsParseQuickly() throws {
        // Fake export with "count" records (one prompt + one reply each).
        let formatter = ISO8601DateFormatter()
        func fakeExport(_ count: Int) throws -> Data {
            var records: [Any] = []
            for i in 0..<count {
                let time = Date(timeIntervalSince1970: 1_767_225_600 + Double(i) * 600)
                records.append(geminiRecord("Prompted fake question \(i)", time: formatter.string(from: time),
                                            reply: "<p>Fake <b>answer</b> \(i) &amp; more</p>"))
            }
            return try geminiJSON(records)
        }
        // Fastest of a few runs, to reduce noise from a busy machine.
        func bestTime(_ data: Data, runs: Int) throws -> (seconds: Double, export: GeminiExport?) {
            var best = Double.infinity
            var export: GeminiExport?
            for _ in 0..<runs {
                let start = Date()
                export = try GeminiExportParser.parse(data: data)
                best = min(best, Date().timeIntervalSince(start))
            }
            return (best, export)
        }

        // Time a small and a 4x larger export on the same machine, so the
        // check does not depend on how fast the machine is.
        let small = try bestTime(fakeExport(5_000), runs: 3)
        let large = try bestTime(fakeExport(20_000), runs: 2)
        #expect(large.export?.conversations.flatMap(\.messages).count == 40_000)

        // 4x the records: linear parsing takes about 4x the time, quadratic
        // about 16x. 10x leaves room for noise but fails on quadratic growth.
        // (The floor avoids dividing by a tiny time on a very fast machine.)
        let growth = large.seconds / max(small.seconds, 0.005)
        #expect(growth < 10, "5,000 records: \(small.seconds) s, 20,000 records: \(large.seconds) s, growth \(growth)x")
        // Loose limit, only to catch a hang.
        #expect(large.seconds < 60, "took \(large.seconds) s")
    }

    @Test func hugeReplyHTMLIsStrippedQuickly() {
        let html = String(repeating: "<p>fake <b>bold</b> &amp; <i>text</i></p>", count: 10_000)
            + String(repeating: "<", count: 20_000) + String(repeating: "&", count: 20_000)
        var best = Double.infinity
        var text = ""
        for _ in 0..<3 {
            let start = Date()
            text = GeminiExportParser.plainText(fromHTML: html)
            best = min(best, Date().timeIntervalSince(start))
        }
        #expect(text.hasPrefix("fake bold & text"))
        #expect(best < 5, "took \(best) s")
    }

    @Test func unclosedScriptWithManyBracketsIsQuick() {
        // Many "<" inside a script that is never closed must not be slow.
        let html = "<script>" + String(repeating: "<", count: 50_000) + ">" + String(repeating: "< x", count: 20_000)
        let start = Date()
        #expect(GeminiExportParser.plainText(fromHTML: html) == "")
        #expect(Date().timeIntervalSince(start) < 5)
    }
}
