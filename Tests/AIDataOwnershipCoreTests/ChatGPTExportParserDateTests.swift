import Foundation
import Testing
@testable import AIDataOwnershipCore

/// One fake chat with one user message. The time values are pasted into the
/// JSON text as written, so "1e18" stays exactly what a broken file would contain.
private func oneMessageChat(conversationTime: String, updateTime: String = "null", messageTime: String) -> Data {
    Data("""
    [{"id": "c1", "title": "Fake chat", "create_time": \(conversationTime), "update_time": \(updateTime),
      "current_node": "m1",
      "mapping": {
        "root": {"id": "root", "children": ["m1"]},
        "m1": {"id": "m1", "parent": "root", "children": [], "message": {
          "id": "m1", "author": {"role": "user"}, "create_time": \(messageTime),
          "content": {"content_type": "text", "parts": ["Fake question"]}}}
      }}]
    """.utf8)
}

/// A chat without current_node whose root has two edited versions, "a" and "b".
/// The reader must follow the newest one (see newestChild).
private func editedBranchChat(aTime: String, bTime: String) -> Data {
    Data("""
    [{"id": "c1", "title": "Fake chat",
      "mapping": {
        "root": {"id": "root", "children": ["a", "b"]},
        "a": {"id": "a", "parent": "root", "children": [], "message": {
          "id": "a", "author": {"role": "user"}, "create_time": \(aTime),
          "content": {"content_type": "text", "parts": ["Fake version A"]}}},
        "b": {"id": "b", "parent": "root", "children": [], "message": {
          "id": "b", "author": {"role": "user"}, "create_time": \(bTime),
          "content": {"content_type": "text", "parts": ["Fake version B"]}}}
      }}]
    """.utf8)
}

/// Year in UTC, to check where a date landed.
private func utcYear(_ date: Date?) -> Int? {
    guard let date else { return nil }
    return ScanReport.utcCalendar.component(.year, from: date)
}

@Suite("ChatGPT export parser: dates")
struct ChatGPTExportParserDateTests {

    // MARK: Values that must keep working

    @Test func normalSecondsStayTheSame() {
        #expect(ChatGPTExportParser.date(NSNumber(value: 1_700_000_000)) == Date(timeIntervalSince1970: 1_700_000_000))
        #expect(ChatGPTExportParser.date(NSNumber(value: 1_700_000_000.5)) == Date(timeIntervalSince1970: 1_700_000_000.5))
        #expect(ChatGPTExportParser.date(NSNumber(value: 1_699_999_999.999)) == Date(timeIntervalSince1970: 1_699_999_999.999))
    }

    @Test func nullMissingAndNonNumbersGiveNoDate() {
        #expect(ChatGPTExportParser.date(nil) == nil)
        #expect(ChatGPTExportParser.date(NSNull()) == nil)
        #expect(ChatGPTExportParser.date("1700000000") == nil)
    }

    // MARK: Milliseconds

    @Test func millisecondsAreReadAsAnOrdinaryDate() {
        let date = ChatGPTExportParser.date(NSNumber(value: 1_760_000_000_000 as Int64))
        #expect(date == Date(timeIntervalSince1970: 1_760_000_000))
        #expect(utcYear(date) == 2025)
    }

    @Test func millisecondLimits() {
        // The last millisecond of 9999 is still a date; one more is not.
        #expect(utcYear(ChatGPTExportParser.date(NSNumber(value: 253_402_300_799_999 as Int64))) == 9999)
        #expect(ChatGPTExportParser.date(NSNumber(value: 253_402_300_800_000 as Int64)) == nil)
        // 100000000000 ms is in 1973: read as milliseconds, then too early.
        #expect(ChatGPTExportParser.date(NSNumber(value: 100_000_000_000 as Int64)) == nil)
        // Just below the millisecond range it is still seconds (the year 5138, before 9999).
        #expect(utcYear(ChatGPTExportParser.date(NSNumber(value: 99_999_999_999 as Int64))) == 5138)
        // A fraction means seconds, never milliseconds (here past the year 9999).
        #expect(ChatGPTExportParser.date(NSNumber(value: 1_760_000_000_000.5)) == nil)
    }

