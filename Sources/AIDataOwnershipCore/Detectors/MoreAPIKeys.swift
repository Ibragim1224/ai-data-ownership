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

/// Finds random values behind a name (2.), and the secret key of AWS, which has no
/// shape of its own. It is a detector of its own at the end
/// of the list: when an earlier one finds the same value, that one wins. So the
/// value in "clave secreta: …" or "contraseña del token: …" stays a password,
/// which is hidden completely.
public struct NamedAPIKeyDetector: Detector {
    public init() {}

    public func detect(in text: String) -> [DetectedMatch] {
        let values = APIKeyDetector.valuesBehindNames(in: text)
        if values.isEmpty { return [] }

        // A key with a clear shape ends where its shape ends: "sk-….Please" and
        // "AKIA…/…". So a value starts or ends before such a key, never in it.
        var known = APIKeyDetector().detect(in: text).map(\.range)[...]
        var found: [DetectedMatch] = []
        for value in values {
            while let first = known.first, first.upperBound <= value.lowerBound { known.removeFirst() }
            var range = value
            if let first = known.first, first.lowerBound < value.upperBound {
                guard value.lowerBound < first.lowerBound else { continue }
                let end = text[value.lowerBound..<first.lowerBound].lastIndex { $0.isLetter || $0.isNumber }
                range = value.lowerBound..<(end.map { text.index(after: $0) } ?? value.lowerBound)
                guard text[range].utf8.count >= 16, APIKeyDetector.looksRandom(text[range]) else { continue }
            }
            if let last = found.last, range.lowerBound < last.range.upperBound { continue }
            found.append(DetectedMatch(kind: .apiKey, range: range))
        }
        return found
    }
}

extension APIKeyDetector {
    /// The keys with a clear shape, in no special order. Values can overlap.
    static func moreKeys(in text: String) -> [Range<String.Index>] {
        partsWithLongValues(of: text).flatMap { keys(in: text, $0) }
    }

