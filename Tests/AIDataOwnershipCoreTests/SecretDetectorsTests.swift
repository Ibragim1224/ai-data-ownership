import Testing
@testable import AIDataOwnershipCore

// Every value below is OBVIOUSLY FAKE. Key-shaped values are built from two
// pieces ("prefix" + "FAKE…") so this file never contains a complete
// key-looking token that a secret scanner could flag.

/// Builds a fake key: prefix + "FAKE" + filler up to `length` characters after the prefix.
private func fakeKey(_ prefix: String, length: Int, filler: Character = "0") -> String {
    prefix + "FAKE" + String(repeating: filler, count: max(0, length - 4))
}

private func found(_ detector: some Detector, in text: String) -> [String] {
    detector.detect(in: text).map { String(text[$0.range]) }
}

// MARK: - API keys

@Suite("API key detector")
struct APIKeyDetectorTests {
    let detector = APIKeyDetector()

    static let positives: [String] = [
        fakeKey("sk-", length: 40),                  // OpenAI
        fakeKey("sk-proj-", length: 40),             // OpenAI project key
        fakeKey("sk-ant-", length: 40),              // Anthropic
        "sk-test-FAKE" + "0000000000000000",         // style from the issue
        fakeKey("ghp_", length: 36),                 // GitHub
        fakeKey("gho_", length: 36),
        fakeKey("github_pat_", length: 40),
        fakeKey("xoxb-", length: 20),                // Slack bot token
        fakeKey("xoxp-", length: 20),                // Slack user token
        "AKIA" + "FAKE000000000000",                 // AWS (AKIA + 16)
        fakeKey("AIza", length: 35),                 // Google (AIza + 35)
        fakeKey("sk_live_", length: 24),             // Stripe secret key
        fakeKey("rk_live_", length: 24),             // Stripe restricted key
    ]

    @Test(arguments: positives)
    func findsKey(key: String) {
        #expect(found(detector, in: "my key is \(key) ok") == [key])
        #expect(found(detector, in: "KEY=\"\(key)\"") == [key])          // in quotes
    }

    @Test(arguments: [
        "sk-short",                                   // too short
        fakeKey("ghp_", length: 20),                  // GitHub token too short
        fakeKey("xoxz-", length: 20),                 // not a Slack prefix
        "AKIA" + "fake000000000000",                  // AWS IDs are uppercase
        "AKIA" + "FAKE0000",                          // AWS too short
        fakeKey("AIza", length: 20),                  // Google too short
        fakeKey("sk_test_", length: 24),              // Stripe TEST key is not a live secret
        "task-" + "FAKE00000000000000000000000",      // "sk-" inside another word
        "my" + fakeKey("ghp_", length: 36),           // prefix glued to a word
        "I asked about AKIA keys and AIza keys",      // just the prefixes
    ])
    func ignoresNonKey(text: String) {
        #expect(found(detector, in: text).isEmpty)
    }

    @Test func masksFirstThreeAndLastFour() {
        let key = fakeKey("sk-ant-", length: 40, filler: "9") + "WXYZ"
        let findings = scan("here: " + key, with: detector)
        #expect(findings.map(\.maskedValue) == ["sk-...WXYZ"])
        #expect(findings.first?.kind == .apiKey)
    }
}

// MARK: - Private keys

@Suite("Private key detector")
struct PrivateKeyDetectorTests {
    let detector = PrivateKeyDetector()

    // Pieces joined at runtime so no full key block appears in the source.
    static let begin = "-----BEGIN"
    static let end = "-----END"

    @Test(arguments: ["", "RSA ", "EC ", "OPENSSH ", "ENCRYPTED "])
    func findsWholeBlock(type: String) {
        let block = "\(Self.begin) \(type)PRIVATE KEY-----\nFAKEFAKEFAKE\nNOTAREALKEY=\n\(Self.end) \(type)PRIVATE KEY-----"
        #expect(found(detector, in: "here is my key:\n\(block)\nthanks") == [block])
    }

    @Test func findsHeaderWhenBlockIsCutOff() {
        let text = "\(Self.begin) RSA PRIVATE KEY-----\nFAKEFAKE (rest not pasted)"
        #expect(found(detector, in: text) == ["\(Self.begin) RSA PRIVATE KEY-----"])
    }

    @Test(arguments: [
        "\(begin) PUBLIC KEY-----\nFAKE\n\(end) PUBLIC KEY-----",  // public keys are not secret
        "\(begin) CERTIFICATE-----",                                 // certificates are public
        "what is a private key?",                                    // just talking about it
    ])
    func ignoresNonPrivateKey(text: String) {
        #expect(found(detector, in: text).isEmpty)
    }

    @Test func isFullyMasked() {
        let block = "\(Self.begin) PRIVATE KEY-----\nFAKE\n\(Self.end) PRIVATE KEY-----"
        let findings = scan(block, with: detector)
        #expect(findings.map(\.maskedValue) == ["********"])
        #expect(findings.first?.kind == .privateKey)
    }
}

// MARK: - Passwords

@Suite("Password detector")
struct PasswordDetectorTests {
    let detector = PasswordDetector()

    @Test(arguments: [
        ("my password is FakePass1", "FakePass1"),
        ("password: fakepass", "fakepass"),
        ("Password = fake-secret", "fake-secret"),
        ("PASSWORD=Fake_Value_99", "Fake_Value_99"),
        ("passwd: notreal99", "notreal99"),
        ("pwd=fake123", "fake123"),
        ("wifi pass: fakewifi42", "fakewifi42"),
        ("the passcode is 482913", "482913"),
        ("password: \"Fake!Pass\", thanks", "Fake!Pass"),       // quotes and comma removed
        ("my password is Tr0ub4dor.", "Tr0ub4dor"),             // full stop removed
        ("password: Password123!", "Password123!"),             // weak but real-looking
    ])
    func findsPassword(text: String, expected: String) {
        #expect(found(detector, in: text) == [expected])
    }

    @Test(arguments: [
        "password: <password>",          // placeholder
        "password=****",                 // placeholder
        "password: xxxxxxxx",            // placeholder
        "password=your_password",        // placeholder
        "password: changeme",            // placeholder
        "password=password",             // placeholder
        "password: example123",          // placeholder
        "password=${DB_PASSWORD}",       // template variable
        "password: {pw}",                // template
        "password: abc",                 // too short
        "the password is incorrect",     // English, not a password
        "the password is required",      // English, not a password
        "I forgot my password yesterday", // no : = or "is"
        "compass: northwest",            // "pass" inside another word
    ])
    func ignoresNonPassword(text: String) {
        #expect(found(detector, in: text).isEmpty)
    }

    @Test func isFullyMasked() {
        let findings = scan("my password is FakePass1", with: detector)
        #expect(findings.map(\.maskedValue) == ["********"])
        #expect(findings.first?.kind == .password)
        #expect(findings.first?.severity == .danger)
    }
}

/// Runs one detector through the Scanner on a single fake user message.
private func scan(_ text: String, with detector: some Detector) -> [Finding] {
    let message = Message(id: "m1", role: .user, text: text, createdAt: nil)
    let conversation = Conversation(id: "c1", title: "Fake", createdAt: nil, updatedAt: nil, messages: [message])
    return Scanner(detectors: [detector]).scan([conversation])
}
