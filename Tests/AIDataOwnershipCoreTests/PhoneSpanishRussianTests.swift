import Foundation
import Testing
@testable import AIDataOwnershipCore

// Tests for issue #113: Spanish and Russian phone words, and a few English
// forms. All numbers are FAKE (555-01xx and invented ones).

@Suite("Phone numbers: Spanish and Russian words, more English forms")
struct PhoneSpanishRussianTests {

    /// What the detector alone finds.
    private func matches(_ text: String) -> [String] {
        PhoneNumberDetector().detect(in: text).map { String(text[$0.range]) }
    }

    private func chat(_ id: String, _ text: String) -> Conversation {
        Conversation(id: id, title: "Fake chat", createdAt: nil, updatedAt: nil,
                     messages: [Message(id: "m", role: .user, text: text, createdAt: nil)])
    }

    /// What all detectors together report: "phone: 89005550143".
    private func report(_ text: String) -> [String] {
        Scanner(detectors: AIDataOwnershipCore.defaultDetectors).scan([chat("c", text)])
            .map { "\($0.kind.rawValue): \(text[$0.range])" }
    }

    // MARK: Found

    static let found: [(String, [String])] = [
        // English, the words come after the number.
        ("2025550143 is my cell", ["2025550143"]),
        ("2025550143 is my phone", ["2025550143"]),
        ("2025550143 is my number", ["2025550143"]),
        ("2025550143 is my mobile", ["2025550143"]),
        ("**2025550143** is my cell phone number, text me", ["2025550143"]),
        ("2025550143 IS MY CELL.", ["2025550143"]),
        ("202 - 555 - 0143 is my cell", ["202 - 555 - 0143"]),
        // The dot of "Tel."
        ("Tel. 2025550143", ["2025550143"]),
        ("Write me. TEL. 2025550143", ["2025550143"]),
        // Spaces around the dashes.
        ("phone: 202 - 555 - 0143", ["202 - 555 - 0143"]),
        ("phone: (202) 555 - 0143", ["(202) 555 - 0143"]),
        ("call 202-555 - 0143 today", ["202-555 - 0143"]),
        // "call function" is not the last phone word.
        ("call function foo, my phone is 2025550143", ["2025550143"]),
        ("call me, id 2025550143", ["2025550143"]),
        ("call ID theft hotline 2025550143", ["2025550143"]),
        ("call method one: 2025550143", ["2025550143"]),

        // Russian words.
        ("мой телефон 89005550143", ["89005550143"]),
        ("тел. 8 900 555 01 43", ["8 900 555 01 43"]),
        ("тел 89005550143", ["89005550143"]),
        ("Тел.: 8 (900) 555-01-43", ["8 (900) 555-01-43"]),
        ("Телефон: 89005550143", ["89005550143"]),
        ("ТЕЛЕФОН: 89005550143", ["89005550143"]),
        ("позвони мне по телефону 89005550143", ["89005550143"]),
        ("нет телефона? вот номер телефона: 89005550143", ["89005550143"]),
        ("мои телефоны: 89005550143, 89005550144", ["89005550143", "89005550144"]),
        ("мой мобильный — 89005550143", ["89005550143"]),
        ("сотовый 8-900-555-0143", ["8-900-555-0143"]),
        ("номер сотового 79005550143", ["79005550143"]),
        ("позвони 9005550143", ["9005550143"]),
        ("Позвоните мне, пожалуйста: 8900 555 01 43", ["8900 555 01 43"]),
        ("позвоните 8\u{00A0}900\u{00A0}555-01-43", ["8\u{00A0}900\u{00A0}555-01-43"]),
        ("телефон **8.900.555.01.43**", ["8.900.555.01.43"]),
        ("для заказа позвоните 89005550143", ["89005550143"]),
        ("телефон 8 900 555 0143", ["8 900 555 0143"]),   // not only the part that looks like a US number
        ("телефон +7 900 555 01 43", ["+7 900 555 01 43"]),   // as before, with the "+7"
        ("мой телефон 2025550143", ["2025550143"]),
        ("телефон 12025550143", ["12025550143"]),

        ("телефон моей мамы на даче он: 89005550143", ["89005550143"]),   // 30 characters
        ("teléfono de mi casa nueva es: 600555014", ["600555014"]),         // 30 characters
        ("заказ нового телефона. Мой телефон 89005550143", ["89005550143"]),

        // "центр", "заказчик" and "договориться" are not "цена", "заказ" and "договор".
        ("телефон сервисного центра: 89005550143", ["89005550143"]),
        ("телефон заказчика 89005550143", ["89005550143"]),
        ("телефон, чтобы договориться: 89005550143", ["89005550143"]),
        ("телефон договорного отдела 89005550143", ["89005550143"]),

        // Russian forms without a word.
        ("8 (900) 555-01-43", ["8 (900) 555-01-43"]),
        ("8(900)555-01-43", ["8(900)555-01-43"]),
        ("8 (900) 555 01 43", ["8 (900) 555 01 43"]),
        ("пиши на 8-900-555-01-43.", ["8-900-555-01-43"]),
        ("(8-900-555-01-43)", ["8-900-555-01-43"]),
        ("заказ 12, 8-900-555-01-43, до 18:00", ["8-900-555-01-43"]),
        ("+7 (900) 555-01-43", ["+7 (900) 555-01-43"]),   // as before

        // Spanish words.
        ("mi teléfono es 600 555 014", ["600 555 014"]),
        ("mi telefono es 600555014", ["600555014"]),
        ("mi tele\u{0301}fono es 600555014", ["600555014"]),   // "é" as two characters
        ("Teléfono: 600555014", ["600555014"]),
        ("TELÉFONO: 600-555-014", ["600-555-014"]),
        ("Teléfono no. 600.555.014", ["600.555.014"]),
        ("teléfonos: 600 555 014 y 91 555 01 43", ["600 555 014", "91 555 01 43"]),
        ("mi celular: 55 5555 0143", ["55 5555 0143"]),
        ("mi celular es (55) 5555-0143", ["(55) 5555-0143"]),
        ("celular 5555550143", ["5555550143"]),
        ("móvil 600 55 50 14", ["600 55 50 14"]),
        ("MOVIL 600555014", ["600555014"]),
        ("llámame al 600 555 014 a las 10", ["600 555 014"]),
        ("Llamame: 555 555 0143", ["555 555 0143"]),
        ("tel. 600 555 014", ["600 555 014"]),
        ("móvil 0034 600 555 014", ["600 555 014"]),
        ("para hacer un pedido, teléfono 600 555 014", ["600 555 014"]),
        ("mi celular: 202 - 555 - 0143", ["202 - 555 - 0143"]),
    ]

