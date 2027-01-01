import Foundation
import Testing
@testable import AIDataOwnershipCore

// Values that only the AI's answer names, but the user wrote too (issue #85).
// All data here is fake. Card numbers are well-known test numbers.

private func user(_ text: String, id: String = "u") -> Message {
    Message(id: id, role: .user, text: text, createdAt: nil)
}

private func answer(_ text: String, id: String = "a") -> Message {
    Message(id: id, role: .assistant, text: text, createdAt: nil)
}

private func chat(_ messages: Message..., earlier: [Message] = [], id: String = "c", title: String = "Fake chat") -> Conversation {
    Conversation(id: id, title: title, createdAt: nil, updatedAt: nil, messages: messages, earlierMessages: earlier)
}

private func scan(_ chats: Conversation..., includeAnswers: Bool = false) -> [Finding] {
    Scanner(detectors: AIDataOwnershipCore.defaultDetectors, includeAssistantMessages: includeAnswers).scan(chats)
}

/// The full value of each finding, read from the message with the finding's id.
private func values(_ findings: [Finding], in chat: Conversation) -> [String] {
    findings.map { finding in
        let messages = finding.fromEarlierVersion ? chat.earlierMessages : chat.messages
        return String(messages.first { $0.id == finding.messageId }!.text[finding.range])
    }
}

@Suite("Values from AI answers: scanner")
struct ValuesFromAnswersScannerTests {

    // MARK: Found

    @Test func passwordNamedByTheAnswerIsFoundOnTheUserMessage() throws {
        let text = "River#22 — is that good enough?"
        let findings = scan(chat(user(text), answer("Your password River#22 is too short.")))
        let finding = try #require(findings.first)
        #expect(findings.count == 1)
        #expect(finding.kind == .password)
        #expect(finding.severity == .danger)
        #expect(finding.messageId == "u")
        #expect(finding.role == .user)
        #expect(finding.maskedValue == "********")
        #expect(!finding.fromEarlierVersion)
        #expect(String(text[finding.range]) == "River#22")
        #expect(finding.valueFingerprint == ValueFingerprint("River#22", kind: .password))
    }

    @Test func orderOfTheMessagesDoesNotMatter() {
        #expect(scan(chat(answer("Your password River#22 is set."), user("River#22 does not work"))).map(\.messageId) == ["u"])
    }

    /// AI answer, user message, kind, the user's value.
    static let found: [(answer: String, user: String, kind: FindingKind, value: String)] = [
        ("Your SSN 123-45-6789 is private.", "is 123456789 ok?", .ssn, "123456789"),
        ("Your SSN 123456789 is private.", "I got 123 45 6789, what is it", .ssn, "123 45 6789"),
        ("The account number 12345678901 is correct.", "1234.5678.901", .bankAccount, "1234.5678.901"),
        ("Your passport number A12345678 is valid.", "what is A12345678", .passport, "A12345678"),
        ("Your passport number A12345678 is valid.", "what is a12345678", .passport, "a12345678"),
        ("You can call (202) 555-0143.", "who has 2025550143", .phone, "2025550143"),
        ("You can call +1 202 555 0143.", "who has 2025550143", .phone, "2025550143"),
        ("You can call (202) 555-0143.", "who has 12025550143", .phone, "12025550143"),
        ("Write to Jane.Doe@fakemail-demo.com", "login jane.doe@fakemail-demo.com:hello", .email, "jane.doe@fakemail-demo.com"),
        ("Write to jane.doe@fakemail-demo.com", "login Jane.Doe@Fakemail-Demo.com:hello", .email, "Jane.Doe@Fakemail-Demo.com"),
        // Bold, italic and curly quotes in the answer are not part of the value.
        ("Your password **River#22** is too short.", "River#22", .password, "River#22"),
        ("Your password __River#22__ is too short.", "River#22", .password, "River#22"),
        ("Password: *River#22*", "River#22", .password, "River#22"),
        ("Password: “River#22”", "River#22", .password, "River#22"),
        ("Your password §River#22§ is too short.", "**River#22**", .password, "River#22"),
        // Symbols and other scripts.
        ("password: #River22", "(#River22)", .password, "#River22"),
        ("password: Река#2022", "Река#2022, норм?", .password, "Река#2022"),
        ("password: 48291377", "48291377", .password, "48291377"),
        ("password: 4829-1377", "4829-1377", .password, "4829-1377"),
        // A new sentence or a new line is not a longer number.
        ("Your SSN 123-45-6789 is private.", "it is 123456789. 5 people know", .ssn, "123456789"),
        ("Your SSN 123-45-6789 is private.", "123456789\n2 more", .ssn, "123456789"),
    ]

