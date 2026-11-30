import AppKit
import SwiftUI
import MinpodKit

enum MetalImage {
    static let tile: NSImage = {
        let size = NSSize(width: 4, height: 64)
        let image = NSImage(size: size)
        image.lockFocus()
        let gradient = NSGradient(colors: [
            NSColor(calibratedWhite: 0.80, alpha: 1),
            NSColor(calibratedWhite: 0.72, alpha: 1),
            NSColor(calibratedWhite: 0.76, alpha: 1)
        ])
        gradient?.draw(in: NSRect(origin: .zero, size: size), angle: -90)
        for y in stride(from: 0, to: Int(size.height), by: 1) {
            let color: NSColor = y.isMultiple(of: 2)
                ? NSColor.white.withAlphaComponent(0.16)
                : NSColor.black.withAlphaComponent(0.05)
            color.setFill()
            NSRect(x: 0, y: CGFloat(y), width: size.width, height: 1).fill()
        }
        image.unlockFocus()
        return image
    }()
}

struct BrushedMetal: View {
    var body: some View {
        Image(nsImage: MetalImage.tile)
            .resizable(resizingMode: .tile)
            .allowsHitTesting(false)
    }
}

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

/// Blue capsule scrollbar from Mac OS X Tiger, the one iTunes used in these screenshots.
final class AquaScroller: NSScroller {
    override class var isCompatibleWithOverlayScrollers: Bool { false }

    override class func scrollerWidth(for controlSize: NSControl.ControlSize, scrollerStyle: NSScroller.Style) -> CGFloat {
        15
    }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        scrollerStyle = .legacy
        wantsLayer = false
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
        scrollerStyle = .legacy
        wantsLayer = false
    }

    override func draw(_ dirtyRect: NSRect) {
        let slot = rect(for: .knobSlot)
        NSColor(calibratedWhite: 0.90, alpha: 1).setFill()
        slot.fill()
        NSColor(calibratedWhite: 0.72, alpha: 1).setStroke()
        let border = NSBezierPath(rect: slot.insetBy(dx: 0.5, dy: 0.5))
        border.lineWidth = 1
        border.stroke()

        let vertical = bounds.height >= bounds.width
        let slotLen = max(vertical ? slot.height : slot.width, 1)
        var knob = rect(for: .knob)
        let knobLen = vertical ? knob.height : knob.width
        // A knob that fills the track is the "everything fits" state. iTunes keeps
        // that as an empty groove, not a solid blue bar.
        // A thumb that nearly fills the groove means there is nothing to scroll.
        // iTunes leaves that as an empty track instead of a solid blue bar.
        if knobLen / slotLen > 0.8 { return }
        knob = knob.insetBy(dx: vertical ? 2.5 : 1, dy: vertical ? 1 : 2.5)
        guard knob.width >= 4, knob.height >= 4 else { return }
        let radius = min(knob.width, knob.height) / 2
        let path = NSBezierPath(roundedRect: knob, xRadius: radius, yRadius: radius)
        NSGradient(colors: [
            NSColor(calibratedRed: 0.72, green: 0.90, blue: 1, alpha: 1),
            NSColor(calibratedRed: 0.22, green: 0.58, blue: 0.96, alpha: 1),
            NSColor(calibratedRed: 0.06, green: 0.36, blue: 0.82, alpha: 1)
        ])?.draw(in: path, angle: vertical ? -90 : 0)
        NSGraphicsContext.saveGraphicsState()
        path.addClip()
        NSGradient(colors: [
            NSColor.white.withAlphaComponent(0.05),
            NSColor.white.withAlphaComponent(0.75)
        ])?.draw(in: NSRect(x: knob.minX, y: knob.midY, width: knob.width, height: knob.height / 2), angle: 90)
        NSGraphicsContext.restoreGraphicsState()
        NSColor(calibratedRed: 0.05, green: 0.28, blue: 0.62, alpha: 1).setStroke()
        path.lineWidth = 0.8
        path.stroke()
    }
}

struct RoundMetalButton: View {
    var symbol: String
    var help: String
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 8, weight: .bold))
                .frame(width: 26, height: 18)
        }
        .buttonStyle(MetalBezelStyle(radius: 9))
        .help(help)
    }
}

struct SquareMetalButton: View {
    var symbol: String
    var help: String
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 11, weight: .medium))
                .frame(width: 22, height: 16)
        }
        .buttonStyle(MetalBezelStyle(radius: 3))
        .help(help)
    }
}

struct MetalBezelStyle: ButtonStyle {
    var radius: CGFloat

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .foregroundStyle(Color(white: 0.12))
            .background(
                LinearGradient(
                    colors: configuration.isPressed
                        ? [Color(white: 0.62), Color(white: 0.78)]
                        : [Color(white: 0.98), Color(white: 0.72)],
                    startPoint: .top, endPoint: .bottom
                )
            )
            .clipShape(RoundedRectangle(cornerRadius: radius))
            .overlay(RoundedRectangle(cornerRadius: radius).stroke(Color.black.opacity(0.55), lineWidth: 1))
            .shadow(color: .white.opacity(0.8), radius: 0, y: 1)
    }
}

struct LCDSlider: View {
    var progress: Double
    var enabled: Bool
    var onSeek: (Double) -> Void

