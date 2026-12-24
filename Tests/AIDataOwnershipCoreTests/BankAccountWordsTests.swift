import Foundation
import Testing
@testable import AIDataOwnershipCore

// Issue #61: fewer false alarms for "checking"/"savings" next to money
// amounts and counts, and more ways to write the account words.
// All numbers are made up (fake data).

private func found(_ text: String) -> [String] {
    BankAccountDetector().detect(in: text).map { String(text[$0.range]) }
}

/// Scans one fake user message with the given detectors.
private func scan(_ text: String, with detectors: [any Detector]) -> [Finding] {
    let message = Message(id: "m1", role: .user, text: text, createdAt: nil)
    let conversation = Conversation(id: "c1", title: "Fake", createdAt: nil, updatedAt: nil, messages: [message])
    return Scanner(detectors: detectors).scan([conversation])
}

/// Fastest of a few runs, in seconds (filters out pauses on busy CI machines).
private func bestTime(_ text: String, runs: Int = 3) -> Double {
    let detector = BankAccountDetector()
    return (0..<runs).map { _ in
        let start = Date()
        _ = detector.detect(in: text)
        return Date().timeIntervalSince(start)
    }.min() ?? 0
}

@Suite("Bank account words and false alarms")
struct BankAccountWordsTests {

    // MARK: Wrong today: money amounts and counts

    @Test(arguments: [
        "I saved 1500000 in my savings",
        "savings of 250000",
        "I have 120000 in checking",
        "checking 1000000 rows",
        "checking 2000000 files",
        "my savings goal is 5000000",
    ])
    func amountsAndCountsAreNotAccounts(text: String) {
        #expect(found(text).isEmpty)
    }

    @Test(arguments: [
        "bank account 250000 dollars",       // unit after, even with a strong word
        "bank account 250000 USD",
        "checking 1500000 items",
        "savings acct 3000000 points",
        "my bank account has $250000",       // currency sign before
        "checking account: € 1200000",
        "acct 1234567 times",
    ])
    func unitOrCurrencySignMeansAmount(text: String) {
        #expect(found(text).isEmpty)
    }

    // MARK: Missed today: more ways to write the words

    @Test(arguments: [
        ("bank account 12345678901", "12345678901"),
        ("bank acct 12345678901", "12345678901"),
        ("acc number 12345678901", "12345678901"),
        ("acc no. 12345678901", "12345678901"),
        ("acc # 12345678901", "12345678901"),
        ("A/C 12345678901", "12345678901"),
        ("a/c no 12345678901", "12345678901"),
        ("checking account 12345678901", "12345678901"),
        ("savings acct: 12345678901", "12345678901"),
        ("checking #12345678901", "12345678901"),
        ("checking: 12345678901", "12345678901"),
        ("account number 1234-5678-9012", "1234-5678-9012"),
        ("acct 1234 5678 9012", "1234 5678 9012"),
    ])
    func findsNewForms(text: String, expected: String) {
        #expect(found(text) == [expected])
    }

    // MARK: Must not stop working

    @Test(arguments: [
        ("account number 12345678901", "12345678901"),
        ("acct 123456789012", "123456789012"),
        ("savings acct 123456789", "123456789"),
        ("checking account number: 000123456789", "000123456789"),
    ])
    func stillFindsOldForms(text: String, expected: String) {
        #expect(found(text) == [expected])
    }

    // MARK: Edges of the new rules

    @Test(arguments: [
        "checking the 12345678 numbers",          // another word between
        "12345678 is in my savings",              // weak word after the number
        "savings" + String(repeating: " ", count: 200_000) + "12345678", // far away
        "account number 1234-5678-9012-3456-7890",// 20 digits in groups: too long
        "acct 123-456",                           // groups shorter than 4 digits
        "acct 12-34-56-78",
        "checking 555-123-4567",                  // phone-shaped
    ])
    func ignoresEdgeCases(text: String) {
        #expect(found(text).isEmpty)
    }

    @Test func numberAfterAccountIsNotJoinedWithASmallNumber() {
        // "2 times" belongs to the sentence, not to the account number.
        #expect(found("savings acct 123456789 2 times") == ["123456789"])
    }

