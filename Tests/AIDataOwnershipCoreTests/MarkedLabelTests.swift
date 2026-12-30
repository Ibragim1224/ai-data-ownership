import Foundation
import Testing
@testable import AIDataOwnershipCore

// Labels in bold, italics or code: "**Password:** River#22", "__SSN:__ …".
// All values are fake.

@Suite("Labels in bold, italics or code")
struct MarkedLabelTests {
    private func scan(_ text: String, answer: String? = nil) -> [String] {
        var messages = [Message(id: "u", role: .user, text: text, createdAt: nil)]
        if let answer { messages.append(Message(id: "a", role: .assistant, text: answer, createdAt: nil)) }
        let chat = Conversation(id: "c", title: "", createdAt: nil, updatedAt: nil, messages: messages)
        return Scanner(detectors: AIDataOwnershipCore.defaultDetectors).scan([chat]).map { "\($0.kind.rawValue) \(text[$0.range])" }
    }

    // MARK: Passwords

    @Test(arguments: [
        "**Password:** River#22", "**Password**: River#22", "**Password** : River#22", "**Password**:River#22",
        "**Password** River#22", "**Password** is River#22", "**Password is:** River#22", "**Password** -> River#22",
        "*Password:* River#22", "***Password:*** River#22", "__Password:__ River#22", "__Password__: River#22",
        "_Password:_ River#22", "_Password_: River#22", "`Password:` River#22", "`password`: River#22",
        "**`password`**: River#22", "**_Password:_** River#22", "- **WiFi password:** River#22", "> **Password:** River#22",
        "**Password:** `River#22`", "**Password:** \"River#22\"", "**Password :** River#22", "**Password: ** River#22", "**\u{1F511} Password:** River#22",
        "`Password:` `River#22`: keep it",
        "**Password:**\nRiver#22", "**Password**:\r\nRiver#22", "**Password:**\tRiver#22",
        "**DB_PASSWORD:** River#22", "__DB_PASSWORD:__ River#22", "`DB_PASSWORD`=River#22", "**pw:** River#22", "**Pass**: River#22",
        "my **password** **is** River#22", "River#22 is my **password**",
        "**Contraseña:** River#22", "**Contraseña**: River#22", "__Contraseña:__ River#22", "**La contraseña es** River#22",
        "**Contraseña de Netflix:** River#22", "**Contraseña:**\nRiver#22",
        "**Пароль:** River#22", "**Пароль**: River#22", "__Пароль:__ River#22", "**Мой пароль** — это River#22", "**Пароль от wifi:** River#22",
    ])
    func passwordAfterAMarkedLabel(text: String) {
        #expect(scan(text) == ["password River#22"])
    }

    @Test(arguments: [
        ("**Password:** RiverSide", ["password RiverSide"]),
        ("**Password:** 482913", ["password 482913"]),
        ("**Password:** River22 and **Passcode:** Blue!44", ["password River22", "password Blue!44"]),
        ("**Password:** River#22\r\n**SSN:** 326-78-6771", ["password River#22", "ssn 326-78-6771"]),
        ("ñ 🙂 **Password:** River#22 🙂 __SSN:__ 326-78-6771", ["password River#22", "ssn 326-78-6771"]),
        // Another kind keeps its own type, as without marks.
        ("**Password:** help@fake-mail.com", ["email help@fake-mail.com"]),
        ("**Reset password:** +442079460958", ["phone +442079460958"]),
        // Close to a price, a length, a ticket or a name.
        ("**Password:** $123456", ["password $123456"]), ("**Password:** Blue$15.00", ["password Blue$15.00"]),
        ("**Password:** 1234-5678", ["password 1234-5678"]), ("**Password:** Rock/Roll!", ["password Rock/Roll!"]),
        ("**Password:** `River/22`: ok", ["password River/22"]),
        ("**Day pass password:** River#22", ["password River#22"]), ("**Last pass:** River#22", ["password River#22"]),
        ("**Initial pass:** River#22", ["password River#22"]),
        ("**WiFi pass:** River#22", ["password River#22"]), ("Day pass: River#22", ["password River#22"]),
    ])
    func otherValues(text: String, expected: [String]) {
        #expect(scan(text) == expected)
    }

