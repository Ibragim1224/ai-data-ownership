import Foundation
import Testing
@testable import AIDataOwnershipCore

// Issue #91: a Russian passport number with the issue date right after it.
// All numbers are made up (fake data).

private func findings(in text: String) -> [Finding] {
    let message = Message(id: "m1", role: .user, text: text, createdAt: nil)
    let chat = Conversation(id: "c1", title: "Fake", createdAt: nil, updatedAt: nil, messages: [message])
    return Scanner(detectors: AIDataOwnershipCore.defaultDetectors).scan([chat])
}

/// Everything the full scan finds in one fake user message, as "kind value".
private func scan(_ text: String) -> [String] {
    findings(in: text).map { "\($0.kind.rawValue) \(text[$0.range])" }
}

@Suite("Russian passport number with a date after it")
struct RussianPassportDateTests {

    // MARK: Found, and the date is not part of the finding

    @Test(arguments: [
        // From the issue.
        ("паспорт 4510 123456 12.03.2015", ["4510 123456"]),
        ("паспорт 45 10 123456 12/03/2015", ["45 10 123456"]),
        ("загранпаспорт 75 1234567 2015-03-12", ["75 1234567"]),
        ("паспорт 4510 123456 12.03.2015 г.", ["4510 123456"]),
        ("паспорт серия 4510 номер 123456 12.03.2015", ["4510", "123456"]),
        // The end of a sentence, a line or a word is no digit.
        ("паспорт 4510 123456 12.03.2015.", ["4510 123456"]),
        ("паспорт 4510 123456 12.03.2015г.", ["4510 123456"]),
        ("паспорт 4510 123456 12.03.2015, 2 копии", ["4510 123456"]),
        ("паспорт 4510 123456 12.03.2015\n2 копии", ["4510 123456"]),
        // The word after the number, and two passports in one line.
        ("4510 123456 12.03.2015 — мой паспорт", ["4510 123456"]),
        ("паспорта: 4510 123456 12.03.2015, 4511 654321 01.12.2016", ["4510 123456", "4511 654321"]),
    ])
    func found(text: String, expected: [String]) {
        #expect(scan(text) == expected.map { "passport \($0)" })
    }

    /// Every number form with every date form and every kind of space.
    @Test(arguments: ["12.03.2015", "12/03/2015", "2015-03-12"])
    func everyForm(date: String) {
        for space in [" ", "\u{00A0}", "\u{202F}"] {
            for number in ["4510 123456", "45 10 123456", "75 1234567"] {
                #expect(scan("паспорт \(number)\(space)\(date)") == ["passport \(number)"])
            }
            #expect(scan("паспорт серия 45 10, номер: 123456\(space)\(date)") == ["passport 45 10", "passport 123456"])
        }
    }

    /// The first and last day, month and year that count.
    @Test(arguments: [
        "01.01.1900", "09.09.1999", "10.10.2000", "19.11.2009", "20.12.2010", "29.02.2016", "30.06.2020", "31.12.2099",
        "1900-01-01", "2099-12-31", "01/01/1900", "31/12/2099",
    ])
    func realDates(date: String) {
        #expect(scan("паспорт 4510 123456 \(date)") == ["passport 4510 123456"])
    }

    @Test func onlyTheNumberIsMasked() {
        #expect(findings(in: "паспорт 4510 123456 12.03.2015").map(\.maskedValue) == ["****3456"])
        #expect(Masker.maskTitle("Паспорт 4510 123456 12.03.2015", detectors: []) == "Паспорт ****3456 12.03.2015")
    }

    // MARK: Not found

    @Test(arguments: [
        // From the issue.
        "заказ 4510 123456 12.03.2015",
        "паспорт изделия 4510 123456 12.03.2015",
        "паспорт 4510 123456 78",
        "паспорт 4510 123456 45.13.2015",
        "паспорт 4510 123456 12.03.2015.7",
        "паспорт 4510 123456 192.168.0.1",
        // Only the Russian word counts for these forms, as without a date.
        "passport 4510 123456 12.03.2015",
        "pasaporte 4510 123456 12.03.2015",
        // More digits in front.
        "паспорт 12 4510 123456 12.03.2015",
    ])
    func notFound(text: String) {
        #expect(scan(text).isEmpty, "false alarm in: \(text)")
    }

