import Foundation

// Phone numbers next to Spanish or Russian words (#113), for example
// "mi teléfono es 600 555 014" or "тел. 8 900 555 01 43", and the Russian
// forms that are clear without a word: "8 (900) 555-01-43".
//
// The rules in PhoneNumberDetector.swift run first and keep their results. The
// code here adds numbers. It replaces a result in one case: the older rule
// found only a part of the same number ("900 555 0143" in "8 900 555 0143").
extension PhoneNumberDetector {

    /// A number that counts because of the rules in this file.
    struct AddedNumber {
        let range: NSRange
        /// The phone word stands directly before it: "celular: 5555550143".
        let isLabeled: Bool
    }

    // MARK: Words

    /// "tel" and "тел" take their dot along, so it does not end a sentence.
    private static let phoneWord = Piece.pattern([
        "телефон(?:ами|ам|ах|ов|ом|а|у|е|ы)?\(Piece.end)",
        "(?:мобильн|сотов)(?:ы\(Piece.y)|ого|ому|ым|ом)\(Piece.end)",
        "позвони(?:те)?\(Piece.end)",
        "(?:тел|tel)\(Piece.end)\\.?",
        "tel\(eAcute)fonos?\(Piece.end)",
        notOfABank + "celular(?:es)?\(Piece.end)",
        notOfABank + "m\(Piece.o)vil(?:es)?\(Piece.end)",
        "ll\(aAcute)mame\(Piece.end)",
    ])
    /// "cuenta bancaria móvil: 5555550143", "cta. móvil" and "banca móvil": the
    /// word describes the account or the bank here.
    private static let notOfABank = #"(?<!\b(?:\#(account)|banca)\s{1,3})"#
    /// The Spanish ways to write "account": "cuenta", "cuenta bancaria",
    /// "cuenta de ahorros", "cta.", "cta. cte.".
    private static let account =
        #"(?:cuentas?(?:\s{1,3}(?:bancarias?|corrientes?|de\s{1,3}(?:ahorros?|banco)))?|cta\.?(?:\s{0,3}cte\.?)?)"#
    private static let eAcute = #"(?:\u00E9|e\u0301?)"#   // é or e
    private static let aAcute = #"(?:\u00E1|a\u0301?)"#   // á or a

    /// Words that name another number: "мой телефон, номер заказа 89005550143".
    private static let otherNumber: String = {
        // Only the case endings: "заказчик" (customer), "договориться" (to agree)
        // and "центр" are other words.
        let russian = "(?:заказ|договор)(?:а|у|ом|е|ы|ов|ам|ами|ах)?\(Piece.end)"
            + "|цен(?:а|ы|е|у|о\(Piece.y)|ою|ам|ами|ах)?\(Piece.end)"
            + #"|(?:артикул|паспорт|парол|модел|посылк|полис|накладн|сумм|соцстрах|трек)\p{L}*+"#
            + #"|серийн\p{L}*+(?:\sномер\p{L}{0,2})?+"#
            + "|код(?:а|у|ом|е)?\(Piece.end)|карт(?:а|ы|е|у|о\(Piece.y))\(Piece.end)"
            + "|сч\(Piece.yo)т(?:а|у|е|ом|ов)?\(Piece.end)|[рл]/сч?\(Piece.end)|(?:инн|кпп|бик|огрн|снилс|пин)\(Piece.end)"
        let spanish = "(?:pedido|orden|cuenta|cta|pasaporte|tarjeta|factura|referencia|contraseña|clave|serie|modelo|producto"
            + "|folio|contrato|ticket|expediente|precio|importe|total|saldo)s?\(Piece.end)"
            + "|(?:c\(Piece.o)digo|art\(iAcute)culo|p\(Piece.o)liza)s?\(Piece.end)"
            + "|segur(?:o|idad)\(Piece.space)social\(Piece.end)|(?:dni|nie|nif|curp|rfc|nit|ruc|cuit|clabe)\(Piece.end)"
        let english = "(?:order|account|acct|passport|ssn|card|code|pin|password|serial|imei|invoice|tracking|reference|ref"
            + "|routing|iban|id|ip)\(Piece.end)|social\(Piece.space)security\(Piece.end)"
        return "(?:\(russian)|\(spanish)|\(english))"
    }()
    private static let iAcute = #"(?:\u00ED|i\u0301?)"#   // í or i

