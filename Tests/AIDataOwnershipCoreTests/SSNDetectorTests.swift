import Testing
@testable import AIDataOwnershipCore

// All numbers below are fake test values.

@Suite("SSN detector")
struct SSNDetectorTests {
    let detector = SSNDetector()

    /// The matched text for each finding.
    private func matches(_ text: String) -> [String] {
        detector.detect(in: text).map { String(text[$0.range]) }
    }

    @Test(arguments: [
        ("My SSN is 123-45-6789", "123-45-6789"),
        ("ssn: 123 45 6789", "123 45 6789"),
        ("SSN 123456789", "123456789"),
        ("Social Security number: 234-56-7890", "234-56-7890"),
        ("my social security is 345 67 8901 thanks", "345 67 8901"),
        ("soc sec 456-78-9012", "456-78-9012"),
        ("Soc. Sec. #: 567-89-0123", "567-89-0123"),
        ("772-34-5678 is my SSN", "772-34-5678"),            // context word after the number
        ("SSNs on file: 001-01-0001", "001-01-0001"),         // lowest valid parts
        ("update the social\nsecurity number to 665-12-3456", "665-12-3456"), // line break in context
        ("ssn=899-99-9999", "899-99-9999"),                   // highest valid area
        ("(SSN) 123-45-6789.", "123-45-6789"),                // punctuation around it
        ("SSN 123-45-6789 2 times", "123-45-6789"),           // digit after a space is a new word
        ("SSN #2 123-45-6789", "123-45-6789"),                // digit before a space is a new word
    ])
    func findsSSN(text: String, expected: String) {
        #expect(matches(text) == [expected])
    }

    @Test(arguments: [
        "Call me at 123-45-6789",                          // no context word
        "SSN 000-12-3456",                                 // area 000
        "SSN 666-12-3456",                                 // area 666
        "SSN 900-12-3456",                                 // area 900-999
        "SSN 123-00-4567",                                 // group 00
        "SSN 123-45-0000",                                 // serial 0000
        "SSN 078-05-1120",                                 // famous Woolworth example
        "SSN 219-09-9999",                                 // famous ad example
        "SSN order id 1234567890123",                      // inside a longer digit run
        "SSN phone 1-123-45-6789",                         // dash-joined group before it
        "SSN 123-45-6789-1",                               // dash-joined group after it
        "SSN call 555-123-4567",                           // US phone number shape
        "SSN 123-45-67890",                                // extra digit at the end
        "SSN 123-456-789",                                 // wrong grouping
        "SSN 123-45 6789",                                 // mixed separators
        "lesson plan 123-45-6789",                         // "ssn" inside another word
        "xssn 123-45-6789",                                // "ssn" with a letter in front
        "SSN" + String(repeating: ".", count: 60) + " 123-45-6789", // context word too far away
    ])
    func ignoresNonSSN(text: String) {
        #expect(matches(text).isEmpty)
    }

    @Test func findsSeveralInOneMessage() {
        #expect(matches("SSN 123-45-6789 and my wife's SSN 234-56-7890") == ["123-45-6789", "234-56-7890"])
    }

    @Test func contextWordCanBeTurnedOffForTitles() {
        let titleMode = SSNDetector(requiresContextWord: false)
        #expect(SSNDetector().detect(in: "123-45-6789 tax form").isEmpty)
        #expect(titleMode.detect(in: "123-45-6789 tax form").count == 1)
        // The other rules still apply without a context word.
        for text in ["999-45-6789", "078-05-1120", "1234567890", "123-00-6789", "1-123-45-6789"] {
            #expect(titleMode.detect(in: text).isEmpty, "should not match: \(text)")
        }
        // Long input stays fine.
        let long = String(repeating: "a ", count: 10_000) + "123 45 6789"
        #expect(titleMode.detect(in: long).count == 1)
    }

    @Test func contextWindowIsConfigurable() {
        let text = "SSN" + String(repeating: ".", count: 60) + " 123-45-6789"
        #expect(SSNDetector(contextWindow: 80).detect(in: text).count == 1)
    }

    @Test func worksWithEmojiBeforeTheNumber() {
        // Emoji take 2 UTF-16 units; the range must still point at the number.
        #expect(matches("👋 🎉 my SSN: 123-45-6789") == ["123-45-6789"])
    }

    @Test(arguments: [
        "my ssn is 123-45-6789", // dashed
        "my ssn is 123 45 6789", // spaced
        "my ssn is 123456789",   // 9 digits
    ])
    func worksWithTheScannerAndIsMasked(text: String) {
        let message = Message(id: "m1", role: .user, text: text, createdAt: nil)
        let conversation = Conversation(id: "c1", title: "Fake", createdAt: nil, updatedAt: nil, messages: [message])
        let findings = Scanner(detectors: [SSNDetector()]).scan([conversation])

        #expect(findings.count == 1)
        #expect(findings.first?.kind == .ssn)
        #expect(findings.first?.severity == .danger)
        // Same mask for every format: only the last 4 digits are shown.
        #expect(findings.first?.maskedValue == "***-**-6789")
    }
}
