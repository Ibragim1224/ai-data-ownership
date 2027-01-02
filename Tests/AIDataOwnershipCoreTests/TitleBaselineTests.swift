import Foundation
import Testing
@testable import AIDataOwnershipCore

/// Tests for issue #33: chat titles are masked with every red detector,
/// even in a core-only scan where the caller passes no title detectors.
/// All values are fake. Key-shaped values are built from pieces so this file
/// never contains a complete key-looking token.
@Suite("Title baseline: every red detector")
struct TitleBaselineTests {

    // MARK: Helpers

    // Built step by step with explicit types so the compiler stays fast.
    static let fakeAPIKey: String = "sk-ant-" + "FAKE" + String(repeating: "0", count: 36)
    static let fakeKeyBeginLine: String = "-----BEGIN" + " PRIVATE KEY-----"

    private func chat(_ id: String, title: String) -> Conversation {
        Conversation(id: id, title: title, createdAt: nil, updatedAt: nil, messages: [
            Message(id: "m0", role: .user, text: "fake text", createdAt: nil),
        ])
    }

    private func finding(_ chat: String) -> Finding {
        Finding(kind: .ssn, severity: .danger, conversationId: chat, messageId: "m0", role: .user,
                maskedValue: "***-**-6789", range: "x".startIndex..<"x".endIndex)
    }

    /// The title as it appears in a report built with NO title detectors,
    /// so only the core baseline can mask it.
    private func reportTitle(_ title: String) -> String? {
        let report = ScanReport(conversations: [chat("c1", title: title)], findings: [finding("c1")], titleDetectors: [])
        #expect(report.findings.first?.conversationTitle == report.topRedConversations.first?.title)
        return report.findings.first?.conversationTitle
    }

    private static func typeNames(_ detectors: [any Detector]) -> [String] {
        detectors.map { String(describing: type(of: $0)) }.sorted()
    }

    // MARK: The lists can't drift apart

    @Test func baselineHasEveryRedDetector() {
        // The app's DetectorRegistry.all is AIDataOwnershipCore.defaultDetectors,
        // so this also covers the app (see ExportImportKitTests for the app-side check).
        #expect(Self.typeNames(Masker.titleBaselineDetectors) == Self.typeNames(AIDataOwnershipCore.defaultDetectors))
        #expect(Self.typeNames(Masker.titleBaselineDetectors).contains("EmailDetector"))
        #expect(Self.typeNames(Masker.titleBaselineDetectors).contains("PhoneNumberDetector"))
    }

    @Test func baselineSSNDoesNotNeedAContextWord() {
        let ssn = Masker.titleBaselineDetectors.compactMap { $0 as? SSNDetector }
        #expect(ssn.count == 1)
        #expect(ssn.first?.detect(in: "123-45-6789").count == 1)
    }

    // MARK: Each kind is masked in a title (core-only, no title detectors)

    static let maskedTitles: [(String, String)] = [
        // (title, expected title in the report)
        ("my key " + fakeAPIKey, "my key sk-...0000"),                                    // API key
        ("help " + fakeKeyBeginLine, "help ********"),                                    // private key
        ("wifi password: Fake-Pass-9", "wifi password: ********"),                       // password
        ("Fake IBAN DE89 3704 0044 0532 0130 00", "Fake IBAN ****3000"),                  // IBAN, spaced
        ("GB82WEST12345698765432", "****5432"),                                          // IBAN, compact, whole title
        ("routing 021000021 question", "routing ****0021 question"),                     // routing number
        ("account number 000123456789", "account number ****6789"),                      // bank account
        ("passport A12345678 renewal", "passport ****5678 renewal"),                     // passport
        ("SSN 123-45-6789", "SSN ***-**-6789"),                                          // still works
        ("card 4111 1111 1111 1111", "card **** **** **** 1111"),                        // still works
    ]

    @Test(arguments: maskedTitles)
    func everyKindIsMaskedInATitle(title: String, expected: String) {
        #expect(reportTitle(title) == expected)
        #expect(Masker.maskTitle(title, detectors: []) == expected)
    }

    @Test func severalKindsInOneTitle() {
        let title = "IBAN DE89 3704 0044 0532 0130 00 and key " + Self.fakeAPIKey
        #expect(reportTitle(title) == "IBAN ****3000 and key sk-...0000")
    }

    // MARK: Ordinary titles stay the same