    @Test(arguments: found.indices)
    func valueIsFoundInTheUserMessage(index: Int) {
        let example = Self.found[index]
        let message = user(example.user)
        #expect(scan(chat(message)).isEmpty, "found without the answer")
        let both = chat(message, answer(example.answer.replacingOccurrences(of: "§", with: "\u{60}")))
        let findings = scan(both)
        #expect(findings.map(\.kind) == [example.kind])
        #expect(values(findings, in: both) == [example.value])
    }

    /// A key behind a name ends at "!". When the answer calls the whole value a
    /// password, it is that password, also in the title.
    @Test func passwordThatStartsLikeAKey() throws {
        let key = "q7Wm2kX9" + "pL4vN8rT" + "3bY6Xz1"
        let password = key + "!x"
        for text in ["my secret: \(password)", "card 4111 1111 1111 1111, my secret: \(password), amy@fake-mail.com", "my secret: \(password) and my secret: \(password)"] {
            let chat = chat(user(text), user("my secret: \(password)", id: "u2"), answer("Your password \(password) is strong."), title: "\(password) login")
            let findings = scan(chat)
            // Every place, as for other findings.
            #expect(values(findings, in: chat).filter { $0.hasPrefix(key) } == [String](repeating: password, count: text.components(separatedBy: key).count), "\(text)")
            #expect(findings.filter { $0.kind == .apiKey }.isEmpty)
            #expect(findings.contains { $0.kind == .creditCard } == text.contains("4111"))
            #expect(ScanReport(conversations: [chat], findings: findings).findings.first?.conversationTitle == "******** login")
        }
    }

    /// The key stays when the answer names only the key, another password, or a
    /// password that also covers something else.
    @Test func keyThatIsNoPartOfAPassword() {
        let key = "q7Wm2kX9" + "pL4vN8rT" + "3bY6Xz1"
        for named in [key, "River#22", key + "!y"] {
            let chat = chat(user("my secret: \(key)!x"), answer("Your password \(named) is strong."))
            #expect(scan(chat).first.map { [$0.kind] } == [.apiKey] && values(scan(chat), in: chat) == [key], "\(named)")
        }
        let both = chat(user("my secret: \(key)#amy@fake-mail.com"), answer("Your password \(key)#amy@fake-mail.com is strong."))
        #expect(scan(both).contains { $0.kind == .apiKey })
        // The password is already found in another message.
        let found = chat(user("my secret: \(key)!x"), user("my password: \(key)!x", id: "u2"), answer("Your password \(key)!x is strong."))
        #expect(values(scan(found), in: found) == [key + "!x", key + "!x"])
        // Another password covers a part of this one: both are still hidden.
        let sentence = "Blue river and the long way home 2024"
        let two = chat(user("my secret: \(key)!\(sentence)"), answer("Your password \(key)!Blue is strong. Your password is \"\(sentence)\"."))
        #expect(scan(two).contains { $0.kind == .apiKey })
    }

    /// The visible message keeps its finding when an earlier version has the
    /// same password. Two keys in one password are one finding.
    @Test func aKeyIsNeverOnlyRemoved() {
        let key = "q7Wm2kX9" + "pL4vN8rT" + "3bY6Xz1"
        let edited = chat(user("my secret: \(key)!x"), answer("Your password \(key)!x is strong."), earlier: [user("my password: \(key)!x", id: "e")])
        #expect(scan(edited).map(\.fromEarlierVersion) == [false] && scan(edited).map(\.kind) == [.password])
        #expect(values(scan(edited), in: edited) == [key + "!x"])
        let double = "token=\(key)!token=\(key)a"
        let both = chat(user("see \(double) ok"), answer("Your password \(double) is strong."))
        #expect(values(scan(both), in: both) == [double] && scan(both).map(\.kind) == [.password])
        // The same password without "my secret:" in front is still found, in every order.
        for texts in [["\(key)!x, good enough?", "my secret: \(key)!x"], ["my secret: \(key)!x", "\(key)!x, good enough?"]] {
            let two = chat(user(texts[0]), user(texts[1], id: "u2"), answer("Your password \"\(key)!x\" is strong."))
            #expect(values(scan(two), in: two) == [key + "!x", key + "!x"])
        }
        let earlier = chat(user("\(key)!x, good enough?"), answer("Your password \"\(key)!x\" is strong."), earlier: [user("my secret: \(key)!x", id: "e")])
        #expect(scan(earlier).contains { !$0.fromEarlierVersion && $0.kind == .password })
        // A password that ends inside another key, and two that overlap: nothing overlaps and nothing gets lost.
        let second = "sk-proj-" + "aB3dE5fG7hJ9kL1mN2pQ4rS6"
        let cut = chat(user("my secret: \(key)!\(second)"), answer("Your password \(key)!sk-proj is strong."))
        #expect(values(scan(cut), in: cut) == [key, second])
        let overlap = chat(user("my secret: \(key)!x,Blue-44"), answer("Your password \"\(key)!x\" is strong. Your password \"x,Blue-44\" is strong."))
        #expect(values(scan(overlap), in: overlap) == [key, "x,Blue-44"])
    }

