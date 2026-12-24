import Foundation
import Testing
@testable import AIDataOwnershipCore

// Positive numbers are official public TEST card numbers published by card
// networks and payment providers (Stripe, PayPal, ...). They can't be charged.

@Suite("Credit card detector")
struct CreditCardDetectorTests {
    let detector = CreditCardDetector()

    private func matches(_ text: String) -> [String] {
        detector.detect(in: text).map { String(text[$0.range]) }
    }

    @Test(arguments: [
        ("4111111111111111", CardNetwork.visa),
        ("4242424242424242", .visa),
        ("4012888888881881", .visa),
        ("4222222222222", .visa),                 // 13-digit Visa
        ("4111111111111110005", .visa),              // 19-digit Visa
        ("5555555555554444", .mastercard),
        ("5105105105105100", .mastercard),
        ("2223003122003222", .mastercard),        // 2-series Mastercard
        ("378282246310005", .amex),
        ("371449635398431", .amex),
        ("6011111111111117", .discover),
        ("6011000990139424", .discover),
        ("30569309025904", .dinersClub),
        ("38520000023237", .dinersClub),
        ("36227206271667", .dinersClub),
        ("3530111333300000", .jcb),
        ("3566002020360505", .jcb),
        ("6200000000000005", .unionPay),
    ])
    func findsOfficialTestCards(number: String, network: CardNetwork) {
        #expect(CardNetwork.matching(number) == network)
        #expect(matches("my card is \(number) thanks") == [number])
    }

    @Test(arguments: [
        ("card 4111 1111 1111 1111", "4111 1111 1111 1111"),
        ("card 4111-1111-1111-1111", "4111-1111-1111-1111"),
        ("amex 3782 822463 10005", "3782 822463 10005"),       // Amex 4-6-5 grouping
        ("4242424242424242.", "4242424242424242"),             // punctuation after
        ("card 4111 1111 1111 1111 2 times", "4111 1111 1111 1111"), // digit after a space is a new word
        ("order 12 card 5555 5555 5555 4444", "5555 5555 5555 4444"),
    ])
    func findsGroupedCards(text: String, expected: String) {
        #expect(matches(text) == [expected])
    }

    @Test(arguments: [
        "4111111111111112",               // Luhn fails (last digit changed)
        "4242 4242 4242 4241",            // Luhn fails, grouped
        "1234567000000004",               // passes Luhn, unknown prefix 1
        "5600000000000003",               // passes Luhn, 56 is not Mastercard
        "3700000000000007",               // Amex prefix, but 16 digits (Amex has 15)
        "40000000000000006",              // Visa prefix, but 17 digits
        "411111111111",                   // too short (12 digits)
        "41111111111111111234",           // 20 digits: longer digit run
        "ID 99-4111111111111111",         // dash-joined to a longer number
        "4111-1111-1111-1111-22",         // dash-joined group after it
        "4111-1111 1111-1111",            // mixed separators
        "4111  1111 1111 1111",           // two spaces, then one: mixed separators
        "call +1 555 123 4567",           // phone number
        "4 5 6 7 8 9 0 1 2 3 4 5 6 7 8 9", // single digits (passes Luhn + Visa prefix if joined)
        "41 11 11 11 11 11 11 11",        // groups too small to be card groups
    ])
    func ignoresNonCards(text: String) {
        #expect(matches(text).isEmpty)
    }

    @Test func findsTwoCardsInOneMessage() {
        #expect(matches("old 4111111111111111, new 5555 5555 5555 4444") == ["4111111111111111", "5555 5555 5555 4444"])
    }

    @Test func luhnChecksum() {
        #expect(CreditCardDetector.passesLuhn("79927398713"))   // textbook Luhn example
        #expect(!CreditCardDetector.passesLuhn("79927398710"))
        #expect(!CreditCardDetector.passesLuhn(""))
    }

    @Test func worksWithEmojiBeforeTheNumber() {
        #expect(matches("💳 🎉 4111 1111 1111 1111") == ["4111 1111 1111 1111"])
    }

    @Test(arguments: [
        ("4111111111111111", "**** **** **** 1111"),        // 16-digit Visa
        ("4111 1111 1111 1111", "**** **** **** 1111"),
        ("4111-1111-1111-1111", "**** **** **** 1111"),
        ("378282246310005", "**** **** **** 0005"),         // 15-digit Amex
        ("3782 822463 10005", "**** **** **** 0005"),
        ("4222222222222", "**** **** **** 2222"),           // 13-digit Visa
        ("4111111111111110005", "**** **** **** 0005"),     // 19-digit Visa
    ])
    func worksWithTheScannerAndIsMasked(text: String, expectedMask: String) {
        let message = Message(id: "m1", role: .user, text: "card: " + text, createdAt: nil)
        let conversation = Conversation(id: "c1", title: "Fake", createdAt: nil, updatedAt: nil, messages: [message])
        let findings = Scanner(detectors: [CreditCardDetector()]).scan([conversation])

        #expect(findings.count == 1)
        #expect(findings.first?.kind == .creditCard)
        #expect(findings.first?.severity == .danger)
        #expect(findings.first?.maskedValue == expectedMask)
        // Only the last 4 digits may appear in the mask.
        let digitsInMask = findings.first?.maskedValue.filter(\.isNumber) ?? ""
        #expect(digitsInMask.count == 4)
    }

    // MARK: Performance

    /// "1 2 3 4 5 6 7 8 9 0 1 2 ..." with `count` digits.
    private func spacedDigits(_ count: Int) -> String {
        (0..<count).map { String(($0 + 1) % 10) }.joined(separator: " ")
    }

    /// Fastest of a few runs, in seconds. Taking the minimum filters out
    /// one-off pauses on busy CI machines.
    private func bestTime(_ text: String, runs: Int = 3) -> Double {
        (0..<runs).map { _ in
            let start = Date()
            _ = detector.detect(in: text)
            return Date().timeIntervalSince(start)
        }.min() ?? 0
    }

    @Test func longRunOfSpacedDigitsIsFoundQuicklyAndNotACard() {
        // The old code was cubic: 4.4 s at only 1,000 digits on a Mac.
        // A generous absolute limit still catches that, even on slow CI.
        let text = spacedDigits(20_000)
        let seconds = bestTime(text)
        #expect(seconds < 5, "took \(seconds) s for 20,000 digits")
        #expect(detector.detect(in: text).isEmpty) // a list of single digits is not a card
    }

    @Test func runTimeGrowsLinearly() {
        // Machine-independent check: 10x more digits should take about 10x
        // longer. Cubic code would take ~1000x. Allow up to 30x for noise.
        // A small floor stops a very fast small run from making the ratio jumpy.
        let small = max(bestTime(spacedDigits(2_000)), 0.002)
        let large = bestTime(spacedDigits(20_000))
        #expect(large < small * 30, "2,000 digits: \(small) s, 20,000 digits: \(large) s")
    }

    @Test func longRunStillFindsACardAtTheEnd() {
        let text = String(repeating: "7 ", count: 5_000) + "card 4111 1111 1111 1111"
        #expect(matches(text) == ["4111 1111 1111 1111"])
    }
}
