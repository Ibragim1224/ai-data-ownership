import Foundation
import Testing
@testable import AIDataOwnershipCore

// Tests for issue #72: passwords written with Spanish or Russian words.
// All data here is fake. The values only copy the shape of real passwords.

@Suite("Password detector: Spanish and Russian words (#72)")
struct PasswordSpanishRussianTests {
    let detector = PasswordDetector()

    /// Values the detector reports in `text` (as plain strings).
    private func found(in text: String) -> [String] {
        detector.detect(in: text).map { String(text[$0.range]) }
    }

    // MARK: Examples from the issue

    static let mustBeFound: [(text: String, value: String)] = [
        ("La contraseña es Gato#Falso91", "Gato#Falso91"),
        ("contrasena:Prueba_4821", "Prueba_4821"),
        ("La clave del wifi es CasaFalsa2030!", "CasaFalsa2030!"),
        ("contraseña de Netflix: Palomitas!77", "Palomitas!77"),
        ("Пароль от wifi: DomTest2030", "DomTest2030"),
        ("с паролем Primer#4821", "Primer#4821"),
        ("пароль это Vydumka$55", "Vydumka$55"),
        ("пароль：Lozh-2041", "Lozh-2041"),
        ("мой password это River#22", "River#22"),
        ("пароль Wi-Fi: Kot!Fake91", "Kot!Fake91"),
    ]

    @Test(arguments: mustBeFound.indices)
    func exampleIsFound(index: Int) {
        let example = Self.mustBeFound[index]
        #expect(found(in: example.text) == [example.value], "\(example.text)")
    }

    static let mustNotBeFound = [
        "Olvidé mi contraseña", "La contraseña es incorrecta", "La contraseña debe tener 8 caracteres",
        "Contraseña: pendiente", "La clave del éxito es la constancia", "El código postal es 28013",
        "¿Cuál es la contraseña del wifi_5G?", "я забыл пароль", "Пароль неверный",
        "Пароль должен содержать не менее 8 символов", "Пароль: отправил в личку",
        "Смени пароль до 15.01.2030", "Какой пароль от WiFi-5G?", "Код ошибки: 0x80070005",
        "Ключ от квартиры: под ковриком", "¡La contraseña es incorrecta!", "Пароль неверный?",
        "contraseñas 1Password", "Пароль WPA2-PSK", "la contraseña es SHA256",
    ]

    @Test(arguments: mustNotBeFound)
    func exampleIsNotFound(text: String) {
        #expect(found(in: text).isEmpty, "false alarm in: \(text)")
    }

    // MARK: Words

    static let spanishWords = [
        "contraseña", "contraseñas", "contrasena", "contrasenas", "clave de acceso", "clave secreta",
        "clave de wifi", "clave del wifi", "clave de la wifi",
        "código de acceso", "codigo de acceso", "código de desbloqueo", "codigo de desbloqueo",
    ]
    static let russianWords =
        ["ь", "я", "ю", "ем", "е", "и", "ей", "ям", "ями", "ях"].flatMap { ["парол" + $0, "код-парол" + $0] }
        + ["", "а", "у", "ом", "е", "ы", "ов", "ам", "ами", "ах"].map { "код\($0) доступа" }
        + ["кода-пароля", "кодом-паролем", "пин-код", "пинкод", "пассворд", "пасворд"]

    /// Every word, in small and capital letters, with "ñ", "ó" and "й" stored
    /// as one character and as two, after a colon and after only spaces.
    @Test(arguments: spanishWords + russianWords)
    func everyWordForm(word: String) {
        for word in [word, word.uppercased(), word.capitalized] {
            for word in [word.precomposedStringWithCanonicalMapping, word.decomposedStringWithCanonicalMapping] {
                #expect(found(in: "\(word): Gato#91x") == ["Gato#91x"], "\(word) with a colon")
                #expect(found(in: "ok, \(word) Gato#91x") == ["Gato#91x"], "\(word) with a space")
            }
        }
    }

