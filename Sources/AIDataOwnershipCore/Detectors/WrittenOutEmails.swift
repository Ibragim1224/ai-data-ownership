/// Addresses that are written out, so that programs do not find them:
/// - with brackets: "amy [at] fake-mail [dot] com", "amy(at)fake-mail(dot)com";
/// - in words: "my email is amy at gmail dot com".
///
/// Brackets are a clear sign. Words are not ("look at google dot com"), so
/// they count only with "email", "e-mail" or "mail" shortly before the address,
/// and only for a common mail service. After " at " the dot must be written out
/// too: "I changed my email settings at gmail.com" is an ordinary sentence.
///
/// Every step reads a limited number of characters, so the run time stays linear.
extension EmailDetector {

    /// The "@" of a possible address: "@", "[at]" or " at ".
    struct AtSign {
        enum Form { case symbol, brackets, word }
        let form: Form
        /// With the spaces and brackets around it.
        let range: Range<Int>
        /// Where the search goes on if this is no address.
        let next: Int
    }

    /// One part of an address as it is written, and as it is meant.
    private struct Part {
        var range: Range<Int>
        /// "amy.lee" for "amy [dot] lee".
        var plain: [UInt8] = []
        var hasSeparator = false
    }

    // MARK: - Word lists

    private static let symbols: [String: UInt8] = [
        "at": atSign, "dot": dot, "underscore": underscore, "dash": UInt8(ascii: "-"),
    ]
    private static let brackets: [(open: UInt8, close: UInt8)] = [
        (UInt8(ascii: "["), UInt8(ascii: "]")), (UInt8(ascii: "("), UInt8(ascii: ")")),
        (UInt8(ascii: "{"), UInt8(ascii: "}")), (UInt8(ascii: "<"), UInt8(ascii: ">")),
    ]
    private static let mailServices: Set<String> = [
        "gmail", "outlook", "hotmail", "yahoo", "icloud", "proton", "protonmail", "yandex",
    ]
    /// "Visit us (at) booking.com": these words in front of "(at)" are never a name.
    private static let pronouns: Set<String> = ["me", "us", "him", "her", "them", "it"]
    /// "My email account at yahoo dot com": these words before "at" are no name.
    private static let ordinaryWords: Set<String> = [
        "email", "emails", "mail", "mails", "address", "addresses", "account", "accounts", "inbox", "mailbox",
        "service", "provider", "server", "client", "login", "page", "site", "website", "app", "password", "username",
        "settings", "message", "messages", "people", "team", "someone", "somebody", "anyone", "everyone", "something",
        "me", "us", "you", "him", "her", "them", "it", "this", "that", "one", "mine", "yours",
        "is", "was", "are", "be", "been", "look", "looking", "sign", "signed", "log", "logged", "up", "in", "on", "out",
        "over", "here", "there", "now", "not", "only", "just", "back", "again", "today", "still", "also", "and", "or", "but",
        "work", "works", "working", "home", "free", "safe", "available", "hosted", "registered", "created", "made", "stored",
        "saved", "based", "down", "both", "another", "yesterday", "anymore", "daily", "directly", "alias", "forwarding",
        "notifications", "hacked", "blocked", "open", "opened", "start", "started", "go", "get", "got", "arrived", "sent",
        "received", "stay", "find", "found", "check", "checked", "read", "help",
    ]
    /// "The mail from the guys at yahoo dot com": a thing or a group, no name.
    private static let articles: Set<String> = ["the", "a", "an", "my", "your", "his", "our", "their", "this", "some", "any"]

    private static let maxSpaces = 3
    /// How far "email" can be in front of an address in words.
    private static let maxEmailWordDistance = 40

    // MARK: - Finding the "@"

    static func nextAtSign(from position: Int, in b: [UInt8]) -> AtSign? {
        var i = position
        while i < b.count {
            if b[i] == atSign { return AtSign(form: .symbol, range: i..<i + 1, next: i + 1) }
            if lowercased(b[i]) == UInt8(ascii: "a"), i + 1 < b.count, lowercased(b[i + 1]) == UInt8(ascii: "t") {
                // Back to the start of " [ at": spaces, a bracket, spaces.
                var start = afterSpaces(from: i, step: -1, in: b)
                if start > 0, brackets.contains(where: { $0.open == b[start - 1] }) {
                    start = afterSpaces(from: start - 1, step: -1, in: b)
                }
                if let at = separator(from: start, step: 1, in: b), at.symbol == atSign {
                    return AtSign(form: at.isWord ? .word : .brackets, range: start..<at.end, next: i + 2)
                }
            }
            i += 1
        }
        return nil
    }

