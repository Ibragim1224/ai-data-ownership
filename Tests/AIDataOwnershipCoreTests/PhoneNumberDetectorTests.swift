import Foundation
import Testing
@testable import AIDataOwnershipCore

// Tests for issue #50: the phone number detector (yellow).
// All numbers are FAKE: US numbers use the fictional 555-01xx range, and the
// international ones are the documented drama/example numbers. Never put a
// real phone number in this file.

@Suite("Phone number detector")
struct PhoneNumberDetectorTests {

    let detector = PhoneNumberDetector()

    /// The matched text of every phone number found in `text`.
    private func matches(_ text: String) -> [String] {
        detector.detect(in: text).map { String(text[$0.range]) }
    }

    private func userChat(_ id: String, _ texts: [String], title: String = "Fake chat") -> Conversation {
        Conversation(id: id, title: title, createdAt: nil, updatedAt: nil,
                     messages: texts.enumerated().map { Message(id: "m\($0.offset)", role: .user, text: $0.element, createdAt: nil) })
    }

    // MARK: Kind

    @Test func kindIsYellow() {
        #expect(FindingKind.phone.displayName == "Phone number")
        #expect(FindingKind.phone.severity == .caution)
        #expect(detector.detect(in: "202-555-0143").first?.kind == .phone)
    }

    // MARK: Accepted forms

    static let accepted: [(String, String)] = [
        // (text, expected match)
        ("(202) 555-0143", "(202) 555-0143"),                         // parentheses
        ("(202)555-0143", "(202)555-0143"),                           // parentheses, no space
        ("202-555-0143", "202-555-0143"),                             // dashes
        ("202.555.0143", "202.555.0143"),                             // dots
        ("202 555 0143", "202 555 0143"),                             // spaces
        ("+1 202 555 0143", "+1 202 555 0143"),                       // +1
        ("1-202-555-0143", "1-202-555-0143"),                         // leading 1
        ("+1 (202) 555-0143", "+1 (202) 555-0143"),                   // +1 and parentheses
        ("1 (202) 555-0143", "1 (202) 555-0143"),                     // 1 and parentheses
        ("+12025550143", "+12025550143"),                             // +1, no separators
        ("+44 20 7946 0958", "+44 20 7946 0958"),                     // UK
        ("+49 30 123456 78", "+49 30 123456 78"),                     // Germany
        ("+44 (0)20 7946 0958", "+44 (0)20 7946 0958"),               // trunk 0 in parentheses
        ("+61-491-570-006", "+61-491-570-006"),                       // dashes
        ("call me at 2025550143", "2025550143"),                      // bare + "call"
        ("Phone: 2025550143", "2025550143"),                          // bare + "phone"
        ("my cellphone 2025550143", "2025550143"),                    // "phone" inside a word
        ("Tel 12025550143", "12025550143"),                           // bare 11 digits + "tel"
        ("mobile 2025550143", "2025550143"),                          // "mobile"
        ("cell: 2025550143", "2025550143"),                           // "cell"
        ("text me 2025550143", "2025550143"),                         // "text me"
        ("WhatsApp 2025550143", "2025550143"),                        // "whatsapp", any case
        ("my number is 2025550143", "2025550143"),                    // "my number"
        ("Call 202-555-0143.", "202-555-0143"),                       // sentence dot is not included
        ("(202-555-0143)", "202-555-0143"),                           // inside brackets
        ("order 12 202-555-0143", "202-555-0143"),                    // a digit after a SPACE is a new word
        ("2026-12-22 202-555-0143", "202-555-0143"),                  // date, then a phone
        ("tel:+12025550143", "+12025550143"),                         // tel: link
        ("电话：202-555-0143", "202-555-0143"),                         // full-width colon
        ("telephone 2025550143", "2025550143"),                       // "telephone"
        ("my smartphone: 2025550143", "2025550143"),                  // "smartphone"
        ("Cellphone 2025550143", "2025550143"),                       // "cellphone", any case
        ("**202-555-0143**", "202-555-0143"),                         // Markdown bold
        ("*202-555-0143*", "202-555-0143"),                           // Markdown italic
        ("`202-555-0143`", "202-555-0143"),                           // inline code
        ("call **2025550143**", "2025550143"),                        // bold bare number + context word
        ("call `2025550143`", "2025550143"),                          // inline code bare number + context word
        ("**(202) 555-0143**", "(202) 555-0143"),                     // bold, parentheses
        ("**+44 20 7946 0958**", "+44 20 7946 0958"),                 // bold, international
        ("```\n202-555-0143\n```", "202-555-0143"),                   // code block
    ]

