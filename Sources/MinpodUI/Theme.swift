import AppKit
import SwiftUI

/// Colors and type from iTunes 11 on OS X Mountain Lion (late 2012): the light
/// gray toolbar with a silver LCD, the blue-gray sidebar and flat list headers.
public enum iTunesTheme {
    public static func text(_ size: CGFloat) -> NSFont {
        NSFont(name: "LucidaGrande", size: size) ?? .systemFont(ofSize: size)
    }

    public static func bold(_ size: CGFloat) -> NSFont {
        NSFont(name: "LucidaGrande-Bold", size: size) ?? .boldSystemFont(ofSize: size)
    }

    // Toolbar: light at the top, mid gray at the bottom.
    public static let chromeTop = NSColor(calibratedWhite: 0.91, alpha: 1)
    public static let chromeBottom = NSColor(calibratedWhite: 0.78, alpha: 1)
    public static let chromeEdge = NSColor(calibratedWhite: 0.53, alpha: 1)
    // Status bar along the bottom.
    public static let barTop = NSColor(calibratedWhite: 0.92, alpha: 1)
    public static let barBottom = NSColor(calibratedWhite: 0.83, alpha: 1)
    // View switcher strip above the list (Songs, Albums, …).
    public static let stripTop = NSColor(calibratedWhite: 0.97, alpha: 1)
    public static let stripBottom = NSColor(calibratedWhite: 0.90, alpha: 1)

    // LCD: brushed silver with dark gray text.
    public static let lcdTop = NSColor(calibratedWhite: 0.99, alpha: 1)
    public static let lcdBottom = NSColor(calibratedWhite: 0.89, alpha: 1)
    public static let lcdText = NSColor(calibratedWhite: 0.18, alpha: 1)
    public static let lcdSubtext = NSColor(calibratedWhite: 0.36, alpha: 1)
    public static let lcdBorder = NSColor(calibratedWhite: 0.60, alpha: 1)
    /// Flat glyphs for the transport and bar buttons.
    public static let glyph = NSColor(calibratedWhite: 0.22, alpha: 1)

    // Sidebar.
    public static let sourceBackground = NSColor(calibratedRed: 0.867, green: 0.894, blue: 0.922, alpha: 1)
    public static let sourceHeader = NSColor(calibratedRed: 0.44, green: 0.49, blue: 0.55, alpha: 1)
    public static let sourceText = NSColor(calibratedWhite: 0.08, alpha: 1)
    public static let sourceEdge = NSColor(calibratedWhite: 0.62, alpha: 1)
    public static let sourceSelection = NSColor(calibratedRed: 0.33, green: 0.56, blue: 0.84, alpha: 1)
    public static let sourceSelectionTop = NSColor(calibratedRed: 0.42, green: 0.63, blue: 0.89, alpha: 1)
    public static let sourceSelectionBottom = NSColor(calibratedRed: 0.20, green: 0.44, blue: 0.78, alpha: 1)
    public static let sourceSelectionLine = NSColor(calibratedRed: 0.31, green: 0.54, blue: 0.84, alpha: 1)
    public static let sourceInactiveTop = NSColor(calibratedRed: 0.70, green: 0.74, blue: 0.80, alpha: 1)
    public static let sourceInactiveBottom = NSColor(calibratedRed: 0.55, green: 0.60, blue: 0.67, alpha: 1)
    public static let sourceInactiveLine = NSColor(calibratedRed: 0.62, green: 0.66, blue: 0.72, alpha: 1)

    // Song list.
    public static let songSelection = NSColor(calibratedRed: 0.22, green: 0.46, blue: 0.84, alpha: 1)
    /// Used when the list is not focused.
    public static let songSelectionInactive = NSColor(calibratedWhite: 0.83, alpha: 1)
    /// Mountain Lion's faint alternating row color.
    public static let stripe = NSColor(calibratedRed: 0.953, green: 0.965, blue: 0.98, alpha: 1)
    public static let selectionTop = songSelection
    public static let selectionBottom = songSelection

    // Flat column headers; the sorted column is tinted blue.
    public static let headerTop = NSColor(calibratedWhite: 1, alpha: 1)
    public static let headerBottom = NSColor(calibratedWhite: 0.92, alpha: 1)
    public static let headerGloss = [
        NSColor(calibratedWhite: 1.00, alpha: 1), NSColor(calibratedWhite: 0.96, alpha: 1),
        NSColor(calibratedWhite: 0.96, alpha: 1), NSColor(calibratedWhite: 0.92, alpha: 1)
    ]
    public static let headerSortGloss = [
        NSColor(calibratedRed: 0.89, green: 0.93, blue: 0.98, alpha: 1),
        NSColor(calibratedRed: 0.84, green: 0.89, blue: 0.96, alpha: 1),
        NSColor(calibratedRed: 0.84, green: 0.89, blue: 0.96, alpha: 1),
        NSColor(calibratedRed: 0.78, green: 0.85, blue: 0.94, alpha: 1)
    ]
    public static let headerLine = NSColor(calibratedWhite: 0.70, alpha: 1)
    public static let headerSeparator = NSColor(calibratedWhite: 0.83, alpha: 1)

    public static let audio = NSColor(calibratedRed: 0.27, green: 0.55, blue: 0.90, alpha: 1)
    public static let other = NSColor(calibratedRed: 0.96, green: 0.62, blue: 0.18, alpha: 1)
    public static let free = NSColor(calibratedWhite: 0.90, alpha: 1)
    public static let starOn = NSColor(calibratedRed: 0.18, green: 0.18, blue: 0.18, alpha: 1)
    public static let starOff = NSColor(calibratedWhite: 0.75, alpha: 1)

    public static var sourceBackgroundColor: Color { Color(nsColor: sourceBackground) }
    public static var chromeTopColor: Color { Color(nsColor: chromeTop) }
    public static var chromeBottomColor: Color { Color(nsColor: chromeBottom) }

    /// Draw a header gradient through four stops (top, middle, middle, bottom).
    public static func drawGloss(_ colors: [NSColor], in rect: NSRect, flipped: Bool) {
        guard colors.count == 4 else { return }
        let gradient = NSGradient(colorsAndLocations:
            (colors[0], 0), (colors[1], 0.5), (colors[2], 0.5), (colors[3], 1))
        // The first color goes on top. Angles run toward +y, which is down in a flipped view.
        gradient?.draw(in: rect, angle: flipped ? 90 : -90)
    }

    /// True when `view` is the first responder of the key window.
    @MainActor
    public static func hasFocus(_ view: NSView) -> Bool {
        guard let window = view.window, window.isKeyWindow else { return false }
        return window.firstResponder === view
    }
}

public enum SourceItem: Hashable {
    case localMusic
    case library
    case playlist(UInt64)
}

extension Notification.Name {
    public static let minpodGetInfo = Notification.Name("minpodGetInfo")
    public static let minpodNewPlaylist = Notification.Name("minpodNewPlaylist")
    public static let minpodDiskModeHelp = Notification.Name("minpodDiskModeHelp")
    public static let minpodChooseMusicFolder = Notification.Name("minpodChooseMusicFolder")
    public static let minpodRefreshLocal = Notification.Name("minpodRefreshLocal")
}
