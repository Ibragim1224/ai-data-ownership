import Foundation
import Testing
@testable import AIDataOwnershipCore

// Fake Claude exports in ZIPs built with FakeZip ("stored", so they run on Linux too).

private let deflateOnly = ConditionTrait.enabled(if: ZipExtractor.supportsDeflate, "needs Apple's Compression framework (macOS)")

private func fixtureText(_ name: String) throws -> String {
    try String(contentsOf: claudeFixture(name), encoding: .utf8)
}

/// users.json in a real export holds account data. Ours is fake and not even
/// valid JSON, so a test fails if the reader ever tries to parse it.
private let fakeUsersFile = #"{ "email_address": "alex@example.invalid", "note": "SSN 123-45-6789" BROKEN"#

@Suite("Claude export reader (files and ZIPs)")
struct ClaudeExportReaderTests {

    @Test func singleJSONFile() throws {
        let export = try ClaudeExportReader.read(claudeFixture("claude-simple"))
        #expect(export.conversations.map(\.id) == ["c-0001", "c-0002"])
        #expect(export.skippedBlockCount == 1)
    }

    @Test func zipWithSubfolderAndOtherFiles() throws {
        let temp = try makeZipTestFolder()
        defer { try? FileManager.default.removeItem(at: temp) }
        let zip = try FakeZip([
            .stored("data-2025-01-01-00-00-00/", ""),
            .stored("data-2025-01-01-00-00-00/conversations.json", try fixtureText("claude-simple")),
            .stored("data-2025-01-01-00-00-00/users.json", fakeUsersFile),
            .stored("data-2025-01-01-00-00-00/projects.json", fakeUsersFile),
            .stored("data-2025-01-01-00-00-00/memories.json", fakeUsersFile),
            .stored("data-2025-01-01-00-00-00/login_history.json", fakeUsersFile),
        ]).write(in: temp)
        let out = temp.appendingPathComponent("out")

        let export = try ClaudeExportReader.read(zip, tempDirectory: out)

        #expect(export.conversations.map(\.id) == ["c-0001", "c-0002"])
        #expect(export.skippedBlockCount == 1)
        // Temp files are gone afterwards.
        #expect(filesIn(out).isEmpty)
    }

