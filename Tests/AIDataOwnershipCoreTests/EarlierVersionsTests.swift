import Foundation
import Testing
@testable import AIDataOwnershipCore

// Earlier versions of edited messages (issue #70).
// All data here is fake. The passwords are made up and the card numbers are
// well-known test numbers.

/// One node of a fake `mapping` tree.
private struct Node {
    let id: String
    let parent: String?
    var role = "user"
    /// nil = a node without a message (like the root).
    var text: String?
    /// Unix seconds; nil = no date.
    var time: Double?
    var hidden = false
}

private let jan2026 = 1_768_435_200.0   // 2026-01-15
private let feb2026 = 1_771_113_600.0   // 2026-02-15
private let mar2026 = 1_773_532_800.0   // 2026-03-15

private func date(_ seconds: Double) -> Date { Date(timeIntervalSince1970: seconds) }

/// A fake export with one chat. `current` nil = the export has no `current_node`.
private func export(_ nodes: [Node], current: String?) throws -> Data {
    let children = Dictionary(grouping: nodes, by: { $0.parent ?? "" }).mapValues { $0.map(\.id) }
    var mapping: [String: Any] = [:]
    for node in nodes {
        var entry: [String: Any] = ["id": node.id, "children": children[node.id] ?? []]
        if let parent = node.parent { entry["parent"] = parent }
        if let text = node.text {
            var message: [String: Any] = [
                "id": node.id,
                "author": ["role": node.role],
                "content": ["content_type": "text", "parts": [text]],
                "metadata": node.hidden ? ["is_visually_hidden_from_conversation": true] : [:],
            ]
            if let time = node.time { message["create_time"] = time }
            entry["message"] = message
        }
        mapping[node.id] = entry
    }
    var chat: [String: Any] = ["id": "c1", "title": "Fake chat", "mapping": mapping]
    if let current { chat["current_node"] = current }
    return try JSONSerialization.data(withJSONObject: [chat])
}

private func conversation(_ nodes: [Node], current: String?) throws -> Conversation {
    try #require(try ChatGPTExportParser.parse(data: export(nodes, current: current)).first)
}

private func report(_ nodes: [Node], current: String?, includeAssistant: Bool = false) throws -> ScanReport {
    try AIDataOwnershipCore.scanChatGPTExport(
        data: export(nodes, current: current), includeAssistantMessages: includeAssistant)
}

/// A chat whose one user message was edited: `versions` oldest first, the last one is visible.
private func edited(_ versions: String...) -> [Node] {
    [Node(id: "root", parent: nil)] + versions.enumerated().map { index, text in
        Node(id: "v\(index)", parent: "root", text: text, time: jan2026 + Double(index))
    }
}

// MARK: - Parser

@Suite("Earlier versions: parser")
struct EarlierVersionsParserTests {

    @Test func editedMessageIsKeptAsAnEarlierVersion() throws {
        let chat = try conversation(edited("first text", "second text"), current: "v1")
        #expect(chat.messages.map(\.text) == ["second text"])
        #expect(chat.earlierMessages == [Message(id: "v0", role: .user, text: "first text", createdAt: date(jan2026))])
    }

    @Test func chatWithoutEditsHasNoEarlierVersions() throws {
        let nodes = [
            Node(id: "root", parent: nil),
            Node(id: "sys", parent: "root", role: "system", text: "hidden helper", hidden: true),
            Node(id: "u", parent: "sys", text: "hello", time: jan2026),
            Node(id: "blank", parent: "u", role: "assistant", text: "  ", time: jan2026),
            Node(id: "a", parent: "blank", role: "assistant", text: "hi", time: jan2026),
        ]
        // Skipped nodes on the visible thread must not come back as earlier versions.
        #expect(try conversation(nodes, current: "a").earlierMessages.isEmpty)
        #expect(try conversation(nodes, current: nil).earlierMessages.isEmpty)
    }

    @Test func hiddenAndBlankEarlierMessagesAreSkipped() throws {
        let nodes = edited("shown now") + [
            Node(id: "h", parent: "root", text: "my password is River#22", time: jan2026, hidden: true),
            Node(id: "b", parent: "root", text: " \n ", time: jan2026),
            Node(id: "empty", parent: "root"),
        ]
        #expect(try conversation(nodes, current: "v0").earlierMessages.isEmpty)
    }

    @Test func orderIsUndatedThenDateThenNodeID() throws {
        let nodes = [
            Node(id: "root", parent: nil),
            Node(id: "z", parent: "root", text: "early", time: jan2026),
            Node(id: "c", parent: "root", text: "same time c", time: feb2026),
            Node(id: "b", parent: "root", text: "same time b", time: feb2026),
            Node(id: "y", parent: "root", text: "undated y"),
            Node(id: "x", parent: "root", text: "undated x"),
            Node(id: "now", parent: "root", text: "visible", time: mar2026),
        ]
        for _ in 0..<5 {   // dictionary order changes between runs; the result must not
            #expect(try conversation(nodes, current: "now").earlierMessages.map(\.id) == ["x", "y", "z", "b", "c"])
        }
    }