    // MARK: Impossible values

    @Test(arguments: [1e18, 1e300, -1e18, 0, 5, -1, 946_684_799, 253_402_300_800,
                      Double.nan, Double.infinity, -Double.infinity])
    func impossibleValuesGiveNoDate(value: Double) {
        #expect(ChatGPTExportParser.date(NSNumber(value: value)) == nil)
    }

    @Test func yearLimitsAreInclusive() {
        #expect(utcYear(ChatGPTExportParser.date(NSNumber(value: 946_684_800))) == 2000)
        // Whole numbers this big are milliseconds, so the last second of 9999
        // can only be written with a fraction.
        #expect(utcYear(ChatGPTExportParser.date(NSNumber(value: 253_402_300_799.5))) == 9999)
        #expect(ChatGPTExportParser.date(NSNumber(value: 253_402_300_800.5)) == nil)
    }

    @Test func jsonBooleansGiveNoDate() throws {
        let data = oneMessageChat(conversationTime: "true", updateTime: "false", messageTime: "true")
        let chat = try #require(try ChatGPTExportParser.parse(data: data).first)
        #expect(chat.createdAt == nil)
        #expect(chat.updatedAt == nil)
        #expect(chat.messages.first?.createdAt == nil)
    }

    // MARK: Through the parser (create_time and update_time)

    @Test(arguments: ["1e18", "1e300", "-1e18", "0", "5"])
    func impossibleTimesKeepTheMessage(time: String) throws {
        let data = oneMessageChat(conversationTime: time, updateTime: time, messageTime: time)
        let chat = try #require(try ChatGPTExportParser.parse(data: data).first)
        #expect(chat.createdAt == nil)
        #expect(chat.updatedAt == nil)
        // The message and its text are still read, just without a date.
        #expect(chat.messages.map(\.id) == ["m1"])
        #expect(chat.messages.first?.text == "Fake question")
        #expect(chat.messages.first?.createdAt == nil)
    }

    @Test func millisecondTimesThroughTheParser() throws {
        let data = oneMessageChat(conversationTime: "1760000000000", updateTime: "1760000000500", messageTime: "1760000000000")
        let chat = try #require(try ChatGPTExportParser.parse(data: data).first)
        #expect(chat.createdAt == Date(timeIntervalSince1970: 1_760_000_000))
        #expect(chat.updatedAt == Date(timeIntervalSince1970: 1_760_000_000.5))
        #expect(utcYear(chat.messages.first?.createdAt) == 2025)
    }

    @Test func normalTimesThroughTheParser() throws {
        let data = oneMessageChat(conversationTime: "1700000000", updateTime: "1700000000.5", messageTime: "1699999999.999")
        let chat = try #require(try ChatGPTExportParser.parse(data: data).first)
        #expect(chat.createdAt == Date(timeIntervalSince1970: 1_700_000_000))
        #expect(chat.updatedAt == Date(timeIntervalSince1970: 1_700_000_000.5))
        #expect(chat.messages.first?.createdAt == Date(timeIntervalSince1970: 1_699_999_999.999))
    }

    @Test func missingTimesThroughTheParser() throws {
        let json = #"[{"id": "c1", "current_node": "m1", "mapping": {"m1": {"id": "m1", "message": {"id": "m1", "author": {"role": "user"}, "content": {"parts": ["Fake"]}}}}}]"#
        let chat = try #require(try ChatGPTExportParser.parse(data: Data(json.utf8)).first)
        #expect(chat.createdAt == nil)
        #expect(chat.updatedAt == nil)
        #expect(chat.messages.map(\.id) == ["m1"])
        #expect(chat.messages.first?.createdAt == nil)
    }

    // MARK: Edited branches (newestChild)

