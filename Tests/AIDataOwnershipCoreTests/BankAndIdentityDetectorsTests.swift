import Foundation
import Testing
@testable import AIDataOwnershipCore

// All values are fake: IBANs are the standard documentation examples used in
// the IBAN standard and by banks; routing numbers are public bank routing
// numbers (not personal data); account and passport numbers are made up.

private func found(_ detector: some Detector, in text: String) -> [String] {
    detector.detect(in: text).map { String(text[$0.range]) }
}

/// Fastest of a few runs, in seconds. Taking the minimum filters out
/// one-off pauses on busy CI machines (macOS CI is slow).
private func bestTime(_ detector: some Detector, on text: String, runs: Int = 3) -> Double {
    (0..<runs).map { _ in
        let start = Date()
        _ = detector.detect(in: text)
        return Date().timeIntervalSince(start)
    }.min() ?? 0
}

/// `count` copies of `piece`, separated by spaces: a long fake message.
private func repeated(_ piece: String, _ count: Int) -> String {
    Array(repeating: piece, count: count).joined(separator: " ")
}

private func scan(_ text: String, with detector: some Detector) -> [Finding] {
    let message = Message(id: "m1", role: .user, text: text, createdAt: nil)
    let conversation = Conversation(id: "c1", title: "Fake", createdAt: nil, updatedAt: nil, messages: [message])
    return Scanner(detectors: [detector]).scan([conversation])
}

// MARK: - IBAN

@Suite("IBAN detector")
struct IBANDetectorTests {
    let detector = IBANDetector()

    @Test(arguments: [
        "DE89 3704 0044 0532 0130 00",      // Germany, grouped
        "DE89370400440532013000",           // Germany, compact
        "GB82 WEST 1234 5698 7654 32",      // UK, letters in the account part
        "FR14 2004 1010 0505 0001 3M02 606",// France, 27 chars
        "NL91ABNA0417164300",               // Netherlands
        "BE68539007547034",                 // Belgium, 16 chars
        "NO9386011117947",                  // Norway, shortest (15)
        "CH9300762011623852957",            // Switzerland
    ])
    func findsIBAN(iban: String) {
        #expect(found(detector, in: "please send to \(iban) thanks") == [iban])
    }

    @Test func stopsAtTheOfficialLength() {
        // Capital word right after the IBAN must not be swallowed.
        #expect(found(detector, in: "IBAN DE89 3704 0044 0532 0130 00 OK") == ["DE89 3704 0044 0532 0130 00"])
    }

    @Test(arguments: [
        ("NL91ABNA0417164300 GB82 WEST 1234 5698 7654 32",
         ["NL91ABNA0417164300", "GB82 WEST 1234 5698 7654 32"]),        // two in a row
        ("DE89370400440532013000 BE68539007547034",
         ["DE89370400440532013000", "BE68539007547034"]),                // two compact
        ("NL92ABNA0417164300 GB82 WEST 1234 5698 7654 32",
         ["GB82 WEST 1234 5698 7654 32"]),                               // first fails mod-97
        ("DE89 3704 0044 0532 0130 00 NL91ABNA0417164300 BE68539007547034",
         ["DE89 3704 0044 0532 0130 00", "NL91ABNA0417164300", "BE68539007547034"]), // three
    ])
    func findsEveryIBANInARow(text: String, expected: [String]) {
        #expect(found(detector, in: text) == expected)
    }

    @Test func longTextIsFastAndFindsEveryIBAN() {
        let text = repeated("IBAN DE89 3704 0044 0532 0130 00 or NL91ABNA0417164300.", 2_000) // ~110,000 chars
        let seconds = bestTime(detector, on: text)
        #expect(seconds < 5, "took \(seconds) s")
        #expect(detector.detect(in: text).count == 4_000)
    }

    @Test(arguments: [
        "DE88 3704 0044 0532 0130 00",      // wrong check digits (mod-97 fails)
        "DE89 3704 0044 0532 0130 01",      // one digit changed
        "DE89 3704 0044 0532 0130",         // too short for Germany
        "DE89370400440532013000123",        // too long, glued digits
        "ZZ89 3704 0044 0532 0130 00",      // unknown country
        "de88 3704 0044 0532 0130 00",      // lowercase, wrong check digits
        "ABCD1234EFGH5678",                 // random code
        "DE89 3704 0044 0532 0130 0",       // cut in the middle of a group
    ])
    func ignoresNonIBAN(text: String) {
        #expect(found(detector, in: text).isEmpty)
    }

    @Test func mod97() {
        #expect(IBANDetector.passesMod97("GB82WEST12345698765432"))
        #expect(!IBANDetector.passesMod97("GB83WEST12345698765432"))
        #expect(!IBANDetector.passesMod97("GB82WEST1234569876543!"))
    }

    @Test func isMasked() {
        let findings = scan("my IBAN: DE89 3704 0044 0532 0130 00", with: detector)
        #expect(findings.map(\.maskedValue) == ["****3000"])
        #expect(findings.first?.kind == .iban)
        #expect(findings.first?.severity == .danger)
    }
}

// MARK: - Routing number

@Suite("Routing number detector")
struct RoutingNumberDetectorTests {
    let detector = RoutingNumberDetector()

    @Test(arguments: [
        ("routing number 021000021", "021000021"),
        ("ABA: 011000015", "011000015"),
        ("RTN 111000025 for the transfer", "111000025"),
        ("021000021 is the routing", "021000021"),          // context after
    ])
    func findsRoutingNumber(text: String, expected: String) {
        #expect(found(detector, in: text) == [expected])
    }