    @Test func accentsStoredAsTwoCharactersAlsoWorkInConnectors() {
        #expect(found(in: "la contraseña será Gato2030".decomposedStringWithCanonicalMapping) == ["Gato2030"])
        #expect(found(in: "пароль такой Gato2030".decomposedStringWithCanonicalMapping) == ["Gato2030"])
        #expect(found(in: "пароль вайфай: Gato2030".decomposedStringWithCanonicalMapping) == ["Gato2030"])
    }

    /// Words with other meanings, and password words inside longer words.
    @Test(arguments: [
        "clave: Gato#91x", "código: Gato#91x", "код: Gato#91x", "ключ: Gato#91x", "PIN: Gato#91x",
        "La clave de Netflix: Gato#91x", "код товара: Gato#91x", "clave del wifi_5G: Gato#91x",
        "парольный: Gato#91x", "беспароль: Gato#91x", "contraseñado: Gato#91x", "пин-кодовый: Gato#91x",
        "contraseña_hash: Gato#91x",
    ])
    func otherWordsDoNotCount(text: String) {
        #expect(found(in: text).isEmpty, "false alarm in: \(text)")
    }

    // MARK: Connectors

    @Test(arguments: [
        "es", "son", "era", "será", "это", "такой", "будет", "вот", "is",
        "–", ":", "：", "=", "-", "—", "->", "es:", "- это", "— это:", "вот такой:", "ES", "Это",
    ])
    func everyConnector(connector: String) {
        for word in ["contraseña", "пароль"] {
            #expect(found(in: "\(word) \(connector) Gato2030") == ["Gato2030"], "\(word) \(connector)")
            // The value needs a digit or a symbol, whatever the connector.
            for plain in ["Pendiente", "pendiente!", "pendiente…", "Неверный?!", "solo-letras", "GatoFalso"] {
                #expect(found(in: "\(word) \(connector) \(plain)").isEmpty, "\(word) \(connector) \(plain)")
            }
        }
    }

    @Test(arguments: [
        "contraseña:Gato2030", "contraseña=Gato2030", "contraseña—Gato2030", "contraseña->Gato2030",
        "contraseña -Gato2030", "contraseña- Gato2030", "contraseña\u{00A0}— Gato2030",
        "\"contraseña\": \"Gato2030\"", "\"contraseña wifi\": \"Gato2030\"", "DB_CONTRASEÑA=Gato2030",
    ])
    func connectorsWithOtherSpacing(text: String) {
        #expect(found(in: text) == ["Gato2030"], "\(text)")
    }

    /// After English words only "es" and "это" are new. Everything else stays.
    @Test func englishWords() {
        #expect(found(in: "mi password es Gato#91x") == ["Gato#91x"])
        #expect(found(in: "el password del wifi es Gato#91x") == ["Gato#91x"])
        #expect(found(in: "password - это Gato#91x") == ["Gato#91x"])
        #expect(found(in: "pass es Gato#91x") == ["Gato#91x"])
        for text in ["password es incorrecta", "password es Incorrecta", "password это SHA256",
                     "password era Gato#91x", "password будет Gato#91x", "password de Netflix: Gato#91x",
                     "compass es Gato#91x"] {
            #expect(found(in: text).isEmpty, "changed: \(text)")
        }
        #expect(found(in: "password: “River#22”") == ["“River#22”"])     // the new trimming is not used
        #expect(found(in: "password: 15.01.2030") == ["15.01.2030"])     // nor the date rule
        #expect(found(in: "password: sunshine") == ["sunshine"])         // nor the digit-or-symbol rule
    }

    @Test func valueOnTheNextLineOnlyAfterAColon() {
        #expect(found(in: "Contraseña:\nGato2030") == ["Gato2030"])
        #expect(found(in: "Пароль： \r\n  Gato2030 \r\nспасибо") == ["Gato2030"])
        #expect(found(in: "La contraseña del wifi es:\nGato2030") == ["Gato2030"])
        for text in ["Contraseña:\nGato2030 gracias", "Contraseña:\n\nGato2030", "Contraseña:\nGracias",
                     "contraseña es\nGato2030", "contraseña --Gato2030", "contraseña =\nGato2030", "contraseña\nGato#91x"] {
            #expect(found(in: text).isEmpty, "false alarm in: \(text)")
        }
    }

    // MARK: Purpose

