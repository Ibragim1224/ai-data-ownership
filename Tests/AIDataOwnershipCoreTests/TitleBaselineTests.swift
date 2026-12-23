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
}
