import Foundation
import Testing
@testable import AIDataOwnershipCore

// Tests for issue #54: fewer false alarms in code and ordinary sentences.
// All data here is fake. "River#22" only copies the shape of a real password.

@Suite("Password detector: fewer false alarms (#54)")
struct PasswordCodeAndSentenceTests {
    let detector = PasswordDetector()

    /// Values the detector reports in `text` (as plain strings).
    private func found(in text: String) -> [String] {
        detector.detect(in: text).map { String(text[$0.range]) }
    }

    // MARK: No finding

    /// Code that reads or passes a password.
    static let codeLines = [
        #"password = input("Enter password: ")"#,
        "password = getpass.getpass()",
        #"password = prompt("Password")"#,
        #"password = os.environ["DB_PASSWORD"]"#,
        "password = process.env.DB_PASSWORD",
        "password: env.DB_PASSWORD",
        "self.password = password",
        "this.password = config.password",
        "user.password = form.password",
    ]

    /// Type annotations.
    static let typeLines = [
        "password: Optional[str]",
        "password: str | None",
        "password: List[str]",
        "password: SecretStr",
    ]

    /// Ordinary sentences with "is". The lowercase lines are already skipped by
    /// the strict rule (no capital, digit or symbol). The lines with a capital
    /// letter or digit after "is" are skipped only by the state-word rule
    /// (the value or the next word is a state word like "Stored" or "too").
    static let sentences = [
        // Skipped by the strict rule.
        "password is bcrypt-encrypted",
        "password is stored in the vault",
        "the password is too short",
        "password is correct",
        // Skipped by the state-word rule.
        "the password is SHA256 hashed",
        "your password is Expired",
        "password is Invalid",
        "password is Stored in the vault",
        "password is Correct",
        // "Too" alone is under the 6-character minimum, so a longer word
        // before "too" is what tests the next-word part of the rule.
        "the password is Really too short",
        // Every part joined by "-" is a state word.
        "password is Bcrypt-Encrypted",
    ]

    @Test(arguments: codeLines.indices)
    func codeIsNotAPassword(index: Int) {
        #expect(found(in: Self.codeLines[index]).isEmpty)
    }

    @Test(arguments: typeLines.indices)
    func typeAnnotationIsNotAPassword(index: Int) {
        #expect(found(in: Self.typeLines[index]).isEmpty)
    }

    @Test(arguments: sentences.indices)
    func ordinarySentenceIsNotAPassword(index: Int) {
        #expect(found(in: Self.sentences[index]).isEmpty)
    }

    /// More code shapes: nested generics, a numeric index, other code objects.
    @Test(arguments: [
        "password = sys.argv[1]",
        "password: Optional[List[str]]",
        "password = settings.DB_PASSWORD;",
        "password = request.form.get(field)",
        "password = args.password",
        "password = data['pw']",
        "password = read_secret()",
        "PASSWORD is Required",
        "the password is NOT set",
        "your password is \"Expired\".",
        "password is MD5",
    ])
    func moreNegatives(text: String) {
        #expect(found(in: text).isEmpty)
    }

    // MARK: Still found