    /// What may not stand between the phone word and the number: the end of a
    /// sentence, or a word that names another number. "no." and "núm." are
    /// short for "number", so their dot is fine.
    private static let newTopic = try! NSRegularExpression(
        pattern: #"[!?\r\n]|(?<!\b(?:no|nro|n\#(Piece.u)m))\.\s|"# + Piece.start + otherNumber,
        options: [.caseInsensitive]
    )

    /// "IMEI телефона", "pedido del celular": the phone is a thing here, and
    /// the number belongs to the first word.
    private static let numberOfAThing = try! NSRegularExpression(
        pattern: Piece.start + "(?:\(otherNumber)|\(account))" + #"\s"#
            + #"(?:de(?:l|\s(?:mi|tu|su|un))?\s(?:(?:nuevo|viejo|otro)\s)?(?:tel\#(eAcute)fono|celular|m\#(Piece.o)vil)"#
            + #"|(?:от\s)?(?:моего\s)?(?:(?:нового|старого|другого)\s)?(?:телефона|мобильного|сотового))$"#,
        options: [.caseInsensitive]
    )

    /// Only signs and small words, so the phone word is the label of the number.
    private static let onlyLabelSigns = try! NSRegularExpression(
        pattern: #"^(?:[\s.:№*_`(\u2013\u2014-]|(?:es|el|al|это|n\#(Piece.u)mero|номер)\#(Piece.end))*+$"#,
        options: [.caseInsensitive]
    )

    // MARK: Numbers