    @Test(arguments: accepted.indices)
    func acceptedForm(index: Int) {
        let (text, expected) = Self.accepted[index]
        #expect(matches(text) == [expected], "case \(index)")
    }

    @Test func severalNumbersInOneMessage() {
        let text = "home (202) 555-0143, work 303.555.0177 and +44 20 7946 0958"
        #expect(matches(text) == ["(202) 555-0143", "303.555.0177", "+44 20 7946 0958"])
    }

    // MARK: Rejected forms (one group per "do NOT report" rule)

    static let rejected: [String] = [
        // Not a valid US/Canada number.
        "(911) 555-0143", "411-555-0143",              // area code N11
        "123-555-0143", "(023) 555-0143",              // area code starts with 0/1
        "202-155-0143", "202-055-0143",                // exchange starts with 0/1
        "+1 911 555 0143",                             // +1 must be valid too
        "202-555-01434", "2202-555-0143", "20-555-0143", // wrong group lengths
        // Bare digits without a context word (or too far away, or in another sentence).
        "2025550143",
        "Order number 2025550143",
        "call me later, I am out all day long, 2025550143",   // context word more than 30 characters back
        "Call me. Ref 2025550143",                     // context word in the previous sentence
        "recall 2025550143",                           // "call" must start a word
        "tell me about order 2025550143",              // "tel" must be a whole word
        "hotel 2025550143", "telco 2025550143",        // "tel" inside a longer word
        "callback 2025550143", "cellar 2025550143",    // "call" / "cell" at the start of a longer word
        "headphones 2025550143", "xphone 2025550143",  // "phone" inside a word that is not on the list
        "mobiles 2025550143",                          // whole words only
        // International: too short, too long, bad country code.
        "+44 1234", "+44 1234 5678 9012 3456", "+0 20 7946 0958",
        // Dates.
        "2026-12-22", "12/22/2026", "22.12.2026", "2026-12-22 10:30",
        // Times.
        "12:30", "10:30:45 PM", "at 20:25:55",
        // IP addresses.
        "192.168.100.200", "10.202.555.0143", "2001:db8::202:555:143",
        // Version numbers.
        "1.2.3.4567", "v202.555.0143", "version 2.202.555.0143",
        // Decimals.
        "3.14159", "202.5550143", "202.555.0143.5", "202-555-0143,75",
        // Long ID / order / tracking numbers.
        "Order 20255501431234", "ID 202-555-0143-9876", "99-202-555-0143",
        "tracking 1Z999AA10123456784", "#2025550143",
        // Unix timestamps (with a context word, too: area code 176 is not valid).
        "created 1766422800", "phone log at 1766422800", "1766422800000",
        // Numbers inside URLs.
        "https://fake-shop-demo.com/item/202-555-0143",
        "https://fake-shop-demo.com/?id=2025550143",
        "see www.fake-shop-demo.com/call/2025550143",
        "https://fake-shop-demo.com/+12025550143",
        // Card numbers (valid test card).
        "4111 1111 1111 1111", "4111-1111-1111-1111", "4111111111111111",
        // IBANs.
        "GB82 WEST 1234 5698 7654 32", "DE89 3704 0044 0532 0130 00", "DE89370400440532013000",
        // Routing numbers (9 digits).
        "021000021", "call routing 021000021",
        // SSN-shaped numbers.
        "123-45-6789", "SSN 234-56-7890", "my number is 123-45-6789",
        // Glued to words, percent, amounts.
        "x202-555-0143", "202-555-0143abc", "202-555-0143_x", "jane2025550143@fakemail-demo.com",
        "$202-555-0143", "202-555-0143%",
        // Empty / junk input.
        "", "+", "()", "-- .. ++", "(((((",
    ]

    @Test(arguments: rejected.indices)
    func rejectedForm(index: Int) {
        #expect(matches(Self.rejected[index]).isEmpty, "case \(index)")
    }

