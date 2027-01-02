import Foundation

// Passwords inside links and commands, where no word like "password" stands
// before the value:
//
//     postgres://admin:River#22@db/app
//     mysql -u root -pRiver22x shop
//     curl -u amy:River22x https://…
//
// People paste these into a chat when something does not connect.

extension PasswordDetector {
    /// The passwords in links and commands, in no special order.
    static func linkAndCommandValues(in text: String) -> [Range<String.Index>] {
        let whole = NSRange(location: 0, length: (text as NSString).length)
        var found: [Range<String.Index>] = []

        if text.utf8.contains(UInt8(ascii: "@")), text.contains("://") {
            for match in linkPattern.matches(in: text, range: whole) {
                guard let user = Range(match.range(at: 1), in: text), let range = Range(match.range(at: 2), in: text) else { continue }
                if !isVariable(text[range]), isLoginPassword(text[range], user: text[user]) { found.append(range) }
            }
        }

        // Most messages have no command, so one look is enough for them.
        guard commandWord.firstMatch(in: text, range: whole) != nil else { return found }
        for command in commands {
            for match in command.pattern.matches(in: text, range: whole) {
                guard let start = Range(match.range(at: match.numberOfRanges - 1), in: text)?.lowerBound, start < text.endIndex else { continue }
                let user = command.rule == .afterUser ? Range(match.range(at: 1), in: text) : nil
                guard let (range, isLiteral) = shellValue(at: start, inQuotesWith: user, in: text) else { continue }
                let value = text[range]
                // "[mysql -p${PASS}]": the bracket stands around the command.
                let name = value.last == "]" && isInBracket(start, in: text) ? value.dropLast() : value
                if isPortOrFolder(value) || (!isLiteral && (isVariable(name) || isPlaceholder(name))) { continue }
                let isPassword = switch command.rule {
                case .clear: isClearAfterMarkedLabel(value) && !isInstruction(value)
                case .veryClear: isClearAfterMarkedLabel(value) && isMixed(value)
                case .afterUser: isLoginPassword(value, user: user.map { text[$0] } ?? "")
                }
                if isPassword { found.append(range) }
            }
        }
        return found
    }

    // MARK: Links

    /// `scheme://user:password@host`. Group 1 = user, group 2 = password.
    /// - The user can be empty ("redis://:River22x@…"), an email address or a
    ///   word of instructions ("postgres://<user>:River22x@…").
    /// - The password has no "/" or "?": there the address would end. It can
    ///   have an "@": the last "@" before the host counts.
    /// - Not a port or a version: "http://localhost:3000](mailto:amy@…",
    ///   "docker://alpine:3.19.1@sha256:…". But "2024.River" is a password.
    /// - The host has no quotes: in {"url":"redis://:River22x@h","to":"amy@…"}
    ///   the link ends before the second "@".
    /// - Every part has a limit, so a long text without an "@" stays fast.
    private static let linkPattern = try! NSRegularExpression(
        pattern: #"(?<![A-Za-z0-9+.\-])[A-Za-z][A-Za-z0-9+.\-]{1,20}://((?:<[A-Za-z_\-]{1,30}>|[^\s:/?#"'<>`]){0,100}):(?![0-9]{2,5}(?:[,;:)\]>|]|\.(?![A-Za-z])))"#
            + #"([^\s/?"'`]{6,200}?)@(?!sha[0-9]{3}:)(?=[\w\[<{$][^\s/?@"'`]{0,250}+(?!@))"#
    )

    // MARK: Commands

    private enum Rule {
        /// A digit, a symbol or mixed letters: "docker login with the -p option".
        case clear
        /// Also a mix of characters: after "mysql -p " the name of a database is
        /// usual ("shop_2024", "WordPress").
        case veryClear
        /// Behind "user:", so an ordinary word counts too. Group 1 = user.
        case afterUser
    }

