import Foundation
import Testing
@testable import AIDataOwnershipCore

// Tests for issue #53: passwords written in more common ways.
// All data here is fake. "River#22" only copies the shape of a real password.

@Suite("Password detector: more forms (#53)")
struct PasswordFormsTests {
    let detector = PasswordDetector()

    /// Values the detector reports in `text` (as plain strings).
    private func found(in text: String) -> [String] {
        detector.detect(in: text).map { String(text[$0.range]) }
    }

    // MARK: Found now

    /// 1. JSON / YAML / quoted keys.
    @Test(arguments: [
        (#""password": "River#22""#, "River#22"),
        ("'password': 'River#22'", "River#22"),
        (#""passwd":"River#22""#, "River#22"),
        (#"password: "River#22""#, "River#22"),
        (#"{"user":"amy","password":"River#22"}"#, "River#22"),
        (#""password": "correct horse battery staple""#, "correct horse battery staple"), // spaces in quotes
        (#""password": "River#22", "remember": true"#, "River#22"),                     // stops at the quote
    ])
    func quotedKey(text: String, expected: String) {
        #expect(found(in: text) == [expected])
    }

    /// 2. Word and value with only a space (strict rule).
    @Test(arguments: [
        ("password River#22", "River#22"),
        ("pw River#22", "River#22"),
        ("my password RiverSide", "RiverSide"),   // mixed capitals count as a secret
        ("wifi password 48291037", "48291037"),
    ])
    func onlySpace(text: String, expected: String) {
        #expect(found(in: text) == [expected])
    }

    /// 3. Colon or dash after "is", or a dash/arrow alone.
    @Test(arguments: [
        ("password is: River#22", "River#22"),
        ("password is - River#22", "River#22"),
        ("password - River#22", "River#22"),
        ("password -> River#22", "River#22"),
    ])
    func dashOrColonAfterIs(text: String, expected: String) {
        #expect(found(in: text) == [expected])
    }

    /// 4. Short word "pw" and the plural.
    @Test(arguments: [
        ("pw: River#22", "River#22"),
        ("passwords: River#22", "River#22"),
        ("Passwords = River#22", "River#22"),
    ])
    func shortWordAndPlural(text: String, expected: String) {
        #expect(found(in: text) == [expected])
    }

    /// 5. The value first.
    @Test(arguments: [
        ("i use River#22 as my password", "River#22"),
        ("River#22 is my password", "River#22"),
        ("River#22 is my password.", "River#22"),
        ("ok, River#22 is my wifi password\nthanks", "River#22"),
        ("\"River#22\" is the password!", "River#22"),
    ])
    func valueFirst(text: String, expected: String) {
        #expect(found(in: text) == [expected])
    }

    /// 6. The value on the next line.
    @Test(arguments: [
        ("Password:\nRiver#22", "River#22"),
        ("my password:\nRiver#22", "River#22"),
        ("my password:\r\nRiver#22\r\nthanks", "River#22"),
        ("Password:\n  river22  \nok", "river22"),
    ])
    func nextLine(text: String, expected: String) {
        #expect(found(in: text) == [expected])
    }

    // MARK: Not a false alarm

    @Test(arguments: [
        "The password is incorrect",
        "password: string",
        "Password:\nThanks",
        "Password:\nPlease enter it",
        "compass: north",
        "password manager",
        "I use Python as my password manager",
        "pw reset",
        "password reset link",
        "password required",
        "a password is needed",
    ])
    func notReported(text: String) {
        #expect(found(in: text).isEmpty, "false alarm in: \(text)")
    }

    /// Placeholders stay ignored in every new form.
    @Test(arguments: [
        #""password": "<password>""#,
        #""password": "********""#,
        #""password": "changeme""#,
        #""password": "your_password""#,
        "pw <password>",
        "password is: changeme",
        "password -> your_password",
        "<password> is my password",
        "Password:\n********",
        "Password:\n{password1}",
    ])
    func placeholdersIgnored(text: String) {
        #expect(found(in: text).isEmpty, "placeholder reported in: \(text)")
    }

    /// More shapes the new forms must not pick up.
    @Test(arguments: [
        "Forgot Password Manager",                 // title word after a space
        "PASSWORD RESET",                          // all capitals is a plain word
        "the password wasn't accepted",            // contraction is not a symbol
        "pass Jessica the salt",                   // "pass" never uses the space-only form
        "pwd /home/fakeuser",                      // "pwd" never uses the space-only form
        "reset your password https://fake-demo.invalid/r?id=1", // a link, not a password
        "Password:\nwouldn't",                     // next line: apostrophe only
        "Password:\nRiverSide",                    // next line: capitals only
        "Password:\nRiver#22 thanks",              // next line: more than one word
        "Password:\n\nRiver#22",                   // next line is empty
        "password =\nRiver#22",                    // next line only after ":"
        "Sunshine is my password",                 // value first: capital alone is not enough
        "River#22 is my password manager",         // value first: "password" must end the phrase
        "River#22 is my passwords",                // value first: not the plural word
        "password is - read-only",                 // strict rule after "is -"
        "password - hello-world",                  // strict rule after " - "
        "password-protected file",                 // a dash joined to the word is not a separator
    ])
    func moreNegatives(text: String) {
        #expect(found(in: text).isEmpty, "false alarm in: \(text)")
    }

    // MARK: Masking and grouping

    /// One text per new form, each with the same fake value.
    static let allForms = [
        #""password": "River#22""#, "password River#22", "password is: River#22", "password -> River#22",
        "pw: River#22", "passwords: River#22", "River#22 is my password", "Password:\nRiver#22",
    ]

    private func chat(_ id: String, _ texts: [String]) -> Conversation {
        Conversation(id: id, title: "Fake chat", createdAt: nil, updatedAt: nil,
                     messages: texts.enumerated().map { i, text in
                         Message(id: "\(id)-m\(i)", role: .user, text: text, createdAt: nil)
                     })
    }

    @Test(arguments: allForms.indices)
    func maskedOutputHidesTheWholeValue(index: Int) throws {
        let text = Self.allForms[index]
        let findings = Scanner(detectors: AIDataOwnershipCore.defaultDetectors).scan([chat("c1", [text])])
        let finding = try #require(findings.first)
        #expect(findings.count == 1)
        #expect(finding.kind == .password)
        #expect(finding.maskedValue == "********")
        // Not even a part of the value is left in the masked text.
        for piece in ["River", "#22", "22", "Riv", "er#"] { #expect(!finding.maskedValue.contains(piece)) }
        // The report JSON doesn't contain the value either.
        let report = ScanReport(conversations: [chat("c1", [text])], findings: findings)
        let json = String(decoding: try JSONEncoder().encode(report), as: UTF8.self)
        #expect(!json.contains("River"))
    }

    @Test func maskedTitleHidesTheValue() {
        let masked = Masker.maskTitle(#"wifi {"password":"River#22"}"#, detectors: [])
        #expect(masked == #"wifi {"password":"********"}"#)
    }

    @Test func sameValueInTwoFormsIsCountedOnce() throws {
        let conversations = [chat("c1", [#"{"password": "River#22"}"#]), chat("c2", ["River#22 is my password"])]
        let findings = Scanner(detectors: AIDataOwnershipCore.redDetectors).scan(conversations)
        let report = ScanReport(conversations: conversations, findings: findings)
        #expect(report.findings.count == 2)
        #expect(report.groups.count == 1)
        #expect(try #require(report.groups.first).conversationCount == 2)
    }

    @Test func valueFoundByTwoFormsInOneMessageIsOneFinding() {
        // "River#22" follows "password:" and also comes before "is my password".
        #expect(found(in: "password: River#22 is my password") == ["River#22"])
    }

    // MARK: Speed

    /// About `bytes` of password words, quotes, colons and long letter runs,
    /// with one real-looking fake password per chunk so the match path runs too.
    private func noisyText(bytes: Int) -> String {
        let chunk = "password pw \"password\": \"" + String(repeating: "a", count: 120) + " pw:pw:"
            + String(repeating: "b", count: 300) + " 'pw' ' password: \n" + String(repeating: "c", count: 90)
            + " is my password manager \"pw\" -> \"" + String(repeating: "d", count: 250)
            + " password is - pw - x -> y password is " + String(repeating: " ", count: 500) + "\n"
            + "pw -> " + String(repeating: " ", count: 500) + "\npassword" + String(repeating: " ", count: 500) + "\n"
            + " password: River#22 \n"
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
        // Machine-independent: 4x more input should take about 4x longer.
        // Quadratic code would take ~16x. Allow 8x for noise; a small floor
        // stops a very fast small run from making the ratio jumpy.
        let smallText = noisyText(bytes: 250_000)
        let largeText = noisyText(bytes: 1_000_000)
        let small = max(bestTime(smallText), 0.002)
        let large = bestTime(largeText)
        #expect(large < small * 8, "250 KB: \(small) s, 1 MB: \(large) s")
        // The real-looking fake password in each chunk is still found. (Some
        // noise like `password: aaaa…` is a valid match under the old rules.)
        let values = found(in: largeText)
        #expect(values.filter { $0 == "River#22" }.count == largeText.components(separatedBy: "River#22").count - 1)
        #expect(values.allSatisfy { !$0.contains("\n") && $0.count <= 400 })   // values never cross a line
    }

    /// A password word followed by a long run of spaces (or tabs) and a line
    /// break: nothing to report, and the scan time must grow linearly with
    /// the run length. Indices: 0 = "password" + spaces, 1 = "pw" + spaces,
    /// 2 = "password" + tabs, 3 = "pw ->" + spaces.
    @Test(arguments: 0..<4)
    func longSpaceRunGrowsLinearly(index: Int) {
        let (word, space) = [("password", " "), ("pw", " "), ("password", "\t"), ("pw ->", " ")][index]
        let smallText = word + String(repeating: space, count: 50_000) + "\n"
        let largeText = word + String(repeating: space, count: 200_000) + "\n"
        #expect(found(in: largeText).isEmpty)
        let small = max(bestTime(smallText), 0.002)
        let large = bestTime(largeText)
        #expect(large < small * 8, "50,000 spaces: \(small) s, 200,000 spaces: \(large) s")
    }
}