    @Test func apiKeyIsMatchedWithTheSameCapitals() {
        // The guard of the key detector does not accept "_" in front of a key.
        let key = "ghp_" + String(repeating: "aB3d", count: 9)
        let example = chat(user("x_\(key)"), answer("The key \(key) is a GitHub token."))
        #expect(scan(example).map(\.kind) == [.apiKey])
        #expect(scan(chat(user("x_\(key.lowercased())"), answer("The key \(key) is a GitHub token."))).isEmpty)
    }

    // MARK: Not found

    /// AI answer, user message: nothing may be reported.
    static let notFound: [(answer: String, user: String)] = [
        ("For example, password: Summer2024!", "give me a strong password idea"),
        ("Password: minimum 8 characters.", "what's the minimum?"),
        // Only letters and hyphens: an ordinary word.
        ("password: case-sensitive", "is it case-sensitive"),
        ("The password is **Incorrect**", "why Incorrect"),
        ("password: **your_password**", "what is your_password"),
        // Other capitals.
        ("Your password River#22 is too short.", "river#22"),
        ("password: 4829-1377", "48291377"),
        // Too short without the bold marks: 5 characters.
        ("password **R#22x**", "R#22x"),
        // A letter or digit next to it.
        ("Your password River#22 is too short.", "River#221"),
        ("Your password River#22 is too short.", "River#22x"),
        ("Your password River#22 is too short.", "xRiver#22"),
        ("Your password River#22 is too short.", "éRiver#22"),
        ("Your password River#22 is too short.", "River#22й"),
        ("password: #River22", "a#River22"),
        ("Your SSN 123-45-6789 is private.", "id 1234567890"),
        ("Your SSN 123-45-6789 is private.", "id x123456789"),
        ("Your SSN 123-45-6789 is private.", "id 123456789x"),
        // Joined to more digits.
        ("Your SSN 123-45-6789 is private.", "id 123456789-01"),
        ("Your SSN 123-45-6789 is private.", "id 123456789 01"),
        ("Your SSN 123-45-6789 is private.", "id 123456789  01"),
        ("Your SSN 123-45-6789 is private.", "id 123456789.01"),
        ("Your SSN 123-45-6789 is private.", "id 123456789 - 01"),
        ("Your SSN 123-45-6789 is private.", "id 01-123456789"),
        ("Your SSN 123-45-6789 is private.", "id 01 123456789"),
        ("Your SSN 123-45-6789 is private.", "id 01.123456789"),
        ("password: 48291377", "48291377-5"),
    ]

    @Test(arguments: notFound.indices)
    func nothingIsReported(index: Int) {
        let example = Self.notFound[index]
        #expect(scan(chat(user(example.user), answer(example.answer))).isEmpty)
    }

    @Test func separatorsDoNotCountForTheLengthOfANumber() {
        // Tested on the value itself: the real number detectors need 6 digits anyway.
        func canBeLookedFor(_ number: String) -> Bool {
            KnownValue(kind: .bankAccount, range: number.startIndex..<number.endIndex, in: number) != nil
        }
        #expect(!canBeLookedFor("12-34-5"))
        #expect(canBeLookedFor("12-34-56"))
    }

    @Test func veryLongPasswordOfDigitsIsComparedExactly() {
        // 44 digits and 10 dashes: longer than any number, so the rule
        // "not joined to more digits" is only used for the shorter one.
        let long = Array(repeating: "4829", count: 11).joined(separator: "-")
        let example = chat(user("\(long)-5"), answer("password: \(long)"))
        #expect(values(scan(example), in: example) == [long])
        // 40 digits are still a number.
        let short = Array(repeating: "4829", count: 10).joined(separator: "-")
        #expect(scan(chat(user("\(short)-5"), answer("password: \(short)"))).isEmpty)
    }

