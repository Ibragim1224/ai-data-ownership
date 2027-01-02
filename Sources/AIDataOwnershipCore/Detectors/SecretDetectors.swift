import Foundation

// Red-level detectors for secrets: API keys and tokens, private key blocks,
// and passwords written in a chat. All three only report positions; the
// Scanner masks the values (`Masker`), so no secret is ever stored.

/// Runs an NSRegularExpression over `text` and converts each match (or one
/// capture group of it) to a `Range<String.Index>`.
private func ranges(
    of pattern: NSRegularExpression,
    in text: String,
    group: Int = 0
) -> [(match: NSTextCheckingResult, range: Range<String.Index>)] {
    let fullRange = NSRange(location: 0, length: (text as NSString).length)
    return pattern.matches(in: text, range: fullRange).compactMap { match in
        Range(match.range(at: group), in: text).map { (match, $0) }
    }
}

// MARK: - API keys and tokens

/// Finds API keys and tokens by their well-known prefixes.
///
/// | Service   | Looks like                                 |
/// |-----------|--------------------------------------------|
/// | OpenAI    | `sk-…`, `sk-proj-…` (20+ chars after prefix) |
/// | Anthropic | `sk-ant-…` (20+ chars after prefix)        |
/// | GitHub    | `ghp_` / `gho_` + 36 chars, `github_pat_…` |
/// | Slack     | `xoxa-`, `xoxb-`, `xoxp-`, `xoxo-`, `xoxs-`, `xoxr-` |
/// | AWS       | `AKIA` + 16 uppercase letters/digits       |
/// | Google    | `AIza` + 35 chars                          |
/// | Stripe    | `sk_live_…`, `rk_live_…`                   |
///
/// A key must not be glued to other letters or digits (so a prefix in the
/// middle of a longer word is ignored).
///
/// More services are in MoreAPIKeys.swift, and also `NamedAPIKeyDetector` for random
/// values behind a name (`api_key: 888ca15d…`).
public struct APIKeyDetector: Detector {
    public init() {}

    private static let pattern = try! NSRegularExpression(pattern: [
        #"sk-(?:ant-|proj-)?[A-Za-z0-9_\-]{20,}"#,      // OpenAI, Anthropic
        #"gh[po]_[A-Za-z0-9]{36}"#,                      // GitHub classic tokens
        #"github_pat_[A-Za-z0-9_]{22,}"#,                // GitHub fine-grained tokens
        #"xox[abposr]-[A-Za-z0-9\-]{10,}"#,             // Slack
        #"AKIA[A-Z0-9]{16}"#,                            // AWS access key ID
        #"AIza[A-Za-z0-9_\-]{35}"#,                     // Google API key
        #"[sr]k_live_[A-Za-z0-9]{16,}"#,                 // Stripe live keys
    ].map { "(?:\($0))" }.joined(separator: "|")
        .wrappedInWordGuards())

    public func detect(in text: String) -> [DetectedMatch] {
        // The longest value wins: "xoxe.xoxp-…" is one token and not "xoxp-…".
        var found: [Range<String.Index>] = []
        for range in (ranges(of: Self.pattern, in: text).map(\.range) + Self.moreKeys(in: text))
            .sorted(by: { ($0.lowerBound, $1.upperBound) < ($1.lowerBound, $0.upperBound) }) {
            if let last = found.last, range.lowerBound < last.upperBound {
                if text[range].utf8.count > text[last].utf8.count { found[found.count - 1] = range }
            } else {
                found.append(range)
            }
        }
        return found.map { DetectedMatch(kind: .apiKey, range: $0) }
    }
}

private extension String {
    /// Adds "not glued to a letter, digit, _ or -" on both sides.
    func wrappedInWordGuards() -> String {
        #"(?<![A-Za-z0-9_\-])(?:"# + self + #")(?![A-Za-z0-9_\-])"#
    }
}

// MARK: - Private keys

/// Finds private key blocks like `-----BEGIN RSA PRIVATE KEY-----` and
/// PGP blocks like `-----BEGIN PGP PRIVATE KEY BLOCK-----`.
///
/// If the matching `-----END … PRIVATE KEY-----` line is there, the whole
/// block is reported. If the paste was cut off, just the BEGIN line is.
public struct PrivateKeyDetector: Detector {
    public init() {}

