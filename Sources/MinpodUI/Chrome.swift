import AppKit
import SwiftUI
import MinpodKit

// MARK: - Window gradient

/// The light gray gradient behind the toolbar and status bar.
struct ChromeGradient: View {
    var top: NSColor = iTunesTheme.chromeTop
    var bottom: NSColor = iTunesTheme.chromeBottom

    var body: some View {
        LinearGradient(
            colors: [Color(nsColor: top), Color(nsColor: bottom)],
            startPoint: .top, endPoint: .bottom
        )
        .allowsHitTesting(false)
    }
}

// MARK: - Flat buttons

/// iTunes 11's borderless controls: a dark glyph etched with a white shadow
/// that darkens while pressed.
struct FlatGlyphStyle: ButtonStyle {
    var on: Bool = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .foregroundStyle(on
                ? Color(red: 0.16, green: 0.45, blue: 0.86)
                : Color(nsColor: iTunesTheme.glyph).opacity(configuration.isPressed ? 1 : 0.92))
            .brightness(configuration.isPressed ? -0.15 : 0)
            .shadow(color: Color.white.opacity(0.85), radius: 0, x: 0, y: 1)
            .contentShape(Rectangle())
    }
}

/// Previous, play/pause and next in the top-left of the toolbar.
struct TransportButton: View {
    var symbol: String
    var size: CGFloat
    var help: String
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: size, weight: .regular))
                .frame(width: size * 1.9, height: 28)
        }
        .buttonStyle(FlatGlyphStyle())
        .focusable(false)
        .help(help)
    }
}

/// Small borderless glyph button for the status bar and the LCD.
struct BarButton: View {
    var symbol: String
    var help: String
    var on: Bool = false
    var enabled: Bool = true
    var size: CGFloat = 12
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: size, weight: .semibold))
                .frame(width: size + 10, height: size + 8)
        }
        .buttonStyle(FlatGlyphStyle(on: on))
        .focusable(false)
        .disabled(!enabled)
        .opacity(enabled ? 1 : 0.4)
        .help(help)
    }
}

// MARK: - Sliders

/// Thin dark groove with a round white knob: iTunes 11's volume slider.
struct ThinSlider: View {
    var value: Double
    var onChange: (Double) -> Void

    var body: some View {
        GeometryReader { geo in
            let knob: CGFloat = 13
            let width = max(geo.size.width, knob + 1)
            let x = (width - knob) * min(1, max(0, value))
            ZStack(alignment: .leading) {
                Capsule()
                    .fill(LinearGradient(colors: [Color(white: 0.42), Color(white: 0.58)], startPoint: .top, endPoint: .bottom))
                    .frame(height: 3)
                    .shadow(color: Color.white.opacity(0.8), radius: 0, x: 0, y: 1)
                Circle()
                    .fill(LinearGradient(colors: [Color.white, Color(white: 0.86)], startPoint: .top, endPoint: .bottom))
                    .overlay(Circle().strokeBorder(Color.black.opacity(0.35), lineWidth: 0.7))
                    .shadow(color: Color.black.opacity(0.25), radius: 0.8, x: 0, y: 0.6)
                    .frame(width: knob, height: knob)
                    .offset(x: x)
            }
            .frame(maxHeight: .infinity)
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0).onChanged { drag in
                    let fraction = (drag.location.x - knob / 2) / (width - knob)
                    onChange(min(1, max(0, Double(fraction))))
                }
            )
        }
        .frame(height: 15)
    }
}

struct VolumeSlider: View {
    var volume: Double
    var onChange: (Double) -> Void

    var body: some View {
        HStack(spacing: 5) {
            Button { onChange(0) } label: {
                Image(systemName: "speaker.fill")
                    .font(.system(size: 9))
                    .foregroundStyle(Color(nsColor: iTunesTheme.glyph))
            }
            .buttonStyle(.plain)
            .focusable(false)
            .help("Mute")
            ThinSlider(value: volume, onChange: onChange)
                .frame(width: 80)
            Button { onChange(1) } label: {
                Image(systemName: "speaker.wave.3.fill")
                    .font(.system(size: 9))
                    .foregroundStyle(Color(nsColor: iTunesTheme.glyph))
            }
            .buttonStyle(.plain)
            .focusable(false)
            .help("Maximum Volume")
        }
    }
}

