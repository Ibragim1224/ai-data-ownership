import Foundation
import Testing
@testable import AIDataOwnershipCore

// All ZIPs here are fake: the fixtures in Fixtures/ or built in code with FakeZip.
// Deflate needs Apple's Compression framework, so tests marked
// `.enabled(if: ZipExtractor.supportsDeflate)` run on macOS CI only.

private func fixture(_ name: String) throws -> URL {
    try #require(Bundle.module.url(forResource: name, withExtension: nil, subdirectory: "Fixtures"))
}

private let deflateOnly = ConditionTrait.enabled(if: ZipExtractor.supportsDeflate, "needs Apple's Compression framework (macOS)")
private let linuxOnly = ConditionTrait.enabled(if: !ZipExtractor.supportsDeflate, "checks the Linux fallback")

private let fakeChats = #"[{"id":"fake-1","title":"Fake chat","mapping":{}}]"#

// MARK: - The low-level reader (moved from the app's ExportImportKit)

@Suite("ZIP extractor")
struct ZipExtractorTests {

    @Test("unpacks conversations.json from a sub-folder (stored)")
    func extractsStored() throws {
        try extractsConversations(zipName: "fake-export-stored.zip")
    }

    @Test("unpacks conversations.json from a sub-folder (deflate)", deflateOnly)
    func extractsDeflate() throws {
        try extractsConversations(zipName: "fake-export.zip")
    }

    private func extractsConversations(zipName: String) throws {
        let temp = try makeZipTestFolder()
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
        let temp = try makeZipTestFolder()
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
        let temp = try makeZipTestFolder()
        defer { try? FileManager.default.removeItem(at: temp) }
        #expect(throws: ZipError.tooLarge) {
            try ZipExtractor.extract(
                fileNamed: "conversations.json", from: try fixture("fake-export-stored.zip"),
                to: temp.appendingPathComponent("out.json"), limits: ZipLimits(maxEntryBytes: 100)
            )
        }
        #expect(filesIn(temp).isEmpty)
    }

    @Test func detectsDamagedData() throws {
        let temp = try makeZipTestFolder()
        defer { try? FileManager.default.removeItem(at: temp) }
        // Flip one byte inside the stored file data: the checksum must catch it.
        var bytes = try Data(contentsOf: try fixture("fake-export-stored.zip"))
        let marker = Data("Fake pasta recipe".utf8)
        let position = try #require(bytes.range(of: marker)).lowerBound
        bytes[position] ^= 0xFF
        let damaged = temp.appendingPathComponent("damaged.zip")
        try bytes.write(to: damaged)

        #expect(throws: ZipError.badChecksum) {
            try ZipExtractor.extract(fileNamed: "conversations.json", from: damaged, to: temp.appendingPathComponent("out.json"))
        }
        // The half-written file is gone.
        #expect(filesIn(temp) == ["damaged.zip"])
    }

    /// A multi-megabyte file crosses many 1 MB read/write chunks.
    @Test func bigStoredFileAcrossChunks() throws {
        try bigFileAcrossChunks(deflate: false)
    }

    @Test(deflateOnly)
    func bigDeflatedFileAcrossChunks() throws {
        try bigFileAcrossChunks(deflate: true)
    }

    private func bigFileAcrossChunks(deflate: Bool) throws {
        let temp = try makeZipTestFolder()
        defer { try? FileManager.default.removeItem(at: temp) }
        var generator = SystemRandomNumberGenerator()
        // Half random (doesn't compress), half repeated text (compresses a lot).
        let random = Data((0..<(3 << 20)).map { _ in UInt8.random(in: 0...255, using: &generator) })
        let repeated = Data(String(repeating: "fake chat line\n", count: 300_000).utf8)
        let original = random + repeated
        #if canImport(Compression)
        let entry: FakeZip.Entry = deflate ? .deflated("conversations.json", original) : .stored("conversations.json", original)
        #else
        let entry: FakeZip.Entry = .stored("conversations.json", original)
        #endif
        let zip = try FakeZip([entry]).write(in: temp)

        let out = temp.appendingPathComponent("out.json")
        try ZipExtractor.extract(fileNamed: "conversations.json", from: zip, to: out)
        #expect(try Data(contentsOf: out) == original)
    }

    @Test("path checks", arguments: [
        ("conversations.json", true),
        ("export/conversations.json", true),
        ("dots..in..name/conversations.json", true),
        ("../conversations.json", false),
        ("a/../../conversations.json", false),
        ("a\\..\\conversations.json", false),
        ("/etc/conversations.json", false),
        ("\\server\\conversations.json", false),
        ("C:\\Users\\conversations.json", false),
        ("C:/conversations.json", false),
        ("", false),
    ])
    func pathChecks(path: String, safe: Bool) {
        let entry = ZipExtractor.Entry(path: path, method: 0, flags: 0, crc32: 0, compressedSize: 0,
                                       uncompressedSize: 0, localHeaderOffset: 0, isSymlink: false)
        #expect(entry.hasSafePath == safe)
    }
}

