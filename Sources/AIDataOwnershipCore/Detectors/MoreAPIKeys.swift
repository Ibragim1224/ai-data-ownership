import Foundation

// API keys and tokens that the short list in `APIKeyDetector` does not know:
//
// 1. Keys with a clear shape: "glpat-…", "hf_…", a Slack or Discord webhook
//    link, a JSON Web Token.
// 2. Random values behind a name: "api_key: 888ca15d83733f8d3cdee5f59b82e69c",
//    "Authorization: Bearer …". The value alone could be anything, so the name
//    must be there.
//
// Both need a value that looks random. "hf_xxxxxxxx" and "YOUR_API_KEY" are
// examples from instructions.

extension APIKeyDetector {
    /// Everything this file finds, in no special order. Values can overlap.
    static func moreKeys(in text: String) -> [Range<String.Index>] {
        var found: [Range<String.Index>] = []
        for part in partsWithLongValues(of: text) { found += keys(in: text, part) }
        return found
    }

    /// Every key is at least 16 characters long and has no spaces. Most messages
    /// have no such value, so only the parts around long values are searched.
    /// `before` is enough space for the name in front of the value.
    static func partsWithLongValues(of text: String, before: Int = 250) -> [NSRange] {
        var parts: [NSRange] = []
        var length = 0, end = 0
        func close() {
            if length >= 16 {
                let start = max(0, end - length - before)
                if let last = parts.last, start <= last.location + last.length {
                    parts[parts.count - 1].length = end - last.location
                } else {
                    parts.append(NSRange(location: start, length: end - start))
                }
            }
            length = 0
        }
        for unit in text.utf16 {
            switch unit {
            // Letters, digits and + - . / _ ~ = : %
            case 0x30...0x3A, 0x41...0x5A, 0x61...0x7A, 0x2B, 0x2D...0x2F, 0x5F, 0x7E, 0x3D, 0x25: length += 1
            default: close()
            }
            end += 1
        }
        close()
        return parts
    }

    private static func keys(in text: String, _ part: NSRange) -> [Range<String.Index>] {
        // The rules can look at the characters around the part.
        func matches(_ rule: NSRegularExpression) -> [NSTextCheckingResult] {
            rule.matches(in: text, options: [.withTransparentBounds], range: part)
        }
        var found: [Range<String.Index>] = []
        for match in matches(shapes) {
            // The only group that took part, or the whole match.
            let group = (1..<match.numberOfRanges).first { match.range(at: $0).location != NSNotFound } ?? 0
            if let range = Range(match.range(at: group), in: text), !isExample(text[range]) { found.append(range) }
        }
        for match in matches(awsPair) + matches(awsSecret) {
            if let range = Range(match.range(at: 1), in: text), !isExample(text[range]) { found.append(range) }
        }
        for match in matches(telegram) {
            guard let range = Range(match.range(at: 1), in: text), !isExample(text[range]) else { continue }
            let before = text[..<range.lowerBound].suffix(100).lowercased()
            if text[range].contains(":AA") || before.contains("bot") || before.contains("token") || before.contains("telegram") { found.append(range) }
        }
        for match in matches(named) + matches(authorization) {
            if let range = Range(match.range(at: 1), in: text), looksRandom(text[range]) { found.append(range) }
        }
        return found
    }

    // MARK: 1. Keys with a clear shape