    static let ordinaryTitles: [String] = [
        "",
        "Plan my trip to Rome",
        "Passport renewal checklist",
        "Routing table for my home network",
        "Open a savings account",
        "The password is incorrect",
        "Compass: north or south?",
        "Bake 500 g bread in 2026",
        "SKU AB12 size 10",
    ]

    @Test(arguments: ordinaryTitles)
    func ordinaryTitlesAreUnchanged(title: String) {
        #expect(reportTitle(title) == title)
    }

    // MARK: Message text keeps its rules

    @Test func messageTextStillNeedsTheSSNContextWord() {
        // Titles mask "123-45-6789" alone; messages still need "SSN" nearby.
        let message = Message(id: "m0", role: .user, text: "order 123-45-6789", createdAt: nil)
        let conversation = Conversation(id: "c1", title: "x", createdAt: nil, updatedAt: nil, messages: [message])
        #expect(Scanner(detectors: AIDataOwnershipCore.redDetectors).scan([conversation]).isEmpty)
    }

    // MARK: End to end, core only

    @Test func coreOnlyScanMasksSecretAndIBANInTitle() throws {
        // The scan uses only the SSN detector; the title still gets the full baseline.
        let title = "Fake IBAN DE89 3704 0044 0532 0130 00 key " + Self.fakeAPIKey
        let json = """
        [{"id": "c1", "title": "\(title)", "create_time": 1768435200,
          "current_node": "u1",
          "mapping": {
            "root": {"id": "root", "message": null, "parent": null, "children": ["u1"]},
            "u1": {"id": "u1", "parent": "root", "children": [], "message": {
              "id": "u1", "author": {"role": "user"}, "create_time": 1768435200,
              "content": {"content_type": "text", "parts": ["Fake: my ssn is 123-45-6789"]}}}
          }}]
        """
        let report = try AIDataOwnershipCore.scanChatGPTExport(data: Data(json.utf8), detectors: [SSNDetector()])
        let masked = try #require(report.findings.first?.conversationTitle)
        #expect(masked == "Fake IBAN ****3000 key sk-...0000")
        #expect(report.topRedConversations.first?.title == masked)

        let reportJSON = String(decoding: try JSONEncoder().encode(report), as: UTF8.self)
        for secret in ["DE89 3704 0044 0532 0130 00", Self.fakeAPIKey] {
            #expect(!reportJSON.contains(secret), "report JSON leaked a value")
        }
    }

    // MARK: Long titles

    /// Best of 3 runs, in seconds (macOS runners are slow, so the limit is loose).
    private func fastestRun(_ work: () -> Void) -> Double {
        let clock = ContinuousClock()
        return (0..<3).map { _ in
            let d = clock.measure(work)
            return Double(d.components.seconds) + Double(d.components.attoseconds) / 1e18
        }.min() ?? 0
    }

    static let longTitles: [String] = [
        // Plain words with one fake IBAN in the middle.
        String(repeating: "Plan my trip to Rome ", count: 500) + "DE89 3704 0044 0532 0130 00"
            + String(repeating: " Plan my trip to Rome", count: 500),
        // Many IBAN-looking starts that all fail the checks.
        String(repeating: "DE89 3704 ", count: 2_000),
        // Many context words next to numbers.
        String(repeating: "passport routing ", count: 1_200),
    ]

    // Passes the index, not the title, so the test log stays short.
    @Test(arguments: longTitles.indices)
    func longTitleStaysFast(index: Int) {
        let title = Self.longTitles[index]
        #expect(title.count >= 20_000)
        var masked = ""
        let seconds = fastestRun { masked = Masker.maskTitle(title, detectors: []) }
        #expect(seconds < 5)
        #expect(!masked.contains("DE89 3704 0044 0532 0130 00"))
    }

    // MARK: Cut titles

