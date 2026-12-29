import Foundation
import Testing
@testable import AIDataOwnershipCore

// Numbers in bold, code or quotes after "social", "savings" or "checking".
// All numbers are fake.

@Suite("Numbers in bold or quotes")
struct BoldNumbersTests {
    private static let ssn = "326-78-6771"
    private static let account = "254489023"

    private func ssns(_ text: String) -> [String] {
        SSNDetector().detect(in: text).map { String(text[$0.range]) }
    }

    private func accounts(_ text: String) -> [String] {
        BankAccountDetector().detect(in: text).map { String(text[$0.range]) }
    }

    @Test(arguments: [
        "my social **\(ssn)**", "my social: **\(ssn)**", "my social is *\(ssn)*", "my social __\(ssn)__",
        "my social `\(ssn)`", "my social is \"\(ssn)\"", "my social is '\(ssn)'", "my social: \u{201C}\(ssn)\u{201D}",
        "my social: \u{00AB}\(ssn)\u{00BB}", "my social \u{2018}\(ssn)\u{2019}", "my social (\(ssn))", "my social [\(ssn)]",
        "**Social:** \(ssn)", "My **social** is \(ssn)", "**Social number:** **\(ssn)**",
        "__Social:__ \(ssn)", "My __social__ is \(ssn)", "_Social:_ \(ssn)", "___Social:___ __\(ssn)__",
    ])
    func socialAndAMarkedNumber(text: String) {
        #expect(ssns(text) == [Self.ssn])
    }

    @Test(arguments: [
        "social media **\(ssn)**", "**social media** \(ssn)", "social (media) \(ssn)", "social, call **\(ssn)**",
        "**social**" + String(repeating: " ", count: 13) + ssn,   // "social" is 21 characters before
        "my_social: \(ssn)", "anti__social: \(ssn)", "2_social: \(ssn)", "____social: \(ssn)",   // "_" inside a name is no bold mark
    ])
    func otherWordsInBetweenStillStopIt(text: String) {
        #expect(ssns(text).isEmpty)
    }

    @Test(arguments: [
        "savings account: **\(account)**", "savings: *\(account)*", "savings: __\(account)__", "checking: `\(account)`",
        "my savings account is \"\(account)\"", "my savings is '\(account)'", "savings: \u{201C}\(account)\u{201D}",
        "savings: \u{00AB}\(account)\u{00BB}", "savings: \u{2018}\(account)\u{2019}", "**Savings account:** \(account)", "**Savings** account **number** is **\(account)**",
        "**Checking:** \(account).",
        // the next line is another sentence, and marks around the whole text don't make an amount
        "**Savings: \(account)**\nFiles attached below.", "savings: **\(account)**\nItems below", "savings: **\(account)**\r\nTimes are hard",
        "**Savings: \(account)** Files attached", "**checking \(account)** points to note", "savings: \(account)\nMiles is here",
        "account number \(account)\nFiles attached", "**Savings: \(account).50**", "savings: **\(account)**.", "savings: **\(account)**, 50 files",
        "__Savings:__ \(account)", "_Checking:_ \(account)", "___Savings account:___ __\(account)__",
        // a currency sign that belongs to the next amount, or more than two digits after the comma
        "savings: **\(account)** $50 fee", "savings: **\(account)** $ 50 fee", "savings: **\(account)**€20", "savings: **\(account),2026**",
    ])
    func savingsAndAMarkedNumber(text: String) {
        #expect(accounts(text) == [Self.account])
    }

    @Test(arguments: [
        "savings: **250000** dollars", "savings: \"250000\" usd", "savings: **250000 dollars**", "**savings:** 250000 dollars",
        "savings: **$250000**", "savings: $**250000**", "savings: ***250000***dollars",
        "savings: **250000.00** dollars", "savings: **250000,00**", "savings: **250000** **dollars**", "savings: **150000** EUR",
        "savings: \"150000\" euros", "account number 1000000 rows", "savings: 250000\u{00A0}dollars", "savings: `250000`\tusd",
        "I saved **1500000** in my savings", "savings goal: **1500000**", "savings (1500000)",
        "savings: **150000** €", "savings: **150000€**", "savings: **150000**$", "savings: \"150000\" £.", "savings: **150000 €**", "savings: **150000** ₹\n5 people",
        "my_savings: 1500000", "total__savings: 1500000", "____savings: 1500000",
    ])
    func amountsAreNotAnAccount(text: String) {
        #expect(accounts(text).isEmpty)
    }

    /// 10x more text should take about 10x longer; quadratic code would take ~100x.
    @Test(arguments: ["**", " *", "savings **", "social \"", "savings: **254489023** "])
    func manyMarksScanInLinearTime(piece: String) {
        func bestTime(_ bytes: Int) -> Double {
            let text = "social savings " + String(repeating: piece, count: bytes / piece.utf8.count)
                + ". social **\(Self.ssn)** and savings **\(Self.account)**"
            return (0..<3).map { _ in
                let start = Date()
                #expect(ssns(text) == [Self.ssn])
                #expect(accounts(text).last == Self.account)
                return Date().timeIntervalSince(start)
            }.min() ?? 0
        }
        let small = max(bestTime(20_000), 0.005)
        let large = bestTime(200_000)
        #expect(large < small * 30, "20 KB: \(small) s, 200 KB: \(large) s")
    }
}
