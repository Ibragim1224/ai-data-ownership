import Foundation

/// Runs every detector over every message and returns masked findings.
///
/// By default only messages written by the **user** are scanned (those are
/// the ones that leak the user's own data). Set `includeAssistantMessages`
/// to also scan the AI's replies. System and tool messages are never scanned.
///
/// Earlier versions of edited messages (`Conversation.earlierMessages`) are
/// scanned with the same rules, after the visible messages of the same chat.
/// They only add values that were not already found in that chat.
///
/// A user message can hold a private value that no detector recognizes
/// ("River#22 — is that good enough?"), while the AI's answer names it ("Your
/// password River#22 is too short"). So when the AI's replies are not scanned
/// themselves, they are still read to learn such values. A value is reported
/// only if the user wrote it in the same chat, and always on the user's
/// message (see `addValuesNamedInAnswers`).
public struct Scanner: Sendable {
    public let detectors: [any Detector]
    public let includeAssistantMessages: Bool

    public init(detectors: [any Detector], includeAssistantMessages: Bool = false) {
        self.detectors = detectors
        self.includeAssistantMessages = includeAssistantMessages
    }

    public func scan(_ conversations: [Conversation]) -> [Finding] {
        conversations.flatMap(scan)
    }

    /// One scanned message.
    private struct ScannedMessage {
        let message: Message
        let fromEarlierVersion: Bool
        /// Everything the detectors found in it, in text order.
        var found: [Finding]
        /// Findings of a key that became a password (see `replaceKeys`).
        var replaced: Set<Range<String.Index>> = []
        /// What goes into the result, in text order.
        var reported: [Finding]
    }

    private func scan(_ conversation: Conversation) -> [Finding] {
        // First the visible messages, then the earlier versions.
        var scanned: [ScannedMessage] = []
        for (messages, isEarlier) in [(conversation.messages, false), (conversation.earlierMessages, true)] {
            for message in messages where shouldScan(message) {
                let found = scan(message, in: conversation, fromEarlierVersion: isEarlier)
                scanned.append(ScannedMessage(message: message, fromEarlierVersion: isEarlier, found: found, reported: []))
            }
        }
        guard !scanned.isEmpty else { return [] }   // the user wrote nothing

        let named = includeAssistantMessages ? [] : valuesNamedInAnswers(of: conversation)
        replaceKeys(in: &scanned, insidePasswordsOf: named, of: conversation)
        Self.removeAddedEmails(from: &scanned, calledRedIn: named)
        // "passport K1234567 [at] …" stays a passport when the AI repeats the written-out address.
        let otherNames = Self.valuesWithAnotherName(in: scanned, named: named.filter { !EmailDetector.isWrittenOut($0) })
        Self.removePassports(from: &scanned, calledSomethingElseIn: otherNames)

        // An edit usually keeps most of the text, so a value that is
        // already reported in this chat is not reported again.
        var reported = Set<ReportedValue>()
        for i in scanned.indices {
            let found = scanned[i].found
            scanned[i].reported = found.filter {
                reported.insert(ReportedValue($0)).inserted || !scanned[i].fromEarlierVersion
            }
        }
        addValuesNamedInAnswers(named, otherNames: otherNames, of: conversation, to: &scanned)
        return scanned.flatMap(\.reported)
    }

    // MARK: - A passport number or something else?

    /// "k1234567" near the word "passport" can be a passport number or a
    /// password ("k1234567, good enough for the passport site?"). If another
    /// place in the chat calls it a password, it is one: a passport number
    /// would show its last 4 characters. The same for an account number that
    /// an AI answer names.
    ///
    /// These are the values that such a number is compared with: the passwords
    /// of the user, and everything but passports in the AI answers.
    ///
    /// Only for the shapes in PassportLetterForms.swift. Those only add
    /// numbers that are nothing else.
    private static func valuesWithAnotherName(in scanned: [ScannedMessage], named: [KnownValue]) -> KnownValueDetector {
        KnownValueDetector(named.filter { $0.kind != .passport } + scanned.flatMap { item in
            item.found.filter { $0.kind == .password }
                .flatMap { KnownValue.values(kind: .password, range: $0.range, in: item.message.text) }
        })
    }

    private static func removePassports(
        from scanned: inout [ScannedMessage], calledSomethingElseIn otherNames: KnownValueDetector
    ) {
        for i in scanned.indices {
            let text = scanned[i].message.text
            func isLetterForm(_ finding: Finding) -> Bool {
                finding.kind == .passport && PassportDetector.isLetterForm(String(text[finding.range]))
            }
            guard scanned[i].found.contains(where: isLetterForm) else { continue }
            let places = TextPositions(otherNames.detect(in: text), in: text)
            guard !places.isEmpty else { continue }
            scanned[i].found.removeAll { isLetterForm($0) && places.overlaps(NSRange($0.range, in: text)) }
        }
    }

