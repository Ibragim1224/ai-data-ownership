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
        ranges(of: Self.pattern, in: text).map { DetectedMatch(kind: .apiKey, range: $0.range) }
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

/// Finds passwords typed into a chat, like "my password is Hunter22!" or
/// `PASSWORD=s3cr3t-value`.
///
/// Rules:
/// - A password word (password, passwd, pwd, pass, passcode; any case),
///   then `:`, `=`, or the word "is", then a value with no spaces.
///   The word may follow `_` or a digit (`DB_PASSWORD=`, `user_password:`)
///   but not a letter (so "compass: north" is ignored).
/// - The value must be on the same line: "Password:\nThanks" is not a match.
/// - The value must be at least 6 characters (after removing quotes and
///   ending punctuation like `.` or `,`).
/// - After "is", or after the short words `pwd` / `pass`, the value must also
///   contain a digit, a symbol, or a capital letter. That way "the password is
///   incorrect" and Linux notes like "PWD = status(i think" are not reported.
///   A hyphen or brackets alone don't count as the symbol ("case-sensitive").
/// - Obvious placeholders are ignored: `<password>`, `{password}`, `****`,
///   `xxxxxx`, `your_password`, `changeme`, anything containing "example".
/// - Code type words are ignored as the whole value: `password: string`,
///   `password: Boolean`, `password = null` (from code or database schemas).
///
/// Only the value is reported (not the word "password").
public struct PasswordDetector: Detector {
    public init() {}

    // `(?<![A-Za-z])` instead of `\b`: `\b` fails after "_" (DB_PASSWORD).
    // `[ \t]*` instead of `\s*`: never jump to the next line for the value.
    private static let pattern = try! NSRegularExpression(
        pattern: #"(?<![A-Za-z])(passcode|password|passwd|pwd|pass)\b[ \t]*(:|=|\bis\b)[ \t]*(\S+)"#,
        options: [.caseInsensitive]
    )

    /// Characters stripped from the start/end of a value: quotes and
    /// sentence punctuation. "!" and "?" are kept because passwords often end
    /// with them ("Password123!").
    private static let leadingTrim: Set<Character> = ["\"", "'", "`", "("]
    private static let trailingTrim: Set<Character> = ["\"", "'", "`", ".", ",", ";", ":", ")"]

    public func detect(in text: String) -> [DetectedMatch] {
        let nsText = text as NSString
        return ranges(of: Self.pattern, in: text, group: 3).compactMap { result in
            let word = nsText.substring(with: result.match.range(at: 1)).lowercased()
            let usesIs = nsText.substring(with: result.match.range(at: 2)).lowercased() == "is"

            // Trim quotes and ending punctuation from the value.
            var lower = result.range.lowerBound
            var upper = result.range.upperBound
            while lower < upper, Self.leadingTrim.contains(text[lower]) { lower = text.index(after: lower) }
            while lower < upper, Self.trailingTrim.contains(text[text.index(before: upper)]) { upper = text.index(before: upper) }
            let value = text[lower..<upper]

            guard value.count >= 6, !Self.isPlaceholder(value), !Self.isCodeTypeWord(value) else { return nil }
            // After "is" we use a stricter rule on purpose: people write
            // things like "my password is sunshine" but also "the password is
            // incorrect" or "the password is required". We cannot tell those
            // apart, so an all-lowercase word after "is" is NOT reported.
            // This misses some weak real passwords, but avoids many false
            // alarms. The short words "pwd" and "pass" get the same rule,
            // because they are also ordinary words ("pwd" is a Linux command,
            // "pass" an English verb). With "password:" or "password=" any
            // value of 6+ characters counts.
            let strict = usesIs || word == "pwd" || word == "pass"
            if strict, !Self.looksLikeASecret(value) { return nil }
            return DetectedMatch(kind: .password, range: lower..<upper)
        }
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
        "hidden", "hashed",
    ]

    /// True when the whole value is a code type word (any case). A trailing
    /// "?" or "!" (Swift/TypeScript optionals) is ignored for this check.
    static func isCodeTypeWord(_ value: Substring) -> Bool {
        var lower = value.lowercased()
        while let last = lower.last, last == "?" || last == "!" { lower.removeLast() }
        return codeTypeWords.contains(lower)
    }

    /// After "is", plain lowercase words are usually English, not passwords.
    ///
    /// A value counts as a secret if it has a digit, a capital letter, or a
    /// symbol. Hyphens and brackets don't count as the symbol: they join or
    /// wrap plain words ("case-sensitive", "read-only", "status(i").
    static func looksLikeASecret(_ value: Substring) -> Bool {
        let plainSymbols: Set<Character> = ["-", "(", ")", "[", "]"]
        return value.contains { $0.isNumber || $0.isUppercase || (!$0.isLetter && !plainSymbols.contains($0)) }
    }
}
