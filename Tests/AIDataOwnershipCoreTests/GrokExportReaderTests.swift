import Foundation
import Testing
@testable import AIDataOwnershipCore

// Fake Grok exports as ZIPs (built with FakeZip, "stored", so they run on
// Linux too), unzipped folders, and bare JSON files. Fake data only.

private let deflateOnly = ConditionTrait.enabled(if: ZipExtractor.supportsDeflate, "needs Apple's Compression framework (macOS)")

/// The profile/billing files hold account data in a real export. Ours are fake
/// and not even valid JSON, so a test fails if the reader ever parses them.
private let fakeAccountFile = #"{ "email": "alex@example.invalid", "note": "SSN 123-45-6789" BROKEN"#

private let exportFolder = "ttl/30d/export_data/0000-fake-uuid"

private func backendText() throws -> String {
    try String(contentsOf: grokFixture(), encoding: .utf8)
}

/// A realistic fake ZIP: the chats file, account files, assets, and macOS junk.
private func fullExportEntries() throws -> [FakeZip.Entry] {
    [
        .stored("\(exportFolder)/", ""),
        .stored("\(exportFolder)/prod-grok-backend.json", try backendText()),
        .stored("\(exportFolder)/prod-mc-auth-mgmt-api.json", fakeAccountFile),
        .stored("\(exportFolder)/prod-mc-billing.json", fakeAccountFile),
        .stored("\(exportFolder)/prod-mc-asset-server/1111/content", "fake binary asset"), // no extension
        .stored("\(exportFolder)/prod-mc-asset-server/2222/picture.png", "fake png"),
        .stored("\(exportFolder)/prod-mc-asset-server/3333/paper.pdf", "fake pdf"),
        .stored("__MACOSX/\(exportFolder)/._prod-grok-backend.json", "junk"),
        .stored("__MACOSX/\(exportFolder)/._picture.png", "junk"),
        .stored("__MACOSX/\(exportFolder)/stray.png", "junk"),
    ]
}

@Suite("Grok export reader (ZIP, folder, file)")
struct GrokExportReaderTests {

    // MARK: Inputs

    @Test func bareJSONFileWithAnyName() throws {
        let temp = try makeZipTestFolder()
        defer { try? FileManager.default.removeItem(at: temp) }
        let renamed = temp.appendingPathComponent("my-grok-chats.txt")
        try Data(contentsOf: grokFixture()).write(to: renamed)

        for url in [try grokFixture(), renamed] {
            let export = try GrokExportReader.read(url, tempDirectory: temp.appendingPathComponent("out"))
            #expect(export.conversations.map(\.id) == ["g-0001", "g-0002"])
            #expect(export.assetFileCount == 0)
        }
    }

    @Test func zipWithVaryingFolderAssetsAndAccountFiles() throws {
        let temp = try makeZipTestFolder()
        defer { try? FileManager.default.removeItem(at: temp) }
        let zip = try FakeZip(try fullExportEntries()).write(in: temp)
        let out = temp.appendingPathComponent("out")

        let export = try GrokExportReader.read(zip, tempDirectory: out)

        #expect(export.conversations.map(\.id) == ["g-0001", "g-0002"])
        #expect(export.conversations.map(\.messages.count) == [4, 3])
        #expect(export.thinkingTraceCount == 1)
        #expect(export.skippedFieldCount == 3)
        // content, picture.png, paper.pdf; not the JSON files and not __MACOSX.
        #expect(export.assetFileCount == 3)
        // The temp file is gone afterwards.
        #expect(filesIn(out).isEmpty)
    }

    @Test func unzippedFolder() throws {
        let temp = try makeZipTestFolder()
        defer { try? FileManager.default.removeItem(at: temp) }
        let root = temp.appendingPathComponent("grok-export")
        for entry in try fullExportEntries() where !entry.path.hasSuffix("/") {
            let url = root.appendingPathComponent(entry.path)
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try entry.storedBytes.write(to: url)
        }
        try Data("hidden".utf8).write(to: root.appendingPathComponent(".DS_Store"))

        let export = try GrokExportReader.read(root)
        #expect(export.conversations.map(\.id) == ["g-0001", "g-0002"])
        #expect(export.assetFileCount == 3)
    }