    @Test(arguments: ["v2", nil] as [String?])
    func visibleMessagesAreNeverEarlierVersions(current: String?) throws {
        let nodes = edited("one", "two", "three") + [
            Node(id: "old-reply", parent: "v0", role: "assistant", text: "old answer", time: jan2026),
        ]
        // Without current_node the parser follows the newest child: also v2.
        let chat = try conversation(nodes, current: current)
        #expect(chat.messages.map(\.id) == ["v2"])
        #expect(Set(chat.earlierMessages.map(\.id)) == ["v0", "v1", "old-reply"])
    }

    @Test(.timeLimit(.minutes(1)))
    func brokenTreesDoNotCrashOrHang() throws {
        // x and y are each other's parent, o has a missing parent, n has no message.
        let nodes = [
            Node(id: "root", parent: nil),
            Node(id: "now", parent: "root", text: "visible", time: mar2026),
            Node(id: "x", parent: "y", text: "loop x", time: jan2026),
            Node(id: "y", parent: "x", text: "loop y", time: feb2026),
            Node(id: "self", parent: "self", text: "own parent", time: feb2026 + 1),
            Node(id: "o", parent: "missing", text: "orphan", time: feb2026 + 2),
            Node(id: "n", parent: "x"),
        ]
        let chat = try conversation(nodes, current: "now")
        #expect(chat.messages.map(\.id) == ["now"])
        #expect(chat.earlierMessages.map(\.id) == ["x", "y", "self", "o"])

        // Inside the loop: x and y are visible, so they are not earlier versions.
        let inLoop = try conversation(nodes, current: "x")
        #expect(Set(inLoop.messages.map(\.id)) == ["x", "y"])
        #expect(Set(inLoop.earlierMessages.map(\.id)) == ["now", "self", "o"])

        // Nodes and messages that are not objects.
        let json = #"[{"id":"c","current_node":"a","mapping":{"a":5,"b":null,"c":{"message":"text"},"d":{"message":{"content":7}}}}]"#
        let broken = try #require(try ChatGPTExportParser.parse(data: Data(json.utf8)).first)
        #expect(broken.messages.isEmpty)
        #expect(broken.earlierMessages.isEmpty)
    }

    @Test func otherCallersGetNoEarlierVersionsByDefault() {
        let chat = Conversation(id: "c", title: "Fake", createdAt: nil, updatedAt: nil, messages: [])
        #expect(chat.earlierMessages.isEmpty)
    }
}

// MARK: - Scan and report

@Suite("Earlier versions: scan and report")
struct EarlierVersionsReportTests {

    @Test func passwordRemovedByAnEditIsFound() throws {
        let result = try report(edited("my password is River#22", "what is a good password manager"), current: "v1")
        let finding = try #require(result.findings.first)
        #expect(result.findings.count == 1)
        #expect(finding.kind == .password)
        #expect(finding.fromEarlierVersion)
        #expect(finding.messageId == "v0")
        #expect(finding.messageDate == date(jan2026))
        #expect(finding.conversationTitle == "Fake chat")
        #expect(result.groups.count == 1)
    }

    @Test func passwordRemovedByAnEditIsFoundWithTheQuestionFromTheIssue() throws {
        // With a "?" the visible question itself gives a finding: the password
        // detector reads "manager?" as a value. That is not part of this
        // change, so only the findings from the earlier version are checked.
        let result = try report(edited("my password is River#22", "what is a good password manager?"), current: "v1")
        let old = result.findings.filter(\.fromEarlierVersion)
        #expect(old.map(\.kind) == [.password])
        #expect(old.map(\.messageId) == ["v0"])
    }

    @Test func cardInTwoOldVersionsIsOneFinding() throws {
        let result = try report(
            edited("card 4111 1111 1111 1111", "card 4111 1111 1111 1111 please", "never mind"), current: "v2")
        #expect(result.findings.map(\.kind) == [.creditCard])
        #expect(result.findings.map(\.messageId) == ["v0"])
        #expect(result.findings.map(\.fromEarlierVersion) == [true])
    }

    @Test func cardInAllThreeVersionsIsOneFinding() throws {
        let result = try report(
            edited("card 4111 1111 1111 1111", "a card 4111 1111 1111 1111", "my card 4111 1111 1111 1111"), current: "v2")
        #expect(result.findings.map(\.messageId) == ["v2"])
        #expect(result.findings.map(\.fromEarlierVersion) == [false])
    }