    @Test(arguments: found.indices)
    func isFound(index: Int) {
        let (text, expected) = Self.found[index]
        #expect(matches(text) == expected, "case \(index)")
    }

    // MARK: Quiet

    static let quiet: [String] = [
        // Computer code.
        "call function 2025550143", "call id 2025550143", "call method 2025550143", "Call ID: 2025550143",
        "call_id: 2025550143", "phone call id 2025550143",
        "call id = 2025550143", "call id #2025550143", "call id (2025550143)", "call id: **2025550143**", "call id `2025550143`",
        "{\"call_id\": \"2025550143\"}", "my phone, call method: 2025550143",
        // The words after the number are about something else.
        "2025550143 is my phone password", "2025550143 is my number one", "2025550143 is my cellar",
        "2025550143 is my order number", "2025550143\nis my cell",
        // Spaces around the dashes without a phone word, or as a calculation or a longer number.
        "500 - 200 - 1000 = -700", "202 - 555 - 0143", "my phone budget: 900 - 300 - 1000 = -400",
        "phone 50 - 202 - 555 - 0143", "phone 202 - 555 - 0143 - 7",
        "The hotel. 2025550143", "call me. Ref 2025550143",
        // No phone word, or a word that only looks like one.
        "89005550143", "600 555 014", "8 900 555 01 43", "55 5555 0143",
        "мой номер заказа 89005550143", "mi número de pedido 600555014", "мой номер 89005550143", "mi número 600555014",
        "телефонная база, артикул 123456789", "телефонная база 89005550143", "автомобильный 89005550143", "отель 600555014", "movilidad 600555014",
        "mi teléfono no funciona desde 2024, pedido 12345", "automóvil 600555014",
        // Another word names the number.
        "мой телефон сломан, номер заказа 89005550143", "телефон есть, артикул 600555014", "телефон и код 9005550143",
        "mi teléfono no funciona, pedido 600555014", "teléfono y número de cuenta 600555014",
        "teléfono nuevo, artículo 600555014", "celular, order 5555550143",
        "заказ телефона 89005550143", "серийный номер телефона 9005550143", "pedido del celular 600555014",
        "código de mi teléfono: 600555014",
        "мой телефон, л/с 9005550143", "телефон, лицевой счёт 9005550143", "mi celular, cta 600555014", "mi celular, CTA: 600555014",
        "pedido del nuevo celular 600555014", "pedido de mi nuevo celular 600555014", "factura de un móvil 600555014",
        "pedido del otro teléfono 600555014", "заказ моего нового телефона 89005550143", "заказ старого телефона 89005550143",
        "pedido del viejo celular 600555014", "заказ другого телефона 89005550143",
        // All case endings of "цена", "заказ" and "договор".
        "телефон, цена 9005550143", "телефон по цене 9005550143", "телефон с ценой 9005550143", "телефон без цен 9005550143",
        "телефон с цено\u{0438}\u{0306} 9005550143", "ЦЕНА ТЕЛЕФОНА 9005550143", "телефон по ценам 9005550143",
        "телефон в заказе 89005550143", "телефон из заказов 89005550143", "телефон с заказом 89005550143",
        "телефон к заказу 89005550143", "телефон, заказы: 89005550143", "телефон в заказах 89005550143",
        "телефон, договор 89005550143", "телефон по договору 89005550143", "телефон из договора 89005550143",
        // The word describes an account or a bank.
        "cuenta móvil: 600555014", "banca móvil 600555014", "cuentas móviles: 600555014",
        // Another sentence, or too far away.
        "Это мой телефон. Вот 89005550143", "¿Tienes teléfono? 600555014", "телефон\n89005550143",
        "мой телефон я потерял вчера вечером в парке 89005550143",
        "телефон моей мамы на даче вот: 89005550143",   // 31 characters
        "teléfono de mi casa nueva era: 600555014",     // 31 characters
        // Amounts.
        "celular 600 000 000 pesos", "телефон за 900000000 руб.", "celular $600555014", "celular $ 600555014",
        // Not a phone number: too long, too short, a wrong start, dates, IP addresses.
        "телефон 890055501431", "телефон 8 900 555 01 4", "телефон 82005550143", "teléfono 500555014", "teléfono 60055501",
        "телефон куплен 12.03.2015", "телефон 2024-12-22 10:30", "телефон 01.02.2024 12:30:45",
        "teléfono 212.185.10.20", "teléfono 84.168.10.20", "телефон 8-900-555-01-43-77", "телефон 600 555 014 1234",
        "телефон 1234 600 555 014", "teléfono 600 - 555 - 014 - 22", "teléfono 50 - 600 555 014", "teléfono 600555014 = 5", "móvil x600555014", "celular #5555550143",
        "телефон 89005550143@fake-mail.com", "móvil 600555014%",
        // The Russian forms must be complete.
        "9 (900) 555-01-43", "8 (200) 555-01-43", "18-900-555-01-43", "8-900-555-01-4", "8-900-555-01-433", "1-8-900-555-01-43",
        "8-900 555-01-43", "8 (900) 5550143",
        // Links.
        "https://fake-shop-demo.com/товар-8-900-555-01-43", "https://fake-shop-demo.com/телефон;89005550143",
    ]

