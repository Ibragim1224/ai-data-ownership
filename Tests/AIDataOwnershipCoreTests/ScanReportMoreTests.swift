import Foundation
import Testing
@testable import AIDataOwnershipCore

/// Tests added for issue #25: masked chat titles, yellow findings, other
/// time zones, and messages without dates. All data here is fake.
@Suite("Scan report: titles and edge cases")
struct ScanReportMoreTests {

    // MARK: Helpers

    /// 2026-01-15 00:00 UTC
    private let jan15 = Date(timeIntervalSince1970: 1_768_435_200)
    /// 2026-02-01 03:00 UTC (still 31 January in UTC−5)
    private let feb1At3UTC = Date(timeIntervalSince1970: 1_769_914_800)

    private func chat(_ id: String, title: String, dates: [Date?]) -> Conversation {
        Conversation(id: id, title: title, createdAt: nil, updatedAt: nil, messages: dates.enumerated().map { i, date in
            Message(id: "m\(i)", role: .user, text: "fake text", createdAt: date)
        })
    }

    private func finding(_ chat: String, _ message: String, _ severity: Severity, masked: String = "***-**-6789") -> Finding {
        Finding(kind: .ssn, severity: severity, conversationId: chat, messageId: message, role: .user,
                maskedValue: masked, range: "x".startIndex..<"x".endIndex)
    }

