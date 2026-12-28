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

    @Test(arguments: [
        (#"password: "FakePass1"xyz789"#, #"FakePass1"xyz789"#),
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
        #expect(found(in: "password: \"River#22\"\(glued)") == ["River#22"])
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
