import Foundation
import Testing
@testable import AIDataOwnershipCore

// Tests for issue #41: fewer password false alarms, and the same value
// counted once while different values are counted separately.
// All data here is fake. Fake passwords only copy the *shape* of real ones.

// MARK: - Part 1: fewer false alarms

@Suite("Password detector: false alarms (#41)")
struct PasswordFalseAlarmTests {
    let detector = PasswordDetector()

    /// Values the detector reports in `text` (as plain strings).
    private func found(in text: String) -> [String] {
        detector.detect(in: text).map { String(text[$0.range]) }
    }

    @Test(arguments: [
        // The three rows from the issue table.
        #"entity "User" { username: string  password: string }"#, // code type
        "PWD = status(i think it shows the folder)",                // Linux pwd notes
        "Enter the password (note: the password is case-sensitive)", // hyphenated plain word
        // More of the same shapes.
        "password: String;",              // type, any case, punctuation trimmed
        "password: string?",              // optional type (Swift/TypeScript)
        "password = null",
        "password: Boolean",
        "password: \"hashed\"",           // quoted type word
        "the password is read-only",      // hyphenated plain word after "is"
        "pass: built-in",                 // "pass" + hyphenated plain word
        "pwd = something",                // "pwd" + plain lowercase word
        "you pass = nothing",             // "pass" + plain lowercase word
    ])
    func notReported(text: String) {
        #expect(found(in: text).isEmpty, "false alarm in: \(text)")
    }

    @Test(arguments: [
        (#"wifi password: "Zq7!fakeNet""#, "Zq7!fakeNet"),   // from the issue table
        ("my password is Sunny-2031", "Sunny-2031"),          // from the issue table
        ("password: fake-secret", "fake-secret"),             // ":" after "password" stays loose
        ("pwd=Fake-dir9", "Fake-dir9"),                       // "pwd" with a real-looking value
        ("pass: fake!wifi", "fake!wifi"),                     // "pass" with a real symbol
        ("the password is read-only7", "read-only7"),         // a digit makes it count
        ("password: stringy99", "stringy99"),                 // only the WHOLE value is a type word
    ])
    func stillReported(text: String, expected: String) {
        #expect(found(in: text) == [expected])
    }

    @Test func looksLikeASecretIgnoresHyphensAndBrackets() {
        #expect(!PasswordDetector.looksLikeASecret("case-sensitive"))
        #expect(!PasswordDetector.looksLikeASecret("status(i"))
        #expect(PasswordDetector.looksLikeASecret("case_sensitive"))   // "_" is a real symbol
        #expect(PasswordDetector.looksLikeASecret("Case-sensitive"))   // capital letter
    }

    /// A long line of hyphenated words must not slow the detector down.
    @Test func longHyphenatedValueIsIgnoredQuickly() {
        let long = "the password is " + String(repeating: "word-", count: 5_000) + "end"
        #expect(found(in: long).isEmpty)
    }
}

// MARK: - Part 2: same value once, different values separately

@Suite("Scan report: groups by unique value (#41)")
struct FindingGroupTests {

    private func chat(_ id: String, _ texts: [String]) -> Conversation {
        Conversation(id: id, title: "Fake chat", createdAt: nil, updatedAt: nil,
                     messages: texts.enumerated().map { i, text in
                         Message(id: "\(id)-m\(i)", role: .user, text: text, createdAt: nil)
                     })
    }

    private func report(_ conversations: [Conversation]) -> ScanReport {
        let findings = Scanner(detectors: AIDataOwnershipCore.redDetectors).scan(conversations)
        return ScanReport(conversations: conversations, findings: findings)
    }

    @Test func samePasswordInThreeChatsIsOneGroup() throws {
        let report = report((1...3).map { chat("c\($0)", ["my password is FakePass1"]) })

        #expect(report.findings.count == 3)              // every place is still listed
        #expect(report.groups.count == 1)
        let group = try #require(report.groups.first)
        #expect(group.kind == .password)
        #expect(group.maskedValue == "********")
        #expect(group.conversationCount == 3)
        #expect(group.conversationIds == ["c1", "c2", "c3"])
        #expect(group.findingIndices == [0, 1, 2])
        #expect(group.findingCount == 3)
    }