    private static let commandWord = try! NSRegularExpression(
        pattern: #"mysql|mariadb|mongo|curl|sshpass|docker|podman|redis-cli|sqlcmd|net[ \t]+use|sudo|htpasswd|PGPASSWORD|REDISCLI_AUTH"#,
        options: [.caseInsensitive]
    )

    /// The rest of a command up to an option: the same line, or the next one
    /// after a "\". Not behind "|", ";" or "&", where another command starts,
    /// unless they stand in quotes: `curl -H "a/b; charset=utf-8" -u amy:…`. The
    /// "'" in "doesn't" or "8.0's" opens no quotes, the one in "-Ne'select 1;'" does. And not
    /// behind "mkdir", which has its own "-p".
    ///
    /// "(?>" = a text in quotes is always read as one piece, so there is only one
    /// way to read a line and a long one stays fast.
    private static let gap = #"(?>(?!(?:(?<![A-Za-z0-9_\-/.])|(?<=/bin/))mkdir[ \t])(?:"[^"\r\n]{0,300}"|(?:(?<![\p{L}\p{N}])|(?<=[ \t]-[A-Za-z]{1,6}))'[^'\r\n]{0,300}'|[^\r\n|;&\\]|\\\r?\n|\\)){0,300}?[ \t]"#

    /// The last group is empty and stands where the value starts.
    private static let commands: [(pattern: NSRegularExpression, rule: Rule)] = {
        let mysql = #"(?:mysql(?:dump|admin|import|check|show|pump)?|mariadb(?:-dump|-admin)?)(?:\.exe)?(?=[ \t])"# + gap
        let dockerLogin = #"(?:docker|podman)[ \t]+login(?=[ \t])"# + gap
        let quotedOrWord = #"(?:"[^"\r\n]{1,200}"|'[^'\r\n]{1,200}'|[^\s|"'/*]\S{0,200})"#
        let echoed = #"(?:"[^"\r\n]{1,200}"|'[^'\r\n]{1,200}'|[^\s|"']{1,200})[ \t]*\|[ \t]*"#
        let readsIt = #"(?:sudo(?=[ \t])\#(gap)-[A-Za-z]*S\b|\#(dockerLogin)--password-stdin)"#
        let htpasswd = #"htpasswd(?=[^\r\n]{0,60}?[ \t]-[A-Za-z]*b)"#
        let options = #"(?:[ \t]+-[A-Za-z]+(?:[ \t]+[0-9]{1,2}(?=[ \t]))?){1,5}"#
        let patterns: [(String, Rule)] = [
            // mysql -u root -pRiver22x: "-p" and the password are one word.
            (mysql + #"-p(?!assword)()(?=[^\s=])"#, .clear),
            (mysql + #"-p[ \t]+()(?=[^\s\-])"#, .veryClear),
            (#"sshpass(?=[ \t])\#(gap)-p(?!assword)[ \t]*()(?=[^\s\-])"#, .clear),
            (dockerLogin + #"-p(?!assword)[ \t=]*()(?=[^\s\-])"#, .clear),
            (#"mongo(?:sh|dump|restore|export|import)?(?=[ \t])\#(gap)-p(?!assword|ort)[ \t]*()(?=[^\s\-])"#, .clear),
            (#"redis-cli(?=[ \t])\#(gap)(?:-a|--pass)[ \t]+()(?=[^\s\-])"#, .clear),
            (#"sqlcmd(?=[ \t])\#(gap)-P[ \t]*()(?=[^\s\-])"#, .clear),
            // curl -u amy:River22x, also with quotes around both.
            (#"curl(?:\.exe)?(?=[ \t])\#(gap)(?:-[A-Za-z]{0,6}[uU][ \t]*|--(?:proxy-)?user[ \t=]+)["']?([^\s:"'/]{1,100}):()(?=\S)"#, .afterUser),
            // echo River22x | sudo -S …, echo River22x | docker login --password-stdin
            (#"echo[ \t]+(?:-n[ \t]+)?()(?="# + echoed + readsIt + ")", .clear),
            // net use Z: \\nas\share River22x /user:amy, or the password last.
            (#"(?i:net[ \t]+use)[ \t]+(?:(?:[A-Za-z]:|\*)[ \t]+)?\\\\\S{1,200}[ \t]+()(?=\#(quotedOrWord)[ \t]+/[uU])"#, .clear),
            (#"(?i:net[ \t]+use)(?=[ \t])\#(gap)/(?i:user):\S{1,100}[ \t]+()(?=[^\s/*])"#, .clear),
            (#"(?i:net[ \t]+user)[ \t]+[^\s/]\S{0,100}[ \t]+()(?=\#(quotedOrWord)[ \t]+/(?i:add))"#, .clear),
            // htpasswd -b file user River22x, and with "-n" there is no file.
            (htpasswd + #"(?![^\r\n]{0,60}?[ \t]-[A-Za-z]*n)\#(options)[ \t]+[^\s\-]\S{0,200}[ \t]+[^\s\-]\S{0,100}[ \t]+()(?=\S)"#, .clear),
            (htpasswd + #"(?=[^\r\n]{0,60}?[ \t]-[A-Za-z]*n)\#(options)[ \t]+[^\s\-]\S{0,100}[ \t]+()(?=\S)"#, .clear),
            // PGPASSWORD=River22x. Behind a name in quotes a value without quotes is
            // code: {"PGPASSWORD": db_secret}.
            (#"(?:PGPASSWORD|SSHPASS|REDISCLI_AUTH)(?:["']\]?[ \t]*[:=][ \t]*(?=["'])|[ \t]*[:=][ \t]*)()(?=\S)"#, .clear),
        ]
        return patterns.map { (try! NSRegularExpression(pattern: #"(?<![A-Za-z0-9_.\-])(?:"# + $0.0 + ")"), $0.1) }
    }()

    /// The value as a shell reads it: the text in quotes, or everything up to a
    /// space or to the next command. With `user` the quotes can stand around
    /// both: "amy:River#22". `isLiteral` = in single quotes, where "$" is an
    /// ordinary character.
    private static func shellValue(
        at start: String.Index, inQuotesWith user: Range<String.Index>?, in text: String
    ) -> (Range<String.Index>, isLiteral: Bool)? {
        if let user, user.lowerBound > text.startIndex {
            let quote = text[text.index(before: user.lowerBound)]
            if quote == "\"" || quote == "'" {
                let line = text[start...].prefix(200).prefix { !$0.isNewline }
                guard let end = line.firstIndex(of: quote), let range = trimmed(start..<end, in: text) else { return nil }
                return (range, quote == "'")
            }
        }
        if let raw = quotedValue(at: start, in: text) {
            guard let range = trimmed(raw.range, in: text) else { return nil }
            return (range, text[start] == "'")
        }

        // A password is never longer than this, and a line of thousands of
        // commands without a space is not read again and again.
        let word = text[start...].prefix(300).prefix { !$0.isWhitespace }
        // "mysql -p <dump.sql" reads a file, and "<password>" is a template.
        if let first = word.first, "<>|;&".contains(first) { return nil }
        // Also in the middle of code: "{ PGPASSWORD: process.env.DB_SECRET! },".
        var code = word
        while let last = code.last, ",;)}]!".contains(last) { code.removeLast() }
        if looksLikeCode(word) || looksLikeCode(code) { return nil }
        var end = word.dropFirst().firstIndex { "|;<>\"'`".contains($0) } ?? word.endIndex
        if let next = text[start..<end].range(of: "&&") { end = next.lowerBound }
        // "**mysql -u root -pRiver22x**": the marks stand around the command.
        let line = text[..<start].suffix(300)
        if text[start..<end].hasSuffix("**"), line[(line.lastIndex(where: \.isNewline) ?? line.startIndex)...].contains("**") {
            while end > start, text[text.index(before: end)] == "*" { end = text.index(before: end) }
        }
        return trimmed(start..<end, in: text).map { ($0, false) }
    }

    // MARK: Is it a password?

    /// `$PASS`, `${PASS}`, `%PASS%`, `$(cat file)`, `$env:PASS` (PowerShell): the
    /// password is not here. Also a port or a folder: `$PORT:3306`,
    /// `127.0.0.1:${PORT}:3306`, `$HOME/data`.
    private static let variable = try! NSRegularExpression(
        pattern: #"^(?:\$\(.*|\$(?:[Ee]nv:)?[A-Za-z_][A-Za-z0-9_]*|(?:(?:[0-9.]{7,15}|[0-9]{2,5}|\$[A-Za-z_][A-Za-z0-9_]*|\$\{[^}]{1,60}\})(?::|(?=/|$))){2,3}(?:/[a-z]{3})?|\$[A-Z_][A-Z0-9_]*/.*|%[A-Za-z_][A-Za-z0-9_]*%)$"#)

    private static func isVariable(_ value: Substring) -> Bool {
        let string = String(value)
        return variable.firstMatch(in: string, range: NSRange(location: 0, length: (string as NSString).length)) != nil
    }

    /// "docker run --name mysql -p 3306:3306", "for mysql: mkdir -p /data/db1".
    /// There "-p" belongs to another command.
    private static let portOrFolder = try! NSRegularExpression(pattern: #"^(?:(?:[0-9.]{7,15}:)?[0-9]{2,5}(?:[:,\-][0-9]{2,5})+(?:/[a-z]{3})?|(?:~|\.{1,2})?/.*|[A-Za-z]:\\.*)$"#)

    private static func isPortOrFolder(_ value: Substring) -> Bool {
        let string = String(value)
        return portOrFolder.firstMatch(in: string, range: NSRange(location: 0, length: (string as NSString).length)) != nil
    }

    /// A symbol other than "_", "-" and ".", or a capital letter, a small letter
    /// and a digit: "river#22" and "River22x", but not "shop_2024" or "WordPress".
    private static func isMixed(_ value: Substring) -> Bool {
        let isNamePart = { (c: Character) in c.isLetter || c.isNumber || "_-.".contains(c) }
        return !value.allSatisfy(isNamePart)
            || (value.contains(where: \.isUppercase) && value.contains(where: \.isLowercase) && value.contains(where: \.isNumber))
    }

    /// Words that stand for a password in instructions: "user:password@",
    /// "client_id:client_secret", "[YOUR-PASSWORD]", "YOUR_PASSWORD_HERE".
    private static let templateWord = try! NSRegularExpression(
        pattern: #"^[^\p{L}\p{N}]*(?:your[ _\-](?:[a-z]{2,12}[ _\-]){1,2})?(?:(?:your?|my|the|db|user|admin|root|some|client|access|api|app|new|real|super|top|url|encoded|escaped|personal|auth|secret)[ _\-]?)*"#
            + #"(?:pass(?:word|wd|phrase|code)?s?|pwd|pw|secret|token|key|credentials?|value|x-oauth-basic|passwort|kennwort|senha|contrase[nñ]a|clave|mot[ _\-]?de[ _\-]?passe|пароль)(?:[ _\-]?(?:goes[ _\-]?)?here)?[^\p{L}\p{N}]*$"#,
        options: [.caseInsensitive]
    )

    /// The rule for "user:value" in a link or after "curl -u". Only a password
    /// stands there, so ordinary words count, but not the words of instructions
    /// and not "postgres:postgres", the login that comes with the program.
    private static func isLoginPassword(_ value: Substring, user: Substring) -> Bool {
        if value.count < minimumLength || isPlaceholder(value) { return false }
        if value.lowercased() == user.lowercased() { return false }
        return !isTemplateWord(value)
    }

    private static func isTemplateWord(_ value: Substring) -> Bool {
        let string = String(value)
        return templateWord.firstMatch(in: string, range: NSRange(location: 0, length: (string as NSString).length)) != nil
    }

    /// "docker login -p YOUR_TOKEN", "-p [YOUR_TOKEN]", "sshpass -p MyPassword".
    /// With a digit or another symbol it can be a real password: "MyPassword!".
    private static func isInstruction(_ value: Substring) -> Bool {
        let words: Substring
        switch (value.first, value.last) {
        case ("[", "]"), ("{", "}"), ("<", ">"): words = value.dropFirst().dropLast()
        default: words = value
        }
        return words.allSatisfy { $0.isLetter || "_-".contains($0) } && isTemplateWord(value)
    }

    /// Is there a "[" before the command in the same line?
    private static func isInBracket(_ start: String.Index, in text: String) -> Bool {
        let inFront = text[..<start].suffix(200)
        return inFront.lastIndex(of: "[").map { !inFront[$0...].contains { $0.isNewline || $0 == "]" } } ?? false
    }

    // MARK: The next part of a link

    /// The name of the next part: "&next=" in "?password=River22x&next=1" or
    /// ";Encrypt=" in "User Id=amy;Password=River22x;Encrypt=true". In a list of
    /// settings the name can have spaces: ";User ID=".
    private static let nextPart = try! NSRegularExpression(
        pattern: #"&(?:amp;)?[A-Za-z_][A-Za-z0-9_.\-]{0,40}=|;[A-Za-z_][A-Za-z0-9_.\-]{0,40}(?: [A-Za-z][A-Za-z0-9_.\-]{0,40}){0,3} ?="#)

    /// "&pin=", "&userPin=", but not "&spin=" or "&SHIPPIN=".
    private static let code = #"(?<![A-Za-z])(?:pin|otp|cvv|cvc)|(?-i:Pin|Otp|(?<=[a-z])(?:PIN|OTP))"#
    /// These codes can have only 3 to 5 digits: "&pin=4829". Other values are at
    /// least 6 characters long.
    private static let codeName = try! NSRegularExpression(pattern: "(?:" + code + ")[0-9]{0,2} ?=$", options: [.caseInsensitive])

    /// The name of a part with a secret: "&newPassword=", "&password2=",
    /// "&password_confirmation=", ";SslPassword=", "&client_secret=", "&pin=".
    /// But not "&token_type=", "&keyword=", "&shipping=" or "&sort_key=".
    private static let secretName = try! NSRegularExpression(
        pattern: #"(?:pass(?:word|wd|phrase|code)?|pwd|pw|contrasena|(?<!palabra[_\-.]?)clave|senha|secret|token|(?<!(?<![A-Za-z])(?:sort|order|group|partition|foreign|object|cache|public)[_\-.]?)key"#
            + "|" + code + #"|(?:secret|security)[_\-.]?answer|(?<![A-Za-z])(?:sig|signature)|(?-i:Signature))"#
            + #"(?:[_\-.]?(?:[0-9]{1,2}|confirm(?:ation)?|verify|verification|check|repeat|again|new|old))? ?=$"#,
        options: [.caseInsensitive]
    )

    /// The marks that close a link in code. In `{"url":"…&pin=4829","email":"…"}` the
    /// value ends before the quote, and in "<td>…&pin=4829</td>" before the "<". Only
    /// for marks that are still open in front of the link: "It's" opens nothing, and
    /// "(staging)" is closed.
    private struct ClosingMarks {
        var quotes: Set<Character> = []    // before anything but a letter or digit
        /// Opened as `\"`, in code inside code: `"{\"url\":\"https…`. Only `\"` closes them.
        var escaped: Set<Character> = []
        var brackets: Set<Character> = []  // before another mark
        var isInTag = false

        func end(_ value: Substring, at index: String.Index) -> Bool {
            let mark = value[index], behind = value[value.index(after: index)...]
            if mark == "\\", let quote = behind.first, escaped.contains(quote) {
                return behind.dropFirst().first.map { !$0.isLetter && !$0.isNumber } ?? true
            }
            if quotes.contains(mark) {
                // In {"db":"…;Password=Passw0rd\"!x;…"} the `\"` is a mark of the password.
                // And the second of two marks was already looked at with the first one.
                // (`\\"` is a `\` at the end of the password, and then the closing quote.)
                let inFront = value[..<index].suffix(2)
                if inFront.last == mark || (inFront.last == "\\" && inFront != "\\\\") { return false }
                // In "Password=Pa""ssw0rd9" and 'Password=Pa''!word9' the two marks stand for one.
                if behind.first == mark { return behind.dropFirst().first.map { $0.isWhitespace || ",;:.)]}>|&\"'`\\".contains($0) } ?? true }
                return behind.first.map { !$0.isLetter && !$0.isNumber } ?? true
            }
            if brackets.contains(mark) { return behind.first.map { ",;:.<>()[]}|\"'`".contains($0) } ?? true }
            return isInTag && mark == "<" && behind.first == "/" && behind.dropFirst().first?.isLetter == true
        }
    }

    private static func closingMarks(behind text: Substring) -> ClosingMarks {
        let line = Array(text.suffix(300).reversed().prefix { !$0.isNewline }.reversed())
        var marks = ClosingMarks()
        for (place, mark) in line.enumerated() {
            switch mark {
            case "\"", "'", "`":
                // `:"https` and `,"https` open. `b",` and `b," he` close. "It's" is a letter.
                let isEscaped = place > 0 && line[place - 1] == "\\", front = isEscaped ? place - 1 : place
                let last = front > 0 ? line[front - 1] : " ", next = place + 1 < line.count ? line[place + 1] : "h"
                let isBehindAWord = last.isLetter || last.isNumber
                if isBehindAWord, next.isLetter || next.isNumber { break }
                if isBehindAWord || ".!?)]}".contains(last) || next.isWhitespace || ",;:)]}.".contains(next) {
                    if isEscaped { marks.escaped.remove(mark) } else { marks.quotes.remove(mark) }
                } else {
                    if isEscaped { marks.escaped.insert(mark) } else { marks.quotes.insert(mark) }
                    marks.brackets = []   // in "get('https…", only the quote closes the link
                    marks.isInTag = false
                }
            case "“", "„": marks.quotes.formUnion(["”", "“"])
            case "‘": marks.quotes.insert("’")
            case "«": marks.quotes.insert("»")
            case "”": marks.quotes.subtract(["”", "“"])
            case "’", "»": marks.quotes.remove(mark)
            case "(", "[":   // not the one in "it fails :( "
                if place > 0, ":-=".contains(line[place - 1]), place + 1 < line.count, line[place + 1].isWhitespace { break }
                marks.brackets.insert(mark == "(" ? ")" : "]")
            case ")", "]": marks.brackets.remove(mark)
            case ">" where place > 0:   // not "->" and "a > b"
                if line[place - 1].isLetter || line[place - 1].isNumber || "\"'".contains(line[place - 1]) { marks.isInTag = true }
            case "<" where place + 1 < line.count && (line[place + 1].isLetter || line[place + 1] == "/"): marks.isInTag = false
            default: break
            }
        }
        return marks
    }

    /// One value of a link ("?password=River22x&next=1") or of a list of settings
    /// ("User Id=amy;Password=River22x;Encrypt=true").
    struct PartOfAList {
        /// "River22x"
        var value: RawValue
        /// "River22x&next=1", everything up to the next space.
        var whole: Range<String.Index>
        /// The values of later parts whose names say that they are secret.
        var otherSecrets: [RawValue]
    }

    /// The same for a value whose name is not known: "contrasena=Kot!55x&next=1".
    static func partOfAList(at start: String.Index, in text: String) -> PartOfAList? {
        let inFront = text[..<start].suffix(10)
        guard let sign = inFront.lastIndex(where: { !" \t".contains($0) }) else { return nil }
        let name = text[..<sign].suffix(10).lastIndex { !" \t".contains($0) }.map { text.index(after: $0) }
        return partOfAList(at: start, ofNameAt: name ?? sign, in: text)
    }

    /// The value ends before the next part, or where the code around the link ends it:
    /// `{"url":"…?password=River22x","token":"…"}`. `nil` when nothing ends it before the
    /// next space, or when it is no part at all: the name must stand right behind "?" or
    /// "&", or behind ";", and before a "=".
    ///
    /// Only the next 300 characters are read, so a link with thousands of parts
    /// is not read again and again.
    static func partOfAList(at start: String.Index, ofNameAt name: String.Index, in text: String) -> PartOfAList? {
        guard text[..<start].suffix(10).last(where: { !" \t".contains($0) }) == "=", start < text.endIndex, text[start] != "\"", text[start] != "'" else { return nil }
        let isNamePart = { (c: Character) in c.isLetter || c.isNumber || "_-.".contains(c) }
        let inFront = text[..<name].suffix(41)
        // "&amp;" is a "&" in the code of a web page.
        let front = inFront.lastIndex { !isNamePart($0) }.map { inFront[...$0] } ?? ""
        let isLink = front.hasSuffix("?") || front.hasSuffix("&") || front.hasSuffix("&amp;")
        let isList = !isLink && inFront.last { !isNamePart($0) && $0 != " " } == ";"
        guard isLink || isList else { return nil }

        let line = text[start...].prefix(300).prefix { !$0.isNewline }
        let word = line.prefix { !$0.isWhitespace }
        // Only the name behind the ";" can have spaces, the password has none.
        let rest = String(isList ? line : word)
        let names = nextPart.matches(in: rest, range: NSRange(location: 0, length: (rest as NSString).length))
            .compactMap { Range($0.range, in: rest) }
            .filter { rest[$0.lowerBound] == (isList ? ";" : "&") }
        let closing = closingMarks(behind: text[..<name])
        /// Where the code around the link ends this value.
        func endOfLink(_ range: Range<String.Index>, isLastPart: Bool, isFirstPart: Bool = false) -> String.Index {
            let value = text[range]
            guard let end = value.indices.first(where: { closing.end(value, at: $0) }) else { return range.upperBound }
            // The link goes on behind this value, so in "(Server=db;Password=Xk9).mQ2v;Encrypt=True)"
            // the ")" is a part of the password. In "[a](…?password=River22x),[b](…" a new one opens.
            // And "Xk9" alone is too short for a password.
            let behind = text[text.index(after: end)..<range.upperBound]
            let isShort = text[range.lowerBound..<end].count < minimumLength && behind.first == "."
            let isNewText = behind.contains("://") || behind.contains { "([{<\"'`“‘«".contains($0) } || (!isFirstPart && ",;".contains(behind.first ?? " "))
            if ")]".contains(text[end]), !isLastPart || isShort, !isNewText { return range.upperBound }
            return end
        }

        /// In `"…?password=Kot"!55x"` the value is too short at the first quote, and it goes on.
        func isPartOfPassword(_ end: String.Index, before limit: String.Index) -> Bool {
            end < limit && text[start..<end].count < minimumLength && text[text.index(after: end)...].first.map { !",;:)]}>".contains($0) } ?? false
        }

        guard let next = names.first?.lowerBound, rest[..<next].utf8.count < word.utf8.count else {
            // A bracket ends it only when a new link opens behind it: "[a](…),[b](…".
            let end = endOfLink(start..<word.endIndex, isLastPart: false, isFirstPart: true)
            guard end < word.endIndex else { return nil }
            // In `"…?password=root","token":"…"` nothing behind it belongs to it.
            if isPartOfPassword(end, before: word.endIndex) { return nil }
            // In a link the closing quote at the end is no symbol of a password: `"/shop?pass=weekend"`.
            // But more code behind it says nothing against one: `"…?pass=sunshine","x":1}`.
            let whole = isList ? word.endIndex : trimmed(start..<word.endIndex, in: text)?.upperBound ?? end
            return PartOfAList(value: RawValue(range: start..<end, isQuoted: false), whole: start..<whole, otherSecrets: [])
        }
        func place(_ index: String.Index) -> String.Index {
            text.utf8.index(start, offsetBy: rest.utf8.distance(from: rest.startIndex, to: index))
        }
        var secrets: [RawValue] = []
        for number in names.indices where secretName.firstMatch(in: rest, range: NSRange(names[number], in: rest)) != nil {
            let last = number + 1 < names.count ? names[number + 1].lowerBound : rest.endIndex
            let value = rest[names[number].upperBound..<last].prefix { !$0.isWhitespace }
            var range = place(value.startIndex)..<place(value.endIndex)
            if value.endIndex == rest.endIndex {
                // The 300 characters can end in the middle of this value.
                range = range.lowerBound..<text[range.upperBound...].prefix(300).prefix { !$0.isWhitespace && $0 != (isList ? ";" : "&") }.endIndex
            }
            range = range.lowerBound..<endOfLink(range, isLastPart: number + 1 == names.count)
            if codeName.firstMatch(in: rest, range: NSRange(names[number], in: rest)) != nil {
                // `&pin=4829".format(…)`: a code of digits ends at the first other mark.
                let digits = text[range].prefix { $0.isASCII && $0.isNumber }
                // But "482913!Rk2" is one code, not "482913!Please" and "482913?page=2".
                let behind = text[digits.endIndex..<range.upperBound], isLonger = "!?".contains(behind.first ?? " ") && behind.dropFirst().first.map { $0.isLetter || $0.isNumber } == true
                    && behind.contains(where: \.isNumber) && !behind.contains("=")
                if (3...12).contains(digits.count), behind.isEmpty || (".,:;!?)]}>|+\"'`”»\\".contains(text[digits.endIndex]) && !isLonger) {
                    secrets.append(RawValue(range: digits.startIndex..<digits.endIndex, isQuoted: false))
                    continue
                }
                // In "amy:Kot!55&pin=4829@db" it belongs to the password of a link,
                // and "&otp=enabled," is a setting, but "&otp=KXQZPLMB" is a code.
                var word = text[range]
                while let last = word.last, trailingTrim.contains(last) { word.removeLast() }
                let isWord = word.allSatisfy(\.isLetter) && word.contains(where: \.isLowercase)
                if text[range].contains("@") || isWord { continue }
            }
            if let range = trimmed(range, in: text) {
                secrets.append(RawValue(range: range, isQuoted: false))
            }
        }
        // "; password=River;Rock=22": too short for a password, so the ";" is
        // probably a part of it. In a link a "&" always ends the value.
        if isList, next > rest.startIndex, rest[..<next].count < minimumLength {
            let end = endOfLink(start..<word.endIndex, isLastPart: false, isFirstPart: true)
            guard end < word.endIndex else { return nil }
            // In code it is over where the code ends: `"…;password=root;x=1","card":"4111 1111…"`.
            // And with another secret behind it, it is a list.
            if secrets.isEmpty { return PartOfAList(value: RawValue(range: start..<end, isQuoted: false), whole: start..<word.endIndex, otherSecrets: []) }
        }
        var end = endOfLink(start..<place(next), isLastPart: false, isFirstPart: true)
        if isPartOfPassword(end, before: place(next)) { end = place(next) }
        return PartOfAList(value: RawValue(range: start..<end, isQuoted: false), whole: start..<word.endIndex, otherSecrets: secrets)
    }
}
