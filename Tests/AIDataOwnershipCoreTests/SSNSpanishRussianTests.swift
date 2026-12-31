import Foundation
import Testing
@testable import AIDataOwnershipCore

// Issue #103: Social Security numbers next to Spanish or Russian words.
// All numbers are made up (fake data).

private func findings(in messages: [Message]) -> [Finding] {
    let chat = Conversation(id: "c1", title: "Fake", createdAt: nil, updatedAt: nil, messages: messages)
    return Scanner(detectors: AIDataOwnershipCore.defaultDetectors).scan([chat])
}

/// Everything the full scan finds in one fake user message, as "kind value".
private func scan(_ text: String) -> [String] {
    findings(in: [Message(id: "m1", role: .user, text: text, createdAt: nil)])
        .map { "\($0.kind.rawValue) \(text[$0.range])" }
}

@Suite("SSN with Spanish and Russian words")
struct SSNSpanishRussianTests {

    // MARK: Found

    @Test(arguments: [
        // From the issue.
        ("mi número de seguro social es 123-45-6789", "123-45-6789"),
        ("seguro social: 123456789", "123456789"),
        ("мой номер социального страхования 123-45-6789", "123-45-6789"),
        ("номер соцстрахования: 123 45 6789", "123 45 6789"),
        // The word after the number, other words in between, a new line.
        ("123-45-6789 es mi seguro social", "123-45-6789"),
        ("123-45-6789 — это мой номер соцстрахования", "123-45-6789"),
        ("Seguridad social de mi esposa Ana: 123-45-6789", "123-45-6789"),
        // ("es", so the English "social" rule does not find it.)
        ("Seguro\nsocial es\n123-45-6789", "123-45-6789"),
        ("номер социального\nстрахования 123-45-6789", "123-45-6789"),
        // Every separator that the English rules know, and a tax number (ITIN).
        ("seguro social 123.45.6789", "123.45.6789"),
        ("seguro social 123\u{2013}45\u{2013}6789", "123\u{2013}45\u{2013}6789"),
        ("соцстрахование 123\u{2014}45\u{2014}6789", "123\u{2014}45\u{2014}6789"),
        ("соцстрахование 123\u{00A0}45\u{00A0}6789", "123\u{00A0}45\u{00A0}6789"),
        ("seguro social 912-94-4567", "912-94-4567"),
    ])
    func found(text: String, expected: String) {
        #expect(scan(text) == ["ssn \(expected)"])
    }

    /// Every word form, in any capitals, for a number with and without separators.
    /// With "es" in between, because the English rule already reads
    /// "social 123-45-6789" and "social: 123-45-6789".
    @Test(arguments: [
        "seguro social", "seguridad social",
        "социальное страхование", "социального страхования", "социальному страхованию",
        "социальным страхованием", "социальном страховании",
        "социальное обеспечение", "социального обеспечения", "социальному обеспечению",
        "социальным обеспечением", "социальном обеспечении",
        "соцстрах", "соцстраха", "соцстрахование", "соцстрахования", "соцстрахованию", "соцстрахованием", "соцстраховании",
        "соцобеспечение", "соцобеспечения", "соцобеспечению", "соцобеспечением", "соцобеспечении",
    ])
    func everyWordForm(word: String) {
        for form in [word, word.uppercased(), word.capitalized] {
            #expect(scan("\(form) es 123-45-6789") == ["ssn 123-45-6789"], "\(form)")
            #expect(scan("\(form) es 123456789") == ["ssn 123456789"], "\(form)")
        }
    }

    /// What may stand between the word and a number without separators.
    @Test(arguments: [
        " ", ": ", ":", " es ", " es: ", " ES ", " это ", " — это ", " номер ", " número ", " numero ", " NÚMERO: ",
        " nu\u{0301}mero ",                                   // ú as two characters
        " # ", " #", " № ", " №", " - ", " – ", " — ", " \"", " '", " «", " “", " ‘", " „", " ‚", " ‹", " ›", ": **", " __", ":** ", ":__ ", " `", "\n",
        ":\n", " número es: **",
    ])
    func directlyBefore(between: String) {
        for word in ["seguro social", "соцстрахование"] {
            #expect(scan("\(word)\(between)123456789") == ["ssn 123456789"])
        }
    }

