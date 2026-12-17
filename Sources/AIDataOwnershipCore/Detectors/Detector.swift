/// A raw match returned by a detector: what was found and where.
/// The scanner turns these into masked `Finding`s.
public struct DetectedMatch: Sendable, Equatable {
    public let kind: FindingKind
    /// Position of the match inside the text passed to `detect(in:)`.
    public let range: Range<String.Index>

    public init(kind: FindingKind, range: Range<String.Index>) {
        self.kind = kind
        self.range = range
    }
}

/// Something that looks for one type (or a few types) of sensitive data.
///
/// Detectors only report positions. They never store or log the text,
/// and masking is done centrally by the `Scanner` so it can't be forgotten.
public protocol Detector: Sendable {
    func detect(in text: String) -> [DetectedMatch]
}