    /// Longest key body we look through for the END line. A 4096-bit PGP
    /// secret key is about 7,000 characters, so this leaves plenty of room.
    static let maxBodyLength = 20_000

    // The body may only contain characters that appear in real key blocks:
    // base64 (A-Z a-z 0-9 + / =), whitespace, and the few symbols used in
    // header lines like "Proc-Type: 4,ENCRYPTED" or "Version: GnuPG v2".
    // Together with the length limit this keeps the search fast: with many
    // BEGIN lines and no END line, each BEGIN looks ahead at most
    // `maxBodyLength` characters instead of to the end of the whole text.
    // Group 1 = key type ("RSA ", "PGP ", ...), group 2 = " BLOCK" or "".
    private static let pattern = try! NSRegularExpression(
        pattern: #"-----BEGIN ((?:[A-Z0-9]+ )*)PRIVATE KEY((?: BLOCK)?)-----"#
            + #"(?:[A-Za-z0-9+/=\s:,.()\-]{0,\#(maxBodyLength)}?-----END \1PRIVATE KEY\2-----)?"#
    )

    public func detect(in text: String) -> [DetectedMatch] {
        ranges(of: Self.pattern, in: text).map { DetectedMatch(kind: .privateKey, range: $0.range) }
    }
}

// MARK: - Passwords

/// Finds passwords typed into a chat, like "my password is Hunter22!",
/// `PASSWORD=s3cr3t-value` or `"password": "River#22"`.
///
/// Forms (all only report the value, never the word "password"):
/// 1. Word + separator + value: a password word (password, passwords,
///    passwd, passcode, pwd, pass, pw; any case), then `:`, `=`, "is",
///    "is:", "is -", " - " or "->", then the value. The word may be in quotes
///    (`"password": …`, a JSON or YAML key) and may follow `_` or a digit
///    (`DB_PASSWORD=`) but not a letter (so "compass: north" is ignored).
///    A value in quotes may contain spaces and ends at the closing quote on
///    the same line (see PasswordValueReading.swift for `\"` and missing
///    quotes); otherwise the value ends at the first space.
/// 2. Word + space + value: `password River#22`, `pw River#22`.
/// 3. Value first: `River#22 is my password`, `I use River#22 as my password`.
///    "password" must end the phrase ("... as my password manager" is ignored).
/// 4. Value on the next line, after `Password:` and a line break. That line
///    must be a single token.
/// 5. Spanish and Russian password words, and "es" or "это" after an English
///    one. They have their own rules, see PasswordSpanishRussian.swift.
/// 6. Links and commands: `postgres://admin:River#22@db`, `mysql -pRiver22x`,
///    see PasswordsInLinksAndCommands.swift.
///
/// When the value is itself a name with a value (`password DB_PASSWORD=River#22`,
/// `password=River#22 is my password`), only the inner value is reported.
///
/// Rules for the value:
/// - At least 6 characters (after removing quotes and ending punctuation).
/// - In form 1 with `:` or `=` and a long word, any such value counts.
/// - "Strict" (after "is", " - ", "->", and after the short words `pwd`, `pass`,
///   `pw`): the value must also contain a digit, a symbol, or a capital letter,
///   so "the password is incorrect" and "PWD = status(i think" are ignored.
///   A hyphen or brackets alone don't count as the symbol ("case-sensitive").
/// - Form 2 is strict too, and a value made only of letters must mix capitals
///   and small letters after the first letter ("RiverSide" counts, but title
///   words like "Manager" or "RESET" and contractions like "wasn't" don't).
///   `pass` and `pwd` never use form 2 (they are common English and shell words).
/// - Forms 3 and 4 need a digit or a symbol (a capital letter is not enough).
/// - Obvious placeholders are ignored: `<password>`, `{password}`, `****`,
///   `xxxxxx`, `your_password`, `changeme`, anything containing "example".
/// - Code type words are ignored as the whole value: `password: string`,
///   `password: Boolean`, `password = null` (from code or database schemas).
/// - The value must be on the same line, except in form 4.
/// - In forms 1 and 2, a value without quotes that looks like code is ignored:
///   a function call (`input("Enter`), an index or generic type
///   (`os.environ["PW"]`, `Optional[str]`) or a dotted name like `self.password`.
/// - After "is", ordinary state words like "Expired", "SHA256" or "too" are
///   ignored as the value ("the password is SHA256 hashed"). The next word
///   counts only when the value is letters only ("the password is Really too
///   short"); "my password is River#22 too" is still reported.
public struct PasswordDetector: Detector {
    public init() {}

