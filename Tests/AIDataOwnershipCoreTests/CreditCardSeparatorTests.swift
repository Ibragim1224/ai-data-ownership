import Foundation
import Testing
@testable import AIDataOwnershipCore

// Card numbers written with other separators (issue #60). All numbers are
// fake test numbers: public test cards or made-up numbers that pass Luhn.

@Suite("Credit card separators")
struct CreditCardSeparatorTests {
    let detector = CreditCardDetector()

    private func matches(_ text: String) -> [String] {
        detector.detect(in: text).map { String(text[$0.range]) }
    }

    // MARK: Found now

    @Test(arguments: [
        ("card 4111  1111  1111  1111 ok", "4111  1111  1111  1111"),                  // two spaces
        ("card 4111\u{00A0}1111\u{00A0}1111\u{00A0}1111 ok", "4111\u{00A0}1111\u{00A0}1111\u{00A0}1111"), // no-break space
        ("card 4111\u{2009}1111\u{2009}1111\u{2009}1111 ok", "4111\u{2009}1111\u{2009}1111\u{2009}1111"), // thin space
        ("card 4111.1111.1111.1111 ok", "4111.1111.1111.1111"),                         // dots
        ("card 4111.1111.1111.1111.", "4111.1111.1111.1111"),                           // full stop after it
        ("card 4111 - 1111 - 1111 - 1111 ok", "4111 - 1111 - 1111 - 1111"),             // space-dash-space
        ("amex 3782  822463  10005", "3782  822463  10005"),                            // 4-6-5 with two spaces
    ])
    func findsOtherSeparators(text: String, expected: String) {
        #expect(matches(text) == [expected])
    }

    @Test(arguments: [
        ("4111\n1111\n1111\n1111", "4111\n1111\n1111\n1111"),
        ("my card:\n4111\n1111\n1111\n1111\nthanks", "4111\n1111\n1111\n1111"),
        ("my card:\r\n4111\r\n1111\r\n1111\r\n1111\r\nthanks", "4111\r\n1111\r\n1111\r\n1111"), // Windows line ends
    ])
    func findsOneGroupPerLine(text: String, expected: String) {
        #expect(matches(text) == [expected])
    }

    // A security code or expiry date written after the card with " - " or "."
    // is a new number: the card is still found, and only its digits match.
    @Test(arguments: [
        ("my card 4111 1111 1111 1111 - 123", "4111 1111 1111 1111"),
        ("my card 4111 1111 1111 1111 - 12/28 - 123", "4111 1111 1111 1111"),
        ("card 4111 1111 1111 1111.50 paid", "4111 1111 1111 1111"),
        ("my card 4111111111111111 - 123", "4111111111111111"),
        ("my card 4111111111111111 - 12/28 - 123", "4111111111111111"),
        ("card 4111111111111111.50 paid", "4111111111111111"),
        ("card 4111-1111-1111-1111 - 123", "4111-1111-1111-1111"),      // dash card, then " - "
        ("card 4111.1111.1111.1111 - 123", "4111.1111.1111.1111"),      // dot card, then " - "
        ("card 4111 - 1111 - 1111 - 1111.50", "4111 - 1111 - 1111 - 1111"), // " - " card, then "."
    ])
    func findsCardWithCodeOrDateAfterIt(text: String, expected: String) {
        #expect(matches(text) == [expected])
    }

    @Test func findsMirCards() {
        #expect(CardNetwork.matching("2200000000000004") == .mir)
        #expect(CardNetwork.matching("2204123456789012343") == .mir)   // 19 digits
        #expect(matches("mir 2200000000000004 ok") == ["2200000000000004"])
        #expect(matches("mir 2200 0000 0000 0004 ok") == ["2200 0000 0000 0004"])
        #expect(matches("mir 2204 1234 5678 9012 343") == ["2204 1234 5678 9012 343"])
    }

    @Test func mirNeedsLuhnAndPrefixAndLength() {
        #expect(matches("2200000000000005").isEmpty)   // Luhn fails
        #expect(CreditCardDetector.passesLuhn("2205000000000009"))
        #expect(matches("2205000000000009").isEmpty)   // 2205 is not Mir (passes Luhn)
        #expect(CardNetwork.matching("2205000000000009") == nil)
        #expect(CardNetwork.matching("220000000000002") == nil) // 15 digits
    }