/// Song position in the LCD: a thin rounded groove that fills dark gray.
/// Dragging moves the bar and seeks once on release — seeking on every mouse
/// move would crackle.
struct LCDProgress: View {
    var progress: Double
    var enabled: Bool
    var onSeek: (Double) -> Void
    @State private var dragging: Double?

    var body: some View {
        GeometryReader { geo in
            let width = max(geo.size.width, 8)
            let x = width * min(1, max(0, dragging ?? progress))
            ZStack(alignment: .leading) {
                Capsule()
                    .fill(Color(white: 0.97))
                    .overlay(Capsule().strokeBorder(Color(white: 0.55), lineWidth: 0.8))
                    .frame(height: 5)
                Capsule()
                    .fill(Color(white: 0.38))
                    .frame(width: max(5, x), height: 5)
            }
            .frame(maxHeight: .infinity)
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { drag in
                        guard enabled else { return }
                        dragging = min(1, max(0, Double(drag.location.x / width)))
                    }
                    .onEnded { drag in
                        guard enabled else { return }
                        let target = min(1, max(0, Double(drag.location.x / width)))
                        dragging = nil
                        onSeek(target)
                    }
            )
        }
        .frame(height: 10)
    }
}

/// Classic OS X Mountain Lion / iTunes 11 glossy blue determinate progress bar
/// shown in the LCD and bottom status bar while copying/converting/exporting files.
struct TransferProgressBar: View {
    /// `0...1`, or `nil` for indeterminate.
    var fraction: Double?
    var height: CGFloat = 7

    var body: some View {
        GeometryReader { geo in
            let width = max(geo.size.width, 8)
            let frac = min(1, max(0, fraction ?? 0))
            ZStack(alignment: .leading) {
                Capsule()
                    .fill(LinearGradient(
                        colors: [Color(white: 0.84), Color(white: 0.94)],
                        startPoint: .top, endPoint: .bottom
                    ))
                    .overlay(Capsule().strokeBorder(Color(white: 0.58), lineWidth: 0.7))
                if fraction != nil {
                    Capsule()
                        .fill(LinearGradient(
                            colors: [
                                Color(red: 0.44, green: 0.72, blue: 0.98),
                                Color(red: 0.18, green: 0.49, blue: 0.88),
                                Color(red: 0.28, green: 0.60, blue: 0.94)
                            ],
                            startPoint: .top, endPoint: .bottom
                        ))
                        .frame(width: frac <= 0 ? 0 : max(height, width * frac))
                        .animation(.easeOut(duration: 0.15), value: frac)
                }
            }
        }
        .frame(height: height)
    }
}

/// Non-intrusive OS X-style info bar displayed when a click-wheel iPod is
/// plugged into USB with Disk Mode turned off.
struct DiskModeBanner: View {
    var deviceName: String
    var onShowInstructions: () -> Void
    var onCheckAgain: () -> Void

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.system(size: 13))
                .foregroundStyle(Color(red: 0.72, green: 0.44, blue: 0.04))
            Text("\(deviceName) is connected, but Disk Mode is off. Turn on Disk Mode so Minpod can manage its music.")
                .font(Font(iTunesTheme.text(11)))
                .foregroundStyle(Color(white: 0.14))
                .lineLimit(2)
            Spacer(minLength: 8)
            Button("How to Turn On Disk Mode…", action: onShowInstructions)
                .controlSize(.small)
            Button("Check Again", action: onCheckAgain)
                .controlSize(.small)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 7)
        .background(
            LinearGradient(
                colors: [
                    Color(red: 0.99, green: 0.96, blue: 0.84),
                    Color(red: 0.96, green: 0.91, blue: 0.74)
                ],
                startPoint: .top, endPoint: .bottom
            )
        )
        .overlay(alignment: .bottom) {
            Rectangle().fill(Color(red: 0.78, green: 0.69, blue: 0.44)).frame(height: 1)
        }
    }
}