    /// "[dot]", "(at)" or " dot " at `start`, read to the right (`step` 1) or to
    /// the left (-1). `end` is its other side. A word needs a space on both sides.
    private static func separator(from start: Int, step: Int, in b: [UInt8]) -> (symbol: UInt8, isWord: Bool, end: Int)? {
        func byte(_ i: Int) -> UInt8? {
            let position = step > 0 ? i : i - 1
            return b.indices.contains(position) ? b[position] : nil
        }
        var i = afterSpaces(from: start, step: step, in: b)
        let hasSpaceBefore = i != start
        let bracket = brackets.first { byte(i) == (step > 0 ? $0.open : $0.close) }
        if bracket != nil { i = afterSpaces(from: i + step, step: step, in: b) }

        let wordStart = i
        while let letter = byte(i), isLetter(letter), abs(i - wordStart) < 11 { i += step }
        let word = String(decoding: b[min(i, wordStart)..<max(i, wordStart)], as: UTF8.self).lowercased()
        guard let symbol = symbols[word] else { return nil }

        if let bracket {
            i = afterSpaces(from: i, step: step, in: b)
            guard byte(i) == (step > 0 ? bracket.close : bracket.open) else { return nil }
            return (symbol, false, afterSpaces(from: i + step, step: step, in: b))
        }
        let end = afterSpaces(from: i, step: step, in: b)
        return hasSpaceBefore && end != i ? (symbol, true, end) : nil
    }

    private static func afterSpaces(from start: Int, step: Int, in b: [UInt8]) -> Int {
        var i = start
        while abs(i - start) < maxSpaces {
            let position = step > 0 ? i : i - 1
            guard b.indices.contains(position), b[position] == 32 || b[position] == 9 else { break }
            i += step
        }
        return i
    }

    // MARK: - One candidate

    /// The address around `at` if a part of it is written out, or `nil`.
    /// - Parameter allowsWords: also read " at " and " dot ", with the strict rules for words.
    static func writtenOutAddress(around at: AtSign, allowsWords: Bool, in b: [UInt8]) -> Range<Int>? {
        // "amy dot lee [at] …": after a clear "[at]" the name can have words too.
        guard let local = localPart(endingAt: at.range.lowerBound, allowsWords: allowsWords || at.form == .brackets, in: b),
              let domainPart = domainPart(startingAt: at.range.upperBound, allowsWords: allowsWords, in: b),
              domainPart.hasSeparator || (at.form == .symbol ? local.hasSeparator : at.form == .brackets),
              let domain = validDomain(domainPart.plain[...]), !isPlaceholder(domain),
              !isStartOfAnotherName(endingAt: domainPart.range.upperBound, in: b),
              !(at.form == .symbol && isAfterAtInBrackets(local.range.lowerBound, in: b)),
              let range = standingAlone(local.range.lowerBound..<domainPart.range.upperBound, at: at.range.lowerBound, in: b)
        else { return nil }

        let name = local.plain.dropFirst(range.lowerBound - local.range.lowerBound)   // without italic marks
        guard isValidLocal(name) else { return nil }
        if at.form == .brackets, pronouns.contains(String(decoding: name, as: UTF8.self).lowercased()) { return nil }
        if allowsWords {
            guard isMailService(domain), hasEmailWord(before: range.lowerBound, in: b),
                  !isOrdinaryWord(name, at: range.lowerBound, in: b) else { return nil }
        }
        return range
    }

    /// "write to me (at) amy.lee+news@fake-mail.com": what looks like the domain
    /// ("amy.lee") is the start of a normal address. That one wins.
    private static func isStartOfAnotherName(endingAt end: Int, in b: [UInt8]) -> Bool {
        // A name has at most 64 characters, so an "@" further away is not its "@".
        let rest = b[end...].prefix(maxLocalLength).prefix(while: isLocalByte)
        return rest.endIndex < b.count && b[rest.endIndex] == atSign
    }

