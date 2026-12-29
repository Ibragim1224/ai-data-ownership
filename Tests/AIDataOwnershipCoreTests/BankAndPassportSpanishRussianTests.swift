import Foundation
import Testing
@testable import AIDataOwnershipCore

// Issue #84: passport and bank account numbers next to Spanish or Russian
// words. All numbers are made up (fake data).

/// Everything the full scan finds in one fake user message, as "kind value".
private func scan(_ text: String) -> [String] {
    findings(in: text).map { "\($0.kind.rawValue) \(text[$0.range])" }
}

private func findings(in text: String) -> [Finding] {
    let message = Message(id: "m1", role: .user, text: text, createdAt: nil)
    let chat = Conversation(id: "c1", title: "Fake", createdAt: nil, updatedAt: nil, messages: [message])
    return Scanner(detectors: AIDataOwnershipCore.defaultDetectors).scan([chat])
}

private let account20 = "40817810099910004312"

// MARK: - Passport

@Suite("Passport: Spanish and Russian words")
struct PassportSpanishRussianTests {

    @Test(arguments: [
        ("mi pasaporte es AAA000000", ["AAA000000"]),
        ("PASAPORTE: AAA000000", ["AAA000000"]),
        ("AAA000000 y BBB000001 son los pasaportes", ["AAA000000", "BBB000001"]),
        ("мой паспорт 4510 123456", ["4510 123456"]),
        ("МОЙ ПАСПОРТ 4510 123456", ["4510 123456"]),
        ("паспорт 45 10 123456", ["45 10 123456"]),
        ("загранпаспорт 75 1234567", ["75 1234567"]),
        ("загранпаспорт 751234567", ["751234567"]),
        ("паспорт: 4510\u{00A0}123456", ["4510\u{00A0}123456"]),
        ("4510 123456 — это мой паспорт", ["4510 123456"]),
        ("паспортные данные: 4510 123456", ["4510 123456"]),
        ("нет паспортных данных 4510 123456", ["4510 123456"]),
        ("по паспортным данным 4510 123456", ["4510 123456"]),
        ("с паспортными данными 4510 123456", ["4510 123456"]),
        // The series and the number are two findings.
        ("паспорт: серия 4510 номер 123456", ["4510", "123456"]),
        ("паспорт серия 45 10 номер 123456", ["45 10", "123456"]),
        ("Паспорт\nСерия: 4510\nНомер: 123456", ["4510", "123456"]),
        ("паспорт серии 4510, номер 123456", ["4510", "123456"]),
    ])
    func found(text: String, expected: [String]) {
        #expect(scan(text) == expected.map { "passport \($0)" })
    }

    @Test(arguments: [
        "паспорт", "паспорта", "паспорту", "паспортом", "паспорте",
        "паспортов", "паспортам", "паспортами", "паспортах",
    ])
    func everyCaseForm(word: String) {
        #expect(scan("\(word) 4510 123456") == ["passport 4510 123456"])
        #expect(scan("загран\(word) 751234567") == ["passport 751234567"])
    }

    /// The paper that comes with a product.
    @Test(arguments: ["изделия", "товара", "прибора", "качества", "безопасности", "сделки"])
    func productPaperIsNoPassport(word: String) {
        #expect(scan("паспорт \(word) 123456789").isEmpty)
        #expect(scan("в паспорте \(word) 4510 123456").isEmpty)
        // Also when only "паспорт" is within the 40 characters.
        let gap = String(repeating: "-", count: 30)
        #expect(scan("123456789 \(gap) паспорт \(word)").isEmpty)
        // Another passport word nearby still counts.
        #expect(scan("паспорт \(word), мой паспорт 123456789") == ["passport 123456789"])
    }

    @Test(arguments: [
        "4510 123456",                          // no word
        "passport 4510 123456",                 // the Russian forms need a Russian word
        "pasaporte 4510 123456",
        "pasaporte 75 1234567",
        "pasaporte: серия 4510 номер 123456",
        "паспортный стол 123456789",            // passport office
        "паспортист 123456789",
        "паспорт 4510123456",                   // 10 digits without a space
        "паспорт 451 0123456",
        // Part of a longer chain of digits.
        "паспорт 12 4510 123456",
        "паспорт 4510 123456 78",
        "паспорт 4510 123456-78",
        "паспорт 4510 1234567",
        "паспорт 1.4510 123456",
        "паспорт серия 4510 номер 1234567",
        "паспорт серия 4510 номер 123456 78",
        // Amounts and other numbers.
        "паспорт стоит 123456789 рублей",
        "паспорт, ИНН 123456789",
        "мой паспорт и билет № 48213907",
    ])
    func notFound(text: String) {
        #expect(scan(text).isEmpty, "false alarm in: \(text)")
    }

