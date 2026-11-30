import AppKit
import SwiftUI
import MinpodKit

/// iTunes 6 source list: the iPod with its playlists tucked underneath.
/// Accepts files and songs dropped onto a row.
public struct SourceList: NSViewRepresentable {
    public var deviceName: String?
    public var playlists: [ITunesDB.PlaylistInfo]
    public var selection: Binding<SourceItem>
    public var enabled: Bool
    public var onImportFiles: ( _ urls: [URL], _ playlistID: UInt64?) -> Void
    public var onAddTracks: (_ playlistID: UInt64, _ trackIDs: [UInt32]) -> Void
    public var onRename: (UInt64) -> Void
    public var onDeletePlaylist: (UInt64) -> Void
    public var onEject: () -> Void
    /// Space in the sidebar plays/pauses, as it does anywhere in iTunes.
    public var onPlayPause: () -> Void = {}

    public init(
        deviceName: String?,
        playlists: [ITunesDB.PlaylistInfo],
        selection: Binding<SourceItem>,
        enabled: Bool,
        onImportFiles: @escaping ([URL], UInt64?) -> Void,
        onAddTracks: @escaping (UInt64, [UInt32]) -> Void,
        onRename: @escaping (UInt64) -> Void,
        onDeletePlaylist: @escaping (UInt64) -> Void,
        onEject: @escaping () -> Void = {}
    ) {
        self.deviceName = deviceName
        self.playlists = playlists
        self.selection = selection
        self.enabled = enabled
        self.onImportFiles = onImportFiles
        self.onAddTracks = onAddTracks
        self.onRename = onRename
        self.onDeletePlaylist = onDeletePlaylist
        self.onEject = onEject
    }

    public func makeCoordinator() -> Coordinator { Coordinator(parent: self) }

    public func makeNSView(context: Context) -> NSScrollView {
        let table = SourceTableView()
        table.headerView = nil
        table.style = .plain
        table.selectionHighlightStyle = .none
        table.allowsMultipleSelection = false
        table.allowsEmptySelection = false
        table.backgroundColor = iTunesTheme.sourceBackground
        table.intercellSpacing = NSSize(width: 0, height: 0)
        table.rowHeight = 20
        table.focusRingType = .none
        table.columnAutoresizingStyle = .lastColumnOnlyAutoresizingStyle
        table.registerForDraggedTypes([.fileURL, DragPasteboard.filenames, DragPasteboard.trackID])
        table.draggingDestinationFeedbackStyle = .regular
        table.dataSource = context.coordinator
        table.delegate = context.coordinator
        table.target = context.coordinator
        table.doubleAction = #selector(Coordinator.doubleClicked(_:))
        let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("source"))
        column.resizingMask = .autoresizingMask
        table.addTableColumn(column)
        context.coordinator.table = table