    /// The same seen from the normal address: in "amy [at] fake-mail [dot]
    /// com+bob@fake-site.org" its name is "com+bob". "fake-mail [dot]" belongs to amy.
    private static func isAfterAtInBrackets(_ start: Int, in b: [UInt8]) -> Bool {
        guard let before = separator(from: start, step: -1, in: b) else { return false }
        return before.symbol == atSign && !before.isWord
    }

    private static func localPart(endingAt end: Int, allowsWords: Bool, in b: [UInt8]) -> Part? {
        var part = Part(range: end..<end)
        var start = end
        while true {
            let pieceEnd = start
            while start > 0, isLocalByte(b[start - 1]) {
                start -= 1
                if pieceEnd - start > maxLocalLength { return nil }
            }
            guard start < pieceEnd else { return nil }
            part.plain.insert(contentsOf: b[start..<pieceEnd], at: 0)
            part.range = start..<end
            if part.plain.count > maxLocalLength { return nil }

            guard let separator = separator(from: start, step: -1, in: b), separator.symbol != atSign,
                  allowsWords || !separator.isWord,
                  separator.end > 0, isLocalByte(b[separator.end - 1]) else { return part }
            part.plain.insert(separator.symbol, at: 0)
            part.hasSeparator = true
            start = separator.end
        }
    }

    private static func domainPart(startingAt start: Int, allowsWords: Bool, in b: [UInt8]) -> Part? {
        var part = Part(range: start..<start)
        var end = start
        while true {
            let pieceStart = end
            while end < b.count, isDomainByte(b[end]) {
                end += 1
                if end - pieceStart > maxDomainLength { return nil }
            }
            let runEnd = end
            while end > pieceStart, b[end - 1] == dot { end -= 1 }   // the end of a sentence
            guard end > pieceStart else { return nil }
            part.plain += b[pieceStart..<end]
            part.range = start..<end
            if part.plain.count > maxDomainLength { return nil }

            guard end == runEnd, let separator = separator(from: end, step: 1, in: b), separator.symbol == dot,
                  allowsWords || !separator.isWord,
                  separator.end < b.count, isLetter(b[separator.end]) || isDigit(b[separator.end]),
                  // "… at gmail dot com dot I also …": the address is complete.
                  !allowsWords || !isComplete(part.plain, next: separator.end, in: b) else { return part }
            part.plain.append(dot)
            part.hasSeparator = true
            end = separator.end
        }
    }

    // MARK: - Rules for words

    /// "gmail.com", but not "yahoo.co" before "uk".
    private static func isComplete(_ domain: [UInt8], next: Int, in b: [UInt8]) -> Bool {
        let labels = domain.split(separator: dot)
        guard labels.count == 2 else { return labels.count > 2 }
        guard ["co", "com"].contains(String(decoding: labels[1], as: UTF8.self).lowercased()) else { return true }
        return b[next...].prefix(3).prefix(while: isLetter).count != 2
    }

    /// "gmail.com", "yandex.ru", "yahoo.co.uk".
    private static func isMailService(_ domain: String) -> Bool {
        let labels = domain.split(separator: ".").map(String.init)
        guard mailServices.contains(labels[0]), (2...3).contains(labels[labels.count - 1].count) else { return false }
        return labels.count == 2 || (labels.count == 3 && ["co", "com"].contains(labels[1]))
    }

