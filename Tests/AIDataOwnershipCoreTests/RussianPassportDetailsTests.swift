import Foundation
import Testing
@testable import AIDataOwnershipCore

// Issue #102: a Russian passport number with a department code or a second
// date after it. One date alone is tested in RussianPassportDateTests.swift.
// All numbers are made up (fake data).

/// Everything the full scan finds in one fake user message, as "kind value".
private func scan(_ text: String) -> [String] {
    let message = Message(id: "m1", role: .user, text: text, createdAt: nil)
    let chat = Conversation(id: "c1", title: "Fake", createdAt: nil, updatedAt: nil, messages: [message])
    return Scanner(detectors: AIDataOwnershipCore.defaultDetectors).scan([chat])
        .map { "\($0.kind.rawValue) \(text[$0.range])" }
}

/// Space, no-break space and narrow no-break space.
private let spaces = [" ", "\u{00A0}", "\u{202F}"]

/// The same text with every kind of space between two digits.
private func everySpace(_ text: String) -> [String] {
    spaces.map { space in
        text.replacingOccurrences(of: "(?<=[0-9]) (?=[0-9])", with: space, options: .regularExpression)
    }
}

@Suite("Russian passport number with a department code or two dates after it")
struct RussianPassportDetailsTests {

    // MARK: Found, and the details are not part of the finding

    /// Everything that may follow the number.
    static let details = [
        "770-001", "009-999",
        "12.03.2015 770-001", "12/03/2015 770-001", "2015-03-12 770-001",
        "12.03.2015 12.03.2025", "12/03/2015 12/03/2025", "2015-03-12 2025-03-12", "12.03.2015 2025-03-12",
    ]

    @Test(arguments: details)
    func everyForm(details: String) {
        for number in ["4510 123456", "45 10 123456", "75 1234567"] {
            for (text, value) in zip(everySpace("паспорт \(number) \(details)"), everySpace(number)) {
                #expect(scan(text) == ["passport \(value)"], "\(text)")
            }
        }
        for text in everySpace("паспорт серия 4510 номер 123456 \(details)") {
            #expect(scan(text) == ["passport 4510", "passport 123456"], "\(text)")
        }
    }

    /// The end of a sentence, a line or a word is no digit.
    @Test(arguments: [".", ", 2 копии", "\n2 копии", " г. Москва", " выдан ОВД", ")", "; 5"])
    func textAfterTheDetails(after: String) {
        for details in Self.details {
            #expect(scan("паспорт 4510 123456 \(details)\(after)") == ["passport 4510 123456"], "\(details)")
        }
    }

    @Test(arguments: [
        ("4510 123456 12.03.2015 770-001 — мой паспорт", ["passport 4510 123456"]),
        ("паспорта: 4510 123456 770-001, 4511 654321 01.12.2016 770-002", ["passport 4510 123456", "passport 4511 654321"]),
        ("паспорт 4510 123456 770-001, номер счёта 254489023", ["passport 4510 123456", "bankAccount 254489023"]),
        ("паспорт 4510 123456 770-001, тел. +7 495 123-45-67", ["passport 4510 123456", "phone +7 495 123-45-67"]),
    ])
    func moreInTheSameText(text: String, expected: [String]) {
        #expect(scan(text) == expected)
    }