    var body: some View {
        GeometryReader { geo in
            let width = max(geo.size.width, 1)
            let x = width * min(1, max(0, progress))
            ZStack(alignment: .leading) {
                Capsule()
                    .fill(Color.black.opacity(0.28))
                    .frame(height: 4)
                    .padding(.horizontal, 5)
                Circle()
                    .fill(
                        LinearGradient(colors: [Color(white: 0.95), Color(white: 0.62)], startPoint: .top, endPoint: .bottom)
                    )
                    .overlay(Circle().stroke(Color.black.opacity(0.55), lineWidth: 0.6))
                    .frame(width: 12, height: 12)
                    .offset(x: min(max(0, x - 6), width - 12))
            }
            .frame(maxHeight: .infinity)
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0).onChanged { value in
                    guard enabled else { return }
                    onSeek(min(1, max(0, value.location.x / width)))
                }
            )
        }
        .frame(height: 14)
    }
}

struct VolumeSlider: View {
    var volume: Double
    var onChange: (Double) -> Void

    var body: some View {
        HStack(spacing: 3) {
            Image(systemName: "speaker.fill")
                .font(.system(size: 7))
                .foregroundStyle(Color(white: 0.25))
            LCDSlider(progress: volume, enabled: true, onSeek: onChange)
                .frame(width: 78)
            Image(systemName: "speaker.wave.2.fill")
                .font(.system(size: 8))
                .foregroundStyle(Color(white: 0.25))
        }
    }
}

struct BrowseEye: View {
    var on: Bool

    var body: some View {
        ZStack {
            Circle()
                .fill(
                    LinearGradient(
                        colors: on ? [Color(white: 0.7), Color(white: 0.9)] : [Color(white: 0.98), Color(white: 0.75)],
                        startPoint: .top, endPoint: .bottom
                    )
                )
            Circle().stroke(Color.black.opacity(0.5), lineWidth: 1)
            Circle().fill(Color(red: 0.22, green: 0.48, blue: 0.86)).padding(4)
            Circle().fill(Color(red: 0.35, green: 0.78, blue: 0.38)).padding(7)
            Circle().fill(Color(red: 0.95, green: 0.85, blue: 0.25)).padding(9)
            Circle().fill(Color.black).padding(11)
            Circle().fill(Color.white).frame(width: 3, height: 3).offset(x: -2, y: -2)
        }
        .frame(width: 28, height: 28)
        .shadow(color: .white.opacity(0.7), radius: 0, y: 1)
    }
}

struct BrowserBar: View {
    var tracks: [Track]
    @Binding var genre: String?
    @Binding var artist: String?
    @Binding var album: String?

    private var genres: [String] { unique(\.genre, in: tracks) }
    private var artists: [String] {
        unique(\.artist, in: tracks.filter { genre == nil || $0.genre == genre })
    }
    private var albums: [String] {
        unique(\.album, in: tracks.filter {
            (genre == nil || $0.genre == genre) && (artist == nil || $0.artist == artist)
        })
    }

    var body: some View {
        HStack(spacing: 0) {
            FilterColumn(choices: genres, selection: genre) {
                genre = $0
                artist = nil
                album = nil
            }
            Rectangle().fill(Color(white: 0.7)).frame(width: 1)
            FilterColumn(choices: artists, selection: artist) {
                artist = $0
                album = nil
            }
            Rectangle().fill(Color(white: 0.7)).frame(width: 1)
            FilterColumn(choices: albums, selection: album) {
                album = $0
            }
        }
        .frame(height: 128)
        .background(Color.white)
    }

    private func unique(_ key: KeyPath<Track, String>, in rows: [Track]) -> [String] {
        Array(Set(rows.map { $0[keyPath: key] })).sorted {
            $0.localizedStandardCompare($1) == .orderedAscending
        }
    }
}

struct FilterColumn: View {
    var choices: [String]
    var selection: String?
    var onSelect: (String?) -> Void

    var body: some View {
        FilterList(choices: choices, selection: selection, onSelect: onSelect)
    }
}

struct FilterList: NSViewRepresentable {
    var choices: [String]
    var selection: String?
    var onSelect: (String?) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(onSelect: onSelect) }

    func makeNSView(context: Context) -> NSScrollView {
        let table = NSTableView()
        table.headerView = nil
        table.style = .plain
        table.selectionHighlightStyle = .none
        table.backgroundColor = .white
        table.rowHeight = 16
        table.intercellSpacing = NSSize(width: 0, height: 0)
        table.focusRingType = .none
        let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("filter"))
        column.resizingMask = .autoresizingMask
        table.addTableColumn(column)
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
        context.coordinator.choices = choices
        context.coordinator.selection = selection
        context.coordinator.onSelect = onSelect
        context.coordinator.table?.reloadData()
        let index = selection.flatMap { choices.firstIndex(of: $0) }.map { $0 + 1 } ?? 0
        context.coordinator.applying = true
        context.coordinator.table?.selectRowIndexes(IndexSet(integer: index), byExtendingSelection: false)
        context.coordinator.applying = false
        if let table = context.coordinator.table, let col = table.tableColumns.first {
            let width = scroll.contentView.bounds.width
            if width > 1 { col.width = width }
        }
    }

    final class Coordinator: NSObject, NSTableViewDataSource, NSTableViewDelegate {
        var choices: [String] = []
        var selection: String?
        var onSelect: (String?) -> Void
        var applying = false
        weak var table: NSTableView?

        init(onSelect: @escaping (String?) -> Void) { self.onSelect = onSelect }

        func numberOfRows(in tableView: NSTableView) -> Int { choices.count + 1 }

        func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
            let id = NSUserInterfaceItemIdentifier("filterCell")
            let cell = tableView.makeView(withIdentifier: id, owner: self) as? SongTextCell ?? SongTextCell(align: .left)
            cell.identifier = id
            cell.textField?.stringValue = row == 0 ? "All" : display(choices[row - 1])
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
