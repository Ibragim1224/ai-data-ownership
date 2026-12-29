import Foundation
import Testing
@testable import AIDataOwnershipCore

// Digits inside computer codes (UUIDs, git commits, hashes) are not cards.
// All values are fake: public test cards inside made-up codes. Every card and
// every code below passes the Luhn checksum, so only the code rule stops it.

@Suite("Credit cards and computer codes")
struct CreditCardInCodeTests {
    let detector = CreditCardDetector()

    private static let card = "4111111111111111"
    /// 40 hex characters, like a git commit (SHA-1), with 16 digits in a row.
    private static let commit = "b7e3a9c" + card + "f0d1e2c3b4a5f6e7d"
    /// 4539-4787-8636-0008 passes the checksum.
    private static let uuid = "1234567a-4539-4787-8636-0008abcdef12"

    private func matches(_ text: String) -> [String] {
        detector.detect(in: text).map { String(text[$0.range]) }
    }

    @Test func theCodesReallyContainACardNumber() {
        #expect(Self.commit.count == 40)
        #expect(matches("4539-4787-8636-0008") == ["4539-4787-8636-0008"])
        #expect(matches(Self.card) == [Self.card])
    }

    @Test(arguments: [
        "fixed in commit \(commit)",
        commit.uppercased(),
        "0x\(commit)",
        "https://example.com/commit/\(commit)?diff=1",
        "sha256:\(commit)\(commit.prefix(24))",                      // 64 characters
        "md5 \(commit.dropFirst(4).prefix(32))",                     // 32
        "{\"_id\": \"ab\(card)cdefab\"}",                            // 24: the shortest code
        "request id \(uuid)",
        "\(uuid.uppercased()).",
        "urn:uuid:\(uuid)",
        "\(commit) \(uuid) \(commit)",
        "key ab12cd34ef56ab12cd34ef4539 4787 8636 0008",             // the last digits of a code, then more groups
        "\(card)abcdefab", "\(card)D2512201abc",                     // looks like stripe data at first, but is not
    ])
    func codeIsNotACard(text: String) {
        #expect(matches(text).isEmpty)
    }

    @Test(arguments: [
        "card\(card)", "a\(card)", "\(card)abc", "x\(card)y",        // short words
        "a\(card)cdefab",                                             // 23 hex characters: one less than a code
        "ab\(card)cdefabg",                                          // 24 hex characters, but the word goes on with "g"
        "abc\(card)defag",                                           // 23 hex characters, then "g"
        "cc=\(card)&id=\(commit)",
        "\(commit) \(card)", "\(card) \(commit)",
        "\(uuid) \(card)", "\(uuid),\(card),\(uuid)",
        // magnetic stripe data: card number, D, expiry date and more digits
        "track2 \(card)D2512201", "\(card)D25122010000000F", "\(card)d2512201000",
        "0x\(card)D2512201000",
    ])
    func cardNextToLettersOrACodeIsStillFound(text: String) {
        #expect(matches(text) == [Self.card])
    }

    @Test(arguments: ["4222222222222", "378282246310005", "4111111111111111110"])
    func stripeDataOfShorterAndLongerCards(card: String) {
        #expect(matches("\(card)D25122010000000000") == [card])
    }

    @Test func cardInGroupsAfterACodeThatEndsInDigits() {
        // The chain is "17 4111 1111 1111 1111": only "17" belongs to the code.
        #expect(matches("ab12cd34ef56ab12cd34ef17 4111 1111 1111 1111") == ["4111 1111 1111 1111"])
    }

    // MARK: Speed

    private func bestTime(_ text: String) -> Double {
        (0..<3).map { _ in
            let start = Date()
            _ = detector.detect(in: text)
            return Date().timeIntervalSince(start)
        }.min() ?? 0
    }

    /// 10x more text should take about 10x longer; quadratic code would take ~100x.
    @Test(arguments: [
        "\(commit) \(uuid) \(card) ",   // many codes and cards
        "abcdef",                       // one huge hex word
        "12345678-",                    // many starts of a UUID
    ])
    func manyCodesScanInLinearTime(piece: String) {
        func text(_ bytes: Int) -> String {
            String(repeating: piece, count: bytes / piece.utf8.count) + "g \(Self.card)"
        }
        let small = max(bestTime(text(20_000)), 0.005)
        let largeText = text(200_000)
        let large = bestTime(largeText)
        #expect(large < small * 30, "20 KB: \(small) s, 200 KB: \(large) s")
        #expect(matches(largeText).last == Self.card)
    }
}