    @Test func findsCardsOnTwoLinesInARow() {
        #expect(matches("4111 1111 1111 1111\n5555 5555 5555 4444")
                == ["4111 1111 1111 1111", "5555 5555 5555 4444"])
    }

    @Test(arguments: [
        "4111  1111  1111  1111",
        "4111\u{00A0}1111\u{00A0}1111\u{00A0}1111",
        "4111\u{2009}1111\u{2009}1111\u{2009}1111",
        "4111.1111.1111.1111",
        "4111 - 1111 - 1111 - 1111",
        "4111\n1111\n1111\n1111",
    ])
    func isMaskedLikeANormalCard(number: String) {
        let message = Message(id: "m1", role: .user, text: "card:\n" + number, createdAt: nil)
        let conversation = Conversation(id: "c1", title: "Fake", createdAt: nil, updatedAt: nil, messages: [message])
        let findings = Scanner(detectors: [CreditCardDetector()]).scan([conversation])

        #expect(findings.count == 1)
        #expect(findings.first?.kind == .creditCard)
        #expect(findings.first?.maskedValue == "**** **** **** 1111")
    }

    @Test func titleIsMaskedLikeANormalCard() {
        let title = Masker.maskSensitiveValues(in: "card 4111.1111.1111.1111 lost", detectors: [CreditCardDetector()])
        #expect(title == "card **** **** **** 1111 lost")
    }

    // MARK: Must stay quiet

    @Test(arguments: [
        "4111-1111 1111.1111",            // mixed separators
        "4111  1111 1111 1111",           // two spaces, then one space
        "4111.1111 1111 1111",            // dot, then spaces
        "4111 - 1111-1111-1111",          // space-dash-space, then dash
        "4111\n1111 1111 1111",           // line break, then spaces
        "4111\u{00A0}1111 1111 1111",     // no-break space, then spaces
    ])
    func mixedSeparatorsAreNotACard(text: String) {
        #expect(matches(text).isEmpty)
    }

    @Test(arguments: [
        "2019 2020 2021 2022",
        "2019  2020  2021  2022",
        "2019\n2020\n2021\n2022",
        "2019.2020.2021.2022",
        "2201 2202 2203 2204",            // Mir prefix, but Luhn fails
        "4110 4111 4112 4113",            // Visa prefix + Luhn pass, but it counts up
        "4110.4111.4112.4113",
        "2200  2201  2202  2203",         // Mir prefix + Luhn pass, but it counts up
        "302 303 304 305 306",            // Diners prefix + Luhn pass, but it counts up
        "2024.05.12",
        "10.4.2.1",
        "4.11.1.1",
        "call +1 202 555 0143",
        "call 202.555.0143",
        "4111\n1111\n1111\n1112",         // four lines, Luhn fails
        "94111111111111119",              // a card inside a longer digit run
        "4111.1111.1111.1111.5",          // dot-joined group after it
        "1.4111111111111111",             // dot-joined group before it
        "4111 - 1111 - 1111 - 1111 - 22", // dash-joined group after it
        "4111111111111111-22",            // plain dash after a card without separators
    ])
    func ignoresNonCards(text: String) {
        #expect(matches(text).isEmpty)
    }

    @Test(arguments: [
        "card 4111\n1111\n1111\n1111",        // text before the first group on its line
        "4111\n1111\n1111\n1111 ok",          // text after the last group on its line
        "2\n4111\n1111\n1111\n1111",          // a fifth digit line right before
        "4111\n1111\n1111\n1111\n2",          // a fifth digit line right after
        "4111\n\n1111\n1111\n1111",           // empty line in between
        "411\n1111\n1111\n11111",             // groups are not 4 digits each
        "41111\n1111\n1111\n111",
        "4111\n111\n1111\n1111\n1",
    ])
    func oneGroupPerLineNeedsExactlyFourLinesOfFour(text: String) {
        #expect(matches(text).isEmpty)
    }

    /// "1 2 3 ... 5000" with the given separator.
    @Test(arguments: [" ", "  ", "\n", ".", " - "])
    func listOfCountsIsNotACard(separator: String) {
        let text = (1...5_000).map(String.init).joined(separator: separator)
        #expect(matches(text).isEmpty)
    }

    // MARK: Performance

    /// About `bytes` of 4-digit groups ("1000", "1001", ...) joined by `separator`.
    private func groups(bytes: Int, separator: String) -> String {
        let count = bytes / (4 + separator.utf8.count)
        return (0..<count).map { String(1_000 + $0 % 9_000) }.joined(separator: separator)
    }

    /// Fastest of two runs, in seconds (filters out one-off pauses on CI).
    private func bestTime(_ text: String) -> Double {
        (0..<2).map { _ in
            let start = Date()
            _ = detector.detect(in: text)
            return Date().timeIntervalSince(start)
        }.min() ?? 0
    }

    @Test(arguments: ["  ", ".", "\n"])
    func oneMegabyteScansInLinearTime(separator: String) {
        // 10x more text should take about 10x longer. Allow up to 30x for
        // noise; quadratic code would take ~100x. A small floor keeps a very
        // fast small run from making the ratio jumpy.
        let small = max(bestTime(groups(bytes: 100_000, separator: separator)), 0.005)
        let large = bestTime(groups(bytes: 1_000_000, separator: separator))
        #expect(large < small * 30, "100 KB: \(small) s, 1 MB: \(large) s")
    }
}