    @Test func valueInAnotherChatDoesNotCount() {
        #expect(scan(chat(user("River#22"), id: "c1"), chat(user("hi"), answer("Your password River#22 is short."), id: "c2")).isEmpty)
    }

    @Test(arguments: [Role.system, .tool, .unknown])
    func otherRolesAreNeverRead(role: Role) {
        let other = Message(id: "x", role: role, text: "Your password River#22 is short.", createdAt: nil)
        #expect(scan(chat(user("River#22"), other)).isEmpty)
        // The value is only in the other message, not in the user's.
        let value = Message(id: "x", role: role, text: "River#22", createdAt: nil)
        #expect(scan(chat(user("hi"), value, answer("Your password River#22 is short."))).isEmpty)
    }

    // MARK: One finding per value, nothing existing changes

    @Test func valueFoundInBothMessagesTodayGivesTheSameFindings() {
        let first = user("my password is River#22", id: "u1")
        let second = user("River#22 again", id: "u2")
        let without = scan(chat(first, second))
        #expect(without.map(\.messageId) == ["u1"])
        #expect(scan(chat(first, second, answer("Your password River#22 is short."))) == without)
    }

    /// The first message is found today, with the marks as a part of the value.
    @Test(arguments: ["“River#22”", "**River#22**", "__River#22__", "**“River#22”**"])
    func marksAroundAFoundValueDoNotMakeItCountTwice(written: String) {
        let first = user("my password is \(written)", id: "u1")
        let second = user("River#22 again", id: "u2")
        let findings = scan(chat(first, second, answer("Your password River#22 is short.")))
        #expect(findings.map(\.messageId) == ["u1"])
        #expect(findings == scan(chat(first, second)))
    }

    @Test func valueFoundAsAnotherKindIsNotReportedAgain() {
        let example = chat(user("account number 123456789", id: "u1"), user("123-45-6789", id: "u2"), answer("SSN 123-45-6789"))
        #expect(scan(example).map(\.kind) == [.bankAccount])
    }

    @Test func eachValueIsAddedOnceToTheFirstMessage() {
        let example = chat(
            user("hello", id: "u1"), answer("Your password River#22 is short. Password: River#22"),
            user("River#22 or River#22", id: "u2"), user("River#22", id: "u3"), earlier: [user("River#22", id: "old")])
        let findings = scan(example)
        #expect(findings.map(\.messageId) == ["u2"])
        #expect(findings.map(\.fromEarlierVersion) == [false])
        #expect(findings.first?.range.lowerBound == example.messages[2].text.startIndex)
    }

    @Test func twoKindsForOneValueGiveTheMostSevere() {
        // As a phone number it is yellow, as an account number red.
        let example = chat(user("2025550143"), answer("Call (202) 555-0143."), answer("The account number is 2025550143."))
        #expect(scan(example).map(\.kind) == [.bankAccount])
    }

    @Test func passwordAndNumberWithTheSameDigitsBothStayCandidates() {
        // As a password only "4829-1377" would count. The account number still finds "48291377".
        let example = chat(user("48291377"), answer("password: 4829-1377"), answer("account number 48291377"))
        #expect(scan(example).map(\.kind) == [.bankAccount])
    }

    @Test func existingFindingsAreNeverOverlapped() {
        // "River#22!" is found today. The answer writes it without "!".
        let first = user("my password is River#22!", id: "u1")
        let named = answer("Your password River#22 is short.")
        #expect(scan(chat(first, named)) == scan(chat(first)))
        // In another place it is free.
        #expect(scan(chat(first, named, user("River#22", id: "u2"))).map(\.messageId) == ["u1", "u2"])
    }

    @Test func newFindingsDoNotOverlapEachOther() {
        let example = chat(user("blue-River#22"), answer("password: River#22"), answer("password: blue-River#22"))
        #expect(values(scan(example), in: example) == ["blue-River#22"])
        let twice = chat(user("blue-River#22 and River#22"), answer("password: River#22"), answer("password: blue-River#22"))
        #expect(values(scan(twice), in: twice) == ["blue-River#22", "River#22"])
    }

    @Test func findingsStayInMessageAndTextOrder() {
        let example = chat(
            user("Stone#33 then card 4111 1111 1111 1111 then River#22", id: "u1"),
            answer("Password: River#22 and password: Stone#33"), user("card 5555 5555 5555 4444", id: "u2"))
        #expect(values(scan(example), in: example) == ["Stone#33", "4111 1111 1111 1111", "River#22", "5555 5555 5555 4444"])
    }