    /// Bold labels often stand before a rule or an explanation.
    @Test(arguments: [
        "**Password:** at least 8 characters", "**Password:** minimum 8 characters", "**Password:** Choose something strong",
        "**Password:** required", "**Password**: string", "**Password:** sunshine", "**Password:** (min. 8 characters)",
        "**Password:** Case-sensitive, 8+", "**Password:** 12-character minimum", "**Password:** 90-day rotation", "**Password:** 2FA-enabled",
        "**Password:** SHA256 hashed", "**Password:** SHA-256", "**Password:** AES-256-GCM encryption", "**Password:** hashed with bcrypt",
        "**password**: VARCHAR(255)", "**password** NVARCHAR(255), hashed", "**password:** `hashed_password`", "**Password:** $PASSWORD",
        "**Password:** user.password", "**Password:** ********", "**Password:** ••••••••", "**Password:** <your password>", "**Password:** your_password",
        "**Password:** https://fake.example/reset1", "**Password:** `getpass.getpass()`", "**Pass:** 85.50/100.00 points", "**Pass:** 98.50%",
        "**Passwords:** Never share them!", "**Password:** \n\nNever share it",
        "**Contraseña:** mínimo 8 caracteres", "**Пароль:** минимум 8 символов",
        // marks around the next word
        "**Password:** *Required*", "**Password:** **Required**", "**Password:** **Never** share it", "**Password:** **Note:** never share it",
        "**Password:** _Choose a strong one_", "**Password:** **sunshine**", "**Password:** *12-character* minimum", "**Contraseña:** *Obligatoria*",
        "**Password:** *Expired*", "**Password:** **SHA-256**", "**Password:** _hashed_password_", "**Password:** 16-byte key", "**Password:** PBKDF2-HMAC-SHA256",
        "**Password:** [YOUR_PASSWORD]", "**Password:** **[YOUR_PASSWORD]**", "**Password:** [Reset](/settings)",
        // an empty form: the next label is no value
        "**Username:**\n**Password:**\n**Notes:**", "**Password:**\n**Requirements:** none", "**Password:**\n**Email Address:**",
        "`Username:`\n`Password:`\n`API_KEY:`", "`Password:`\n`User_Name:`", "`Password:` `API_KEY:`", "`Password:`\n`User_Name`:", "**Password**:\n**User_Name**:",
        "**Password:**\n__API_KEY:__", "**Password:**\n*User_Name:*", "**Password**:\n**Requirements**:", "- **Password:**\n- **Security_Question:** pet",
        "**Password:**\n**Username/Email**:", "**Password**:\n**Site/URL**:", "**Password:**\n**Terms&Rules**:",
        // a length
        "**Password:** 12-128 characters", "**Password:** 8–64", "**Password:** 12-16-character minimum",
        "**Contraseña:** 12-caracteres", "**Пароль:** 8-значный", "**Пароль:** 12-символьный код",
        // a price
        "**Pass:** $15.00", "**Pass:** $1,200", "**Pass:** $1,200.50", "**Pass:** €12,50", "**Pass:** 15,00€", "**Pass:** $120/year",
        "**Pass:** $9.99/month", "**Pass:** $10-$15", "**Pass:** $15.00–$20.00", "**Pass:** $19.99+", "**Pass:** US$15.00", "**Pass:** ~$15.00",
        // a ticket or a step
        "**Day pass:** $15.00", "**Day Pass (adult):** A1-2044", "**Boarding pass:** QF-1234", "**1-day pass**: QF-1234", "__Season pass:__ AB-2027",
        "**First pass:** MergeSort", "**Second pass:** MergeSort", "**2nd pass:** MergeSort", "**Two-pass:** O(n2)", "**Forward pass:** `y=W@x+b`",
        // the label itself is not a value
        "**Password reset:** see below", "**Password Manager:** 1Password", "**Password manager**: Bitwarden",
        // the word after "password" is not a value
        "**Use a password manager**", "1. **Use a password manager.** It helps", "Get a *password manager*, please", "__Password reset__ link",
        "### **Password security**", "**Change your password regularly** and safely", "**Use a password  manager** (like Bitwarden)",
        // no value
        "**Password (old):** none", "**Password strength:** weak",
    ])
    func rulesAndExplanationsStayQuiet(text: String) {
        #expect(scan(text) == [])
    }

