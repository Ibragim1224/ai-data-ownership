import Foundation
import Testing
@testable import AIDataOwnershipCore

// "1040" and "1099" are not tax forms inside a card number or an IBAN, or as a
// price. In all other places they stay context words. All numbers are fake.

@Suite("SSN detector: 1040 and 1099 inside other values")
struct SSNTaxFormNumberTests {
    private static let ssn = "326-78-6771"

    private func matches(_ text: String) -> [String] {
        SSNDetector().detect(in: text).map { String(text[$0.range]) }
    }

    /// Every finding of a whole scan as "kind value".
    private func scan(_ text: String) -> [String] {
        let message = Message(id: "m1", role: .user, text: text, createdAt: nil)
        let conversation = Conversation(id: "c1", title: "Fake", createdAt: nil, updatedAt: nil, messages: [message])
        return Scanner(detectors: AIDataOwnershipCore.defaultDetectors).scan([conversation])
            .map { "\($0.kind.rawValue) \(text[$0.range])" }
    }

    // MARK: Not a tax form

    @Test(arguments: [
        // cards, with every separator a card can have
        "4111 1111 1099 1117", "4111 1111 1000 1099", "4111-1111-1040-1117", "4111.1111.1099.1117",
        "4111  1111  1099  1117", "4111 - 1111 - 1099 - 1117",
        "4111\u{00A0}1111\u{00A0}1099\u{00A0}1117", "4111\u{2009}1111\u{2009}1099\u{2009}1117",
        "\n4111\n1111\n1099\n1117\n",
        // IBAN
        "DE29 3704 1040 0532 0130 00", "GB13 WEST 1099 5698 7654 32",
        // prices
        "$1099", "\u{20AC}1040", "\u{00A3}1040", "\u{00A5}1099",
        // a longer number that ends or starts with the digits
        "ref 21099", "ref 10405",
    ])
    func insideALongNumberOrAsAPriceItIsNotATaxForm(value: String) {
        #expect(matches("order 326786771, \(value)").isEmpty)
        #expect(matches("\(value), order 326786771").isEmpty)
    }

    // MARK: Still a tax form

    @Test(arguments: [
        "form 1099: \(ssn)", "1099 \(ssn)", "\(ssn) 1099", "1040: \(ssn)", "1040 - \(ssn)", "1040#\(ssn)",
        "(1099) \(ssn)", "**1099** \(ssn)", "#1040 \(ssn)", "1099-MISC \(ssn)", "W2&1099 \(ssn)",
        "2023 1040 \(ssn)", "1040-2023 \(ssn)", "1040 2 copies \(ssn)",
        // dates and amounts next to the form
        "2024-01-15 1099 from Acme for \(ssn)", "Got my 1099 2024-01-15, number \(ssn)",
        "filed 04-15-2024 1040, mine is \(ssn)", "sent 31.12.2024 1099 for \(ssn)",
        "paid me 850.00 1099 work, \(ssn)", "1099 1200.50 for \(ssn)",
        // other numbers next to the form
        "I made 52000 1099 income, \(ssn)", "my 1099 52000 total, \(ssn)", "zip 94103 1040 filer \(ssn)",
        "1099 12-3456789 payer, me \(ssn)", "copy of 1040 800-829-1040, mine \(ssn)",
        "1099 202 555 0143 \(ssn)", "call 1099 desk 202-555-0143, \(ssn)",
        "card 4111111111111111 1099 \(ssn)", "card 4111 1111 1111 1111 1099 \(ssn)",
        "1040 4111 1111 1099 1117 \(ssn)",
        // words that other detectors look for
        "bank account and 1040 \(ssn)", "account 1099 \(ssn)", "password for my 1040: \(ssn)", "phone and 1040 \(ssn)",
        // form names that look like an account number, a password or a phone number
        "My bank account gets the 1040-2023 refund. Mine is \(ssn)", "acct for 2023 1040: \(ssn)",
        "bank account 1099 2024, \(ssn)", "bank account: my 1099 52000 total, \(ssn)",
        "acct 1099 52000 48000 for \(ssn)", "account number 1099-52000, \(ssn)",
        "Reset my portal password - 1099-NEC is missing, mine is \(ssn)", "password \"my 1099 form\", \(ssn)",
        "472 643 1099, \(ssn)",
        // a price with a space after the sign is not recognized
        "$ 1099, \(ssn)",
        // another context word next to a card
        "SSN \(ssn) card 4111 1111 1099 1117",
    ])
    func nextToOtherNumbersItIsStillATaxForm(text: String) {
        #expect(matches(text) == [Self.ssn])
    }

    @Test func twoPeopleOnOneForm() {
        #expect(matches("1040 326-78-6771 441-22-3333") == ["326-78-6771", "441-22-3333"])
        #expect(matches("326 78 6771 1040 441 22 3333") == ["326 78 6771", "441 22 3333"])
    }

    // MARK: Whole scan

    @Test func passportNextToACardKeepsItsName() {
        #expect(scan("my passport number is 326786771\n4111 1111 1099 1117")
                == ["passport 326786771", "creditCard 4111 1111 1099 1117"])
    }

    // MARK: Speed

    /// Many forms, cards and SSN-shaped numbers close together.
    @Test(arguments: ["1040 2023 ", "order 326786771, 4111 1111 1099 1117, ", "326786771 DE29 3704 1040 0532 0130 00 "])
    func manyFormNumbersScanInLinearTime(piece: String) {
        func bestTime(_ bytes: Int) -> Double {
            let text = String(repeating: piece, count: bytes / piece.utf8.count)
                + String(repeating: ".", count: 45) + " Form 1040: 441-22-3333"
            return (0..<3).map { _ in
                let start = Date()
                let found = matches(text)
                #expect(found == ["441-22-3333"])
                return Date().timeIntervalSince(start)
            }.min() ?? 0
        }
        // 10x more text should take about 10x longer; quadratic code would take ~100x.
        let small = max(bestTime(20_000), 0.005)
        let large = bestTime(200_000)
        #expect(large < small * 30, "20 KB: \(small) s, 200 KB: \(large) s")
    }
}