    @Test(arguments: [
        "**Seguro social:** 123456789", "**Número de seguro social**: 123456789", "__Seguro social:__ 123456789",
        "`Соцстрахование`: 123456789", "«соцстрахование»: 123456789", "соцстрахование „123456789“",
    ])
    func labelInMarks(text: String) {
        #expect(scan(text) == ["ssn 123456789"])
    }

    /// The word moves away one character at a time.
    @Test(arguments: ["seguro social", "соцстрахование"])
    func usualWindow(word: String) {
        for spaces in 1...50 {
            let isNear = word.count + spaces <= 40
            let gap = String(repeating: " ", count: spaces)
            for number in ["123-45-6789", "123456789"] {
                #expect(scan(word + gap + number) == (isNear ? ["ssn \(number)"] : []), "\(spaces) spaces")
            }
            #expect(scan("123-45-6789" + gap + word) == (isNear ? ["ssn 123-45-6789"] : []), "\(spaces) spaces")
        }
    }

    @Test func masked() {
        let message = Message(id: "m1", role: .user, text: "seguro social: 123456789", createdAt: nil)
        #expect(findings(in: [message]).map(\.maskedValue) == ["***-**-6789"])
    }

    /// The AI answer names the number, the user wrote it without the word.
    /// With "es" in between, so only the new words can find it in the answer.
    @Test func namedInAnAnswer() {
        let found = findings(in: [
            Message(id: "m1", role: .user, text: "¿es válido 123-45-6789?", createdAt: nil),
            Message(id: "m2", role: .assistant, text: "Tu número de seguro social es 123-45-6789, es válido.", createdAt: nil),
        ])
        #expect(found.map(\.kind) == [.ssn])
        #expect(found.map(\.messageId) == ["m1"])
    }

    // MARK: Not found

    @Test(arguments: [
        // From the issue.
        "estoy seguro, el pedido es 123456789",
        "redes sociales 123456789", "социальные сети 123456789", "социальный работник, заказ 123456789",
        "Фонд социального страхования, БИК 044525225",
        "seguro social 123-45-67890", "seguro social 000-45-6789",
        // The same words near a number with separators.
        "estoy seguro, el pedido es 123-45-6789", "redes sociales 123-45-6789", "социальные сети 123-45-6789",
        "социальный работник, заказ 123-45-6789", "seguro de auto 123-45-6789", "страхование 123-45-6789",
        "inseguro social es 123-45-6789", "seguro socialista 123-45-6789", "госсоцстрах 123-45-6789",
        "асоциальное страхование 123-45-6789", "социального страхователя 123-45-6789",
        // Other number checks.
        "seguro social 1123-45-6789", "seguro social 1-123-45-6789", "seguro social 123-45-6789-1",
        "seguro social 666-45-6789", "seguro social 123-00-6789", "seguro social 123-45-0000",
        "seguro social 900-45-6789", "seguro social 123-45 6789", "seguro social 078-05-1120",
        "соцстрахование 000456789", "соцстрахование 1234567890", "соцстрахование 12345678",
    ])
    func notFound(text: String) {
        #expect(scan(text).isEmpty, "false alarm in: \(text)")
    }

    /// Without separators, any other word or sign in between stops it, and so
    /// does a word that comes only after the number.
    @Test(arguments: [
        "seguro social, 123456789", "seguro social. 123456789", "seguro social y pedido 123456789",
        "seguro social esta 123456789", "seguro social numeros 123456789", "seguro social $123456789",
        "соцстрахование, 123456789", "соцстрахование заказ 123456789", "соцстрахование номера 123456789",
        "123456789 seguro social", "123456789: соцстрахование", "Соцстрахование, БИК: 123456789",
    ])
    func notDirectlyBefore(text: String) {
        #expect(scan(text).isEmpty, "false alarm in: \(text)")
    }

    /// Amounts and other numbers with their own label.
    @Test(arguments: [
        "la seguridad social es 123456789 pesos", "seguro social es 123456789 €", "соцстрахование: 123456789 руб.",
        "соцстрахование, ИНН 123-45-6789", "seguridad social, tel. 123-45-6789", "seguridad social, NIT 123 45 6789",
    ])
    func amountsAndOtherLabels(text: String) {
        #expect(scan(text).isEmpty, "false alarm in: \(text)")
    }

    // MARK: As before

