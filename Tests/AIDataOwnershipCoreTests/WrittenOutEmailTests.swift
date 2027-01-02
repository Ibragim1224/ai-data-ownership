import Foundation
import Testing
@testable import AIDataOwnershipCore

// Tests for issue #114: addresses that are written out, and addresses with
// marks or Chinese, Japanese or Korean text around them.
// All addresses are FAKE. Never put a real address in this file.

@Suite("Written-out email addresses")
struct WrittenOutEmailTests {

    let detector = EmailDetector()

    private func matches(_ text: String) -> [String] {
        detector.detect(in: text).map { String(text[$0.range]) }
    }

    private func chat(_ id: String, _ text: String, title: String = "Fake chat") -> Conversation {
        Conversation(id: id, title: title, createdAt: nil, updatedAt: nil,
                     messages: [Message(id: "m", role: .user, text: text, createdAt: nil)])
    }

    // MARK: Found

    /// (text, expected match)
    static let found: [(String, String)] = [
        // Italic marks: one at the start for each one at the end.
        ("_amy.lee@fake-mail.com_", "amy.lee@fake-mail.com"),
        ("write to _amy@fake-mail.com_, please", "amy@fake-mail.com"),
        ("__amy@fake-mail.com__", "amy@fake-mail.com"),
        ("_amy [at] fake-mail [dot] com_", "amy [at] fake-mail [dot] com"),
        ("_amy@fake-mail.com", "_amy@fake-mail.com"),                 // the name really starts with "_"
        ("__amy@fake-mail.com_", "_amy@fake-mail.com"),
        ("write to _amy@fake-mail.com now", "_amy@fake-mail.com"),

        // Chinese, Japanese and Korean have no space around the address.
        ("邮箱是amy@fake-mail.com谢谢", "amy@fake-mail.com"),
        ("邮箱是amy@fake-mail.com", "amy@fake-mail.com"),
        ("amy@fake-mail.com谢谢", "amy@fake-mail.com"),
        ("メールはamy@fake-mail.comです", "amy@fake-mail.com"),
        ("ﾒｰﾙamy@fake-mail.comﾃﾞｽ", "amy@fake-mail.com"),               // half-width
        ("이메일은amy@fake-mail.com입니다", "amy@fake-mail.com"),
        ("이메일은amy@fake-mail.com입니다".decomposedStringWithCanonicalMapping, "amy@fake-mail.com"),
        ("邮箱是amy [at] fake-mail [dot] com谢谢", "amy [at] fake-mail [dot] com"),
        ("我的email是amy at gmail dot com谢谢", "amy at gmail dot com"),

        // Brackets.
        ("amy [at] fake-mail [dot] com", "amy [at] fake-mail [dot] com"),
        ("amy (at) fake-mail (dot) com", "amy (at) fake-mail (dot) com"),
        ("Write to Amy.Lee[AT]Fake-Mail[DOT]com.", "Amy.Lee[AT]Fake-Mail[DOT]com"),
        ("amy {at} fake-mail {dot} com", "amy {at} fake-mail {dot} com"),
        ("amy <at> fake-mail <dot> com", "amy <at> fake-mail <dot> com"),
        ("amy [ at ] fake-mail [ dot ] com", "amy [ at ] fake-mail [ dot ] com"),
        ("(amy [at] fake-mail [dot] com)", "amy [at] fake-mail [dot] com"),
        ("amy [dot] lee [at] mail [dot] fake-mail [dot] co [dot] uk", "amy [dot] lee [at] mail [dot] fake-mail [dot] co [dot] uk"),
        ("amy dot lee [at] fake-mail [dot] com", "amy dot lee [at] fake-mail [dot] com"),
        ("amy [at] fake-mail.com", "amy [at] fake-mail.com"),         // only one of the two is written out
        ("amy@fake-mail [dot] com", "amy@fake-mail [dot] com"),
        ("amy@mail.fake [dot] com", "amy@mail.fake [dot] com"),       // the longer one

        // The text behind "(at)" is the start of a normal address. That one wins.
        ("write to me (at) amy.lee+news@fake-mail.com", "amy.lee+news@fake-mail.com"),
        ("contact me [at] amy.lee+work@fake-mail.com", "amy.lee+work@fake-mail.com"),
        ("amy [at] fake-mail.com%bob@fake-site.org", "fake-mail.com%bob@fake-site.org"),
        ("write to Bob (at) amy.lee+news@fake-mail.com", "amy.lee+news@fake-mail.com"),
        ("amy [at] fake-mail [dot] com+bob@fake-site.org", "com+bob@fake-site.org"),
        ("write to me at amy [dot] lee@fake-mail.com", "amy [dot] lee@fake-mail.com"),     // an ordinary "at"
        ("my email is amy at gmail dot com+bob@fake-site.org", "com+bob@fake-site.org"),
        ("Bob (at) amy.lee+" + String(repeating: "x", count: 56) + "@fake-mail.com",     // a name with 64 characters
         "amy.lee+" + String(repeating: "x", count: 56) + "@fake-mail.com"),
        // Here the "@" belongs to something else.
        ("amy [at] fake-mail.com, bob@home", "amy [at] fake-mail.com"),
        ("amy [at] fake-mail.com+" + String(repeating: "x", count: 64) + "@home", "amy [at] fake-mail.com"),
        // "me" and "us" are no names, but they can be a part of one.
        ("write to me (at) amy [at] fake-mail [dot] com", "amy [at] fake-mail [dot] com"),
        ("me.lee [at] fake-mail [dot] com", "me.lee [at] fake-mail [dot] com"),

        // Words, with an email word and a common mail service.
        ("my email is amy at gmail dot com", "amy at gmail dot com"),
        ("My E-Mail: Amy at Gmail dot Com.", "Amy at Gmail dot Com"),
        ("send mail to amy.lee at outlook dot com please", "amy.lee at outlook dot com"),
        ("emails: amy at hotmail dot com", "amy at hotmail dot com"),
        ("my email is amy at yahoo dot co dot uk", "amy at yahoo dot co dot uk"),
        ("my email is amy at yahoo dot com dot br", "amy at yahoo dot com dot br"),
        ("email amy at icloud dot com", "amy at icloud dot com"),
        ("email amy at proton dot me", "amy at proton dot me"),
        ("email amy at protonmail dot com", "amy at protonmail dot com"),
        ("email amy at yandex dot ru", "amy at yandex dot ru"),
        ("my email is amy dot lee at gmail dot com", "amy dot lee at gmail dot com"),
        ("my email is amy underscore lee at gmail dot com", "amy underscore lee at gmail dot com"),
        ("my email is amy dash lee at gmail dot com", "amy dash lee at gmail dot com"),
        ("my email is amy@gmail dot com", "amy@gmail dot com"),
        ("my email is amy [at] gmail dot com", "amy [at] gmail dot com"),
        ("my email is amy at gmail dot com dot call me", "amy at gmail dot com"),
        ("my email is amy at gmail dot com dot I am new", "amy at gmail dot com"),
        ("email me at amy at gmail dot com", "amy at gmail dot com"),
        ("my email is 'amy at gmail dot com'", "amy at gmail dot com"),
        ("my email is o'neil at gmail dot com", "neil at gmail dot com"),   // like o'neil@gmail.com
        ("my email is the2 at gmail dot com", "the2 at gmail dot com"),
        ("Email:\namy at gmail dot com", "amy at gmail dot com"),
        ("send a mail to my amy.lee at gmail dot com", "amy.lee at gmail dot com"),     // no ordinary word
        ("after the dot amy@fake-mail.com", "amy@fake-mail.com"),                       // "dot" is only a word here
        ("after the dot amy@fake-mail [dot] com", "amy@fake-mail [dot] com"),
        ("email " + String(repeating: "x", count: 38) + " amy at gmail dot com", "amy at gmail dot com"),   // 40 characters
        // Characters count, not bytes: a Russian letter has two bytes.
        ("мой email для связи по работе и учёбе: amy at gmail dot com", "amy at gmail dot com"),
        ("email " + String(repeating: "ж", count: 38) + " amy at gmail dot com", "amy at gmail dot com"),
        ("email " + String(repeating: "谢", count: 38) + " amy at gmail dot com", "amy at gmail dot com"),
        // The longest gap and the longest name that count.
        ("my email is amy   at gmail dot com", "amy   at gmail dot com"),
        // The address is complete, the next "dot" ends the sentence.
        ("my email is amy at yahoo dot co dot uk dot we met", "amy at yahoo dot co dot uk"),
        ("my email is amy at yandex dot ru dot ok", "amy at yandex dot ru"),
        // A dot inside a word does not end a sentence.
        ("my mail (work.only) amy at gmail dot com", "amy at gmail dot com"),
        (String(repeating: "a", count: 64) + " [at] fake-mail [dot] com", String(repeating: "a", count: 64) + " [at] fake-mail [dot] com"),
    ]