    /// The random values behind a name, in text order. Values can overlap: a secret
    /// key of AWS comes before a longer value that starts at the same place.
    static func valuesBehindNames(in text: String) -> [Range<String.Index>] {
        partsWithLongValues(of: text).flatMap { namedValues(in: text, $0) }
            .sorted { ($0.lowerBound, $0.upperBound) < ($1.lowerBound, $1.upperBound) }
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
            if let range = Range(match.range(at: group), in: text), !isExample(text[range]), !isNameWithHyphens(text[range]) { found.append(range) }
        }
        for match in matches(telegram) {
            guard let range = Range(match.range(at: 1), in: text), !isExample(text[range]) else { continue }
            guard text[range].contains(where: \.isUppercase), text[range].contains(where: \.isLowercase) else { continue }
            if text[range].contains(":AA") || has(telegramWord, text[..<range.lowerBound].suffix(100)) { found.append(range) }
        }
        return found
    }

    private static func namedValues(in text: String, _ part: NSRange) -> [Range<String.Index>] {
        func matches(_ rule: NSRegularExpression, in range: NSRange) -> [NSTextCheckingResult] {
            rule.matches(in: text, options: [.withTransparentBounds], range: range)
        }
        // The rule with the names is the slowest one, so it only reads the text
        // around their words. That is enough space for the longest name and value.
        var around: [NSRange] = []
        for word in matches(nameWord, in: part).map(\.range) {
            let start = max(part.location, word.location - 120), end = min(NSMaxRange(part), NSMaxRange(word) + 450)
            if let last = around.last, start <= NSMaxRange(last) {
                around[around.count - 1].length = end - last.location
            } else {
                around.append(NSRange(location: start, length: end - start))
            }
        }
        var found: [Range<String.Index>] = []
        for match in matches(awsPair, in: part) + matches(awsSecret, in: part) {
            guard var range = Range(match.range(at: 1), in: text) else { continue }
            // "q7Wm2….v2-for-your-app": the key is real, the words behind it are not a part of it.
            if isExample(text[range]), let end = text.index(range.lowerBound, offsetBy: 40, limitedBy: range.upperBound) { range = range.lowerBound..<end }
            if !isExample(text[range]) { found.append(range) }
        }
        for match in around.flatMap({ matches(named, in: $0) }) + matches(authorization, in: part) {
            guard let name = Range(match.range, in: text), let range = Range(match.range(at: 1), in: text) else { continue }
            if looksRandom(text[range]), !isEmailName(range, in: text), !isPublicName(name.lowerBound..<range.lowerBound, in: text) { found.append(range) }
        }
        return found
    }

    /// "NEXT_PUBLIC_WEATHER_API_KEY=…", "publicApiKey", "public access token: …",
    /// "API key (public): …": everybody can see these. But "API key for my public
    /// repo: …" and "GitHub token (public repo access): …" are secret.
    /// The rule for the names starts at "API_KEY", so the word is read from its start.
    private static func isPublicName(_ name: Range<String.Index>, in text: String) -> Bool {
        let inFront = text[..<name.lowerBound].suffix(100)
        let start = inFront.reversed().prefix { $0.isLetter || $0.isNumber || $0 == "_" || $0 == "-" }.endIndex.base
        let whole = text[start..<name.upperBound]
        let end = purpose.firstMatch(in: String(whole), range: NSRange(location: 0, length: whole.utf16.count)).map { whole.utf16.index(whole.startIndex, offsetBy: $0.range.location) }
        return has(publicPart, whole[..<(end ?? whole.endIndex)]) || has(publicBefore, inFront) || has(publicBehind, whole)
    }
    /// "for my shop", "(read only)"
    private static let purpose = try! NSRegularExpression(pattern: #"[ \t](?:\(|(?:for|para|de|для|от)[ \t])"#, options: [.caseInsensitive])
    private static let publicBefore = try! NSRegularExpression(
        pattern: #"\b(?:public|publishable)[ \t](?:(?:api|key|test|live)[ \t]){0,2}$"#, options: [.caseInsensitive])
    private static let publicBehind = try! NSRegularExpression(pattern: #"\((?:public|publishable)(?:[ \t](?:key|token))?\)"#, options: [.caseInsensitive])
    private static let publicPart = try! NSRegularExpression(
        pattern: "(?<![A-Za-z])(?:public(?![a-z])|PUBLIC(?![A-Z])|publishable|PUBLISHABLE)|Public(?![a-z])|Publishable")

    /// "token: a8f3k2j9x7q1m5z8w2@fake-mail.com" is an email address. In a link,
    /// "https://x-access-token:a8f3…@github.com", the value is a key.
    private static func isEmailName(_ range: Range<String.Index>, in text: String) -> Bool {
        let rest = text[range.upperBound...].prefix(100)
        let domain = rest.dropFirst().prefix { $0.isLetter || $0.isNumber || $0 == "-" || $0 == "." }.split(separator: ".")
        // "@10.0.0.12" is a computer, not a mail service.
        guard rest.first == "@", domain.count > 1, domain.last?.allSatisfy(\.isLetter) == true else { return false }
        let word = text[..<range.lowerBound].suffix(150)
        return !word[(word.lastIndex(where: \.isWhitespace) ?? word.startIndex)...].contains("://")
    }

    // MARK: 1. Keys with a clear shape

    /// There are no official lengths for most of them, so most have only a
    /// minimum length. Where the start is short or an ordinary word ("dapi",
    /// "secret_", "sbp_", "PMAK-", "pat"), the usual length must be exact.
    private static let shapes = try! NSRegularExpression(
        pattern: #"(?<![A-Za-z0-9_\-])(?:"# + [
            #"gh[pousr]_[A-Za-z0-9]{36,}"#,                                          // GitHub
            #"ghs_[A-Za-z0-9_\-]{10,}\.[A-Za-z0-9_.\-]{20,1000}[A-Za-z0-9_\-]"#,     // GitHub Actions, since 2026
            #"gl(?:pat|dt|rt|rtr|cbt|ptt|ft|imt|agent|oas|soat|ffct)-[A-Za-z0-9_\-]{20,}(?:\.(?=[a-z]{0,8}[0-9])[a-z0-9]{2,9}){0,2}"#,   // GitLab
            #"(?:xoxe\.)?xox[abcdeoprs]-[A-Za-z0-9%\-]{20,}"#, #"xapp-[0-9]-[A-Za-z0-9\-]{20,}"#,   // Slack
            #"hf_[A-Za-z0-9]{30,}"#,                                                 // Hugging Face
            #"SG\.(?=[A-Za-z_\-.]{0,60}[0-9])[A-Za-z0-9_\-]{16,}\.[A-Za-z0-9_\-]{30,}"#,                        // SendGrid
            #"npm_[A-Za-z0-9]{36,}"#, #"pypi-AgE[A-Za-z0-9_\-]{50,}"#,                  // npm, PyPI
            #"GOCSPX-[A-Za-z0-9_\-]{20,}"#,                                          // Google OAuth client secret
            #"gsk_[A-Za-z0-9]{40,}"#, #"xai-[A-Za-z0-9]{40,}"#, #"pplx-[A-Za-z0-9]{40,}"#, #"r8_[A-Za-z0-9]{30,}"#,   // Groq, xAI, Perplexity, Replicate
            #"whsec_[A-Za-z0-9+/]{24,}"#,                                            // Stripe and other webhooks
            #"do[opr]_v1_[a-f0-9]{40,}"#, #"shp(?:at|ca|pa|ss)_[a-fA-F0-9]{32,}"#, #"dapi[a-f0-9]{32}(?:-[0-9])?"#,   // DigitalOcean, Shopify, Databricks
            #"ntn_[A-Za-z0-9]{40,}"#, #"lin_api_[A-Za-z0-9]{30,}"#, #"sbp_[a-f0-9]{40}"#, #"sb_secret_[A-Za-z0-9_\-]{20,}"#, #"figd_[A-Za-z0-9_\-]{30,}"#,   // Notion, Linear, Supabase, Figma
            #"secret_[A-Za-z0-9]{43}"#, #"PMAK-[a-f0-9]{24}-[a-f0-9]{34}"#, #"pat[A-Za-z0-9]{14}\.[a-f0-9]{64}"#, #"sq0[a-z]{3}-[A-Za-z0-9_\-]{20,}"#,   // Notion, Postman, Airtable, Square
            // Slack and Discord webhook links: whoever has the link can post.
            #"https://hooks\.slack(?:-gov)?\.com/(?:services|workflows|triggers)/[A-Za-z0-9]{6,}/[A-Za-z0-9]{6,}/([A-Za-z0-9/]{16,})"#,
            #"https://(?:(?:ptb|canary)\.)?discord(?:app)?\.com/api/(?:v[0-9]{1,2}/)?webhooks/[0-9]{15,22}/([A-Za-z0-9_\-]{50,})"#,
            // Discord bot token: three parts. The first one is the user number in
            // base64, where every three digits give four characters like "MTA1".
            #"(?:[MNO][DTjz][AEIMQUYcgk][w-z0-5]){5,6}[A-Za-z0-9]{0,3}\.[A-Za-z0-9_\-]{6}\.[A-Za-z0-9_\-]{27,40}"#,
            // JSON Web Token: two parts that start with "{" in base64, and a signature.
            #"eyJ[A-Za-z0-9_\-]{10,}\.eyJ[A-Za-z0-9_\-]{10,}\.[A-Za-z0-9_\-]{20,}"#,
        ].joined(separator: "|") + #")(?![A-Za-z0-9_\-])"#
    )

    /// The secret key of AWS has no prefix. It is found right behind its key ID
    /// (the file from AWS has both in one line) or behind its name. Behind a name
    /// the key of another service can go on with digits: "SECRET_KEY=q7Wm2….x9Rt4…",
    /// but not "q7Wm2….Please".
    private static let awsPair = try! NSRegularExpression(
        pattern: #"(?<![A-Za-z0-9])(?:AKIA|ASIA)[A-Z0-9]{16}["']?[ \t,;:|/]{1,5}["']?([A-Za-z0-9/+]{40})(?![A-Za-z0-9/+=_\-])"#)
    private static let awsSecret = try! NSRegularExpression(
        pattern: #"secret[ _\-]?(?:access[ _\-]?)?key\b[^\r\nA-Za-z0-9/+]{1,10}([A-Za-z0-9/+]{40}(?:[.~](?=[A-Za-z/+_\-.~]{0,20}[0-9])[A-Za-z0-9/+_\-.~]{0,260}[A-Za-z0-9]={0,2})?)(?![A-Za-z0-9/+=_\-])"#, options: [.caseInsensitive])

    /// Telegram bot: the number of the bot, ":" and at least 30 characters.
    private static let telegram = try! NSRegularExpression(
        pattern: #"(?<![0-9A-Za-ac-su-z_\-])(?:bot)?([0-9]{6,12}:[A-Za-z0-9_\-]{30,50})(?![A-Za-z0-9_\-])"#)

    /// "bot", but not "bottom" or "both".
    private static let telegramWord = try! NSRegularExpression(pattern: "bot(?!t|h|an)|token|telegram", options: [.caseInsensitive])

    // MARK: 2. Random values behind a name

    /// One of these words is in every name below.
    private static let nameWord = try! NSRegularExpression(pattern: "key|token|secret|clave|ключ|токен", options: [.caseInsensitive])

    /// Names of keys: "api key", "client_secret", "VERCEL_TOKEN", "slackToken".
    /// Nothing that goes on, like "api_key_id".
    private static let names: String = {
        // `clear` also counts in a link: "?api_key=…". The link in an email with
        // "?token=…" usually works once, so it stays quiet.
        // These are not secret: "next_page_token", "csrf token", "SITE_KEY",
        // and right before "token" also "nextToken" and "client token".
        let notSecret = "(?:hash|csrf|xsrf|page|continuation|sync|cursor|cancel|pad|eos|bos|unk|upload|device|push|fcm|apns|registration|site|cache|idempotency|authenticity)"
        let partOfAList = "(?:next|skip|pagination|client)"
        let notBefore = "(?:" + notSecret + "|" + partOfAList + ")"
        let clear = #"(?:(?:api|jwt|bot)[ _\-]?(?:key|token|secret)|(?:secret|access|auth|account|signing|encryption|master|service)[ _\-]?key(?:[ _\-]?base)?"#
            + #"|(?:access|auth|bearer|refresh|session|deploy|personal|private)[ _\-]?token|(?:client|app|consumer|webhook|signing|shared|token)[ _\-]?secret)"#
        let start = #"(?:(?<![\p{L}0-9_\-?&])|(?<=[ \t]--))"#
        // "SORT_KEY" and "FOREIGN_KEY" belong to a database, "S3_OBJECT_KEY" is a file.
        let inCode = start + #"(?![A-Za-z0-9_\-]{0,60}?(?<![A-Za-z0-9])(?:\#(notSecret)[_\-]|\#(partOfAList)[_\-]token|(?:sort|partition|foreign|object)[_\-]key))(?:(?:[A-Za-z0-9]{1,20}[_\-]){1,5}(?:token|secret)|(?-i:(?:[A-Z0-9]{1,20}_){1,5}KEY))"#
            + #"|(?<![\p{L}0-9?&])(?!\#(notBefore)token)(?-i:[a-z]{1,15}(?:Token|Secret))"#
        return "(?:" + clear + "|" + start + #"(?:(?<!(?<!\p{L})\#(notBefore)(?: key)?[ \t])token(?: de acceso)?|secret)|"# + inCode
            + #"|clave (?:de )?(?:la )?api|секретн(?:ый|ого|ым) ключ(?:ом|а)?|ключ[ \-]api|api[ \-]ключ|(?<!\p{L})токен(?: доступа)?)"#
    }()

    /// Marks and quotes around the name, one separator, marks and quotes before
    /// the value: "**API key:** `888c…`", "API key for my shop: 888c…". Curly quotes and
    /// "<" only count behind a separator: "API key: “888c…”", but not "Token<Sha256…>". Behind a ":"
    /// the value can stand two lines below, also in a block of code. Every part has a limit, so a long
    /// text of names stays fast. The value is only looked at (`(?=…)`), because it can be the
    /// next name: "API key: OPENWEATHER_API_KEY=888c…".
    private static let named = try! NSRegularExpression(
        pattern: names + #"(?![_\-]{0,4}[\p{L}0-9])["'`*_\])”’»]{0,4}(?:[ \t]\([^()\r\n]{1,20}\)["'`*_]{0,4}|[ \t](?:for|para|de|для|от)(?:[ \t][\p{L}0-9.]{1,20}){1,3}["'`*_]{0,4}(?=[ \t]{0,8}(?:[:=：]|(?:is|es|это)\b)))?[ \t\u00A0]{0,8}(?:[:：]["'`*_]{0,4}[ \t\u00A0]{0,8}(?:\r?\n[ \t]{0,8}){1,2}(?:```[A-Za-z]{0,10}\r?\n[ \t]{0,8})?|(?:(?:[:=：]|:=|=>|->|\bis:?|\bes:?|\bэто:?|[-–—])["'`*_]{0,4}[ \t\u00A0]{0,8})?(?:\r?\n[ \t]{0,8})?)(?:["'`*_(\[]{0,4}|(?<=(?:[:=：>\-–—]|\bis|\bes|\bэто)[ \t\u00A0\r\n]{0,10})["'`*_(\[]{0,2}[<“”„‘’«]["'`*_(\[]{0,2})(?=([A-Za-z0-9][A-Za-z0-9_\-.+/~]{14,300}[A-Za-z0-9]={0,2})(?![A-Za-z0-9_\-+/~(]))"#,
        options: [.caseInsensitive]
    )

    private static let authorization = try! NSRegularExpression(
        pattern: #"(?:\bbearer[ \t]+|authorization["']?[ \t]*[:=][ \t]*["']?(?:basic[ \t]+)?)([A-Za-z0-9][A-Za-z0-9_\-.+/~]{14,300}[A-Za-z0-9]={0,2})(?![A-Za-z0-9_\-+/~(])"#,
        options: [.caseInsensitive]
    )

    // MARK: Does it look random?

    /// Words of instructions: "hf_YourTokenGoesHere". And samples that many guides
    /// show: the JSON Web Token of user "1234567890", "user:pass…",
    /// "username:pass…" and "Aladdin:open…" in base64, two Telegram bots.
    private static let exampleWord = try! NSRegularExpression(
        pattern: #"example|placeholder|replace|insert|1234567890|abcdefgh|1a2b3c4d|a1b2c3d4|123e4567|dXNlcjpwYXNz|dXNlcm5hbWU6cGFzc|YWxhZGRpbjpvcGVu|QWxhZGRpbjpvcGVu|ABC-DEF1234|AAHdqTcvCH1|eyJzdWIiOiIxMjM0NTY3ODkw"#
            + #"|(?-i:[Yy]our|YOUR|[Gg]oes|GOES|[Hh]ere|HERE|x{4}|X{4})"#,
        options: [.caseInsensitive])
    /// Names in code: "apiKeyV2Production", "getAccessTokenSilently2".
    private static let codeWord = try! NSRegularExpression(
        pattern: #"token|secret|key|api|env|config|process|value|param|string|variable|default|production|staging|function|request|response|version|account|service|client|server"#,
        options: [.caseInsensitive])
    /// Not secret: the public and test keys of Stripe, the public ones of Supabase
    /// and Mapbox, the address of a crypto token,
    /// and the first part of a JSON Web Token ("Bearer eyJhbGci…"), which only
    /// says how the rest is signed: {"alg":…, {"typ":…, {"kid":…, {"x5t":….
    private static let publicValue = try! NSRegularExpression(pattern: #"^(?:pk_|pk\.eyJ|sb_publishable_|[sr]k_test_|0x[0-9a-fA-F]{40}$|eyJ(?:hbGciOi|0eXAiOi|raWQiOi|4NXQiOi)[A-Za-z0-9_\-]*\.?$)"#)

    private static func has(_ pattern: NSRegularExpression, _ value: Substring) -> Bool {
        let string = String(value)
        return pattern.firstMatch(in: string, range: NSRange(location: 0, length: (string as NSString).length)) != nil
    }

    /// "hf_xxxxxxxxxx", "npm_YourTokenGoesHere": only a few different characters
    /// or a word of instructions.
    private static func isExample(_ value: Substring) -> Bool {
        Set(value).count < 8 || has(exampleWord, value)
    }

    /// "glrt-runner-for-all-new-projects": small letters, and no part that mixes
    /// letters and digits like a key does.
    private static func isNameWithHyphens(_ value: Substring) -> Bool {
        let pieces = value.split { "-_.".contains($0) }
        return pieces.count > 2 && !value.contains(where: \.isUppercase)
            && !pieces.contains { $0.count >= 10 && $0.contains(where: \.isNumber) && $0.contains(where: \.isLetter) }
    }

    /// The test for a value behind a name. Random values have a long piece where
    /// digits, capitals and small letters change all the time:
    /// "888ca15d83733f8d", but not "correctHorseBattery9" or "2024-12-31-backup".
    /// Or the shape of a UUID, which is random too. In a very long value a word
    /// like "key" can stand by chance.
    static func looksRandom(_ value: Substring) -> Bool {
        if isExample(value) || has(publicValue, value) { return false }
        if isUUID(value) { return true }
        let pieces: [Substring] = value.split { !($0.isASCII && ($0.isLetter || $0.isNumber)) }
        guard let piece = pieces.max(by: { $0.count < $1.count }), piece.count >= 12, piece.contains(where: \.isNumber), piece.contains(where: \.isLetter), piece.count >= 60 || !has(codeWord, piece) else { return false }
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
    /// is for. Only known ones: in "kQ-8mZ2…" the first letters are secret too.
    private static let publicPrefix = try! NSRegularExpression(
        pattern: #"^(?:sk-|sb_secret_|[srp]k_(?:live|test)_|gh[pousr]_|github_pat_|gl[a-z]{2,5}-|xox[a-z][\-.]|xapp-|hf_|SG\.|npm_|pypi-|GOCSPX-|gsk_|xai-|pplx-|r8_|whsec_|do[opr]_v1_"#
            + #"|shp[a-z]{2}_|dapi|ntn_|lin_api_|sbp_|figd_|secret_|PMAK-|pat[A-Za-z0-9]{14}\.|sq0[a-z]{3}-|key-|AKIA|ASIA|AIza|eyJ)"#)

    static func hasPublicPrefix(_ value: String) -> Bool { has(publicPrefix, value[...]) }
}