    @Test(arguments: quiet.indices)
    func staysQuiet(index: Int) {
        #expect(matches(Self.quiet[index]).isEmpty, "case \(index)")
    }

    // MARK: With all detectors

    /// The other kinds win, and no value is lost.
    static let together: [(String, [String])] = [
        ("телефон, карта 4111 1111 1111 1111", ["creditCard: 4111 1111 1111 1111"]),
        ("мой телефон 89005550143, карта 4111111111111111", ["phone: 89005550143", "creditCard: 4111111111111111"]),
        ("teléfono: DE89 3704 0044 0532 0130 00", ["iban: DE89 3704 0044 0532 0130 00"]),
        ("мобильный сломан, паспорт 4510 123456", ["passport: 4510 123456"]),
        ("llámame, mi pasaporte es 600555014", ["passport: 600555014"]),
        ("телефон 89005550143, паспорт 4510 123456", ["phone: 89005550143", "passport: 4510 123456"]),
        ("llámame, seguro social: 600555014", ["ssn: 600555014"]),
        ("my celular, SSN 600-55-5014", ["ssn: 600-55-5014"]),
        ("teléfono, cuenta bancaria: 600555014", ["bankAccount: 600555014"]),
        ("cuenta bancaria del celular: 5555550143", ["bankAccount: 5555550143"]),
        ("cuenta bancaria del nuevo celular: 5555550143", ["bankAccount: 5555550143"]),
        ("cuenta bancaria móvil: 5555550143", ["bankAccount: 5555550143"]),
        ("cuenta corriente movil: 5555550143", ["bankAccount: 5555550143"]),
        ("cuenta bancaria celular: 5555550143", ["bankAccount: 5555550143"]),
        ("banca móvil: 5555550143, cuenta bancaria", ["bankAccount: 5555550143"]),
        ("mi cuenta de ahorros móvil: 5555550143", ["bankAccount: 5555550143"]),
        ("cuenta de ahorro celular: 5555550143", ["bankAccount: 5555550143"]),
        ("cuenta de banco móvil: 5555550143", ["bankAccount: 5555550143"]),
        ("cta. móvil: 5555550143", ["bankAccount: 5555550143"]),
        ("cta cte celular: 5555550143", ["bankAccount: 5555550143"]),
        ("Cta. Cte. móvil: 5555550143", ["bankAccount: 5555550143"]),
        ("cuenta  de  ahorros  móvil: 5555550143", ["bankAccount: 5555550143"]),
        ("cuenta de ahorros del celular: 5555550143", ["bankAccount: 5555550143"]),
        ("cta. de mi móvil: 5555550143", ["bankAccount: 5555550143"]),
        ("cuenta bancaria, móvil: 5555550143", ["phone: 5555550143"]),   // the label of the number
        ("mi cuenta de ahorros, móvil: 5555550143", ["phone: 5555550143"]),
        // A phone word near an SSN.
        ("тел. социальное страхование 600555014", ["ssn: 600555014"]),
        ("móvil seguro social 600555014", ["ssn: 600555014"]),
        ("соцстрах, тел. 202-555-0143", ["phone: 202-555-0143"]),
        ("телефон, номер счёта 89005550143", ["bankAccount: 89005550143"]),
        ("номер счёта у мобильного банка 89005550143", ["bankAccount: 89005550143"]),
        // A phone number before an account number keeps its kind.
        ("mi celular: 5555550143, cuenta bancaria 254489023", ["phone: 5555550143", "bankAccount: 254489023"]),
        ("мобильный 89005550143, номер счёта 254489023", ["phone: 89005550143", "bankAccount: 254489023"]),
        // A password for a phone is a password.
        ("contraseña del móvil: 600555014", ["password: 600555014"]),
        ("пароль от телефона: 89005550143", ["password: 89005550143"]),
        ("пароль: 8-900-555-01-43", ["phone: 8-900-555-01-43"]),
        ("contraseña: 2025550143 is my cell", ["password: 2025550143"]),
        ("**password** 2025550143 is my cell", ["password: 2025550143"]),
        ("р/с 2025550143 is my cell", ["bankAccount: 2025550143"]),
        ("Tel. 2025550143, contraseña 5514510389", ["phone: 2025550143", "password: 5514510389"]),
        // Marks around the label change nothing.
        ("**contraseña del móvil:** 600555014", ["password: 600555014"]),
        ("**password** 8-900-555-01-43", ["password: 8-900-555-01-43"]),
        ("**password** 202-555-0143", ["phone: 202-555-0143"]),   // as before
        ("**Contraseña:** River#22, **celular:** 5555550143", ["password: River#22", "phone: 5555550143"]),
    ]

