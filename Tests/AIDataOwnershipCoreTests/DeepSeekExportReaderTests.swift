import Foundation
import Testing
@testable import AIDataOwnershipCore

// Fake DeepSeek exports as ZIPs (built with FakeZip, "stored", so they run on
// Linux too) and as unzipped folders. Fake data only.

/// In a real export, user.json holds the account (email, phone). Ours is fake.
/// It even has an "id" and "title", so a test fails if it is ever parsed as a chat.
private let fakeUserFile = #"{"id": "fake-user-id", "title": "alex@example.invalid", "email": "alex@example.invalid", "mobile": "+1 555 0100", "messages": [{"role": "USER", "fragments": [{"type": "REQUEST", "content": "SSN 345-67-8901"}]}]}"#

/// A second session with no title: the index fills it in.
private let secondSession = #"""
{"id": "ds-0002", "inserted_at": "2025-04-01T08:00:00Z",
 "messages": [{"id": "m1", "role": "USER", "fragments": [{"type": "REQUEST", "content": "Fake card 4111 1111 1111 1111?"}]}]}
"""#

private let index = #"""
{"export_format_version": "1",
 "sessions": [
   {"id": "ds-0002", "title": "Title from the index", "updated_at": "2025-04-02T08:00:00Z",
    "export_path": "../../outside/secret.json"},
   {"id": "not-in-the-export", "title": "Mismatch is fine"}]}