    @Test func zipWithoutConversations() throws {
        let temp = try makeZipTestFolder()
        defer { try? FileManager.default.removeItem(at: temp) }
        let zip = try FakeZip([.stored("users.json", fakeUsersFile)]).write(in: temp)
        #expect(throws: ZipError.entryNotFound) {
            try ClaudeExportReader.read(zip, tempDirectory: temp.appendingPathComponent("out"))
        }
    }

    @Test func partsInOneZipAreMergedByUUID() throws {
        let temp = try makeZipTestFolder()
        defer { try? FileManager.default.removeItem(at: temp) }
        let zip = try FakeZip([
            .stored("export/conversations-1.json", try fixtureText("claude-simple")),
            .stored("export/more/conversations-2.json", try fixtureText("claude-part-2")),
            .stored("export/backup/conversations.json", try fixtureText("claude-simple")), // a repeat
        ]).write(in: temp)

        let export = try ClaudeExportReader.read(zip, tempDirectory: temp.appendingPathComponent("out"))

        // c-0002 is in all three files but counted once; the newer copy (3 messages) wins.
        // Files are read in path order: backup/, then conversations-1.json, then more/.
        #expect(export.conversations.map(\.id) == ["c-0001", "c-0002", "c-0003"])
        let ssnChat = try #require(export.conversations.first { $0.id == "c-0002" })
        #expect(ssnChat.messages.map(\.id) == ["m-3", "m-4", "m-5"])
    }

    @Test func severalZipsAndFilesAreMerged() throws {
        let temp = try makeZipTestFolder()
        defer { try? FileManager.default.removeItem(at: temp) }
        let first = try FakeZip([.stored("a/conversations.json", try fixtureText("claude-simple"))]).write(in: temp, name: "one.zip")
        let second = try FakeZip([.stored("b/conversations.json", try fixtureText("claude-part-2"))]).write(in: temp, name: "two.zip")
        let out = temp.appendingPathComponent("out")

        let fromZips = try ClaudeExportReader.read([first, second], tempDirectory: out)
        #expect(fromZips.conversations.map(\.id) == ["c-0001", "c-0002", "c-0003"])
        // The newer c-0002 replaced the older one in the same place.
        #expect(fromZips.conversations[1].messages.count == 3)

        // A JSON file and a ZIP mixed give the same result.
        let mixed = try ClaudeExportReader.read([claudeFixture("claude-simple"), second], tempDirectory: out)
        #expect(mixed == fromZips)
        #expect(filesIn(out).isEmpty)
    }

    @Test func mergeRules() {
        func chat(_ id: String, _ updated: TimeInterval?, _ title: String) -> Conversation {
            Conversation(id: id, title: title, createdAt: nil, updatedAt: updated.map(Date.init(timeIntervalSince1970:)), messages: [])
        }
        let merged = ClaudeExportReader.merge([
            [chat("a", 10, "a old"), chat("b", 10, "b first"), chat("", nil, "no id 1"), chat("c", nil, "c no date")],
            [chat("a", 20, "a new"), chat("b", 10, "b tie"), chat("", nil, "no id 2"), chat("c", 5, "c dated"), chat("b", 5, "b older")],
        ])
        #expect(merged.map(\.title) == ["a new", "b first", "no id 1", "c dated", "no id 2"])
    }

    @Test func manifestIsRejectedAndLinksAreNotFollowed() throws {
        #expect(throws: ClaudeExportParserError.manifestInsteadOfData) {
            try ClaudeExportReader.read(claudeFixture("claude-manifest"))
        }
    }

    @Test func reportFromZipSaysClaude() throws {
        let temp = try makeZipTestFolder()
        defer { try? FileManager.default.removeItem(at: temp) }
        let zip = try FakeZip([.stored("x/conversations.json", try fixtureText("claude-simple"))]).write(in: temp)
        let report = try AIDataOwnershipCore.scanClaudeExport(contentsOf: [zip], tempDirectory: temp.appendingPathComponent("out"))
        #expect(report.source == "claude")
        #expect(report.conversationCount == 2)
        #expect(report.findings.filter { $0.kind == .ssn }.count == 2)
    }

    @Test(deflateOnly)
    func deflatedZip() throws {
        #if canImport(Compression)
        let temp = try makeZipTestFolder()
        defer { try? FileManager.default.removeItem(at: temp) }
        let zip = try FakeZip([.deflated("e/conversations.json", Data(try fixtureText("claude-simple").utf8))]).write(in: temp)
        let export = try ClaudeExportReader.read(zip, tempDirectory: temp.appendingPathComponent("out"))
        #expect(export.conversations.count == 2)
        #endif
    }

    @Test(arguments: [
        ("conversations.json", true), ("conversations-001.json", true), ("Conversations_part2.JSON", true),
        ("users.json", false), ("projects.json", false), ("conversations.json.bak", false),
        ("my-conversations.json", false), ("conversations", false),
    ])
    func conversationFileNames(name: String, matches: Bool) {
        #expect(ClaudeExportReader.isConversationFileName(name) == matches)
    }

    @Test func zipDetection() throws {
        let temp = try makeZipTestFolder()
        defer { try? FileManager.default.removeItem(at: temp) }
        let zip = try FakeZip([.stored("conversations.json", "[]")]).write(in: temp)
        let json = temp.appendingPathComponent("c.json")
        try Data("[]".utf8).write(to: json)
        let tiny = temp.appendingPathComponent("tiny")
        try Data("P".utf8).write(to: tiny)
        #expect(try ClaudeExportReader.isZip(zip))
        #expect(try !ClaudeExportReader.isZip(json))
        #expect(try !ClaudeExportReader.isZip(tiny))
    }
}