    @Test(arguments: [
        "contraseña wifi: Gato#91x", "contraseña del wifi Gato#91x", "contraseña de la wifi: Gato#91x",
        "contraseña de Netflix Gato#91x", "contraseña para el correo es Gato#91x",
        "contraseña de mi cuenta de Gmail es Gato#91x", "contraseña de mi correo electrónico: Gato#91x",
        "contraseña del router TP-Link_5G: Gato#91x", "contraseña de la red Casa_5G Gato#91x",
        "contraseña de la red wifi Casa_5G!1 Gato#91x", "contraseña de https://fake.invalid/a?id=1: Gato#91x",
        "пароль вайфай Gato#91x", "пароль для входа: Gato#91x", "пароль к сайту - Gato#91x",
        "пароль на телефоне Gato#91x", "пароль от моей старой почты: Gato#91x",
        "пароль роутера: Gato#91x", "пароль сети Dom_5G это Gato#91x",
    ])
    func purposeIsSkipped(text: String) {
        #expect(found(in: text) == ["Gato#91x"], "\(text)")
    }

    /// Names are never the value.
    @Test(arguments: [
        "la contraseña de Gato#91x", "contraseña para el Gato#91x",
        "olvidé la contraseña de mi wifi_5G", "contraseña wifi_5G", "contraseña wifi Casa_5G",
        "contraseña del router Casa#5G", "contraseña de la red wifi Casa#5G", "пароль от сети Dom#5G",
        "пароль роутера Dom#5G", "пароль от почты ivan_91@fake.invalid", "пароль от сайта fake1.invalid/a_b",
        "contraseña de https://fake.invalid/a?id=12345678", "¿contraseña de Netflix? Gato#91x",
        "пароль для входа: отправил",
    ])
    func purposeIsNotTheValue(text: String) {
        #expect(found(in: text).isEmpty, "false alarm in: \(text)")
    }

    /// At most three words after the preposition are skipped.
    @Test func purposeHasAtMostThreeWords() {
        #expect(found(in: "пароль от моей старой почты: Gato#91x") == ["Gato#91x"])
        #expect(found(in: "пароль от моей самой старой почты: Gato#91x").isEmpty)
    }

    /// A password may start with "wifi". A name like "wifi_5G" is still not one.
    @Test func valueThatStartsWithWifi() {
        for value in ["WiFi2030!", "Wifi#2030!", "Wi-Fi#2030!", "вайфай#2030!"] {
            for start in ["пароль", "contraseña:", "contraseña wifi", "contraseña wifi:", "contraseña de Netflix"] {
                #expect(found(in: "\(start) \(value)") == [value], "\(start) \(value)")
            }
        }
        for text in ["contraseña wifi:Gato#91x", "contraseña wifi=Gato#91x", "contraseña wifi->Gato#91x"] {
            #expect(found(in: text) == ["Gato#91x"], "\(text)")
        }
        for text in ["contraseña wifi.5G", "contraseña wifi@5G", "contraseña wifi/Casa_5G", "contraseña WiFi2030",
                     "пароль Wi-Fi Dom_2030", "clave del wifi Casa_5G"] {
            #expect(found(in: text).isEmpty, "false alarm in: \(text)")
        }
    }

    // MARK: Value rules

    /// With only spaces: a digit and a symbol, or only digits.
    @Test func onlySpaces() {
        #expect(found(in: "contraseña 48291037") == ["48291037"])
        #expect(found(in: "пароль Gato2030!") == ["Gato2030!"])
        for text in ["contraseña Gato2030", "contraseña Gato#Falso", "пароль GatoFalso", "contraseñas 1Password?",
                     "Пароль WPA2-PSK?", "contraseña 12345", "contraseña https://fake.invalid/r?id=1"] {
            #expect(found(in: text).isEmpty, "false alarm in: \(text)")
        }
    }

    @Test(arguments: [
        "15.01.2030", "15/01/2030", "15-01-30", "2030-01-15", "15.01.2030г.", "10:30:00", "10:30pm",
        "10:00-18:00", "2030-01-15T10:30", "15.01.2030!",
    ])
    func dateOrTimeIsNotAValue(date: String) {
        for start in ["contraseña:", "пароль это", "пароль", "Пароль:\n"] {
            #expect(found(in: "\(start) \(date)").isEmpty, "\(start) \(date)")
        }
    }

