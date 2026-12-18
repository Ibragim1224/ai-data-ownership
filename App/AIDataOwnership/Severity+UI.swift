import ExportImportKit
import SwiftUI

// How each severity looks. The design research asks for color + icon (a
// different shape each) + word, so color is never the only signal, and calm
// words instead of alarm words.
extension Severity {
    var color: Color {
        switch self {
        case .safe: .green
        case .caution: .yellow
        case .danger: .red
        }
    }

    var title: String {
        switch self {
        case .safe: "Safe"
        case .caution: "Caution"
        case .danger: "Needs attention"
        }
    }

    var symbolName: String {
        switch self {
        case .safe: "checkmark.shield.fill"
        case .caution: "exclamationmark.triangle.fill"
        case .danger: "xmark.octagon.fill"
        }
    }
}
