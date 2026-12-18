/// How risky a finding is. Shown as a traffic-light colour in the app.
///
/// The cases are ordered from least to most risky, so `Severity` can be
/// compared: `.danger > .caution`.
public enum Severity: Int, Sendable, Comparable, CaseIterable, Codable {
    /// Green: nothing sensitive.
    case safe = 0
    /// Yellow: might be sensitive, worth a look.
    case caution = 1
    /// Red: sensitive data that should not be in a chat log.
    case danger = 2

    /// Colour name for the UI.
    public var colorName: String {
        switch self {
        case .safe: "green"
        case .caution: "yellow"
        case .danger: "red"
        }
    }

    public static func < (lhs: Severity, rhs: Severity) -> Bool {
        lhs.rawValue < rhs.rawValue
    }
}
