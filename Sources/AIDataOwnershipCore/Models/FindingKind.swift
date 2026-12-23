/// The types of sensitive data the scanner can find.
public enum FindingKind: String, Sendable, CaseIterable, Codable {
    case ssn
    case creditCard
    case apiKey
    case password
    case privateKey
    case bankAccount
    case iban
    case passport
    case email

    /// Human-readable name for the UI.
    public var displayName: String {
        switch self {
        case .ssn: "Social Security number"
        case .creditCard: "Credit card number"
        case .apiKey: "API key"
        case .password: "Password"
        case .privateKey: "Private key"
        case .bankAccount: "Bank account number"
        case .iban: "IBAN"
        case .passport: "Passport number"
        case .email: "Email address"
        }
    }

    /// How risky this kind of data is.
    /// Kinds that can be used for fraud or account takeover are red.
    /// Contact details that people often share on purpose (email) are yellow.
    public var severity: Severity {
        switch self {
        case .ssn, .creditCard, .apiKey, .password, .privateKey, .bankAccount, .iban, .passport:
            .danger
        case .email:
            .caution
        }
    }
}