    @Test(arguments: ["4111 1111 1111 1111", "4111-1111-1111-1111"])
    func sameValueInOldAndVisibleVersionIsTheVisibleOne(old: String) throws {
        let result = try report(edited("card \(old)", "my card is 4111 1111 1111 1111"), current: "v1")
        #expect(result.findings.map(\.messageId) == ["v1"])
        #expect(result.findings.map(\.fromEarlierVersion) == [false])
    }

    @Test func sameValueTwiceInVisibleMessagesStaysTwoFindings() throws {
        // As today: only earlier versions are de-duplicated.
        let nodes = edited("card 4111 1111 1111 1111") + [
            Node(id: "again", parent: "v0", text: "card 4111 1111 1111 1111", time: jan2026 + 9),
        ]
        #expect(try report(nodes, current: "again").findings.map(\.messageId) == ["v0", "again"])
    }

    @Test func twoDifferentOldPasswordsAreTwoFindings() throws {
        let result = try report(
            edited("my password is River#22", "my password is Stone#33", "never mind"), current: "v2")
        #expect(result.findings.map(\.messageId) == ["v0", "v1"])
        #expect(result.findings.allSatisfy { $0.kind == .password && $0.fromEarlierVersion })
        #expect(result.groups.count == 2)
    }

    @Test func sameOldValueInTwoChatsIsReportedInBoth() {
        // The "already reported" check is per chat.
        let old = Message(id: "old", role: .user, text: "my password is River#22", createdAt: nil)
        let chats = ["c1", "c2"].map {
            Conversation(id: $0, title: "Fake", createdAt: nil, updatedAt: nil, messages: [], earlierMessages: [old])
        }
        let findings = Scanner(detectors: AIDataOwnershipCore.defaultDetectors).scan(chats)
        #expect(findings.map(\.conversationId) == ["c1", "c2"])
    }

    @Test func regeneratedAnswerIsOnlyScannedWhenAnswersAre() throws {
        let nodes = [
            Node(id: "root", parent: nil),
            Node(id: "u", parent: "root", text: "write a fake login", time: jan2026),
            Node(id: "a1", parent: "u", role: "assistant", text: "my password is River#22", time: jan2026 + 1),
            Node(id: "a2", parent: "u", role: "assistant", text: "no login here", time: jan2026 + 2),
        ]
        #expect(try report(nodes, current: "a2").findings.isEmpty)
        // Same role rules as visible messages: found when answers are scanned too.
        let withAnswers = try report(nodes, current: "a2", includeAssistant: true)
        #expect(withAnswers.findings.map(\.messageId) == ["a1"])
        #expect(withAnswers.scannedMessageCount == 2)
    }

    @Test(arguments: ["system", "tool", "someone"])
    func otherRolesAreNeverScanned(role: String) throws {
        let nodes = edited("hello") + [
            Node(id: "s", parent: "root", role: role, text: "my password is River#22", time: jan2026),
        ]
        #expect(try report(nodes, current: "v0", includeAssistant: true).findings.isEmpty)
    }

    @Test func hiddenEarlierMessageIsNotScanned() throws {
        let nodes = edited("hello") + [
            Node(id: "h", parent: "root", text: "my password is River#22", time: jan2026, hidden: true),
        ]
        #expect(try report(nodes, current: "v0").findings.isEmpty)
    }

    @Test func statisticsIgnoreEarlierVersionsButMonthsCountTheirFindings() throws {
        let nodes = [
            Node(id: "root", parent: nil),
            // Edited away: one with a finding in January, one harmless in March.
            Node(id: "old", parent: "root", text: "my password is River#22", time: jan2026),
            Node(id: "late", parent: "root", text: "harmless old text", time: mar2026),
            Node(id: "u", parent: "root", text: "my card is 4111 1111 1111 1111", time: feb2026),
            Node(id: "a", parent: "u", role: "assistant", text: "ok", time: feb2026 + 60),
        ]
        let result = try report(nodes, current: "a")
        #expect(result.conversationCount == 1)
        #expect(result.messageCount == 2)
        #expect(result.userMessageCount == 1)
        #expect(result.scannedMessageCount == 1)
        #expect(result.firstMessageDate == date(feb2026))
        #expect(result.lastMessageDate == date(feb2026 + 60))

        // January: a finding and 0 messages. March: no finding, so no month.
        #expect(result.months.map(\.month) == ["2026-01", "2026-02"])
        #expect(result.months.map(\.messages) == [0, 2])
        #expect(result.months.map(\.userMessages) == [0, 1])
        #expect(result.months.map(\.dangerFindings) == [1, 1])

        // Visible findings first.
        #expect(result.findings.map(\.messageId) == ["u", "old"])
        #expect(result.findings.map(\.fromEarlierVersion) == [false, true])
    }