    /// "email", "e-mail" or "mail" as a word of its own (also "emails"), in the
    /// same sentence.
    private static func hasEmailWord(before start: Int, in b: [UInt8]) -> Bool {
        let mail = Array("mail".utf8)
        var i = start - 1
        var characters = 0   // from `i` to the address. "ж" is one character, but two bytes.
        while i >= 0 {
            if b[i] & 0xC0 != 0x80 { characters += 1 }   // not the second, third or fourth byte of a character
            if characters > maxEmailWordDistance + mail.count { return false }
            // "Here is my mail. Look at …": another sentence.
            if [dot, UInt8(ascii: "!"), UInt8(ascii: "?")].contains(b[i]), isSpace(b[i + 1]) { return false }
            if i + mail.count < start, zip(b[i...], mail).allSatisfy({ lowercased($0) == $1 }) {
                var end = i + mail.count
                if lowercased(b[end]) == UInt8(ascii: "s") { end += 1 }
                var wordStart = i
                if i >= 1, lowercased(b[i - 1]) == UInt8(ascii: "e") {
                    wordStart = i - 1
                } else if i >= 2, b[i - 1] == UInt8(ascii: "-"), lowercased(b[i - 2]) == UInt8(ascii: "e") {
                    wordStart = i - 2
                }
                if !isGlued(endingAt: wordStart, in: b), !isGlued(startingAt: end, in: b) { return true }
            }
            i -= 1
        }
        return false
    }

    /// "sign up at", "my account at", "the guys at", "I'm at".
    private static func isOrdinaryWord(_ name: ArraySlice<UInt8>, at start: Int, in b: [UInt8]) -> Bool {
        guard name.allSatisfy(isLetter) else { return false }
        if ordinaryWords.contains(String(decoding: name, as: UTF8.self).lowercased()) { return true }

        // The rest of "I'm" or "we’re", but not "O'Neil" and not a quote before the whole address.
        let isRest = ["m", "s", "d", "re", "ve", "ll"].contains(String(decoding: name, as: UTF8.self).lowercased())
        for quote in ["'", "’"] where isRest && b[..<start].suffix(quote.utf8.count).elementsEqual(quote.utf8) {
            let before = start - quote.utf8.count
            if before > 0, isLetter(b[before - 1]) { return true }
        }

        let wordEnd = afterSpaces(from: start, step: -1, in: b)
        guard wordEnd < start else { return false }
        let word = b[..<wordEnd].suffix(8).reversed().prefix(while: isLetter).reversed()
        return articles.contains(String(decoding: Array(word), as: UTF8.self).lowercased())
    }

    private static func lowercased(_ byte: UInt8) -> UInt8 { byte >= 65 && byte <= 90 ? byte + 32 : byte }

    // MARK: - Red findings first

    /// True for the forms that were added later: written out, in italics or
    /// with Chinese, Japanese or Korean text around them. They only add
    /// findings: the same text as a password, an account number or anything else
    /// that is red wins, also when only a bold label or an AI answer names it.
    /// - Parameter address: an address that was found, in UTF-8 bytes.
    static func isAddedForm(_ address: Range<Int>, in b: [UInt8]) -> Bool {
        isWordCharacter(endingAt: address.lowerBound, in: b) || isWordCharacter(startingAt: address.upperBound, in: b)
            || !b[address].allSatisfy { isLocalByte($0) || $0 == atSign }
    }

    /// The address around `at` if it is in none of the added forms, or `nil`.
    static func normalAddress(around at: AtSign, in b: [UInt8]) -> Range<Int>? {
        guard at.form == .symbol, let found = address(around: at.range.lowerBound, in: b),
              !isAddedForm(found, in: b) else { return nil }
        return found
    }

    /// True for an address with a written-out part: "k1234567 [at] fake-mail [dot] com".
    static func isWrittenOut(_ value: KnownValue) -> Bool {
        value.kind == .email && plainAddress(value.text) != value.text
    }

    // MARK: - The normal form

    /// "amy@fake-mail.com" for "amy [at] fake-mail [dot] com". Any other address
    /// stays as it is. Used for the mask, and to see that two addresses are the same.
    static func plainAddress(_ value: String) -> String {
        let b = Array(value.utf8)
        var plain: [UInt8] = []
        var i = 0
        while i < b.count {
            if let separator = separator(from: i, step: 1, in: b) {
                plain.append(separator.symbol)
                i = separator.end
            } else {
                plain.append(b[i])
                i += 1
            }
        }
        return String(decoding: plain, as: UTF8.self)
    }
}

/// The added forms are weak forms: the name of `123456789@fake-bank.com` is no
/// account number, but "cuenta bancaria 123456789 [at] fake-bank [dot] com"
/// stays a bank account.
extension EmailDetector: HasWeakForms {
    func clearMatches(in text: String) -> [DetectedMatch] {
        addresses(in: text, onlyNormalForms: true)
    }
}