    @Test func samePasswordTwiceInOneChatCountsOneChat() throws {
        let report = report([chat("c1", ["password: FakePass1", "again, password: FakePass1"])])
        let group = try #require(report.groups.first)
        #expect(report.groups.count == 1)
        #expect(group.conversationCount == 1)
        #expect(group.findingCount == 2)
    }

    @Test func twoDifferentPasswordsAreTwoGroups() {
        let report = report([
            chat("c1", ["my password is FakePass1"]),
            chat("c2", ["my password is OtherFake2"]),
            chat("c3", ["my password is FakePass1"]),
        ])
        #expect(report.groups.count == 2)
        #expect(report.groups.allSatisfy { $0.maskedValue == "********" })
        #expect(report.groups.map(\.conversationIds) == [["c1", "c3"], ["c2"]])

        // The score counts 2 unique red findings: 100 - 2 × 10 = 80, capped to 59.
        let redGroups = report.groups.filter { $0.severity == .danger }
        #expect(redGroups.count == 2)
        #expect(report.privacyScore == 59)
        #expect(ScanReport.privacyScore(conversationCount: 3, scannedMessageCount: 3, groups: report.groups) == 59)
    }

    /// Below the cap the difference shows in the number: six different fake
    /// passwords are six red findings (100 - 60 = 40); the same password in
    /// six chats is one (90, capped to 59). Before #41 both gave 59.
    @Test func scoreCountsEachUniqueSecretOnce() {
        let different = report((1...6).map { chat("c\($0)", ["my password is FakePass\($0)"]) })
        let same = report((1...6).map { chat("c\($0)", ["my password is FakePass1"]) })
        #expect(different.groups.count == 6)
        #expect(different.privacyScore == 40)
        #expect(same.groups.count == 1)
        #expect(same.privacyScore == 59)
    }

    /// The same fake SSN written two ways is one value.
    @Test func sameSSNWrittenTwoWaysIsOneGroup() throws {
        let report = report([chat("c1", ["my SSN is 123-45-6789"]), chat("c2", ["SSN 123 45 6789"])])
        #expect(report.findings.count == 2)
        #expect(report.groups.count == 1)
        #expect(try #require(report.groups.first).conversationCount == 2)
    }

    @Test func differentKindsNeverShareAGroup() {
        let report = report([chat("c1", ["my SSN is 123-45-6789 and password: FakePass1"])])
        #expect(Set(report.groups.map(\.kind)) == [.ssn, .password])
    }

    /// Findings made by hand (tests, app previews) have no fingerprint:
    /// they are grouped by kind + masked value, like before.
    @Test func handMadeFindingsGroupByMaskedValue() {
        func finding(_ chat: String, _ masked: String) -> Finding {
            Finding(kind: .ssn, severity: .danger, conversationId: chat, messageId: "m", role: .user,
                    maskedValue: masked, range: "x".startIndex..<"x".endIndex)
        }
        let conversations = [chat("a", ["fake"]), chat("b", ["fake"])]
        let report = ScanReport(conversations: conversations, findings: [
            finding("a", "***-**-6789"), finding("b", "***-**-6789"), finding("b", "***-**-7890"),
        ])
        #expect(report.groups.map(\.conversationIds) == [["a", "b"], ["b"]])
    }

    @Test func noFindingsMeansNoGroups() {
        #expect(report([chat("c1", ["hello"])]).groups.isEmpty)
        #expect(ScanReport(conversations: [], findings: []).groups.isEmpty)
    }

    // MARK: Nothing leaks

