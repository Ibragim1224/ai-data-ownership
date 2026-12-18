import Foundation
import Testing
@testable import AIDataOwnershipCore

private func fixtureURL(_ name: String) throws -> URL {
    try #require(Bundle.module.url(forResource: name, withExtension: "json", subdirectory: "Fixtures"))
}

@Suite("Scan report")
struct ScanReportTests {

    // The fake fixture has 3 chats:
    // - "Fake tax help" (Jan 2026): user SSN (red), assistant repeats the SSN
    //   (not scanned by default), user card number (red).
    // - "Fake recipes" (Feb 2026): clean.
    // - "Fake shopping" (Mar 2026): user card number (red).

    @Test func endToEndFromFakeExport() throws {
        let report = try AIDataOwnershipCore.scanChatGPTExport(contentsOf: fixtureURL("report-export"))

        #expect(report.schemaVersion == ScanReport.currentSchemaVersion)
        #expect(report.source == "chatgpt")

        // Totals
        #expect(report.conversationCount == 3)
        #expect(report.messageCount == 7)
        #expect(report.userMessageCount == 4)
        #expect(report.scannedMessageCount == 4)
        #expect(report.firstMessageDate == Date(timeIntervalSince1970: 1_768_435_200))
        #expect(report.lastMessageDate == Date(timeIntervalSince1970: 1_773_964_800 + 60))

        // Findings
        #expect(report.findingCount == 3)
        #expect(report.findingsBySeverity.map(\.count) == [0, 0, 3]) // safe, caution, danger
        #expect(report.findingsByKind.map(\.kind) == [.creditCard, .ssn])
        #expect(report.findingsByKind.map(\.count) == [2, 1])

        // Timeline: every month, no gaps, Feb is empty but present.
        #expect(report.months.map(\.month) == ["2026-01", "2026-02", "2026-03"])
        #expect(report.months.map(\.messages) == [3, 2, 2])
        #expect(report.months.map(\.userMessages) == [2, 1, 1])
        #expect(report.months.map(\.dangerFindings) == [2, 0, 1])
        #expect(report.mostPrivateMonth == "2026-01")

        // Top red chats
        #expect(report.topRedConversations.map(\.conversationId) == ["c-a", "c-b"])
        #expect(report.topRedConversations.map(\.title) == ["Fake tax help", "Fake shopping"])
        #expect(report.topRedConversations.map(\.count) == [2, 1])

        // Per finding: date, chat, kind, severity, masked value only.
        let first = try #require(report.findings.first)
        #expect(first.conversationId == "c-a")
        #expect(first.conversationTitle == "Fake tax help")
        #expect(first.messageId == "a-u1")
        #expect(first.messageDate == Date(timeIntervalSince1970: 1_768_435_200))
        #expect(first.kind == .ssn)
        #expect(first.maskedValue == "***-**-6789")
        #expect(report.findings.map(\.maskedValue) == ["***-**-6789", "**** **** **** 1111", "**** **** **** 4444"])

        // Score: 3 unique red findings -> 100 − 30 = 70, capped to 59.
        #expect(report.privacyScore == 59)
        #expect(report.privacyBand == .needsAttention)
    }

    @Test func includingAssistantMessagesFindsTheRepeatedSSN() throws {
        let report = try AIDataOwnershipCore.scanChatGPTExport(
            data: Data(contentsOf: fixtureURL("report-export")),
            includeAssistantMessages: true
        )
        #expect(report.scannedMessageCount == 7)
        #expect(report.findingCount == 4)
        #expect(report.topRedConversations.first?.count == 3)
        // The assistant repeated the same SSN: same masked value, counted once.
        #expect(report.privacyScore == 59)
    }

    @Test func reportNeverContainsFullValues() throws {
        let report = try AIDataOwnershipCore.scanChatGPTExport(contentsOf: fixtureURL("report-export"))
        let json = String(decoding: try JSONEncoder().encode(report), as: UTF8.self)
        for secret in ["123-45-6789", "4111 1111 1111 1111", "5555555555554444", "bake bread"] {
            #expect(!json.contains(secret), "report JSON leaked a value")
        }
    }

    @Test func codableRoundTrip() throws {
        let report = try AIDataOwnershipCore.scanChatGPTExport(contentsOf: fixtureURL("report-export"))
        let data = try JSONEncoder().encode(report)
        let decoded = try JSONDecoder().decode(ScanReport.self, from: data)
        #expect(decoded == report)
    }

    @Test func emptyExport() throws {
        let report = try AIDataOwnershipCore.scanChatGPTExport(data: Data("[]".utf8))
        #expect(report.conversationCount == 0)
        #expect(report.findingCount == 0)
        #expect(report.months.isEmpty)
        #expect(report.mostPrivateMonth == nil)
        #expect(report.topRedConversations.isEmpty)
        #expect(report.firstMessageDate == nil)
        #expect(report.privacyScore == nil) // no data
        #expect(report.privacyBand == nil)
    }