    // MARK: Masking and grouping

    /// A link ends at its closing quote, also when no space follows.
    @Test(arguments: [
        #"<a href="https://fake.example/a?x=1">212-555-0187</a>"#, "<a href='https://fake.example'>212-555-0187</a>",
        "get('https://fake.example/a',phone='212-555-0187')", "`https://fake.example/a`,`212-555-0187`",
        #"{"url":"https://fake.example/a","phone":"212-555-0187"}"#, #"["www.fake.example","212-555-0187"]"#, #"{url:"https://fake.example/a",phones:["212-555-0187"]}"#,
        "<td>https://fake.example/a</td><td>212-555-0187</td>",
    ])
    func phoneRightBehindALink(text: String) {
        #expect(matches(text) == ["212-555-0187"])
    }

    @Test(arguments: [
        #"<a href="https://fake.example/212-555-0187">call</a>"#, "https://fake.example/a>212-555-0187", "https://fake.example/it's'212-555-0187",
        "https://fake.example/`212-555-0187`", "https://fake.example/a,212-555-0187", #"https://fake.example/"212-555-0187"#,
    ])
    func numberInsideALink(text: String) {
        #expect(matches(text).isEmpty)
    }

    @Test func maskKeepsOnlyTheLastFourDigits() {
        #expect(Masker.mask("(202) 555-0143", kind: .phone) == "*** *** 0143")
        #expect(Masker.mask("+1 202 555 0143", kind: .phone) == "*** *** 0143")
        #expect(Masker.mask("+44 20 7946 0958", kind: .phone) == "*** *** 0958")
        #expect(Masker.mask("2025550143", kind: .phone) == "*** *** 0143")
        #expect(Masker.mask("0143", kind: .phone) == "*** *** ****")   // too short to show anything
    }

    @Test func scannerMasksPhone() {
        let findings = Scanner(detectors: [PhoneNumberDetector()]).scan([userChat("c1", ["ring (202) 555-0143"])])
        #expect(findings.map(\.maskedValue) == ["*** *** 0143"])
        #expect(findings.first?.severity == .caution)
    }

    @Test func sameNumberInDifferentFormatsIsOneGroup() {
        let chats = [
            userChat("c1", ["(202) 555-0143"]),
            userChat("c2", ["+1 202 555 0143"]),
            userChat("c3", ["call me at 12025550143"]),
            userChat("c4", ["(303) 555-0143"]),      // same last 4 digits, different number
        ]
        let findings = Scanner(detectors: [PhoneNumberDetector()]).scan(chats)
        let report = ScanReport(conversations: chats, findings: findings)
        #expect(report.findingCount == 4)
        #expect(report.groups.count == 2)
        #expect(report.groups.first?.conversationIds == ["c1", "c2", "c3"])
        #expect(ValueFingerprint("202.555.0143", kind: .phone) == ValueFingerprint("1-202-555-0143", kind: .phone))
        #expect(ValueFingerprint("202.555.0143", kind: .phone) != ValueFingerprint("303.555.0143", kind: .phone))
    }

    // MARK: Titles

    @Test func phoneInATitleIsMasked() throws {
        #expect(Masker.maskTitle("Fake: call (202) 555-0143", detectors: []) == "Fake: call *** *** 0143")
        let chat = userChat("c1", ["hello"], title: "Fake +1 202 555 0143")
        let report = ScanReport(conversations: [chat], findings: Scanner(detectors: AIDataOwnershipCore.defaultDetectors).scan([chat]),
                                titleDetectors: [])
        let json = String(decoding: try JSONEncoder().encode(report), as: UTF8.self)
        #expect(!json.contains("555 0143"))
    }

    // MARK: Overlaps

    @Test func redMatchWinsOverPhone() {
        // An SSN is red: only the SSN is reported, never a phone on top of it.
        let chat = userChat("c1", ["my SSN is 234-56-7890, phone 202-555-0143"])
        let findings = Scanner(detectors: AIDataOwnershipCore.defaultDetectors).scan([chat])
        #expect(findings.map(\.kind) == [.ssn, .phone])
        // A red match that covers the same digits wins.
        let overlap = userChat("c2", ["password: 202-555-0143"])
        #expect(Scanner(detectors: AIDataOwnershipCore.defaultDetectors).scan([overlap]).map(\.kind) == [.password])
    }

