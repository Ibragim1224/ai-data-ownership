import Foundation
import Testing
@testable import AIDataOwnershipCore

// The chat id can also be in "details[].url". Fake data only: invented text and ids.

private let day = "2026-10-02T"

private func link(_ id: String) -> String { "https://gemini.google.com/app/\(id)" }

/// A fake record. "details" can be any JSON value, also a wrong one.
private func record(_ title: String, _ time: String, titleUrl: String? = nil, details: Any? = nil) -> [String: Any] {
    var record = geminiRecord("Prompted " + title, time: "\(day)\(time):00.000Z", titleUrl: titleUrl)
    if let details { record["details"] = details }
    return record
}

private func detail(_ url: Any) -> [String: Any] { ["name": "fake detail", "url": url] }

private func parse(_ records: [Any]) throws -> GeminiExport {
    try GeminiExportParser.parse(data: try geminiJSON(records))
}

/// The prompts of each chat, to compare the grouping in one line.
private func prompts(_ export: GeminiExport) -> [[String]] {
    export.conversations.map { $0.messages.map(\.text) }
}

@Suite("Gemini chat id from details")
struct GeminiDetailsLinkTests {

    // MARK: Ids that are used

    @Test func idFromDetailsGroupsRecordsHoursApart() throws {
        let export = try parse([
            record("one", "10:00", details: [detail(link("fakechat01"))]),
            record("two", "15:00", details: [detail(link("fakechat01"))]),
        ])
        #expect(export.conversations.map(\.id) == ["gemini-fakechat01"])
        #expect(prompts(export) == [["one", "two"]])
        #expect(export.inferredConversationCount == 0)
        #expect(export.skippedRecordCount == 0)
    }

    @Test func differentIdsInDetailsSplitRecordsMinutesApart() throws {
        let export = try parse([
            record("one", "10:00", details: [detail(link("fakechat01"))]),
            record("two", "10:05", details: [detail(link("fakechat02"))]),
        ])
        #expect(export.conversations.map(\.id) == ["gemini-fakechat01", "gemini-fakechat02"])
    }

    @Test func titleUrlAndDetailsWithTheSameIdAreOneChat() throws {
        let export = try parse([
            record("one", "10:00", titleUrl: link("fakechat01")),
            record("two", "15:00", details: [detail(link("fakechat01"))]),
        ])
        #expect(prompts(export) == [["one", "two"]])
    }

    @Test func validTitleUrlWinsOverDetails() throws {
        let export = try parse([
            record("one", "10:00", titleUrl: link("fakechat01"), details: [detail(link("fakechat02"))]),
        ])
        #expect(export.conversations.map(\.id) == ["gemini-fakechat01"])
    }

    @Test func titleUrlWithoutAnIdFallsBackToDetails() throws {
        for titleUrl in ["https://gemini.google.com/app", "https://example.invalid/app/fakechat02", ""] {
            let export = try parse([
                record("one", "10:00", titleUrl: titleUrl, details: [detail(link("fakechat01"))]),
            ])
            #expect(export.conversations.map(\.id) == ["gemini-fakechat01"], "\(titleUrl)")
        }
    }

    @Test func invalidEntriesBeforeAValidOneAreSkipped() throws {
        let details: [Any] = [
            NSNull(), "text", 7, ["name": "no url"], detail(12), detail(NSNull()),
            detail("https://gemini.google.com/share/fakechat02"), detail(link("fakechat01")),
        ]
        let export = try parse([record("one", "10:00", details: details)])
        #expect(export.conversations.map(\.id) == ["gemini-fakechat01"])
    }

    @Test func firstOfTwoValidIdsWins() throws {
        let export = try parse([
            record("one", "10:00", details: [detail(link("fakechat02")), detail(link("fakechat01"))]),
        ])
        #expect(export.conversations.map(\.id) == ["gemini-fakechat02"])
    }

    @Test func idsOf8And64CharactersAreAccepted() throws {
        for id in ["fakeid08", String(repeating: "a", count: 64)] {
            let export = try parse([record("one", "10:00", details: [detail(link(id))])])
            #expect(export.conversations.map(\.id) == ["gemini-\(id)"])
        }
    }

    // MARK: Links and shapes that must not become an id

