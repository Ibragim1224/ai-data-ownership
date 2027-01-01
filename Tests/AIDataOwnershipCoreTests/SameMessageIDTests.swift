import Foundation
import Testing
@testable import AIDataOwnershipCore

// A damaged export can have two messages with the same id. Then the position of a
// value in one text does not fit the other text. All values are fake.

@Suite("Two messages with the same id")
struct SameMessageIDTests {
    private func report(_ texts: [String], title: String = "123-45-6789") -> ScanReport {
        let messages = texts.map { Message(id: "m", role: .user, text: $0, createdAt: nil) }
        let chat = Conversation(id: "c", title: title, createdAt: nil, updatedAt: nil, messages: messages)
        return ScanReport(conversations: [chat], findings: Scanner(detectors: AIDataOwnershipCore.defaultDetectors).scan([chat]))
    }

    /// The number starts and ends at every possible byte of the other text, also
    /// in the middle of an emoji. Reading it there stopped the app.
    @Test(arguments: ["\u{1F469}\u{200D}\u{1F469}\u{200D}\u{1F467}\u{200D}\u{1F466}", "\u{1F600}", "\u{44F}", "\u{20AC}", "e\u{301}", "a"])
    func theOtherTextHasLongCharacters(character: String) {
        let other = String(repeating: character, count: 80 / character.utf8.count)
        for spaces in 0..<28 {
            let text = String(repeating: " ", count: spaces) + "SSN 123-45-6789"
            for texts in [[other, text], [text, other], [other, text, other]] {
                let report = report(texts)
                #expect(report.findings.map(\.kind) == [.ssn])
                // The right text is still used to hide the number in the title.
                #expect(report.findings.first?.conversationTitle.contains("123-45") == false)
            }
        }
    }

    /// The other text ends before, in or right behind the number.
    @Test func theOtherTextIsShort() {
        for count in 0..<12 {
            for character in ["a", "\u{44F}", "\u{1F600}"] {
                #expect(report([String(repeating: character, count: count), "SSN 123-45-6789"]).findings.count == 1)
            }
        }
    }

    /// The same through a file of Claude.
    @Test func aDamagedClaudeFile() throws {
        let family = "\u{1F469}\u{200D}\u{1F469}\u{200D}\u{1F467}\u{200D}\u{1F466}\u{1F469}\u{200D}\u{1F469}\u{200D}"
        let json = #"[{"chat_messages": [{"uuid": "m-3", "content": [{"type": "text", "text": "\#(family)"}], "attachments": [{"extracted_content": "0"}]}, {"uuid": "m-3", "sender": "Human", "content": [{"type": "text", "text": " SSN 123-45-6789"}]}]}]"#
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("same-id-\(UUID().uuidString).json")
        try Data(json.utf8).write(to: file)
        defer { try? FileManager.default.removeItem(at: file) }
        #expect(try AIDataOwnershipCore.scanClaudeExport(contentsOf: [file]).findings.map(\.kind) == [.ssn])
    }
}