    @Test func almostADateIsStillFound() {
        #expect(found(in: "пароль: 48.29.1037") == ["48.29.1037"])
        #expect(found(in: "пароль: 15.01.2030Gato") == ["15.01.2030Gato"])
    }

    @Test(arguments: [
        "contraseña: «Gato#91x»", "contraseña: “Gato#91x”", "la contraseña es ¡Gato#91x¡", "contraseña: ¿Gato#91x¿",
        "пароль: «Gato#91x».", "contraseña: \"Gato#91x\", gracias", "(contraseña: Gato#91x)",
    ])
    func quotesAndPunctuationAreTrimmed(text: String) {
        #expect(found(in: text) == ["Gato#91x"], "\(text)")
    }

    @Test func quotedValueMayHaveSpaces() {
        #expect(found(in: "пароль: «gato falso 91»") == ["gato falso 91"])
        #expect(found(in: "contraseña: \"no, la sé.\"").isEmpty)
    }

    /// Placeholders, code, links, state words and short values.
    @Test(arguments: [
        "contraseña: ********", "contraseña: ________", "contraseña: <nueva contraseña>", "contraseña: {tu_clave}",
        "contraseña: {nueva contraseña}", "contraseña: changeme", "contraseña: example123", "contraseña: string?",
        "contraseña = os.environ[\"X\"]", "contraseña = input(\"Clave\")", "contraseña = obtener_contraseña()",
        "contraseña = self.contraseña", "if contraseña == otra_clave:", "contraseña := otra_clave",
        "if contraseña==otra_clave", "contraseña:=otra_clave",
        "contraseña: https://fake.invalid/reset?id=1", "пароль это SHA256.", "la contraseña era ¡MD5-SHA256!",
        "пароль: Ab#1",
    ])
    func existingChecksApply(text: String) {
        #expect(found(in: text).isEmpty, "false alarm in: \(text)")
    }

    /// The limit is 200 characters.
    @Test func longRunIsNotAValue() {
        let longest = String(repeating: "a1", count: 100)
        #expect(found(in: "пароль: " + longest) == [longest])
        #expect(found(in: "пароль: " + longest + "a").isEmpty)
        #expect(found(in: "contraseña").isEmpty)
        #expect(found(in: "contraseña de").isEmpty)
        #expect(found(in: "contraseña es ").isEmpty)
    }

    /// "Восстановление пароля: support@…" is about an email address.
    @Test func emailAddressIsNotAPassword() {
        for email in ["ayuda@correo-falso.com", "support@fake.invalid"] {
            for text in ["Recuperar contraseña: \(email)", "Восстановление пароля: \(email).", "contraseña: **\(email)**",
                         "contraseña:\n\(email)", "пароль \(email)", "mi password es \(email)!"] {
                #expect(found(in: text).isEmpty, "false alarm in: \(text)")
            }
        }
        let text = "Recuperar contraseña: ayuda@correo-falso.com"
        let chat = Conversation(id: "c1", title: "Fake chat", createdAt: nil, updatedAt: nil,
                                messages: [Message(id: "m1", role: .user, text: text, createdAt: nil)])
        #expect(Scanner(detectors: AIDataOwnershipCore.defaultDetectors).scan([chat]).map(\.kind) == [.email])

        for value in ["Kot@Fake91", "Kot#1@correo-falso.com", "ana@correo-falso.com:Gato#91x", "ana@Gato#91.falso", "@Gato.falso"] {
            #expect(found(in: "пароль: \(value)") == [value])
        }
        #expect(found(in: "password: ayuda@correo-falso.com") == ["ayuda@correo-falso.com"])   // English: no change
    }

    /// The kinds that all detectors together report in `text`.
    private func kinds(in text: String) -> [FindingKind] {
        let chat = Conversation(id: "c1", title: "Fake chat", createdAt: nil, updatedAt: nil,
                                messages: [Message(id: "m1", role: .user, text: text, createdAt: nil)])
        return Scanner(detectors: AIDataOwnershipCore.defaultDetectors).scan([chat]).map(\.kind)
    }

