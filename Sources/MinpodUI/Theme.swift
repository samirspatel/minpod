import AppKit
import SwiftUI

/// Colors and type from the brushed-metal iTunes that shipped with the iPod (5th generation).
public enum iTunesTheme {
    public static func text(_ size: CGFloat) -> NSFont {
        NSFont(name: "LucidaGrande", size: size) ?? .systemFont(ofSize: size)
    }

    public static func bold(_ size: CGFloat) -> NSFont {
        NSFont(name: "LucidaGrande-Bold", size: size) ?? .boldSystemFont(ofSize: size)
    }

    public static let sourceBackground = NSColor.white
    public static let sourceHeader = NSColor(calibratedWhite: 0.15, alpha: 1)
    public static let sourceSelection = NSColor(calibratedRed: 0.55, green: 0.66, blue: 0.78, alpha: 1)
    public static let songSelection = NSColor(calibratedRed: 0.24, green: 0.50, blue: 0.88, alpha: 1)
    public static let stripe = NSColor(calibratedRed: 0.91, green: 0.95, blue: 1, alpha: 1)
    public static let selectionTop = songSelection
    public static let selectionBottom = songSelection
    public static let headerTop = NSColor(calibratedWhite: 0.99, alpha: 1)
    public static let headerBottom = NSColor(calibratedWhite: 0.94, alpha: 1)
    public static let headerLine = NSColor(calibratedWhite: 0.55, alpha: 1)
    public static let headerSeparator = NSColor(calibratedWhite: 0.78, alpha: 1)
    public static let chromeTop = NSColor(calibratedWhite: 0.93, alpha: 1)
    public static let chromeBottom = NSColor(calibratedWhite: 0.78, alpha: 1)
    public static let chromeEdge = NSColor(calibratedWhite: 0.42, alpha: 1)
    public static let lcdTop = NSColor(calibratedRed: 0.78, green: 0.84, blue: 0.76, alpha: 1)
    public static let lcdBottom = NSColor(calibratedRed: 0.90, green: 0.93, blue: 0.88, alpha: 1)
    public static let lcdText = NSColor(calibratedRed: 0.12, green: 0.16, blue: 0.12, alpha: 1)
    public static let audio = NSColor(calibratedRed: 0.27, green: 0.55, blue: 0.90, alpha: 1)
    public static let other = NSColor(calibratedRed: 0.96, green: 0.62, blue: 0.18, alpha: 1)
    public static let free = NSColor(calibratedWhite: 0.90, alpha: 1)
    public static let starOn = NSColor(calibratedRed: 0.18, green: 0.18, blue: 0.18, alpha: 1)
    public static let starOff = NSColor(calibratedWhite: 0.75, alpha: 1)

    public static var sourceBackgroundColor: Color { Color(nsColor: sourceBackground) }
    public static var chromeTopColor: Color { Color(nsColor: chromeTop) }
    public static var chromeBottomColor: Color { Color(nsColor: chromeBottom) }
}

public enum SourceItem: Hashable {
    case library
    case playlist(UInt64)
}

extension Notification.Name {
    public static let minpodGetInfo = Notification.Name("minpodGetInfo")
    public static let minpodNewPlaylist = Notification.Name("minpodNewPlaylist")
}