    @Test(arguments: [
        ("password: River#22", "River#22"),
        ("password=River#22", "River#22"),
        (#"PASSWORD="River#22""#, "River#22"),
        ("my password is River#22", "River#22"),
        ("password is Expired2024!", "Expired2024!"),
        ("DB_PASSWORD=s3cr3t-value", "s3cr3t-value"),
        (#"password = "hunter22!""#, "hunter22!"),
        // Quoted code-like values are reported: quotes mean a string.
        (#"password = "getpass()x1""#, "getpass()x1"),
        (#"password = 'self.River#22'"#, "self.River#22"),
        // Only starts with a state word.
        ("password is Sha256#cat", "Sha256#cat"),
        // Only one part joined by "-" is a state word.
        ("password is Hashed-River#22", "Hashed-River#22"),
        // A digit after "(" is not a function call.
        ("password: Hunter(22)!", "Hunter(22)!"),
        // The next word is on the next line, so it doesn't count.
        ("password is River#22\nexpired", "River#22"),
    ])
    func stillFound(text: String, expected: String) {
        #expect(found(in: text) == [expected])
    }

    // MARK: Next word after "is"

    /// A value with a digit or a symbol is reported even when the next word
    /// is a state word: the next-word rule only applies to letters-only values.
    @Test(arguments: [
        ("my password is River#22 too", "River#22"),
        ("my password is Harbor2024 now expired", "Harbor2024"),
        ("the password is Hashed-River#22 too", "Hashed-River#22"),
        ("password is Harbor2024 expired", "Harbor2024"),
    ])
    func valueWithDigitOrSymbolIgnoresNextWord(text: String, expected: String) {
        #expect(found(in: text) == [expected])
    }

    /// A letters-only value before a state word, or a value that is a state
    /// word itself, still gives no finding.
    @Test(arguments: [
        "the password is Really too short",
        "the password is SHA256 hashed",
        "password is Bcrypt-Encrypted",
        "the password is Currently expired",
    ])
    func plainWordBeforeStateWordIsNotAPassword(text: String) {
        #expect(found(in: text).isEmpty)
    }

    /// Everything the #53 tests added is still found.
    @Test(arguments: PasswordFormsTests.allForms.indices)
    func formsFromIssue53StillFound(index: Int) {
        #expect(found(in: PasswordFormsTests.allForms[index]) == ["River#22"])
    }

    // MARK: A whole chat

    /// 50 normal sentences and code lines with the word "password".
    static let normalChat: [String] = {
        let extra = [
            "I forgot my password again",
            "How do I reset a password in Django?",
            "The password manager is great",
            "password: string",
            "password = None",
            "if password == confirm_password:",
            "def check(password: str) -> bool:",
            "hashed = bcrypt.hashpw(password, salt)",
            "return password",
            "let password = try keychain.read(account)",
            "password = hash_password(raw)",
            "password = config['db']['password']",
            "password = self._password",
            "password: Optional[SecretStr] = None",
            "The password is Weak, use a longer one",
            "Your password is Strong",
            "password is Saved",
            "the password is PLAINTEXT in the db",
            "password is Argon2 hashed",
            "password is Salted and hashed",
            "Make sure the password is Valid",
            "the password is Missing from the form",
            "password is Wrong",
            "password is Incorrect",
            "the password is SHA512",
            "password is scrypt hashed",
            "password is PBKDF2",
            "Password: <your password>",
            "password = os.getenv(\"PW\")",
            "password = params.password",
            "password = data.password",
            "password: args.pw",
            "pw = input(\"pw: \")",
            "passwd = getpass.getpass(prompt)",
            "password = request.json[\"password\"]",
            "password = form.cleaned_data[\"password\"]",
            "password = this.state.password",
            "password = user.get_password()",
        ]
        return codeLines + typeLines + sentences + extra
    }()

    @Test func normalChatHasNoFindings() {
        #expect(Self.normalChat.count >= 50)
        for line in Self.normalChat {
            #expect(found(in: line).isEmpty, "found something in: \(line)")
        }
        // And all lines as one message.
        #expect(found(in: Self.normalChat.joined(separator: "\n")).isEmpty)
    }

    // MARK: Output

    @Test func maskedOutputHidesTheWholeValue() throws {
        let text = "password = os.environ[\"X\"]\nmy password is Expired2024!"
        let conversation = Conversation(id: "c1", title: "Fake chat", createdAt: nil, updatedAt: nil,
                                        messages: [Message(id: "m1", role: .user, text: text, createdAt: nil)])
        let findings = Scanner(detectors: AIDataOwnershipCore.defaultDetectors).scan([conversation])
        let finding = try #require(findings.first)
        #expect(findings.count == 1)
        #expect(finding.maskedValue == "********")
        let report = ScanReport(conversations: [conversation], findings: findings)
        let json = String(decoding: try JSONEncoder().encode(report), as: UTF8.self)
        for piece in ["Expired2024", "2024!"] { #expect(!json.contains(piece)) }
    }

    // MARK: Speed

    private func codeText(bytes: Int) -> String {
        let chunk = Self.normalChat.joined(separator: "\n") + "\n"
            + "password = f(" + String(repeating: "a", count: 400) + "\n"
            + "password = x[" + String(repeating: "b", count: 400) + "\n"
            + "password = self." + String(repeating: "c.", count: 200) + "\n"
            + "password is " + String(repeating: " ", count: 300) + "Expired\n"
            + "password: River#22\n"
        return String(repeating: chunk, count: max(1, bytes / chunk.utf8.count))
    }

    private func bestTime(_ text: String, runs: Int = 3) -> Double {
        (0..<runs).map { _ in
            let start = Date()
            _ = detector.detect(in: text)
            return Date().timeIntervalSince(start)
        }.min() ?? 0
    }

    @Test func codeLinesRunTimeGrowsLinearly() {
        // 4x more input should take about 4x longer; quadratic code ~16x.
        let smallText = codeText(bytes: 250_000)
        let largeText = codeText(bytes: 1_000_000)
        let small = max(bestTime(smallText), 0.002)
        let large = bestTime(largeText)
        #expect(large < small * 8, "250 KB: \(small) s, 1 MB: \(large) s")
        // Only the one fake password per chunk is found.
        let values = found(in: largeText)
        #expect(values.count == largeText.components(separatedBy: "River#22").count - 1)
        #expect(values.allSatisfy { $0 == "River#22" })
    }
}