    /// "Восстановление пароля: 202-555-0143" is about a phone number.
    @Test(arguments: [
        "Recuperar contraseña: +442079460958", "Восстановление пароля: 202-555-0143", "Contraseña:\n202-555-0143",
        "contraseña: (202)555-0143", "contraseña: +7(495)123-45-67", "contraseña: \"202 555 0143\"", "contraseña: +442079 460958",
        "contraseña: **+442079460958**", "пароль: 202-555-0143!", "contraseña +442079460958", "mi password es +442079460958.",
        "contraseña de Netflix: 1-202-555-0143",
        // Only a phone because of the context word before it.
        "contraseña de WhatsApp: 2025550143", "пароль от WhatsApp 2025550143", "пароль от WhatsApp: 2025550143",
        "My phone, contraseña: 2025550143",
    ])
    func phoneNumberIsNotAPassword(text: String) {
        #expect(found(in: text).isEmpty, "false alarm in: \(text)")
        #expect(kinds(in: text) == [.phone], "\(text)")
    }

    /// The right number is checked when the message has many.
    @Test func severalPhoneNumbersInOneMessage() {
        let numbers = (10..<20).map { "202-555-01\($0)" }
        let text = numbers.map { "contraseña: \($0)\nпароль: Kot!Fake91\n" }.joined()
        #expect(found(in: text) == numbers.map { _ in "Kot!Fake91" })
        #expect(kinds(in: text).filter { $0 == .phone }.count == numbers.count)
    }

    /// Links to an email address or a phone number keep their own kind.
    @Test(arguments: [
        ("mailto:ayuda@correo-falso.com", [.email]),
        ("[ayuda@correo-falso.com](mailto:ayuda@correo-falso.com)", [.email, .email]),
        ("tel:+442079460958", [.phone]),
        ("[+442079460958](tel:+442079460958)", [.phone, .phone]),
        ("**[Ayuda](mailto:ayuda@correo-falso.com)**.", [.email]),
        ("MAILTO:ayuda@correo-falso.com?subject=Clave#1", [.email]),
        ("tel:84951234567", [.phone]),        // since #113
        ("mailto:support@fake.invalid", []),   // a placeholder domain: no finding at all
    ] as [(String, [FindingKind])])
    func contactLinkIsNotAPassword(link: String, expected: [FindingKind]) {
        for start in ["Recuperar contraseña:", "Восстановление пароля:", "mi password es"] {
            let text = "\(start) \(link)"
            #expect(found(in: text).isEmpty, "false alarm in: \(text)")
            #expect(kinds(in: text) == expected, "\(text)")
        }
    }

    @Test func passwordNextToALinkIsStillFound() {
        for value in ["[Kot!Fake91](mailto:ana@correo-falso.com", "mailto:Kot#Fake91", "tel:Kot#Fake91",
                      "[ana@correo-falso.com](Kot#Fake91", "Kot#91,mailto:ana@correo-falso.com"] {
            #expect(found(in: "пароль: \(value)") == [value])
        }
    }

    @Test(arguments: [
        "Пароль: DE89370400440532013000", "Contraseña: DE89370400440532013000", "Пароль: **DE89370400440532013000**.",
        "contraseña del banco: GB82WEST12345698765432", "Пароль: DE89 3704 0044 0532 0130 00",
    ])
    func ibanIsNotAPassword(text: String) {
        #expect(found(in: text).isEmpty, "false alarm in: \(text)")
        #expect(kinds(in: text) == [.iban], "\(text)")
    }

    @Test func almostAnIBANIsStillFound() {
        for value in ["DE89370400440532013001", "DE89370400440532013000#Kot"] {       // wrong checksum; more text
            #expect(found(in: "пароль: \(value)") == [value])
        }
        #expect(found(in: "password: DE89370400440532013000") == ["DE89370400440532013000"])   // English: no change
    }

