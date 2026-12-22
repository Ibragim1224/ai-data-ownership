import Testing
@testable import AIDataOwnershipCore

/// A fake detector for tests: reports every occurrence of a fixed word.
/// Real detectors (SSN, cards, ...) come in later issues.
struct WordDetector: Detector {
    let word: String
    let kind: FindingKind

    func detect(in text: String) -> [DetectedMatch] {
        var matches: [DetectedMatch] = []
        var searchStart = text.startIndex
        while let range = text.range(of: word, range: searchStart..<text.endIndex) {
            matches.append(DetectedMatch(kind: kind, range: range))
            searchStart = range.upperBound
        }
        return matches
    }
}

private func message(_ id: String, _ role: Role, _ text: String) -> Message {
    Message(id: id, role: role, text: text, createdAt: nil)
}

private func conversation(_ id: String, _ messages: [Message]) -> Conversation {
    Conversation(id: id, title: "Fake", createdAt: nil, updatedAt: nil, messages: messages)
}

@Suite("Detection framework")
struct ScannerTests {

    // MARK: Severity and kinds

    @Test func severityOrderAndColours() {
        #expect(Severity.safe < .caution)
        #expect(Severity.caution < .danger)
        #expect(Severity.allCases.map(\.colorName) == ["green", "yellow", "red"])
    }

    @Test func everyKindHasNameAndSeverity() {
        #expect(FindingKind.allCases.count == 10)
        for kind in FindingKind.allCases {
            #expect(!kind.displayName.isEmpty)
            // Email (#49) and phone (#50) are yellow; every other kind here is red.
            #expect(kind.severity == ([.email, .phone].contains(kind) ? .caution : .danger))
        }
    }

    // MARK: Scanning

    @Test func scansEveryMessageOfEveryConversation() {
        let text = "my ssn is 123-45-6789 ok"
        let conversations = [
            conversation("c1", [message("m1", .user, text), message("m2", .user, "nothing here")]),
            conversation("c2", [message("m3", .user, "again 123-45-6789")]),
        ]
        let scanner = Scanner(detectors: [WordDetector(word: "123-45-6789", kind: .ssn)])
        let findings = scanner.scan(conversations)

        #expect(findings.count == 2)
        #expect(findings.map(\.conversationId) == ["c1", "c2"])
        #expect(findings.map(\.messageId) == ["m1", "m3"])

        let first = findings[0]
        #expect(first.kind == .ssn)
        #expect(first.severity == .danger)
        #expect(first.role == .user)
        #expect(first.maskedValue == "***-**-6789")
        #expect(String(text[first.range]) == "123-45-6789") // range points at the match
    }

    @Test func noDetectorsMeansNoFindings() {
        let scanner = Scanner(detectors: [])
        #expect(scanner.scan([conversation("c", [message("m", .user, "secret")])]).isEmpty)
    }

    // MARK: Role filtering

    @Test func onlyUserMessagesByDefault() {
        let conversations = [conversation("c", [
            message("u", .user, "hunter2"),
            message("a", .assistant, "hunter2"),
            message("s", .system, "hunter2"),
            message("t", .tool, "hunter2"),
        ])]
        let detector = WordDetector(word: "hunter2", kind: .password)

        let userOnly = Scanner(detectors: [detector]).scan(conversations)
        #expect(userOnly.map(\.messageId) == ["u"])

        let withAssistant = Scanner(detectors: [detector], includeAssistantMessages: true).scan(conversations)
        #expect(withAssistant.map(\.messageId) == ["u", "a"])
        #expect(withAssistant.map(\.role) == [.user, .assistant])
    }

    // MARK: Deduplication

    @Test func identicalMatchesFromTwoDetectorsAreMerged() {
        let detector = WordDetector(word: "4242424242424242", kind: .creditCard)
        let scanner = Scanner(detectors: [detector, detector])
        let findings = scanner.scan([conversation("c", [message("m", .user, "card 4242424242424242")])])
        #expect(findings.count == 1)
    }

    @Test func overlappingMatchesKeepTheLongest() {
        // "12345678" (bank account) is inside "DE12345678" (IBAN). Same severity,
        // so the longer IBAN match wins.
        let scanner = Scanner(detectors: [
            WordDetector(word: "12345678", kind: .bankAccount),
            WordDetector(word: "DE12345678", kind: .iban),
        ])
        let findings = scanner.scan([conversation("c", [message("m", .user, "iban DE12345678 thanks")])])
        #expect(findings.map(\.kind) == [.iban])
    }

    @Test func nonOverlappingMatchesAreAllKeptInTextOrder() {
        let scanner = Scanner(detectors: [
            WordDetector(word: "P1234567", kind: .passport),
            WordDetector(word: "123-45-6789", kind: .ssn),
        ])
        let findings = scanner.scan([conversation("c", [message("m", .user, "ssn 123-45-6789 passport P1234567")])])
        #expect(findings.map(\.kind) == [.ssn, .passport])
    }

    // MARK: Masking

    @Test func maskingExamples() {
        #expect(Masker.mask("123-45-6789", kind: .ssn) == "***-**-6789")
        #expect(Masker.mask("4242 4242 4242 4242", kind: .creditCard) == "**** **** **** 4242")
        #expect(Masker.mask("sk-FAKEfake1234567890a1b2", kind: .apiKey) == "sk-...a1b2")
        #expect(Masker.mask("hunter2", kind: .password) == "********")
        #expect(Masker.mask("-----BEGIN PRIVATE KEY-----FAKE", kind: .privateKey) == "********")
        #expect(Masker.mask("DE89 3704 0044 0532 0130 00", kind: .iban) == "****3000")
        #expect(Masker.mask("000123456789", kind: .bankAccount) == "****6789")
        #expect(Masker.mask("X1234567", kind: .passport) == "****4567")
    }

    @Test func shortValuesAreFullyHidden() {
        #expect(Masker.mask("sk-short", kind: .apiKey) == "********")
        #expect(Masker.mask("1234", kind: .ssn) == "***-**-****")
        #expect(Masker.mask("AB123", kind: .passport) == "********")
    }

    @Test func maskNeverContainsTheFullValue() {
        let samples = ["123-45-6789", "123456789", "4242424242424242", "sk-FAKEfake1234567890a1b2",
                       "hunter2", "DE89370400440532013000", "000123456789", "X1234567", "1", "abcd"]
        for kind in FindingKind.allCases {
            for value in samples {
                let masked = Masker.mask(value, kind: kind)
                #expect(!masked.contains(value), "\(kind) mask leaked \(value.count)-char value")
            }
        }
    }
}