    @Test func chatWithoutEditsGivesTheSameReportAsWithoutTheFeature() throws {
        let url = try #require(Bundle.module.url(forResource: "report-export", withExtension: "json", subdirectory: "Fixtures"))
        let chats = try ChatGPTExportParser.parse(contentsOf: url)
        #expect(chats.allSatisfy { $0.earlierMessages.isEmpty })
        let visibleOnly = chats.map {
            Conversation(id: $0.id, title: $0.title, createdAt: $0.createdAt, updatedAt: $0.updatedAt,
                         messages: $0.messages, uploads: $0.uploads)
        }
        let scanner = Scanner(detectors: AIDataOwnershipCore.defaultDetectors)
        let result = ScanReport(conversations: visibleOnly, findings: scanner.scan(visibleOnly), source: "chatgpt")
        #expect(try AIDataOwnershipCore.scanChatGPTExport(contentsOf: url) == result)
        #expect(result.findings.allSatisfy { !$0.fromEarlierVersion })
    }

    @Test func dateComesFromTheRightVersionWhenIDsRepeat() throws {
        // Broken export: the old and the visible message have the same id.
        let chat = Conversation(
            id: "c1", title: "Fake", createdAt: nil, updatedAt: nil,
            messages: [Message(id: "m", role: .user, text: "card 4111 1111 1111 1111", createdAt: date(feb2026))],
            earlierMessages: [Message(id: "m", role: .user, text: "my password is River#22", createdAt: date(jan2026))])
        let findings = Scanner(detectors: AIDataOwnershipCore.defaultDetectors).scan([chat])
        let result = ScanReport(conversations: [chat], findings: findings)
        #expect(result.findings.map(\.messageDate) == [date(feb2026), date(jan2026)])
    }

    @Test func findingIsNotHiddenWhenNoVisibleMessageWasScanned() throws {
        // The visible thread has only an AI message. A missing score would mean "No data".
        let nodes = [
            Node(id: "root", parent: nil),
            Node(id: "old", parent: "root", text: "my password is River#22", time: jan2026),
            Node(id: "a", parent: "root", role: "assistant", text: "hello", time: feb2026),
        ]
        let result = try report(nodes, current: "a")
        #expect(result.scannedMessageCount == 0)
        #expect(result.findingCount == 1)
        #expect(result.privacyScore == 59)

        // Nothing found: still no data, as before.
        let clean = [nodes[0], Node(id: "old", parent: "root", text: "hi", time: jan2026), nodes[2]]
        #expect(try report(clean, current: "a").privacyScore == nil)
    }

    @Test func reportHoldsNoValueOrTextAndKeepsTheFlag() throws {
        let result = try report(edited("my password is River#22", "my card is 4111 1111 1111 1111"), current: "v1")
        let data = try JSONEncoder().encode(result)
        let json = String(decoding: data, as: UTF8.self)
        for secret in ["River#22", "my password", "4111 1111", "my card"] {
            #expect(!json.contains(secret), "report JSON leaked text")
        }
        #expect(ScanReport.currentSchemaVersion == 7)
        #expect(try JSONDecoder().decode(ScanReport.self, from: data) == result)
        #expect(result.findings.map(\.fromEarlierVersion) == [false, true])
    }

    @Test(.timeLimit(.minutes(2)))
    func fiveThousandVersionsScaleLinearly() throws {
        // Every old version has its own password, so nothing is skipped early.
        func data(_ count: Int) throws -> Data {
            let old = (0..<count).map {
                Node(id: "v\($0)", parent: "root", text: "my password is River#\(100_000 + $0)", time: jan2026 + Double($0))
            }
            let now = Node(id: "now", parent: "root", text: "never mind", time: mar2026)
            return try export([Node(id: "root", parent: nil)] + old + [now], current: "now")
        }
        let small = try data(1_000)
        let large = try data(5_000)
        let clock = ContinuousClock()
        var smallTime = Duration.seconds(1_000)
        var largeTime = Duration.seconds(1_000)
        for _ in 0..<3 {   // best of 3, so a slow CI runner doesn't make the test flaky
            var found = 0
            smallTime = min(smallTime, try clock.measure { found = try AIDataOwnershipCore.scanChatGPTExport(data: small).findingCount })
            #expect(found == 1_000)
            largeTime = min(largeTime, try clock.measure { found = try AIDataOwnershipCore.scanChatGPTExport(data: large).findingCount })
            #expect(found == 5_000)
        }
        // Linear is about 5 times the time, quadratic about 25 times.
        #expect(largeTime < smallTime * 12 + .milliseconds(200), "1,000: \(smallTime), 5,000: \(largeTime)")
    }
}