    @Test func reportJSONHasNoRawValueOrFingerprint() throws {
        let secrets = ["FakePass1", "OtherFake2", "123-45-6789"]
        let report = report([chat("c1", ["my password is FakePass1", "my password is OtherFake2"]),
                             chat("c2", ["my SSN is 123-45-6789"])])
        let json = String(decoding: try JSONEncoder().encode(report), as: UTF8.self)
        for secret in secrets { #expect(!json.contains(secret), "report JSON leaked a value") }
        #expect(!json.lowercased().contains("fingerprint"))

        // Round trip: groups survive a cache save/load.
        let decoded = try JSONDecoder().decode(ScanReport.self, from: Data(json.utf8))
        #expect(decoded.groups == report.groups)
    }

    @Test func fingerprintIsNeverPrinted() throws {
        let finding = try #require(Scanner(detectors: [PasswordDetector()])
            .scan([chat("c1", ["password: FakePass1"])]).first)
        let fingerprint = try #require(finding.valueFingerprint)

        #expect(String(describing: fingerprint) == "ValueFingerprint(hidden)")
        #expect(String(reflecting: fingerprint) == "ValueFingerprint(hidden)")
        #expect(Mirror(reflecting: fingerprint).children.isEmpty)

        // Printing or dumping a finding shows neither the value nor the hash numbers.
        var dumped = ""
        dump(finding, to: &dumped)
        for text in [String(describing: finding), String(reflecting: finding), dumped] {
            #expect(!text.contains("FakePass1"))
            #expect(!text.contains("first:") && !text.contains("second:"))
        }
    }

    @Test func fingerprintNormalizesNumbersButNotPasswords() {
        #expect(ValueFingerprint("123-45-6789", kind: .ssn) == ValueFingerprint("123 45 6789", kind: .ssn))
        #expect(ValueFingerprint("4111 1111 1111 1111", kind: .creditCard)
                == ValueFingerprint("4111-1111-1111-1111", kind: .creditCard))
        #expect(ValueFingerprint("Sunny-2031", kind: .password) != ValueFingerprint("sunny2031", kind: .password))
        #expect(ValueFingerprint("FakePass1", kind: .password) != ValueFingerprint("FakePass2", kind: .password))
    }

    // MARK: Secrets are case-sensitive (review feedback on #44)

    /// Two fake API keys that differ only in case are two different keys.
    @Test func apiKeysDifferingOnlyInCaseAreTwoGroups() {
        let upper = "sk-proj-FAKEKEYabcdefghij1234567890"
        let lower = "sk-proj-fakekeyabcdefghij1234567890"
        let report = report([chat("c1", ["my key is \(upper)"]), chat("c2", ["my key is \(lower)"])])
        #expect(report.findings.map(\.kind) == [.apiKey, .apiKey])
        #expect(report.groups.count == 2)
        #expect(ValueFingerprint(upper, kind: .apiKey) != ValueFingerprint(lower, kind: .apiKey))
    }

    /// API keys are not stripped: a dash or underscore is part of the key.
    @Test func apiKeysAreKeptExactlyAsTyped() {
        #expect(ValueFingerprint("sk-fake_key_1234567890abcdef", kind: .apiKey)
                != ValueFingerprint("sk-fakekey1234567890abcdef", kind: .apiKey))
        #expect(ValueFingerprint("sk-fake_key_1234567890abcdef", kind: .apiKey)
                == ValueFingerprint("sk-fake_key_1234567890abcdef", kind: .apiKey))
    }

    /// Private keys only lose whitespace: the same fake block with other line
    /// breaks is one key, but a change in case is a different key.
    @Test func privateKeysOnlyStripWhitespace() {
        let block = "-----BEGIN RSA PRIVATE KEY-----\nFAKEabc123\nFAKEdef456\n-----END RSA PRIVATE KEY-----"
        let rewrapped = "-----BEGIN RSA PRIVATE KEY-----\r\n  FAKEabc123FAKEdef456 \r\n-----END RSA PRIVATE KEY-----"
        let otherCase = "-----BEGIN RSA PRIVATE KEY-----\nfakeabc123\nfakedef456\n-----END RSA PRIVATE KEY-----"
        #expect(ValueFingerprint(block, kind: .privateKey) == ValueFingerprint(rewrapped, kind: .privateKey))
        #expect(ValueFingerprint(block, kind: .privateKey) != ValueFingerprint(otherCase, kind: .privateKey))
    }
}