"""#

private func fullExportEntries(root: String = "deepseek-export") throws -> [FakeZip.Entry] {
    let fixture = try deepSeekFixture()
    return [
        .stored("\(root)/", ""),
        .stored("\(root)/manifest.json", #"{"export_format_version": "99", "files": ["../../etc/passwd"]}"#),
        .stored("\(root)/user.json", fakeUserFile),
        .stored("\(root)/\(DeepSeekExportReader.indexFileName)", index),
        .stored("\(root)/chat_sessions/", ""),
        .stored("\(root)/chat_sessions/ds-0001.json", fixture),
        .stored("\(root)/chat_sessions/ds-0002.json", secondSession),
        .stored("\(root)/chat_sessions/user.json", fakeUserFile),       // never picked by name
        .stored("\(root)/chat_sessions/notes.txt", "not json"),
        .stored("__MACOSX/\(root)/chat_sessions/._ds-0001.json", "junk"),
    ]
}

/// Writes the entries as real files under `root` (the unzipped export).
private func writeFolder(_ entries: [FakeZip.Entry], to root: URL) throws {
    for entry in entries where !entry.path.hasSuffix("/") {
        let url = root.appendingPathComponent(entry.path)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try entry.storedBytes.write(to: url)
    }
}

/// Every piece of text a result could show: titles and message texts.
private func allText(_ export: DeepSeekExport) -> String {
    export.conversations.flatMap { [$0.title] + $0.messages.map(\.text) }.joined(separator: "\n")
}

@Suite("DeepSeek export reader (ZIP, folder)")
struct DeepSeekExportReaderTests {

    // MARK: Inputs

    @Test func zipOneLevelDown() throws {
        let temp = try makeZipTestFolder()
        defer { try? FileManager.default.removeItem(at: temp) }
        let zip = try FakeZip(try fullExportEntries()).write(in: temp)
        let out = temp.appendingPathComponent("out")

        let export = try DeepSeekExportReader.read(zip, tempDirectory: out)

        #expect(export.conversations.map(\.id) == ["ds-0001", "ds-0002"])
        #expect(export.conversations.map(\.messages.count) == [6, 1])
        // The index fills the missing title and date, never a present one.
        #expect(export.conversations[1].title == "Title from the index")
        #expect(export.conversations[1].updatedAt == Date(timeIntervalSince1970: 1_743_580_800))
        #expect(export.conversations[1].createdAt == Date(timeIntervalSince1970: 1_743_494_400))
        #expect(export.conversations[0].title == "Fake form help")
        #expect(export.thinkingFragmentCount == 1)
        #expect(export.attachmentFileNames == ["fake-form.pdf"])
        #expect(export.unreadableFileCount == 0)
        // Every temp file is gone afterwards.
        #expect(filesIn(out).isEmpty)
    }

    @Test func unzippedFolder() throws {
        let temp = try makeZipTestFolder()
        defer { try? FileManager.default.removeItem(at: temp) }
        let root = temp.appendingPathComponent("my-export")
        try writeFolder(try fullExportEntries(), to: root)
        try Data("hidden".utf8).write(to: root.appendingPathComponent("deepseek-export/chat_sessions/.DS_Store.json"))

        // Both the export folder itself and the folder around it work.
        for url in [root, root.appendingPathComponent("deepseek-export")] {
            let export = try DeepSeekExportReader.read(url)
            #expect(export.conversations.map(\.id) == ["ds-0001", "ds-0002"])
            #expect(export.conversations[1].title == "Title from the index")
            #expect(export.unreadableFileCount == 0)
        }
    }

    @Test func chatSessionsAtTheTopOfTheZip() throws {
        let temp = try makeZipTestFolder()
        defer { try? FileManager.default.removeItem(at: temp) }
        let zip = try FakeZip([
            .stored("chat_sessions/a.json", secondSession),
            .stored("Chat_Sessions/B.JSON", #"{"id": "b"}"#), // letter case does not matter
        ]).write(in: temp)
        // Both folders are at the top; only one folder is read (no double counting).
        let export = try DeepSeekExportReader.read(zip, tempDirectory: temp.appendingPathComponent("out"))
        #expect(export.conversations.count == 1)
    }

    @Test func onlyTheTopMostChatSessionsFolderIsRead() throws {
        let temp = try makeZipTestFolder()
        defer { try? FileManager.default.removeItem(at: temp) }
        // The deeper copies are broken: reading them would count as unreadable.
        let zip = try FakeZip([
            .stored("export/backup/chat_sessions/ds-0002.json", "{ broken"),
            .stored("export/chat_sessions/ds-0002.json", secondSession),
            .stored("other/export/chat_sessions/ds-0002.json", "{ broken"),
        ]).write(in: temp)
        let export = try DeepSeekExportReader.read(zip, tempDirectory: temp.appendingPathComponent("out"))
        #expect(export.conversations.map(\.id) == ["ds-0002"])
        #expect(export.unreadableFileCount == 0)
    }

    // MARK: Privacy

    @Test func userFileNeverReachesAnyResult() throws {
        let temp = try makeZipTestFolder()
        defer { try? FileManager.default.removeItem(at: temp) }
        let zip = try FakeZip(try fullExportEntries()).write(in: temp)
        let root = temp.appendingPathComponent("folder")
        try writeFolder(try fullExportEntries(), to: root)

        for url in [zip, root] {
            let export = try DeepSeekExportReader.read(url, tempDirectory: temp.appendingPathComponent("out"))
            let text = allText(export) + export.attachmentFileNames.joined()
            #expect(!export.conversations.contains { $0.id == "fake-user-id" })
            for secret in ["alex@example.invalid", "555 0100", "345-67-8901", "passwd", "secret.json"] {
                #expect(!text.contains(secret))
            }
            let report = try AIDataOwnershipCore.scanDeepSeekExport(
                contentsOf: url, includeAssistantMessages: true, tempDirectory: temp.appendingPathComponent("out"))
            let encoded = String(decoding: try JSONEncoder().encode(report), as: UTF8.self)
            #expect(!encoded.contains("alex@example.invalid"))
            #expect(!encoded.contains("8901"))
        }
    }

    // MARK: Report

    @Test func reportFindsAndMasksTheFakeSSNInUserMessageAndReply() throws {
        let temp = try makeZipTestFolder()
        defer { try? FileManager.default.removeItem(at: temp) }
        let zip = try FakeZip(try fullExportEntries()).write(in: temp)

        let report = try AIDataOwnershipCore.scanDeepSeekExport(
            contentsOf: zip, includeAssistantMessages: true, tempDirectory: temp.appendingPathComponent("out"))
        #expect(report.source == "deepseek")
        #expect(report.source == DeepSeekExportParser.source)

        let ssn = report.findings.filter { $0.kind == .ssn }
        #expect(Set(ssn.map(\.messageId)) == ["1", "2"])         // user message and reply
        #expect(Set(ssn.map(\.role)) == [.user, .assistant])
        #expect(ssn.allSatisfy { $0.maskedValue == "***-**-6789" })
        #expect(report.findings.contains { $0.kind == .creditCard }) // session 2
        let encoded = String(decoding: try JSONEncoder().encode(report), as: UTF8.self)
        #expect(!encoded.contains("123-45-6789"))
        #expect(!encoded.contains("234-56-7890"))                // the attachment is never read

        // By default only the user's own messages are scanned.
        let userOnly = try AIDataOwnershipCore.scanDeepSeekExport(contentsOf: zip, tempDirectory: temp.appendingPathComponent("out"))
        #expect(Set(userOnly.findings.filter { $0.kind == .ssn }.map(\.messageId)) == ["1"])
    }

    // MARK: Broken input

    @Test func oneCorruptSessionFileIsSkippedAndCounted() throws {
        let temp = try makeZipTestFolder()
        defer { try? FileManager.default.removeItem(at: temp) }
        var latin1 = Data(#"{"id": "caf"#.utf8)
        latin1.append(0xE9)
        latin1.append(contentsOf: Data(#""}"#.utf8))
        let entries: [FakeZip.Entry] = [
            .stored("x/chat_sessions/1-broken.json", #"{"id": "cut off", "messages": [ "#),
            .stored("x/chat_sessions/2-good.json", secondSession),
            .stored("x/chat_sessions/3-not-utf8.json", latin1),
            .stored("x/chat_sessions/4-list.json", "[]"),
            .stored("x/chat_sessions/5-empty.json", ""),
            .stored("x/chat_sessions/6-bom.json", Data([0xEF, 0xBB, 0xBF]) + Data(#"{"id": "bom"}"#.utf8)),
            .stored("x/chat_sessions/7-no-id.json", #"{"title": "no id"}"#),
            .stored("x/\(DeepSeekExportReader.indexFileName)", "{ broken index"),
        ]
        let zip = try FakeZip(entries).write(in: temp)
        let root = temp.appendingPathComponent("folder")
        try writeFolder(entries, to: root)

        for url in [zip, root] {
            let export = try DeepSeekExportReader.read(url, tempDirectory: temp.appendingPathComponent("out"))
            // "3-not-utf8" has one bad letter and is read.
            #expect(export.conversations.map(\.id) == ["ds-0002", "caf\u{FFFD}", "bom"])
            #expect(export.unreadableFileCount == 3)
            #expect(export.sessionsWithoutIDCount == 1)
        }
    }

    /// Writes the same entries as a ZIP and as an unzipped folder.
    private func zipAndFolder(_ entries: [FakeZip.Entry], in temp: URL) throws -> [URL] {
        let zip = try FakeZip(entries).write(in: temp)
        let root = temp.appendingPathComponent("folder")
        try writeFolder(entries, to: root)
        return [zip, root]
    }

    @Test func allSessionFilesCutOffIsAnError() throws {
        let temp = try makeZipTestFolder()
        defer { try? FileManager.default.removeItem(at: temp) }
        let out = temp.appendingPathComponent("out")
        // Full fake sessions with the end missing, plus an empty file. The index
        // is fine, but it is only a hint: it must not hide the damage.
        let urls = try zipAndFolder([
            .stored("x/chat_sessions/private-name-1.json", try deepSeekFixture().dropLast(20)),
            .stored("x/chat_sessions/private-name-2.json", String(secondSession.dropLast(5))),
            .stored("x/chat_sessions/private-name-3.json", ""),
            .stored("x/\(DeepSeekExportReader.indexFileName)", index),
        ], in: temp)

        for url in urls {
            #expect(throws: DeepSeekExportError.invalidJSON) {
                try DeepSeekExportReader.read(url, tempDirectory: out)
            }
            #expect(filesIn(out).isEmpty)
            // The one-call scan passes the same error on.
            #expect(throws: DeepSeekExportError.invalidJSON) {
                try AIDataOwnershipCore.scanDeepSeekExport(contentsOf: url, tempDirectory: out)
            }
            #expect(filesIn(out).isEmpty)
        }
        // The error text is fixed: no file names, no content.
        #expect(DeepSeekExportError.invalidJSON.description == "The file is not valid JSON or is cut off.")
    }

    /// One unreadable file is enough for the error when no chat was read.
    @Test func oneCutOffFileAndNoChatIsAnError() throws {
        let temp = try makeZipTestFolder()
        defer { try? FileManager.default.removeItem(at: temp) }
        let cutOff = #"{"id": "a", "messages": ["#
        let noID = #"{"title": "no id"}"#

        // Alone, and next to a session without an id (it is not a chat we read).
        for (name, files) in [("alone", [cutOff]), ("mixed", [noID, cutOff])] {
            let place = temp.appendingPathComponent(name)
            try FileManager.default.createDirectory(at: place, withIntermediateDirectories: true)
            let entries = files.enumerated().map { number, text in
                FakeZip.Entry.stored("x/chat_sessions/\(number + 1).json", text)
            }
            for url in try zipAndFolder(entries, in: place) {
                #expect(throws: DeepSeekExportError.invalidJSON, "\(name): \(url.lastPathComponent)") {
                    try DeepSeekExportReader.read(url, tempDirectory: place.appendingPathComponent("out"))
                }
            }
        }
    }

    @Test func oneGoodSessionBetweenCutOffFilesIsStillRead() throws {
        let temp = try makeZipTestFolder()
        defer { try? FileManager.default.removeItem(at: temp) }
        let cutOff = String(secondSession.dropLast(5))
        let urls = try zipAndFolder([
            .stored("x/chat_sessions/1.json", cutOff),
            .stored("x/chat_sessions/2.json", cutOff),
            .stored("x/chat_sessions/3.json", secondSession),
            .stored("x/chat_sessions/4.json", cutOff),
        ], in: temp)
        for url in urls {
            let export = try DeepSeekExportReader.read(url, tempDirectory: temp.appendingPathComponent("out"))
            #expect(export.conversations.map(\.id) == ["ds-0002"])
            #expect(export.conversations.map(\.messages.count) == [1])
            #expect(export.unreadableFileCount == 3)
        }
    }

    @Test func sessionWithoutMessagesIsNotAnError() throws {
        let temp = try makeZipTestFolder()
        defer { try? FileManager.default.removeItem(at: temp) }
        let empty = FakeZip.Entry.stored("x/chat_sessions/1.json", #"{"id": "empty", "messages": []}"#)
        let cutOff = FakeZip.Entry.stored("x/chat_sessions/2.json", String(secondSession.dropLast(5)))

        // Alone, and next to a cut-off file: the empty chat was read, so no error.
        for (name, entries) in [("alone", [empty]), ("mixed", [empty, cutOff])] {
            let place = temp.appendingPathComponent(name)
            try FileManager.default.createDirectory(at: place, withIntermediateDirectories: true)
            for url in try zipAndFolder(entries, in: place) {
                let export = try DeepSeekExportReader.read(url, tempDirectory: place.appendingPathComponent("out"))
                #expect(export.conversations.map(\.id) == ["empty"])
                #expect(export.conversations.allSatisfy { $0.messages.isEmpty })
                #expect(export.unreadableFileCount == entries.count - 1)
            }
        }
    }

    @Test func onlySessionsWithoutIDStayACountNotAnError() throws {
        let temp = try makeZipTestFolder()
        defer { try? FileManager.default.removeItem(at: temp) }
        // The JSON is fine, so the export is not damaged: same result as before.
        for url in try zipAndFolder([.stored("x/chat_sessions/1.json", #"{"title": "no id"}"#)], in: temp) {
            let export = try DeepSeekExportReader.read(url, tempDirectory: temp.appendingPathComponent("out"))
            #expect(export.conversations.isEmpty)
            #expect(export.sessionsWithoutIDCount == 1)
            #expect(export.unreadableFileCount == 0)
        }
    }

    @Test func noSessionsGivesAClearError() throws {
        let temp = try makeZipTestFolder()
        defer { try? FileManager.default.removeItem(at: temp) }
        let cases: [[FakeZip.Entry]] = [
            [.stored("export/chat_sessions/", "")],                                   // empty folder
            [.stored("export/user.json", fakeUserFile), .stored("export/manifest.json", "{}")],
            [.stored("export/chat_sessions/readme.txt", "no json here")],
            [.stored("__MACOSX/export/chat_sessions/a.json", secondSession)],
            [],
        ]
        for (number, entries) in cases.enumerated() {
            let zip = try FakeZip(entries).write(in: temp, name: "case-\(number).zip")
            #expect(throws: DeepSeekExportError.noChatSessions) {
                try DeepSeekExportReader.read(zip, tempDirectory: temp.appendingPathComponent("out"))
            }
        }
        let emptyFolder = temp.appendingPathComponent("empty/chat_sessions")
        try FileManager.default.createDirectory(at: emptyFolder, withIntermediateDirectories: true)
        #expect(throws: DeepSeekExportError.noChatSessions) {
            try DeepSeekExportReader.read(temp.appendingPathComponent("empty"))
        }
        #expect(DeepSeekExportError.noChatSessions.description.contains("No chat sessions"))
    }

    @Test func notAZipAndTruncatedZip() throws {
        let temp = try makeZipTestFolder()
        defer { try? FileManager.default.removeItem(at: temp) }
        let text = temp.appendingPathComponent("chat.json")
        try Data(secondSession.utf8).write(to: text)
        let empty = temp.appendingPathComponent("empty.zip")
        try Data().write(to: empty)
        let full = FakeZip(try fullExportEntries()).data()
        let truncated = temp.appendingPathComponent("truncated.zip")
        try full.prefix(full.count / 2).write(to: truncated)

        for url in [text, empty, truncated] {
            #expect(throws: ZipError.notAZip) {
                try DeepSeekExportReader.read(url, tempDirectory: temp.appendingPathComponent("out"))
            }
        }
        #expect(throws: (any Error).self) {
            try DeepSeekExportReader.read(temp.appendingPathComponent("missing.zip"))
        }
    }

    @Test func zipSlipPathsAreNeverRead() throws {
        let temp = try makeZipTestFolder()
        defer { try? FileManager.default.removeItem(at: temp) }
        let zip = try FakeZip([
            .stored("../chat_sessions/evil.json", #"{"id": "evil-1"}"#),
            .stored("/abs/chat_sessions/evil.json", #"{"id": "evil-2"}"#),
            .stored("C:/chat_sessions/evil.json", #"{"id": "evil-3"}"#),
            .stored("export/../chat_sessions/evil.json", #"{"id": "evil-4"}"#),
            .stored("export/chat_sessions/ok.json", secondSession),
        ]).write(in: temp)
        let out = temp.appendingPathComponent("out")
        let export = try DeepSeekExportReader.read(zip, tempDirectory: out)
        #expect(export.conversations.map(\.id) == ["ds-0002"])
        #expect(filesIn(temp).sorted() == ["export.zip", "out"]) // nothing written outside "out"
    }

    @Test func symlinkEntriesAreNeverRead() throws {
        let temp = try makeZipTestFolder()
        defer { try? FileManager.default.removeItem(at: temp) }
        var link = FakeZip.Entry.stored("export/chat_sessions/link.json", "/etc/passwd")
        link.isSymlink = true
        let zip = try FakeZip([link, .stored("export/chat_sessions/ok.json", secondSession)]).write(in: temp)
        let export = try DeepSeekExportReader.read(zip, tempDirectory: temp.appendingPathComponent("out"))
        #expect(export.conversations.map(\.id) == ["ds-0002"])
        #expect(export.unreadableFileCount == 0)
    }

    @Test func zipBombAndSizeLimits() throws {
        let temp = try makeZipTestFolder()
        defer { try? FileManager.default.removeItem(at: temp) }
        let out = temp.appendingPathComponent("out")

        // Claims 1 GB from 10 bytes: stopped before anything is unpacked.
        let bomb = try FakeZip([
            .deflateRaw("export/chat_sessions/bomb.json", compressed: Data(count: 10), uncompressedSize: 1 << 30),
        ]).write(in: temp, name: "bomb.zip")
        #expect(throws: ZipError.compressionRatioTooHigh) { try DeepSeekExportReader.read(bomb, tempDirectory: out) }

        // One file over the per-file limit.
        let big = try FakeZip([.stored("export/chat_sessions/big.json", secondSession)]).write(in: temp, name: "big.zip")
        let small = ZipLimits(maxEntryBytes: 100, maxTotalBytes: 1_000)
        #expect(throws: ZipError.tooLarge) { try DeepSeekExportReader.read(big, tempDirectory: out, limits: small) }

        // Many small files over the total limit.
        let many = try FakeZip((0..<20).map { .stored("export/chat_sessions/\($0).json", secondSession) })
            .write(in: temp, name: "many.zip")
        let total = ZipLimits(maxEntryBytes: 10_000, maxTotalBytes: 1_000)
        #expect(throws: ZipError.tooLarge) { try DeepSeekExportReader.read(many, tempDirectory: out, limits: total) }
        #expect(filesIn(out).isEmpty)

        // The same limits apply to an unzipped folder.
        let folder = temp.appendingPathComponent("folder")
        try writeFolder([.stored("chat_sessions/big.json", secondSession)], to: folder)
        #expect(throws: ZipError.tooLarge) { try DeepSeekExportReader.read(folder, limits: small) }
    }

    @Test func manySessionsAndOneVeryLargeSessionAreFast() throws {
        let temp = try makeZipTestFolder()
        defer { try? FileManager.default.removeItem(at: temp) }
        // 2,000 small sessions plus one with 20,000 messages (about 2 MB).
        var entries: [FakeZip.Entry] = (0..<2_000).map {
            .stored("export/chat_sessions/s\($0).json", #"{"id": "s\#($0)", "messages": [{"id": 1, "role": "USER", "fragments": [{"type": "REQUEST", "content": "hi"}]}]}"#)
        }
        let messages = (0..<20_000).map {
            #"{"id": \#($0), "parent_id": \#($0 == 0 ? "null" : String($0 - 1)), "role": "USER", "fragments": [{"type": "REQUEST", "content": "fake message number \#($0)"}]}"#
        }
        entries.append(.stored("export/chat_sessions/zz-big.json", #"{"id": "big", "messages": ["# + messages.joined(separator: ",") + "]}"))
        let zip = try FakeZip(entries).write(in: temp)

        // Best of 3, with a loose limit: GitHub's macOS runners are slow.
        var best = Double.infinity
        for _ in 0..<3 {
            let start = Date()
            let export = try DeepSeekExportReader.read(zip, tempDirectory: temp.appendingPathComponent("out"))
            best = min(best, Date().timeIntervalSince(start))
            #expect(export.conversations.count == 2_001)
            #expect(export.conversations.last?.messages.count == 20_000)
        }
        #expect(best < 5)
    }
}