    @Test func windowIsFortyCharacters() {
        // The word has 7 letters, so 33 more characters fit.
        #expect(scan("паспорт" + String(repeating: " ", count: 33) + "4510 123456").count == 1)
        #expect(scan("паспорт" + String(repeating: " ", count: 34) + "4510 123456").isEmpty)
        #expect(scan("4510 123456" + String(repeating: " ", count: 33) + "паспорт").count == 1)
        #expect(scan("4510 123456" + String(repeating: " ", count: 34) + "паспорт").isEmpty)
    }
}

// MARK: - Bank account

@Suite("Bank account: Spanish and Russian words")
struct BankAccountSpanishRussianTests {

    @Test(arguments: [
        ("mi número de cuenta es 254489023", "254489023"),
        ("cuenta bancaria: 1234 5678 9012", "1234 5678 9012"),
        ("расчётный счёт \(account20)", account20),
        ("на р/с \(account20)", account20),
        ("р/с\(account20)", account20),
        ("р/с \(account20) 1500", account20),
        ("cuenta corriente \(account20)", account20),
        ("254489023 es mi cuenta bancaria", "254489023"),
        ("ИНН 7701234567 р/с \(account20) БИК 044525225", account20),
        ("cta. 254489023", "254489023"),
        ("CTA. 254489023", "254489023"),
        ("CTA. CTE. 254489023", "254489023"),
        ("CTA.: 254489023", "254489023"),
        ("CTA. # 254489023", "254489023"),
        ("CTA.: N° 254489023", "254489023"),
        ("CTA. № 254489023", "254489023"),
        ("CTA. N° 254489023", "254489023"),
        ("CTA. Nº: 254489023", "254489023"),
        ("CTA. No. 254489023", "254489023"),
        ("CTA. NRO. 254489023", "254489023"),
        ("р/с \(account20), БИК — 044525225", account20),
        ("р/с \(account20), ИНН – 7701234567", account20),
        ("номер счёта 12345678901234567", "12345678901234567"),
    ])
    func found(text: String, expected: String) {
        #expect(scan(text) == ["bankAccount \(expected)"])
    }

    static let words: [String] = [
        // With and without accents, and with the accent as a separate mark.
        "número de cuenta", "numero de cuenta", "nu\u{0301}mero de cuenta", "NÚMERO DE CUENTA",
        "núm. de cuenta", "num. de cuenta", "n.º de cuenta", "nº de cuenta", "n° de cuenta", "N° de cuenta",
        "nro. de cuenta", "no. de cuenta", "cuenta bancaria", "cuenta corriente", "cuenta de ahorro",
        "cuenta de ahorros", "cuenta de banco", "cta.", "Cta.", "cta. cte.",
        "номер счёта", "номер счета", "номер сче\u{0308}та", "НОМЕР СЧЁТА", "номера счетов", "номером счёта",
        "номеру счёта", "номере счёта", "номеров счетов", "номерам счетов", "номерами счетов", "номерах счетов",
        "банковский счёт", "банковскии\u{0306} счет", "банковского счёта", "банковскому счёту",
        "банковским счётом", "банковском счёте", "банковские счета", "банковских счетов",
        "банковским счетам", "банковскими счетами", "банковских счетах",
        "расчётный счёт", "расчетный счет", "расчётного счёта", "расчётному счёту", "расчётным счётом",
        "расчётном счёте", "расчётные счета", "расчётных счетов", "расчётным счетам",
        "расчётными счетами", "расчётных счетах", "номер расчётного счёта", "номера расчётных счетов",
        "р/с", "Р/С", "р/сч", "р/сч.",
    ]

    @Test func windowIsFortyCharacters() {
        // The words have 15 letters, so 25 more characters fit.
        #expect(scan("cuenta bancaria" + String(repeating: " ", count: 25) + "254489023") == ["bankAccount 254489023"])
        #expect(scan("cuenta bancaria" + String(repeating: " ", count: 26) + "254489023").isEmpty)
        #expect(scan("254489023" + String(repeating: " ", count: 25) + "cuenta bancaria") == ["bankAccount 254489023"])
        #expect(scan("254489023" + String(repeating: " ", count: 26) + "cuenta bancaria").isEmpty)
    }