    /// The password words. Longer words come first so "pwd" is not read as "pw".
    static let words = "(passcode|passwords?|passwd|pwd|pass|pw)"

    // Forms 1 and 2, up to the start of the value. Group 1 = word, group 2 =
    // separator ("" = only spaces). `rawValue` then reads the value.
    // `(?<![A-Za-z])` instead of `\b`: `\b` fails after "_" (DB_PASSWORD).
    // `[ \t]*` instead of `\s*`: never jump to the next line for the value.
    // After "is", a ":" or "-" is a separator only if it touches "is" or has a
    // space, a quote or a bracket after it (is :"River#22"). In "my password is
    // -Fake99x" it belongs to the value.
    // `(?<=[ \t])` is the "only spaces" separator: it needs at least one space.
    // `[ \t]*+` is possessive (never gives spaces back). With a plain `[ \t]*`
    // on both sides of the empty separator, "password" + N spaces + a line
    // break could be split N*N/2 ways before failing, which is quadratic.
    private static let keyPattern = try! NSRegularExpression(
        pattern: #"(?<![A-Za-z])"# + words + #"\b["']?[ \t]*+"#
            + #"(:|=|\bis\b(?:[ \t]*+->|[:\-]|[ \t]++[:\-](?=[ \t"'`(\[{“”„‘’«»]))?|->|-(?=[ \t])|(?<=[ \t]))"#
            + #"[ \t]*+(?=\S)"#,
        options: [.caseInsensitive]
    )

    // Form 3. Group 1 = value. Up to one extra word before "password"
    // ("is my wifi password"). The last lookahead means: after "password"
    // comes punctuation, a line break or the end, not another word.
    private static let valueFirstPattern = try! NSRegularExpression(
        pattern: #"(?<!\S)(\S{1,200})[ \t]+(?:is|as)[ \t]+(?:(?:my|our|the|your)[ \t]+)?"#
            + #"(?:[A-Za-z]{1,20}[ \t]+)?password(?![ \t]*[^\s\p{P}])"#,
        options: [.caseInsensitive]
    )

    // Form 4. Group 2 = value: the whole next line, one token without spaces.
    // It is only looked at (`(?=…)`), so it can be the word of the next match:
    // "Password:", "Passcode:" and the value on three lines.
    private static let nextLinePattern = try! NSRegularExpression(
        pattern: #"(?<![A-Za-z])"# + words + #"\b["']?[ \t]*:[ \t]*\r?\n[ \t]*(?=(\S{6,200})[ \t]*(?![^\r\n]))"#,
        options: [.caseInsensitive]
    )

    /// Shorter values are never reported.
    static let minimumLength = 6

    /// Characters stripped from the start/end of a value: quotes and
    /// sentence punctuation. "!" and "?" are kept because passwords often end
    /// with them ("Password123!").
    private static let leadingTrim: Set<Character> = ["\"", "'", "`", "("]
    static let trailingTrim: Set<Character> = ["\"", "'", "`", ".", ",", ";", ":", ")"]