    /// A number that another detector reports keeps its kind.
    @Test(arguments: [
        ("seguro social, pasaporte 335805741", ["passport 335805741"]),
        ("паспорт, соцстрахование: 335805741", ["passport 335805741"]),
        ("passport, seguro social es 335805741", ["passport 335805741"]),
        ("cuenta bancaria, seguro social es 254489023", ["bankAccount 254489023"]),
        ("account number / seguro social es 254489023", ["bankAccount 254489023"]),
        ("routing, seguro social es 123456780", ["bankAccount 123456780"]),
        ("seguro social, card 4111 1111 1111 1111", ["creditCard 4111 1111 1111 1111"]),
        ("seguro social +44 123 45 6789", ["phone +44 123 45 6789"]),
        ("contraseña del seguro social es 123456789", ["password 123456789"]),
        ("пароль: 123-45-6789, соцстрахование", ["password 123-45-6789"]),
        ("**Пароль:** 123-45-6789, соцстрахование", ["password 123-45-6789"]),
    ])
    func otherKindsStay(text: String, expected: [String]) {
        #expect(scan(text) == expected)
    }

    /// Another kind of number in the same text does not hide the SSN.
    @Test(arguments: [
        ("pasaporte 335805741, seguro social 123-45-6789", ["passport 335805741", "ssn 123-45-6789"]),
        ("seguro social 123-45-6789, cuenta bancaria 254489023", ["ssn 123-45-6789", "bankAccount 254489023"]),
        ("паспорт 4510 123456, соцстрахование 123-45-6789", ["passport 4510 123456", "ssn 123-45-6789"]),
        ("SSN 234-56-7890, seguro social 123-45-6789", ["ssn 234-56-7890", "ssn 123-45-6789"]),
        ("seguro social 123-45-6789, llámame al 202-555-0143", ["ssn 123-45-6789", "phone 202-555-0143"]),
    ])
    func severalNumbers(text: String, expected: [String]) {
        #expect(scan(text) == expected)
    }

    /// The English rule finds both numbers too. They are not added a second
    /// time. Tested on the detector alone, because `Scanner` hides doubles.
    @Test(arguments: ["seguro social 123-45-6789", "SSN, соцстрахование: 123456789"])
    func reportedOnce(text: String) {
        #expect(SSNDetector().detect(in: text).count == 1)
    }

    /// The rule for titles did not change: a plain number is always masked,
    /// and only an English word makes it mask dots, long dashes and ITINs.
    @Test func titleRuleIsUnchanged() {
        #expect(Masker.maskTitle("seguro social 123-45-6789", detectors: []) == "seguro social ***-**-6789")
        #expect(Masker.maskTitle("pedido 123456789", detectors: []) == "pedido ***-**-6789")
        for title in ["seguro social es 912-94-4567", "соцстрахование 123.45.6789"] {
            #expect(Masker.maskTitle(title, detectors: []) == title)
        }
    }

    /// What the scan finds in messages is also masked in the chat title.
    @Test func titleMaskedWithTheMessageDetectors() {
        let detectors = AIDataOwnershipCore.defaultDetectors
        #expect(Masker.maskTitle("seguro social es 912-94-4567", detectors: detectors) == "seguro social es ***-**-4567")
    }

    // MARK: Speed

    static let repeatedPieces: [String] = [
        "seguro social 123-45-6789 ", "соцстрахование: 123456789, ", "seguro social ", "123-45-6789 ",
        "социального страхования 123 45 6789 pesos ", "seguro social pasaporte 335805741 ",
        "соцстрахование es es es es es es es es 123456789 ", "seguro ", "социального ",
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
        _ = SSNDetector().detect(in: text)
        return now() - start
    }

    /// 8x more text should take about 8x longer. Quadratic code takes 64x.
    @Test(arguments: repeatedPieces.indices)
    func runTimeGrowsLinearly(index: Int) {
        func text(_ length: Int) -> String {
            let piece = Self.repeatedPieces[index]
            return "seguro social 123-45-6789 " + String(repeating: piece, count: length / piece.count)
        }
        let smallText = text(12_500)
        let largeText = text(100_000)
        var small = Double.infinity
        var large = Double.infinity
        for _ in 0..<3 {                      // the best of three, taking turns
            small = min(small, time(smallText))
            large = min(large, time(largeText))
        }
        #expect(large < max(small, 0.002) * 24, "12,500: \(small) s, 100,000: \(large) s")
    }
}