    @Test func onlyTheNumberIsMasked() {
        #expect(Masker.maskTitle("Паспорт 4510 123456 12.03.2015 770-001", detectors: [])
            == "Паспорт ****3456 12.03.2015 770-001")
    }

    // MARK: Not found

    /// Each line breaks one rule for what may follow the number.
    @Test(arguments: [
        // From the issue.
        "770 001", "770-0012", "770-00-01", "12.03.2015 1500", "770-001 5",
        // Not three digits, a dash and three digits.
        "77-001", "7701-001", "770-01", "770.001", "770/001", "770001", "770- 001",
        // More digits after the last detail.
        "770-001-5", "770-001.5", "770-001/5", "770-001\u{00A0}5", "770-001\u{202F}5",
        "12.03.2015 770-0012", "12.03.2015 770-001 5", "12.03.2015 770-001-5",
        "12.03.2015 12.03.20257", "12.03.2015 12.03.2025 5", "12.03.2015 12.03.2025-5",
        // One of the two is no real date or code.
        "12.03.2015 12.13.2025", "45.13.2015 12.03.2025", "45.13.2015 770-001", "12.03.2015 770 001",
        // Another order, or more details than allowed.
        "770-001 12.03.2015", "770-001 770-002", "12.03.2015 12.03.2025 770-001", "12.03.2015 12.03.2025 12.03.2035",
        // Two details with something else than a space in between.
        "12.03.2015-770-001", "12.03.2015.770-001", "12.03.2015/12.03.2025",
    ])
    func notADetail(details: String) {
        for number in ["4510 123456", "75 1234567", "серия 4510 номер 123456"] {
            for text in everySpace("паспорт \(number) \(details)") {
                #expect(scan(text).isEmpty, "false alarm in: \(text)")
            }
        }
    }

    /// Only a space may stand between the number and the code.
    @Test(arguments: ["-", ".", "/"])
    func codeGluedToTheNumber(sign: String) {
        #expect(scan("паспорт 4510 123456\(sign)770-001").isEmpty)
    }

    /// Without a passport word, or only the details.
    @Test(arguments: [
        "4510 123456 12.03.2015 770-001", "4510 123456 770-001", "4510 123456 12.03.2015 12.03.2025",
        "серия 4510 номер 123456 12.03.2015 770-001", "заказ 4510 123456 770-001",
        "паспорт изделия 4510 123456 770-001", "passport 4510 123456 770-001", "pasaporte 4510 123456 770-001",
        "паспорт 12 4510 123456 770-001",
        "паспорт 770-001", "паспорт 12.03.2015", "паспорт 12.03.2015 770-001", "паспорт 12.03.2015 12.03.2025",
    ])
    func noPassportNumber(text: String) {
        for text in everySpace(text) {
            #expect(scan(text).isEmpty, "false alarm in: \(text)")
        }
    }

    // MARK: Bank accounts stay bank accounts

    @Test(arguments: details)
    func numberOfABankWord(details: String) {
        for word in ["номер счёта", "р/с", "account number"] {
            for text in everySpace("\(word) 75 1234567 \(details), паспорт готов") {
                #expect(scan(text) == ["bankAccount 1234567"], "\(text)")
            }
            // The bank rule joins groups of digits only over a plain space. With
            // the two no-break spaces it reports the last group alone.
            let accounts = ["4510 123456", "123456", "123456"]
            for (text, account) in zip(everySpace("\(word) 4510 123456 \(details), паспорт готов"), accounts) {
                #expect(scan(text) == ["bankAccount \(account)"], "\(text)")
            }
            // The passport word is nearer.
            let passports = everySpace("75 1234567")
            for (text, passport) in zip(everySpace("\(word), паспорт 75 1234567 \(details)"), passports) {
                #expect(scan(text) == ["passport \(passport)"], "\(text)")
            }
        }
    }

    /// 1 of 10 numbers that start with 4 passes the check digit rule of a
    /// 13-digit card together with the first part of the code. The scan already
    /// reported a card there before these rules, and still does.
    @Test func cardStaysACard() {
        #expect(scan("паспорт 4510 123456 000-999") == ["creditCard 4510 123456 000"])
    }

    // MARK: Speed

    static let repeatedPieces: [String] = [
        "4510 123456 12.03.2015 770-001 ", "4510 123456 12.03.2015 12.03.2025 ", "12.03.2015 12.03.2025 ", "770-001 ",
        "паспорт 75 1234567 770-001, ", "серия 4510 номер 123456 12.03.2015 770-001, ",
        "номер счёта 75 1234567 770-001, паспорт ",
    ]

    /// Seconds of work done by this thread, so other tests that run at the
    /// same time change it very little.
    private func time(_ text: String) -> Double {
        func now() -> Double {
            var now = timespec()
            clock_gettime(CLOCK_THREAD_CPUTIME_ID, &now)
            return Double(now.tv_sec) + Double(now.tv_nsec) / 1_000_000_000
        }
        let start = now()
        _ = PassportDetector().detect(in: text)
        return now() - start
    }

    /// 8x more text should take about 8x longer. Quadratic code takes 64x.
    @Test(arguments: repeatedPieces.indices)
    func runTimeGrowsLinearly(index: Int) {
        func text(_ length: Int) -> String {
            let piece = Self.repeatedPieces[index]
            return "паспорт " + String(repeating: piece, count: length / piece.count)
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