    public func detect(in text: String) -> [DetectedMatch] {
        let nsText = text as NSString
        var found: [RawValue] = []
        var laterInAList: [RawValue] = []   // "Blue!44" in "?password=River22x&password2=Blue!44"

        // Forms 1 and 2. A password word inside a value that was already read
        // is not a new start, unless the value begins with it: "DB_PASSWORD=x"
        // is the name of a value. At most three names are followed in one
        // piece of text, so "pw:pw:pw:…" is not read again and again.
        var readUntil = text.startIndex
        var farthestEnd = text.startIndex
        var namesInside = 0
        // The value that was read last, and if it is only a password word that
        // can be the start of the next match (see below).
        var lastEnd = text.startIndex
        var allowsStrong = false          // before ":", "=" or "is"
        var allowsWeak = false            // before only spaces, "-" or "->"
        var lastValueIsPlain = false
        for result in ranges(of: Self.keyPattern, in: text) {
            let word = nsText.substring(with: result.match.range(at: 1)).lowercased()
            let separator = nsText.substring(with: result.match.range(at: 2)).lowercased()
            let onlySpaces = separator.isEmpty
            let isWeak = onlySpaces || separator == "-" || separator == "->"
            let startsInLastValue = result.range.lowerBound < lastEnd
            let lastValueIsWord = startsInLastValue && (isWeak ? allowsWeak : allowsStrong)
            guard result.range.lowerBound >= readUntil || lastValueIsWord else { continue }
            // "River22x" in "?password=River22x&next=1", a part of a link.
            let part = Self.partOfAList(at: result.range.upperBound, ofNameAt: result.range.lowerBound, in: text)
            let raw = part?.value ?? Self.rawValue(at: result.range.upperBound, in: text)
            laterInAList += part?.otherSecrets ?? []

            // In "password: pw: Password is FakePass1" each word is the value of
            // the word before it. The last one stands before the real value.
            // With only spaces or a dash after the word this is less clear: in
            // "PASSWORD=password PORT=5432" the value is "password". So there it
            // needs another password word before it ("pw: pass: password River#22")
            // or an arrow ("password is -> password River#22").
            let valueWord = Self.passwordWord(in: raw.range, of: text)
            let isThirdWord = startsInLastValue && raw.range.lowerBound >= lastEnd
            let isArrow = separator.hasPrefix("is") && separator.hasSuffix("->")
            let isClear = valueWord != nil && (isThirdWord || isArrow)
            allowsStrong = isClear || valueWord == .plain
            allowsWeak = isClear || (valueWord == .plain && onlySpaces)
            let replacesLastValue = lastValueIsWord && lastValueIsPlain
            lastValueIsPlain = valueWord == .plain
            lastEnd = raw.range.upperBound

            namesInside = raw.range.lowerBound < farthestEnd ? namesInside + 1 : 0
            farthestEnd = max(farthestEnd, raw.range.upperBound)
            // "pwd" and "pass" with only spaces after them never have a value, so
            // a key in any case can come next: "password Pass Password:River#22".
            let shortWord = word == "pwd" || word == "pass" || word == "pw"
            let hasNoValue = onlySpaces && (word == "pwd" || word == "pass")
            if namesInside >= 3
                || Self.valueStart(afterKeyAt: raw.range.lowerBound, in: text, anyCase: hasNoValue) == nil {
                readUntil = raw.range.upperBound
            }
            if hasNoValue { continue }

            guard let range = Self.trimmed(raw.range, in: text) else { continue }
            var value = text[range]
            // The mark in "is -Fake99x" is reported, but the rules below look
            // at the text after it ("is -Expired", "is :sunshine").
            if separator == "is", range.lowerBound == raw.range.lowerBound, value.first == "-" || value.first == ":" {
                value = value.dropFirst()
                if Self.isPlaceholder(value) || Self.isCodeTypeWord(value) { continue }
            }
            // After "is" (or a dash) we use a stricter rule on purpose: people
            // write "my password is sunshine" but also "the password is
            // incorrect" or "the password is required". We cannot tell those
            // apart, so an all-lowercase word there is NOT reported. This
            // misses some weak real passwords, but avoids many false alarms.
            // The short words "pwd", "pass" and "pw" get the same rule because
            // they are also ordinary words ("pwd" is a Linux command, "pass"
            // an English verb). With "password:" or "password=" any value of
            // 6+ characters counts.
            let strict = shortWord || !(separator == ":" || separator == "=")
            // In a list the whole text decides, so "Pwd=sunshine;Encrypt=True" counts.
            let whole = part.map { text[$0.whole] } ?? value
            if strict, !Self.looksLikeASecret(whole) { continue }
            if onlySpaces, Self.isPlainWord(value) || value.contains("://") { continue }
            // Code that reads or passes a password (`password = input(...)`,
            // `password = os.environ["X"]`, `password: Optional[str]`). Only
            // for values without quotes: `password = "River#22"` is real.
            let quoted = text[raw.range].first.map { $0 == "\"" || $0 == "'" } ?? false
            if !quoted, Self.looksLikeCode(whole) { continue }
            // "the password is Expired", "the password is SHA256 hashed".
            // The next word only counts when the value is letters only
            // ("the password is Really too short"): a value with a digit or a
            // symbol is reported even before a state word ("River#22 too").
            if separator.hasPrefix("is"),
               Self.isStateWord(value)
                || (value.allSatisfy(\.isLetter) && Self.isStateWord(Self.nextWord(after: NSRange(raw.range, in: text), in: nsText))) {
                continue
            }
            // "password: passcode is River#22": "passcode" was not the password.
            if replacesLastValue, let last = found.last, last.range.upperBound > result.range.lowerBound {
                found.removeLast()
            }
            found.append(RawValue(range: range, isQuoted: raw.isQuoted))
        }

        // Forms 3 and 4: the value needs a digit or a symbol.
        for (pattern, group) in [(Self.valueFirstPattern, 1), (Self.nextLinePattern, 2)] {
            for result in ranges(of: pattern, in: text, group: group) {
                guard let range = Self.trimmed(result.range, in: text) else { continue }
                let value = text[range]
                if !Self.hasDigitOrSymbol(value) || value.contains("://") { continue }
                found.append(RawValue(range: range, isQuoted: false))
            }
        }

        // Spanish and Russian words (PasswordSpanishRussian.swift). They only
        // add values: in "contraseña: DB_PASSWORD=River#22" the English form
        // already found the exact value, so it stays as it is.
        let spanishAndRussian = Self.spanishAndRussianValues(in: text).compactMap { range -> Range<String.Index>? in
            guard let part = Self.partOfAList(at: range.lowerBound, in: text) else { return range }
            laterInAList += part.otherSecrets
            return Self.trimmed(part.value.range, in: text)
        }
        let known = Self.withoutOverlaps(Self.withoutKeyNames(found + laterInAList, in: text))
        let added = Self.withoutKnown(
            Self.cut(spanishAndRussian, before: known, in: text) + Self.linkAndCommandValues(in: text), known: known)

        return Self.withoutOverlaps(known + added).map { DetectedMatch(kind: .password, range: $0) }
    }