    /// Three records with the same "details": 10:00 and 10:20 are one chat by
    /// time, 15:00 is another. With an id from the link it would be one chat.
    private func expectGroupedByTime(_ details: Any, _ comment: Comment) throws {
        let export = try parse([
            record("one", "10:00", details: details),
            record("two", "10:20", details: details),
            record("three", "15:00", details: details),
        ])
        #expect(prompts(export) == [["one", "two"], ["three"]], comment)
        #expect(export.conversations.map(\.id) == ["gemini-inferred-1", "gemini-inferred-2"], comment)
        #expect(export.inferredConversationCount == 2, comment)
        #expect(export.skippedRecordCount == 0, comment)
    }

    @Test func otherLinksStillGroupByTime() throws {
        let links = [
            "https://example.invalid/app/fakechat01",            // other host
            "https://gemini.google.com.example.invalid/app/fakechat01",
            "https://www.gemini.google.com/app/fakechat01",
            "http://gemini.google.com/app/fakechat01",           // not https
            "https://gemini.google.com/share/fakechat01",        // share link
            "https://gemini.google.com/app/fakechat01/extra",    // extra path part
            "https://gemini.google.com/u/1/app/fakechat01",
            "https://gemini.google.com/app",                     // no id
            "https://gemini.google.com/app/",
            link("fakeid7"),                                     // 7 characters: too short
            link(String(repeating: "a", count: 65)),             // 65 characters: too long
            link("fake-chat-01"),                                // not only letters and digits
            "not a link", "",
        ]
        for link in links { try expectGroupedByTime([detail(link)], "\(link)") }
    }

    @Test func oddDetailsAreIgnored() throws {
        let shapes: [Any] = [
            NSNull(), 5, true, link("fakechat01"),               // not a list
            detail(link("fakechat01")),                          // one object instead of a list
            [Any](), [NSNull(), 1, "text", [detail(link("fakechat01"))]] as [Any], // entries that are not objects
            [["name": "no url"]], [detail(7)], [detail(NSNull())], [detail([link("fakechat01")])],
        ]
        for (index, shape) in shapes.enumerated() { try expectGroupedByTime(shape, "shape \(index)") }
    }

    // MARK: Files with some or no links

    @Test func fileWithoutLinksGroupsByTimeOnly() throws {
        let export = try parse([
            record("one", "10:00"), record("two", "10:25"), record("three", "10:50"), record("four", "12:00"),
        ])
        #expect(prompts(export) == [["one", "two", "three"], ["four"]])
        #expect(export.inferredConversationCount == 2)
    }

    /// Records without a link are compared only with each other: 10:00 and
    /// 10:50 are 50 minutes apart, the linked 10:25 is no bridge between them.
    @Test func linkedRecordIsNoBridgeBetweenUnlinkedOnes() throws {
        let export = try parse([
            record("one", "10:00"),
            record("two", "10:25", details: [detail(link("fakechat01"))]),
            record("three", "10:50"),
        ])
        #expect(prompts(export) == [["one"], ["two"], ["three"]])
        #expect(export.conversations.map(\.id) == ["gemini-inferred-1", "gemini-fakechat01", "gemini-inferred-2"])
        #expect(export.inferredConversationCount == 2)
    }

    @Test func unlinkedRecordsCloseInTimeStayTogetherAroundALinkedOne() throws {
        let export = try parse([
            record("one", "10:00"),
            record("two", "10:10", details: [detail(link("fakechat01"))]),
            record("three", "10:20"),
        ])
        #expect(prompts(export) == [["one", "three"], ["two"]])
    }

    @Test func objectFormReadsDetailsToo() throws {
        let data = try JSONSerialization.data(withJSONObject: ["conversations": [
            record("one", "10:00", details: [detail(link("fakechat01"))]),
            record("two", "15:00", details: [detail(link("fakechat01"))]),
        ]])
        #expect(prompts(try GeminiExportParser.parse(data: data)) == [["one", "two"]])
    }

    @Test func veryLongDetailsListIsRead() throws {
        let details: [Any] = Array(repeating: detail("https://example.invalid/fake"), count: 20_000) + [detail(link("fakechat01"))]
        let export = try parse([record("one", "10:00", details: details)])
        #expect(export.conversations.map(\.id) == ["gemini-fakechat01"])
    }
}
