import Testing
@testable import AIDataOwnershipCore

// Checks that every merged detector is switched on in the default list, so
// the report and the app actually look for every kind of data.
// All values are fake. Key-shaped values are built from pieces so this file
// never contains a complete key-looking token.

@Suite("Default red detectors")
struct RedDetectorsTests {

    @Test func listContainsEveryDetectorOnce() {
        let names = AIDataOwnershipCore.redDetectors.map { String(describing: type(of: $0)) }
        #expect(names.sorted() == [
            "APIKeyDetector", "BankAccountDetector", "CreditCardDetector", "IBANDetector",
            "NamedAPIKeyDetector", "PassportDetector", "PasswordDetector", "PrivateKeyDetector", "RoutingNumberDetector",
            "SSNDetector",
        ])
        #expect(names.last == "NamedAPIKeyDetector", "of two equal values the first one is kept, and a password shows less")
    }

    // Built step by step with explicit types so the compiler stays fast.
    static let fakeAPIKey: String = "sk-ant-" + "FAKE" + String(repeating: "0", count: 36)
    static let fakePrivateKey: String = "-----BEGIN" + " PRIVATE KEY-----\nFAKE\n" + "-----END" + " PRIVATE KEY-----"

    /// One fake user message per kind, scanned with the default list.
    static let samples: [(String, FindingKind)] = [
        ("my ssn is 123-45-6789", .ssn),
        ("card 4111 1111 1111 1111", .creditCard),
        ("key " + fakeAPIKey, .apiKey),
        ("api_key: " + "888ca15d83733f8d" + "3cdee5f59b82e69c", .apiKey),
        (fakePrivateKey, .privateKey),
        ("my password is FakePass1", .password),
        ("IBAN DE89 3704 0044 0532 0130 00", .iban),
        ("routing number 021000021", .bankAccount),
        ("account number 000123456789", .bankAccount),
        ("passport A12345678", .passport),
    ]

    @Test(arguments: samples)
    func defaultListFindsEveryKind(text: String, kind: FindingKind) {
        let message = Message(id: "m1", role: .user, text: text, createdAt: nil)
        let chat = Conversation(id: "c1", title: "Fake", createdAt: nil, updatedAt: nil, messages: [message])
        let findings = Scanner(detectors: AIDataOwnershipCore.redDetectors).scan([chat])
        #expect(findings.map(\.kind) == [kind])
    }

    @Test func cleanMessageHasNoFindings() {
        let message = Message(id: "m1", role: .user, text: "How do I bake bread? Use 500 g flour.", createdAt: nil)
        let chat = Conversation(id: "c1", title: "Fake recipes", createdAt: nil, updatedAt: nil, messages: [message])
        #expect(Scanner(detectors: AIDataOwnershipCore.redDetectors).scan([chat]).isEmpty)
    }
}
