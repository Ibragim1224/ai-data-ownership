import Foundation
import Testing
@testable import AIDataOwnershipCore

// Tests for issue #49: the email address detector (yellow).
// All addresses are FAKE: invented names on invented domains like
// fakemail-demo.com. Never put a real address in this file.

@Suite("Email detector")
struct EmailDetectorTests {

    let detector = EmailDetector()

    /// The matched text of every email found in `text`.
    private func matches(_ text: String) -> [String] {
        detector.detect(in: text).map { String(text[$0.range]) }
    }

    private func userChat(_ id: String, _ texts: [String], title: String = "Fake chat") -> Conversation {
        Conversation(id: id, title: title, createdAt: nil, updatedAt: nil,
                     messages: texts.enumerated().map { Message(id: "m\($0.offset)", role: .user, text: $0.element, createdAt: nil) })
    }

    // MARK: Kind

    @Test func kindIsYellow() {
        #expect(FindingKind.email.displayName == "Email address")
        #expect(FindingKind.email.severity == .caution)
        #expect(detector.detect(in: "jane.doe@fakemail-demo.com").first?.kind == .email)
    }

    // MARK: Accepted forms

    static let accepted: [(String, String)] = [
        // (text, expected match)
        ("jane.doe@fakemail-demo.com", "jane.doe@fakemail-demo.com"),                         // plain
        ("a_b+tag@mail.fakemail-demo.co.uk", "a_b+tag@mail.fakemail-demo.co.uk"),             // _ + and subdomains
        ("write to Jane.Doe@FakeMail-Demo.COM please", "Jane.Doe@FakeMail-Demo.COM"),         // mixed case, in a sentence
        ("mail me at jane@fakemail-demo.com.", "jane@fakemail-demo.com"),                     // sentence dot is not included
        ("(jane@fakemail-demo.com)", "jane@fakemail-demo.com"),                               // brackets
        ("<jane@fakemail-demo.com>", "jane@fakemail-demo.com"),                               // angle brackets
        ("email:jane@fakemail-demo.com", "jane@fakemail-demo.com"),                           // "email:" label
        ("mailto:jane@fakemail-demo.com", "jane@fakemail-demo.com"),                          // mailto link
        ("reach me at jane@fakemail-demo.com: thanks", "jane@fakemail-demo.com"),             // colon then space
        ("邮箱：jane@fakemail-demo.com", "jane@fakemail-demo.com"),                            // full-width colon
        ("jane%ops@fakemail-demo.io", "jane%ops@fakemail-demo.io"),                           // % in local part
        ("x1@fake-demo.abcdefghijklmnopqrstuvwx", "x1@fake-demo.abcdefghijklmnopqrstuvwx"),   // 24-letter last label
        (String(repeating: "a", count: 64) + "@fakemail-demo.com",
         String(repeating: "a", count: 64) + "@fakemail-demo.com"),                           // 64-char local part
        ("https://fake-site.com/?to=jane@fakemail-demo.com", "jane@fakemail-demo.com"),      // in a URL query, not user info
        ("https://fake-site.com/u/jane@fakemail-demo.com", "jane@fakemail-demo.com"),        // in a URL path
        ("https://fake-site.com/a jane@fakemail-demo.com", "jane@fakemail-demo.com"),        // URL before, then a space
        ("{\"url\":\"redis://:River22x@localhost\",\"to\":\"jane@fakemail-demo.com\"}", "jane@fakemail-demo.com"),   // the next text in code
        ("[\"https://fake-site.com\",\"jane@fakemail-demo.com\"]", "jane@fakemail-demo.com"),
        ("a=\"https://fake-site.com\";b=\"jane@fakemail-demo.com\"", "jane@fakemail-demo.com"),
        ("{\"u\":\"https://fake-site.com\",\"to\":[\"jane@fakemail-demo.com\"]}", "jane@fakemail-demo.com"),
        ("{'u':'redis://:River22x@localhost','to':'jane@fakemail-demo.com'}", "jane@fakemail-demo.com"),
        ("<a href=\"https://fake-site.com\">jane@fakemail-demo.com</a>", "jane@fakemail-demo.com"),
        ("p!ss jane@fakemail-demo.com", "jane@fakemail-demo.com"),                           // "!" in an earlier word
    ]

    @Test(arguments: accepted.indices)
    func acceptedForm(index: Int) {
        let (text, expected) = Self.accepted[index]
        #expect(matches(text) == [expected], "case \(index)")
    }

    @Test func severalAddressesInOneMessage() {
        let text = "jane@fakemail-demo.com, sam@fakemail-demo.org and lee@demo-fake.net"
        #expect(matches(text) == ["jane@fakemail-demo.com", "sam@fakemail-demo.org", "lee@demo-fake.net"])
    }

    // MARK: Rejected forms

