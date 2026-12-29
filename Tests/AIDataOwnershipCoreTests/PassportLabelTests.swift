import Foundation
import Testing
@testable import AIDataOwnershipCore

// A number right after "passport" is a passport number, also when "account"
// or "SSN" (for the next number) is near it. All numbers are fake.

@Suite("Passport number next to other numbers")
struct PassportLabelTests {
    private static let passport = "335805741"

    /// Every finding of a whole scan as "kind value".
    private func scan(_ text: String) -> [String] {
        let message = Message(id: "m1", role: .user, text: text, createdAt: nil)
        let conversation = Conversation(id: "c1", title: "Fake", createdAt: nil, updatedAt: nil, messages: [message])
        return Scanner(detectors: AIDataOwnershipCore.defaultDetectors).scan([conversation])
            .map { "\($0.kind.rawValue) \(text[$0.range])" }
    }

    @Test(arguments: [
        "my passport number is \(passport)", "Passport: \(passport)", "passport no. \(passport)", "passport # \(passport)",
        "**Passport:** \(passport)", "Passport no. **\(passport)**", "passport \"\(passport)\"",
        "passport" + String(repeating: " ", count: 22) + passport,   // "passport" starts 30 characters before
    ])
    func keepsItsName(label: String) {
        #expect(scan("\(label)\naccount no. 7862033977") == ["passport \(Self.passport)", "bankAccount 7862033977"])
        #expect(scan("bank account 7862033977\n\(label)") == ["bankAccount 7862033977", "passport \(Self.passport)"])
        #expect(scan("\(label), SSN 326-78-6771") == ["passport \(Self.passport)", "ssn 326-78-6771"])
        #expect(scan(label) == ["passport \(Self.passport)"])
    }

    /// 123456780 passes the checksum of routing numbers.
    @Test func keepsItsNameNextToARoutingNumber() {
        for word in ["routing", "ABA", "RTN"] {
            #expect(scan("my passport number is 123456780\n\(word) 021000021") == ["passport 123456780", "bankAccount 021000021"])
            #expect(scan("\(word) 021000021, passport 123456780") == ["bankAccount 021000021", "passport 123456780"])
        }
        #expect(scan("passport and routing 123456780") == ["bankAccount 123456780"])
    }

    // Titles are only masked, so there the SSN detector doesn't skip a labeled number.
    @Test func titleModeOfTheSSNDetector() {
        #expect(SSNDetector(requiresContextWord: false).detect(in: "passport 326786771").count == 1)
        #expect(SSNDetector().detect(in: "passport 326786771, my SSN").isEmpty)
    }

    private static func spaces(_ count: Int) -> String { String(repeating: " ", count: count) }

    static let otherNumbers: [(String, String)] = [
        // "passport" is not directly before the number
        ("my passport and bank account: \(passport)", "bankAccount \(passport)"),
        ("passport, account number \(passport)", "bankAccount \(passport)"),
        ("passport and SSN \(passport)", "ssn \(passport)"),
        // not a passport number for `PassportDetector`, so nobody else may drop it
        ("passport number x\(passport) account number", "bankAccount \(passport)"),
        ("passport number \(passport)a account number", "bankAccount \(passport)"),
        ("passport 335-80-5741 SSN", "ssn 335-80-5741"),
        ("passport 1234567890 account number", "bankAccount 1234567890"),
        ("passport\(spaces(23))\(passport) bank account", "bankAccount \(passport)"),
        // "Passport" starts exactly 30 characters before the number, but it is only a part of a word
        ("ePassport\(spaces(22))\(passport) bank account", "bankAccount \(passport)"),
        ("ePassport number:\(spaces(14))\(passport) bank account", "bankAccount \(passport)"),
        ("ePassport\(spaces(22))326786771 SSN", "ssn 326786771"),
    ]

    @Test(arguments: otherNumbers)
    func otherNumbersKeepTheirName(text: String, expected: String) {
        #expect(scan(text) == [expected])
    }

    @Test func onlyTheNumberRightAfterTheWordIsLabeled() {
        let text = "passport 335805741, 441223333" as NSString
        #expect(PassportDetector.isLabeled(text.range(of: "335805741"), in: text))
        #expect(!PassportDetector.isLabeled(text.range(of: "441223333"), in: text))
    }

    /// The detectors that skip a labeled number rely on this.
    @Test(arguments: ["passport ", "PASSPORTS: ", "passport number is \"", "passport" + String(repeating: ":", count: 22), "my passport" + String(repeating: " ", count: 22)])
    func thePassportDetectorFindsEveryLabeledNumber(label: String) {
        for end in ["", " ", ".", "\n", "\u{1F600}", "*"] {
            let text = label + Self.passport + end
            let range = (text as NSString).range(of: Self.passport)
            #expect(PassportDetector.isLabeled(range, in: text as NSString))
            #expect(PassportDetector().detect(in: text).map { String(text[$0.range]) } == [Self.passport])
        }
    }

    @Test func titleIsStillMasked() {
        let title = Masker.maskTitle("passport \(Self.passport), bank account", detectors: [])
        #expect(!title.contains("33580"))
        #expect(title.hasSuffix("5741, bank account"))
    }
}
