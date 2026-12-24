import Foundation
import Testing
@testable import AIDataOwnershipCore

// More ways to write an SSN or tax ID (#55). All numbers below are fake test values.

@Suite("SSN detector: more forms")
struct SSNDetectorMoreFormsTests {
    let detector = SSNDetector()
    let titleMode = SSNDetector(requiresContextWord: false)

    /// The matched text for each finding.
    private func matches(_ text: String, _ detector: SSNDetector = SSNDetector()) -> [String] {
        detector.detect(in: text).map { String(text[$0.range]) }
    }

    // MARK: Found

    @Test(arguments: [
        // 1. "social" right before the number
        ("here is my social 456-78-9012", "456-78-9012"),
        ("my social: 456-78-9012", "456-78-9012"),
        ("social # 456-78-9012", "456-78-9012"),
        ("My Social number is 456-78-9012", "456-78-9012"),
        ("social no. 456-78-9012", "456-78-9012"),
        ("social" + String(repeating: " ", count: 14) + "456-78-9012", "456-78-9012"),   // exactly 20 characters before
        // 2. abbreviations
        ("S.S.N. 456-78-9012", "456-78-9012"),
        ("SS# 456-78-9012", "456-78-9012"),
        ("SS # 456-78-9012", "456-78-9012"),
        ("SSN#456-78-9012", "456-78-9012"),
        ("Soc. Sec. No. 456-78-9012", "456-78-9012"),
        ("SSNs 456-78-9012", "456-78-9012"),
        // 3. other separators
        ("SSN 456.78.9012", "456.78.9012"),
        ("SSN 456\u{2013}78\u{2013}9012", "456\u{2013}78\u{2013}9012"),   // en dash
        ("SSN 456\u{2014}78\u{2014}9012", "456\u{2014}78\u{2014}9012"),   // em dash
        ("SSN 456\u{00A0}78\u{00A0}9012", "456\u{00A0}78\u{00A0}9012"),   // no-break space
        ("my SSN is 456.78.9012.", "456.78.9012"),                        // dot ending the sentence
        // 4. tax form words
        ("W-9 form, TIN 456-78-9012", "456-78-9012"),
        ("tax ID 456-78-9012", "456-78-9012"),
        ("Taxpayer ID: 456-78-9012", "456-78-9012"),
        ("taxpayer identification number 456-78-9012", "456-78-9012"),
        ("on my W-2 it says 456-78-9012", "456-78-9012"),
        ("W-4 456-78-9012", "456-78-9012"),
        ("456-78-9012 goes on the 1040", "456-78-9012"),
        ("1099 for 456.78.9012", "456.78.9012"),
        // 5. ITIN with a context word
        ("ITIN 912-73-4567", "912-73-4567"),
        ("my itin is 912 90 4567", "912 90 4567"),
        ("W-9 TIN 999-99-4567", "999-99-4567"),
        ("SSN or ITIN: 912-88-4567", "912-88-4567"),
        ("my social: 912-94-4567", "912-94-4567"),
    ])
    func findsNewForm(text: String, expected: String) {
        #expect(matches(text) == [expected])
    }

    // MARK: Not found

    @Test(arguments: [
        // phone numbers
        "call 202-555-0143",
        "SSN desk phone 202.555.0143",
        // a 9-digit routing number (the routing detector finds it, not this one)
        "routing 021000021",
        // card numbers, also with a context word near
        "W-9 card 4242 4242 4242 4242",
        "SSN card 4242.4242.4242.4242",
        // dates, IP addresses, version strings
        "SSN due 2026-12-22",
        "SSN server 192.168.100.200",
        "SSN version 1.456.78.9012",
        "TIN build 456.78.9012.3",
        // order or tracking numbers with no context word
        "order 456-78-9012",
        "tracking 456.78.9012",
        "order 456\u{2013}78\u{2013}9012",
        "ref 456\u{00A0}78\u{00A0}9012",
        "invoice 456789012",
        // "social" that is not about an SSN
        "social media 456-78-9012",
        "my social network" + String(repeating: " and more", count: 6) + " 456-78-9012",
        "social worker 456-78-9012",
        "antisocial 456-78-9012",
        "social" + String(repeating: " ", count: 15) + "456-78-9012",   // 21 characters before: just too far
        "social" + String(repeating: " ", count: 20) + "456-78-9012",   // more than 20 characters away
        "social, call 456-78-9012",                                      // other words in between
        // SSA rules and known fakes, also with the new forms and words
        "TIN 000.12.3456",
        "TIN 666-12-3456",
        "SSN 912-45-6789",       // 9xx, middle part not an ITIN range
        "ITIN 912-93-4567",      // 93 is not an ITIN range
        "ITIN 912-89-4567",      // 89 is not an ITIN range
        "ITIN 912-69-4567",      // 69 is not an ITIN range
        "ITIN 912-73-0000",      // serial 0000
        "W-9 456.00.9012",
        "W-9 456.78.0000",
        "SSN 078.05.1120",
        "TIN 219\u{2013}09\u{2013}9999",
        // glued to a longer digit run, or joined by a dash or dot
        "SSN 1456.78.9012",
        "SSN 456.78.90123",
        "SSN 2.456.78.9012",
        "SSN 456.78.9012.5",
        "SSN 7\u{2013}456\u{2013}78\u{2013}9012",
        "SSN 456\u{2014}78\u{2014}9012\u{2014}1",
        // mixed separators
        "SSN 456.78-9012",
        "SSN 456\u{2013}78-9012",
        // a tax word that is really part of the number
        "456-78-1040",
        "456-78-1099",
        // "SS" without "#", or "#" in another word
        "SS 456-78-9012",
        "class # 456-78-9012",
        // context words count only as whole words
        "tinder 456-78-9012",
        "xSSN 456-78-9012",
        "W-20 456-78-9012",
        "1040s 456-78-9012",
    ])
    func ignoresNonSSN(text: String) {
        #expect(matches(text).isEmpty)
    }