    /// The Russian phone form that starts with 8 is never a password. Some of
    /// these are phone findings (#113), the others need a phone word for that.
    @Test func russianPhoneNumberWithEightIsNotAPassword() {
        for number in ["8-495-123-45-67", "8(495)123-45-67", "8-(495)-123-45-67", "8.800.123.45.67", "8-916-1234567",
                       "8(495)123 45 67", "\"8 495 123-45-67\"", "**8-495-123-45-67**", "8-495-123-45-67!"] {
            for start in ["Восстановление пароля:", "contraseña:", "пароль"] {
                let text = "\(start) \(number)"
                #expect(found(in: text).isEmpty && kinds(in: text).allSatisfy { $0 == .phone }, "\(text)")
            }
        }
        for value in ["8-495-123-45-67#Kot", "8-495-123-45-678", "8-495-123-45-6", "8-195-123-45-67", "9-495-123-45-67",
                      "84951234567", "Kot8-495-123-45-67"] {
            #expect(found(in: "пароль: \(value)") == [value])
        }
        #expect(found(in: "пароль: 8(495)123 45 678") == ["8(495)123"])              // one digit too many
        #expect(found(in: "password: 8-495-123-45-67") == ["8-495-123-45-67"])       // English: no change
    }

    /// The same idea as "your_password" in English.
    @Test func ownPlaceholdersAreIgnored() {
        for owner in ["tu", "su", "ваш", "твой"] {
            for word in ["contraseña", "contrasena", "clave", "пароль", "password"] {
                for text in ["contraseña: \(owner)_\(word)", "Пароль: **\(owner)_\(word)**.", "mi password es \(owner)_\(word)!"] {
                    #expect(found(in: text).isEmpty, "false alarm in: \(text)")
                    #expect(found(in: text.uppercased().decomposedStringWithCanonicalMapping).isEmpty, "capitals: \(text)")
                }
            }
        }
        for value in ["Luna_7788", "tu_contraseña#91", "tu_gato_falso"] {
            #expect(found(in: "contraseña: \(value)") == [value])
        }
    }

    /// Only a value that the phone detector reports is skipped.
    @Test func almostAPhoneNumberIsStillFound() {
        for (text, value) in [
            ("contraseña 48291037", "48291037"), ("contraseña: 2025550143", "2025550143"),
            ("пароль: +442079460958Kot", "+442079460958Kot"), ("пароль: Kot+442079460958", "Kot+442079460958"),
            ("пароль: 202-555-0143#Kot", "202-555-0143#Kot"),
            ("пароль: Kot:202-555-0143", "Kot:202-555-0143"),
            ("contraseña=202-555-0143", "202-555-0143"),                    // not a phone after "="
            ("contraseña de Casa5:(202)555-0143", "202)555-0143"),          // nor after "5:"
            ("contraseña: +442079460958 20301", "+442079460958"),           // too many digits for a phone
        ] {
            #expect(found(in: text) == [value], "\(text)")
            #expect(kinds(in: text) == [.password], "\(text)")
        }
        #expect(kinds(in: "пароль: Kot!Fake91 202-555-0143").sorted { $0.rawValue < $1.rawValue } == [.password, .phone])
        #expect(found(in: "password: 202-555-0143") == ["202-555-0143"])     // English: no change
    }

    /// Bold marks are not the symbol that makes a word a password.
    @Test func boldMarksAreNotASymbol() {
        for text in ["La contraseña es **incorrecta**", "Пароль: **неверный**", "Пароль: **неверный**.", "Пароль: **неверный!**",
                     "Пароль: __неверный__", "Пароль: ***неверный***", "Contraseña: **bastante débil**", "Contraseña:\n**incorrecta**",
                     "la contraseña es **SHA256**", "Пароль: **15.01.2030**", "contraseñas **1Password**",
                     "Пароль: *неверный*", "Пароль: _неверный_", "la contraseña es *SHA256*"] {
            #expect(found(in: text).isEmpty, "false alarm in: \(text)")
        }
        for value in ["**Kot!Fake91**", "**Gato2030**", "**Gato**Falso", "**GatoFalso", "GatoFalso**", "****Gato****", "*Gato2030*",
                      "*Gato#2030*", "*Gato*Falso", "*GatoFalso", "_Gato_Falso_1"] {
            #expect(found(in: "пароль: \(value)") == [value])
        }
        #expect(found(in: "password: **incorrect**") == ["**incorrect**"])                     // English: no change
    }

