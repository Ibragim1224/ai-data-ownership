import AIDataOwnershipCore
import Foundation
import Testing
@testable import ExportImportKit

// All fixtures are fake data made for tests (see Fixtures/).

private func fixture(_ name: String) throws -> URL {
    try #require(Bundle.module.url(forResource: name, withExtension: nil, subdirectory: "Fixtures"))
}

private func makeTempFolder() throws -> URL {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent("eik-tests-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    return url
}

// The ZIP reader and its tests live in the core package now
// (Sources/AIDataOwnershipCore/Import, Tests/AIDataOwnershipCoreTests/ZipReaderTests.swift).

@Suite("Import and scan, end to end")
struct ImportAndScanTests {

    @Test(arguments: ["fake-export.zip", "fake-export-stored.zip", "fake-conversations.json"])
    func importsAndScans(fileName: String) throws {
        let temp = try makeTempFolder()
        defer { try? FileManager.default.removeItem(at: temp) }

        let imported = try ExportImporter.importExport(from: try fixture(fileName), tempRoot: temp)
        #expect(imported.conversationsURLs.count == 1)
        let summary = try ScanEngine.scan(conversationsAt: imported.conversationsURLs)
        imported.delete()

        for url in imported.conversationsURLs {
            #expect(!FileManager.default.fileExists(atPath: url.path))
        }
        #expect(summary.conversationCount == 3)
        #expect(summary.userMessageCount == 4)
        // Only the user's own messages are scanned: 3 fake SSNs.
        #expect(summary.findings.count == 3)
        #expect(summary.count(.danger) == 3)
        #expect(Set(summary.findings.map(\.maskedValue)) == ["***-**-6789", "***-**-7890", "***-**-8901"])
        #expect(Set(summary.findings.map(\.conversationTitle)) == ["Fake tax form help", "Fake bank letter"])
        // Newest first within the same severity.
        #expect(summary.findings.first?.conversationTitle == "Fake bank letter")
        #expect(summary.firstDate == Date(timeIntervalSince1970: 1_709_251_200))
    }

    @Test func findingsNeverContainFullNumbers() throws {
        let summary = try ScanEngine.scan(conversationsAt: try fixture("fake-conversations.json"))
        for finding in summary.findings {
            #expect(!finding.maskedValue.contains("123-45"))
            #expect(finding.maskedValue.filter(\.isNumber).count <= 4)
        }
    }

    @Test func findingFromAnEarlierVersionKeepsItsDate() throws {
        // Issue #70: a fake SSN that was edited away in February.
        let temp = try makeTempFolder()
        defer { try? FileManager.default.removeItem(at: temp) }
        let file = temp.appendingPathComponent("conversations.json")
        let export = """
        [{"id": "c1", "title": "Fake edited chat", "create_time": 1768435200,
          "current_node": "new",
          "mapping": {
            "root": {"id": "root", "message": null, "parent": null, "children": ["old", "new"]},
            "old": {"id": "old", "parent": "root", "children": [], "message": {
              "id": "old", "author": {"role": "user"}, "create_time": 1771113600,
              "content": {"content_type": "text", "parts": ["Fake: my ssn is 234-56-7890"]}}},
            "new": {"id": "new", "parent": "root", "children": [], "message": {
              "id": "new", "author": {"role": "user"}, "create_time": 1773532800,
              "content": {"content_type": "text", "parts": ["never mind"]}}}
          }}]
        """
        try Data(export.utf8).write(to: file)

        let summary = try ScanEngine.scan(conversationsAt: file)
        #expect(summary.findings.map(\.date) == [Date(timeIntervalSince1970: 1_771_113_600)])
        #expect(summary.report.findings.map(\.fromEarlierVersion) == [true])
        #expect(summary.userMessageCount == 1)
        #expect(summary.firstDate == Date(timeIntervalSince1970: 1_773_532_800))
    }

    @Test func uploadsAreCountedOnceAcrossFiles() throws {
        // Issue #71: the same fake photo in two export files, plus one fake PDF.
        let temp = try makeTempFolder()
        defer { try? FileManager.default.removeItem(at: temp) }
        func write(_ name: String, attachments: String) throws -> URL {
            let file = temp.appendingPathComponent(name)
            let export = """
            [{"id": "\(name)", "title": "Fake chat", "current_node": "u",
              "mapping": {"u": {"id": "u", "parent": null, "children": [], "message": {
                "id": "u", "author": {"role": "user"},
                "content": {"content_type": "multimodal_text", "parts": [
                  {"content_type": "image_asset_pointer", "asset_pointer": "sediment://file_FAKE1"}]},
                "metadata": {"attachments": [\(attachments)]}}}}}]
            """
            try Data(export.utf8).write(to: file)
            return file
        }
        let first = try write("conversations-000.json", attachments: "")
        let second = try write("conversations-001.json", attachments: #"{"id": "file_FAKE2", "mime_type": "application/pdf"}"#)

        let report = try ScanEngine.scan(conversationsAt: [first, second]).report
        #expect(report.unreadPhotoCount == 1)
        #expect(report.unreadFileCount == 1)
    }

    /// Chats without an id in two files are two chats, and a user who sent only a
    /// photo is a known user: then the message of an unknown sender is not scanned.
    @Test func chatsWithoutAnIdAndUsersWithoutText() throws {
        let temp = try makeTempFolder()
        defer { try? FileManager.default.removeItem(at: temp) }
        func write(_ name: String, _ roles: [(String, String)]) throws -> URL {
            let nodes = roles.enumerated().map { number, message in
                let parent = number == 0 ? "null" : "\"\(number - 1)\""
                return #""\#(number)":{"parent":\#(parent),"message":{"author":{"role":"\#(message.0)"},"content":{"parts":[\#(message.1)]}}}"#
            }
            let file = temp.appendingPathComponent(name)
            try Data(#"[{"title":"\#(name)","current_node":"\#(roles.count - 1)","mapping":{\#(nodes.joined(separator: ","))}}]"#.utf8).write(to: file)
            return file
        }
        let secret = #""Fake: my ssn is 234-56-7890""#
        let first = try write("first", [("user", secret)])
        let second = try write("second", [("user", secret)])
        let findings = try ScanEngine.scan(conversationsAt: [first, second]).findings
        #expect(findings.map(\.conversationTitle) == ["first", "second"])
        #expect(Set(findings.map(\.conversationId)).count == 2)

        let photo = #"{"content_type":"image_asset_pointer","asset_pointer":"sediment://file_FAKE1"}"#
        #expect(try ScanEngine.scan(conversationsAt: [try write("photo", [("user", photo), ("someone", secret)])]).findings.isEmpty)
        #expect(try ScanEngine.scan(conversationsAt: [try write("no user", [("someone", secret)])]).findings.count == 1)
    }

    @Test func ssnAloneInTitleIsMaskedInTheFinalReport() throws {
        // Issue #29: a fake SSN with no context word in the title.
        let temp = try makeTempFolder()
        defer { try? FileManager.default.removeItem(at: temp) }
        let file = temp.appendingPathComponent("conversations.json")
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
        try Data(export.utf8).write(to: file)

        let summary = try ScanEngine.scan(conversationsAt: file)
        #expect(summary.findings.map(\.conversationTitle) == ["***-**-6789 tax form"])
        #expect(summary.report.findings.map(\.conversationTitle) == ["***-**-6789 tax form"])
        #expect(summary.report.topRedConversations.map(\.title) == ["***-**-6789 tax form"])
        let json = String(decoding: try JSONEncoder().encode(summary.report), as: UTF8.self)
        #expect(!json.contains("123-45-6789"))
    }

    @Test func valueNamedOnlyByTheAnswerIsMaskedInTheTitle() throws {
        // Issue #85: only the AI's answer says that "River#22" is a password.
        let temp = try makeTempFolder()
        defer { try? FileManager.default.removeItem(at: temp) }
        let file = temp.appendingPathComponent("conversations.json")
        let export = """
        [{"id": "c1", "title": "River#22 strength check", "create_time": 1768435200,
          "current_node": "a1",
          "mapping": {
            "u1": {"id": "u1", "parent": null, "children": ["a1"], "message": {
              "id": "u1", "author": {"role": "user"}, "create_time": 1768435200,
              "content": {"content_type": "text", "parts": ["River#22 — is that good enough?"]}}},
            "a1": {"id": "a1", "parent": "u1", "children": [], "message": {
              "id": "a1", "author": {"role": "assistant"}, "create_time": 1768435201,
              "content": {"content_type": "text", "parts": ["Your password River#22 is too short."]}}}
          }}]
        """
        try Data(export.utf8).write(to: file)

        let summary = try ScanEngine.scan(conversationsAt: file)
        #expect(summary.findings.map(\.kind) == [.password])
        #expect(summary.findings.map(\.conversationTitle) == ["******** strength check"])
        let json = String(decoding: try JSONEncoder().encode(summary.report), as: UTF8.self)
        #expect(!json.contains("River#22"))
    }

    @Test func zipWithoutConversations() throws {
        let temp = try makeTempFolder()
        defer { try? FileManager.default.removeItem(at: temp) }
        #expect(throws: ImportError.noConversationsFile) {
            _ = try ExportImporter.importExport(from: try fixture("fake-export-no-conversations.zip"), tempRoot: temp)
        }
        // The failed import cleans up after itself.
        #expect(try FileManager.default.contentsOfDirectory(atPath: temp.path).isEmpty)
    }

    @Test func otherFileType() throws {
        let temp = try makeTempFolder()
        defer { try? FileManager.default.removeItem(at: temp) }
        let text = temp.appendingPathComponent("notes.txt")
        try Data("just some text".utf8).write(to: text)
        #expect(throws: ImportError.unsupportedFile) {
            _ = try ExportImporter.importExport(from: text, tempRoot: temp.appendingPathComponent("work"))
        }
    }
}

/// Builds a fake report from made-up chats and findings (fake data only).
private enum FakeReport {
    struct Item {
        let chat: String
        let kind: FindingKind
        let severity: Severity
        let masked: String
        let date: Date
    }

    static var utc: Calendar { ScanReport.utcCalendar }

    static func month(_ year: Int, _ month: Int, day: Int = 1) -> Date {
        utc.date(from: DateComponents(year: year, month: month, day: day))!
    }

    /// `chatCount` chats ("c0", "c1", ...), each with one user message on
    /// `messageDate`, plus one user message per finding.
    static func make(chatCount: Int, messageDate: Date = month(2024, 1), items: [Item] = []) -> ScanReport {
        let dummy = "x"
        var chats: [String: (title: String, messages: [Message])] = [:]
        for index in 0..<chatCount {
            chats["c\(index)"] = ("Fake chat \(index)", [Message(id: "c\(index)-m", role: .user, text: "", createdAt: messageDate)])
        }
        var findings: [Finding] = []
        for (index, item) in items.enumerated() {
            let id = "f\(index)"
            chats[item.chat, default: ("Fake \(item.chat)", [])].messages.append(
                Message(id: id, role: .user, text: "", createdAt: item.date))
            findings.append(Finding(kind: item.kind, severity: item.severity, conversationId: item.chat,
                                    messageId: id, role: .user, maskedValue: item.masked,
                                    range: dummy.startIndex..<dummy.endIndex))
        }
        let conversations = chats.keys.sorted().map { key in
            Conversation(id: key, title: chats[key]!.title, createdAt: nil, updatedAt: nil, messages: chats[key]!.messages)
        }
        return ScanReport(conversations: conversations, findings: findings, calendar: utc)
    }
}

@Suite("Dashboard data")
struct DashboardDataTests {
    private var utc: Calendar { FakeReport.utc }
    private func month(_ year: Int, _ month: Int) -> Date { FakeReport.month(year, month) }

    @Test func fromFakeExport() throws {
        let summary = try ScanEngine.scan(conversationsAt: try fixture("fake-conversations.json"), calendar: utc)
        let data = DashboardData(report: summary.report, calendar: utc)
        #expect(data.totalFindings == 3)
        #expect(data.chatsByRisk.map(\.severity) == [.danger, .safe])
        #expect(data.chatsByRisk.map(\.chatCount) == [2, 1])
        #expect(data.findingsByKind.map(\.kind) == [.ssn])
        #expect(data.findingsByKind.first?.count == 3)
        #expect(data.findingsByKind.first?.chatCount == 2)
        #expect(data.months.map(\.month) == [month(2024, 3), month(2024, 4), month(2024, 5)])
        #expect(data.months.map(\.findings) == [1, 0, 2])
        #expect(data.months.map(\.userMessages) == [1, 1, 2])
        #expect(data.mostPrivateMonth?.month == month(2024, 5))
        #expect(data.topConversations.map(\.title) == ["Fake bank letter", "Fake tax form help"])
        #expect(data.topConversations.map(\.findingCount) == [2, 1])
    }

    @Test func worstSeverityPerChatGapsAndLimit() {
        let report = FakeReport.make(chatCount: 7, messageDate: month(2023, 12), items: [
            .init(chat: "a", kind: .password, severity: .caution, masked: "********", date: month(2024, 1)),
            .init(chat: "a", kind: .ssn, severity: .danger, masked: "***-**-1111", date: month(2024, 1)),
            .init(chat: "b", kind: .password, severity: .caution, masked: "********", date: month(2024, 4)),
            .init(chat: "c", kind: .apiKey, severity: .danger, masked: "sk-****", date: month(2024, 4)),
        ])
        let data = DashboardData(report: report, calendar: utc, topLimit: 2)

        // Chat "a" counts once, as danger. 7 fake chats without findings are clean.
        #expect(data.chatsByRisk.map(\.severity) == [.danger, .caution, .safe])
        #expect(data.chatsByRisk.map(\.chatCount) == [2, 1, 7])
        #expect(data.findingsByKind.map(\.kind) == [.password, .apiKey, .ssn])
        #expect(data.findingsByKind.first?.chatCount == 2)
        // Dec 2023 to Apr 2024 with empty months filled in.
        #expect(data.months.count == 5)
        #expect(data.months.map(\.findings) == [0, 2, 0, 0, 2])
        // Tie between Jan and Apr: the earlier month wins.
        #expect(data.mostPrivateMonth?.month == month(2024, 1))
        #expect(data.topConversations.count == 2)
        #expect(data.topConversations.first?.id == "a")
    }

    @Test func emptyScan() {
        let data = DashboardData(report: FakeReport.make(chatCount: 0))
        #expect(data.chatsByRisk.isEmpty)
        #expect(data.months.isEmpty)
        #expect(data.mostPrivateMonth == nil)
        #expect(data.topConversations.isEmpty)
    }
}

@Suite("Recap data")
struct RecapDataTests {
    private var utc: Calendar { FakeReport.utc }

    @Test func empty() {
        let recap = RecapData(report: FakeReport.make(chatCount: 0), calendar: utc)
        #expect(recap.state == .noData)
        #expect(recap.slides == [.intro, .noData])
        #expect(recap.score == nil)
        #expect(recap.band == nil)
        #expect(recap.shareCard.score == nil)
        #expect(recap.shareCard.years == nil)
    }

    @Test func clean() {
        let recap = RecapData(report: FakeReport.make(chatCount: 12), calendar: utc)
        #expect(recap.state == .clean)
        #expect(recap.slides == [.intro, .chats, .findings, .score, .summary])
        #expect(recap.score == 100)
        #expect(recap.band == .good)
        #expect(recap.conversationCount == 12)
        #expect(recap.cleanChatCount == 12)
        #expect(recap.totalFindings == 0)
        #expect(recap.mostPrivateMonth == nil)
        #expect(recap.topChats.isEmpty)
        #expect(recap.shareCard == ShareCard(score: 100, band: .good, dangerCount: 0, cautionCount: 0,
                                             cleanChatCount: 12, conversationCount: 12, years: "2024"))
    }

    @Test func mixed() {
        let report = FakeReport.make(chatCount: 10, messageDate: FakeReport.month(2023, 11), items: [
            .init(chat: "c1", kind: .ssn, severity: .danger, masked: "***-**-1111", date: FakeReport.month(2024, 2)),
            .init(chat: "c1", kind: .ssn, severity: .danger, masked: "***-**-1111", date: FakeReport.month(2024, 2)),
            .init(chat: "c2", kind: .creditCard, severity: .danger, masked: "**** 1111", date: FakeReport.month(2024, 2)),
            .init(chat: "c3", kind: .password, severity: .caution, masked: "********", date: FakeReport.month(2024, 5)),
            .init(chat: "c4", kind: .apiKey, severity: .danger, masked: "sk-****", date: FakeReport.month(2025, 1)),
        ])
        let recap = RecapData(report: report, calendar: utc)
        #expect(recap.state == .findings)
        #expect(recap.slides == [.intro, .chats, .findings, .mostPrivateMonth, .topKinds, .topChats, .score, .nextSteps, .summary])
        #expect(recap.totalFindings == 5)
        #expect(recap.dangerCount == 4)
        #expect(recap.cautionCount == 1)
        #expect(recap.cleanChatCount == 6)
        #expect(recap.mostPrivateMonth == .init(month: FakeReport.month(2024, 2), count: 3))
        #expect(recap.topKinds.map(\.kind) == [.ssn, .apiKey, .creditCard])
        #expect(recap.kindsToFix.count == 4)
        // 3 unique reds: 100 - 30 - 2 = 68, capped at 59.
        #expect(recap.score == 59)
        #expect(recap.band == .needsAttention)

        // Top chats never show titles.
        #expect(recap.topChats.map(\.label) == ["Chat 1", "Chat 2", "Chat 3"])
        #expect(recap.topChats.map(\.redCount) == [2, 1, 1])

        // The share card has numbers and years only.
        #expect(recap.shareCard == ShareCard(score: 59, band: .needsAttention, dangerCount: 4, cautionCount: 1,
                                             cleanChatCount: 6, conversationCount: 10, years: "2023–2025"))
    }

    @Test func fromFakeExportNeverHoldsTitlesOrValues() throws {
        let summary = try ScanEngine.scan(conversationsAt: try fixture("fake-conversations.json"), calendar: utc)
        let recap = RecapData(report: summary.report, calendar: utc)
        let dump = String(describing: recap)
        for title in ["Fake tax form help", "Fake bank letter"] { #expect(!dump.contains(title)) }
        for masked in ["6789", "7890", "8901"] { #expect(!dump.contains(masked)) }
    }
}

@Suite("Detector registry")
struct DetectorRegistryTests {

    /// Issue #33: every detector the app runs must also mask chat titles,
    /// even when the core is used on its own. Fails if the two lists drift apart.
    @Test func everyAppDetectorAlsoMasksTitles() {
        func names(_ detectors: [any Detector]) -> [String] {
            detectors.map { String(describing: type(of: $0)) }.sorted()
        }
        #expect(names(DetectorRegistry.all) == names(Masker.titleBaselineDetectors))
    }
}

@Suite("Scan progress")
struct ScanProgressTests {
    @Test func countsTopLevelEntriesOnly() {
        func count(_ json: String) -> Int { ConversationCounter.count(in: Data(json.utf8)) }
        #expect(count("[]") == 0)
        #expect(count("  [ ]  ") == 0)
        #expect(count(#"[{"a":1}]"#) == 1)
        #expect(count(#"[{"a":[1,2,{"b":3}]},{"c":"x"},{}]"#) == 3)
        // Brackets, commas and escaped quotes inside strings don't count.
        #expect(count(#"[{"t":"a, b ] } [ {"}, {"t":"say \"hi\", ok"}]"#) == 2)
        #expect(count(#"{"not":"an array"}"#) == 0)
    }

    @Test func percentGoesFrom0To100AndNeverDown() throws {
        // 500 fake conversations, no real data.
        let chats = (0..<500).map { i in
            #"{"id":"c\#(i)","title":"Fake \#(i)","create_time":1709251200,"current_node":"m","mapping":{"root":{"id":"root","message":null,"parent":null,"children":["m"]},"m":{"id":"m","message":{"id":"m","author":{"role":"user"},"create_time":1709251200,"content":{"content_type":"text","parts":["fake text, with [brackets] and \"quotes\""]}},"parent":"root","children":[]}}}"#
        }
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("progress-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appendingPathComponent("conversations.json")
        try Data(("[" + chats.joined(separator: ",") + "]").utf8).write(to: file)

        var updates: [ScanProgress] = []
        let summary = try ScanEngine.scan(conversationsAt: file) { updates.append($0) }

        #expect(summary.conversationCount == 500)
        #expect(updates.first?.fraction == 0)
        #expect(updates.last?.fraction == 1)
        #expect(updates.last?.percent == 100)
        #expect(updates.last?.conversationsScanned == 500)
        #expect(updates.allSatisfy { (0...1).contains($0.fraction) && $0.totalConversations == 500 })
        // Strictly increasing percent: monotonic and throttled (at most 101 updates).
        let percents = updates.map(\.percent)
        #expect(zip(percents, percents.dropFirst()).allSatisfy { $0 < $1 })
        #expect(updates.count <= 101)
        #expect(updates.count > 50)
        // Only the final update reaches 100%.
        #expect(updates.dropLast().allSatisfy { $0.fraction < 1 })
    }

    @Test func emptyExportStillEndsAt100() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("progress-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appendingPathComponent("conversations.json")
        try Data("[]".utf8).write(to: file)
        var updates: [ScanProgress] = []
        _ = try ScanEngine.scan(conversationsAt: file) { updates.append($0) }
        #expect(updates.map(\.fraction) == [0, 1])
    }
}