    // MARK: Titles

    @Test func titleModeNeedsContextForDotsDashesAndITIN() {
        // Plain forms still need no context word in titles.
        #expect(matches("456-78-9012 tax form", titleMode) == ["456-78-9012"])
        #expect(matches("456\u{00A0}78\u{00A0}9012", titleMode) == ["456\u{00A0}78\u{00A0}9012"])
        // Dots, en dash, em dash and ITINs need one.
        for text in ["release 456.78.9012", "456\u{2013}78\u{2013}9012", "456\u{2014}78\u{2014}9012", "912-73-4567"] {
            #expect(titleMode.detect(in: text).isEmpty, "should not match: \(text)")
        }
        // With a context word they are found.
        #expect(matches("SSN 456.78.9012", titleMode) == ["456.78.9012"])
        #expect(matches("ITIN 912-73-4567", titleMode) == ["912-73-4567"])
        #expect(matches("W-9 456\u{2014}78\u{2014}9012", titleMode) == ["456\u{2014}78\u{2014}9012"])
    }

    @Test func titleMaskingUsesTheNewRules() {
        #expect(Masker.maskTitle("SSN 456.78.9012", detectors: []) == "SSN ***-**-9012")
        #expect(Masker.maskTitle("ITIN 912-73-4567", detectors: []) == "ITIN ***-**-4567")
        #expect(Masker.maskTitle("v 456.78.9012 notes", detectors: []) == "v 456.78.9012 notes")
        #expect(Masker.maskTitle("912-73-4567", detectors: []) == "912-73-4567")
    }

    // MARK: Masking

    @Test(arguments: [
        "my social: 456-78-9012",
        "S.S.N. 456.78.9012",
        "TIN 456\u{2013}78\u{2013}9012",
        "W-2 456\u{2014}78\u{2014}9012",
        "SSN 456\u{00A0}78\u{00A0}9012",
        "ITIN 912-73-9012",
    ])
    func newFormsAreMasked(text: String) {
        let message = Message(id: "m1", role: .user, text: text, createdAt: nil)
        let conversation = Conversation(id: "c1", title: "Fake", createdAt: nil, updatedAt: nil, messages: [message])
        let findings = Scanner(detectors: [SSNDetector()]).scan([conversation])

        #expect(findings.count == 1)
        #expect(findings.first?.kind == .ssn)
        #expect(findings.first?.maskedValue == "***-**-9012")
        // Only the last 4 digits are shown: the first parts never appear.
        #expect(findings.first?.maskedValue.contains("78") == false)
    }

    // MARK: Speed

    /// About `bytes` of digits, dots, dashes and context words, with real-looking
    /// fake numbers in several forms so the match path and context check run often.
    private func noisyText(bytes: Int) -> String {
        let chunk = "SSN 456.78.9012 W-9 1.2.3-4-5 " + String(repeating: "9.", count: 30)
            + " social # 456\u{2013}78\u{2013}9012 " + String(repeating: "1-", count: 30)
            + " TIN 1040 1099 " + String(repeating: "7", count: 50) + " ITIN 912-73-4567 "
            + String(repeating: "social ", count: 5) + String(repeating: ".-", count: 20) + " "
        return String(repeating: chunk, count: max(1, bytes / chunk.utf8.count))
    }

    private func bestTime(_ text: String, runs: Int = 3) -> Double {
        (0..<runs).map { _ in
            let start = Date()
            _ = detector.detect(in: text)
            return Date().timeIntervalSince(start)
        }.min() ?? 0
    }

    @Test func runTimeGrowsLinearly() {
        // Machine-independent: 4x more input should take about 4x longer.
        // Quadratic code would take ~16x. Allow 8x for noise.
        let smallText = noisyText(bytes: 250_000)
        let largeText = noisyText(bytes: 1_000_000)
        let small = max(bestTime(smallText), 0.002)
        let large = bestTime(largeText)
        #expect(large < small * 8, "250 KB: \(small) s, 1 MB: \(large) s")
        // Each chunk has exactly 3 fake numbers.
        #expect(detector.detect(in: largeText).count == (largeText.components(separatedBy: "ITIN ").count - 1) * 3)
    }
}