    /// "Kot!55x&client_secret=Blue!44" behind "contrasena=" in a link, when
    /// "Blue!44" is known: the value ends before the next part, "Kot!55x".
    private static func cut(
        _ ranges: [Range<String.Index>], before known: [Range<String.Index>], in text: String
    ) -> [Range<String.Index>] {
        var index = 0
        return ranges.sorted { $0.lowerBound < $1.lowerBound }.map { range in
            while index < known.count, known[index].lowerBound <= range.lowerBound { index += 1 }
            guard index < known.count, known[index].lowerBound < range.upperBound,
                  let end = text[range.lowerBound..<known[index].lowerBound].firstIndex(where: { $0 == "&" || $0 == ";" }),
                  text[range.lowerBound..<end].count >= minimumLength else { return range }
            return range.lowerBound..<end
        }
    }

    /// The ranges that share no text with `known` (sorted, no overlaps). Both
    /// lists are read once from left to right, so many values stay fast.
    private static func withoutKnown(
        _ ranges: [Range<String.Index>], known: [Range<String.Index>]
    ) -> [Range<String.Index>] {
        var index = 0
        return ranges.sorted { $0.lowerBound < $1.lowerBound }.filter { range in
            while index < known.count, known[index].upperBound <= range.lowerBound { index += 1 }
            return index == known.count || range.upperBound <= known[index].lowerBound
        }
    }