    private func calendar(hoursFromUTC: Int) -> Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: hoursFromUTC * 3600)!
        return calendar
    }

    // MARK: Masked chat titles

    @Test func fakeSSNInTitleIsMaskedInTheReport() throws {
        let conversations = [chat("c1", title: "my SSN 123-45-6789", dates: [jan15])]
        let report = ScanReport(conversations: conversations, findings: [finding("c1", "m0", .danger)])

        #expect(report.findings.first?.conversationTitle == "my SSN ***-**-6789")
        #expect(report.topRedConversations.first?.title == "my SSN ***-**-6789")

        // The full value must not be anywhere in the saved report.
        let json = String(decoding: try JSONEncoder().encode(report), as: UTF8.self)
        #expect(!json.contains("123-45-6789"))
        #expect(!json.contains("123456789"))
    }

    @Test func endToEndTitleIsMasked() throws {
        // A tiny fake export whose title holds a fake SSN and a fake card.
        let export = """
        [{"id": "c1", "title": "Fake SSN 123-45-6789 and card 4111 1111 1111 1111", "create_time": 1768435200,
          "current_node": "u1",
          "mapping": {
            "root": {"id": "root", "message": null, "parent": null, "children": ["u1"]},
            "u1": {"id": "u1", "parent": "root", "children": [], "message": {
              "id": "u1", "author": {"role": "user"}, "create_time": 1768435200,
              "content": {"content_type": "text", "parts": ["Fake: my ssn is 123-45-6789"]}}}
          }}]
        """
        let report = try AIDataOwnershipCore.scanChatGPTExport(data: Data(export.utf8))
        let title = try #require(report.findings.first?.conversationTitle)
        #expect(title == "Fake SSN ***-**-6789 and card **** **** **** 1111")
        #expect(report.topRedConversations.first?.title == title)

        let json = String(decoding: try JSONEncoder().encode(report), as: UTF8.self)
        for secret in ["123-45-6789", "4111 1111 1111 1111"] {
            #expect(!json.contains(secret), "report JSON leaked a value")
        }
    }

    @Test(arguments: [
        // (title, expected title in the report)
        ("Fake tax help", "Fake tax help"),                       // clean: unchanged
        ("", ""),                                                 // empty title
        ("SSN 123-45-6789", "SSN ***-**-6789"),                   // short title
        ("SSN 123 45 6789 (spaced)", "SSN ***-**-6789 (spaced)"), // spaced SSN
        ("SSNs: 123-45-6789, 234-56-7890", "SSNs: ***-**-6789, ***-**-7890"), // two values
        ("card 5555555555554444!", "card **** **** **** 4444!"),  // plain 16-digit card
        ("Amex 378282246310005", "Amex **** **** **** 0005"),     // 15-digit card
        ("Café ☕️ SSN 123-45-6789 🎉", "Café ☕️ SSN ***-**-6789 🎉"), // emoji and accents around it
    ])
    func titlesAreMaskedInEachFormat(title: String, expected: String) {
        let report = ScanReport(conversations: [chat("c1", title: title, dates: [jan15])],
                                findings: [finding("c1", "m0", .danger)])
        #expect(report.findings.first?.conversationTitle == expected)
        #expect(report.topRedConversations.first?.title == expected)
    }

    @Test func veryLongTitleIsMasked() {
        // 40,000+ characters with a fake SSN in the middle.
        let padding = String(repeating: "a ", count: 10_000)
        let title = padding + "SSN 123-45-6789" + padding
        let report = ScanReport(conversations: [chat("c1", title: title, dates: [jan15])],
                                findings: [finding("c1", "m0", .danger)])
        let masked = report.findings.first?.conversationTitle ?? ""
        #expect(masked == padding + "SSN ***-**-6789" + padding)
    }

    // MARK: Issue #29: SSN alone in a title, no opt-out

    @Test(arguments: [
        // (title, expected title in the report), no context word anywhere
        ("123-45-6789 tax form", "***-**-6789 tax form"),         // dashed, at the start
        ("tax form 123 45 6789", "tax form ***-**-6789"),         // spaced, at the end
        ("123456789", "***-**-6789"),                             // plain, whole title
        ("forms 123-45-6789 and 234-56-7890", "forms ***-**-6789 and ***-**-7890"), // two values
        ("Café 123-45-6789 🎉", "Café ***-**-6789 🎉"),           // emoji and accents
        // Not SSN-shaped or not valid: unchanged.
        ("order 1234567890", "order 1234567890"),                 // 10 digits
        ("ticket 999-45-6789", "ticket 999-45-6789"),             // area 9xx is invalid
        ("sample 078-05-1120", "sample 078-05-1120"),             // famous fake number
        ("call 1-123-45-6789", "call 1-123-45-6789"),             // dash-joined longer number
    ])
    func ssnAloneInTitleIsMasked(title: String, expected: String) {
        let report = ScanReport(conversations: [chat("c1", title: title, dates: [jan15])],
                                findings: [finding("c1", "m0", .danger)])
        #expect(report.findings.first?.conversationTitle == expected)
        #expect(report.topRedConversations.first?.title == expected)
    }

    @Test func emptyTitleDetectorListCannotTurnMaskingOff() throws {
        // An empty list used to turn title masking off. Now the core's title
        // baseline always runs, so the empty list is ignored.
        let report = ScanReport(conversations: [chat("c1", title: "Fake SSN 123-45-6789, card 4111 1111 1111 1111", dates: [jan15])],
                                findings: [finding("c1", "m0", .danger)], titleDetectors: [])
        #expect(report.findings.first?.conversationTitle == "Fake SSN ***-**-6789, card **** **** **** 1111")
        let json = String(decoding: try JSONEncoder().encode(report), as: UTF8.self)
        #expect(!json.contains("123-45-6789"))
        #expect(!json.contains("4111 1111 1111 1111"))
    }

    @Test func endToEndSSNAloneInTitle() throws {
        // Message text keeps the context-word rule; the title does not need it.
        let export = """
        [{"id": "c1", "title": "123-45-6789 tax form", "create_time": 1768435200,
          "current_node": "u1",
          "mapping": {
            "root": {"id": "root", "message": null, "parent": null, "children": ["u1"]},
            "u1": {"id": "u1", "parent": "root", "children": [], "message": {
              "id": "u1", "author": {"role": "user"}, "create_time": 1768435200,
              "content": {"content_type": "text", "parts": ["Fake: my ssn is 234-56-7890"]}}}
          }}]
        """
        let report = try AIDataOwnershipCore.scanChatGPTExport(data: Data(export.utf8))
        #expect(report.findings.first?.conversationTitle == "***-**-6789 tax form")
        let json = String(decoding: try JSONEncoder().encode(report), as: UTF8.self)
        #expect(!json.contains("123-45-6789"))
    }

    @Test func messageTextStillNeedsAContextWord() {
        // Only titles drop the context-word rule; messages are unchanged.
        let conversations = [Conversation(id: "c1", title: "Fake", createdAt: nil, updatedAt: nil, messages: [
            Message(id: "m0", role: .user, text: "Call me at 123-45-6789", createdAt: jan15)
        ])]
        #expect(Scanner(detectors: AIDataOwnershipCore.redDetectors).scan(conversations).isEmpty)
    }

    // MARK: Yellow (caution) findings

    @Test func yellowFindingsAreCountedButNotInTheRedList() {
        let conversations = [chat("c1", title: "Fake", dates: [jan15, feb1At3UTC])]
        let findings = [
            finding("c1", "m0", .caution, masked: "a"),
            finding("c1", "m1", .caution, masked: "b"),
            finding("c1", "m1", .caution, masked: "c"),
        ]
        let report = ScanReport(conversations: conversations, findings: findings)

        #expect(report.findingCount == 3)
        #expect(report.findingsBySeverity.map(\.count) == [0, 3, 0]) // safe, caution, danger
        #expect(report.months.map(\.month) == ["2026-01", "2026-02"])
        #expect(report.months.map(\.cautionFindings) == [1, 2])
        #expect(report.months.map(\.dangerFindings) == [0, 0])
        #expect(report.months.map(\.attentionFindings) == [1, 2])
        // Yellow counts as "needs attention" on the timeline...
        #expect(report.mostPrivateMonth == "2026-02")
        // ...but not for the red list.
        #expect(report.topRedConversations.isEmpty)
        // Score rules are unchanged by this PR: 3 unique yellow -> 100 − 6 = 94.
        #expect(report.privacyScore == 94)
        #expect(report.privacyBand == .good)
    }

    // MARK: Time zones

    @Test func nonUTCCalendarMovesMessagesToTheLocalMonth() {
        // 2026-02-01 03:00 UTC is 2026-01-31 22:00 in UTC−5 and 12:00 on Feb 1 in UTC+9.
        let conversations = [chat("c1", title: "Fake", dates: [jan15, feb1At3UTC])]
        let findings = [finding("c1", "m1", .danger)]

        let utc = ScanReport(conversations: conversations, findings: findings)
        #expect(utc.months.map(\.month) == ["2026-01", "2026-02"])
        #expect(utc.months.map(\.messages) == [1, 1])
        #expect(utc.mostPrivateMonth == "2026-02")

        let minus5 = ScanReport(conversations: conversations, findings: findings, calendar: calendar(hoursFromUTC: -5))
        #expect(minus5.months.map(\.month) == ["2026-01"])
        #expect(minus5.months.map(\.messages) == [2])
        #expect(minus5.months.map(\.dangerFindings) == [1])
        #expect(minus5.mostPrivateMonth == "2026-01")

        let plus9 = ScanReport(conversations: conversations, findings: findings, calendar: calendar(hoursFromUTC: 9))
        #expect(plus9.months.map(\.month) == ["2026-01", "2026-02"])
        #expect(plus9.mostPrivateMonth == "2026-02")

        // Totals and dates don't depend on the calendar.
        #expect(minus5.findingCount == utc.findingCount)
        #expect(minus5.firstMessageDate == utc.firstMessageDate)
        #expect(minus5.lastMessageDate == utc.lastMessageDate)
        #expect(minus5.privacyScore == utc.privacyScore)
    }

    // MARK: Messages without dates

    @Test func messagesWithoutDatesAreCountedButNotOnTheTimeline() {
        // m0 has a date, m1 and m2 don't.
        let conversations = [chat("c1", title: "Fake", dates: [jan15, nil, nil])]
        let findings = [finding("c1", "m0", .danger, masked: "a"), finding("c1", "m2", .danger, masked: "b")]
        let report = ScanReport(conversations: conversations, findings: findings)

        #expect(report.messageCount == 3)
        #expect(report.scannedMessageCount == 3)
        #expect(report.findingCount == 2)
        #expect(report.findings.map(\.messageDate) == [jan15, nil])
        #expect(report.firstMessageDate == jan15)
        #expect(report.lastMessageDate == jan15)
        // Only the dated message and its finding are on the timeline.
        #expect(report.months.map(\.month) == ["2026-01"])
        #expect(report.months.map(\.messages) == [1])
        #expect(report.months.map(\.dangerFindings) == [1])
        #expect(report.topRedConversations.first?.count == 2)
    }

    @Test func noDatesAtAll() {
        let conversations = [chat("c1", title: "Fake SSN 123-45-6789", dates: [nil, nil])]
        let report = ScanReport(conversations: conversations, findings: [finding("c1", "m1", .danger)])

        #expect(report.firstMessageDate == nil)
        #expect(report.lastMessageDate == nil)
        #expect(report.months.isEmpty)
        #expect(report.mostPrivateMonth == nil)
        // Findings and score still work without dates.
        #expect(report.findingCount == 1)
        #expect(report.findings.first?.messageDate == nil)
        #expect(report.findings.first?.conversationTitle == "Fake SSN ***-**-6789")
        #expect(report.privacyScore == 59)
    }
}