    /// "_Kot91@…_, is that good?" and the AI answers "Your password Kot91@… is
    /// weak": then it is a password, and its domain must not be shown. Only for
    /// the forms in `EmailDetector.isAddedForm`, the other addresses keep their kind.
    private static func removeAddedEmails(from scanned: inout [ScannedMessage], calledRedIn named: [KnownValue]) {
        // Most chats have no such address, so the rest is only made for the others.
        var added: [Int: Set<Range<String.Index>>] = [:]   // message -> addresses
        for i in scanned.indices where scanned[i].found.contains(where: { $0.kind == .email }) {
            let text = scanned[i].message.text
            let emails = scanned[i].found.filter { $0.kind == .email }.map { DetectedMatch(kind: .email, range: $0.range) }
            let textBytes = Array(text.utf8)
            let forms = zip(emails, TextWithPlainLabels.bytes(of: emails, in: text)).filter { EmailDetector.isAddedForm($0.1, in: textBytes) }
            if !forms.isEmpty { added[i] = Set(forms.map(\.0.range)) }
        }
        guard !added.isEmpty else { return }

        let red = KnownValueDetector(named.filter { $0.kind.severity == .danger } + scanned.flatMap { item in
            item.found.filter { $0.kind == .password }
                .flatMap { KnownValue.values(kind: .password, range: $0.range, in: item.message.text) }
        })
        for (i, ranges) in added {
            let text = scanned[i].message.text
            let places = TextPositions(red.detect(in: text), in: text)
            scanned[i].found.removeAll { ranges.contains($0.range) && places.overlaps(NSRange($0.range, in: text)) }
        }
    }

    // MARK: - A key or a part of a password?

    /// The value of a key ends at a symbol that keys do not have: "q7Wm2…" in
    /// "my secret: q7Wm2…!x". If an AI answer calls "q7Wm2…!x" a password, the
    /// key is only a part of it, and its last 4 characters would be shown. So
    /// the finding of the key becomes one for the password.
    private func replaceKeys(in scanned: inout [ScannedMessage], insidePasswordsOf named: [KnownValue], of conversation: Conversation) {
        let passwords = KnownValueDetector(named.filter { $0.kind == .password })
        guard !passwords.values.isEmpty else { return }
        for i in scanned.indices where scanned[i].found.contains(where: { $0.kind == .apiKey }) {
            let text = scanned[i].message.text
            // The longest place is written last, so it wins.
            let places = passwords.matches(in: text).map(\.bytes).sorted { $0.count < $1.count }
            guard !places.isEmpty else { continue }

            // In UTF-8 bytes. The findings are in text order, so this walks through the text once.
            var (index, offset) = (text.utf8.startIndex, 0)
            let found = scanned[i].found.map { finding -> Range<Int> in
                let start = offset + text.utf8.distance(from: index, to: finding.range.lowerBound)
                offset = start + text.utf8.distance(from: finding.range.lowerBound, to: finding.range.upperBound)
                index = finding.range.upperBound
                return start..<offset
            }
            var isOther = [Bool](repeating: false, count: text.utf8.count)
            for (finding, bytes) in zip(scanned[i].found, found) where finding.kind != .apiKey {
                for byte in bytes { isOther[byte] = true }
            }
            var placeAt = [Int](repeating: -1, count: text.utf8.count)
            // Where a password covers another finding or a part of another password or
            // key too, the key stays, so nothing gets lost.
            var canReplace = [Bool](repeating: true, count: places.count)
            func isCut(_ parts: [Int], at byte: Int) -> Bool {
                byte > 0 && byte < parts.count && parts[byte] >= 0 && parts[byte] == parts[byte - 1]
            }
            var keyAt = [Int](repeating: -1, count: text.utf8.count)
            for (number, bytes) in found.enumerated() where scanned[i].found[number].kind == .apiKey {
                for byte in bytes { keyAt[byte] = number }
            }
            for (number, place) in places.enumerated() {
                canReplace[number] = ![place.lowerBound, place.upperBound].contains { isCut(keyAt, at: $0) || isCut(placeAt, at: $0) }
                for byte in place { placeAt[byte] = number }
            }
            for (number, place) in places.enumerated() where canReplace[number] {
                canReplace[number] = !isOther[place].contains(true) && placeAt[place].allSatisfy { $0 == number }
            }
            var around: [Int: Int] = [:]   // number of the finding: number of the place
            for (number, bytes) in found.enumerated() where scanned[i].found[number].kind == .apiKey {
                guard let first = bytes.first, placeAt[first] >= 0, canReplace[placeAt[first]] else { continue }
                if places[placeAt[first]].count > bytes.count { around[number] = placeAt[first] }
            }
            guard !around.isEmpty else { continue }
            let (message, isEarlier) = (scanned[i].message, scanned[i].fromEarlierVersion)
            var last = -1
            scanned[i].found = scanned[i].found.enumerated().compactMap { number, finding in
                guard let place = around[number] else { return finding }
                if place == last { return nil }   // two keys in one password
                last = place
                let bytes = places[place]
                let start = text.utf8.index(finding.range.lowerBound, offsetBy: bytes.lowerBound - found[number].lowerBound)
                let match = DetectedMatch(kind: .password, range: start..<text.utf8.index(start, offsetBy: bytes.count))
                scanned[i].replaced.insert(match.range)
                return self.finding(for: match, in: message, of: conversation, fromEarlierVersion: isEarlier)
            }
        }
    }