    /// Only the bold text inside the value counts, not the words after it.
    @Test(arguments: [
        "Пароль: **минимум 8 символов**", "Contraseña: **debe tener 8 caracteres**", "Contraseña: **mínimo 8** caracteres",
        "Пароль: __минимум 8 символов__", "La contraseña es ***mínimo 8 letras***", "la contraseña es **SHA256 con sal**",
        "Пароль: **минимум: 8 символов!**",
        "Пароль: *минимум 8 символов*", "Contraseña: *mínimo 8 caracteres*", "Contraseña: _mínimo 8 caracteres_",
    ])
    func boldSentenceIsNotAPassword(text: String) {
        #expect(found(in: text).isEmpty, "false alarm in: \(text)")
    }

    @Test func boldPasswordBeforeOtherWordsIsFound() {
        #expect(found(in: "Пароль: **Kot!Fake91**") == ["**Kot!Fake91**"])
        #expect(found(in: "Пароль: **Kot!Fake91 для почты**") == ["**Kot!Fake91"])
        #expect(found(in: "Contraseña: *Gato#2030*") == ["*Gato#2030*"])
        #expect(found(in: "Пароль: *Kot!Fake91 для почты*") == ["*Kot!Fake91"])
        #expect(found(in: "mi contraseña es Gato#2030") == ["Gato#2030"])
    }

    // MARK: Together with the English forms

    /// "DB_PASSWORD" is the name of the next value, not a password.
    @Test func keyIsNotAValue() {
        for text in ["contraseña: DB_PASSWORD = River#22", "contraseña: DB_PASSWORD= River#22", "contraseña: DB_PASSWORD =River#22",
                     "contraseña: DB_PASSWORD: River#22", "пароль: app.password = River#22", "пароль это $DB-PASSWORD = River#22",
                     "contraseña: \"DB_PASSWORD\" = \"River#22\"", "contraseña: {\"password\": \"River#22\"}",
                     "contraseña: DB_CONTRASEÑA = River#22", "contraseña: DB_CONTRASEÑA=River#22", "пароль: DB_ПАРОЛЬ： River#22"] {
            #expect(found(in: text) == ["River#22"], "\(text)")
        }
        // The key is not reported either when its value is code or a placeholder.
        for text in ["contraseña: DB_PASSWORD = os.environ[\"X\"]", "contraseña: DB_PASSWORD=<password>", "contraseña: DB_PASSWORD ="] {
            #expect(found(in: text).isEmpty, "false alarm in: \(text)")
        }
        // Not a key: no ":" or "=" after it, or more than a name before it.
        for value in ["Gato_pass", "Gato#pass", "password#2030", "Password2030"] {
            #expect(found(in: "contraseña: \(value) gracias") == [value], "\(value)")
        }
        #expect(found(in: "contraseña: Password2030 = Netflix") == ["Password2030"])
        #expect(found(in: "contraseña: Pass-2030 = Netflix") == ["Pass-2030"])
        #expect(found(in: "contraseña: Gato#91x,password: River#22") == ["Gato#91x,password", "River#22"])
    }

    /// What the English forms find is never replaced or cut.
    @Test(arguments: [
        ("contraseña: DB_PASSWORD=\"River 22 falso\"", ["River 22 falso"]),
        ("пароль это PASSWORD='Kot 91 fake'", ["Kot 91 fake"]),
        ("La contraseña es password:River#22", ["River#22"]),
        ("Пароль:\nDB_PASSWORD=River#22", ["River#22"]),
        ("contraseña: Gato#91x password: River#22, пароль: Kot!Fake91", ["Gato#91x", "River#22", "Kot!Fake91"]),
    ])
    func englishFindingsStay(text: String, values: [String]) {
        #expect(found(in: text) == values, "\(text)")
    }

    // MARK: Output

