import Foundation
import Testing
@testable import AIDataOwnershipCore

// Fake data only. ZIPs are built in code with FakeZip ("stored" entries work
// on Linux; the deflate test needs Apple's Compression framework).

private let deflateOnly = ConditionTrait.enabled(if: ZipExtractor.supportsDeflate, "needs Apple's Compression framework (macOS)")

/// A temp folder for the test plus a separate temp folder for the reader,
/// so we can check that the reader leaves nothing behind.
private struct Folders {
    let root: URL
    var readerTemp: URL { root.appendingPathComponent("reader-temp") }

    init() throws { root = try makeZipTestFolder() }

    func write(_ data: Data, as name: String) throws -> URL {
        let url = root.appendingPathComponent(name)
        try data.write(to: url)
        return url
    }

    func zip(_ entries: [FakeZip.Entry], as name: String = "takeout.zip") throws -> URL {
        try FakeZip(entries).write(in: root, name: name)
    }

    /// Files the reader left in its temp folder (should always be none).
    var leftovers: [String] {
        (try? FileManager.default.contentsOfDirectory(atPath: readerTemp.path)) ?? []
    }

    func remove() { try? FileManager.default.removeItem(at: root) }
}

@Suite("Gemini export reader")
struct GeminiExportReaderTests {

    @Test func readsSingleJSONFile() throws {
        let export = try GeminiExportReader.read(try geminiFixture("gemini-activity"))
        #expect(export.conversations.count == 6)
        #expect(export.inferredConversationCount == 5)
    }