/// The silver display in the middle of the toolbar.
struct LCDPanel<Content: View>: View {
    @ViewBuilder var content: Content

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 4, style: .continuous)
        content
            .frame(maxWidth: .infinity)
            .frame(height: 46)
            .background(
                LinearGradient(
                    colors: [Color(nsColor: iTunesTheme.lcdTop), Color(nsColor: iTunesTheme.lcdBottom)],
                    startPoint: .top, endPoint: .bottom
                )
            )
            .overlay(alignment: .top) {
                LinearGradient(colors: [Color.black.opacity(0.08), Color.black.opacity(0)], startPoint: .top, endPoint: .bottom)
                    .frame(height: 3)
                    .allowsHitTesting(false)
            }
            .clipShape(shape)
            .overlay(shape.strokeBorder(Color(nsColor: iTunesTheme.lcdBorder), lineWidth: 1))
            .shadow(color: Color.white.opacity(0.8), radius: 0, x: 0, y: 1)
    }
}

/// Square album art at the left of the LCD, or a gray note when there's none.
struct LCDArtwork: View {
    var image: NSImage?

    var body: some View {
        ZStack {
            if let image {
                Image(nsImage: image)
                    .resizable()
                    .interpolation(.high)
                    .aspectRatio(contentMode: .fill)
            } else {
                LinearGradient(colors: [Color(white: 0.90), Color(white: 0.78)], startPoint: .top, endPoint: .bottom)
                Image(systemName: "music.note")
                    .font(.system(size: 20, weight: .light))
                    .foregroundStyle(Color(white: 0.55))
            }
        }
        .frame(width: 46, height: 46)
        .clipped()
        .overlay(alignment: .trailing) {
            Rectangle().fill(Color(nsColor: iTunesTheme.lcdBorder)).frame(width: 1)
        }
    }
}

// MARK: - Scrollers

@MainActor
func installAquaScrollers(_ scroll: NSScrollView, horizontal: Bool) {
    scroll.scrollerStyle = .legacy
    scroll.autohidesScrollers = false
    scroll.hasVerticalScroller = true
    scroll.hasHorizontalScroller = horizontal
    scroll.verticalScroller = AquaScroller(frame: .zero)
    if horizontal {
        scroll.horizontalScroller = AquaScroller(frame: .zero)
    }
    scroll.verticalScroller?.scrollerStyle = .legacy
    scroll.horizontalScroller?.scrollerStyle = .legacy
}

/// Mountain Lion's always-visible scroll bar: a pale track and a gray capsule knob.
final class AquaScroller: NSScroller {
    override class var isCompatibleWithOverlayScrollers: Bool { false }

    override class func scrollerWidth(for controlSize: NSControl.ControlSize, scrollerStyle: NSScroller.Style) -> CGFloat {
        15
    }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        scrollerStyle = .legacy
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
        scrollerStyle = .legacy
    }

    override func draw(_ dirtyRect: NSRect) {
        let vertical = bounds.height >= bounds.width
        NSGradient(colors: [NSColor(calibratedWhite: 0.93, alpha: 1), NSColor(calibratedWhite: 0.98, alpha: 1)])?
            .draw(in: bounds, angle: vertical ? 0 : 90)
        NSColor(calibratedWhite: 0.85, alpha: 1).setFill()
        if vertical {
            NSRect(x: 0, y: 0, width: 1, height: bounds.height).fill()
        } else {
            NSRect(x: 0, y: isFlipped ? 0 : bounds.maxY - 1, width: bounds.width, height: 1).fill()
        }

        let slot = rect(for: .knobSlot)
        let slotLen = max(vertical ? slot.height : slot.width, 1)
        var knob = rect(for: .knob)
        let knobLen = vertical ? knob.height : knob.width
        // Nothing to scroll: leave the track empty.
        if knobLen / slotLen > 0.97 || knob.isEmpty { return }
        knob = knob.insetBy(dx: vertical ? 4 : 2, dy: vertical ? 2 : 4)
        guard knob.width >= 4, knob.height >= 4 else { return }
        let radius = min(knob.width, knob.height) / 2
        let path = NSBezierPath(roundedRect: knob, xRadius: radius, yRadius: radius)
        NSColor(calibratedWhite: 0.0, alpha: 0.32).setFill()
        path.fill()
    }
}