// MARK: - The export reader (ChatGPT conversation files only)

@Suite("Export ZIP reader")
struct ExportZipReaderTests {

    @Test func normalExport() throws {
        let temp = try makeZipTestFolder()
        defer { try? FileManager.default.removeItem(at: temp) }
        let zip = try FakeZip([
            .stored("export/", ""),
            .stored("export/chat.html", "<html>fake</html>"),
            .stored("export/conversations.json", fakeChats),
            .stored("export/image.png", "fake image bytes"),
        ]).write(in: temp)
        let out = temp.appendingPathComponent("out")

        let urls = try ExportZipReader.extractConversationFiles(from: zip, to: out)

        #expect(urls.count == 1)
        #expect(try String(contentsOf: urls[0], encoding: .utf8) == fakeChats)
        // Our own UUID name in our own folder, never the entry's path.
        #expect(UUID(uuidString: urls[0].deletingPathExtension().lastPathComponent) != nil)
        // Only the conversation file was unpacked, and it is in our folder.
        #expect(filesIn(out) == [urls[0].lastPathComponent])
        // The parser can read it.
        #expect(try ChatGPTExportParser.parse(contentsOf: urls[0]).map(\.title) == ["Fake chat"])
    }

    @Test func fixtureExport() throws {
        let temp = try makeZipTestFolder()
        defer { try? FileManager.default.removeItem(at: temp) }
        let urls = try ExportZipReader.extractConversationFiles(from: try fixture("fake-export-stored.zip"), to: temp)
        #expect(urls.count == 1)
        #expect(try Data(contentsOf: urls[0]) == Data(contentsOf: try fixture("fake-conversations.json")))
    }

    @Test func severalNumberedFiles() throws {
        let temp = try makeZipTestFolder()
        defer { try? FileManager.default.removeItem(at: temp) }
        let zip = try FakeZip([
            .stored("conversations-002.json", "[2]"),
            .stored("conversations-000.json", "[0]"),
            .stored("chat.html", "fake"),
            .stored("conversations-001.json", "[1]"),
            .stored("conversations-10.json", "[10]"),
            // Not conversation files:
            .stored("conversations-abc.json", "[x]"),
            .stored("conversations-.json", "[x]"),
            .stored("my-conversations.json", "[x]"),
            .stored("conversations.json.bak", "[x]"),
            // A deeper copy is ignored, so chats are not read twice.
            .stored("backup/conversations.json", "[old]"),
        ]).write(in: temp)
        let out = temp.appendingPathComponent("out")

        let urls = try ExportZipReader.extractConversationFiles(from: zip, to: out)

        #expect(try urls.map { try String(contentsOf: $0, encoding: .utf8) } == ["[0]", "[1]", "[2]", "[10]"])
        #expect(filesIn(out).count == 4)
    }

    @Test func plainFileComesBeforeNumberedFiles() throws {
        let temp = try makeZipTestFolder()
        defer { try? FileManager.default.removeItem(at: temp) }
        let zip = try FakeZip([
            .stored("e/conversations-000.json", "[0]"),
            .stored("e/conversations.json", "[main]"),
        ]).write(in: temp)
        let urls = try ExportZipReader.extractConversationFiles(from: zip, to: temp.appendingPathComponent("out"))
        #expect(try urls.map { try String(contentsOf: $0, encoding: .utf8) } == ["[main]", "[0]"])
    }

