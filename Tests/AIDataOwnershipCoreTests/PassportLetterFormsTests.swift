import Foundation
import Testing
@testable import AIDataOwnershipCore

// Issue #104: passport numbers like "K1234567", "AB 1234567" and "k1234567".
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

@Suite("Passport numbers: letter forms")
struct PassportLetterFormsTests {

    /// One number in each new shape, with every kind of space.
    static let shapes = [
        "K1234567", "AB 1234567", "AB\u{00A0}1234567", "AB\u{202F}1234567", "k1234567", "a12345678", "ab1234567",
    ]

    // MARK: Found

    @Test(arguments: [
        // From the issue.
        ("passport K1234567", "K1234567"),
        ("passport AB 1234567", "AB 1234567"),
        ("my passport is k1234567", "k1234567"),
        ("passport ab1234567", "ab1234567"),
        ("passport a12345678", "a12345678"),
        ("pasaporte: K1234567", "K1234567"),
        // The text that people write around it.
        ("PASSPORT NO AB 1234567", "AB 1234567"),
        ("PASSPORT NO K1234567", "K1234567"),
        ("Passport no.K1234567", "K1234567"),
        ("passport nr.ab1234567", "ab1234567"),
        ("passport #K1234567", "K1234567"),
        ("passport:K1234567", "K1234567"),
        ("passport_number=K1234567", "K1234567"),
        ("{\"url\":\"https://fake-site.com/a\",\"passport\":\"K1234567\"}", "K1234567"),
        ("name,passport\nAnna,K1234567,12.03.1990", "K1234567"),
        ("[K1234567](https://fake-site.com) is my passport", "K1234567"),
        ("see https://fake-site.com/a K1234567 is my passport", "K1234567"),
        ("My passport is K1234567.Please check it", "K1234567"),
        ("passport K1234567—it is new", "K1234567"),
        ("K1234567 is the number in Anna's passport", "K1234567"),
        ("My passport number\nK1234567\n12.03.2030", "K1234567"),
        // A complete word, so other numbers may follow after a space.
        ("passport K1234567 2030", "K1234567"),
        ("passport k1234567 12.03.2030", "k1234567"),
        ("паспорт AB 1234567", "AB 1234567"),
        ("загранпаспорт: k1234567", "k1234567"),
    ])
    func found(text: String, expected: String) {
        #expect(scan(text) == ["passport \(expected)"])
    }

    /// Signs around the number that are not a part of it.
    @Test(arguments: shapes)
    func signsAround(number: String) {
        for (before, after) in [
            ("", "."), ("", ","), ("", "!"), ("", "?"), ("", ";"), ("", ":"), ("", "\n"), ("(", ")"), ("\"", "\""), ("“", "”"),
            ("«", "»"), ("**", "**"), ("__", "__"), ("_", "_"), ("`", "`"), ("- ", " - ok"), ("– ", " – ok"), ("", "..."),
        ] {
            #expect(scan("my passport: \(before)\(number)\(after)") == ["passport \(number)"], "\(before)…\(after)")
        }
    }

    /// A date or a small number with its own word after the spaced form.
    @Test(arguments: [
        " 12.03.2030", " 03/25/2030", " 2030-03-12", " 12/2030", " 1.3.2030, Madrid", "\u{00A0}12.03.2030", " 12.03.2020 12.03.2030",
        "\n12.03.2030", ", 12.03.2030", " 2 weeks ago", " 10 days ago",
        // A month name, in any capitals.
        " 12 March 2030", " 12 MAR 2030", " 12-MAR-2030", " 12Mar2030", " 3rd March 2030", " 12 march 2030", " 1 Dec 2030", " 12 MARZO 2030",
        " 12 DE MARZO DE 2030", " 12 Марта 2030", " 12 МАР 2030",
        // A year with two digits.
        " 12.03.30", " 12/03/30", " 12-03-30", " 1.3.30, Madrid", " 12.03.20 12.03.30",
    ])
    func detailsAfterTheSpacedForm(after: String) {
        #expect(scan("passport AB 1234567\(after)") == ["passport AB 1234567"])
    }