    /// Removes quotes and ending punctuation from a value and drops values
    /// that are too short, placeholders or code type words.
    /// `extra` characters are removed from both ends too.
    static func trimmed(
        _ range: Range<String.Index>, in text: String, alsoTrimming extra: Set<Character> = []
    ) -> Range<String.Index>? {
        var lower = range.lowerBound
        var upper = range.upperBound
        while lower < upper, leadingTrim.contains(text[lower]) || extra.contains(text[lower]) {
            lower = text.index(after: lower)
        }
        while lower < upper {
            let last = text.index(before: upper)
            guard trailingTrim.contains(text[last]) || extra.contains(text[last]) else { break }
            upper = last
        }
        let value = text[lower..<upper]
        guard value.count >= minimumLength, !isPlaceholder(value), !isCodeTypeWord(value) else { return nil }
        return lower..<upper
    }

    /// The same value can be found by two forms (or the same text twice):
    /// keep one range per place, the earliest and then the longest.
    private static func withoutOverlaps(_ ranges: [Range<String.Index>]) -> [Range<String.Index>] {
        let sorted = ranges.sorted { a, b in
            a.lowerBound != b.lowerBound ? a.lowerBound < b.lowerBound : a.upperBound > b.upperBound
        }
        var kept: [Range<String.Index>] = []
        for range in sorted where kept.last.map({ range.lowerBound >= $0.upperBound }) ?? true {
            kept.append(range)
        }
        return kept
    }

    /// True for template values that are clearly not a real password.
    static func isPlaceholder(_ value: Substring) -> Bool {
        let lower = value.lowercased()
        if lower.hasPrefix("<") && lower.hasSuffix(">") { return true }   // <password>
        if lower.hasSuffix("}") && (lower.hasPrefix("{") || lower.hasPrefix("${")) { return true } // {pw}, ${PW}
        if Set(lower).isSubset(of: ["*"]) || Set(lower).isSubset(of: ["x"]) || Set(lower).isSubset(of: ["."]) { return true }
        if lower.contains("example") { return true }
        // Whole-value template words. (A real password like "Password123!"
        // still counts, so these must match the entire value.)
        let templates: Set<String> = ["password", "passwd", "your_password", "yourpassword",
                                      "your-password", "placeholder", "changeme"]
        return templates.contains(lower)
    }

    /// Type names from code and database schemas, like
    /// `entity "User" { password: string }`. Never real passwords.
    private static let codeTypeWords: Set<String> = [
        "string", "str", "varchar", "char", "text", "int", "integer", "bool", "boolean",
        "null", "nil", "none", "undefined", "true", "false", "required", "optional",
        "hidden", "hashed", "secretstr", "secretstring", "securestring",
    ]

    /// True when the whole value is a code type word (any case). A trailing
    /// "?" or "!" (Swift/TypeScript optionals) is ignored for this check.
    static func isCodeTypeWord(_ value: Substring) -> Bool {
        var lower = value.lowercased()
        while let last = lower.last, last == "?" || last == "!" { lower.removeLast() }
        return codeTypeWords.contains(lower)
    }

    // MARK: Code and ordinary sentences (#54)

    /// A name like `getpass` or a dotted chain like `os.environ`.
    private static let identifierChain = #"[A-Za-z_][A-Za-z0-9_]*(?:\.[A-Za-z_][A-Za-z0-9_]*)*"#

    /// Values that are code, not a password. The whole pattern is anchored at
    /// the start of the value, so each check is short.
    /// 1. A function call: `input("Enter`, `getpass.getpass()`, `read(user)`.
    ///    A digit right after "(" is not code (`Hunter(22)` could be a password).
    /// 2. An index or a generic type: `os.environ["DB_PASSWORD"]`, `x[0]`,
    ///    `Optional[str]`, `List[str]`.
    /// 3. A dotted name that starts with a usual code object: `self.password`,
    ///    `config.password`, `process.env.DB_PASSWORD`.
    private static let codePattern = try! NSRegularExpression(pattern: [
        identifierChain + #"\((?:\)|"|'|[A-Za-z_]|$)"#,
        identifierChain + #"\[(?:"[^"\]]*"|'[^'\]]*'|[0-9]+|[A-Za-z_][A-Za-z0-9_.]*)(?:\]|,|\[|$)"#,
        #"(?:self|this|os|env|process|config|settings|args|request|params|form|user|data)"#
            + #"(?:\.[A-Za-z_][A-Za-z0-9_]*)+$"#,
    ].map { "^(?:\($0))" }.joined(separator: "|"))

