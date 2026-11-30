import Foundation

/// Live progress reported while scanning, converting, copying, or exporting audio files.
public struct TransferProgress: Equatable, Sendable {
    public enum Phase: String, Sendable, Equatable {
        case scanning
        case converting
        case copying
        case artwork
        case savingDatabase
        case exporting
        case reencoding
    }

    public var phase: Phase
    public var completed: Int
    public var total: Int
    public var currentItem: String
    /// Optional 0...1 fraction; when nil, computed from `completed / total`.
    public var fraction: Double?

    public init(phase: Phase, completed: Int, total: Int, currentItem: String = "", fraction: Double? = nil) {
        self.phase = phase
        self.completed = completed
        self.total = total
        self.currentItem = currentItem
        self.fraction = fraction
    }

    /// Progress clamped to `0...1`, or `nil` when indeterminate.
    public var effectiveFraction: Double? {
        if let fraction { return min(1, max(0, fraction)) }
        guard total > 0 else { return nil }
        return min(1, max(0, Double(completed) / Double(total)))
    }

    /// Short human-readable summary for the LCD and status bar.
    public var title: String {
        let step = total > 0 ? " (\(min(completed + 1, total)) of \(total))" : ""
        switch phase {
        case .scanning:
            return total > 0 ? "Scanning Music folder (\(min(completed, total)) of \(total))…" : "Scanning Music folder…"
        case .converting:
            return "Converting\(step)…"
        case .copying:
            return "Copying\(step)…"
        case .artwork:
            return "Updating album artwork…"
        case .savingDatabase:
            return "Saving iPod database…"
        case .exporting:
            return "Exporting\(step)…"
        case .reencoding:
            return "Re-encoding\(step)…"
        }
    }

    public var detail: String {
        if currentItem.isEmpty { return title }
        switch phase {
        case .artwork, .savingDatabase:
            return title
        default:
            return "\(title) \(currentItem)"
        }
    }
}