    @Test func impossibleTimeInAnEditCountsAsOldest() throws {
        // Before the fix, 1e18 looked like the newest edit and won.
        let chat = try #require(try ChatGPTExportParser.parse(data: editedBranchChat(aTime: "1700000000", bTime: "1e18")).first)
        #expect(chat.messages.map(\.id) == ["a"])
        #expect(chat.messages.first?.createdAt == Date(timeIntervalSince1970: 1_700_000_000))
    }

    @Test func millisecondEditIsComparedAsARealDate() throws {
        // "b" is 1699999000 seconds written in milliseconds: older than "a".
        // Before the fix, the big millisecond number always looked newest.
        let chat = try #require(try ChatGPTExportParser.parse(data: editedBranchChat(aTime: "1700000000", bTime: "1699999000000")).first)
        #expect(chat.messages.map(\.id) == ["a"])
        // And a newer millisecond time does win.
        let newer = try #require(try ChatGPTExportParser.parse(data: editedBranchChat(aTime: "1700000000", bTime: "1700000001000")).first)
        #expect(newer.messages.map(\.id) == ["b"])
    }

    @Test func twoImpossibleEditsKeepTheListOrderRule() throws {
        // Both count as oldest: on a tie the one listed last wins (as before).
        let chat = try #require(try ChatGPTExportParser.parse(data: editedBranchChat(aTime: "1e18", bTime: "-5")).first)
        #expect(chat.messages.map(\.id) == ["b"])
        #expect(chat.messages.first?.createdAt == nil)
    }

    // MARK: Speed

    /// A 1,000 message chat as JSON text. Message 500 gets `badTime` when given.
    private func longChat(badTime: String?) -> Data {
        var nodes: [String] = [#""root": {"id": "root", "children": ["m0"]}"#]
        for m in 0..<1_000 {
            let parent = m == 0 ? "root" : "m\(m - 1)"
            let children = m + 1 < 1_000 ? "[\"m\(m + 1)\"]" : "[]"
            let time = (m == 500 ? badTime : nil) ?? String(1_700_000_000 + m * 3_600)
            nodes.append("""
            "m\(m)": {"id": "m\(m)", "parent": "\(parent)", "children": \(children), "message": {"id": "m\(m)", \
            "author": {"role": "\(m % 2 == 0 ? "user" : "assistant")"}, "create_time": \(time), \
            "content": {"content_type": "text", "parts": ["Fake message \(m)"]}}}
            """)
        }
        return Data("[{\"id\": \"long\", \"title\": \"Fake long chat\", \"current_node\": \"m999\", \"mapping\": {\(nodes.joined(separator: ","))}}]".utf8)
    }

    private func scanReport(_ data: Data) throws -> ScanReport {
        let conversations = try ChatGPTExportParser.parse(data: data)
        let findings = Scanner(detectors: AIDataOwnershipCore.defaultDetectors).scan(conversations)
        return ScanReport(conversations: conversations, findings: findings)
    }

    @Test(.timeLimit(.minutes(1)))
    func oneImpossibleTimeDoesNotSlowTheScan() throws {
        let clock = ContinuousClock()
        var normal: ScanReport?
        var broken: ScanReport?
        var normalTime = Duration.seconds(1_000)
        var brokenTime = Duration.seconds(1_000)
        // Best of 3, so a slow CI runner doesn't make the test flaky.
        for _ in 0..<3 {
            normalTime = min(normalTime, try clock.measure { normal = try scanReport(longChat(badTime: nil)) })
            brokenTime = min(brokenTime, try clock.measure { broken = try scanReport(longChat(badTime: "1e18")) })
        }
        let n = try #require(normal)
        let b = try #require(broken)
        // The slow part was the report's month timeline: it walked month by
        // month up to the far-future date. Now the value has no date, so the
        // timeline covers the same months as the normal chat.
        #expect(b.messageCount == 1_000)
        #expect(b.months.map(\.month) == n.months.map(\.month))
        #expect(b.lastMessageDate == n.lastMessageDate)
        #expect(brokenTime < normalTime * 3 + .milliseconds(500), "normal: \(normalTime), with 1e18: \(brokenTime)")
    }
}