    // MARK: Earlier versions

    @Test func valueOnlyInAnEarlierVersionIsMarked() {
        let findings = scan(chat(user("never mind"), answer("Your password River#22 is short."), earlier: [user("River#22", id: "old")]))
        #expect(findings.map(\.messageId) == ["old"])
        #expect(findings.map(\.fromEarlierVersion) == [true])
    }

    @Test func earlierAnswerCountsToo() {
        let findings = scan(chat(user("River#22"), answer("ok"), earlier: [answer("Your password River#22 is short.", id: "old")]))
        #expect(findings.map(\.messageId) == ["u"])
        #expect(findings.map(\.fromEarlierVersion) == [false])
    }

    @Test func valueReportedInAnEarlierVersionIsNotAddedAgain() {
        let findings = scan(chat(
            user("River#22"), answer("Your password River#22 is short."), earlier: [user("my password is River#22", id: "old")]))
        #expect(findings.map(\.messageId) == ["old"])
    }

    // MARK: With answers scanned

    @Test func scanningAnswersStaysAsItIs() {
        // The value in the answer is reported with its bold marks, as before.
        let example = chat(user("River#22"), answer("Your password **River#22** is short."))
        #expect(scan(example, includeAnswers: true).map(\.messageId) == ["a"])
    }

    // MARK: Overlap rule

    /// The rule as it was written before: every match is compared with every kept one.
    private func slowRemoveOverlaps(_ matches: [DetectedMatch], in text: String) -> [DetectedMatch] {
        func length(_ m: DetectedMatch) -> Int { text.distance(from: m.range.lowerBound, to: m.range.upperBound) }
        let ranked = matches.filter { !$0.range.isEmpty }.sorted { a, b in
            if a.kind.severity != b.kind.severity { return a.kind.severity > b.kind.severity }
            if length(a) != length(b) { return length(a) > length(b) }
            return a.range.lowerBound < b.range.lowerBound
        }
        var kept: [DetectedMatch] = []
        for match in ranked where !kept.contains(where: { $0.range.overlaps(match.range) }) { kept.append(match) }
        return kept.sorted { $0.range.lowerBound < $1.range.lowerBound }
    }

    @Test func fasterOverlapRuleKeepsTheSameMatches() {
        var random = SystemRandomNumberGenerator()
        let text = String(repeating: "aé", count: 20)
        for _ in 0..<3_000 {
            let matches = (0..<Int.random(in: 0...12, using: &random)).map { _ in
                let start = Int.random(in: 0..<40, using: &random)
                let lower = text.index(text.startIndex, offsetBy: start)
                let upper = text.index(lower, offsetBy: Int.random(in: 0...min(8, 40 - start), using: &random))
                return DetectedMatch(kind: FindingKind.allCases.randomElement(using: &random)!, range: lower..<upper)
            }
            #expect(Scanner.removeOverlaps(matches, in: text) == slowRemoveOverlaps(matches, in: text))
        }
    }
}

// MARK: - Chat titles

@Suite("Values from AI answers: report")
struct ValuesFromAnswersReportTests {

    private func report(_ chats: Conversation...) -> ScanReport {
        let findings = Scanner(detectors: AIDataOwnershipCore.defaultDetectors).scan(chats)
        return ScanReport(conversations: chats, findings: findings)
    }

    private let named = answer("Your password River#22 is too short.")

    @Test func titleWithTheValueIsMasked() {
        let result = report(chat(user("River#22 ok?"), named, title: "River#22 strength check"))
        #expect(result.findings.map(\.conversationTitle) == ["******** strength check"])
        #expect(result.topRedConversations.map(\.title) == ["******** strength check"])
    }

    @Test func titleOfAnotherChatIsMaskedToo() {
        let result = report(
            chat(user("River#22 ok?"), named, id: "c1"),
            chat(user("card 4111 1111 1111 1111"), id: "c2", title: "Card and River#22"))
        #expect(result.findings.map(\.conversationTitle) == ["Fake chat", "Card and ********"])
    }

    @Test func numberIsMaskedAlsoWhenItIsJoinedToMoreDigits() {
        let result = report(chat(user("what is A12345678"), answer("Your passport number A12345678."), title: "A12345678 2026 trip"))
        #expect(result.findings.map(\.conversationTitle) == ["****5678 2026 trip"])
    }