    @Test(arguments: ["../conversations.json", "../../tmp/conversations.json", "/tmp/conversations.json",
                      "a/../../conversations.json", "C:\\conversations.json"])
    func zipSlipNamesAreSkipped(path: String) throws {
        let temp = try makeZipTestFolder()
        defer { try? FileManager.default.removeItem(at: temp) }
        let out = temp.appendingPathComponent("a/b/out")
        let zip = try FakeZip([.stored(path, "[\"evil\"]")]).write(in: temp)

        #expect(throws: ZipError.entryNotFound) {
            _ = try ExportZipReader.extractConversationFiles(from: zip, to: out)
        }
        // Nothing was written: not in the temp folder, not in the folders above it.
        #expect(filesIn(temp) == ["export.zip"])
        #expect(!FileManager.default.fileExists(atPath: temp.appendingPathComponent("a").path))
    }

    @Test func zipSlipNextToAGoodFile() throws {
        let temp = try makeZipTestFolder()
        defer { try? FileManager.default.removeItem(at: temp) }
        let out = temp.appendingPathComponent("out")
        let zip = try FakeZip([
            .stored("../conversations.json", "[\"evil\"]"),
            .stored("ok/conversations.json", fakeChats),
        ]).write(in: temp)

        let urls = try ExportZipReader.extractConversationFiles(from: zip, to: out)

        #expect(try urls.map { try String(contentsOf: $0, encoding: .utf8) } == [fakeChats])
        #expect(filesIn(temp) == ["export.zip", "out"])
    }

    @Test func symlinksAreSkipped() throws {
        let temp = try makeZipTestFolder()
        defer { try? FileManager.default.removeItem(at: temp) }
        var link = FakeZip.Entry.stored("conversations.json", "/etc/passwd")
        link.isSymlink = true
        let zip = try FakeZip([link]).write(in: temp)

        #expect(throws: ZipError.entryNotFound) {
            _ = try ExportZipReader.extractConversationFiles(from: zip, to: temp.appendingPathComponent("out"))
        }
        #expect(filesIn(temp.appendingPathComponent("out")).isEmpty)
    }

    @Test func missingConversationsFile() throws {
        let temp = try makeZipTestFolder()
        defer { try? FileManager.default.removeItem(at: temp) }
        let zip = try FakeZip([.stored("chat.html", "fake"), .stored("user.json", "{}")]).write(in: temp)
        #expect(throws: ZipError.entryNotFound) {
            _ = try ExportZipReader.extractConversationFiles(from: zip, to: temp.appendingPathComponent("out"))
        }
        #expect(throws: ZipError.entryNotFound) {
            _ = try ExportZipReader.extractConversationFiles(
                from: try fixture("fake-export-no-conversations.zip"), to: temp.appendingPathComponent("out"))
        }
        #expect(filesIn(temp.appendingPathComponent("out")).isEmpty)
    }

    @Test(arguments: [Data(), Data("[]".utf8), Data("PK not really a zip".utf8), Data(repeating: 0, count: 70_000)])
    func notAZip(bytes: Data) throws {
        let temp = try makeZipTestFolder()
        defer { try? FileManager.default.removeItem(at: temp) }
        let file = temp.appendingPathComponent("export.zip")
        try bytes.write(to: file)
        #expect(throws: ZipError.notAZip) {
            _ = try ExportZipReader.extractConversationFiles(from: file, to: temp.appendingPathComponent("out"))
        }
    }

    @Test func missingZipFile() throws {
        let temp = try makeZipTestFolder()
        defer { try? FileManager.default.removeItem(at: temp) }
        #expect(throws: ZipError.notAZip) {
            _ = try ExportZipReader.extractConversationFiles(from: temp.appendingPathComponent("nope.zip"), to: temp)
        }
    }

    @Test func badChecksum() throws {
        let temp = try makeZipTestFolder()
        defer { try? FileManager.default.removeItem(at: temp) }
        var entry = FakeZip.Entry.stored("conversations-001.json", fakeChats)
        entry.crc32 ^= 1
        let zip = try FakeZip([.stored("conversations-000.json", "[0]"), entry]).write(in: temp)
        let out = temp.appendingPathComponent("out")

        #expect(throws: ZipError.badChecksum) {
            _ = try ExportZipReader.extractConversationFiles(from: zip, to: out)
        }
        // The first file was fine, but it is deleted too.
        #expect(filesIn(out).isEmpty)
    }

    @Test func entrySizeCap() throws {
        let temp = try makeZipTestFolder()
        defer { try? FileManager.default.removeItem(at: temp) }
        let zip = try FakeZip([.stored("conversations.json", String(repeating: "x", count: 101))]).write(in: temp)
        let out = temp.appendingPathComponent("out")
        #expect(throws: ZipError.tooLarge) {
            _ = try ExportZipReader.extractConversationFiles(from: zip, to: out, limits: ZipLimits(maxEntryBytes: 100))
        }
        #expect(filesIn(out).isEmpty)
        // Exactly at the cap is fine.
        let fits = try ExportZipReader.extractConversationFiles(from: zip, to: out, limits: ZipLimits(maxEntryBytes: 101))
        #expect(fits.count == 1)
    }

    @Test func totalSizeCap() throws {
        let temp = try makeZipTestFolder()
        defer { try? FileManager.default.removeItem(at: temp) }
        let hundred = String(repeating: "x", count: 100)
        let zip = try FakeZip([
            .stored("conversations-000.json", hundred),
            .stored("conversations-001.json", hundred),
            .stored("conversations-002.json", hundred),
        ]).write(in: temp)
        let out = temp.appendingPathComponent("out")
        #expect(throws: ZipError.tooLarge) {
            _ = try ExportZipReader.extractConversationFiles(from: zip, to: out, limits: ZipLimits(maxTotalBytes: 250))
        }
        #expect(filesIn(out).isEmpty)
    }

    /// The ZIP claims a small size but holds more: counting while writing stops it.
    @Test func lyingSizeIsCaughtWhileWriting() throws {
        let temp = try makeZipTestFolder()
        defer { try? FileManager.default.removeItem(at: temp) }
        var entry = FakeZip.Entry.stored("conversations.json", String(repeating: "x", count: 5_000))
        entry.uncompressedSize = 10
        let zip = try FakeZip([entry]).write(in: temp)
        let out = temp.appendingPathComponent("out")
        #expect(throws: ZipError.corrupted) {
            _ = try ExportZipReader.extractConversationFiles(from: zip, to: out)
        }
        #expect(filesIn(out).isEmpty)
    }

    @Test func tooManyEntries() throws {
        let temp = try makeZipTestFolder()
        defer { try? FileManager.default.removeItem(at: temp) }
        let zip = try FakeZip((0..<5).map { .stored("file\($0).txt", "x") } + [.stored("conversations.json", "[]")])
            .write(in: temp)
        #expect(throws: ZipError.tooManyEntries) {
            _ = try ExportZipReader.extractConversationFiles(from: zip, to: temp, limits: ZipLimits(maxEntryCount: 5))
        }
        #expect(try ExportZipReader.extractConversationFiles(from: zip, to: temp.appendingPathComponent("out"),
                                                             limits: ZipLimits(maxEntryCount: 6)).count == 1)
    }

    /// A small entry that claims to unpack to 1 GB: refused before unpacking (every platform).
    @Test func zipBombByStatedSizes() throws {
        let temp = try makeZipTestFolder()
        defer { try? FileManager.default.removeItem(at: temp) }
        let zip = try FakeZip([
            .deflateRaw("conversations.json", compressed: Data(repeating: 0, count: 100), uncompressedSize: 1 << 30),
        ]).write(in: temp)
        let out = temp.appendingPathComponent("out")
        #expect(throws: ZipError.compressionRatioTooHigh) {
            _ = try ExportZipReader.extractConversationFiles(from: zip, to: out)
        }
        #expect(filesIn(out).isEmpty)
    }

    /// Real deflate data that unpacks to 20 MB of zeros, but the ZIP claims
    /// a tiny size: unpacking stops at the first byte too many.
    @Test(deflateOnly)
    func zipBombWithLyingSizes() throws {
        #if canImport(Compression)
        let temp = try makeZipTestFolder()
        defer { try? FileManager.default.removeItem(at: temp) }
        var bomb = FakeZip.Entry.deflated("conversations.json", Data(count: 20 << 20))
        bomb.uncompressedSize = 1_000
        let zip = try FakeZip([bomb]).write(in: temp)
        let out = temp.appendingPathComponent("out")
        #expect(throws: ZipError.corrupted) {
            _ = try ExportZipReader.extractConversationFiles(from: zip, to: out)
        }
        #expect(filesIn(out).isEmpty)

        // Honest sizes but over a small cap: refused before unpacking.
        let honest = try FakeZip([.deflated("conversations.json", Data(count: 20 << 20))]).write(in: temp, name: "b.zip")
        #expect(throws: ZipError.tooLarge) {
            _ = try ExportZipReader.extractConversationFiles(from: honest, to: out, limits: ZipLimits(maxEntryBytes: 1 << 20))
        }
        #expect(filesIn(out).isEmpty)
        #endif
    }

    @Test(deflateOnly)
    func deflatedNumberedFiles() throws {
        #if canImport(Compression)
        let temp = try makeZipTestFolder()
        defer { try? FileManager.default.removeItem(at: temp) }
        let zip = try FakeZip([
            .deflated("e/conversations-001.json", Data("[1]".utf8)),
            .deflated("e/conversations-000.json", Data(fakeChats.utf8)),
        ]).write(in: temp)
        let urls = try ExportZipReader.extractConversationFiles(from: zip, to: temp.appendingPathComponent("out"))
        #expect(try urls.map { try String(contentsOf: $0, encoding: .utf8) } == [fakeChats, "[1]"])
        #endif
    }

    @Test(linuxOnly)
    func deflateOnLinuxGivesAClearError() throws {
        let temp = try makeZipTestFolder()
        defer { try? FileManager.default.removeItem(at: temp) }
        let out = temp.appendingPathComponent("out")
        #expect(throws: ZipError.deflateNotSupportedOnThisPlatform) {
            _ = try ExportZipReader.extractConversationFiles(from: try fixture("fake-export.zip"), to: out)
        }
        #expect(filesIn(out).isEmpty)
    }

    @Test func encryptedEntry() throws {
        let temp = try makeZipTestFolder()
        defer { try? FileManager.default.removeItem(at: temp) }
        var entry = FakeZip.Entry.stored("conversations.json", fakeChats)
        entry.isEncrypted = true
        let zip = try FakeZip([entry]).write(in: temp)
        #expect(throws: ZipError.encrypted) {
            _ = try ExportZipReader.extractConversationFiles(from: zip, to: temp.appendingPathComponent("out"))
        }
    }

    /// ZIP64 fields, simulated with a small file (a real 4 GB+ export can't run on CI).
    @Test func zip64Entry() throws {
        let temp = try makeZipTestFolder()
        defer { try? FileManager.default.removeItem(at: temp) }
        var entry = FakeZip.Entry.stored("export/conversations.json", fakeChats)
        entry.zip64 = true
        let zip = try FakeZip([.stored("export/chat.html", "fake"), entry]).write(in: temp)

        let urls = try ExportZipReader.extractConversationFiles(from: zip, to: temp.appendingPathComponent("out"))
        #expect(try urls.map { try String(contentsOf: $0, encoding: .utf8) } == [fakeChats])
    }

    /// A ZIP64 entry that claims 3 GB: over the 2 GB default cap, refused before writing.
    @Test func zip64EntryOverDefaultCap() throws {
        let temp = try makeZipTestFolder()
        defer { try? FileManager.default.removeItem(at: temp) }
        var entry = FakeZip.Entry.stored("conversations.json", fakeChats)
        entry.zip64 = true
        entry.uncompressedSize = 3 << 30
        let zip = try FakeZip([entry]).write(in: temp)
        let out = temp.appendingPathComponent("out")
        #expect(throws: ZipError.tooLarge) {
            _ = try ExportZipReader.extractConversationFiles(from: zip, to: out)
        }
        #expect(filesIn(out).isEmpty)
    }

    @Test func withConversationFilesCleansUp() throws {
        let temp = try makeZipTestFolder()
        defer { try? FileManager.default.removeItem(at: temp) }
        let zip = try FakeZip([.stored("conversations-000.json", fakeChats), .stored("conversations-001.json", "[]")])
            .write(in: temp)
        let out = temp.appendingPathComponent("out")

        // Success: the body sees the files, then they are gone.
        let titles = try ExportZipReader.withConversationFiles(from: zip, tempDirectory: out) { urls in
            #expect(filesIn(out).count == 2)
            return try urls.flatMap { try ChatGPTExportParser.parse(contentsOf: $0).map(\.title) }
        }
        #expect(titles == ["Fake chat"])
        #expect(filesIn(out).isEmpty)

        // The body throws: the files are gone too.
        struct Boom: Error {}
        #expect(throws: Boom.self) {
            try ExportZipReader.withConversationFiles(from: zip, tempDirectory: out) { _ in throw Boom() }
        }
        #expect(filesIn(out).isEmpty)
    }

    @Test func cancellationCleansUp() async throws {
        let temp = try makeZipTestFolder()
        defer { try? FileManager.default.removeItem(at: temp) }
        let zip = try FakeZip([.stored("conversations.json", fakeChats)]).write(in: temp)
        let out = temp.appendingPathComponent("out")

        let task = Task {
            // Wait until cancelled, then start: the reader must notice and clean up.
            while !Task.isCancelled { await Task.yield() }
            return try ExportZipReader.extractConversationFiles(from: zip, to: out)
        }
        task.cancel()
        let result = await task.result
        #expect(throws: CancellationError.self) { try result.get() }
        #expect(filesIn(out).isEmpty)
    }

    @Test func removeLeftovers() throws {
        let temp = try makeZipTestFolder()
        defer { try? FileManager.default.removeItem(at: temp) }
        let zip = try FakeZip([.stored("conversations.json", fakeChats)]).write(in: temp)
        let out = temp.appendingPathComponent("out")
        _ = try ExportZipReader.extractConversationFiles(from: zip, to: out)
        _ = try ExportZipReader.extractConversationFiles(from: zip, to: out)
        #expect(filesIn(out).count == 2)

        ExportZipReader.removeLeftovers(in: out)
        #expect(!FileManager.default.fileExists(atPath: out.path))
        ExportZipReader.removeLeftovers(in: out)  // no folder: no crash
        #expect(ExportZipReader.defaultTempDirectory.lastPathComponent == "ai-data-ownership-import")
    }

    @Test func errorTextNeverContainsContentOrNames() throws {
        let all: [ZipError] = [.notAZip, .entryNotFound, .encrypted, .unsupportedCompression(99), .corrupted,
                               .badChecksum, .tooLarge, .compressionRatioTooHigh, .tooManyEntries,
                               .deflateNotSupportedOnThisPlatform]
        for error in all {
            let text = "\(error) \(error.localizedDescription)"
            #expect(!text.isEmpty)
            #expect(!text.contains("Fake chat"))
            #expect(!text.contains("secret-folder"))
        }
        // A real failure from a ZIP with a fake secret name and content.
        let temp = try makeZipTestFolder()
        defer { try? FileManager.default.removeItem(at: temp) }
        var entry = FakeZip.Entry.stored("secret-folder/conversations.json", fakeChats)
        entry.crc32 ^= 1
        let zip = try FakeZip([entry]).write(in: temp)
        do {
            _ = try ExportZipReader.extractConversationFiles(from: zip, to: temp.appendingPathComponent("out"))
            Issue.record("expected an error")
        } catch {
            #expect(!"\(error)".contains("secret-folder"))
            #expect(!"\(error)".contains("Fake chat"))
        }
    }

    /// Many entries and a very long name are fine (bounded work, no crash).
    @Test func manyEntriesAndLongNames() throws {
        let temp = try makeZipTestFolder()
        defer { try? FileManager.default.removeItem(at: temp) }
        let longFolder = String(repeating: "f", count: 20_000)
        let entries: [FakeZip.Entry] = (0..<3_000).map { .stored("images/img\($0).png", "x") }
            + [.stored("\(longFolder)/conversations.json", "[\"long\"]"), .stored("conversations.json", fakeChats)]
        let zip = try FakeZip(entries).write(in: temp)
        let urls = try ExportZipReader.extractConversationFiles(from: zip, to: temp.appendingPathComponent("out"))
        #expect(try urls.map { try String(contentsOf: $0, encoding: .utf8) } == [fakeChats])
    }

    @Test(arguments: [
        ("conversations.json", true), ("conversations-000.json", true), ("conversations-123456.json", true),
        ("conversations-1234567.json", false), ("conversations-.json", false), ("conversations-1a.json", false),
        ("Conversations.json", false), ("conversations.JSON", false), ("conversations-٣.json", false),
    ])
    func conversationFileNames(name: String, matches: Bool) {
        #expect(ExportZipReader.isConversationFileName(name) == matches)
    }
}