        let scroll = SourceScrollView()
        scroll.drawsBackground = true
        scroll.backgroundColor = iTunesTheme.sourceBackground
        scroll.borderType = .noBorder
        scroll.documentView = table
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.scrollerStyle = .overlay
        return scroll
    }

    public func updateNSView(_ scroll: NSScrollView, context: Context) {
        let coord = context.coordinator
        coord.parent = self
        let rows = Self.rows(deviceName: deviceName, playlists: playlists)
        let name = deviceName ?? "iPod"
        if coord.rows != rows || coord.deviceName != name || coord.connected != (deviceName != nil) {
            coord.rows = rows
            coord.deviceName = name
            coord.connected = deviceName != nil
            // reloadData keeps the selected *index*, which now points at a
            // different item when playlists are added or removed. Don't let
            // that leak into the app; reselect the item that's really chosen.
            coord.reload()
        }
        coord.enabled = enabled
        coord.applySelection(selection.wrappedValue)
    }

    static func rows(deviceName: String?, playlists: [ITunesDB.PlaylistInfo]) -> [SourceRow] {
        _ = deviceName
        var rows: [SourceRow] = [.header("DEVICES"), .music]
        for pl in playlists {
            rows.append(.playlist(id: pl.id, name: pl.name))
        }
        return rows
    }

    @MainActor
    public final class Coordinator: NSObject, NSTableViewDataSource, NSTableViewDelegate {
        var parent: SourceList
        var rows: [SourceRow] = []
        var deviceName = "iPod"
        var connected = false
        var enabled = true
        weak var table: SourceTableView?
        private var applyingSelection = false

        init(parent: SourceList) { self.parent = parent }

        func reload() {
            guard let table else { return }
            applyingSelection = true
            table.reloadData()
            applyingSelection = false
            applySelection(parent.selection.wrappedValue)
            refreshRowFocus(in: table)
        }

        func applySelection(_ item: SourceItem) {
            guard let table, !applyingSelection else { return }
            let index: Int? = {
                switch item {
                case .library: return rows.firstIndex { if case .music = $0 { return true }; return false }
                case .playlist(let id):
                    return rows.firstIndex {
                        if case .playlist(let pid, _) = $0 { return pid == id }
                        return false
                    }
                }
            }()
            // An item that's gone (a deleted playlist) falls back to the library row.
            let target = index ?? rows.firstIndex(of: .music)
            guard let target, table.selectedRowIndexes != IndexSet(integer: target) else { return }
            applyingSelection = true
            table.selectRowIndexes(IndexSet(integer: target), byExtendingSelection: false)
            applyingSelection = false
            refreshRowFocus(in: table)
        }

        @objc func doubleClicked(_ sender: Any?) {
            guard let table, table.clickedRow >= 0, rows.indices.contains(table.clickedRow) else { return }
            if case .playlist(let id, _) = rows[table.clickedRow] {
                parent.onRename(id)
            }
        }

        public func numberOfRows(in tableView: NSTableView) -> Int { rows.count }

        public func tableView(_ tableView: NSTableView, heightOfRow row: Int) -> CGFloat {
            // Section headers sit a little lower, with space above them.
            rows.indices.contains(row) && rows[row].isHeader ? 26 : 20
        }

        public func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
            guard rows.indices.contains(row) else { return nil }
            let id = NSUserInterfaceItemIdentifier("sourceCell")
            let cell = tableView.makeView(withIdentifier: id, owner: self) as? SourceCell ?? SourceCell()
            cell.identifier = id
            switch rows[row] {
            case .header(let title):
                cell.showHeader(title)
            case .music:
                cell.showDevice(title: deviceName, ejectable: connected) { [weak self] in
                    self?.parent.onEject()
                }
            case .playlist(_, let name):
                cell.showPlaylist(title: name)
            }
            return cell
        }

        public func tableView(_ tableView: NSTableView, rowViewForRow row: Int) -> NSTableRowView? {
            let header = rows.indices.contains(row) && rows[row].isHeader
            let ident = NSUserInterfaceItemIdentifier(header ? "sourceHeader" : "sourceItem")
            let view = tableView.makeView(withIdentifier: ident, owner: self) as? SourceRowView ?? SourceRowView()
            view.identifier = ident
            view.drawsAsHeader = header
            view.needsDisplay = true
            return view
        }

        public func tableView(_ tableView: NSTableView, selectionIndexesForProposedSelection proposed: IndexSet) -> IndexSet {
            guard enabled else { return tableView.selectedRowIndexes }
            let allowed = proposed.filteredIndexSet { rows.indices.contains($0) && !rows[$0].isHeader }
            return allowed.isEmpty ? tableView.selectedRowIndexes : allowed
        }

        public func tableView(_ tableView: NSTableView, shouldSelectRow row: Int) -> Bool {
            guard enabled, rows.indices.contains(row) else { return false }
            return !rows[row].isHeader
        }

        public func tableViewSelectionDidChange(_ notification: Notification) {
            // The highlight is drawn by SourceRowView (AppKit's is off), and
            // AppKit doesn't repaint the row that lost the selection.
            if let table { refreshRowFocus(in: table) }
            guard !applyingSelection, let table, rows.indices.contains(table.selectedRow) else { return }
            let item: SourceItem?
            switch rows[table.selectedRow] {
            case .music: item = .library
            case .playlist(let id, _): item = .playlist(id)
            case .header: item = nil
            }
            if let item, item != parent.selection.wrappedValue {
                parent.selection.wrappedValue = item
            }
        }

        public func tableView(_ tableView: NSTableView, validateDrop info: NSDraggingInfo, proposedRow row: Int, proposedDropOperation dropOperation: NSTableView.DropOperation) -> NSDragOperation {
            guard enabled, rows.indices.contains(row) else { return [] }
            let fallback = (info.draggingSource as? SongTableView)?.draggedTrackIDs ?? []
            guard let intent = DropIntent.resolve(pasteboard: info.draggingPasteboard, fallbackTrackIDs: fallback) else { return [] }
            switch (rows[row], intent) {
            case (.music, .files), (.playlist, .files), (.playlist, .tracks):
                tableView.setDropRow(row, dropOperation: .on)
                return .copy
            default:
                return []
            }
        }

        public func tableView(_ tableView: NSTableView, acceptDrop info: NSDraggingInfo, row: Int, dropOperation: NSTableView.DropOperation) -> Bool {
            guard enabled, rows.indices.contains(row) else { return false }
            let fallback = (info.draggingSource as? SongTableView)?.draggedTrackIDs ?? []
            guard let intent = DropIntent.resolve(pasteboard: info.draggingPasteboard, fallbackTrackIDs: fallback) else { return false }
            switch rows[row] {
            case .music:
                if case .files(let urls) = intent {
                    parent.onImportFiles(urls, nil)
                    return true
                }
            case .playlist(let id, _):
                switch intent {
                case .files(let urls):
                    parent.onImportFiles(urls, id)
                    return true
                case .tracks(let ids):
                    parent.onAddTracks(id, ids)
                    return true
                }
            case .header:
                break
            }
            return false
        }
    }
}