    @Test func valueFromAnEarlierVersionIsMasked() {
        let result = report(chat(user("hi"), named, earlier: [user("River#22", id: "old")], title: "About River#22"))
        #expect(result.findings.map(\.conversationTitle) == ["About ********"])
    }

    /// The key alone in a title, when the chat has it inside a longer password or key.
    @Test func aKeyInsideALongerValueIsMasked() {
        let key = "q7Wm2kX9" + "pL4vN8rT" + "3bY6Xz1", awsKey = key + "Hc5Jd0Kf" + "9Lg2Mh4Np"
        func title(_ title: String, _ messages: Message..., earlier: [Message] = []) -> String? {
            let chat = Conversation(id: "c", title: title, createdAt: nil, updatedAt: nil, messages: messages, earlierMessages: earlier)
            return report(chat).findings.first?.conversationTitle
        }
        let strong = answer("Your password \(key)!x is strong.")
        #expect(title("Is \(key) safe?", user("my secret: \(key)!x"), strong) == "Is ******** safe?")
        #expect(title("Is \(key) safe?", user("my password: \(key)!x"), strong, earlier: [user("my secret: \(key)!x", id: "e")]) == "Is ******** safe?")
        #expect(title("Is \(key) safe?", user("my password: \(key)!x")) == "Is ******** safe?")
        let double = "token=\(key)!token=\(key)a"
        #expect(title("\(key) or \(key)a", user("see \(double) ok"), answer("Your password \(double) is strong.")) == "******** or ********")
        // A piece of a key shows its last 4 characters, like a key. And a whole key keeps its start.
        #expect(title("Is \(awsKey) safe?", user("SECRET_KEY=\(awsKey).2FA is on")) == "Is ****h4Np safe?")
        #expect(title("New key sk-proj-\(key)", user("my key is sk-proj-\(key)")) == "New key sk-...6Xz1")
        // Without a long random piece, but 40 characters: a key of AWS can look like this.
        let slashes = "q7Wm2kX9/pL4vN8rT+3bY6Xz1/Hc5Jd0Kf/9Lg2M"
        #expect(title("Is \(slashes) safe?", user("SECRET_KEY=\(slashes).2FA is on")) == "Is ****Lg2M safe?")
        // 16 characters, and pieces with "-", "." and "_" in them or next to them.
        for (inside, whole) in [("q7Wm2kX9pL4vN8rT", "q7Wm2kX9pL4vN8rT!x"), ("q7Wm2kX9pL4v.N8-rT", "q7Wm2kX9pL4v.N8-rT!x"), ("q7Wm2kX9pL4v~N8-rT", "q7Wm2kX9pL4v~N8-rT!x"),
                                ("q7Wm2kX9pL4v-N8_rT", "q7Wm2kX9pL4v-N8_rT.River"), ("q7Wm2kX9pL4v/N8+rT", "q7Wm2kX9pL4v/N8+rT_River"), (key, "\(key)/!x"), (key, "..\(key).!x"), (key, "x!+\(key)!x")] {
            #expect(title("Is \(inside) safe?", user("my password: \(whole)")) == "Is ******** safe?", "\(whole)")
        }
        // Ordinary words, dates, names of servers and short pieces in a password stay readable.
        for (inside, whole) in [("Barcelona", "Barcelona!Trip#22"), ("Summer2024", "Summer2024!Trip#22"), ("Internationalization", "Internationalization!22"), ("2024-12-31-2025-01", "2024-12-31-2025-01!x"),
                                ("imap.fakemail2.com", "River#22,imap.fakemail2.com:993"), ("backup_2024-12-31.sql.gz", "backup_2024-12-31.sql.gz>out"), ("q7Wm2kX9pL4vN8r", "q7Wm2kX9pL4vN8r!x"),
                                ("photo/summer/holiday/beach/family/albums", "River#22,photo/summer/holiday/beach/family/albums")] {
            #expect(title("About \(inside) help", user("my password: \(whole)")) == "About \(inside) help", "\(whole)")
        }
    }

