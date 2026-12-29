import Foundation
import Testing
@testable import AIDataOwnershipCore

// A card written on four lines, with the expiry date on the next line.
// The card is a public test number.

@Suite("Credit card on four lines, with other lines around it")
struct CreditCardFourLinesTests {
    private static let card = "4111\n1111\n1111\n1111"

    private func matches(_ text: String) -> [String] {
        CreditCardDetector().detect(in: text).map { String(text[$0.range]) }
    }

    @Test(arguments: [
        "\(card)\n12/27", "\(card)\n12/2027\n123", "\(card)\n12-27", "\(card)\n12.27", "\(card)\n12 27",
        "my card:\n\(card)\n12/27\nJohn Fake",
        "12/27\n\(card)", "Order 5\n\(card)\n2 items",
    ])
    func aLineWithADateOrATextIsNotPartOfTheCard(text: String) {
        #expect(matches(text) == [Self.card])
    }

    @Test func windowsLineEnds() {
        let card = Self.card.replacingOccurrences(of: "\n", with: "\r\n")
        #expect(matches("card:\r\n\(card)\r\n12/27\r\n123\r\n") == [card])
        #expect(matches("123\r\n\(card)").isEmpty)
        #expect(matches("12345678901234567890\r\n\(card)").isEmpty)
        #expect(matches("\(Self.card)\r") == [Self.card])          // a lone "\r" after the card
        #expect(matches("\(Self.card)\rmy card") == [Self.card])
    }

    @Test func twoCardsWithDatesAndACardOnOneLine() {
        #expect(matches("\(Self.card)\n12/27\n5555\n5555\n5555\n4444\n01/28") == [Self.card, "5555\n5555\n5555\n4444"])
        #expect(matches("\(Self.card)\n12/27\n4111 1111 1111 1111\n\(Self.card)") == [Self.card, "4111 1111 1111 1111", Self.card])
    }

    // One more line of only digits: it is a list of numbers.
    @Test(arguments: [
        "\(card)\n123", "\(card)\n1111", "\(card)\n1", "\(card)\n123\n12/27", "\(card)\r\n123\r\n",
        "123\n\(card)", "text\n1111\n\(card)\n12/27", "1234567890123456789\n\(card)",
        "12345678901234567890\n\(card)", "\(String(repeating: "7", count: 60))\n\(card)",
        "\(card)12/27", "a\(card)\n12/27", "2201\n2202\n2203\n2204\n12/27",
        "4111\n1111\n1111\n1112\n12/27",          // the checksum fails
        "4110\n4111\n4112\n4113\n12/27",          // counts up by one
    ])
    func aListOfNumbersIsNotACard(text: String) {
        #expect(matches(text).isEmpty)
    }

    /// 10x more text should take about 10x longer; quadratic code would take ~100x.
    @Test(arguments: ["\(card)\n12/27\n", "4111\n", "12345678901234567890", "4111\n1111\n1111\n1111\n5"])
    func scansInLinearTime(piece: String) {
        func bestTime(_ bytes: Int) -> Double {
            let text = String(repeating: piece, count: bytes / piece.utf8.count) + "\nend\n\(Self.card)\n12/27"
            return (0..<3).map { _ in
                let start = Date()
                let found = matches(text)
                #expect(found.last == Self.card)
                return Date().timeIntervalSince(start)
            }.min() ?? 0
        }
        let small = max(bestTime(20_000), 0.005)
        let large = bestTime(200_000)
        #expect(large < small * 30, "20 KB: \(small) s, 200 KB: \(large) s")
    }
}