    @Test(arguments: together.indices)
    func otherKindsKeepTheirName(index: Int) {
        let (text, expected) = Self.together[index]
        #expect(report(text) == expected, "case \(index)")
    }

    /// A value that the chat calls a password shows nothing, not even 4 digits.
    @Test(arguments: [
        // (first message, AI answer, second message, expected kinds)
        ("8-900-555-01-43, is that good?", "Your password 8-900-555-01-43 is weak", "ok", [.password]),
        ("мой мобильный 89005550143", "Your account number 89005550143 is fine", "ok", [.bankAccount]),
        ("пароль: 89005550143", "ok", "мой телефон 89005550143", [.password]),
        ("мой телефон 89005550143", "Ваш телефон 89005550143", "ok", [.phone]),
        ("202-555-0143, is that good?", "Your password 202-555-0143 is weak", "ok", [.phone]),   // as before
    ] as [(String, String, String, [FindingKind])])
    func valueWithAnotherNameInTheChat(first: String, answer: String, second: String, expected: [FindingKind]) {
        let texts: [(Role, String)] = [(.user, first), (.assistant, answer), (.user, second)]
        let chat = Conversation(id: "c", title: "Fake chat", createdAt: nil, updatedAt: nil, messages: texts.enumerated().map {
            Message(id: "m\($0.offset)", role: $0.element.0, text: $0.element.1, createdAt: nil)
        })
        #expect(Scanner(detectors: AIDataOwnershipCore.defaultDetectors).scan([chat]).map(\.kind) == expected)
    }