    /// Gemini has no titles, so the first line is one, cut to 80 characters.
    /// The piece of a value before the "…" was shown: up to 15 digits of a card.
    @Test(arguments: [
        "card 4111 1111 1111 1111", "my ssn is 123-45-6789", "IBAN GB82 WEST 1234 5698 7654 32",
        "password: Tr0ub4dor&3xq", "my key " + fakeAPIKey, "write to sam.fake@fakemail-demo.com",
    ])
    func aValueCutInTheTitle(text: String) throws {
        let value = text.split(separator: " ", maxSplits: text.hasPrefix("my ssn") ? 3 : text.hasPrefix("my key") || text.hasPrefix("write") ? 2 : 1).last!
        for shown in 1...(value.count - 1) {
            // The cut comes after `shown` characters of the value.
            let filler = "soup".padding(toLength: 79 - (text.count - value.count) - shown, withPad: "o", startingAt: 0) + " "
            let prompt = filler + text + " please"
            let record: [String: Any] = ["header": "Gemini Apps", "title": "Prompted " + prompt, "time": "2026-01-05T10:00:00.000Z", "products": ["Gemini Apps"]]
            let conversations = try GeminiExportParser.parse(data: JSONSerialization.data(withJSONObject: [record])).conversations
            #expect(conversations[0].title == prompt.prefix(80) + "…")
            let report = ScanReport(conversations: conversations, findings: Scanner(detectors: AIDataOwnershipCore.defaultDetectors).scan(conversations))
            let title = try #require(report.findings.first?.conversationTitle)
            #expect(title.hasSuffix("…") || title.hasSuffix("********"), "\(shown): \(title)")
            #expect((shown < 4 || title.trimmingCharacters(in: ["…"]).hasSuffix("********")) && title.contains("soup"), "\(shown): \(title)")
            if shown >= 4 { #expect(!title.contains(value.prefix(4)), "\(shown): \(title)") }
        }
    }

    /// The title as it appears when `values` were found in the messages.
    private func title(_ title: String, _ values: [(FindingKind, String)]) -> String {
        Masker.maskTitle(title, detectors: [], knownValues: KnownValueDetector(
            values.map { KnownValue(kind: $0, range: $1.startIndex..<$1.endIndex, in: $1)! }, allowsJoinedDigits: true))
    }

    @Test func whichTitlesAreCut() {
        // The same card, written in two ways.
        let cards: [(FindingKind, String)] = [(.creditCard, "4111-1111-1111-1111"), (.creditCard, "4111 1111 1111 1111")]
        #expect(title("card 4111 1111 1…", cards) == "card ********…")
        #expect(title("card 4111-1111-1…", cards) == "card ********…")
        #expect(title("🍲 4111…", cards) == "🍲 ********…")
        #expect(title("card 4111 1111 1111 1111…", cards) == "card **** **** **** 1111…")
        for other in ["Plans for 2026…", "card 411…", "4111 reasons to cook…", "card 4111 1111 1", "card A4111 1111 1…", "card 94111 1111 1…", "…", "", "Суп 🍲…"] {
            #expect(title(other, cards) == other)
        }
        #expect(title("card 4111 1111 1…", []) == "card 4111 1111 1…")
    }

    /// A short word is no secret, and a value that the detectors know stays hidden as a whole.
    @Test func cutTitlesNeverShowMore() {
        #expect(title("A poem for my sister anna…", [(.email, "anna@fakemail-demo.com")]) == "A poem for my sister anna…")
        #expect(title("A poem for anna@fa…", [(.email, "anna@fakemail-demo.com")]) == "A poem for ********…")
        #expect(title("I live in Barcelona…", [(.password, "lona2024!")]) == "I live in Barcelona…")
        #expect(title("Login sunshineRi…", [(.password, "sunshineRiver22")]) == "Login ********…")
        #expect(title("River22x is my wifi password…", [(.password, "password2024")]) == "******** is my wifi ********…")
        #expect(title("password: MyRiver22x…", [(.password, "River22x")]) == "password: ********")
        #expect(title("IBAN DE89370400440532013000…", [(.bankAccount, "0532013000")]).hasSuffix("3000…"))
        #expect(title("Meeting with maria.anna@fakemail-demo.com…", [(.email, "anna@fakemail-demo.com")]) == "Meeting with ***@fakemail-demo.com…")
        // The longest value counts when one begins inside the other.
        #expect(title("is it Kot-River22-Zebr…", [(.password, "Kot-River22-Zebra"), (.password, "River22-Zebra")]) == "is it ********…")
    }

    @Test func manyCutTitlesAreFast() {
        let texts = (0..<5_000).map { "sk-fake-\($0 * 7_919)-Zebra" }
        let known = KnownValueDetector(texts.map { KnownValue(kind: .password, range: $0.startIndex..<$0.endIndex, in: $0)! }, allowsJoinedDigits: true)
        let long = String(repeating: "sk-fake-", count: 20_000)
        let time = ContinuousClock().measure {
            for text in texts { #expect(known.cutValue(in: long + text.dropLast(3) + "…") != nil) }
        }
        #expect(time < .seconds(20))
    }
}