    /// Each line breaks one rule for the date.
    @Test(arguments: [
        "00.03.2015", "32.03.2015", "40.03.2015", "12.00.2015", "12.13.2015", "12.20.2015", "12.03.1815", "12.03.2115",
        "00/03/2015", "32/03/2015", "12/00/2015", "12/13/2015", "12/03/1815",
        "2015-03-00", "2015-03-32", "2015-00-12", "2015-13-12", "1815-03-12",
        "03/25/2015",                                    // month first
        "12.03/2015", "12/03.2015", "2015-03.12",        // two kinds of separators
        "12-03-2015", "2015.03.12", "2015/03/12",        // other orders
        "1.03.2015", "12.3.2015", "12.03.15", "12.03", "2015", "12 03 2015",
        // More digits after the date.
        "12.03.20157", "12.03.2015 7", "12.03.2015\u{00A0}7", "12.03.2015\u{202F}7", "12.03.2015.7",
        "12.03.2015/7", "12.03.2015-7", "12/03/2015/7", "12/03/2015 7", "2015-03-127", "2015-03-12-7", "2015-03-12 7",
    ])
    func notADate(date: String) {
        #expect(scan("паспорт 4510 123456 \(date)").isEmpty)
        #expect(scan("паспорт 75 1234567 \(date)").isEmpty)
        #expect(scan("паспорт серия 4510 номер 123456 \(date)").isEmpty)
    }

    /// Only a space may stand between the number and the date.
    @Test(arguments: [".", "/", "-", ""])
    func dateGluedToTheNumber(sign: String) {
        #expect(scan("паспорт 4510 123456\(sign)12.03.2015").isEmpty)
    }

    // MARK: As before

    /// These were found before: something else than one space is in between.
    @Test(arguments: [", ", " выдан ", " от ", "\n", ",", "  ", " (", "; "])
    func otherTextBeforeTheDate(between: String) {
        #expect(scan("паспорт 4510 123456\(between)12.03.2015") == ["passport 4510 123456"])
        #expect(scan("паспорт серия 4510 номер 123456\(between)12.03.2015") == ["passport 4510", "passport 123456"])
    }

    /// A passport number, a date and another kind of number in one text.
    @Test(arguments: [
        ("паспорт 4510 123456 12.03.2015, номер счёта 254489023", ["passport 4510 123456", "bankAccount 254489023"]),
        ("паспорт 75 1234567 2015-03-12 номер счёта 254489023", ["passport 75 1234567", "bankAccount 254489023"]),
        ("паспорт серия 4510 номер 123456 12.03.2015, р/с 254489023",
         ["passport 4510", "passport 123456", "bankAccount 254489023"]),
        ("номер счёта 254489023, паспорт 4510 123456 12.03.2015", ["bankAccount 254489023", "passport 4510 123456"]),
        ("паспорт 4510 123456 12.03.2015, тел. +7 495 123-45-67", ["passport 4510 123456", "phone +7 495 123-45-67"]),
        ("паспорт 4510 123456 12.03.2015 ivan@fakemail-demo.com", ["passport 4510 123456", "email ivan@fakemail-demo.com"]),
    ])
    func otherKinds(text: String, expected: [String]) {
        #expect(scan(text) == expected)
    }

    /// The bank word is directly before the number, so it stays the bank
    /// account that was found before, although a passport word is near too.
    @Test(arguments: [
        ("номер счёта 75 1234567 12.03.2015, паспорт готов", "1234567"),
        ("номер счёта 4510 123456 12.03.2015, паспорт готов", "4510 123456"),
        ("р/с: 45 10 123456 2015-03-12, паспорт готов", "123456"),
        ("паспорт готов, номер счёта 75 1234567 12.03.2015", "1234567"),
        ("75\u{00A0}1234567\u{00A0}12.03.2015 номер счёта, паспорт", "1234567"),
        ("номер счёта 75 1234567\u{202F}12.03.2015, паспорт готов", "1234567"),
        ("паспорт готов, account number 75 1234567 12.03.2015", "1234567"),
        ("75 1234567 12.03.2015 account number, паспорт", "1234567"),
        ("bank account 18 6141215 1953-11-11. паспорт", "6141215"),
        ("savings 4510 123456 12.03.2015, паспорт готов", "4510 123456"),
    ])
    func numberOfABankWord(text: String, expected: String) {
        #expect(scan(text) == ["bankAccount \(expected)"])
    }