    /// What the user wrote, the title, the masked title.
    static let overlaps: [(message: String, title: String, masked: String)] = [
        // A known value inside a match of the detectors: the whole match stays masked.
        ("my password is doe1990", "reset john.doe1990@fakemail-demo.com", "reset ***@fakemail-demo.com"),
        ("my password is doe1990", "doe1990 for john.doe1990@fakemail-demo.com", "******** for ***@fakemail-demo.com"),
        // The mask of an address shows the domain, the mask of a phone number
        // the last 4 digits. They may not show a part of a password.
        ("my password is fakemail-2.com", "mail jane@fakemail-2.com now", "mail ******** now"),
        ("my password is 555-0143", "call (202) 555-0143 now", "call ******** now"),
        // Both are numbers: the last 4 digits may be shown.
        ("account number 5550143", "call 202-555-0143 now", "call *** *** 0143 now"),
        // The same value: the normal mask.
        ("write to jane@fakemail-demo.com", "mail Jane@fakemail-demo.com now", "mail ***@fakemail-demo.com now"),
        // A known value that is longer than the match, or only partly over it.
        ("my password is jane@fakemail-demo.com#22", "try jane@fakemail-demo.com#22 now", "try ******** now"),
        ("my password is #7-john", "is #7-john.doe@fakemail-demo.com ok", "is ******** ok"),
        // Two numbers, and no one covers the other.
        ("call (202) 555-0143, account number 55501437788", "is 202-555-0143-7788 ok", "is ******** ok"),
        // Next to each other, but not over each other.
        ("my password is River#22", "River#22 jane@fakemail-demo.com", "******** ***@fakemail-demo.com"),
    ]

    @Test(arguments: overlaps.indices)
    func knownValueNeverShortensAMaskInATitle(index: Int) {
        let example = Self.overlaps[index]
        let result = report(chat(user(example.message), title: example.title))
        #expect(Set(result.findings.map(\.conversationTitle)) == [example.masked])
    }

    @Test func passwordOfOnlyLettersStaysReadableInATitle() {
        // "RiverSide" can be an ordinary name, so it is not looked for.
        let result = report(chat(user("my password is RiverSide"), title: "RiverSide login"))
        #expect(result.findings.map(\.conversationTitle) == ["RiverSide login"])
    }

    @Test func otherTitlesStayAsTheyAre() {
        let result = report(chat(user("River#22 ok?"), named, title: "River#221 and river#22"))
        #expect(result.findings.map(\.conversationTitle) == ["River#221 and river#22"])
    }

    @Test func reportHoldsNoFullValue() throws {
        let result = report(chat(user("River#22 ok?"), named, title: "River#22"))
        #expect(result.findingCount == 1)
        #expect(!String(decoding: try JSONEncoder().encode(result), as: UTF8.self).contains("River"))
    }

    @Test func messagesWithoutTextOrWithTheSameIDAreSafe() {
        let original = chat(user("a long text before the value River#22"), named, title: "River#22")
        let findings = scan(original)
        #expect(findings.count == 1)
        // The caller removed the text: the title can't be masked, but nothing breaks.
        let empty = chat(user(""), answer(""), title: "River#22")
        #expect(ScanReport(conversations: [empty], findings: findings).findingCount == 1)
        // A shorter and a longer message have the same id.
        let doubled = chat(user("é"), user("another text that is long enough for the range"), original.messages[0], title: "River#22")
        #expect(ScanReport(conversations: [doubled], findings: findings).findings.map(\.conversationTitle) == ["********"])
    }
}

// MARK: - Speed

@Suite("Values from AI answers: speed", .serialized)
struct ValuesFromAnswersSpeedTests {

    /// Seconds of work done by this thread. Waiting for a free processor does not count.
    private func threadTime() -> Double {
        var now = timespec()
        clock_gettime(CLOCK_THREAD_CPUTIME_ID, &now)
        return Double(now.tv_sec) + Double(now.tv_nsec) / 1_000_000_000
    }

    /// 8 times more text should take about 8 times longer. Quadratic code takes 64 times.
    private func expectLinear(_ size: Int, findings: (Int) -> Int, _ make: (Int) -> Conversation) {
        let (smallChat, largeChat) = (make(size), make(size * 8))
        var small = Double.infinity
        var large = Double.infinity
        for _ in 0..<3 {   // the best of three, taking turns
            for (chat, count) in [(smallChat, size), (largeChat, size * 8)] {
                let start = threadTime()
                let found = scan(chat).count
                let time = threadTime() - start
                #expect(found == findings(count))
                if count == size { small = min(small, time) } else { large = min(large, time) }
            }
        }
        #expect(large < max(small, 0.002) * 24, "\(size): \(small) s, \(size * 8): \(large) s")
    }

