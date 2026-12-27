import Foundation
import Testing
@testable import AIDataOwnershipCore

// "1040" and "1099" are tax forms only when they stand alone, not inside a
// card, an account number, a price or a password. All numbers are fake.

@Suite("SSN detector: 1040 and 1099 inside other numbers")
struct SSNTaxFormNumberTests {
    private func matches(_ text: String) -> [String] {
        SSNDetector().detect(in: text).map { String(text[$0.range]) }
    }

    // MARK: Not a tax form

    @Test(arguments: [
        // cards, with every separator a card can have
        "order 326786771, card 4111 1111 1099 1111",
        "4111 1111 1111 1099 order 326786771",
        "order 326786771, card 1040 1111 1111 1111",
        "order 326786771, card 4111-1111-1099-1111",
        "order 326786771, card 4111.1111.1099.1111",
        "order 326786771, card 4111  1111  1099  1111",
        "order 326786771, card 4111 - 1111 - 1099 - 1111",
        "order 326786771, card 4111\u{00A0}1111\u{00A0}1099\u{00A0}1111",
        // the years do not hide the other groups
        "order 326786771, card 4111 2023 1040 1999",
        // IBAN, account, phone and ZIP code
        "order 326786771 from DE89 3704 1040 0532 0130 00",
        "order 326786771 from GB82-WEST-1099-5698-7654-32",
        "account 1099 4455 6677, order 326786771",
        "order 326786771, call 202-555-1040",
        "order 326786771, call 202 555 1040",
        "order 326786771, call 555-1099",
        "order 326786771, ZIP 94103-1040",
        // prices
        "order 326786771 costs $1099",
        "order 326786771 costs \u{20AC}1040",
        // passwords
        "order 326786771, login Falcon#1040!",
        "order 326786771, login 1099@Falcon",
        "order 326786771, login Kot!1099",
    ])
    func numberInsideSomethingElseIsNotATaxForm(text: String) {
        #expect(matches(text).isEmpty)
    }

    // MARK: Still a tax form

    @Test(arguments: [
        "form 1099: 326-78-6771", "form#1040 326-78-6771", "IRS 1040 326-78-6771", "Tax 1040: 326-78-6771",
        "1099 326-78-6771", "326-78-6771 1099", "1040: 326-78-6771", "1040 - 326-78-6771",
        "1040#326-78-6771", "326-78-6771#1040",
        "(1099) 326-78-6771", "**1099** 326-78-6771", "\"1040\", 326-78-6771", "#1040 326-78-6771",
        "1099-MISC 326-78-6771", "1040-SR 326-78-6771", "1040/1040-ES 326-78-6771", "W2&1099 326-78-6771",
        "here is my 1040! 326-78-6771",
        // years, other forms and one short group
        "2023 1040 326-78-6771", "1040 2023 326-78-6771", "1040-2023 326-78-6771", "2022 2023 1040 1099 326-78-6771",
        "1040 2 copies 326-78-6771", "1040 1200 dollars 326-78-6771", "1040-22 326-78-6771",
        // a card next to a real tax form
        "1040 326-78-6771 card 4111 1111 1099 1111",
        "card 4111 1111 1099 1111, 1040 326-78-6771",
        // another context word next to a card
        "SSN 326-78-6771 card 4111 1111 1099 1111",
    ])
    func taxFormIsStillAContextWord(text: String) {
        #expect(matches(text) == ["326-78-6771"])
    }

    @Test func formWordWinsBeforeOtherDigits() {
        #expect(matches("form 1099 4455 6677 for 326-78-6771") == ["326-78-6771"])
    }

    @Test func twoPeopleOnOneForm() {
        #expect(matches("1040 326-78-6771 441-22-3333") == ["326-78-6771", "441-22-3333"])
        #expect(matches("326 78 6771 1040 441 22 3333") == ["326 78 6771", "441 22 3333"])
    }

    // MARK: Whole scan

    @Test func passportNextToACardKeepsItsName() {
        let text = "my passport number is 326786771\n4111 1111 1099 1111"
        let message = Message(id: "m1", role: .user, text: text, createdAt: nil)
        let conversation = Conversation(id: "c1", title: "Fake", createdAt: nil, updatedAt: nil, messages: [message])
        let findings = Scanner(detectors: AIDataOwnershipCore.defaultDetectors).scan([conversation])
        #expect(findings.map(\.kind) == [.passport])
    }

    // MARK: Speed

    /// Long chains of form numbers and years around many SSN-shaped numbers.
    @Test(arguments: ["1040 2023 ", "326786771 1040-", "1040 326786771 4111 1111 1099 1111 "])
    func longChainsScanInLinearTime(piece: String) {
        func bestTime(_ bytes: Int) -> Double {
            let text = String(repeating: piece, count: bytes / piece.utf8.count) + ", 1040 326-78-6771"
            return (0..<3).map { _ in
                let start = Date()
                let found = matches(text)
                #expect(found.last == "326-78-6771")
                return Date().timeIntervalSince(start)
            }.min() ?? 0
        }
        // 10x more text should take about 10x longer; quadratic code would take ~100x.
        let small = max(bestTime(20_000), 0.005)
        let large = bestTime(200_000)
        #expect(large < small * 30, "20 KB: \(small) s, 200 KB: \(large) s")
    }
}