    // MARK: Report

    private func fakeExport(_ texts: [String]) -> Data {
        let nodes = texts.enumerated().map { i, text in
            #""u\#(i)": {"id": "u\#(i)", "parent": "\#(i == 0 ? "root" : "u\(i - 1)")", "children": [\#(i + 1 < texts.count ? "\"u\(i + 1)\"" : "")], "message": {"id": "u\#(i)", "author": {"role": "user"}, "create_time": 1768435200, "content": {"content_type": "text", "parts": ["\#(text)"]}}}"#
        }
        let json = #"[{"id": "c1", "title": "Fake contacts", "create_time": 1768435200, "current_node": "u\#(texts.count - 1)", "mapping": {"root": {"id": "root", "message": null, "parent": null, "children": ["u0"]}, "#
            + nodes.joined(separator: ", ") + "}}]"
        return Data(json.utf8)
    }

    static let threePhones = ["(202) 555-0143", "+1 303 555 0177", "415.555.0199"]

    @Test func threePhonesGiveScore94() throws {
        let report = try AIDataOwnershipCore.scanChatGPTExport(data: fakeExport(Self.threePhones.map { "Fake: ring \($0)" }))
        #expect(report.findingCount == 3)
        #expect(report.findings.allSatisfy { $0.kind == .phone && $0.severity == .caution })
        #expect(report.findingsBySeverity.first { $0.severity == .caution }?.count == 3)
        #expect(report.privacyScore == 94)
        #expect(report.privacyBand == .good)
        #expect(report.privacyBand?.displayName == "Good")
        #expect(report.topRedConversations.isEmpty)

        // No full number anywhere in the saved report or its description.
        let json = String(decoding: try JSONEncoder().encode(report), as: UTF8.self)
        let described = String(describing: report)
        for phone in Self.threePhones + ["555-0143", "555 0177", "555.0199"] {
            #expect(!json.contains(phone), "report JSON leaked a number")
            #expect(!described.contains(phone), "report description leaked a number")
        }
    }

    @Test func redFindingStillCapsTheScore() throws {
        let texts = Self.threePhones.map { "Fake: ring \($0)" } + ["Fake: my ssn is 123-45-6789"]
        let report = try AIDataOwnershipCore.scanChatGPTExport(data: fakeExport(texts))
        #expect(report.findingCount == 4)
        #expect(report.privacyScore == 59)
        #expect(report.privacyBand == .needsAttention)
    }

    // MARK: Long input and speed

    @Test func veryLongDigitRunIsNotAPhone() {
        #expect(matches(String(repeating: "2", count: 20_000)).isEmpty)
        #expect(matches("call " + String(repeating: "2", count: 20_000)).isEmpty)
        #expect(matches("+" + String(repeating: "4", count: 20_000)).isEmpty)
        #expect(matches(String(repeating: "202-", count: 5_000)).isEmpty)
    }

    /// About `bytes` of digits, dashes and spaces (fixed pseudo-random
    /// sequence, so every run is the same), with one fake phone number every
    /// 1,000 bytes so the match path runs too.
    private func noisyDigits(bytes: Int) -> String {
        var seed: UInt64 = 42
        let alphabet = Array("0123456789-- ".utf8)
        var out: [UInt8] = []
        out.reserveCapacity(bytes + 32)
        while out.count < bytes {
            if out.count % 1_000 == 0 { out += Array(" 202-555-0143 ".utf8) }
            seed = seed &* 6364136223846793005 &+ 1442695040888963407
            out.append(alphabet[Int(seed >> 33) % alphabet.count])
        }
        return String(decoding: out, as: UTF8.self)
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
        // Quadratic code would take `16x. Allow 8x for noise. A small floor
        // stops a very fast small run from making the ratio jumpy.
        let smallText = noisyDigits(bytes: 250_000)
        let largeText = noisyDigits(bytes: 1_000_000)
        let small = max(bestTime(smallText), 0.002)
        let large = bestTime(largeText)
        #expect(large < small * 8, "250 KB: \(small) s, 1 MB: \(large) s")
        // Every planted fake number is found.
        #expect(detector.detect(in: largeText).count >= 1_000)
    }
}