    static let rejected: [String] = [
        // Not a valid address.
        "jane@fakemail-demo",                         // no dot in the domain
        "jane@fakemail-demo.c",                       // last label too short
        "jane@fakemail-demo.abcdefghijklmnopqrstuvwxy", // last label 25 letters
        "jane@fakemail-demo.c0m",                     // last label with a digit
        ".jane@fakemail-demo.com",                    // leading dot
        "jane.@fakemail-demo.com",                    // trailing dot in the local part
        "ja..ne@fakemail-demo.com",                   // double dot in the local part
        "jane@fakemail..demo.com",                    // double dot in the domain
        "jane@-fakemail.com",                         // label starts with "-"
        String(repeating: "a", count: 65) + "@fakemail-demo.com", // local part longer than 64
        "@fakemail-demo.com",                         // no local part
        "jane@",                                      // no domain
        "jané@fakemail-demo.com",                     // part of a longer (non-ASCII) word
        "jane@fakemail-demo.comé",                    // part of a longer word at the end
        "jane@fakemail-demo.com_x",                   // "_" joins it to a word
        "a@b@fakemail-demo.com",                      // two "@"
        // Placeholder domains.
        "jane@example.com", "jane@example.org", "jane@example.net", "jane@mail.example.com",
        "jane@fake.test", "jane@fake.invalid", "jane@fake.localhost", "jane@fake.example",
        // SSH / git remotes and ports.
        "git clone git@fakehost-demo.com:team/repo.git",
        "jane@fakehost-demo.com:8080",
        // URL credentials.
        "https://jane:hunter2@fakehost-demo.com/path",
        "postgres://admin:FakePass9@db.fakehost-demo.com:5432/app",
        "https://jane@fakehost-demo.com/repo",
        "https://user:p!ss@fakehost-demo.com",          // "!" in the password
        "https://user:pa$$word@fakehost-demo.com/x",    // "$" in the password
        "ftp://jane:f!ke$pw@files.fakehost-demo.com",   // both
        "see https://user:a!b$c@fakehost-demo.com now", // inside a sentence
        "https://user:p@ss@fakehost-demo.com",          // "@" in the password
        "https://user:p\"ss@fakehost-demo.com",         // a quote in the password
        "https://user:p'ss@fakehost-demo.com", "https://user:p<ss@fakehost-demo.com", "https://user:p>ss@fakehost-demo.com",
        // File names, version pins, scoped packages.
        "icon@2x.png", "logo@3x.jpg", "photo@large.jpeg", "anim@2x.gif", "img@dark.svg", "pic@small.webp",
        "theme@v2.css", "bundle@min.js", "data@v1.json", "notes@old.txt", "doc@final.pdf", "backup@full.zip",
        "npm i lodash@4.17.21",
        "npm i @scope/pkg",
        "npm i @scope/pkg@1.2.3",
        "npm i @scope/pkg@latest",
        // Empty input.
        "",
        "@",
        "@@@...",
    ]

    @Test(arguments: rejected.indices)
    func rejectedForm(index: Int) {
        #expect(matches(Self.rejected[index]).isEmpty, "case \(index)")
    }

    // MARK: Masking and grouping

    @Test func maskHidesTheNameKeepsTheDomain() {
        #expect(Masker.mask("jane.doe@fakemail-demo.com", kind: .email) == "***@fakemail-demo.com")
        #expect(Masker.mask("Jane@FakeMail-Demo.COM", kind: .email) == "***@fakemail-demo.com")
        #expect(Masker.mask("no-at-sign", kind: .email) == Masker.fullyHidden)
    }

    @Test func scannerMasksEmail() {
        let findings = Scanner(detectors: [EmailDetector()]).scan([userChat("c1", ["mail jane.doe@fakemail-demo.com"])])
        #expect(findings.map(\.maskedValue) == ["***@fakemail-demo.com"])
        #expect(findings.first?.severity == .caution)
    }

    @Test func sameAddressInDifferentCaseIsOneGroup() {
        let chats = [
            userChat("c1", ["Jane@FakeMail-Demo.com"]),
            userChat("c2", ["jane@fakemail-demo.com"]),
            userChat("c3", ["sam@fakemail-demo.com"]),
        ]
        let findings = Scanner(detectors: [EmailDetector()]).scan(chats)
        let report = ScanReport(conversations: chats, findings: findings)
        #expect(report.findingCount == 3)
        #expect(report.groups.count == 2)
        #expect(report.groups.first?.conversationIds == ["c1", "c2"])
        #expect(ValueFingerprint("Jane@X-Fake.com", kind: .email) == ValueFingerprint("jane@x-fake.com", kind: .email))
    }

    // MARK: Titles