    /// True when an unquoted value looks like code (see `codePattern`).
    static func looksLikeCode(_ value: Substring) -> Bool {
        // A password is never this long; the limit keeps the check cheap.
        let head = String(value.prefix(300))
        let range = NSRange(location: 0, length: (head as NSString).length)
        return codePattern.firstMatch(in: head, range: range) != nil
    }

    /// Words that describe a password instead of being one, in sentences like
    /// "the password is Expired" or "the password is SHA256 hashed".
    private static let stateWords: Set<String> = [
        "hashed", "encrypted", "salted", "stored", "saved", "expired", "invalid", "valid",
        "wrong", "correct", "incorrect", "too", "not", "required", "missing", "weak", "strong",
        "sha1", "sha256", "sha512", "md5", "bcrypt", "argon2", "pbkdf2", "scrypt", "plaintext",
    ]

    /// True when the whole token (any case, without quotes and ending
    /// punctuation) is a state word. "Expired2024!" is not: it only starts with one.
    /// Words joined by "-" count when every part is a state word ("Bcrypt-Encrypted").
    static func isStateWord(_ token: Substring) -> Bool {
        var start = token.startIndex
        var end = token.endIndex
        while start < end, leadingTrim.contains(token[start]) { start = token.index(after: start) }
        while start < end, trailingTrim.contains(token[token.index(before: end)]) || "!?".contains(token[token.index(before: end)]) {
            end = token.index(before: end)
        }
        let parts = token[start..<end].lowercased().split(separator: "-", omittingEmptySubsequences: false)
        return parts.allSatisfy { stateWords.contains(String($0)) }
    }

    /// The next word after `range` on the same line (at most 40 characters
    /// are read), or "" if the line ends first.
    private static func nextWord(after range: NSRange, in text: NSString) -> Substring {
        let start = range.location + range.length
        let length = min(40, text.length - start)
        guard length > 0 else { return "" }
        let tail = text.substring(with: NSRange(location: start, length: length))
        let afterSpaces = tail.drop { $0 == " " || $0 == "\t" }
        guard afterSpaces.count < tail.count else { return "" }   // the word must be separated by a space
        return afterSpaces.prefix { !$0.isWhitespace }
    }

    /// Characters that join or wrap plain words; they don't make a value look secret.
    private static let plainSymbols: Set<Character> = ["-", "(", ")", "[", "]"]

    /// After "is", plain lowercase words are usually English, not passwords.
    ///
    /// A value counts as a secret if it has a digit, a capital letter, or a
    /// symbol. Hyphens and brackets don't count as the symbol: they join or
    /// wrap plain words ("case-sensitive", "read-only", "status(i"). Spaces
    /// (inside a quoted value) and apostrophes don't count either.
    static func looksLikeASecret(_ value: Substring) -> Bool {
        value.contains { $0.isNumber || $0.isUppercase || isSecretSymbol($0) }
    }

    /// Stricter check for the value-first and next-line forms: a digit or a
    /// symbol. A capital letter alone is not enough there ("Thanks").
    static func hasDigitOrSymbol(_ value: Substring) -> Bool {
        value.contains { $0.isNumber || isSecretSymbol($0) }
    }

    /// A symbol that makes a value look like a secret. Apostrophes don't
    /// count: they are part of English words ("wouldn't").
    static func isSecretSymbol(_ c: Character) -> Bool {
        !c.isLetter && !c.isNumber && !c.isWhitespace && !plainSymbols.contains(c) && c != "'" && c != "’"
    }

    /// True for an ordinary word: only letters (and apostrophes), and no
    /// mix of capital and small letters after the first letter. "Manager",
    /// "RESET" and "wasn't" are plain words; "RiverSide" is not.
    static func isPlainWord(_ value: Substring) -> Bool {
        let letters = value.filter { $0 != "'" && $0 != "’" }
        guard !letters.isEmpty, letters.allSatisfy(\.isLetter) else { return false }
        let rest = letters.dropFirst()
        return !(rest.contains(where: \.isUppercase) && letters.contains(where: \.isLowercase))
    }
}