    /// A full date before the spaced form.
    @Test(arguments: [
        "issued 12.03.2020 ", "issued 12.03.2020\u{00A0}", "issued 03/25/2020 ", "issued 2020-03-12 ", "issued 12/2020 ", "issued 12.03.20 ",
        "12.03.2010-12.03.2020 ", "issued 12 March 2020 ", "issued 12 MAR 2020 ", "issued March 12, 2020 ", "issued 12-MAR-2020 ",
        "12 de marzo de 2020 ", "12 марта 2020 ", "12.03.2020 12.03.2030 ",
    ])
    func dateBeforeTheSpacedForm(before: String) {
        #expect(scan("passport \(before)AB 1234567") == ["passport AB 1234567"])
    }

    /// The word moves away one character at a time.
    @Test(arguments: shapes)
    func usualWindow(number: String) {
        for word in ["passport", "pasaporte", "паспорт"] {
            for spaces in 1...50 {
                let gap = String(repeating: " ", count: spaces)
                let expected = word.count + spaces <= 40 ? ["passport \(number)"] : []
                #expect(scan(word + gap + number) == expected, "\(word), \(spaces) spaces")
                #expect(scan(number + gap + word) == expected, "\(word), \(spaces) spaces")
            }
        }
    }

    @Test func severalNumbers() {
        #expect(scan("passports: K1234567, AB 7654321 and c12345678")
                == ["passport K1234567", "passport AB 7654321", "passport c12345678"])
        #expect(scan("old passport K1234567, new passport A12345678") == ["passport K1234567", "passport A12345678"])
    }

    // MARK: Masked

    @Test(arguments: shapes)
    func masked(number: String) {
        let message = Message(id: "m1", role: .user, text: "passport \(number)", createdAt: nil)
        let mask = "****" + number.suffix(4)
        #expect(findings(in: [message]).map(\.maskedValue) == [mask])
        #expect(Masker.maskTitle("passport \(number) renewal", detectors: []) == "passport \(mask) renewal")
        #expect(Masker.maskTitle("pasaporte \(number)", detectors: AIDataOwnershipCore.defaultDetectors) == "pasaporte \(mask)")
        #expect(Masker.maskTitle("order \(number)", detectors: []) == "order \(number)")
    }

    /// The same number in another way of writing has the same fingerprint.
    @Test func sameNumber() {
        for (first, second) in [("AB 1234567", "ab1234567"), ("K1234567", "k1234567")] {
            let found = findings(in: [Message(id: "m1", role: .user, text: "passport \(first), passport \(second)", createdAt: nil)])
            #expect(found.count == 2)
            #expect(found.first?.valueFingerprint == found.last?.valueFingerprint)
        }
    }

    /// The AI answer names the number, the user wrote it without the word.
    @Test func namedInAnAnswer() {
        let found = findings(in: [
            Message(id: "m1", role: .user, text: "is ab 1234567 valid?", createdAt: nil),
            Message(id: "m2", role: .assistant, text: "Your passport number AB 1234567 is valid.", createdAt: nil),
        ])
        #expect(found.map(\.kind) == [.passport])
        #expect(found.map(\.messageId) == ["m1"])
    }

    // MARK: A password, not a passport

    /// The same value is called a password somewhere else in the chat. Then it
    /// is a password in the whole chat, and no character of it is shown.
    static let passwordChats: [[(Role, String)]] = [
        // The answer calls it a password, the user only wrote "passport".
        [(.user, "VALUE, good enough for the passport site?"), (.assistant, "Your password is VALUE. It is too weak.")],
        [(.assistant, "Your password is **VALUE**."), (.user, "ok, VALUE for the passport site")],
        // Two answers that don't agree, in both orders.
        [(.user, "is VALUE ok?"), (.assistant, "Your passport VALUE is valid."), (.assistant, "Sorry, I mean your password: VALUE")],
        [(.user, "is VALUE ok?"), (.assistant, "Your password: VALUE"), (.assistant, "Your passport VALUE is valid.")],
        // The same when the user wrote it twice, in one message or in two.
        [(.user, "VALUE or VALUE?"), (.assistant, "Your passport VALUE is valid."), (.assistant, "Your password: VALUE")],
        [(.user, "is VALUE ok?"), (.user, "VALUE for the passport site"), (.assistant, "Your password: VALUE"), (.assistant, "Your passport VALUE is valid.")],
        // The user calls it a password, before or after the other message.
        [(.user, "password: VALUE"), (.assistant, "Your passport VALUE is valid."), (.user, "VALUE again")],
        [(.user, "password: VALUE"), (.user, "is VALUE good enough for the passport site?")],
        [(.user, "is VALUE good enough for the passport site?"), (.user, "password: VALUE")],
        // "!" can be a part of the password or not.
        [(.user, "password: VALUE!"), (.user, "is VALUE good enough for the passport site?")],
    ]

    @Test(arguments: passwordChats.indices, ["k1234567", "K1234567", "a12345678", "ab1234567"])
    func calledAPasswordElsewhere(index: Int, value: String) {
        func put(_ text: String) -> String { text.replacingOccurrences(of: "VALUE", with: value) }
        let messages = Self.passwordChats[index].enumerated().map { number, item in
            Message(id: "m\(number)", role: item.0, text: put(item.1), createdAt: nil)
        }
        let chat = Conversation(id: "c1", title: put("VALUE for the passport site"), createdAt: nil, updatedAt: nil, messages: messages)
        for includeAnswers in [false, true] {
            let found = Scanner(detectors: AIDataOwnershipCore.defaultDetectors, includeAssistantMessages: includeAnswers).scan([chat])
            #expect(found.count == 1)   // a repeated value is not reported as something else
            #expect(Set(found.map(\.kind)) == [.password])
            #expect(Set(found.map(\.maskedValue)) == ["********"])
            let report = ScanReport(conversations: [chat], findings: found, includesAssistantMessages: includeAnswers)
            #expect(Set(report.findings.map(\.conversationTitle)) == ["******** for the passport site"])
        }
    }

    /// The same in an earlier version of an edited message.
    @Test func calledAPasswordInAnEarlierVersion() {
        let chat = Conversation(
            id: "c1", title: "Fake", createdAt: nil, updatedAt: nil,
            messages: [Message(id: "m1", role: .user, text: "k1234567 for the passport site", createdAt: nil)],
            earlierMessages: [Message(id: "m2", role: .user, text: "my password: k1234567", createdAt: nil)]
        )
        #expect(Scanner(detectors: AIDataOwnershipCore.defaultDetectors).scan([chat]).map(\.kind) == [.password])
    }

    /// Only the password is a password, the other number stays a passport number.
    @Test func passportAndPasswordInOneMessage() {
        let found = findings(in: [
            Message(id: "m1", role: .user, text: "passport K7654321, is k1234567 ok for the passport site?", createdAt: nil),
            Message(id: "m2", role: .assistant, text: "Your password k1234567 is too weak.", createdAt: nil),
        ])
        #expect(found.map(\.kind) == [.passport, .password])
        #expect(found.map(\.maskedValue) == ["****4321", "********"])
    }

    /// The digits after the letters are the password.
    @Test func passwordInsideTheSpacedForm() {
        let found = findings(in: [
            Message(id: "m1", role: .user, text: "AB 1234567 for the passport site", createdAt: nil),
            Message(id: "m2", role: .assistant, text: "Your password: 1234567", createdAt: nil),
        ])
        #expect(found.map(\.maskedValue) == ["********"])
        #expect(found.map(\.kind) == [.password])
    }

    /// An account number that the answer names is reported as before (#85).
    @Test func accountNumberNamedInAnAnswer() {
        let found = findings(in: [
            Message(id: "m1", role: .user, text: "my passport is AB 1234567", createdAt: nil),
            Message(id: "m2", role: .assistant, text: "Your account number 1234567 is fine.", createdAt: nil),
        ])
        #expect(found.map(\.kind) == [.bankAccount])
    }

    /// Both ways of writing stay when the answer has the older form.
    @Test func passportNamedInTheOlderForm() {
        let found = findings(in: [
            Message(id: "m1", role: .user, text: "my passport is AB 1234567", createdAt: nil),
            Message(id: "m2", role: .assistant, text: "Your passport AB1234567 is valid.", createdAt: nil),
            Message(id: "m3", role: .user, text: "so passport ab1234567 is ok", createdAt: nil),
        ])
        #expect(found.map(\.kind) == [.passport, .passport])
    }

    /// Another password in the chat changes nothing, and the older form
    /// (letter + 8 digits in capitals) keeps its kind as before.
    @Test func otherPasswordsInTheChat() {
        for (number, password) in [("k1234567", "k7654321"), ("k1234567", "K1234567"), ("AB 1234567", "ab1234567"), ("A12345678", "A12345678")] {
            let found = findings(in: [
                Message(id: "m1", role: .user, text: "my passport is \(number)", createdAt: nil),
                Message(id: "m2", role: .assistant, text: "Your password: \(password)", createdAt: nil),
            ])
            #expect(found.map(\.kind) == [.passport], "\(number), \(password)")
        }
    }

    // MARK: Not found

    @Test(arguments: [
        // From the issue.
        "passport no 1234567", "PASSPORT NO 1234567", "passport ID 1234567", "my passport is 1234567",
        "passport covid2019", "passport rules for covid2019",
        "passport AB 1234567 890", "passport K1234567-1",
        // The same label words in capitals, in lowercase, and without a space.
        "PASSPORT ID 1234567", "MY PASSPORT IS 1234567", "PASSPORT NR 1234567", "MI PASAPORTE ES 1234567",
        "PASSPORT SN 1234567", "PASSPORT PN 1234567", "passport no1234567", "passport id1234567", "passport nr1234567",
        // Words in a text in capitals.
        "CALL ME AT 1234567 ABOUT MY PASSPORT", "PASSPORT LOST, CALL US 1234567", "PASSPORT OFFICE PH 1234567",
        // Other shapes.
        "passport K123456", "passport K12345678901", "passport k123456", "passport k123456789", "passport ab123456",
        "passport ab12345678", "passport AB 123456", "passport AB 12345678", "passport AB  1234567", "passport AB-1234567",
        "passport AB\n1234567", "passport ab 1234567", "passport Ab 1234567", "passport Ab1234567", "passport ABC 1234567",
        "passport A 1234567", "passport abc1234567", "passport é1234567", "passport 1234567K",
        // Another number before or after the spaced form.
        "passport 12 AB 1234567", "passport 12\u{00A0}AB 1234567", "passport AB 1234567\u{00A0}890", "passport AB 1234567\u{202F}890",
        "passport AB 1234567 2019", "passport AB 1234567 12 AB", "passport AB 1234567 890 files", "passport AB 1234567 45.13.2030", "passport AB 1234567 45/2030",
        "passport AB 1234567 12.03.20301",
        "passport AB 1234567 12.03.3", "passport AB 1234567 12.03.301", "passport AB 1234567 12.03/30", "passport AB 1234567 45.13.30",
        "passport AB 1234567 12.03.30.40", "passport AB 1234567 12/03/30/40", "passport AB 1234567 12-03-30-40", "passport AB 1234567 45 March",
        "passport 2020 AB 1234567", "passport 45.13.2020 AB 1234567", "passport 45-13-2020 AB 1234567", "passport 112.03.2020 AB 1234567",
        "passport 12.03.20201 AB 1234567", "passport 7.12.03.2020 AB 1234567", "passport 12.03 AB 1234567", "passport 12.03.2020 7 AB 1234567",
    ])
    func notFound(text: String) {
        #expect(scan(text).isEmpty, "false alarm in: \(text)")
    }

    /// A word of two letters that is also the start of real passport numbers
    /// counts directly after the passport word.
    @Test func ordinaryWordsAsLetters() {
        for text in ["passport AT 1234567", "Passport no. AT 1234567", "PASSPORT: **AT 1234567**", "MI PASAPORTE NÚMERO: AT 1234567"] {
            #expect(scan(text) == ["passport AT 1234567"], "\(text)")
        }
        for text in ["PASSPORT OFFICE AT 1234567", "AT 1234567 PASSPORT", "passport, at1234567"] {
            #expect(scan(text).isEmpty, "\(text)")
        }
    }

    /// A part of a word, a code, a file name or an email address.
    @Test(arguments: shapes)
    func partOfSomethingLonger(number: String) {
        for before in ["xy", "XY", "77", "é", "7-", "X-", "x_", "x/", "7.", "scan.", "x+", "x%", "x\\", "x\u{2011}", "7–", "x&", "x~", "me@"] {
            #expect(scan("passport \(before)\(number)").isEmpty, "before: \(before)")
        }
        for after in ["xyz", "XYZ", "é", "-1", "-X", "_2", "/2", "/x", ".5", ".jpg", "+x", "%2", "\\x", "\u{2011}1", "–1", "&x", "~1", ":1", "@example.com"] {
            #expect(scan("passport \(number)\(after)").isEmpty, "after: \(after)")
        }
    }

    @Test(arguments: [
        "https://fake-site.com/passport/NUMBER", "https://fake-site.com/passport?no=NUMBER", "https://fake-site.com/passport#NUMBER",
        "HTTPS://fake-site.com/?passport=NUMBER&x=1", "www.fake-site.com/passport?no=NUMBER", "fake-site.com/passport?no=NUMBER",
        "fake-site.com?passport=NUMBER", "app://passport:NUMBER", "https://fake-site.com/passport,NUMBER",
    ])
    func partOfALink(link: String) {
        for number in ["K1234567", "k1234567", "a12345678", "ab1234567"] {
            #expect(scan(link.replacingOccurrences(of: "NUMBER", with: number)).isEmpty, "\(number)")
        }
    }

    @Test(arguments: shapes)
    func noPassportWord(number: String) {
        for text in ["\(number)", "order \(number)", "my number is \(number)", "ePassport \(number)", "passportal \(number)", "паспортизация \(number)"] {
            #expect(scan(text).isEmpty, "false alarm in: \(text)")
        }
    }

    // MARK: As before

    /// A number that is already found keeps its kind and its value.
    @Test(arguments: [
        ("passport A12345678", ["passport A12345678"]),
        ("passport AB1234567", ["passport AB1234567"]),
        ("passport NO1234567", ["passport NO1234567"]),
        ("паспорт 75 1234567", ["passport 75 1234567"]),
        ("passport, password: K1234567", ["password K1234567"]),
        ("passport, contraseña: k1234567", ["password k1234567"]),
        ("passport and bank account AB 1234567", ["bankAccount 1234567"]),
        ("pasaporte, cuenta bancaria AB 1234567", ["bankAccount 1234567"]),
        ("cuenta bancaria, pasaporte AB 1234567", ["bankAccount 1234567"]),
        ("passport k1234567@fake-mail.com", ["email k1234567@fake-mail.com"]),
        ("passport, write to k1234567.x@fake-mail.com", ["email k1234567.x@fake-mail.com"]),
    ])
    func alreadyFound(text: String, expected: [String]) {
        #expect(scan(text) == expected)
    }

    /// The bank account detector compares with the older forms only, so the
    /// number does not get lost between the two detectors.
    @Test func bankAccountAlone() {
        let text = "pasaporte AB 1234567, cuenta bancaria"
        #expect(BankAccountDetector().detect(in: text).map { String(text[$0.range]) } == ["1234567"])
        #expect(PassportDetector().detect(in: text).isEmpty)
    }

    /// Tested on the detector alone, because `Scanner` hides doubles.
    @Test(arguments: shapes + ["A12345678", "AB1234567"])
    func reportedOnce(number: String) {
        #expect(PassportDetector().detect(in: "passport pasaporte паспорт \(number)").count == 1)
    }

    // MARK: Speed

    static let repeatedPieces: [String] = [
        "passport K1234567 ", "K1234567 ", "AB 1234567 ", "AB 1234567 890 ", "passport ab1234567, ", "AT 1234567 ", "AB ", "a1",
        "1234567 ", "passport ", "passport,K1234567,", "https://passport/K1234567,", ".passport", "a.ab/", "passport AB 1234567 12.03.2030 ",
        "12.03.2020 AB 1234567 ", "12 March 2020 AB 1234567 12 March 2030 ", "12.03.20-", "march ", " ", "seguro social passport K1234567 123-45-6789 ",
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
            return "passport K1234567 " + String(repeating: piece, count: length / piece.count)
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