    @Test(.timeLimit(.minutes(2)))
    func longChatWithManyAnswersAndDifferentValues() {
        expectLinear(250, findings: { $0 }) { count in
            let messages = (0..<count).flatMap { n in
                [user("River#\(100_000 + n) ok?", id: "u\(n)"), answer("Your password River#\(100_000 + n) is short.", id: "a\(n)")]
            }
            return Conversation(id: "c", title: "Fake", createdAt: nil, updatedAt: nil, messages: messages)
        }
    }

    @Test(.timeLimit(.minutes(2)))
    func manyValuesInOneAnswerAndOneMessage() {
        expectLinear(500, findings: { $0 }) { count in
            let numbers = (0..<count).map { 100_000 + $0 }
            return chat(user(numbers.map { "River#\($0)" }.joined(separator: "\n")),
                        answer(numbers.map { "password: River#\($0)" }.joined(separator: "\n")))
        }
    }

    @Test(.timeLimit(.minutes(2)))
    func manyNumbersInOneAnswer() {
        expectLinear(500, findings: { $0 }) { count in
            let numbers = (0..<count).map { "A\(10_000_000 + $0)" }
            return chat(user(numbers.joined(separator: " and ")),
                        answer(numbers.map { "passport \($0)" }.joined(separator: "\n")))
        }
    }

    @Test(.timeLimit(.minutes(2)))
    func veryLongValueInARepeatedText() {
        // Every "a-1" can be the start of the long value.
        expectLinear(4_000, findings: { _ in 1 }) { count in
            let value = String(repeating: "a-1-", count: count) + "x"
            return chat(user(String(repeating: "a-1-", count: count * 2) + "x"), answer("password: \(value)"))
        }
    }

    @Test(.timeLimit(.minutes(2)))
    func veryLongValueThatFitsAlmostEverywhere() {
        // The value is only symbols, so it stands alone at every second position.
        expectLinear(4_000, findings: { _ in 1 }) { count in
            chat(user(String(repeating: "-#", count: count * 2)), answer("password: " + String(repeating: "-#", count: count)))
        }
    }

    @Test(.timeLimit(.minutes(2)))
    func overlapRuleWithManyMatches() {
        func time(_ count: Int) -> Double {
            let text = String(repeating: "abc ", count: count)
            var matches: [DetectedMatch] = []
            var start = text.startIndex
            for _ in 0..<count {
                matches.append(DetectedMatch(kind: .password, range: start..<text.index(start, offsetBy: 3)))
                start = text.index(start, offsetBy: 4)
            }
            let before = threadTime()
            #expect(Scanner.removeOverlaps(matches, in: text).count == count)
            return threadTime() - before
        }
        var small = Double.infinity
        var large = Double.infinity
        for _ in 0..<3 {
            small = min(small, time(2_500))
            large = min(large, time(20_000))
        }
        #expect(large < max(small, 0.002) * 24, "2,500: \(small) s, 20,000: \(large) s")
    }

    @Test(.timeLimit(.minutes(2)))
    func sameValueManyTimes() {
        expectLinear(500, findings: { _ in 1 }) { count in
            chat(user(String(repeating: "River#22 ", count: count)), answer(String(repeating: "password: River#22\n", count: count)))
        }
    }

    @Test(.timeLimit(.minutes(2)), arguments: ["_", "*", "“”"])
    func manyMarks(mark: String) {
        // Each pair of marks is removed. In a user message and in an answer.
        func marks(_ count: Int) -> String {
            mark.count == 1 ? String(repeating: mark, count: count)
                : String(repeating: "“", count: count / 2) + String(repeating: "”", count: count / 2)
        }
        for value in ["", "River#22"] {
            func text(_ count: Int) -> String { "Password: " + marks(count / 2) + value + marks(count / 2) }
            func time(_ count: Int) -> Double {
                let (question, reply) = (user(text(count)), answer(text(count)))
                let before = threadTime()
                for example in [chat(question, answer("ok")), chat(user("hi"), reply), chat(question, reply)] {
                    _ = ScanReport(conversations: [example], findings: scan(example))
                }
                return threadTime() - before
            }
            var small = Double.infinity
            var large = Double.infinity
            for _ in 0..<3 {
                small = min(small, time(12_500))
                large = min(large, time(100_000))
            }
            #expect(large < max(small, 0.002) * 24, "\(mark) 12,500: \(small) s, 100,000: \(large) s")
        }
    }

    @Test(.timeLimit(.minutes(2)))
    func longNumberLists() {
        expectLinear(2_000, findings: { _ in 0 }) { count in
            chat(user(String(repeating: "1a 2-3.", count: count)), answer("SSN 123-45-6789, passport A12345678"))
        }
    }
}