    @Test func duplicateFoldersReadOnlyTheTopMostCopy() throws {
        let temp = try makeZipTestFolder()
        defer { try? FileManager.default.removeItem(at: temp) }
        // The deeper copy is broken: reading it would throw.
        let zip = try FakeZip([
            .stored("\(exportFolder)/backup/prod-grok-backend.json", "{ broken"),
            .stored("\(exportFolder)/prod-grok-backend.json", try backendText()),
            .stored("other/ttl/30d/export_data/0000-fake-uuid/prod-grok-backend.json", "{ broken"),
        ]).write(in: temp)

        let export = try GrokExportReader.read(zip, tempDirectory: temp.appendingPathComponent("out"))
        #expect(export.conversations.count == 2)
    }

    @Test func fileNameMatchIgnoresLetterCase() throws {
        let temp = try makeZipTestFolder()
        defer { try? FileManager.default.removeItem(at: temp) }
        let zip = try FakeZip([.stored("x/Prod-Grok-Backend.JSON", try backendText())]).write(in: temp)
        #expect(try GrokExportReader.read(zip, tempDirectory: temp.appendingPathComponent("out")).conversations.count == 2)
    }

    // MARK: Errors

    @Test func zipWithoutTheChatsFile() throws {
        let temp = try makeZipTestFolder()
        defer { try? FileManager.default.removeItem(at: temp) }
        let zip = try FakeZip([
            .stored("\(exportFolder)/prod-mc-auth-mgmt-api.json", fakeAccountFile),
            .stored("\(exportFolder)/prod-mc-billing.json", fakeAccountFile),
            .stored("__MACOSX/\(exportFolder)/prod-grok-backend.json", try backendText()),
        ]).write(in: temp)
        #expect(throws: GrokExportError.conversationFileNotFound) {
            try GrokExportReader.read(zip, tempDirectory: temp.appendingPathComponent("out"))
        }
    }

    @Test func folderWithoutTheChatsFile() throws {
        let temp = try makeZipTestFolder()
        defer { try? FileManager.default.removeItem(at: temp) }
        let root = temp.appendingPathComponent("empty-export")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        #expect(throws: GrokExportError.conversationFileNotFound) { try GrokExportReader.read(root) }

        try Data(fakeAccountFile.utf8).write(to: root.appendingPathComponent("prod-mc-billing.json"))
        #expect(throws: GrokExportError.conversationFileNotFound) { try GrokExportReader.read(root) }
    }

    /// A path with nothing behind it gives a clear Grok error, not a raw
    /// Foundation error (review feedback on #45).
    @Test func missingFileOrFolderGivesFileNotFound() throws {
        let temp = try makeZipTestFolder()
        defer { try? FileManager.default.removeItem(at: temp) }
        let missingFile = temp.appendingPathComponent("gone/prod-grok-backend.json")
        let missingZip = temp.appendingPathComponent("gone.zip")
        let missingFolder = temp.appendingPathComponent("gone-folder", isDirectory: true)

        for url in [missingFile, missingZip, missingFolder] {
            #expect(throws: GrokExportError.fileNotFound) { try GrokExportReader.read(url) }
        }
        #expect(throws: GrokExportError.fileNotFound) { try GrokExportParser.parse(contentsOf: missingFile) }
        #expect(throws: GrokExportError.fileNotFound) {
            try AIDataOwnershipCore.scanGrokExport(contentsOf: missingZip, tempDirectory: temp.appendingPathComponent("out"))
        }
    }

    @Test func symlinkInFolderIsNotFollowed() throws {
        let temp = try makeZipTestFolder()
        defer { try? FileManager.default.removeItem(at: temp) }
        let root = temp.appendingPathComponent("export")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        // A link inside the folder that points at a file outside it.
        try FileManager.default.createSymbolicLink(at: root.appendingPathComponent("prod-grok-backend.json"),
                                                   withDestinationURL: try grokFixture())
        #expect(throws: GrokExportError.conversationFileNotFound) { try GrokExportReader.read(root) }
    }

    @Test(arguments: ["../prod-grok-backend.json", "/tmp/prod-grok-backend.json", "a/../../prod-grok-backend.json"])
    func zipSlipPathsAreSkipped(path: String) throws {
        let temp = try makeZipTestFolder()
        defer { try? FileManager.default.removeItem(at: temp) }
        let zip = try FakeZip([.stored(path, try backendText())]).write(in: temp)
        let out = temp.appendingPathComponent("out")
        #expect(throws: GrokExportError.conversationFileNotFound) { try GrokExportReader.read(zip, tempDirectory: out) }
        #expect(filesIn(out).isEmpty)
    }

    @Test func zipBombIsRejected() throws {
        let temp = try makeZipTestFolder()
        defer { try? FileManager.default.removeItem(at: temp) }
        // Claims 100 MB from 10 bytes: far above the 1100:1 limit.
        let zip = try FakeZip([
            .deflateRaw("\(exportFolder)/prod-grok-backend.json", compressed: Data(count: 10), uncompressedSize: 100_000_000),
        ]).write(in: temp)
        let out = temp.appendingPathComponent("out")
        #expect(throws: ZipError.compressionRatioTooHigh) { try GrokExportReader.read(zip, tempDirectory: out) }
        #expect(filesIn(out).isEmpty)
    }

    @Test func truncatedZipFailsCleanly() throws {
        let temp = try makeZipTestFolder()
        defer { try? FileManager.default.removeItem(at: temp) }
        let full = FakeZip(try fullExportEntries()).data()
        for cut in [4, 30, full.count / 2, full.count - 10] {
            let url = temp.appendingPathComponent("cut-\(cut).zip")
            try full.prefix(cut).write(to: url)
            #expect(throws: (any Error).self) {
                try GrokExportReader.read(url, tempDirectory: temp.appendingPathComponent("out"))
            }
        }
        #expect(filesIn(temp.appendingPathComponent("out")).isEmpty)
    }

    @Test func notAZipAndNotJSON() throws {
        let temp = try makeZipTestFolder()
        defer { try? FileManager.default.removeItem(at: temp) }
        let cases: [(String, Data)] = [
            ("empty.json", Data()),
            ("random.bin", Data([0x00, 0xFF, 0x13, 0x37])),
            ("page.html", Data("<html>fake</html>".utf8)),
        ]
        for (name, data) in cases {
            let url = temp.appendingPathComponent(name)
            try data.write(to: url)
            #expect(throws: GrokExportError.invalidJSON) { try GrokExportReader.read(url) }
        }
        // A JSON file of another export (a Claude-style list).
        let claude = temp.appendingPathComponent("conversations.json")
        try Data("[]".utf8).write(to: claude)
        #expect(throws: GrokExportError.notAGrokExport) { try GrokExportReader.read(claude) }
    }

    @Test func zipWithBrokenChatsFile() throws {
        let temp = try makeZipTestFolder()
        defer { try? FileManager.default.removeItem(at: temp) }
        let text = try backendText()
        let zip = try FakeZip([.stored("prod-grok-backend.json", String(text.prefix(text.count / 2)))]).write(in: temp)
        let out = temp.appendingPathComponent("out")
        #expect(throws: GrokExportError.invalidJSON) { try GrokExportReader.read(zip, tempDirectory: out) }
        #expect(filesIn(out).isEmpty)
    }

    // MARK: Report

    @Test func reportFromZipSaysGrok() throws {
        let temp = try makeZipTestFolder()
        defer { try? FileManager.default.removeItem(at: temp) }
        let zip = try FakeZip(try fullExportEntries()).write(in: temp)

        let report = try AIDataOwnershipCore.scanGrokExport(contentsOf: zip, includeAssistantMessages: true,
                                                            tempDirectory: temp.appendingPathComponent("out"))
        #expect(report.source == "grok")
        #expect(report.conversationCount == 2)
        #expect(report.findings.filter { $0.kind == .ssn }.map(\.messageId) == ["r-5", "r-6"])
        // The fake SSN in the (never read) account files is not in the report.
        #expect(report.findings.filter { $0.kind == .ssn }.count == 2)
    }

    @Test(deflateOnly)
    func deflatedZip() throws {
        #if canImport(Compression)
        let temp = try makeZipTestFolder()
        defer { try? FileManager.default.removeItem(at: temp) }
        let zip = try FakeZip([
            .deflated("\(exportFolder)/prod-grok-backend.json", Data(try backendText().utf8)),
        ]).write(in: temp)
        #expect(try GrokExportReader.read(zip, tempDirectory: temp.appendingPathComponent("out")).conversations.count == 2)
        #endif
    }

    // MARK: Picking files

    @Test func assetAndFileNameRules() {
        #expect(GrokExportReader.isConversationFile("prod-grok-backend.json"))
        #expect(!GrokExportReader.isConversationFile("prod-grok-backend.json.bak"))
        #expect(!GrokExportReader.isConversationFile("prod-mc-billing.json"))
        #expect(GrokExportReader.isAsset("content"))
        #expect(GrokExportReader.isAsset("photo.JPG"))
        #expect(!GrokExportReader.isAsset("data.JSON"))
        #expect(!GrokExportReader.isAsset(".DS_Store"))
        #expect(GrokExportReader.isMacMetadata("__MACOSX/a/b.json"))
        #expect(GrokExportReader.isMacMetadata("x/__MACOSX/b.json"))
        #expect(!GrokExportReader.isMacMetadata("x/MACOSX/b.json"))
    }
}
