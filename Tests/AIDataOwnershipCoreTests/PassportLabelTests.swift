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

    @Test(arguments: [
        // "passport" is not directly before the number
        ("my passport and bank account: \(passport)", "bankAccount \(passport)"),
        ("passport, account number \(passport)", "bankAccount \(passport)"),
        ("passport and SSN \(passport)", "ssn \(passport)"),
        // not a passport number for `PassportDetector`, so nobody else may drop it
        ("passport number x\(passport) account number", "bankAccount \(passport)"),
        ("passport number \(passport)a account number", "bankAccount \(passport)"),
        ("passport 335-80-5741 SSN", "ssn 335-80-5741"),
        ("passport 1234567890 account number", "bankAccount 1234567890"),
        ("passport" + String(repeating: " ", count: 23) + passport + " bank account", "bankAccount \(passport)"),
    ])
    func otherNumbersKeepTheirName(text: String, expected: String) {
        #expect(scan(text) == [expected])
    }

    @Test func onlyTheNumberRightAfterTheWordIsLabeled() {
        let text = "passport 335805741, 441223333" as NSString
        #expect(PassportDetector.isLabeled(text.range(of: "335805741"), in: text))
        #expect(!PassportDetector.isLabeled(text.range(of: "441223333"), in: text))
    }

    /// The detectors that skip a labeled number rely on this.
    @Test(arguments: ["passport ", "PASSPORTS: ", "passport number is \"", "passport" + String(repeating: ":", count: 22)])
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
