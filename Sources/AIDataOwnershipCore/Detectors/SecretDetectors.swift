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

/// Finds private key blocks like `-----BEGIN RSA PRIVATE KEY-----`.
///
/// If the matching `-----END … PRIVATE KEY-----` line is there, the whole
/// block is reported. If the paste was cut off, just the BEGIN line is.
public struct PrivateKeyDetector: Detector {
    public init() {}

    private static let pattern = try! NSRegularExpression(
        pattern: #"-----BEGIN ((?:[A-Z0-9]+ )*)PRIVATE KEY-----(?:[\s\S]*?-----END \1PRIVATE KEY-----)?"#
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
/// - The value must be at least 6 characters (after removing quotes and
///   ending punctuation like `.` or `,`).
/// - After "is", the value must also contain a digit, a symbol, or a capital
///   letter. That way "the password is incorrect" is not reported.
/// - Obvious placeholders are ignored: `<password>`, `{password}`, `****`,
///   `xxxxxx`, `your_password`, `changeme`, anything containing "example".
///
/// Only the value is reported (not the word "password").
public struct PasswordDetector: Detector {
    public init() {}

    private static let pattern = try! NSRegularExpression(
        pattern: #"\b(passcode|password|passwd|pwd|pass)\b\s*(:|=|\bis\b)\s*(\S+)"#,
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
            let usesIs = nsText.substring(with: result.match.range(at: 2)).lowercased() == "is"

            // Trim quotes and ending punctuation from the value.
            var lower = result.range.lowerBound
            var upper = result.range.upperBound
            while lower < upper, Self.leadingTrim.contains(text[lower]) { lower = text.index(after: lower) }
            while lower < upper, Self.trailingTrim.contains(text[text.index(before: upper)]) { upper = text.index(before: upper) }
            let value = text[lower..<upper]

            guard value.count >= 6, !Self.isPlaceholder(value) else { return nil }
            if usesIs, !Self.looksLikeASecret(value) { return nil }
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

    /// After "is", plain lowercase words are usually English, not passwords.
    static func looksLikeASecret(_ value: Substring) -> Bool {
        value.contains { $0.isNumber || $0.isUppercase || !($0.isLetter) }
    }
}