    @Test(arguments: words)
    func everyWord(word: String) {
        #expect(scan("\(word) 254489023") == ["bankAccount 254489023"])
        #expect(scan("\(word) \(account20)") == ["bankAccount \(account20)"])
    }

    @Test(arguments: [
        // From the issue.
        "Ten en cuenta que el pedido 48213907 sale el lunes.",
        "La cuenta del restaurante fue de 1250000 pesos.",
        "Perdí la cuenta después de 100000 pasos.",
        "Mi cuenta de Instagram llegó a 150000 seguidores.",
        "en mi cuenta de ahorros tengo 1500000 pesos",
        "Счёт матча 3:2, билет 00481516.",
        "Пришлите счёт за заказ 48213907.",
        "За счёт фирмы купили 1500000 скрепок.",
        "на расчётный счёт поступило 1500000 рублей",
        "номер счёта на оплату 48213907",
        "Счётчик воды показывает 00012345.",
        "cuenta 48213907",
        "счёт 48213907",
        "счёт \(account20)",
        // 20 digits need one of the new words.
        account20,
        "account number \(account20)",
        "my bank account \(account20)",
        // 18, 19 and 21 digits are no account.
        "р/с 408178100999100043",
        "р/с 4081781009991000431",
        "р/с 408178100999100043121",
        "р/с \(account20)-1",
        // Invoices, and words that only look like a bank word.
        "номер счёта-фактуры 48213907",
        "номер счета фактуры 48213907",
        "скорость 100 р/сутки, заказ 48213907",
        "The CTA. Order 48213907 is late.",
        "The CTA. Now 48213907 is late.",
        "cuenta de ahorros: $1500000",
    ])
    func notFound(text: String) {
        #expect(scan(text).isEmpty, "false alarm in: \(text)")
    }

    @Test(arguments: [
        "pesos", "euros", "dólares", "dolares", "do\u{0301}lares", "soles",
        "руб", "руб.", "рублей", "рубля", "долларов", "евро", "₽", "€",
    ])
    func amountsAreNotAccounts(unit: String) {
        for amount in ["1500000 \(unit)", "1500000\(unit)", "1500000,50 \(unit)", "**1500000** \(unit)"] {
            #expect(scan("cuenta bancaria, р/с: \(amount)").isEmpty, "\(amount)")
        }
    }

    @Test func aWordThatStartsLikeAUnitIsNoAmount() {
        #expect(scan("р/с 254489023 европейский банк") == ["bankAccount 254489023"])
        #expect(scan("cuenta bancaria 254489023 pesosito") == ["bankAccount 254489023"])
    }

    @Test(arguments: [
        "БИК", "ИНН", "КПП", "ОГРН", "тел.", "телефон", "NIT", "RUC", "CUIT", "tel.", "teléfono",
    ])
    func numberAfterAnotherLabel(label: String) {
        for form in ["\(label) — 482139071", "\(label) – 482139071", "\(label) 482139071", "\(label): 482139071", "\(label) № 482139071", "\(label) N° 482139071"] {
            #expect(scan("р/с, cuenta bancaria, \(form)").isEmpty, "\(form)")
        }
        // Only directly after it.
        #expect(scan("\(label) y cuenta bancaria 482139071") == ["bankAccount 482139071"])
    }

    @Test func taxNumberPair() {
        #expect(scan("р/с, ИНН/КПП 7701234567/770101001").isEmpty)
    }

    // MARK: Other kinds keep their numbers

