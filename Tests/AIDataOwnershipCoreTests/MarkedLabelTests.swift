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
        ("**Password:** $123456", ["password $123456"]), ("**Password:** $2024/summer", ["password $2024/summer"]), ("**Password:** $2024/monday", ["password $2024/monday"]),
        ("**Password:** €2024/river", ["password €2024/river"]), ("**Password:** $2024-2025", ["password $2024-2025"]), ("**Password:** $15-2024", ["password $15-2024"]), ("**Password:** $2024-15", ["password $2024-15"]),
        ("**Password:** $1234/abcd", ["password $1234/abcd"]),
        ("**Password:** Blue$15.00", ["password Blue$15.00"]),
        ("**Password:** 1234-5678", ["password 1234-5678"]), ("**Password:** Rock/Roll!", ["password Rock/Roll!"]),
        ("**Password:** `River/22`: ok", ["password River/22"]),
        ("**Day pass password:** River#22", ["password River#22"]), ("**Last pass:** River#22", ["password River#22"]),
        ("**Initial pass:** River#22", ["password River#22"]), ("**Password:** Max$12.05", ["password Max$12.05"]), ("**Password:** MAX$12.05", ["password MAX$12.05"]), ("**Password:** s$15.00", ["password s$15.00"]),
        ("**WiFi pass:** River#22", ["password River#22"]), ("Day pass: River#22", ["password River#22"]),
    ])
    func otherValues(text: String, expected: [String]) {
        #expect(scan(text) == expected)
    }

    /// The password stands right behind a label with a second word.
    @Test(arguments: [
        ("**Password new**:River#22", "River#22"), ("**Password old**=River#22", "River#22"), ("**Password (old):**:River#22", "River#22"),
        ("**Password (new)**:River#22", "River#22"), ("**Password [old]**=River#22", "River#22"), ("**Contraseña (nueva)**:River#22", "River#22"), ("**Пароль (новый)**:River#22", "River#22"),
        ("`Password new`:482913", "482913"), ("***Password reset:***：River#22", "River#22"), ("**Пароль новый**:River#22", "River#22"), ("**Contraseña nueva**:River#22", "River#22"),
        ("**Password again=**=River#22", "River#22"), ("**Password reset：**：River#22", "River#22"), ("**`password new`**:River#22", "River#22"),
        ("**Password new**:*River#22*", "*River#22*"), ("**Password new**:c2VjcmV0MTI=", "c2VjcmV0MTI="), ("__password is__=River#22", "River#22"), ("**Password manager**:1Password!7", "1Password!7"),
        ("**Password new**:passcode=Blue!44", "Blue!44"),
        // The password is inside the marks.
        ("**Password: River#22**:keep", "River#22"), ("**password: admin12**:River#22", "admin12"), ("**Password: Sun4River=**:keepit", "Sun4River="),
        ("**Password c2VjcmV0=**:keepit", "c2VjcmV0="),
    ])
    func valueBehindTheMarks(text: String, expected: String) {
        #expect(scan(text) == ["password " + expected])
    }

    @Test func otherFindingsBehindTheMarks() {
        #expect(scan("**Password: River#22**:passcode=Blue!44") == ["password River#22", "password Blue!44"])
        #expect(scan("**Password: Sun4River=**:passcode=Blue!44") == ["password Sun4River=", "password Blue!44"])
        #expect(scan("**Password reset**:help@fake-mail.com") == ["email help@fake-mail.com"])
        #expect(scan("**Пароль новый**:Kot#91,help@fake-mail.com") == ["password Kot#91", "email help@fake-mail.com"])
        #expect(scan("**Password old=**=River#22,help@fake-mail.com") == ["password River#22", "email help@fake-mail.com"])
        #expect(scan("**Password new**:Kot#91|help@fake-mail.com") == ["password Kot#91", "email help@fake-mail.com"])
        #expect(scan("**Password new**:Kot#91/passcode=Blue!44") == ["password Kot#91", "password Blue!44"])
        #expect(scan("**Password hint**:pet,help@fake-mail.com") == ["email help@fake-mail.com"])
        // The name of the next finding is no part of the password.
        for name in ["DB_PASSWORD", "wifi_password", "new-password", "passcode", "contraseña", "пароль", "app.pwd"] {
            #expect(scan("**Password new**:River#22,\(name)=Blue!44") == ["password River#22", "password Blue!44"], "\(name)")
            #expect(scan("**Password (new)**:River#22;\(name)=Blue!44") == ["password River#22", "password Blue!44"], "\(name)")
        }
        for name in ["email", "e-mail", "mail", "user_email", "email_address", "login", "user", "username", "user_name", "phone", "phone_number", "tel", "mobile", "card", "cardNumber", "ssn", "account",
                     "account-number", "iban", "passport", "passport.number", "token", "key", "apikey", "api_key", "my_app_api_key", "secret", "clave", "correo", "usuario", "teléfono", "tarjeta", "cuenta",
                     "почта", "логин", "телефон", "тел", "карта", "счёт", "счет", "паспорт"] {
            for separator in [",", ";", ":", "=", "|", "/", "&", ",**", ";`"] {
                #expect(scan("**Password new**:River#22\(separator)\(name):help@fake-mail.com") == ["password River#22", "email help@fake-mail.com"], "\(separator)\(name)")
            }
        }
        for name in ["password", "passwords", "passcode", "passwd", "pwd", "pass", "pw", "contraseña", "contrasena", "пароль", "DB_PASSWORD", "my-app.password"] {
            for separator in [",", ":", "=", ",`", "/**"] {
                #expect(scan("**Password new**:River#22\(separator)\(name)=Blue!44") == ["password River#22", "password Blue!44"], "\(separator)\(name)")
            }
        }
        for name in ["password", "pass", "clave", "apikey", "phone_number"] {
            for marks in ["**", "__", "`", "**`"] {
                #expect(scan("**Password new**:River#22\(marks)\(name):help@fake-mail.com").first == "password River#22", "\(marks)\(name)")
            }
        }
        // Behind one "_" only a long password word is a name.
        #expect(scan("**Password (new)**:482913_password=Blue!44") == ["password 482913", "password Blue!44"])
        #expect(scan("**Password new**:Tiger_mail:help@fake-mail.com") == ["password Tiger_mail", "email help@fake-mail.com"])
        #expect(scan("**Пароль новый**:Tiger22_token:help@fake-mail.com") == ["password Tiger22_token", "email help@fake-mail.com"])
        #expect(scan("**Password new**:Summer2024_pass:help@fake-mail.com").first == "password Summer2024_pass")
        // The whole text is a name.
        #expect(scan("**Password (new)**:passcode=Blue!44") == ["password Blue!44"])
        #expect(scan("**Password (new)**:DB_PASSWORD=Blue!44") == ["password Blue!44"])
        #expect(scan("**Password (new)**:new_wifi_password=Blue!44") == ["password Blue!44"])
        for first in ["db", "wifi", "wi-fi", "new", "old", "my", "app", "user", "admin", "root", "login", "web", "test"] {
            #expect(scan("**Password (new)**:\(first)_pass=Blue!44") == ["password Blue!44"], "\(first)")
        }
        // Without a separator, or when it is no name, the word belongs to the password.
        #expect(scan("**Password (new)**:Tiger!river:help@fake-mail.com") == ["password Tiger!river", "email help@fake-mail.com"])
        #expect(scan("**Password new**:Kot#Fake:help@fake-mail.com") == ["password Kot#Fake", "email help@fake-mail.com"])
        #expect(scan("**Password new**:Tiger!mail:help@fake-mail.com") == ["password Tiger!mail", "email help@fake-mail.com"])
        #expect(scan("**Password new**:Tiger!,river:help@fake-mail.com") == ["password Tiger!,river", "email help@fake-mail.com"])
        #expect(scan("**Password new**:Tiger!mypassword=Blue!44") == ["password Tiger!mypassword=Blue!44"])
        // Without a separator it is one value.
        #expect(scan("**Password new**:River#22help@fake-mail.com") == ["password River#22help@fake-mail.com"])
        #expect(scan("**Password new**:212-555-0187River#22") == ["password 212-555-0187River#22"])
        #expect(scan("**Password manager**:LastPass,help@fake-mail.com") == ["email help@fake-mail.com"])
        #expect(scan("*password new=*=River#22!**password:RiverSide**") == ["password River#22!", "password RiverSide"])
    }

    /// Main finds all of these as one value with the end of the label in it. It is
    /// only split when nothing gets lost.
    static let foundValues: [(String, [String])] = [
        ("help@fake-mail.com/River#22", ["email help@fake-mail.com", "password River#22"]), ("River#22,help@fake-mail.com,Tiger!44", ["password River#22", "email help@fake-mail.com", "password Tiger!44"]),
        ("River#22,help@fake-mail.com;password=Tiger!44", ["password River#22", "email help@fake-mail.com", "password Tiger!44"]),
        ("help@fake-mail.com&password=Tiger!44", ["email help@fake-mail.com", "password Tiger!44"]), ("help@fake-mail.com,**River#22**", ["email help@fake-mail.com", "password **River#22**"]),
        ("help@fake-mail.com,amy@fake-mail.com", ["email help@fake-mail.com", "email amy@fake-mail.com"]),
        ("c2VjcmV0MTI=:help@fake-mail.com", ["password c2VjcmV0MTI=", "email help@fake-mail.com"]),
        // One value: the word in it is no clear password, but it could be one.
        ("River#22,password=sunshine", ["password River#22,password=sunshine"]),
        ("sunshine,help@fake-mail.com", ["password sunshine,help@fake-mail.com"]), ("help@fake-mail.com/sunshine", ["password help@fake-mail.com/sunshine"]),
        ("ab1,help@fake-mail.com", ["password ab1,help@fake-mail.com"]), ("River#22,help@fake-mail.com,ab1", ["password River#22,help@fake-mail.com,ab1"]),
        ("Sun*key:help@fake-mail.com", ["password Sun*key", "email help@fake-mail.com"]), ("Sunny7*key:help@fake-mail.com", ["password Sunny7*key", "email help@fake-mail.com"]),
        ("River#22help@fake-mail.com", ["password River#22help@fake-mail.com"]), ("River#22&help@fake-mail.com", ["password River#22&help@fake-mail.com"]),
        ("help@fake-mail.com:River#22", ["password help@fake-mail.com:River#22"]), ("help@fake-mail.com!River#22", ["password help@fake-mail.com!River#22"]),
    ]

    @Test(arguments: foundValues)
    func aFoundValueIsNeverLost(value: String, expected: [String]) {
        for label in ["**Password (new)**:", "**Password [old]**=", "`Password (new)`:"] {
            #expect(scan(label + value) == expected, "\(label)")
        }
    }

    /// The parts do not cover everything.
    @Test func valuesThatAreNotSplit() {
        // The original text has no value here ("new" is an ordinary word), so only
        // what is clear is reported.
        #expect(scan("**Password new**:sunshine,help@fake-mail.com") == ["email help@fake-mail.com"])
        #expect(scan("**Password new**:passcode=sunshine") == [])
        #expect(scan("**Password new**:River#22,password=sunshine") == ["password River#22"])
        #expect(scan("**Password new**:River#22,help@fake-mail.com,Tiger!44") == ["password River#22", "email help@fake-mail.com", "password Tiger!44"])
        // Main reports these as one value, so they stay one.
        #expect(scan("**Пароль новый**:sunshine,212-555-0187") == ["password sunshine,212-555-0187"])
        #expect(scan("**Password (new)**:passcode=sunshine") == ["password new)**:passcode=sunshine"])
        #expect(scan("**Password (new)**:$1500,4242424242424242") == ["password new)**:$1500,4242424242424242"])
        // With brackets the original text has one value, and it is never lost. Without
        // them nothing is reported.
        #expect(scan("**Password (manager)**:LastPass") == ["password manager)**:LastPass"])
        #expect(scan("**Password (manager)**:River#22") == ["password River#22"])
        // Quotes and marks can stand around the name of the next value.
        #expect(scan("**Password new**:River#22,\"email\":help@fake-mail.com") == ["password River#22", "email help@fake-mail.com"])
        #expect(scan("**Password new**:River#22,**email**:help@fake-mail.com") == ["password River#22", "email help@fake-mail.com"])
        // No ":" behind the marks.
        #expect(scan("**Password (new)**River#22,help@fake-mail.com") == ["password new)**River#22,help@fake-mail.com"])
    }

    @Test(arguments: [
        ("River#22", "*Password: River#22*:keep"), ("River#22", "**Password new**:River#22"), ("River#22", "**Пароль новый**:River#22"), ("River#22", "**Password (new)**:River#22"),
        // Close to a price, but found without a bold label.
        ("$2024/summer", "my password is $2024/summer!"), ("$1500/year", "my password is $1500/year!"),
        ("$1000-$1500", "my password is $1000-$1500!"), ("Can$12.05", "my password is Can$12.05!"),
    ])
    func theSamePasswordInATitle(value: String, message: String) {
        #expect(reportTitle("\(value) login", message: message) == "******** login")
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
        "**Pass:** $9.99/month", "**Pass:** $10-$15", "**Pass:** $15.00–$20.00", "**Pass:** $19.99+", "**Pass:** US$15.00", "**Pass:** CA$15.00", "**Pass:** R$15.00", "**Pass:** S$15.00", "**Pass:** NT$450.00", "**Park pass:** MX$150.00", "**Pass:** USD$15.00", "**Pass:** COL$45.000", "**Pass:** COP$45.000", "**Pass:** Mex$150.00", "**Pass:** $1500/year", "**Pass:** $1000-$1500", "**Pass:** ~$15.00",
        "**Pass:** Can$150.00", "**Pass:** T$150.00", "**Pass:** CO$45.000", "**Pass:** $500-$1500/month",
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
        "**Password strength**:weak", "**Password strength**:medium", "__Password again__:sunshine", "**Password length**:12", "**Password length**:12-128",
        "**Password rotation**:90-days", "**Password hashing**:SHA-256", "**Password Manager**:1Password", "__password is__=medium", "**Password new**:$1500/year",
        "**Password hint**:pet", "**Password hint**:**pet**", "**Use a password manager**! It helps",
    ])
    func rulesAndExplanationsStayQuiet(text: String) {
        #expect(scan(text) == [])
    }

    /// The name of an app is no password, also when it has marks.
    @Test(arguments: ["manager", "managers", "app", "apps", "vault", "tool", "generator", "keeper", "менеджер"])
    func namesOfApps(word: String) {
        for name in ["LastPass", "KeePassXC", "**LastPass**", "_NordPass_", "`KeePassXC`", "1Password", "**1Password**", "1Password.com", "Bitwarden.com"] {
            #expect(scan("**Password \(word)**:\(name)") == [], "\(name)")
        }
        #expect(scan("**Password \(word)**:River#22") == ["password River#22"])
        #expect(scan("**Password \(word)**:**River#22**") == ["password **River#22**"])
    }

    /// A price has at most six digits before the unit.
    @Test func prices() {
        for unit in ["year", "yr", "month", "mo", "week", "day", "person", "user"] {
            #expect(scan("**Password new**:$1500/\(unit)") == [], "\(unit)")
        }
        #expect(scan("**Password new**:$123456/year") == [])
        for price in ["€1500/year", "£1500/year", "¥1500/year", "₽1500/year", "₴1500/year", "₹1500/year", "$1000–$1500", "$1000-$1500"] {
            #expect(scan("**Password new**:\(price)") == [], "\(price)")
        }
        #expect(scan("**Password new**:$1234567/year") == ["password $1234567/year"])
        #expect(scan("**Password new**:$1500/summer") == ["password $1500/summer"])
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
        let finder = KnownValueDetector(known("Moon!4411"))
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
        #expect(known(value).map(\.text) == [value, "River#22"])
        let finder = KnownValueDetector(known(value))
        #expect(Masker.maskTitle("River#22 login", detectors: [], knownValues: finder) == "******** login")
        #expect(Masker.maskTitle("\(value) login", detectors: [], knownValues: finder) == "******** login")
    }

    private func known(_ value: String) -> [KnownValue] {
        KnownValue.values(kind: .password, range: value.startIndex..<value.endIndex, in: value)
    }

    /// The chat title in a report about one message.
    private func reportTitle(_ title: String, message text: String) -> String? {
        let chat = Conversation(id: "c", title: title, createdAt: nil, updatedAt: nil,
                                messages: [Message(id: "u", role: .user, text: text, createdAt: nil)])
        let findings = Scanner(detectors: AIDataOwnershipCore.defaultDetectors).scan([chat])
        return ScanReport(conversations: [chat], findings: findings).findings.first?.conversationTitle
    }

    /// The password in the title is the same one, also when something stands
    /// right next to it in the message.
    @Test(arguments: [
        "password: River#22<br>", "password: River#22</b>", "password: `River#22`<br>", "password: **River#22**<br>**User:**",
        "password: [River#22]", "**Password:** [River#22]", "**Password:** River#22<br>", "**Password:** **River#22**(old)",
        "**Password:** `River#22`/`amy`", "**Password:** **River#22**/amy", "**password** River#22**\"x,", "my password is River#22!", "**Password:** River#22(old)",
    ])
    func somethingNextToAPassword(text: String) throws {
        for value in ["River#22", "482913"] {
            let text = text.replacingOccurrences(of: "River#22", with: value)
            #expect(reportTitle("\(value) login", message: text) == "******** login", "\(text)")
        }
    }

    /// The part inside must be a clear password by itself.
    @Test func partsThatAreNoPassword() {
        #expect(scan("Should I use SHA-256?", answer: "**Password:** SHA-256<br>") == [])
        #expect(scan("Is 12-character ok?", answer: "Your password is [12-character]") == [])
        #expect(scan("Is River#22 ok?", answer: "**Password:** River#22<br>") == ["password River#22"])
        #expect(known("[Ab#12]").map(\.text) == ["[Ab#12]"])        // the rest is too short
        #expect(known("Ab1__River#22").map(\.text) == ["Ab1__River#22"])
        #expect(known("__Summer2024__Love!").map(\.text) == ["__Summer2024__Love!", "Summer2024__Love", "Summer2024"])
        #expect(known("**River#22**(old").map(\.text) == ["**River#22**(old", "River#22**(old", "River#22"])
    }

    @Test func partsOfAKnownPassword() {
        #expect(known("River#22**").map(\.text) == ["River#22**", "River#22"])
        #expect(known("River#22").map(\.text) == ["River#22"])
        #expect(known("-abc12").map(\.text) == ["-abc12"])       // the rest is too short
        #expect(known(":sunshine").map(\.text) == [":sunshine"])  // the rest is an ordinary word
        // Only digits: a number, which is not cut out of a longer one.
        #expect(known("-482913").last?.text == "482913")
        #expect(KnownValueDetector(known("-482913")).detect(in: "order 482913-99").isEmpty)
        #expect(KnownValueDetector(known("-482913")).detect(in: "is 482913 ok").count == 1)
    }

    /// The whole password is always looked for, also when the part before the
    /// marks has only digits.
    @Test(arguments: ["482913__Love!", "482913**Aa", "482913<Abc>", "482913`Aa", "River#22__work", "River#22**", "River#22__**"])
    func theWholePasswordIsFound(value: String) {
        #expect(reportTitle("\(value) login", message: "password: \(value)") == "******** login")
        for values in [known(value), known(value).reversed()] {
            let finder = KnownValueDetector(values)
            #expect(Masker.maskTitle("\(value) login", detectors: [], knownValues: finder) == "******** login")
        }
    }

    /// Two passwords that start the same are two passwords.
    @Test func similarPasswords() {
        func values(_ first: String, _ second: String, answer: String) -> [String] {
            let texts = [first, second]
            var messages = texts.enumerated().map { Message(id: "\($0.offset)", role: .user, text: $0.element, createdAt: nil) }
            messages.append(Message(id: "a", role: .assistant, text: answer, createdAt: nil))
            return Scanner(detectors: AIDataOwnershipCore.defaultDetectors)
                .scan([Conversation(id: "c", title: "", createdAt: nil, updatedAt: nil, messages: messages)])
                .map { String(texts[Int($0.messageId)!][$0.range]) }
        }
        #expect(values("my password is River#22", "and is River#22__work any better?", answer: "Your password River#22__work is a bit longer.")
            == ["River#22", "River#22__work"])
        #expect(values("my password is River#22__work", "River#22 was the old one, is it weak?", answer: "Your password River#22 is weak.")
            == ["River#22__work", "River#22"])
        #expect(values("River#22 is old", "and River#22** is new", answer: "Your password River#22** is ok.") == ["River#22", "River#22**"])
        // The part of a value that is reported is the same password.
        #expect(values("River#22<br> is it ok?", "River#22 I mean", answer: "password: River#22<br>") == ["River#22<br>"])
        #expect(values("password: River#22<br>", "River#22 I mean", answer: "password: River#22<br>") == ["River#22<br>"])
        // Unless an answer also names it alone.
        #expect(values("River#22__work", "or River#22 ?", answer: "password: River#22__work or password: River#22")
            == ["River#22__work", "River#22"])
        #expect(values("my password is Summer2024", "or Summer2024* instead?", answer: "Your password Summer2024* is stronger.").count == 2)
        #expect(scan("482913__Love! is it ok?", answer: "Your password 482913__Love! is ok.") == ["password 482913__Love!"])
    }

    // MARK: A label that says something about a password

    /// A date, a standard, a file or the names of apps.
    @Test(arguments: [
        "**Password updated**:2024-03-15", "**Password changed**:15.03.2024", "**Password expires**:3/15/24", "**Password expiry**:2024-03-15T10:30:00Z",
        "**Password policy**:NIST-800-63B", "**Password requirements**:ISO/IEC-27001", "**Password rules**:SP800-63B",
        "**Password file**:/etc/passwd", "**Password path**:~/secrets/db1", "**Password file**:./pw-2.txt", "**Password folder**:../keys-2", "**Password file**:C:\\keys\\db1",
        "**Password managers**:LastPass,Bitwarden", "**Password manager**:LastPass/KeePassXC", "**Password file**:D:\\keys\\db1", "**Password standard**:PCI-DSS-v4.0", "**Password rule**:ISO-27001",
    ])
    func labelsAboutPasswords(text: String) {
        #expect(scan(text) == [])
    }

    /// But a clear password behind the same label is one.
    @Test(arguments: [
        ("**Password updated**:", "River#22"), ("**Password changed**:", "2024-River"), ("**Password expires**:", "2024-03-155"), ("**Password policy**:", "River#22"), ("**Password file**:", "River#22"), ("**Password file**:", "River/22"),
        ("**Password managers**:", "LastPass,River22"), ("**Password tool**:", "Blue&Green"), ("**Password file**:", "/River22"), ("**Password standard**:", "River22x"), ("**Password rule**:", "Sunshine2024"), ("**Password rule**:", "ISO2024"), ("**Password (updated)**:", "2024-03-15"), ("**Password (policy)**:", "NIST-800-63B"), ("**Password (file)**:", "/etc/passwd"), ("**Password standard**:", "SP2024"), ("**Password policy**:", "ISOlde-27001"),
        // People write the new password here, and it can be a birthday.
        ("**Password reset**:", "20-05-1990"), ("**Password set**:", "20.05.1990"),
        ("**Password new**:", "2024-03-15"), ("**Password new**:", "NIST-800-63B"), ("**Password new**:", "/River22/a"), ("**Contraseña nueva**:", "15.03.2024"),
    ])
    func passwordsBehindThem(label: String, value: String) {
        #expect(scan(label + value) == ["password " + value])
    }

    /// "my-card" and "user_email" are names.
    @Test func aPrefixBeforeAName() {
        for prefix in ["my-", "old-", "user_", "admin_", "my_old_"] {
            #expect(scan("**Password (new)**:\(prefix)card:4111 1111 1111 1111") == ["creditCard 4111 1111 1111 1111"], "\(prefix)")
            // "user_ssn" alone is no word for the SSN rule.
            if prefix.hasSuffix("-") { #expect(scan("**Password (new)**:\(prefix)ssn:123 45 6789") == ["ssn 123 45 6789"], "\(prefix)") }
            #expect(scan("**Password reset**:\(prefix)email=amy@fake-mail.com") == ["email amy@fake-mail.com"], "\(prefix)")
        }
        #expect(scan("**Password (new)**:app_token=Blue!44") == ["password app_token=Blue!44"])
        #expect(scan("**Password (new)**:secret:help@fake-mail.com") == ["email help@fake-mail.com"])
        #expect(scan("**Password (new)**:my_db_pass=Blue!44") == ["password Blue!44"])
    }

    /// Every password word is a name behind a prefix, a comma or "_".
    @Test(arguments: ["password", "passcode", "passwd", "pwd", "pass", "pw", "passwords", "contraseña", "contrasena", "пароль", "clave"])
    func everyPasswordWordIsAName(word: String) {
        #expect(scan("**Password (new)**:my_\(word):help@fake-mail.com").map { $0.split(separator: " ").last } == ["help@fake-mail.com"])
        #expect(scan("**Password (new)**:River#22,\(word):help@fake-mail.com").map { $0.split(separator: " ").last } == ["River#22", "help@fake-mail.com"])
        if !["pass", "pw", "passwords", "clave"].contains(word) {
            #expect(scan("**Password (new)**:River#22_\(word):help@fake-mail.com").map { $0.split(separator: " ").last } == ["River#22", "help@fake-mail.com"])
        }
    }

    /// Every word of a label that says something about a password.
    @Test func everyWordAboutPasswords() {
        for (words, value) in [
            (["updated", "changed", "expires", "expired", "expiry", "expiration", "created", "modified", "rotated", "issued"], "2024-03-15"),
            (["policy", "policies", "rule", "rules", "requirement", "requirements", "standard", "standards", "guideline", "guidelines"], "NIST-800-63B"),
            (["file", "files", "path", "folder", "location"], "/etc/keys-2"),
        ] {
            for word in words {
                #expect(scan("**Password \(word)**:\(value)") == [], "\(word)")
                #expect(scan("**Password \(word)**:River#22") == ["password River#22"], "\(word)")
            }
        }
        for name in ["NIST", "ISO", "IEC", "SP", "PCI", "DSS", "OWASP", "ASVS", "CIS", "BSI", "FIPS", "SOC", "HIPAA"] {
            #expect(scan("**Password policy**:\(name)-800-63B") == [], "\(name)")
        }
    }

    /// Only a whole date is no password.
    @Test func wholeDates() {
        for date in ["2024-3-5", "2024/03/15", "2024.03.15", "5-3-24", "2024-03-15T10:3", "2024-03-15T10:30", "2024-03-15T10:30:00.123", "2024-03-15T10:30:00.123Z"] {
            #expect(scan("**Password updated**:\(date)") == [], "\(date)")
        }
        for value in ["20244-03-15", "024-03-15", "15-03-4", "15-03-202", "15-03-20245", "2024-03-155", "2024-035-15", "2024-03-15T10", "2024-03-15T10:30:00.1234Z", "x2024-03-15"] {
            #expect(scan("**Password updated**:\(value)") == ["password \(value)"], "\(value)")
        }
    }

    /// A key is read as a part of the password. What starts in the password and
    /// goes on behind it is not cut.
    @Test func otherFindingsInAPassword() {
        let key = "q7Wm2kX9" + "pL4vN8rT" + "3bY6Xz1"
        #expect(scan("**Password:** \"token: \(key) amy@fake-mail.com\"") == ["password token: \(key) amy@fake-mail.com"])
        #expect(scan("**Password:** token=\(key)&card=4111 1111 1111 1111") == ["password token=\(key)&card=", "creditCard 4111 1111 1111 1111"])
        #expect(scan("**Password:** token=\(key)&card=4111 1111 1111 1111 or amy@fake-mail.com") == ["password token=\(key)&card=", "creditCard 4111 1111 1111 1111", "email amy@fake-mail.com"])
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

    /// One label and a very long value behind it.
    @Test(arguments: ["River#22,help@fake-mail.com,", "River#22,", "help@fake-mail.com:my-secret:"])
    func aLongValueBehindALabelScansInLinearTime(piece: String) {
        func bestTime(_ bytes: Int) -> Double {
            let text = "**Password (new)**:" + String(repeating: piece, count: bytes / piece.utf8.count)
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