    /// There are no official lengths for most of them, so each one has only a
    /// minimum length.
    private static let shapes = try! NSRegularExpression(
        pattern: #"(?<![A-Za-z0-9_\-])(?:"# + [
            #"gh[pousr]_[A-Za-z0-9]{36,}"#,                                          // GitHub
            #"ghs_[A-Za-z0-9_\-]{10,}\.[A-Za-z0-9_.\-]{20,1000}[A-Za-z0-9_\-]"#,     // GitHub Actions, since 2026
            #"gl(?:pat|dt|rt|rtr|cbt|ptt|ft|imt|agent|oas|soat|ffct)-[A-Za-z0-9_\-]{20,}(?:\.[A-Za-z0-9_\-]{2,}){0,3}"#,   // GitLab
            #"(?:xoxe\.)?xox[abcdeoprs]-[A-Za-z0-9%\-]{20,}"#, #"xapp-[A-Za-z0-9\-]{20,}"#,   // Slack
            #"hf_[A-Za-z0-9]{30,}"#,                                                 // Hugging Face
            #"SG\.[A-Za-z0-9_\-]{16,}\.[A-Za-z0-9_\-]{30,}"#,                        // SendGrid
            #"npm_[A-Za-z0-9]{36,}"#, #"pypi-[A-Za-z0-9_\-]{50,}"#,                  // npm, PyPI
            #"GOCSPX-[A-Za-z0-9_\-]{20,}"#,                                          // Google OAuth client secret
            #"gsk_[A-Za-z0-9]{40,}"#, #"xai-[A-Za-z0-9]{40,}"#, #"pplx-[A-Za-z0-9]{40,}"#, #"r8_[A-Za-z0-9]{30,}"#,   // Groq, xAI, Perplexity, Replicate
            #"whsec_[A-Za-z0-9+/]{24,}"#,                                            // Stripe and other webhooks
            #"do[opr]_v1_[a-f0-9]{40,}"#, #"shp(?:at|ca|pa|ss)_[a-fA-F0-9]{32,}"#, #"dapi[a-f0-9]{32}"#,   // DigitalOcean, Shopify, Databricks
            #"ntn_[A-Za-z0-9]{40,}"#, #"lin_api_[A-Za-z0-9]{30,}"#, #"sbp_[a-f0-9]{40}"#, #"figd_[A-Za-z0-9_\-]{30,}"#,   // Notion, Linear, Supabase, Figma
            #"secret_[A-Za-z0-9]{43}"#, #"PMAK-[a-f0-9]{24}-[a-f0-9]{34}"#, #"pat[A-Za-z0-9]{14}\.[a-f0-9]{64}"#, #"sq0[a-z]{3}-[A-Za-z0-9_\-]{20,}"#,   // Notion, Postman, Airtable, Square
            // Slack and Discord webhook links: whoever has the link can post.
            #"https://hooks\.slack(?:-gov)?\.com/(?:services|workflows|triggers)/[A-Za-z0-9]{6,}/[A-Za-z0-9]{6,}/([A-Za-z0-9/]{16,})"#,
            #"https://(?:(?:ptb|canary)\.)?discord(?:app)?\.com/api/(?:v[0-9]{1,2}/)?webhooks/[0-9]{15,22}/([A-Za-z0-9_\-]{50,})"#,
            // Discord bot token: three parts, the first one is the user number.
            #"[MNO][A-Za-z0-9_\-]{23,27}\.[A-Za-z0-9_\-]{6}\.[A-Za-z0-9_\-]{27,40}"#,
            // JSON Web Token: two parts that start with "{" in base64, and a signature.
            #"eyJ[A-Za-z0-9_\-]{10,}\.eyJ[A-Za-z0-9_\-]{10,}\.[A-Za-z0-9_\-]{20,}"#,
        ].joined(separator: "|") + #")(?![A-Za-z0-9_\-])"#
    )

    /// The secret key of AWS has no prefix. It is found right behind its key ID
    /// (the file from AWS has both in one line) or behind its name.
    private static let awsPair = try! NSRegularExpression(
        pattern: #"(?<![A-Za-z0-9])(?:AKIA|ASIA)[A-Z0-9]{16}["']?[ \t,;:|/]{1,5}["']?([A-Za-z0-9/+]{40})(?![A-Za-z0-9/+=])"#)
    private static let awsSecret = try! NSRegularExpression(
        pattern: #"secret[ _\-]?(?:access[ _\-]?)?key\b[^\r\nA-Za-z0-9/+]{1,10}([A-Za-z0-9/+]{40})(?![A-Za-z0-9/+=])"#, options: [.caseInsensitive])

    /// Telegram bot: the number of the bot, ":" and at least 30 characters.
    private static let telegram = try! NSRegularExpression(
        pattern: #"(?<![0-9A-Za-ac-su-z_\-])(?:bot)?([0-9]{6,12}:[A-Za-z0-9_\-]{30,50})(?![A-Za-z0-9_\-])"#)

    // MARK: 2. Random values behind a name

    /// Names of keys: "api key", "client_secret", "VERCEL_TOKEN", "slackToken".
    /// Nothing that goes on, like "api_key_id".
    private static let names: String = {
        // These are not secret: "next_page_token", "csrf token", "NEXT_PUBLIC_MAP_KEY".
        let notSecret = "(?:hash|csrf|xsrf|page|continuation|sync|cursor|cancel|pad|eos|bos|unk|upload|device|push|fcm|apns|registration|public|publishable|site)"
        let clear = #"(?:(?:api|jwt|bot)[ _\-]?(?:key|token|secret)|(?:secret|access|auth|account|signing|encryption|master|service)[ _\-]?key(?:[ _\-]?base)?"#
            + #"|(?:access|auth|bearer|refresh|session|deploy|personal|private|api[ _\-]access)[ _\-]?token|(?:client|app|consumer|webhook|signing|shared|token)[ _\-]?secret)"#
        let start = #"(?<![\p{L}0-9_\-?&])"#
        let inCode = start + #"(?![A-Za-z0-9_\-]{0,60}?(?<![A-Za-z0-9])\#(notSecret)[_\-])(?:(?:[A-Za-z0-9]{1,20}[_\-]){1,5}(?:token|secret)|(?-i:(?:[A-Z0-9]{1,20}_){1,5}KEY))"#
            + #"|(?<![\p{L}0-9?&])(?!\#(notSecret)token)(?-i:[a-z]{2,15}(?:Token|Secret))"#
        return "(?:" + clear + "|" + start + #"(?:(?<!\#(notSecret)(?: key)?[ \t])token(?: de acceso)?|secret)|"# + inCode
            + #"|clave (?:de )?(?:la )?api|clave secreta|ключ[ \-]api|api[ \-]ключ|(?<!\p{L})токен(?: доступа)?)"#
    }()

    /// Marks and quotes around the name, one separator, marks and quotes before
    /// the value: "**API key:** `888c…`". Every part has a limit, so a long text
    /// of names stays fast.
    private static let named = try! NSRegularExpression(
        pattern: names + #"(?![_\-]{0,4}[\p{L}0-9])["'`*_\])]{0,4}(?:[ \t]\([^()\r\n]{1,20}\)["'`*_]{0,4})?[ \t]{0,8}(?:(?:[:=：]|:=|=>|->|\bis:?|\bes:?|\bэто:?|[-–—])["'`*_]{0,4}[ \t]{0,8})?(?:\r?\n[ \t]{0,8})?["'`*_(\[]{0,4}([A-Za-z0-9][A-Za-z0-9_\-.+/~]{14,300}[A-Za-z0-9]={0,2})(?![A-Za-z0-9_\-+/~(])"#,
        options: [.caseInsensitive]
    )

    private static let authorization = try! NSRegularExpression(
        pattern: #"(?:\bbearer[ \t]+|authorization["']?[ \t]*[:=][ \t]*["']?(?:(?:basic|token|bearer|apikey)[ \t]+)?)([A-Za-z0-9][A-Za-z0-9_\-.+/~]{14,300}[A-Za-z0-9]={0,2})(?![A-Za-z0-9_\-+/~(])"#,
        options: [.caseInsensitive]
    )

    // MARK: Does it look random?

    /// Words of instructions: "hf_YourTokenGoesHere". And samples that many guides
    /// show: the JSON Web Token of user "1234567890", "user:pass…",
    /// "username:pass…" and "Aladdin:open…" in base64, two Telegram bots.
    private static let exampleWord = try! NSRegularExpression(
        pattern: #"example|placeholder|replace|insert|1234567890|abcdefgh|1a2b3c4d|a1b2c3d4|dXNlcjpwYXNz|dXNlcm5hbWU6cGFzc|YWxhZGRpbjpvcGVu|QWxhZGRpbjpvcGVu|ABC-DEF1234|AAHdqTcvCH1|eyJzdWIiOiIxMjM0NTY3ODkw"#
            + #"|(?-i:[Yy]our|YOUR|[Gg]oes|GOES|[Hh]ere|HERE|x{4}|X{4})"#,
        options: [.caseInsensitive])
    /// Names in code: "apiKeyV2Production", "getAccessTokenSilently2".
    private static let codeWord = try! NSRegularExpression(
        pattern: #"token|secret|key|api|env|config|process|value|param|string|variable|default|production|staging|function|request|response|version|account|service|client|server"#,
        options: [.caseInsensitive])
    /// Not secret: Stripe's public and test keys, the address of a crypto token,
    /// and the first part of a JSON Web Token ("Bearer eyJhbGci…"), which only
    /// says how the rest is signed.
    private static let publicValue = try! NSRegularExpression(pattern: #"^(?:pk_|[sr]k_test_|0x[0-9a-fA-F]{40}$|eyJ[A-Za-z0-9_\-]*\.?$)"#)

    private static func has(_ pattern: NSRegularExpression, _ value: Substring) -> Bool {
        let string = String(value)
        return pattern.firstMatch(in: string, range: NSRange(location: 0, length: (string as NSString).length)) != nil
    }

    /// "hf_xxxxxxxxxx", "npm_YourTokenGoesHere": only a few different characters
    /// or a word of instructions.
    private static func isExample(_ value: Substring) -> Bool {
        Set(value).count < 8 || has(exampleWord, value)
    }

    /// The test for a value behind a name. Random values have a long piece where
    /// digits, capitals and small letters change all the time:
    /// "888ca15d83733f8d", but not "correctHorseBattery9" or "2024-12-31-backup".
    /// Or the shape of a UUID, which is random too.
    static func looksRandom(_ value: Substring) -> Bool {
        if isExample(value) || has(publicValue, value) { return false }
        if isUUID(value) { return true }
        let pieces: [Substring] = value.split { !($0.isASCII && ($0.isLetter || $0.isNumber)) }
        guard let piece = pieces.max(by: { $0.count < $1.count }), piece.count >= 12, piece.contains(where: \.isNumber), piece.contains(where: \.isLetter), !has(codeWord, piece) else { return false }
        // A capital before a small letter is how words start, so it does not count.
        let changes = zip(piece, piece.dropFirst()).count { a, b in
            a.isNumber != b.isNumber || (a.isLowercase && b.isUppercase)
        }
        return Double(changes) >= 0.22 * Double(piece.count - 1)
    }

    private static func isUUID(_ value: Substring) -> Bool {
        let parts = value.split(separator: "-", omittingEmptySubsequences: false)
        return parts.map(\.count) == [8, 4, 4, 4, 12] && value.allSatisfy { $0 == "-" || $0.isHexDigit }
    }

    // MARK: Masking

    /// "sk-", "ghp_", "AKIA": the start of a key that only says which service it
    /// is for.
    private static let publicPrefix = try! NSRegularExpression(pattern: #"^(?:[A-Za-z]{2,12}[0-9]?[_\-]|AKIA|ASIA|AIza|SG\.|eyJ|dapi)"#)

    static func hasPublicPrefix(_ value: String) -> Bool { has(publicPrefix, value[...]) }
}