    @Test(arguments: [
        ("cuenta bancaria, llama al +34 612345678", ["phone +34 612345678"]),
        ("mi pasaporte y mi whatsapp +34 612345678", ["phone +34 612345678"]),
        ("cuenta bancaria, my number is 2025550143", ["phone 2025550143"]),
        ("cuenta bancaria, 48213907@fakemail-demo.com", ["email 48213907@fakemail-demo.com"]),
        ("cuenta bancaria 4111 1111 1111 1111", ["creditCard 4111 1111 1111 1111"]),
        ("cuenta bancaria ES91 2100 0418 4502 0005 1332", ["iban ES91 2100 0418 4502 0005 1332"]),
        ("cuenta bancaria, routing 021000021", ["bankAccount 021000021"]),
        // A passport number and an account number in one line, both ways.
        ("паспорт 4510 123456, номер счёта \(account20)", ["passport 4510 123456", "bankAccount \(account20)"]),
        ("паспорт 335805741, номер счёта 254489023", ["passport 335805741", "bankAccount 254489023"]),
        ("номер счёта 254489023, паспорт 335805741", ["bankAccount 254489023", "passport 335805741"]),
        ("My passport 335805741, cuenta bancaria 254489023", ["passport 335805741", "bankAccount 254489023"]),
        // With the English word, the number is a bank account only if the bank
        // word is directly before it.
        ("My passport (for the cuenta bancaria) is 335805741", ["passport 335805741"]),
        ("My passport for the cuenta bancaria, 335805741", ["passport 335805741"]),
        ("My passport is 335805741 (cuenta bancaria)", ["passport 335805741"]),
        ("My passport 335805741, cuenta bancaria: # 254489023", ["passport 335805741", "bankAccount 254489023"]),
        ("My passport 335805741, р/с № 254489023", ["passport 335805741", "bankAccount 254489023"]),
        ("My passport is lost. Mi cuenta bancaria es 254489023", ["bankAccount 254489023"]),
        ("My passport is lost, my cuenta bancaria is 254489023", ["bankAccount 254489023"]),
        ("335805741 (паспорт), р/с 254489023", ["passport 335805741", "bankAccount 254489023"]),
        ("паспорт серия 4510 номер 123456, р/с \(account20)",
         ["passport 4510", "passport 123456", "bankAccount \(account20)"]),
    ])
    func otherKinds(text: String, expected: [String]) {
        #expect(scan(text) == expected)
    }

    /// A number that counts because of an English word is not affected by the
    /// new rules.
    @Test func englishWordsWorkAsBefore() {
        #expect(scan("account number 254489023 pesos, cuenta bancaria") == ["bankAccount 254489023"])
        #expect(scan("passport 335805741 pesos, pasaporte") == ["passport 335805741"])
    }

    /// The scanner drops double matches, so this looks at one detector alone.
    @Test func eachDetectorReportsANumberOnce() {
        let bank = BankAccountDetector(), passport = PassportDetector()
        #expect(bank.detect(in: "account number 254489023, cuenta bancaria").count == 1)
        #expect(passport.detect(in: "passport 335805741, pasaporte").count == 1)
        // Left to the routing number detector.
        #expect(bank.detect(in: "cuenta bancaria, routing 021000021").isEmpty)
    }

    // MARK: Masking

    @Test func valuesAreMasked() {
        #expect(findings(in: "паспорт 4510 123456").map(\.maskedValue) == ["****3456"])
        #expect(findings(in: "паспорт серия 4510 номер 123456").map(\.maskedValue) == ["********", "********"])
        #expect(findings(in: "р/с \(account20)").map(\.maskedValue) == ["****4312"])
        #expect(Masker.maskTitle("Мой паспорт 4510 123456", detectors: []) == "Мой паспорт ****3456")
        #expect(Masker.maskTitle("Mi número de cuenta 48213907", detectors: []) == "Mi número de cuenta ****3907")
    }

    // MARK: Speed

    static let repeatedPieces: [String] = [
        "мой паспорт 4510 123456, номер расчётного счёта \(account20). ",
        "mi pasaporte es AAA000000 y mi número de cuenta es 254489023. ",
        "Просто длинный русский текст без номеров. ",
        "Un texto largo en español sin números. ",
        "паспорт ", "cuenta de ", "номер счёта ", "серия 4510 номер ", "ИНН 482139071 р/с ",
        "4510 123456 ", "\(account20) ", "р/с 1234 ",
    ]

    /// Seconds of work done by this thread, so other tests that run at the
    /// same time change it very little.
    private func threadTime() -> Double {
        var now = timespec()
        clock_gettime(CLOCK_THREAD_CPUTIME_ID, &now)
        return Double(now.tv_sec) + Double(now.tv_nsec) / 1_000_000_000
    }

    private func time(_ text: String) -> Double {
        let start = threadTime()
        _ = PassportDetector().detect(in: text)
        _ = BankAccountDetector().detect(in: text)
        return threadTime() - start
    }

    /// 8x more text should take about 8x longer. Quadratic code takes 64x.
    @Test(arguments: repeatedPieces.indices)
    func runTimeGrowsLinearly(index: Int) {
        func text(_ length: Int) -> String {
            let piece = Self.repeatedPieces[index]
            return "паспорт, р/с " + String(repeating: piece, count: length / piece.count)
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

    /// Words with a very long run of spaces after them.
    @Test func longRunsOfSpaces() {
        let spaces = String(repeating: " ", count: 200_000)
        for word in ["паспорт", "номер", "cuenta de", "серия", "номер счёта", "cta.", "CTA.", "ИНН"] {
            #expect(time("р/с паспорт " + word + spaces + "254489023") < 2, "\(word)")
        }
    }
}