    @Test(arguments: found.indices)
    func isFound(index: Int) {
        let (text, expected) = Self.found[index]
        #expect(matches(text) == [expected], "case \(index)")
    }

    @Test func severalAddresses() {
        #expect(matches("my emails are amy at gmail dot com and bob at yahoo dot com")
                == ["amy at gmail dot com", "bob at yahoo dot com"])
        #expect(matches("amy [at] fake-mail [dot] com, bob@fake-mail.com，邮箱kim@fake-mail.com")
                == ["amy [at] fake-mail [dot] com", "bob@fake-mail.com", "kim@fake-mail.com"])
        // Two addresses never share text.
        #expect(matches("amy [at] fake-mail [dot] com [at] fake-site [dot] org") == ["amy [at] fake-mail [dot] com"])
    }

    // MARK: Quiet

    static let quiet: [String] = [
        // From the issue.
        "look at google dot com", "meet me at noon dot", "sign up at gmail dot com",
        "send the mail at 5 dot 30",
        "amy [at] example [dot] com", "amy (at) mail (dot) example (dot) org", "amy [at] fake [dot] test",
        // No email word, or not near, or in another sentence.
        "amy at gmail dot com", "amy at gmail.com", "amy@gmail dot com", "amy [at] gmail dot com",
        "email " + String(repeating: "x", count: 39) + " amy at gmail dot com",   // 41 characters
        "email " + String(repeating: "ж", count: 39) + " amy at gmail dot com",
        "email " + String(repeating: "谢", count: 39) + " amy at gmail dot com",
        "I read my mail. Amy at yahoo dot com was there", "Did you mail? Amy at yahoo dot com",
        "gmail is amy at gmail dot com", "mailing amy at gmail dot com", "voicemail amy at gmail dot com",
        "Check your mail! Bob at yahoo dot com",
        // These words are never the name.
        "Visit us (at) booking.com", "Visit US [at] booking [dot] com", "me [at] amylee-fake [dot] com",
        "find him (at) booking.com", "find her (at) booking.com", "find them {at} booking.com", "book it (at) booking.com",
        // Not a mail service.
        "my email is amy at google dot com", "my email is amy at fake-mail dot com", "email amy at work dot com",
        "my email is amy at gmail dot", "my email is amy at gmail", "my email is amy at gmail dot 5",
        "my email is amy at gmail dot please", "my email is amy at mail dot gmail dot com",
        // An ordinary word before "at".
        "for your email, sign up at gmail dot com", "my email account at yahoo dot com", "email me at gmail dot com",
        "check my email at work at gmail dot com", "I read my mail at gmail dot com", "the mail from the guys at yahoo dot com",
        "about email: I'm at gmail dot com", "about email: we’re at gmail dot com",
        // After " at " a normal dot is an ordinary sentence.
        "how do I set up email filters at outlook.com", "my email is amy at gmail.com", "my email is amy dot lee at gmail.com",
        // Not complete, or the marks do not fit.
        "amy [at] fake-mail", "amy [at] [dot] com", "[at] fake-mail [dot] com", "amy [at) fake-mail (dot] com",
        "amy [at fake-mail [dot] com", "amy [at] fake-mail [dot] c", "amy [at] fake-mail [dot] png", "amy. [at] fake-mail [dot] com",
        "amy [at]\nfake-mail [dot] com", "my email is amy at\ngmail dot com", "my email is amy    at gmail dot com",
        "cat[at] a [dot] com@", "amy [that] fake-mail [dot] com",
        String(repeating: "a", count: 65) + " [at] fake-mail [dot] com",
        String(repeating: "a", count: 40) + " [dot] " + String(repeating: "a", count: 40) + " [at] fake-mail [dot] com",
        // The domain is longer than 253 characters.
        "x [at] " + Array(repeating: String(repeating: "a", count: 60), count: 6).joined(separator: " [dot] ") + " [dot] com",
        // Part of something longer.
        "é" + "amy [at] fake-mail [dot] com", "amy [at] fake-mail [dot] comé", "amy [at] fake-mail [dot] com_x",
        "git [at] fakehost [dot] com:team/repo.git",
        "_amy@fake-mail.com_x", "_amy@fake-mail.com__", "amy@fake-mail.com_", "_@fake-mail.com_",
        // Other letters that touch an address, as before.
        "почтаamy@fake-mail.com", "amy@fake-mail.comпочта", "ไทยamy@fake-mail.com", "ａamy@fake-mail.com",
        // With Chinese text, the other rules stay.
        "地址git@fakehost.com:team/repo.git", "图标icon@2x.png图标", "安装lodash@4.17.21版本", "链接https://amy@fakehost.com路径",
        "邮箱amy@example.com谢谢",
    ]

    @Test(arguments: quiet.indices)
    func isQuiet(index: Int) {
        #expect(matches(Self.quiet[index]).isEmpty, "case \(index)")
    }

    // MARK: Mask, groups and titles

    @Test func maskHidesTheName() {
        for value in ["amy [at] fake-mail [dot] com", "amy (at) Fake-Mail (dot) com", "amy [dot] lee[at]fake-mail[dot]com",
                      "amy dot lee [at] fake-mail.com", "amy@fake-mail [dot] com"] {
            #expect(Masker.mask(value, kind: .email) == "***@fake-mail.com")
        }
        #expect(Masker.mask("amy at gmail dot com", kind: .email) == "***@gmail.com")
        #expect(Masker.mask("amy underscore lee at yahoo dot co dot uk", kind: .email) == "***@yahoo.co.uk")
    }

    /// Every address that is found has a mask without its name.
    @Test func everyFoundAddressIsMasked() {
        for (text, address) in Self.found {
            let findings = Scanner(detectors: [detector]).scan([chat("c", text)])
            #expect(findings.count == 1)
            let plain = EmailDetector.plainAddress(address)
            #expect(findings.first?.maskedValue == "***@" + plain.split(separator: "@")[1].lowercased())
        }
    }

    @Test func sameAddressIsOneGroup() {
        let chats = [chat("c1", "amy@gmail.com"), chat("c2", "my email is Amy at Gmail dot com"), chat("c3", "amy [at] gmail [dot] com"),
                     chat("c4", "_amy@gmail.com_"), chat("c5", "bob [at] gmail [dot] com")]
        let report = ScanReport(conversations: chats, findings: Scanner(detectors: AIDataOwnershipCore.defaultDetectors).scan(chats))
        #expect(report.groups.map(\.conversationIds) == [["c1", "c2", "c3", "c4"], ["c5"]])
    }

    @Test func titlesAreMasked() {
        #expect(Masker.maskTitle("Reply to amy [at] fake-mail [dot] com", detectors: []) == "Reply to ***@fake-mail.com")
        #expect(Masker.maskTitle("_amy.lee@fake-mail.com_", detectors: []) == "_***@fake-mail.com_")
        #expect(Masker.maskTitle("邮箱是amy@fake-mail.com谢谢", detectors: []) == "邮箱是***@fake-mail.com谢谢")

        #expect(Masker.maskTitle("write to me (at) amy.lee+news@fake-mail.com", detectors: []) == "write to me (at) ***@fake-mail.com")

        // The title has no email word, but the address is known from the message.
        let conversation = chat("c", "my email is amy at gmail dot com", title: "Amy at Gmail dot com login")
        let report = ScanReport(conversations: [conversation],
                                findings: Scanner(detectors: AIDataOwnershipCore.defaultDetectors).scan([conversation]))
        #expect(report.findings.map(\.conversationTitle) == ["***@gmail.com login"])
    }

    // MARK: Red findings stay red

    private func scan(_ messages: [(Role, String)]) -> [String] {
        let chat = Conversation(id: "c", title: "", createdAt: nil, updatedAt: nil, messages: messages.enumerated().map {
            Message(id: "m\($0.offset)", role: $0.element.0, text: $0.element.1, createdAt: nil)
        })
        return Scanner(detectors: AIDataOwnershipCore.defaultDetectors).scan([chat]).map { finding in
            let text = messages[Int(finding.messageId.dropFirst())!].1
            return "\(finding.kind.rawValue) \(text[finding.range])"
        }
    }

    static let redBehindALabel: [(String, String)] = [
        ("**Password:** _Kot91@fake-mail.com_", "password _Kot91@fake-mail.com_"),
        ("**Contraseña:** _Kot91@fake-mail.com_", "password _Kot91@fake-mail.com_"),
        ("**Password:** 密Kot91@fake-mail.com", "password 密Kot91@fake-mail.com"),
        ("__SSN:__ 123456789 [at] fake-mail [dot] com", "ssn 123456789"),
        // Not a clear password, or not about the address: it stays an address.
        ("**Password:** Kot91@fake-mail.com", "email Kot91@fake-mail.com"),
        ("**Password:** https://fake-site.com/_amy@fake-mail.com_", "email amy@fake-mail.com"),
        ("**Password:** see amy [at] fake-mail [dot] com", "email amy [at] fake-mail [dot] com"),
    ]

    @Test(arguments: redBehindALabel.indices)
    func redBehindABoldLabelWins(index: Int) {
        let (text, expected) = Self.redBehindALabel[index]
        #expect(scan([(.user, text)]) == [expected])
    }

    /// A red number as the name of an address in one of the new forms stays red.
    static let redNumberAsName: [(String, String)] = [
        ("cuenta bancaria 123456789 [at] fake-bank [dot] com", "bankAccount 123456789"),
        ("паспорт 123456789 [at] fake-mail [dot] com", "passport 123456789"),
        ("паспорт 4510 123456 [at] fake-mail [dot] com", "passport 4510 123456"),
        ("соцстрах 123-45-6789 [at] fake-mail [dot] com", "ssn 123-45-6789"),
        ("passport K1234567 [at] fake-mail [dot] com", "passport K1234567"),
        ("номер счёта 123456789(at)fake-bank(dot)com", "bankAccount 123456789"),
        ("паспорт 123456789@fake-mail.com谢谢", "passport 123456789"),
        ("cuenta bancaria 123456789@fake-bank.com谢谢", "bankAccount 123456789"),
        // A normal address is an address, as before.
        ("cuenta bancaria 123456789@fake-bank.com", "email 123456789@fake-bank.com"),
        ("паспорт 123456789@fake-mail.com", "email 123456789@fake-mail.com"),
        ("соцстрах 123-45-6789@fake-mail.com", "email 123-45-6789@fake-mail.com"),
        // Also with more behind it: the older rule finds "…@fake-bank.com" here.
        ("cuenta bancaria 123456789@fake-bank.com [dot] mx", "email 123456789@fake-bank.com [dot] mx"),
    ]

    @Test(arguments: redNumberAsName.indices)
    func redNumberInANewFormStaysRed(index: Int) {
        let (text, expected) = Self.redNumberAsName[index]
        #expect(scan([(.user, text)]) == [expected], "case \(index)")
    }

    /// The AI repeats the address without the word "passport".
    @Test func writtenOutAddressInAnAnswerKeepsThePassport() {
        for answer in ["passport K1234567 [at] fake-mail [dot] com", "I see K1234567 [at] fake-mail [dot] com",
                       "Write to k1234567 [AT] fake-mail [DOT] com."] {
            #expect(scan([(.user, "passport K1234567 [at] fake-mail [dot] com"), (.assistant, answer)]) == ["passport K1234567"])
        }
        // A passport number and a normal address with the same name are two findings.
        #expect(scan([(.user, "passport K1234567 or K1234567@fake-mail.com"), (.assistant, "I see K1234567@fake-mail.com")])
                == ["passport K1234567", "email K1234567@fake-mail.com"])
    }

    @Test func redBehindOneLabelKeepsTheOtherAddresses() {
        #expect(scan([(.user, "_amy@fake-mail.com_ **Password:** _Kot91@fake-mail.com_ and _bob@fake-mail.com_")])
                == ["email amy@fake-mail.com", "password _Kot91@fake-mail.com_", "email bob@fake-mail.com"])
    }

    @Test func passwordNamedInAnAnswerWins() {
        let answer = (Role.assistant, "Your password Kot91@fake-mail.com is too weak.")
        #expect(scan([(.user, "_Kot91@fake-mail.com_, is that good?"), answer]) == ["password Kot91@fake-mail.com"])
        #expect(scan([(.user, "_Kot91@fake-mail.com_ or _amy@fake-mail.com_?"), answer])
                == ["password Kot91@fake-mail.com", "email amy@fake-mail.com"])
        // The user calls it a password in another message.
        #expect(scan([(.user, "password: Kot91@fake-mail.com"), (.user, "_Kot91@fake-mail.com_")]) == ["password Kot91@fake-mail.com"])
        // A normal address keeps its kind, and so does one that no answer calls a password.
        #expect(scan([(.user, "Kot91@fake-mail.com, is that good?"), answer]) == ["email Kot91@fake-mail.com"])
        #expect(scan([(.user, "_amy@fake-mail.com_"), (.user, "_amy@fake-mail.com_ again"), (.assistant, "I wrote to amy@fake-mail.com.")])
                == ["email amy@fake-mail.com", "email amy@fake-mail.com"])
    }

    /// The phone detector uses the same word check. It did not change.
    @Test func otherDetectorsKeepTheirWordRule() {
        let bytes = Array("是a谢".utf8)
        #expect(EmailDetector.isWordCharacter(endingAt: 3, in: bytes))
        #expect(EmailDetector.isWordCharacter(startingAt: 4, in: bytes))
        #expect(!EmailDetector.isGlued(endingAt: 3, in: bytes))
        #expect(!EmailDetector.isGlued(startingAt: 4, in: bytes))
    }

    // MARK: Speed

    /// Seconds of work done by this thread. Waiting for a free processor does not count.
    private func time(_ text: String) -> Double {
        func now() -> Double {
            var time = timespec()
            clock_gettime(CLOCK_THREAD_CPUTIME_ID, &time)
            return Double(time.tv_sec) + Double(time.tv_nsec) / 1_000_000_000
        }
        let start = now()
        _ = detector.detect(in: text)
        return now() - start
    }

    static let repeatedPieces = [
        "[at]", " [at] ", " at ", "a [at] ", "a at ", "email at ", "a [dot] ", "a[at]a[dot]", " dot a at gmail dot co",
        "email a at gmail dot com ", "[", "( ", "_", "a_", "mail", "at", " ", "邮a@",
    ]

    /// 8x more text should take about 8x longer. Quadratic code takes 64x.
    @Test(arguments: repeatedPieces.indices)
    func runTimeGrowsLinearly(index: Int) {
        func text(_ length: Int) -> String {
            let piece = Self.repeatedPieces[index]
            return "email " + String(repeating: piece, count: length / piece.utf8.count) + "@a.com"
        }
        let (small, large) = (text(20_000), text(160_000))
        var (smallTime, largeTime) = (Double.infinity, Double.infinity)
        for _ in 0..<3 {
            smallTime = min(smallTime, time(small))
            largeTime = min(largeTime, time(large))
        }
        #expect(largeTime < max(smallTime, 0.001) * 24, "20 KB: \(smallTime) s, 160 KB: \(largeTime) s")
    }
}