    // MARK: Privacy score

    /// A fake finding. `value` makes the masked value unique.
    private func finding(_ chat: String, _ severity: Severity, value: Int = 0) -> ScanReport.ReportFinding {
        .init(conversationId: chat, conversationTitle: "Fake", messageId: "m", messageDate: nil,
              role: .user, kind: .ssn, severity: severity, maskedValue: "***-**-\(1000 + value)")
    }

    private func score(_ findings: [ScanReport.ReportFinding], chats: Int = 1_000, scanned: Int = 5_000) -> Int? {
        ScanReport.privacyScore(conversationCount: chats, scannedMessageCount: scanned, findings: findings)
    }

    private func many(_ count: Int, _ severity: Severity) -> [ScanReport.ReportFinding] {
        (0..<count).map { finding("c\($0)", severity, value: $0) }
    }

    @Test func noFindingsIsAPerfectScore() {
        #expect(score([]) == 100)
        #expect(ScanReport.PrivacyBand(score: 100) == .good)
    }

    @Test func onlyYellowFindings() {
        #expect(score(many(5, .caution)) == 90)   // 5 × −2
        #expect(score(many(20, .caution)) == 80)  // 20 × −2 = −40, but yellow is limited to −20
        #expect(score(many(100, .caution)) == 80)
    }

    @Test func oneRedFindingIsCappedAt59() {
        // 100 − 10 = 90, then the red cap brings it to 59, even with 1,000 chats.
        #expect(score([finding("c1", .danger)]) == 59)
        #expect(ScanReport.PrivacyBand(score: 59) == .needsAttention)
    }

    @Test func sameRedValueInManyChatsCountsOnce() {
        let sameSSN = (0..<20).map { finding("c\($0)", .danger, value: 7) }
        #expect(score(sameSSN) == 59)
        // Two different red values: 100 − 20 = 80 -> capped to 59.
        #expect(score(sameSSN + [finding("x", .danger, value: 8)]) == 59)
    }

    @Test func redAndYellowTogether() {
        // From the review: 2 red + 5 yellow -> min(100 − 20 − 10, 59) = 59.
        let findings = many(2, .danger) + (0..<5).map { finding("y\($0)", .caution, value: 100 + $0) }
        #expect(score(findings) == 59)
    }

    @Test func manyRedFindings() {
        #expect(score(many(6, .danger)) == 40)
        #expect(score(many(12, .danger)) == 0)   // clamped at 0
        #expect(score(many(50, .danger)) == 0)
    }

    @Test func noConversationsOrNothingScannedMeansNoScore() {
        #expect(score([], chats: 0, scanned: 0) == nil)
        #expect(score([], chats: 3, scanned: 0) == nil)
    }

    @Test(arguments: [(100, ScanReport.PrivacyBand.good), (80, .good), (79, .someRisks), (60, .someRisks), (59, .needsAttention), (0, .needsAttention)])
    func bands(score: Int, band: ScanReport.PrivacyBand) {
        #expect(ScanReport.PrivacyBand(score: score) == band)
    }

    @Test func bandNames() {
        #expect(ScanReport.PrivacyBand.good.displayName == "Good")
        #expect(ScanReport.PrivacyBand.someRisks.displayName == "Some risks")
        #expect(ScanReport.PrivacyBand.needsAttention.displayName == "Needs attention")
    }

    // MARK: Months and ties

    @Test func mostPrivateMonthTieGoesToTheEarlierMonth() {
        let jan = Date(timeIntervalSince1970: 1_768_435_200)
        let mar = Date(timeIntervalSince1970: 1_773_964_800)
        let conversations = [Conversation(id: "c", title: "Fake", createdAt: nil, updatedAt: nil, messages: [
            Message(id: "m1", role: .user, text: "x", createdAt: jan),
            Message(id: "m2", role: .user, text: "y", createdAt: mar),
        ])]
        let findings = ["m1", "m2"].map { id in
            Finding(kind: .ssn, severity: .danger, conversationId: "c", messageId: id, role: .user,
                    maskedValue: "***", range: "x".startIndex..<"x".endIndex)
        }
        let report = ScanReport(conversations: conversations, findings: findings)
        #expect(report.months.map(\.month) == ["2026-01", "2026-02", "2026-03"])
        #expect(report.mostPrivateMonth == "2026-01")
    }

    @Test func topRedListIsLimitedToFive() {
        let conversations = (0..<8).map { i in
            Conversation(id: "c\(i)", title: "Fake \(i)", createdAt: nil, updatedAt: nil,
                         messages: [Message(id: "m", role: .user, text: "x", createdAt: nil)])
        }
        let findings = conversations.map { conversation in
            Finding(kind: .ssn, severity: .danger, conversationId: conversation.id, messageId: "m", role: .user,
                    maskedValue: "***", range: "x".startIndex..<"x".endIndex)
        }
        let report = ScanReport(conversations: conversations, findings: findings)
        #expect(report.topRedConversations.count == 5)
    }
}
