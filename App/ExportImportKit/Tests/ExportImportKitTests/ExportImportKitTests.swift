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

@Suite("ZIP extractor")
struct ZipExtractorTests {

    @Test("unpacks conversations.json from a sub-folder", arguments: ["fake-export.zip", "fake-export-stored.zip"])
    func extractsConversations(zipName: String) throws {
        let temp = try makeTempFolder()
        defer { try? FileManager.default.removeItem(at: temp) }
        let out = temp.appendingPathComponent("out.json")

        let written = try ZipExtractor.extract(fileNamed: "conversations.json", from: try fixture(zipName), to: out)

        let expected = try Data(contentsOf: try fixture("fake-conversations.json"))
        #expect(written == UInt64(expected.count))
        #expect(try Data(contentsOf: out) == expected)
    }

    @Test func listsEntries() throws {
        let paths = try ZipExtractor.entryPaths(in: try fixture("fake-export.zip"))
        #expect(paths.contains("fake-export/conversations.json"))
        #expect(paths.contains("fake-export/chat.html"))
    }

    @Test func missingEntry() throws {
        let temp = try makeTempFolder()
        defer { try? FileManager.default.removeItem(at: temp) }
        #expect(throws: ZipError.entryNotFound) {
            try ZipExtractor.extract(
                fileNamed: "conversations.json",
                from: try fixture("fake-export-no-conversations.zip"),
                to: temp.appendingPathComponent("out.json")
            )
        }
    }

    @Test func notAZip() throws {
        #expect(throws: ZipError.notAZip) {
            _ = try ZipExtractor.entryPaths(in: try fixture("fake-conversations.json"))
        }
    }

    @Test func refusesTooLarge() throws {
        let temp = try makeTempFolder()
        defer { try? FileManager.default.removeItem(at: temp) }
        #expect(throws: ZipError.tooLarge) {
            try ZipExtractor.extract(
                fileNamed: "conversations.json", from: try fixture("fake-export.zip"),
                to: temp.appendingPathComponent("out.json"), maxUncompressedBytes: 100
            )
        }
    }

    @Test func detectsDamagedData() throws {
        let temp = try makeTempFolder()
        defer { try? FileManager.default.removeItem(at: temp) }
        // Flip one byte inside the stored file data: the checksum must catch it.
        var bytes = try Data(contentsOf: try fixture("fake-export-stored.zip"))
        let marker = Data("Fake pasta recipe".utf8)
        let position = try #require(bytes.range(of: marker)).lowerBound
        bytes[position] ^= 0xFF
        let damaged = temp.appendingPathComponent("damaged.zip")
        try bytes.write(to: damaged)

        #expect(throws: ZipError.corrupted) {
            try ZipExtractor.extract(fileNamed: "conversations.json", from: damaged, to: temp.appendingPathComponent("out.json"))
        }
    }

    /// A multi-megabyte file crosses many 1 MB read/write chunks.
    @Test func bigFileAcrossChunks() throws {
        let temp = try makeTempFolder()
        defer { try? FileManager.default.removeItem(at: temp) }
        var generator = SystemRandomNumberGenerator()
        // Half random (doesn't compress), half repeated text (compresses a lot).
        let random = Data((0..<(3 << 20)).map { _ in UInt8.random(in: 0...255, using: &generator) })
        let repeated = Data(String(repeating: "fake chat line\n", count: 300_000).utf8)
        let original = random + repeated
        let source = temp.appendingPathComponent("conversations.json")
        try original.write(to: source)

        let zip = temp.appendingPathComponent("big.zip")
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/zip")
        process.currentDirectoryURL = temp
        process.arguments = ["-q", zip.path, "conversations.json"]
        try process.run()
        process.waitUntilExit()
        #expect(process.terminationStatus == 0)

        let out = temp.appendingPathComponent("out.json")
        try ZipExtractor.extract(fileNamed: "conversations.json", from: zip, to: out)
        #expect(try Data(contentsOf: out) == original)
    }
}

@Suite("Import and scan, end to end")
struct ImportAndScanTests {

    @Test(arguments: ["fake-export.zip", "fake-export-stored.zip", "fake-conversations.json"])
    func importsAndScans(fileName: String) throws {
        let temp = try makeTempFolder()
        defer { try? FileManager.default.removeItem(at: temp) }

        let imported = try ExportImporter.importExport(from: try fixture(fileName), tempRoot: temp)
        let summary = try ScanEngine.scan(conversationsAt: imported.conversationsURL)
        imported.delete()

        #expect(!FileManager.default.fileExists(atPath: imported.conversationsURL.path))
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

@Suite("Dashboard data")
struct DashboardDataTests {
    private var utc: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        return calendar
    }

    private func month(_ year: Int, _ month: Int) -> Date {
        utc.date(from: DateComponents(year: year, month: month, day: 1))!
    }

    @Test func fromFakeExport() throws {
        let summary = try ScanEngine.scan(conversationsAt: try fixture("fake-conversations.json"), calendar: utc)
        #expect(summary.userMessagesByMonth == [month(2024, 3): 1, month(2024, 4): 1, month(2024, 5): 2])

        let data = DashboardData(summary: summary, calendar: utc)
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
        func finding(_ id: Int, chat: String, kind: FindingKind, severity: Severity, monthOf date: Date) -> ScanFinding {
            ScanFinding(id: id, kind: kind, severity: severity, maskedValue: "****1234",
                        conversationId: chat, conversationTitle: "Fake \(chat)", date: date)
        }
        let findings = [
            finding(0, chat: "a", kind: .password, severity: .caution, monthOf: month(2024, 1)),
            finding(1, chat: "a", kind: .ssn, severity: .danger, monthOf: month(2024, 1)),
            finding(2, chat: "b", kind: .password, severity: .caution, monthOf: month(2024, 4)),
            finding(3, chat: "c", kind: .apiKey, severity: .danger, monthOf: month(2024, 4)),
        ]
        let summary = ScanSummary(conversationCount: 10, userMessageCount: 50, firstDate: nil, lastDate: nil,
                                  findings: findings, userMessagesByMonth: [month(2023, 12): 5])
        let data = DashboardData(summary: summary, calendar: utc, topLimit: 2)

        // Chat "a" counts once, as danger.
        #expect(data.chatsByRisk.map(\.severity) == [.danger, .caution, .safe])
        #expect(data.chatsByRisk.map(\.chatCount) == [2, 1, 7])
        #expect(data.findingsByKind.map(\.kind) == [.password, .apiKey, .ssn])
        // Dec 2023 to Apr 2024 with empty months filled in.
        #expect(data.months.count == 5)
        #expect(data.months.map(\.findings) == [0, 2, 0, 0, 2])
        // Tie between Jan and Apr: the earlier month wins.
        #expect(data.mostPrivateMonth?.month == month(2024, 1))
        #expect(data.topConversations.count == 2)
        #expect(data.topConversations.first?.id == "a")
    }

    @Test func emptyScan() {
        let data = DashboardData(summary: ScanSummary(conversationCount: 0, userMessageCount: 0, firstDate: nil, lastDate: nil, findings: []))
        #expect(data.chatsByRisk.isEmpty)
        #expect(data.months.isEmpty)
        #expect(data.mostPrivateMonth == nil)
        #expect(data.topConversations.isEmpty)
    }
}
