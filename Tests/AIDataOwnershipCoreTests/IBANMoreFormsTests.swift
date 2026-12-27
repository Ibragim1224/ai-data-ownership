import Foundation
import Testing
@testable import AIDataOwnershipCore

// IBANs in lowercase, with dashes or with no-break spaces.
// All values are fake: published example IBANs, or made-up numbers.

@Suite("IBAN detector: more forms")
struct IBANMoreFormsTests {
    private static let nbsp = "\u{00A0}"
    private static let narrow = "\u{202F}"

    private func matches(_ text: String) -> [String] {
        IBANDetector().detect(in: text).map { String(text[$0.range]) }
    }

    /// Every finding of a whole scan with all detectors.
    private func scan(_ text: String) -> [Finding] {
        let message = Message(id: "m1", role: .user, text: text, createdAt: nil)
        let conversation = Conversation(id: "c1", title: "Fake", createdAt: nil, updatedAt: nil, messages: [message])
        return Scanner(detectors: AIDataOwnershipCore.defaultDetectors).scan([conversation])
    }

    /// "DE89370400440532013000" -> "DE89-3704-0044-0532-0130-00"
    private static func grouped(_ compact: String, by separator: String) -> String {
        let chars = Array(compact)
        return stride(from: 0, to: chars.count, by: 4)
            .map { String(chars[$0..<min($0 + 4, chars.count)]) }
            .joined(separator: separator)
    }

    /// True for a text that would be a valid IBAN if only the length and the
    /// mod-97 check counted. Shows that an extra rule is what stops it.
    private func passesTheOldChecks(_ code: String) -> Bool {
        let compact = code.uppercased().filter { $0.isLetter || $0.isNumber }
        return IBANDetector.lengths[String(compact.prefix(2))] == compact.count && IBANDetector.passesMod97(compact)
    }

    // MARK: Found

    /// Published examples: digits only, a letter bank code, letters at the end.
    private static let examples = [
        "DE89370400440532013000", "GB82WEST12345698765432", "NL91ABNA0417164300", "NO9386011117947",
        "FR1420041010050500013M02606", "IT60X0542811101000000123456", "MT84MALT011000012345MTLCAST001S",
        "QA58DOHB00001234567890ABCDEFG", "MU17BOMM0101101030300200000MUR", "SC18SSCB11010000000000001497USD",
        "BR1800360305000010009795493C1", "AD1200012030200359100100",
    ]

    private static var forms: [String] {
        examples.flatMap { iban in
            [iban, iban.lowercased()].flatMap { text in
                [text] + [" ", "-", nbsp, narrow].map { grouped(text, by: $0) }
            }
        }
    }

    @Test func everyFormIsFoundInEveryPlace() {
        #expect(Self.forms.count == 120)
        #expect(Self.forms.contains("de89-3704-0044-0532-0130-00"))
        #expect(Self.forms.contains("gb82 west 1234 5698 7654 32"))
        for iban in Self.forms {
            for text in ["\(iban)", "send it to \(iban).", "is it \(iban)?", "(\(iban))", "**\(iban)**, thanks",
                         "iban:\(iban)\nnext line", "\(iban) ok", "\(iban) and thanks", "\(iban) OK", "é \(iban) €"] {
                #expect(matches(text) == [iban], "\(text)")
            }
        }
    }

    @Test func twoIBANsNextToEachOther() {
        for first in Self.forms.prefix(20) {
            for second in Self.forms.prefix(20) {
                for between in [" ", ", ", "\n", " / "] {
                    #expect(matches(first + between + second) == [first, second], "\(first)\(between)\(second)")
                }
            }
        }
    }

    @Test func aFailedStartDoesNotHideTheNextIBAN() {
        #expect(matches("no12 de89 3704 0044 0532 0130 00") == ["de89 3704 0044 0532 0130 00"])
        #expect(matches("DE88-3704-0044-0532-0130-00 gb82west12345698765432") == ["gb82west12345698765432"])
    }

    @Test func dashNextToAWordIsFine() {
        #expect(matches("iban-de89-3704-0044-0532-0130-00-ok") == ["de89-3704-0044-0532-0130-00"])
    }

    // MARK: Not found

    @Test(arguments: [
        "DE89-3704 0044 0532 0130 00", "DE89 3704-0044-0532-0130-00",                   // dashes and spaces mixed
        "DE89\(nbsp)3704 0044 0532 0130 00", "de89\(narrow)3704\(nbsp)0044 0532 0130 00",
        "DE89--3704--0044--0532--0130--00", "de89  3704  0044  0532  0130  00",         // two separators
        "gb82 WEST 1234 5698 7654 32", "GB82west12345698765432",                        // capitals and lowercase mixed
        "de88 3704 0044 0532 0130 00", "DE88-3704-0044-0532-0130-00",                   // wrong check digits
        "de89 3704 0044 0532 0130", "DE89-3704-0044-0532-0130", "de89-3704-0044-0532-0130-",  // too short
        "de89370400440532013000abc", "DE89-3704-0044-0532-0130-001",                    // glued to more characters
        "xde89370400440532013000", "zz89 3704 0044 0532 0130 00",
        "", "-", "de89", "de89-", "de89 ",
    ])
    func notAnIBAN(text: String) {
        #expect(matches(text).isEmpty)
    }