    @Test func russianNumberWithEightOrPlusSevenIsOneGroup() {
        let chats = [chat("c1", "мой телефон 89005550143"), chat("c2", "+7 900 555-01-43"), chat("c3", "8 (900) 555-01-43"),
                     chat("c4", "+84 95 555 01 43"), chat("c5", "+7 495 555 01 43")]   // Vietnam and Moscow are not the same
        let findings = Scanner(detectors: [PhoneNumberDetector()]).scan(chats)
        let groups = ScanReport(conversations: chats, findings: findings).groups
        #expect(findings.map(\.maskedValue) == Array(repeating: "*** *** 0143", count: 5))
        #expect(Set(groups.map(\.conversationIds)) == [["c1", "c2", "c3"], ["c4"], ["c5"]])
    }

    @Test func titleIsMasked() {
        #expect(Masker.maskTitle("Мой телефон 89005550143", detectors: []) == "Мой телефон *** *** 0143")
        #expect(Masker.maskTitle("Llámame al 600 555 014", detectors: []) == "Llámame al *** *** 5014")
    }

    // MARK: Speed

    /// Processor time, so other busy programs don't count.
    private func cpuTime(_ work: () -> Void) -> Double {
        func now() -> Double {
            var time = timespec()
            clock_gettime(CLOCK_THREAD_CPUTIME_ID, &time)
            return Double(time.tv_sec) + Double(time.tv_nsec) / 1e9
        }
        let start = now()
        work()
        return now() - start
    }

    /// 4 times the text should take about 4 times as long. Quadratic code
    /// would take 16 times as long. The rest is room for noise.
    @Test(arguments: [
        "мой телефон 89005550143, teléfono 600 555 014, call id 2025550143, phone 202 - 555 - 0143, 2025550143 is my cell. ",
        "телефон ", "8 900 555 01 4 ", "600 - ", "2025550143 ", "call id ", "8", " ",
    ])
    func timeGrowsLinearly(piece: String) {
        let bytes = piece.utf8.count
        let small = String(repeating: piece, count: 40_000 / bytes) + "телефон 89005550143"
        let large = String(repeating: piece, count: 160_000 / bytes) + "телефон 89005550143"
        var best = (small: Double.infinity, large: Double.infinity)
        for _ in 0..<3 {
            best.small = min(best.small, cpuTime { _ = PhoneNumberDetector().detect(in: small) })
            best.large = min(best.large, cpuTime { _ = PhoneNumberDetector().detect(in: large) })
        }
        #expect(best.large < max(best.small, 0.002) * 9, "\(best)")
    }
}