    @Test func valueIsMaskedInFindingsAndTitles() throws {
        let text = "Hi! La contraseña es Gato#Falso91, пароль: Kot!Fake91"
        let chat = Conversation(id: "c1", title: "Fake chat", createdAt: nil, updatedAt: nil,
                                messages: [Message(id: "m1", role: .user, text: text, createdAt: nil)])
        let findings = Scanner(detectors: AIDataOwnershipCore.defaultDetectors).scan([chat])
        #expect(findings.map(\.kind) == [.password, .password])
        #expect(findings.allSatisfy { $0.maskedValue == "********" })
        let json = String(decoding: try JSONEncoder().encode(ScanReport(conversations: [chat], findings: findings)),
                          as: UTF8.self)
        for piece in ["Gato", "Falso91", "Kot", "Fake91"] { #expect(!json.contains(piece)) }
        #expect(Masker.maskTitle("Пароль от wifi: DomTest2030", detectors: []) == "Пароль от wifi: ********")
    }

    // MARK: Speed

    /// `systemUptime` never jumps, unlike the date and time of the machine.
    private func time(_ text: String) -> Double {
        let start = ProcessInfo.processInfo.systemUptime
        _ = detector.detect(in: text)
        return ProcessInfo.processInfo.systemUptime - start
    }

    /// The best times for both texts. They take turns, because all tests run at
    /// the same time and a busy machine can slow down any single try. It stops
    /// early when the times are fine; slow (quadratic) code never gets there.
    private func bestTimes(small: String, large: String) -> (small: Double, large: Double) {
        var best = (small: Double.infinity, large: Double.infinity)
        for _ in 0..<10 {
            best.small = min(best.small, max(time(small), 0.002))
            best.large = min(best.large, time(large))
            if best.large < best.small * 8 { break }
        }
        return best
    }

    /// Texts that repeat many password words, and the values found per repeat.
    static let speedChunks: [(chunk: String, values: Int)] = [
        // Ordinary Russian and Spanish sentences with one fake password each.
        ("Я забыл пароль от почты и сменил пароль на новый. Пароль должен быть длинным. Пароль: Kot!Fake91\n", 1),
        ("Olvidé la contraseña de mi cuenta de correo. La clave del wifi es larga. Contraseña: Gato#Falso91\n", 1),
        // Spanish and English words with the same value.
        ("contraseña: DB_PASSWORD=River#22\n", 1),
        ("contraseña: DB_PASSWORD = River#22\n", 1),
        ("Пароль: 202-555-0143\n", 0), ("Пароль: **минимум 8 символов**\n", 0),
        ("Пароль: DE89370400440532013000\n", 0), ("пароль от WhatsApp: 2025550143\n", 0), ("Пароль: 8-495-123-45-67\n", 0),
        ("contraseña: [ayuda@correo-falso.com](mailto:ayuda@correo-falso.com)\n", 0), ("Пароль: *минимум 8 символов*\n", 0),
        ("contraseña: " + String(repeating: "[](", count: 60) + "\n", 0),
        // Several password words that read the same long run of spaces.
        ("contraseña de contraseña de contraseña: DB_PASSWORD" + String(repeating: " ", count: 2_000) + "\n", 1),
        // Password words glued together or following each other.
        ("пароль:", 0), ("contraseña de ", 0), ("пароль от сети ", 0), ("contraseña \"", 0), ("пароль <", 0),
        // Long runs of spaces and letters.
        ("пароль от" + String(repeating: " ", count: 2_000) + "\n", 0),
        ("contraseña: " + String(repeating: "a", count: 2_000) + "\n", 0),
    ]

    @Test(arguments: speedChunks.indices)
    func runTimeGrowsLinearly(index: Int) {
        // 4x more input should take about 4x longer; quadratic code ~16x.
        let (chunk, values) = Self.speedChunks[index]
        let count = max(1, 100_000 / chunk.utf8.count)
        let smallText = String(repeating: chunk, count: count)
        let largeText = String(repeating: chunk, count: count * 4)
        let (small, large) = bestTimes(small: smallText, large: largeText)
        #expect(large < small * 8, "100 KB: \(small) s, 400 KB: \(large) s")
        if values > 0 { #expect(found(in: largeText).count == count * 4 * values) }
    }

    @Test(arguments: ["пароль", "contraseña de", "пароль это", "contraseña:", "clave"])
    func longSpaceRunGrowsLinearly(word: String) {
        let smallText = word + String(repeating: " ", count: 50_000) + "\n"
        let largeText = word + String(repeating: " ", count: 200_000) + "\n"
        #expect(found(in: largeText).isEmpty)
        let (small, large) = bestTimes(small: smallText, large: largeText)
        #expect(large < small * 8, "50,000 spaces: \(small) s, 200,000 spaces: \(large) s")
    }
}