enum SourceRow: Equatable {
    case header(String)
    case music
    case playlist(id: UInt64, name: String)

    var isHeader: Bool {
        if case .header = self { return true }
        return false
    }
}

final class SourceTableView: NSTableView {
    override func becomeFirstResponder() -> Bool {
        let ok = super.becomeFirstResponder()
        perform(#selector(refreshFocusLook), with: nil, afterDelay: 0)
        return ok
    }

    override func resignFirstResponder() -> Bool {
        let ok = super.resignFirstResponder()
        perform(#selector(refreshFocusLook), with: nil, afterDelay: 0)
        return ok
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        observeKeyWindow(self, selector: #selector(refreshFocusLook))
    }

    @objc func refreshFocusLook() { refreshRowFocus(in: self) }

    /// Let the eject glyph take its own click instead of selecting the row.
    override func validateProposedFirstResponder(_ responder: NSResponder, for event: NSEvent?) -> Bool {
        if responder is EjectMark { return true }
        return super.validateProposedFirstResponder(responder, for: event)
    }

    override func menu(for event: NSEvent) -> NSMenu? {
        let row = self.row(at: convert(event.locationInWindow, from: nil))
        guard row >= 0, let coord = dataSource as? SourceList.Coordinator, coord.rows.indices.contains(row) else { return nil }
        guard case .playlist(let id, _) = coord.rows[row] else { return nil }
        selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
        let menu = NSMenu()
        let rename = NSMenuItem(title: "Rename…", action: #selector(SourceList.Coordinator.renameFromMenu(_:)), keyEquivalent: "")
        rename.target = coord
        rename.representedObject = NSNumber(value: id)
        menu.addItem(rename)
        let delete = NSMenuItem(title: "Delete Playlist", action: #selector(SourceList.Coordinator.deleteFromMenu(_:)), keyEquivalent: "")
        delete.target = coord
        delete.representedObject = NSNumber(value: id)
        menu.addItem(delete)
        return menu
    }

    override func keyDown(with event: NSEvent) {
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        if event.charactersIgnoringModifiers == " ",
           flags.isDisjoint(with: [.command, .option, .control, .shift]) {
            if !event.isARepeat { (dataSource as? SourceList.Coordinator)?.parent.onPlayPause() }
            return
        }
        if event.keyCode == 51 || event.keyCode == 117 {
            guard let coord = dataSource as? SourceList.Coordinator,
                  selectedRow >= 0, coord.rows.indices.contains(selectedRow),
                  case .playlist(let id, _) = coord.rows[selectedRow] else { return }
            coord.parent.onDeletePlaylist(id)
            return
        }
        super.keyDown(with: event)
    }
}

extension SourceList.Coordinator {
    @objc func renameFromMenu(_ sender: NSMenuItem) {
        guard let n = sender.representedObject as? NSNumber else { return }
        parent.onRename(n.uint64Value)
    }
    @objc func deleteFromMenu(_ sender: NSMenuItem) {
        guard let n = sender.representedObject as? NSNumber else { return }
        parent.onDeletePlaylist(n.uint64Value)
    }
}

final class SourceScrollView: NSScrollView {
    override func layout() {
        super.layout()
        guard let table = documentView as? NSTableView else { return }
        let width = contentView.bounds.width
        guard width > 1, let col = table.tableColumns.first else { return }
        if abs(col.width - width) > 0.5 { col.width = width }
    }
}

final class SourceRowView: NSTableRowView {
    var drawsAsHeader = false

    private var listHasFocus: Bool {
        guard let table = superview as? NSTableView else { return true }
        return iTunesTheme.hasFocus(table)
    }

    override var interiorBackgroundStyle: NSView.BackgroundStyle {
        isSelected && !drawsAsHeader ? .emphasized : .normal
    }

    /// The iTunes 11 sidebar highlight: a blue gradient with a lighter top line,
    /// slate gray when the sidebar does not have focus.
    override func drawBackground(in dirtyRect: NSRect) {
        iTunesTheme.sourceBackground.setFill()
        bounds.fill()
        guard isSelected, !drawsAsHeader else { return }
        let focused = listHasFocus
        let top = focused ? iTunesTheme.sourceSelectionTop : iTunesTheme.sourceInactiveTop
        let bottom = focused ? iTunesTheme.sourceSelectionBottom : iTunesTheme.sourceInactiveBottom
        let line = focused ? iTunesTheme.sourceSelectionLine : iTunesTheme.sourceInactiveLine
        // Table rows are flipped, so angle 90 runs from the top edge down.
        NSGradient(colors: [top, bottom])?.draw(in: bounds, angle: isFlipped ? 90 : -90)
        line.setFill()
        NSRect(x: 0, y: isFlipped ? 0 : bounds.maxY - 1, width: bounds.width, height: 1).fill()
    }

    override func drawSelection(in dirtyRect: NSRect) {}

    override var isSelected: Bool {
        didSet {
            guard isSelected != oldValue else { return }
            needsDisplay = true
            syncCells()
        }
    }

    override func viewWillDraw() {
        syncCells()
        super.viewWillDraw()
    }

    private func syncCells() {
        let style = interiorBackgroundStyle
        for column in 0..<numberOfColumns {
            if let cell = view(atColumn: column) as? NSTableCellView, cell.backgroundStyle != style {
                cell.backgroundStyle = style
            }
        }
    }
}

/// 16-point sidebar icons.
enum SourceIcons {
    /// A white click-wheel iPod.
    static let iPod: NSImage = {
        let image = NSImage(size: NSSize(width: 16, height: 16))
        image.lockFocus()
        let body = NSBezierPath(roundedRect: NSRect(x: 3.5, y: 0.5, width: 9, height: 15), xRadius: 2, yRadius: 2)
        NSGradient(colors: [NSColor(calibratedWhite: 1, alpha: 1), NSColor(calibratedWhite: 0.88, alpha: 1)])?.draw(in: body, angle: 0)
        NSColor(calibratedWhite: 0.50, alpha: 1).setStroke()
        body.lineWidth = 1
        body.stroke()
        let screen = NSRect(x: 5, y: 9, width: 6, height: 5)
        NSColor(calibratedRed: 0.62, green: 0.74, blue: 0.88, alpha: 1).setFill()
        screen.fill()
        NSColor(calibratedWhite: 0.45, alpha: 1).setStroke()
        NSBezierPath(rect: screen.insetBy(dx: 0.5, dy: 0.5)).stroke()
        let wheel = NSBezierPath(ovalIn: NSRect(x: 5, y: 2, width: 6, height: 6))
        NSColor(calibratedWhite: 0.95, alpha: 1).setFill()
        wheel.fill()
        NSColor(calibratedWhite: 0.55, alpha: 1).setStroke()
        wheel.lineWidth = 0.8
        wheel.stroke()
        let button = NSBezierPath(ovalIn: NSRect(x: 7, y: 4, width: 2, height: 2))
        NSColor.white.setFill()
        button.fill()
        NSColor(calibratedWhite: 0.6, alpha: 1).setStroke()
        button.lineWidth = 0.5
        button.stroke()
        image.unlockFocus()
        return image
    }()

    /// Blue square with a white note: a regular playlist.
    static let playlist: NSImage = {
        let image = NSImage(size: NSSize(width: 16, height: 16))
        image.lockFocus()
        let box = NSBezierPath(roundedRect: NSRect(x: 1.5, y: 1.5, width: 13, height: 13), xRadius: 2.5, yRadius: 2.5)
        NSGradient(colors: [
            NSColor(calibratedRed: 0.58, green: 0.75, blue: 0.97, alpha: 1),
            NSColor(calibratedRed: 0.20, green: 0.45, blue: 0.86, alpha: 1)
        ])?.draw(in: box, angle: -90)
        NSColor(calibratedRed: 0.12, green: 0.32, blue: 0.68, alpha: 1).setStroke()
        box.lineWidth = 1
        box.stroke()
        let note = "\u{266B}" as NSString
        let attrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.boldSystemFont(ofSize: 10),
            .foregroundColor: NSColor.white
        ]
        let size = note.size(withAttributes: attrs)
        note.draw(at: NSPoint(x: 8 - size.width / 2, y: 8 - size.height / 2), withAttributes: attrs)
        image.unlockFocus()
        return image
    }()
}

/// Small gray disclosure triangle, open (pointing down).
final class DisclosureMark: NSView {
    var tint = NSColor(calibratedWhite: 0.40, alpha: 1) { didSet { needsDisplay = true } }

    override func draw(_ dirtyRect: NSRect) {
        let mid = NSPoint(x: bounds.midX, y: bounds.midY)
        let path = NSBezierPath()
        path.move(to: NSPoint(x: mid.x - 4, y: mid.y + 2.5))
        path.line(to: NSPoint(x: mid.x + 4, y: mid.y + 2.5))
        path.line(to: NSPoint(x: mid.x, y: mid.y - 2.5))
        path.close()
        tint.setFill()
        path.fill()
    }
}

/// The eject glyph at the right end of the iPod row. Click to eject.
final class EjectMark: NSView {
    var tint = NSColor(calibratedWhite: 0.30, alpha: 1) { didSet { needsDisplay = true } }
    var onClick: (() -> Void)?

    override func mouseDown(with event: NSEvent) { onClick?() }

    override func draw(_ dirtyRect: NSRect) {
        let mid = NSPoint(x: bounds.midX, y: bounds.midY)
        let arrow = NSBezierPath()
        arrow.move(to: NSPoint(x: mid.x - 5, y: mid.y - 0.5))
        arrow.line(to: NSPoint(x: mid.x + 5, y: mid.y - 0.5))
        arrow.line(to: NSPoint(x: mid.x, y: mid.y + 5))
        arrow.close()
        tint.setFill()
        arrow.fill()
        NSRect(x: mid.x - 5, y: mid.y - 4.5, width: 10, height: 2).fill()
    }
}

final class SourceCell: NSTableCellView {
    private let iconView = NSImageView()
    private let disclosure = DisclosureMark()
    private let eject = EjectMark()
    private var iconLeading: NSLayoutConstraint!
    private var textLeading: NSLayoutConstraint!
    private var textTrailing: NSLayoutConstraint!

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        iconView.translatesAutoresizingMaskIntoConstraints = false
        iconView.imageScaling = .scaleNone
        disclosure.translatesAutoresizingMaskIntoConstraints = false
        eject.translatesAutoresizingMaskIntoConstraints = false
        let text = NSTextField(labelWithString: "")
        text.translatesAutoresizingMaskIntoConstraints = false
        text.lineBreakMode = .byTruncatingTail
        text.maximumNumberOfLines = 1
        text.font = iTunesTheme.text(11)
        text.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        addSubview(disclosure)
        addSubview(iconView)
        addSubview(text)
        addSubview(eject)
        textField = text
        iconLeading = iconView.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 16)
        textLeading = text.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 36)
        textTrailing = text.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -6)
        NSLayoutConstraint.activate([
            disclosure.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 3),
            disclosure.centerYAnchor.constraint(equalTo: centerYAnchor),
            disclosure.widthAnchor.constraint(equalToConstant: 11),
            disclosure.heightAnchor.constraint(equalToConstant: 11),
            iconLeading,
            iconView.centerYAnchor.constraint(equalTo: centerYAnchor),
            iconView.widthAnchor.constraint(equalToConstant: 16),
            iconView.heightAnchor.constraint(equalToConstant: 16),
            textLeading,
            textTrailing,
            text.centerYAnchor.constraint(equalTo: centerYAnchor),
            eject.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -6),
            eject.centerYAnchor.constraint(equalTo: centerYAnchor),
            eject.widthAnchor.constraint(equalToConstant: 14),
            eject.heightAnchor.constraint(equalToConstant: 14)
        ])
    }

    required init?(coder: NSCoder) { fatalError() }

    override var backgroundStyle: NSView.BackgroundStyle {
        didSet { applyColors() }
    }

    private func applyColors() {
        let selected = backgroundStyle == .emphasized
        textField?.textColor = selected ? .white : iTunesTheme.sourceText
        textField?.font = selected ? iTunesTheme.bold(11) : iTunesTheme.text(11)
        disclosure.tint = selected ? .white : NSColor(calibratedWhite: 0.40, alpha: 1)
        eject.tint = selected ? .white : NSColor(calibratedWhite: 0.30, alpha: 1)
    }

    func showHeader(_ title: String) {
        iconView.isHidden = true
        disclosure.isHidden = true
        eject.isHidden = true
        textLeading.constant = 10
        textTrailing.constant = -6
        let shadow = NSShadow()
        shadow.shadowColor = NSColor.white.withAlphaComponent(0.8)
        shadow.shadowOffset = NSSize(width: 0, height: -1)
        shadow.shadowBlurRadius = 0
        textField?.attributedStringValue = NSAttributedString(string: title.uppercased(), attributes: [
            .font: iTunesTheme.bold(11),
            .foregroundColor: iTunesTheme.sourceHeader,
            .shadow: shadow
        ])
    }

    func showDevice(title: String, ejectable: Bool, onEject: @escaping () -> Void) {
        textField?.attributedStringValue = NSAttributedString(string: "")
        iconView.isHidden = false
        iconView.image = SourceIcons.iPod
        disclosure.isHidden = false
        eject.isHidden = !ejectable
        eject.onClick = onEject
        iconLeading.constant = 16
        textLeading.constant = 36
        textTrailing.constant = ejectable ? -24 : -6
        textField?.stringValue = title
        applyColors()
    }

    func showPlaylist(title: String) {
        textField?.attributedStringValue = NSAttributedString(string: "")
        iconView.isHidden = false
        iconView.image = SourceIcons.playlist
        disclosure.isHidden = true
        eject.isHidden = true
        eject.onClick = nil
        iconLeading.constant = 30
        textLeading.constant = 50
        textTrailing.constant = -6
        textField?.stringValue = title
        applyColors()
    }
}
