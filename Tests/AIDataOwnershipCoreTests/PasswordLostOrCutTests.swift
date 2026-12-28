import Foundation
import Testing
@testable import AIDataOwnershipCore

// Tests for issue #78: values that were lost, cut or too long when two password
// words, a key name, a leading mark or a quote stand next to each other.
// All values are fake.

@Suite("Password detector: values lost or cut (#78)")
struct PasswordLostOrCutTests {
    let detector = PasswordDetector()

    /// Values the detector reports in `text` (as plain strings).
    private func found(in text: String) -> [String] {
        detector.detect(in: text).map { String(text[$0.range]) }
    }

    // MARK: The table of the issue

    @Test(arguments: [
        ("password password: fakepass", "fakepass"),
        ("wifi password pass: fakewifi42", "fakewifi42"),
        ("Password Passcode: 482913", "482913"),
        ("my password is -abc12", "-abc12"),
        ("my password is -Fake99x", "-Fake99x"),
        ("my password is :Fake99x", ":Fake99x"),
        (#"password: "Ab1!"xyz789"#, #"Ab1!"xyz789"#),
        ("login password DB_PASSWORD=fakedbvalue", "fakedbvalue"),
        ("password=River#22 is my password", "River#22"),
        ("Password:\nPASSWORD=Fake_Value_99", "Fake_Value_99"),
        (#"password: "FakePass1, user: "amy""#, "FakePass1"),
        (#"{"password": "MyFakeLong\"Pass99"}"#, #"MyFakeLong\"Pass99"#),
    ])
    func issueTable(text: String, expected: String) {
        #expect(found(in: text) == [expected])
    }

    // MARK: More of the same shapes

    @Test(arguments: [
        ("password password River#22", "River#22"),
        ("wifi password password is River#22", "River#22"),
        ("the password is password: River#22", "River#22"),
        ("pass password: River#22", "River#22"),
        ("Password:\nPasscode:\nRiver#22", "River#22"),
        ("pw: pw: pw: pw: pw: River#22", "River#22"),
    ])
    func twoPasswordWords(text: String, expected: String) {
        #expect(found(in: text) == [expected])
    }

    @Test(arguments: [
        ("password: DB_PASSWORD=River#22", "River#22"),
        ("login password DB_PASSWORD = fakedbvalue", "fakedbvalue"),
        ("login password API_PASS=fakeapi99", "fakeapi99"),
        ("login password db_password=fakedbvalue", "fakedbvalue"),
        ("mysql password --password=River#22", "River#22"),
        (#"password DB_PASSWORD="my fake phrase1""#, "my fake phrase1"),
        (#"config password {"password":"River#22"}"#, "River#22"),
        (#""password":"River#22" is my password"#, "River#22"),
        ("login password MY_DB_PASSWORD=River#22", "River#22"),          // two names before the word
        ("login password MY-DB-PASSWORD=River#22", "River#22"),
        ("login password my-db-password=River#22", "River#22"),
        ("login password $PASSWORD=River#22", "River#22"),
        ("login password (password=River#22)", "River#22"),
        // The short words alone need a space, a quote or "--".
        ("password: pass: River#22", "River#22"),
        ("password: pass = River#22", "River#22"),
        ("mysql password --pass=River#22", "River#22"),
        (#"config password {"pass":"River#22"}"#, "River#22"),
        (#"password: pw="River#22""#, "River#22"),
        ("password: Pass:word2024", "Pass:word2024"),
        ("password: Pass=2024!abc", "Pass=2024!abc"),
        ("password: Pw:Secret99", "Pw:Secret99"),
        ("password: Pwd:Secret99", "Pwd:Secret99"),
        ("my password is Pass:Fake99x", "Pass:Fake99x"),
        ("password: $Pass=w0rd99", "$Pass=w0rd99"),
        ("password: (Pass=w0rd99)", "Pass=w0rd99"),
        ("password: `Pass:word2024`", "Pass:word2024"),
        // Not a key name, or nothing to report after it: the value stays whole.
        ("password: Blue_pass:Fake99", "Blue_pass:Fake99"),
        ("password: sunny_pass:word99", "sunny_pass:word99"),
        ("password pass=word1", "pass=word1"),
        (#"password: "pass: River#22""#, "pass: River#22"),
    ])
    func keyNameBeforeTheValue(text: String, expected: String) {
        #expect(found(in: text) == [expected])
    }

    /// A ":" or "-" that touches "is" or has a space after it is a separator.
    @Test(arguments: [
        "password is:River#22", "password is-River#22", "password is : River#22",
        "password is - River#22", "password is -> River#22", "password is ->River#22",
    ])
    func markAfterIsCanBeASeparator(text: String) {
        #expect(found(in: text) == ["River#22"])
    }

    /// Before a quote or a "(" the mark is a separator too, even after a space.
    @Test(arguments: [
        (#"my password is :"River#22""#, "River#22"),
        (#"my password is -"River#22""#, "River#22"),
        (#"my password is :"my fake phrase1""#, "my fake phrase1"),
        (#"my password is -"my fake phrase1""#, "my fake phrase1"),
        ("my password is :'my fake phrase1'", "my fake phrase1"),
        ("my password is :(River#22)", "River#22"),
        ("my password is -(River#22)", "River#22"),
        ("my password is :`River#22`", "River#22"),
        ("my password is -`River#22`", "River#22"),
    ])
    func markBeforeAQuoteIsASeparator(text: String, expected: String) {
        #expect(found(in: text) == [expected])
    }

    @Test(arguments: [
        // 6 characters in the quotes are a whole password, 5 are not.
        (#"password: "abcde"fghij"#, #"abcde"fghij"#),
        (#"password: "abcdef"ghij"#, "abcdef"),
        (#"password: "FakePass1"xyz789"#, "FakePass1"),
        (#"password: "River#22"2FA is on"#, "River#22"),
        (#"password: 'Ab1!'xyz"#, "Ab1!'xyz"),
        (#"password: 'abc'def99"#, "abc'def99"),
        // Glued text that starts with a password word is the next value.
        ("password='no'password: River#22", "River#22"),
        (#"password: "abc"passcode: Str0ng99"#, "Str0ng99"),
        (#"password: "abc"DB_PASSWORD: Str0ng99"#, "Str0ng99"),
        (#"password: "abc"password River#22"#, "River#22"),
        (#"password: "Ab1!"pass99"#, #"Ab1!"pass99"#),                          // not the word alone
    ])
    func gluedText(text: String, expected: String) {
        #expect(found(in: text) == [expected])
    }

    @Test(arguments: [
        (#"password: "River#22"and more"#, "River#22"),                          // a missing space
        (#"<input password="River#22"id="x1">"#, "River#22"),                    // the next attribute
        (#"{"password": "FakePass1, "user": "amy"}"#, "FakePass1"),
        (#"password: "FakePass1 user="amy""#, "FakePass1"),
        (#"password: "correct horse battery, user: "amy""#, "correct horse battery"),
        ("password: 'Fake\\'s99x'", "Fake\\'s99x"),
        // The "\" is the last character of the value.
        (#"password: "River#22\", user: "amy""#, #"River#22\"#),
        (#"password: "River#22\" and "hello""#, #"River#22\"#),
        (#"{"password": "River#22\\"}"#, #"River#22\\"#),
        // A short quoted part: the glued letters belong to it, even without a digit.
        (#"password: "Ab1!"xyzabc"#, #"Ab1!"xyzabc"#),
        // The last word looks like a name, but the "," shows that the quote closes.
        (#"{"password": "my fake1 pin:", "user": 1}"#, "my fake1 pin"),
        (#"{"password": "my fake1 pin:"}"#, "my fake1 pin"),
        // The value ends at the first name after a comma, or at the next quote.
        (#"password: "FakePass1, id: 5, user: "amy""#, "FakePass1"),
        (#"password: "FakePass1 "hello" there"#, "FakePass1"),
        // Doubled quotes, as in a CSV file.
        (#"password: ""River#22"""#, "River#22"),
    ])
    func quotes(text: String, expected: String) {
        #expect(found(in: text) == [expected])
    }

    /// At most 200 characters are read inside quotes or glued to them.
    @Test func veryLongTextIsNotPartOfTheValue() {
        let words = String(repeating: "word ", count: 60)
        #expect(found(in: "password: \"River#22 \(words)\"") == ["River#22"])
        let glued = String(repeating: "a1", count: 150)
        #expect(found(in: "password: \"Ab1!\"\(glued)").isEmpty)
    }

    /// The limit for quoted text, exactly: 200 characters are read, 201 are not
    /// (then the value ends at the first space, like one without quotes).
    @Test func quotedValueOf200And201Characters() {
        let longest = "River#22 " + String(repeating: "a", count: 191)
        #expect(longest.count == 200)
        #expect(found(in: "password: \"\(longest)\"") == [longest])
        #expect(found(in: "password: \"\(longest)a\"") == ["River#22"])
    }

    @Test func twoPasswordsInOneLine() {
        #expect(found(in: "password pass=word1 and password: Other#33") == ["pass=word1", "Other#33"])
    }

    @Test func passwordAfterAnUnclosedQuoteIsFoundToo() {
        #expect(found(in: #"password: "FakePass1, pw: "Other#33""#) == ["FakePass1", "Other#33"])
    }

    // MARK: No finding

    @Test(arguments: [
        // From the issue.
        #"password = input("Password: ")"#,
        #"password = os.environ["DB_PASSWORD"]"#,
        "self.password = password",
        "password: Optional[str]",
        "the password is SHA256 hashed",
        "password password",
        // A second password word with nothing to report after it.
        "password password: string",
        "password password: Optional[str]",
        "Change password password reset",
        "PASSWORD=password PORT=5432",
        #"password = input("Password: ").strip()"#,
        "password: ${DB_PASSWORD:-changeme}",
        #"password: "<enter password above>""#,
        "password pass://vault/item1",
        // The rules for a value after "is" look at the text after the mark.
        "my password is -sunshine",
        "my password is :smile:",
        "my password is -Expired",
        "my password is -Really too short",
        "my password is -getpass()",
        "my password is :password",
        "my password is :<password>",
        "my password is -String",
        // An apostrophe is not a closing quote with text glued to it.
        "password: 'doesn't work'",
        "password: 'I can't say'",
        "password: '5 o'clock'",
        "pw=', it's ok",
        // Glued text with < > ' " or = is not a part of the short quoted value.
        #"password: "Ab1!"xyz<br>"#,
        #"password: "Ab1!"xyz</"#,
        #"password: "Ab1!"xyz>abc"#,
        #"password: "Ab1!"xyz'abc"#,
        #"password: "Ab1!"xyz"abc"#,
        #"password: "Ab1!"id=x1234"#,
        // Empty quotes before the next value.
        #"password: "", user: "amy1""#,
    ])
    func notReported(text: String) {
        #expect(found(in: text).isEmpty, "false alarm in: \(text)")
    }

    // MARK: Speed

    /// Long runs of one piece of text. A piece without a space makes one very
    /// long word, which must not be read again for each password word in it.
    static let repeatedPieces = [
        "password ", "password: ", "password:", "pw:pw=", "DB_PASSWORD=", "a_pw:x",
        "\"", "password: \"", "password:\"", "\"password\":", "password: \"a\"b1", "password \"a, user: ",
        "\\", "password: \"\\\\", "password:\"\\\"", "password is -", "password:\n", "'",
        "pw:pw:\"x\"", "pw:'pw:\"", "password=\\\" ",
    ]

    /// Seconds of work done by this thread. Waiting for a free processor does
    /// not count, so other tests that run at the same time change it very little.
    private func threadTime() -> Double {
        var now = timespec()
        clock_gettime(CLOCK_THREAD_CPUTIME_ID, &now)
        return Double(now.tv_sec) + Double(now.tv_nsec) / 1_000_000_000
    }

    private func time(_ text: String) -> Double {
        let start = threadTime()
        _ = detector.detect(in: text)
        return threadTime() - start
    }

    /// 8x more text should take about 8x longer. Quadratic code takes 64x.
    @Test(arguments: repeatedPieces.indices)
    func runTimeGrowsLinearly(index: Int) {
        func text(_ length: Int) -> String {
            let piece = Self.repeatedPieces[index]
            return "password: \"" + String(repeating: piece, count: length / piece.count)
        }
        let smallText = text(25_000)
        let largeText = text(200_000)
        var small = Double.infinity
        var large = Double.infinity
        for _ in 0..<3 {                      // the best of three, taking turns
            small = min(small, time(smallText))
            large = min(large, time(largeText))
        }
        #expect(large < max(small, 0.002) * 24, "25,000: \(small) s, 200,000: \(large) s")
    }
}