    @Test(arguments: [
        "021000021",                        // bare number, no context word
        "routing number 021000022",         // ABA checksum fails
        "routing number 02100002",          // 8 digits
        "routing number 0210000211",        // 10 digits
        "routing 1-021000021",              // part of a longer number
        "rerouting 021000021",              // "routing" inside another word
    ])
    func ignoresNonRouting(text: String) {
        #expect(found(detector, in: text).isEmpty)
    }

    @Test func checksum() {
        #expect(RoutingNumberDetector.passesABAChecksum("021000021"))
        #expect(!RoutingNumberDetector.passesABAChecksum("123456789"))
    }

    @Test func runTimeGrowsLinearly() {
        // Before the fix every candidate copied the WHOLE text to look for a
        // context word, so 10x more numbers took ~100x longer. Now it should be
        // ~10x; allow up to 30x for noise. Valid routing numbers, no context
        // word: every number reaches the context check.
        let small = max(bestTime(detector, on: repeated("021000021", 2_000)), 0.002)
        let large = bestTime(detector, on: repeated("021000021", 20_000))
        #expect(large < small * 30, "2,000 numbers: \(small) s, 20,000 numbers: \(large) s")
    }

    @Test func isMaskedAsBankDetails() {
        let findings = scan("routing 021000021", with: detector)
        #expect(findings.map(\.maskedValue) == ["****0021"])
        #expect(findings.first?.kind == .bankAccount)
    }
}

// MARK: - Bank account

@Suite("Bank account detector")
struct BankAccountDetectorTests {
    let detector = BankAccountDetector()

    @Test(arguments: [
        ("account number 12345678", "12345678"),
        ("Account No 000123456789", "000123456789"),
        ("acct# 987654", "987654"),
        ("my checking is 11223344556677", "11223344556677"),
        ("savings: 12345678901234567", "12345678901234567"), // 17 digits
        ("123456789 is my account number", "123456789"),     // context after
    ])
    func findsAccount(text: String, expected: String) {
        #expect(found(detector, in: text) == [expected])
    }

    @Test(arguments: [
        "12345678",                          // bare number, no context word
        "order 12345678 shipped",            // other context
        "account number 12345",              // 5 digits: too short
        "account number 123456789012345678", // 18 digits: too long
        "my account was created 2024",       // "account" alone is not enough
        "checking 555-123-4567",             // dash-joined (phone number)
    ])
    func ignoresNonAccount(text: String) {
        #expect(found(detector, in: text).isEmpty)
    }

    @Test func skipsRoutingNumberNextToRoutingWord() {
        // The routing number is RoutingNumberDetector's job; only the account is reported here.
        #expect(found(detector, in: "routing 021000021, checking account 12345678") == ["12345678"])
        // A 9-digit number that is not ABA-valid is still an account number.
        #expect(found(detector, in: "routing 021000021, checking account 123456789") == ["123456789"])
        // An ABA-valid number with no routing word nearby is still an account number.
        #expect(found(detector, in: "checking account 021000021") == ["021000021"])
    }

    @Test func routingAndAccountTogetherGiveOneFindingPerNumber() {
        let text = "routing number 021000021 for my checking account 12345678"
        let message = Message(id: "m1", role: .user, text: text, createdAt: nil)
        let conversation = Conversation(id: "c1", title: "Fake", createdAt: nil, updatedAt: nil, messages: [message])
        let findings = Scanner(detectors: [RoutingNumberDetector(), BankAccountDetector()]).scan([conversation])
        #expect(findings.map { String(text[$0.range]) } == ["021000021", "12345678"])
    }

    @Test func longTextIsFast() {
        let text = repeated("checking account 12345678.", 5_000) // ~135,000 chars, 5,000 candidates
        let seconds = bestTime(detector, on: text)
        #expect(seconds < 5, "took \(seconds) s")
        #expect(detector.detect(in: text).count == 5_000)
    }

    @Test func isMasked() {
        #expect(scan("account number 000123456789", with: detector).map(\.maskedValue) == ["****6789"])
        // Short account numbers are fully hidden (showing 4 of 6 digits is too much).
        #expect(scan("acct 987654", with: detector).map(\.maskedValue) == ["********"])
    }
}

// MARK: - Passport

@Suite("Passport detector")
struct PassportDetectorTests {
    let detector = PassportDetector()

    @Test(arguments: [
        ("passport number 123456789", "123456789"),
        ("my passport: A12345678", "A12345678"),
        ("Passport #X98765432 expires soon", "X98765432"),
        ("C03005988 is my passport", "C03005988"),
    ])
    func findsPassport(text: String, expected: String) {
        #expect(found(detector, in: text) == [expected])
    }

    @Test(arguments: [
        "A12345678",                         // bare number, no context word
        "passport photo PASSPORTS",          // letters only
        "passport 12345678",                 // 8 characters
        "passport 1234567890",               // 10 characters
        "passport aBc345678",                // mixed letters
        "passport ref ABC-12345678",         // glued to other characters
    ])
    func ignoresNonPassport(text: String) {
        #expect(found(detector, in: text).isEmpty)
    }

    @Test func longTextIsFast() {
        let text = repeated("passport A12345678.", 5_000) // ~100,000 chars
        let seconds = bestTime(detector, on: text)
        #expect(seconds < 5, "took \(seconds) s")
        #expect(detector.detect(in: text).count == 5_000)
    }

    @Test func isMasked() {
        let findings = scan("passport A12345678", with: detector)
        #expect(findings.map(\.maskedValue) == ["****5678"])
        #expect(findings.first?.kind == .passport)
    }
}