    /// Not marks around a label.
    @Test(arguments: [
        "a * b password * River#22", "password_hash_: River#22", "** Password: ** River#22", #"\*Password:\* River#22"#,
        "**Password: River#22", "x**Password:** River#22", "**Password:* River#22", "**Pass\nword:** River#22",
    ])
    func otherMarks(text: String) {
        let plain = TextWithPlainLabels(text)
        #expect(plain == nil, "\(plain?.text ?? "")")
    }

    /// A label has at most 80 characters.
    @Test func longLabels() {
        func text(_ length: Int) -> String { "**" + String(repeating: "x", count: length - 10) + " password:** River#22" }
        #expect(scan(text(80)) == ["password River#22"])
        #expect(scan(text(81)) == [])
    }

    // MARK: Marks around the label and the value

    @Test(arguments: [
        "**Password: River#22**", "**my password is River#22** ok", "*password: River#22*", "__password: River#22__",
    ])
    func marksAroundTheWholeLineAreNoPartOfTheValue(text: String) {
        #expect(scan(text) == ["password River#22"])
        // The same password in bold and without marks is one password.
        #expect(Set(fingerprints(text + "\nmy password is River#22")).count == 1)
    }

    private func fingerprints(_ text: String) -> [String] {
        Scanner(detectors: AIDataOwnershipCore.defaultDetectors)
            .scan([Conversation(id: "c", title: "", createdAt: nil, updatedAt: nil,
                                messages: [Message(id: "u", role: .user, text: text, createdAt: nil)])])
            .map { "\($0.valueFingerprint.hashValue)" }
    }

    /// What was found without this step is never lost: the marks can be a part
    /// of the value.
    @Test(arguments: [
        ("password: **River#22**", "**River#22**"), ("password: *pass*!River22", "*pass*!River22"),
        ("password: **blue-password**", "**blue-password**"), ("my password is Moon*9*x!", "Moon*9*x!"),
        ("**Password: Sun*!**", "Sun*!**"), ("**my password is sunshine**", "sunshine**"), ("**Password sunshine7**", "sunshine7"),
        ("**password Ab12!**", "Ab12!**"), ("Password:\n`Pass:Blue77`!", "Pass:Blue77`!"),
        ("password: **pass:**!River22", "**pass:**!River22"), ("password: **my-pass:**", "**my-pass:**"),
        ("**Password:** **River#22**", "**River#22**"), ("**Password:** *Blue-44*", "*Blue-44*"), ("**Password:** __RiverSide__", "__RiverSide__"),
    ])
    func valuesWithMarksStay(text: String, value: String) {
        #expect(scan(text) == ["password \(value)"])
    }

    // MARK: Numbers

    /// "_" is a letter for a regular expression, so "_SSN_" was one word.
    @Test(arguments: [
        ("__SSN:__ 326-78-6771", "ssn 326-78-6771"), ("_SSN_ 326-78-6771", "ssn 326-78-6771"),
        ("__Social Security Number:__ 326-78-6771", "ssn 326-78-6771"), ("__Tax ID:__ 326-78-6771", "ssn 326-78-6771"),
        ("__Social number__: 326-78-6771", "ssn 326-78-6771"), ("my social __is__ 326-78-6771", "ssn 326-78-6771"),
        ("__Account number:__ 254489023", "bankAccount 254489023"), ("__Account number__: 254489023", "bankAccount 254489023"),
        ("__Bank account:__ 254489023", "bankAccount 254489023"), ("__Acct__: 254489023", "bankAccount 254489023"),
        ("__Routing number:__ 021000021", "bankAccount 021000021"), ("_ABA_: 021000021", "bankAccount 021000021"),
        ("__Passport:__ 335805741", "passport 335805741"), ("__Passport number__: 335805741", "passport 335805741"),
    ])
    func numberAfterAnUnderlinedLabel(text: String, expected: String) {
        #expect(scan(text) == [expected])
    }