    /// Every shape in one pattern. Group 1 is a shape that needs no word.
    private static let numbers: NSRegularExpression = {
        let sign = #"[ \u00A0-]"#              // space, no-break space or dash
        let gap = "(?: - |\(sign))"
        let gapOrDot = #"(?: - |[ \u00A0.-])"#  // dots only in shapes that are no IP address
        /// An area code, also in parentheses: "900" or "(900)".
        func area(_ digits: String) -> String { #"(?:\(\#(digits)\)|\#(digits))"# }

        let withoutWord = #"8[ \u00A0]?\([3-9][0-9]{2}\)\#(sign)?[0-9]{3}\#(sign)[0-9]{2}\#(sign)[0-9]{2}"#
            + "|8-[3-9][0-9]{2}-[0-9]{3}-[0-9]{2}-[0-9]{2}"
        let oneRun = [
            "[78][3-9][0-9]{9}",                 // 89005550143
            "1[2-9][0-9]{2}[2-9][0-9]{6}",       // 12025550143
            "[2-9][0-9]{9}",                     // 5555550143
            "[6-9][0-9]{8}",                     // 600555014
        ]
        let inGroups = [
            // 8 900 555 01 43, 8 (900) 555-01-43, 8900 555 0143
            "[78]\(gapOrDot)?\(area("[3-9][0-9]{2}"))\(gapOrDot)?[0-9]{3}\(gapOrDot)?[0-9]{2}\(gapOrDot)?[0-9]{2}",
            // 555 555 0143, (900) 555-0143
            "\(area("[2-9][0-9]{2}"))\(gapOrDot)?[0-9]{3}\(gapOrDot)?[0-9]{4}",
            // 900 555 01 43
            "\(area("[2-9][0-9]{2}"))\(gap)?[0-9]{3}\(gap)?[0-9]{2}\(gap)?[0-9]{2}",
            // 55 5555 0143
            "\(area("[2-9][0-9]"))\(gap)[0-9]{4}\(gap)?[0-9]{4}",
            // 600 555 014, 600 55 50 14, 91 555 01 43
            "[6-9][0-9]{2}\(gapOrDot)[0-9]{3}\(gapOrDot)[0-9]{3}",
            "[6-9][0-9]{2}\(gap)[0-9]{2}\(gap)[0-9]{2}\(gap)[0-9]{2}",
            "[89][0-9]\(gap)[0-9]{3}\(gap)[0-9]{2}\(gap)[0-9]{2}",
        ]
        // Not glued to a word, a path, an amount or a longer number.
        let start = #"(?<![\p{L}\p{M}\p{N}_@/=?&#$€£¥₹₽%^\\+])(?<![$€£¥₹₽] )(?<![0-9][-.,:])(?<![0-9]{2} - )"#
        let end = #"(?![\p{L}\p{M}\p{N}_@%])(?![-.,:/+][0-9])(?! - [0-9])(?! ?= ?-?[0-9])"#
        // With spaces, "1234 600 555 014" and "600 555 014 1234" are longer
        // numbers. "0034 " is a country code.
        let space = #"[ \u00A0]"#
        let groupsStart = "(?:(?<![0-9]{3}\(space))|(?<=(?<![0-9])00[0-9]{2}\(space)))"
        return try! NSRegularExpression(
            pattern: "\(start)(?:(\(withoutWord))|\(oneRun.joined(separator: "|"))"
                + "|\(groupsStart)(?:\(inGroups.joined(separator: "|")))(?!\(space)[0-9]{3}))\(end)"
        )
    }()

    // MARK: Search

    /// The numbers in the shapes above, in text order. All but group 1 need a
    /// phone word at most `contextWindow` characters before them.
    func spanishAndRussianNumbers(in text: String) -> [AddedNumber] {
        let nsText = text as NSString
        let all = NSRange(location: 0, length: nsText.length)
        let found = Self.numbers.matches(in: text, range: all)
        guard !found.isEmpty else { return [] }

        let words = TextPositions(matchRanges(Self.phoneWord, in: text))
        // Only made when a number gets that far, and once per text.
        lazy var links = TextPositions(matchRanges(PassportDetector.link, in: text))

        return found.compactMap { match in
            let range = match.range
            var isLabeled = false
            var counts = match.range(at: 1).location != NSNotFound
            if let gap = words.gap(before: range, window: Self.contextWindow) {
                let between = nsText.substring(with: gap)
                isLabeled = !matchRanges(Self.onlyLabelSigns, in: between).isEmpty
                counts = counts || (matchRanges(Self.newTopic, in: between).isEmpty
                    && !isNumberOfAThing(wordEnd: gap.location, in: nsText)
                    && !SpanishRussianRules.isMoney(range, in: nsText))
            }
            guard counts, !links.overlaps(range) else { return nil }
            return AddedNumber(range: range, isLabeled: isLabeled)
        }
    }

    /// See `numberOfAThing`. Only a few characters before the word are read.
    private func isNumberOfAThing(wordEnd: Int, in text: NSString) -> Bool {
        let start = max(0, wordEnd - 50)
        let piece = text.substring(with: NSRange(location: start, length: wordEnd - start))
        return !matchRanges(Self.numberOfAThing, in: piece).isEmpty
    }

    /// Puts `older` and the new numbers together, in text order. A new number
    /// that overlaps an older one is used only if it holds all of it.
    func adding(_ new: [AddedNumber], to older: [DetectedMatch], in text: String) -> [DetectedMatch] {
        guard !new.isEmpty else { return older }
        let olderRanges = older.map { NSRange($0.range, in: text) }
        let olderPositions = TextPositions(olderRanges)
        let added = new.map(\.range).filter { range in
            !olderPositions.overlaps(range) || olderPositions.isCovered(by: range)
        }
        let addedPositions = TextPositions(added)
        let kept = olderRanges.filter { !addedPositions.overlaps($0) }
        return (kept + added).sorted { $0.location < $1.location }.compactMap { range in
            Range(range, in: text).map { DetectedMatch(kind: .phone, range: $0) }
        }
    }
}

// MARK: - English words after the number

extension PhoneNumberDetector {

    /// "2025550143 is my cell". Not "… is my phone password", "… is my number one".
    private static let phraseAfter = try! NSRegularExpression(
        pattern: #"^[*`]{0,3}[ \t]{1,2}is[ \t]my[ \t](?:cell|phone|number|mobile)(?:[ \t](?:phone|number))?+(?![\p{L}\p{N}_-])"#
            + #"(?!\s(?:password|passcode|pin|code|bill|order|id|serial|imei|model|plan|case|account|one|1)\b)"#,
        options: [.caseInsensitive]
    )

    /// True when the words right after the number say that it is a phone number.
    static func hasPhoneWord(after end: Int, in b: [UInt8]) -> Bool {
        let piece = String(decoding: b[end..<min(b.count, end + 50)], as: UTF8.self)
        return !matchRanges(phraseAfter, in: piece).isEmpty
    }
}

/// In "тел. социальное страхование 600555014" the number is an SSN: the
/// Spanish and Russian words and the weak English forms only add findings.
extension PhoneNumberDetector: HasWeakForms {
    func clearMatches(in text: String) -> [DetectedMatch] { englishNumbers(in: text) }
}