struct FilterColumn: View {
    var title: String
    var plural: String
    var choices: [String]
    var selection: String?
    var onSelect: (String?) -> Void

    var body: some View {
        FilterList(title: title, plural: plural, choices: choices, selection: selection, onSelect: onSelect)
    }
}

struct FilterList: NSViewRepresentable {
    var title: String
    var plural: String
    var choices: [String]
    var selection: String?
    var onSelect: (String?) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(singular: title, plural: plural, onSelect: onSelect) }

    func makeNSView(context: Context) -> NSScrollView {
        let table = NSTableView()
        table.headerView = NSTableHeaderView()
        table.style = .plain
        table.selectionHighlightStyle = .none
        table.backgroundColor = .white
        table.rowHeight = 17
        table.intercellSpacing = NSSize(width: 0, height: 0)
        table.focusRingType = .none
        let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("filter"))
        column.resizingMask = .autoresizingMask
        let header = iTunesHeaderCell()
        header.stringValue = title
        header.alignment = .left
        column.headerCell = header
        column.title = title
        table.addTableColumn(column)
        table.headerView?.frame.size.height = 17
        table.dataSource = context.coordinator
        table.delegate = context.coordinator
        context.coordinator.table = table
        let scroll = NSScrollView()
        scroll.drawsBackground = true
        scroll.backgroundColor = .white
        scroll.borderType = .noBorder
        scroll.documentView = table
        installAquaScrollers(scroll, horizontal: false)
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        let coord = context.coordinator
        let choicesChanged = coord.choices != choices
        coord.choices = choices
        coord.selection = selection
        coord.onSelect = onSelect
        if choicesChanged {
            coord.table?.reloadData()
        }
        let index = selection.flatMap { choices.firstIndex(of: $0) }.map { $0 + 1 } ?? 0
        if let table = coord.table, table.selectedRow != index || choicesChanged {
            coord.applying = true
            table.selectRowIndexes(IndexSet(integer: index), byExtendingSelection: false)
            coord.applying = false
        }
        if let table = coord.table, let col = table.tableColumns.first {
            let width = scroll.contentView.bounds.width
            if width > 1 && abs(col.width - width) > 0.5 { col.width = width }
        }
    }

    final class Coordinator: NSObject, NSTableViewDataSource, NSTableViewDelegate {
        var choices: [String] = []
        var selection: String?
        var onSelect: (String?) -> Void
        var applying = false
        let singular: String
        let plural: String
        weak var table: NSTableView?

        init(singular: String, plural: String, onSelect: @escaping (String?) -> Void) {
            self.singular = singular
            self.plural = plural
            self.onSelect = onSelect
        }

        func numberOfRows(in tableView: NSTableView) -> Int { choices.count + 1 }

        func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
            let id = NSUserInterfaceItemIdentifier("filterCell")
            let cell = tableView.makeView(withIdentifier: id, owner: self) as? SongTextCell ?? SongTextCell(align: .left)
            cell.identifier = id
            let n = choices.count
            cell.textField?.stringValue = row == 0
                ? "All (\(n) \(n == 1 ? singular : plural))"
                : display(choices[row - 1])
            cell.textField?.font = iTunesTheme.text(11)
            return cell
        }

        func tableView(_ tableView: NSTableView, rowViewForRow row: Int) -> NSTableRowView? {
            let id = NSUserInterfaceItemIdentifier("filterRow")
            let view = tableView.makeView(withIdentifier: id, owner: self) as? SongRowView ?? SongRowView()
            view.identifier = id
            view.rowIndex = row
            return view
        }

        func tableViewSelectionDidChange(_ notification: Notification) {
            guard !applying, let table else { return }
            let row = table.selectedRow
            if row <= 0 {
                onSelect(nil)
            } else if choices.indices.contains(row - 1) {
                onSelect(choices[row - 1])
            }
        }

        private func display(_ value: String) -> String { value.isEmpty ? "Unknown" : value }
    }
}