    @Test(arguments: [
        "my_account_number: 254489023", "__account_id__x 254489023", "_Order number:_ 254489023", "__Total:__ 326-78-6771",
        "2_savings: 1500000",
    ])
    func otherNamesWithUnderscores(text: String) {
        #expect(scan(text) == [])
    }

    @Test(arguments: ["savings: **150000**\n€ rate", "savings: **150000**\n$ rate"])
    func aCurrencySignOnTheNextLineIsNoUnit(text: String) {
        #expect(scan(text) == ["bankAccount 150000"])
    }

    // MARK: Titles and AI answers

    @Test func titles() {
        #expect(Masker.maskTitle("**Password:** River#22", detectors: []) == "**Password:** ********")
        #expect(Masker.maskTitle("__SSN:__ 326-78-6771 form", detectors: []) == "__SSN:__ ***-**-6771 form")
        let finder = KnownValueDetector([known("Moon!4411")!])
        #expect(Masker.maskTitle("Moon!4411 and **Password:** River#22", detectors: [], knownValues: finder)
            == "******** and **Password:** ********")
    }

    @Test(arguments: [
        "Your login: **Password:** River#22", "**Password: River#22**", "`Password`: `River#22`", "Your password is :River#22", "Your password is -River#22",
    ])
    func anAnswerNamesTheValue(answer: String) {
        #expect(scan("River#22, is that good enough?", answer: answer) == ["password River#22"])
    }

    @Test func aRuleInAnAnswerIsNoValue() {
        #expect(scan("I need 12-character words", answer: "**Password:** 12-character minimum") == [])
        #expect(scan("is $15.00 a fair price for a day ticket?", answer: "**Pass:** $15.00") == [])
        #expect(scan("is $15.00 a fair price for a day ticket?", answer: "**Day pass:** $15.00") == [])
    }

    // MARK: Leading ":" or "-" (#88)

    @Test(arguments: [":River#22", "-River#22"])
    func aLeadingMarkDoesNotHideTheSamePassword(value: String) {
        let text = "my password is \(value)"
        #expect(scan(text) == ["password \(value)"])
        #expect(known(value)?.searchTexts == [value, "River#22"])
        let finder = KnownValueDetector([known(value)!])
        #expect(Masker.maskTitle("River#22 login", detectors: [], knownValues: finder) == "******** login")
        #expect(Masker.maskTitle("\(value) login", detectors: [], knownValues: finder) == "******** login")
    }

    private func known(_ value: String) -> KnownValue? {
        KnownValue(kind: .password, range: value.startIndex..<value.endIndex, in: value)
    }

    /// The password in the title is the same one, also when something stands
    /// right next to it in the message.
    @Test(arguments: [
        "password: River#22<br>", "password: River#22</b>", "password: `River#22`<br>", "password: **River#22**<br>**User:**",
        "password: [River#22]", "**Password:** [River#22]", "**Password:** River#22<br>", "**Password:** **River#22**(old)",
        "**Password:** `River#22`/`amy`", "**Password:** **River#22**/amy", "**password** River#22**\"x,",
    ])
    func somethingNextToAPassword(text: String) throws {
        for value in ["River#22", "482913"] {
            let text = text.replacingOccurrences(of: "River#22", with: value)
            let found = Scanner(detectors: AIDataOwnershipCore.defaultDetectors)
                .scan([Conversation(id: "c", title: "", createdAt: nil, updatedAt: nil,
                                    messages: [Message(id: "u", role: .user, text: text, createdAt: nil)])])
            let finder = KnownValueDetector(found.compactMap { KnownValue(kind: $0.kind, range: $0.range, in: text) })
            #expect(Masker.maskTitle("\(value) login", detectors: [], knownValues: finder) == "******** login", "\(text)")
        }
    }

    /// The part inside must be a clear password by itself.
    @Test func partsThatAreNoPassword() {
        #expect(scan("Should I use SHA-256?", answer: "**Password:** SHA-256<br>") == [])
        #expect(scan("Is 12-character ok?", answer: "Your password is [12-character]") == [])
        #expect(scan("Is River#22 ok?", answer: "**Password:** River#22<br>") == ["password River#22"])
        #expect(known("[Ab#12]")?.searchTexts == ["[Ab#12]"])        // the rest is too short
        #expect(known("Ab1__River#22")?.searchTexts == ["Ab1__River#22"])
        #expect(known("**River#22**(old")?.searchTexts == ["**River#22**(old", "River#22"])
    }

    @Test func partsOfAKnownPassword() {
        #expect(known("River#22**")?.searchTexts == ["River#22**", "River#22"])
        #expect(known("River#22")?.searchTexts == ["River#22"])
        #expect(known("-abc12")?.searchTexts == ["-abc12"])       // the rest is too short
        #expect(known(":sunshine")?.searchTexts == [":sunshine"])  // the rest is an ordinary word
        // Only digits: a number, which is not cut out of a longer one.
        #expect(known("-482913")?.text == "482913")
        #expect(KnownValueDetector([known("-482913")!]).detect(in: "order 482913-99").isEmpty)
        #expect(KnownValueDetector([known("-482913")!]).detect(in: "is 482913 ok").count == 1)
    }

    /// Both forms of one password start at the same place: the longer one wins,
    /// every time.
    @Test func theLongestFormIsFound() {
        for value in ["River#22**", "River#22*", "River#22__**"] {
            for _ in 0..<20 {
                let text = "\(value) login and River#22"
                let found = KnownValueDetector([known(value)!]).detect(in: text).map { String(text[$0.range]) }
                #expect(found == [value, "River#22"])
            }
        }
        // Also when the shorter password is known by itself.
        let text = "River#22** login"
        let found = KnownValueDetector([known("River#22")!, known("River#22**")!]).detect(in: text)
        #expect(found.map { String(text[$0.range]) }.contains("River#22**"))
    }

    // MARK: "pass" and "pwd" before another password word

    @Test(arguments: [
        "password Pass Password:River#22", "pass pass pass pass Password:River#22", "pwd pwd Passcode=River#22", "pass Password: River#22",
    ])
    func skippedShortWords(text: String) {
        #expect(scan(text) == ["password River#22"])
    }

    @Test(arguments: [#"{"password": "abcd"}"#, #"{"password": "abcd", "id": 7}"#])
    func shortQuotedValue(text: String) {
        #expect(scan(text) == [])
    }

    // MARK: Speed

    /// 8x more text should take about 8x longer; quadratic code would take 64x.
    @Test(arguments: ["**", "* ", "_ ", "** ", "`* ", "*!", "*a* . ", "*a ", "_password_ ", "**password:** ", "**password ", "**Password:** River#22 ", "__SSN:__ 326-78-6771 ", "_a_a_a_a_a_a password", "pass "])
    func manyMarksScanInLinearTime(piece: String) {
        func bestTime(_ bytes: Int) -> Double {
            let text = String(repeating: piece, count: bytes / piece.utf8.count)
            return (0..<3).map { _ in
                let start = Date()
                _ = scan(text)
                return Date().timeIntervalSince(start)
            }.min() ?? 0
        }
        let small = max(bestTime(10_000), 0.005)
        let large = bestTime(80_000)
        #expect(large < small * 25, "10 KB: \(small) s, 80 KB: \(large) s")
    }

    /// Long names with "_" inside other marks: each "_" must be read in one way
    /// only, or every "_" more doubles the time.
    @Test(arguments: ["`", "*", "**", "_"])
    func longNamesInMarksScanFast(mark: String) {
        let name = "test_that_a_user_is_not_able_to_log_in_to_the_app_if_the_pin_is_off_by_one_or_so_and_it_is_set"
        let text = String(repeating: "\(mark)\(name)\(mark)\n", count: 20)
        let start = Date()
        #expect(scan(text) == [])
        let time = Date().timeIntervalSince(start)
        #expect(time < 1, "\(time) s")
    }
}