    /// The same kind and the same value (compared by fingerprint).
    private struct ReportedValue: Hashable {
        let kind: FindingKind
        let fingerprint: ValueFingerprint?

        init(_ finding: Finding) {
            kind = finding.kind
            fingerprint = finding.valueFingerprint
        }
    }

    /// Every finding in one message, in text order.
    private func scan(_ message: Message, in conversation: Conversation, fromEarlierVersion: Bool) -> [Finding] {
        matches(in: message.text).map {
            finding(for: $0, in: message, of: conversation, fromEarlierVersion: fromEarlierVersion)
        }
    }

    private func matches(in text: String) -> [DetectedMatch] {
        Self.matches(of: detectors, in: text)
    }

    private func finding(
        for match: DetectedMatch, in message: Message, of conversation: Conversation, fromEarlierVersion: Bool
    ) -> Finding {
        // The full value exists only inside this function: it is masked
        // for display and fingerprinted for grouping, then dropped.
        let value = String(message.text[match.range])
        return Finding(
            kind: match.kind,
            severity: match.kind.severity,
            conversationId: conversation.id,
            messageId: message.id,
            role: message.role,
            maskedValue: Masker.mask(value, kind: match.kind),
            range: match.range,
            fromEarlierVersion: fromEarlierVersion,
            valueFingerprint: ValueFingerprint(value, kind: match.kind)
        )
    }

    private func shouldScan(_ message: Message) -> Bool {
        switch message.role {
        case .user: true
        case .assistant: includeAssistantMessages
        case .system, .tool, .unknown: false
        }
    }

    // MARK: - Values named in the AI's answers

    /// The values that the detectors find in the AI answers of a chat. They
    /// stay in memory only.
    private func valuesNamedInAnswers(of conversation: Conversation) -> [KnownValue] {
        var candidates: [KnownValue] = []
        var parts: [KnownValue] = []   // after the whole values, because of two equal ones the first is kept
        for message in conversation.messages + conversation.earlierMessages where message.role == .assistant {
            for match in matches(in: message.text) {
                let values = KnownValue.values(kind: match.kind, range: match.range, in: message.text)
                candidates += values.prefix(1)
                parts += values.dropFirst()
            }
        }
        return candidates + parts
    }

    /// Adds the values from the AI answers (`named`) that the user wrote in the
    /// same chat, before or after that answer.
    ///
    /// Each value is added at most once, to the first message that has it, and
    /// only if the chat has no finding for it yet. Findings that are already
    /// there never change.
    private func addValuesNamedInAnswers(
        _ named: [KnownValue], otherNames: KnownValueDetector, of conversation: Conversation, to scanned: inout [ScannedMessage]
    ) {
        guard !named.isEmpty else { return }
        var candidates = named

        var reported = Set<String>()
        for item in scanned {
            // A key that became a password does not stop the same password elsewhere.
            for finding in item.reported where !item.replaced.contains(finding.range) {
                reported.formUnion(KnownValue.names(ofReported: finding.range, kind: finding.kind, in: item.message.text))
            }
        }
        candidates.removeAll { $0.isReported(in: reported) }
        // If two answers give one value different kinds, the most severe wins.
        let finder = KnownValueDetector(Severity.allCases.reversed().flatMap { severity in
            candidates.filter { $0.kind.severity == severity }
        })

        for i in scanned.indices {
            let new = Self.newMatches(of: finder, otherNames: otherNames, in: scanned[i], reported: &reported)
            guard !new.isEmpty else { continue }
            let (message, isEarlier) = (scanned[i].message, scanned[i].fromEarlierVersion)
            scanned[i].reported += new.map {
                finding(for: $0, in: message, of: conversation, fromEarlierVersion: isEarlier)
            }
            scanned[i].reported.sort { $0.range.lowerBound < $1.range.lowerBound }
        }
    }