    /// Every strong English bank word counts, as in `BankAccountDetector`.
    @Test(arguments: [
        "bank account", "Account number", "account num", "account no", "account #", "acct", "acc number", "acc num", "acc no",
        "acc #", "A/C",
    ])
    func numberOfAnEnglishBankWord(word: String) {
        #expect(scan("\(word) 75 1234567 12.03.2015, паспорт прилагаю") == ["bankAccount 1234567"])
        #expect(scan("\(word) 45 10 123456 12.03.2015, паспорт прилагаю") == ["bankAccount 123456"])
        #expect(scan("\(word) 4510 123456 12.03.2015, паспорт прилагаю") == ["bankAccount 4510 123456"])
    }

    /// A bank word is near, but the passport word is nearer. In the last two
    /// lines the bank rules find nothing, so the number must not get lost.
    @Test(arguments: [
        ("account number, паспорт 75 1234567 12.03.2015", "75 1234567"),
        ("account number и паспорт 45 10 123456 12.03.2015", "45 10 123456"),
        ("номер счёта, паспорт 75 1234567 12.03.2015", "75 1234567"),
        ("паспорт 75 1234567 12.03.2015, account number ниже", "75 1234567"),
        ("75 1234567 12.03.2015 паспорт, account number ниже", "75 1234567"),
        ("savings 75 1234567 12.03.2015, паспорт готов", "75 1234567"),
        ("checking account 45 10 123456 12.03.2015, паспорт готов", "45 10 123456"),
    ])
    func passportWordIsNearer(text: String, expected: String) {
        #expect(scan(text) == ["passport \(expected)"])
    }

    /// The bank word moves away one character at a time. The number changes
    /// from bank account to passport and is found at every distance.
    @Test(arguments: ["номер счёта", "account number"])
    func bankWordAtTheEdge(word: String) {
        for spaces in 1...50 {
            let text = word + String(repeating: " ", count: spaces) + "75 1234567 12.03.2015, паспорт"
            // 3 characters ("75 ") are between the spaces and the account number.
            let isNear = word.count + spaces + 3 <= 40
            #expect(scan(text) == [isNear ? "bankAccount 1234567" : "passport 75 1234567"], "\(spaces) spaces")
        }
    }

    /// "серия … номер …" gives the same result with and without a date.
    @Test(arguments: [
        "паспорт для расчётного счёта: серия 4510 номер 123456", "р/с, серия 4510 номер 123456",
        "account number: серия 4510 номер 123456",
    ])
    func seriesNearABankWord(text: String) {
        for after in ["", " 12.03.2015", "\u{00A0}2015-03-12"] {
            #expect(scan(text + after + " (паспорт)") == ["passport 4510", "bankAccount 123456"])
        }
    }

    /// Without a date directly after the number, nothing changed: here the
    /// longer passport form wins over the bank account.
    @Test(arguments: [", паспорт готов", ",12 (паспорт готов)", " (2 шт.), паспорт готов"])
    func bankWordWithoutADate(after: String) {
        #expect(scan("номер счёта 75 1234567\(after)") == ["passport 75 1234567"])
    }

    // MARK: Speed

    static let repeatedPieces: [String] = [
        "4510 123456 12.03.2015 ", "паспорт 4510 123456 12.03.2015, ", "12.03.2015 ", "2015-03-12 75 1234567 ",
        "серия 4510 номер 123456 12.03.2015, ", "номер счёта 75 1234567 2015-03-12, паспорт ",
        "account number 75 1234567 2015-03-12, паспорт ",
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