    // A separate number after a full account number must not hide it or
    // become part of it: the first group is used alone.
    @Test(arguments: [
        ("account number 12345678 5000 dollars", "12345678"),   // unit after the second number
        ("account number: 12345678 1500", "12345678"),          // second number not taken in
        ("checking 12345678 1500", "12345678"),                 // weak word, same rule
        ("acct 123456 789012", "123456"),                       // 6-digit first group is already full
        ("account number 12345678-9012", "12345678-9012"),      // dash joins: one number
        ("acct 1234 5678 9012 1500", "1234 5678 9012 1500"),    // short first group: grouped form
    ])
    func separateNumberAfterAccountStaysSeparate(text: String, expected: String) {
        #expect(found(text) == [expected])
    }

    @Test func groupedFormDoesNotStartInsideAGroupedIBAN() {
        // Detector alone (no scanner overlap rule): a grouped number may not
        // start right after "digit + space", so no part of the IBAN is taken.
        #expect(found("acct DE89 3704 0044 0532 0130 00").isEmpty)
    }

    @Test func groupedFormStopsAtSeventeenDigits() {
        #expect(found("acct 1234 5678 9012 34567") == ["1234 5678 9012 34567"]) // 17 digits
        #expect(found("acct 1234 5678 9012 345678").isEmpty)                    // 18 digits
    }

    // MARK: No double reports

    @Test func routingNumberIsReportedOnce() {
        let text = "routing number 021000021, checking 12345678"
        let findings = scan(text, with: AIDataOwnershipCore.defaultDetectors)
        #expect(findings.map { String(text[$0.range]) } == ["021000021", "12345678"])
        #expect(findings.allSatisfy { $0.kind == .bankAccount })
    }

    @Test func cardNumberIsReportedOnceAsCard() {
        // The grouped account form also matches a card number; the scanner
        // keeps one finding for the same digits.
        let text = "acct 4242 4242 4242 4242"
        let findings = scan(text, with: AIDataOwnershipCore.defaultDetectors)
        #expect(findings.count == 1)
        #expect(findings.first?.kind == .creditCard)
    }

    @Test func ibanIsReportedOnceAsIBAN() {
        // The account detector sees "0417164300" inside the IBAN; the longer IBAN wins.
        for text in ["acct NL91ABNA0417164300", "account number DE89 3704 0044 0532 0130 00"] {
            let findings = scan(text, with: AIDataOwnershipCore.defaultDetectors)
            #expect(findings.map(\.kind) == [.iban], "\(text)")
        }
    }

    // MARK: Masking

    @Test(arguments: [
        ("account number 1234-5678-9012", "123456789012"),
        ("acct 1234 5678 9012", "123456789012"),
        ("A/C 12345678901", "12345678901"),
    ])
    func outputNeverHasTheFullNumber(text: String, digits: String) {
        let findings = scan(text, with: [BankAccountDetector()])
        #expect(findings.count == 1)
        let masked = findings.first?.maskedValue ?? ""
        #expect(masked.hasPrefix("****"))
        #expect(!masked.filter(\.isNumber).contains(digits))
        #expect(masked.filter(\.isNumber).count <= 4)
    }

    // MARK: Speed

    @Test func runTimeGrowsLinearlyOnOneMegabyte() {
        // Many 6-17 digit numbers with "checking" and "savings" around them.
        // The strong word "acct" is more than 40 characters away from the other numbers.
        let piece = "checking 12345678, savings of 250000, then 120000 in checking and order 987654321 was sent. "
            + "Later, after a long and slow day at home, my acct 1234-5678-9012. "
        func text(_ copies: Int) -> String { String(repeating: piece, count: copies) }
        let large = text(6_500)           // about 1 MB
        #expect(large.utf8.count >= 1_000_000)
        // 10x more text should take about 10x longer; allow 30x for noise.
        // A small floor stops a very fast small run from making the ratio jumpy.
        let smallTime = max(bestTime(text(650)), 0.002)
        let largeTime = bestTime(large)
        #expect(largeTime < smallTime * 30, "100 KB: \(smallTime) s, 1 MB: \(largeTime) s")
        // Two accounts per piece: "checking 12345678" and "acct 1234-5678-9012".
        #expect(BankAccountDetector().detect(in: large).count == 13_000)
    }
}
