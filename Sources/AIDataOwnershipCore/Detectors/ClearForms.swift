/// A detector that also finds weak forms: ways of writing that were added later
/// and are easy to mix up with something else.
///
/// Weak forms only add findings. A rule that asks "does another detector know
/// this number already?" must not count them: else a red number (a bank
/// account) could become a yellow one (a phone number or an email address).
protocol HasWeakForms: Detector {
    /// Everything that `detect` finds, without the weak forms.
    func clearMatches(in text: String) -> [DetectedMatch]
}

/// A detector without its weak forms. If it has none, nothing changes.
struct ClearForms: Detector {
    let detector: any Detector

    func detect(in text: String) -> [DetectedMatch] {
        (detector as? any HasWeakForms)?.clearMatches(in: text) ?? detector.detect(in: text)
    }
}

extension Detector {
    var clearForms: any Detector { ClearForms(detector: self) }
}