    @Test(arguments: [
        "be123456-1234-4abc-9def-0123456789ab",
        "commit be12d5f4448094894133e245a9ce93c865fa4ccf",
        "sha256 de89370400440532013000de89370400440532013000de89370400440532013000",
        "md5 ad12c0f4448094894133e245a9ce93c8",
        "order no12-3456-7890-1234",
        "we stayed at no10 from 2019 to 2021 and paid 1200 a month",
        "be20 minutes early, it starts at 1030 and ends at 1145",
    ])
    func ordinaryTextIsNotAnIBAN(text: String) {
        #expect(matches(text).isEmpty)
        #expect(!scan(text).contains { $0.kind == .iban })
    }

    /// These have the right length and check digits by chance, so each one
    /// is stopped only by one of the extra rules.
    @Test(arguments: [
        // groups of 4 (the UUID ends with other characters, so only its start counts)
        ("be123456-1234-4012", "be123456-1234-4012-adef-0123456789ab"),
        ("no873456-7890-123", "part no873456-7890-123"),
        ("no87 34567890123", "no87 34567890123"),
        // every group of 4 ends at a separator, but there is an extra one inside a group
        ("no87 34 56 7890 123", "no87 34 56 7890 123"),
        ("no87-34-56-7890-123", "no87-34-56-7890-123"),
        // only digits in this country
        ("be19345612344abc", "span be19345612344abc"),
        ("BE32-ABCD-1234-5678", "key BE32-ABCD-1234-5678"),
        ("no58 from 1200 500", "open at no58 from 1200 500 people came"),
        ("no64 then they are", "no64 then they are"),
        // at least half digits
        ("ad9712345678abcdefabcdef", "id ad9712345678abcdefabcdef"),
        ("do79 this with that from them when", "do79 this with that from them when"),
        // part of a longer code
        ("no87-3456-7890-123", "no87-3456-7890-123-44"),
        ("no87-3456-7890-123", "99-no87-3456-7890-123"),
    ])
    func validCheckDigitsByChance(code: String, text: String) {
        #expect(text.contains(code))
        #expect(passesTheOldChecks(code))
        #expect(matches(text).isEmpty)
    }

    /// Exactly half digits is enough, one digit less is not. Both are fake
    /// and have correct check digits, so only this rule decides.
    @Test func atLeastHalfOfTheCharactersAreDigits() {
        let half = "ad211234567890abcdefghij"          // 12 digits of 24
        let lessThanHalf = "ad24123456789abcdefghijk"  // 11 digits of 24
        #expect(passesTheOldChecks(half))
        #expect(passesTheOldChecks(lessThanHalf))
        #expect(matches("iban \(half) ok") == [half])
        #expect(matches("iban \(lessThanHalf) ok").isEmpty)
    }

    // MARK: Whole scan

    /// The first two have a fake test card number at the start of the account part.
    @Test(arguments: [" ", "-", nbsp, narrow, ""])
    func noCardOrAccountInsideAnIBAN(separator: String) {
        for iban in ["DE89411111111111111111", "de89411111111111111111", "GB82WEST12345698765432", "nl91abna0417164300"] {
            let value = Self.grouped(iban, by: separator)
            for text in ["card or account number \(value)", "acct \(value) ok", "routing \(value), call me"] {
                let findings = scan(text)
                #expect(findings.map(\.kind) == [.iban], "\(text)")
                #expect(findings.map { String(text[$0.range]) } == [value], "\(text)")
            }
        }
    }

    @Test func maskShowsTheLastFourLettersOrDigits() {
        for separator in ["", " ", "-", Self.nbsp, Self.narrow] {
            #expect(scan(Self.grouped("DE89370400440532013000", by: separator)).map(\.maskedValue) == ["****3000"])
            #expect(scan(Self.grouped("no9386011117947", by: separator)).map(\.maskedValue) == ["****7947"])
        }
    }

    @Test func titleIsMasked() {
        #expect(Masker.maskTitle("Fake iban de89-3704-0044-0532-0130-00 ok", detectors: []) == "Fake iban ****3000 ok")
    }

    @Test func sameIBANInAnyFormHasOneFingerprint() {
        let forms = Self.forms.prefix(10)   // all forms of the first example
        let fingerprints = forms.flatMap { scan("pay to \($0)") }.map(\.valueFingerprint)
        #expect(fingerprints.count == 10)
        #expect(Set(fingerprints).count == 1)
        #expect(fingerprints.first != scan("pay to gb82west12345698765432").first?.valueFingerprint)
    }

    // MARK: Speed

    /// 10x more text should take about 10x longer; quadratic code would take ~100x.
    @Test(arguments: [
        "de88 3704 0044 0532 0130 00 ", "DE88-3704-0044-0532-0130-00-", "de89-", "no12 ", "gb82west", "de89370400440532013000 ",
    ])
    func manyCandidatesScanInLinearTime(piece: String) {
        func text(_ bytes: Int) -> String {
            String(repeating: piece, count: bytes / piece.utf8.count) + " . nl91-abna-0417-1643-00"
        }
        func time(_ text: String) -> Double {
            let start = ProcessInfo.processInfo.systemUptime
            _ = IBANDetector().detect(in: text)
            return ProcessInfo.processInfo.systemUptime - start
        }
        let smallText = text(20_000), largeText = text(200_000)
        var small = Double.infinity, large = Double.infinity
        for _ in 0..<3 {   // best of 3, taking turns
            small = min(small, time(smallText))
            large = min(large, time(largeText))
        }
        #expect(large < max(small, 0.005) * 30, "20 KB: \(small) s, 200 KB: \(large) s")
        #expect(matches(largeText).last == "nl91-abna-0417-1643-00")
    }
}