    /// The values of `finder` to add to one message: not in `reported` yet,
    /// and not over a finding or over each other. When two values overlap, the
    /// most severe is kept, then the longest, then the earliest. No
    /// passport number that is called something else (see `valuesWithAnotherName`).
    private static func newMatches(
        of finder: KnownValueDetector, otherNames: KnownValueDetector, in item: ScannedMessage, reported: inout Set<String>
    ) -> [DetectedMatch] {
        let text = item.message.text
        var found = finder.matches(in: text)
        func isLetterForm(_ match: KnownValueDetector.Match) -> Bool {
            finder.values[match.value].kind == .passport && PassportDetector.isLetterForm(finder.values[match.value].text)
        }
        if found.contains(where: isLetterForm) {
            var hasOtherName = [Bool](repeating: false, count: text.utf8.count)
            for match in otherNames.matches(in: text) { for i in match.bytes { hasOtherName[i] = true } }
            found.removeAll { isLetterForm($0) && hasOtherName[$0.bytes].contains(true) }
        }
        let matches = found
            .filter { !finder.values[$0.value].isReported(in: reported) }
            .sorted { a, b in
                let (first, second) = (finder.values[a.value].kind.severity, finder.values[b.value].kind.severity)
                if first != second { return first > second }
                if a.bytes.count != b.bytes.count { return a.bytes.count > b.bytes.count }
                if a.bytes.lowerBound != b.bytes.lowerBound { return a.bytes.lowerBound < b.bytes.lowerBound }
                return a.value < b.value
            }
        guard !matches.isEmpty else { return [] }

        // Which bytes of the text already belong to a finding.
        var isTaken = [Bool](repeating: false, count: text.utf8.count)
        var index = text.utf8.startIndex
        var offset = 0
        for finding in item.found {   // in text order, so this walks through the text once
            offset += text.utf8.distance(from: index, to: finding.range.lowerBound)
            let end = offset + text.utf8.distance(from: finding.range.lowerBound, to: finding.range.upperBound)
            for i in offset..<end { isTaken[i] = true }
            index = finding.range.upperBound
            offset = end
        }

        var kept: [KnownValueDetector.Match] = []
        for match in matches {
            let value = finder.values[match.value]
            guard !value.isReported(in: reported), !isTaken[match.bytes].contains(true) else { continue }
            for i in match.bytes { isTaken[i] = true }
            reported.formUnion(value.names)
            kept.append(match)
        }
        let ranges = KnownValueDetector.stringRanges(kept.map(\.bytes), in: text)
        return zip(kept, ranges).map { DetectedMatch(kind: finder.values[$0.value].kind, range: $1) }
    }

    // MARK: - Overlaps

    /// When matches overlap (e.g. two detectors flag the same digits), keep
    /// only one: the most severe, then the longest, then the earliest.
    /// Returns the kept matches in text order.
    static func removeOverlaps(_ matches: [DetectedMatch], in text: String) -> [DetectedMatch] {
        // In text order. Matches with the same start keep the detectors' order.
        let sorted = matches.enumerated().filter { !$0.element.range.isEmpty }.sorted { a, b in
            let (first, second) = (a.element.range.lowerBound, b.element.range.lowerBound)
            return first != second ? first < second : a.offset < b.offset
        }.map(\.element)

        // Only neighbors can overlap. So the matches are split into clusters
        // that share no text, and only matches in one cluster are compared.
        // A long answer with thousands of matches has thousands of small clusters.
        var kept: [DetectedMatch] = []
        var start = 0
        while start < sorted.count {
            var end = start + 1
            var upperBound = sorted[start].range.upperBound
            while end < sorted.count, sorted[end].range.lowerBound < upperBound {
                upperBound = max(upperBound, sorted[end].range.upperBound)
                end += 1
            }
            kept += end - start == 1 ? [sorted[start]] : bestMatches(in: sorted[start..<end], of: text)
            start = end
        }
        return kept
    }

    /// The overlap rule for one cluster.
    private static func bestMatches(in cluster: ArraySlice<DetectedMatch>, of text: String) -> [DetectedMatch] {
        let ranked = cluster
            .map { (match: $0, length: text.distance(from: $0.range.lowerBound, to: $0.range.upperBound)) }
            .enumerated()
            .sorted { a, b in
                let (first, second) = (a.element, b.element)
                if first.match.kind.severity != second.match.kind.severity {
                    return first.match.kind.severity > second.match.kind.severity
                }
                if first.length != second.length { return first.length > second.length }
                return a.offset < b.offset   // the earliest, then the detectors' order
            }

        var kept: [DetectedMatch] = []
        for (_, item) in ranked where !kept.contains(where: { $0.range.overlaps(item.match.range) }) {
            kept.append(item.match)
        }
        return kept.sorted { $0.range.lowerBound < $1.range.lowerBound }
    }
}