    @Test func emailInATitleIsMasked() {
        #expect(Masker.maskTitle("Fake reply to jane@fakemail-demo.com", detectors: []) == "Fake reply to ***@fakemail-demo.com")
        let chat = userChat("c1", ["hello"], title: "Fake jane@fakemail-demo.com")
        let report = ScanReport(conversations: [chat], findings: Scanner(detectors: AIDataOwnershipCore.defaultDetectors).scan([chat]),
                                titleDetectors: [])
        let json = String(decoding: try! JSONEncoder().encode(report), as: UTF8.self)
        #expect(!json.contains("jane@"))
    }

    // MARK: Overlaps

    @Test func redMatchWinsOverEmail() {
        // The password detector takes the whole value; the email is not reported on top.
        let chat = userChat("c1", ["password: jane@fakemail-demo.com"])
        let findings = Scanner(detectors: AIDataOwnershipCore.defaultDetectors).scan([chat])
        #expect(findings.map(\.kind) == [.password])
    }

    // MARK: Report

    private func fakeExport(_ texts: [String]) -> Data {
        let nodes = texts.enumerated().map { i, text in
            #""u\#(i)": {"id": "u\#(i)", "parent": "\#(i == 0 ? "root" : "u\(i - 1)")", "children": [\#(i + 1 < texts.count ? "\"u\(i + 1)\"" : "")], "message": {"id": "u\#(i)", "author": {"role": "user"}, "create_time": 1768435200, "content": {"content_type": "text", "parts": ["\#(text)"]}}}"#
        }
        let json = #"[{"id": "c1", "title": "Fake contacts", "create_time": 1768435200, "current_node": "u\#(texts.count - 1)", "mapping": {"root": {"id": "root", "message": null, "parent": null, "children": ["u0"]}, "#
            + nodes.joined(separator: ", ") + "}}]"
        return Data(json.utf8)
    }

    static let threeEmails = ["jane@fakemail-demo.com", "sam.lee@fakemail-demo.org", "kim+news@demo-fake.net"]

    @Test func threeEmailsGiveScore94() throws {
        let report = try AIDataOwnershipCore.scanChatGPTExport(data: fakeExport(Self.threeEmails.map { "Fake: write to \($0)" }))
        #expect(report.findingCount == 3)
        #expect(report.findings.allSatisfy { $0.kind == .email && $0.severity == .caution })
        #expect(report.findingsBySeverity.first { $0.severity == .caution }?.count == 3)
        #expect(report.privacyScore == 94)
        #expect(report.privacyBand == .good)
        #expect(report.privacyBand?.displayName == "Good")
        #expect(report.topRedConversations.isEmpty)

        // No full address anywhere in the saved report.
        let json = String(decoding: try JSONEncoder().encode(report), as: UTF8.self)
        for email in Self.threeEmails { #expect(!json.contains(email), "report JSON leaked an address") }
        #expect(!String(describing: report).contains("jane@"))
    }

    @Test func redFindingStillCapsTheScore() throws {
        let texts = Self.threeEmails.map { "Fake: write to \($0)" } + ["Fake: my ssn is 123-45-6789"]
        let report = try AIDataOwnershipCore.scanChatGPTExport(data: fakeExport(texts))
        #expect(report.findingCount == 4)
        #expect(report.privacyScore == 59)
        #expect(report.privacyBand == .needsAttention)
    }

    // MARK: Speed

    /// About `bytes` of dots, "@" and long letter runs, with a few real-looking
    /// fake addresses so the match path runs too.
    private func noisyText(bytes: Int) -> String {
        let chunk = String(repeating: "a", count: 90) + "..@..@" + String(repeating: ".", count: 40)
            + "@" + String(repeating: "b", count: 70) + ".c@@ x.y@" + String(repeating: "z", count: 300)
            + " jane@fakemail-demo.com "
        return String(repeating: chunk, count: max(1, bytes / chunk.utf8.count))
    }

    private func bestTime(_ text: String, runs: Int = 3) -> Double {
        (0..<runs).map { _ in
            let start = Date()
            _ = detector.detect(in: text)
            return Date().timeIntervalSince(start)
        }.min() ?? 0
    }

    @Test func runTimeGrowsLinearly() {
        // Machine-independent: 4x more input should take about 4x longer
        // (doubling ~ doubling). Quadratic code would take ~16x. Allow 8x for noise.
        // A small floor stops a very fast small run from making the ratio jumpy.
        let smallText = noisyText(bytes: 250_000)
        let largeText = noisyText(bytes: 1_000_000)
        let small = max(bestTime(smallText), 0.002)
        let large = bestTime(largeText)
        #expect(large < small * 8, "250 KB: \(small) s, 1 MB: \(large) s")
        // Only the one real-looking fake address in each chunk is found.
        #expect(detector.detect(in: largeText).count == largeText.components(separatedBy: "jane@").count - 1)
    }
}