    @Test func readsZipWithLocalizedFolderAndOtherFiles() throws {
        let folders = try Folders()
        defer { folders.remove() }
        let activity = try Data(contentsOf: try geminiFixture("gemini-activity"))
        let zip = try folders.zip([
            .stored("Takeout/archive_browser.html", "<html>Fake archive browser</html>"),
            .stored("Takeout/Profile/settings.json", #"{"fakeSetting": true}"#),
            .stored("Takeout/Other/list.json", #"[{"id": "fake", "mapping": {}}]"#),
            .stored("Takeout/Meine Aktivitäten/Gemini-Apps/MeineAktivitäten.json", activity),
        ])

        let export = try GeminiExportReader.read(zip, tempDirectory: folders.readerTemp)
        #expect(export.conversations.count == 6)
        #expect(export.conversations.flatMap(\.messages).count == 12)
        #expect(folders.leftovers.isEmpty)
    }

    @Test("reads a deflated ZIP", deflateOnly)
    func readsDeflatedZip() throws {
        #if canImport(Compression)
        let folders = try Folders()
        defer { folders.remove() }
        let activity = try Data(contentsOf: try geminiFixture("gemini-activity"))
        let zip = try folders.zip([.deflated("Takeout/My Activity/Gemini Apps/MyActivity.json", activity)])
        let export = try GeminiExportReader.read(zip, tempDirectory: folders.readerTemp)
        #expect(export.conversations.count == 6)
        #expect(folders.leftovers.isEmpty)
        #endif
    }

    @Test func multiPartExportIsMergedWithoutRepeats() throws {
        let folders = try Folders()
        defer { folders.remove() }
        let part1 = try folders.zip([.stored("Takeout/My Activity/Gemini Apps/MyActivity.json",
                                             try Data(contentsOf: try geminiFixture("gemini-activity")))],
                                    as: "takeout-001.zip")
        let part2 = try geminiFixture("gemini-part-2")

        let export = try GeminiExportReader.read([part1, part2], tempDirectory: folders.readerTemp)
        // Part 2 repeats "What about rain?" (same time + title) and adds one new record.
        #expect(export.duplicateRecordCount == 1)
        #expect(export.conversations.count == 7)
        #expect(export.conversations[0].messages.count == 4)
        #expect(export.conversations.contains { $0.title == "A fake question from part two" })
        #expect(export.conversations[6].createdAt == nil) // the undated chat stays last

        // Reading the same file twice counts every record of the second copy as a repeat.
        let twice = try GeminiExportReader.read([part2, part2])
        #expect(twice.duplicateRecordCount == 2)
        #expect(twice.conversations.count == 2)
    }

    @Test func htmlExportGivesClearError() throws {
        let folders = try Folders()
        defer { folders.remove() }
        let html = try folders.write(Data("\u{FEFF}\n  <!DOCTYPE html><html><body>Gemini Apps fake</body></html>".utf8), as: "MyActivity.html")
        #expect(throws: GeminiExportError.htmlExportNotSupported) { try GeminiExportReader.read(html) }

        let zip = try folders.zip([
            .stored("Takeout/archive_browser.html", "<html>Fake archive browser</html>"),
            .stored("Takeout/My Activity/Gemini Apps/MyActivity.html", "<html><body>Gemini Apps fake</body></html>"),
        ])
        #expect(throws: GeminiExportError.htmlExportNotSupported) {
            try GeminiExportReader.read(zip, tempDirectory: folders.readerTemp)
        }
        #expect(folders.leftovers.isEmpty)
        #expect(GeminiExportError.htmlExportNotSupported.description.contains("JSON"))
        #expect(GeminiExportError.htmlExportNotSupported.description.contains("Multiple formats"))
    }

    @Test func tgzGivesClearError() throws {
        let folders = try Folders()
        defer { folders.remove() }
        let tgz = try folders.write(Data([0x1F, 0x8B, 0x08, 0x00, 0x00, 0x00, 0x00, 0x00]), as: "takeout.tgz")
        #expect(throws: GeminiExportError.tgzNotSupported) { try GeminiExportReader.read(tgz) }
        #expect(GeminiExportError.tgzNotSupported.description.contains(".zip"))
    }

    @Test func zipWithoutActivityFileGivesClearError() throws {
        let folders = try Folders()
        defer { folders.remove() }
        let zip = try folders.zip([
            .stored("Takeout/archive_browser.html", "<html>Fake archive browser</html>"),
            .stored("Takeout/Profile/settings.json", #"{"fakeSetting": true}"#),
        ])
        #expect(throws: GeminiExportError.noActivityFile) {
            try GeminiExportReader.read(zip, tempDirectory: folders.readerTemp)
        }
        #expect(folders.leftovers.isEmpty)
    }

    @Test func brokenJSONInsideZipThrowsAndCleansUp() throws {
        let folders = try Folders()
        defer { folders.remove() }
        let zip = try folders.zip([.stored("Takeout/My Activity/Gemini Apps/MyActivity.json", #"[{"header": "Gemini Apps", "ti"#)])
        #expect(throws: GeminiExportError.invalidJSON) {
            try GeminiExportReader.read(zip, tempDirectory: folders.readerTemp)
        }
        #expect(folders.leftovers.isEmpty)
    }

    @Test func emptyAndOddFilesDoNotCrash() throws {
        let folders = try Folders()
        defer { folders.remove() }
        let empty = try folders.write(Data(), as: "empty.json")
        #expect(throws: GeminiExportError.invalidJSON) { try GeminiExportReader.read(empty) }
        let pk = try folders.write(Data("PK\u{3}\u{4}not really a zip".utf8), as: "fake.zip")
        #expect(throws: ZipError.self) { try GeminiExportReader.read(pk, tempDirectory: folders.readerTemp) }
        #expect(try GeminiExportReader.read([]).conversations.isEmpty)
    }

    @Test func fileKindIsDetectedFromTheFirstBytes() {
        #expect(GeminiExportReader.kind(ofHead: Data([0x50, 0x4B, 3, 4])) == .zip)
        #expect(GeminiExportReader.kind(ofHead: Data([0x1F, 0x8B])) == .gzip)
        #expect(GeminiExportReader.kind(ofHead: Data(" \n<html>".utf8)) == .html)
        #expect(GeminiExportReader.kind(ofHead: Data("[]".utf8)) == .other)
        #expect(GeminiExportReader.kind(ofHead: Data()) == .other)
    }

    // MARK: Report

    @Test func scanGivesReportWithGeminiSource() throws {
        let report = try AIDataOwnershipCore.scanGeminiExport([try geminiFixture("gemini-activity")])
        #expect(report.source == "gemini")
        #expect(report.conversationCount == 6)
        #expect(report.messageCount == 12)
        #expect(report.userMessageCount == 8)
        #expect(report.firstMessageDate != nil)
        #expect(report.months.map(\.month) == ["2026-01"])
    }

    @Test func fakeSSNInPromptAndReplyIsFoundAndMasked() throws {
        let folders = try Folders()
        defer { folders.remove() }
        let data = try geminiJSON([geminiRecord(
            "Prompted My SSN is 123-45-6789, is that safe to share?",
            time: "2026-01-05T10:00:00Z",
            reply: "<p>Never share your SSN <b>123-45-6789</b> in a chat.</p>"
        )])
        let file = try folders.write(data, as: "MyActivity.json")

        let report = try AIDataOwnershipCore.scanGeminiExport([file], includeAssistantMessages: true)
        #expect(report.findings.map(\.role) == [.user, .assistant])
        #expect(report.findings.allSatisfy { $0.kind == .ssn && $0.maskedValue == "***-**-6789" })
        // The full number is nowhere in the report, not even in the chat title.
        let encoded = String(decoding: try JSONEncoder().encode(report), as: UTF8.self)
        #expect(!encoded.contains("123-45-6789"))
        #expect(report.findings[0].conversationTitle.contains("***-**-6789"))

        // By default only the user's own messages are scanned.
        let userOnly = try AIDataOwnershipCore.scanGeminiExport([file])
        #expect(userOnly.findings.map(\.role) == [.user])
    }
}
