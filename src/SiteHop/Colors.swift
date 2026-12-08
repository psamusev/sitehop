import AppKit

/// Green for a passed check, red for a failure, grey for progress and notes.
func resultColor(for line: String) -> NSColor {
    if line.hasPrefix("✓") || line.hasPrefix("All ") || line.hasPrefix("Switched ") || line.contains(" are ticked") {
        return .systemGreen
    }
    if line.hasPrefix("⚠") { return .systemOrange }
    if line.hasPrefix("✗") || line.contains("don’t load") || line.hasPrefix("Can’t") || line.hasPrefix("No ")
        || line.contains("didn’t") {
        return .systemRed
    }
    return .secondaryLabelColor
}

func coloredLines(_ text: String, font: NSFont) -> NSAttributedString {
    let result = NSMutableAttributedString()
    for (index, line) in text.components(separatedBy: "\n").enumerated() {
        result.append(NSAttributedString(string: (index == 0 ? "" : "\n") + line,
                                         attributes: [.foregroundColor: resultColor(for: line), .font: font]))
    }
    return result
}
