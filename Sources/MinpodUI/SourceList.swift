import AppKit
import SwiftUI
import MinpodKit

/// iTunes 11 source list: LIBRARY (Mac's Music folder) and DEVICES (the iPod
/// with its playlists tucked underneath). Accepts files and songs dropped
/// bi-directionally between Mac, iPod, playlists, and Finder.
public struct SourceList: NSViewRepresentable {
    public var localFolderName: String = "Music"
    public var deviceName: String?
    /// Non-nil when a click-wheel iPod is detected on USB without Disk Mode enabled.
    public var unmountedIPodName: String? = nil
    public var playlists: [ITunesDB.PlaylistInfo]
    public var selection: Binding<SourceItem>
    /// True when the sidebar can accept interaction / drops (i.e. not busy).
    public var enabled: Bool
    public var onImportFiles: (_ urls: [URL], _ playlistID: UInt64?) -> Void
    public var onAddTracks: (_ playlistID: UInt64, _ trackIDs: [UInt32]) -> Void
    public var onImportToLocal: (_ urls: [URL]) -> Void = { _ in }
    public var onExportTracksToLocal: (_ trackIDs: [UInt32]) -> Void = { _ in }
    public var onRename: (UInt64) -> Void
    public var onDeletePlaylist: (UInt64) -> Void
    public var onEject: () -> Void
    public var onShowDiskModeHelp: () -> Void = {}
    public var onNewPlaylist: () -> Void = {}
    public var onChooseMusicFolder: () -> Void = {}
    public var onRevealMusicFolder: () -> Void = {}
    public var onRefreshLocal: () -> Void = {}
    /// Space in the sidebar plays/pauses, as it does anywhere in iTunes.
    public var onPlayPause: () -> Void = {}

    public init(
        localFolderName: String = "Music",
        deviceName: String?,
        unmountedIPodName: String? = nil,
        playlists: [ITunesDB.PlaylistInfo],
        selection: Binding<SourceItem>,
        enabled: Bool,
        onImportFiles: @escaping ([URL], UInt64?) -> Void,
        onAddTracks: @escaping (UInt64, [UInt32]) -> Void,
        onImportToLocal: @escaping ([URL]) -> Void = { _ in },
        onExportTracksToLocal: @escaping ([UInt32]) -> Void = { _ in },
        onRename: @escaping (UInt64) -> Void,
        onDeletePlaylist: @escaping (UInt64) -> Void,
        onEject: @escaping () -> Void = {},
        onShowDiskModeHelp: @escaping () -> Void = {},
        onNewPlaylist: @escaping () -> Void = {},
        onChooseMusicFolder: @escaping () -> Void = {},
        onRevealMusicFolder: @escaping () -> Void = {},
        onRefreshLocal: @escaping () -> Void = {}
    ) {
        self.localFolderName = localFolderName
        self.deviceName = deviceName
        self.unmountedIPodName = unmountedIPodName
        self.playlists = playlists
        self.selection = selection
        self.enabled = enabled
        self.onImportFiles = onImportFiles
        self.onAddTracks = onAddTracks
        self.onImportToLocal = onImportToLocal
        self.onExportTracksToLocal = onExportTracksToLocal
        self.onRename = onRename
        self.onDeletePlaylist = onDeletePlaylist
        self.onEject = onEject
        self.onShowDiskModeHelp = onShowDiskModeHelp
        self.onNewPlaylist = onNewPlaylist
        self.onChooseMusicFolder = onChooseMusicFolder
        self.onRevealMusicFolder = onRevealMusicFolder
        self.onRefreshLocal = onRefreshLocal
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
        table.registerForDraggedTypes([.fileURL, DragPasteboard.filenames, DragPasteboard.trackID, DragPasteboard.localFile])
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
        let rows = Self.rows(
            localFolderName: localFolderName,
            deviceName: deviceName,
            unmountedIPodName: unmountedIPodName,
            playlists: playlists
        )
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

    static func rows(
        localFolderName: String = "Music",
        deviceName: String?,
        unmountedIPodName: String? = nil,
        playlists: [ITunesDB.PlaylistInfo]
    ) -> [SourceRow] {
        var rows: [SourceRow] = [
            .header("LIBRARY"),
            .localMusic(name: localFolderName),
            .header("DEVICES")
        ]
        if deviceName != nil {
            rows.append(.music)
            for pl in playlists {
                rows.append(.playlist(id: pl.id, name: pl.name))
            }
        } else if let unmounted = unmountedIPodName {
            rows.append(.diskModeWarning(name: unmounted))
        } else {
            rows.append(.noDevice)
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
                case .localMusic:
                    return rows.firstIndex { if case .localMusic = $0 { return true }; return false }
                case .library:
                    return rows.firstIndex { if case .music = $0 { return true }; return false }
                case .playlist(let id):
                    return rows.firstIndex {
                        if case .playlist(let pid, _) = $0 { return pid == id }
                        return false
                    }
                }
            }()
            // Fall back to the iPod library if connected, otherwise local Music.
            let target = index
                ?? rows.firstIndex { if case .music = $0 { return true }; return false }
                ?? rows.firstIndex { if case .localMusic = $0 { return true }; return false }
            guard let target, table.selectedRowIndexes != IndexSet(integer: target) else { return }
            applyingSelection = true
            table.selectRowIndexes(IndexSet(integer: target), byExtendingSelection: false)
            applyingSelection = false
            refreshRowFocus(in: table)
        }

        @objc func doubleClicked(_ sender: Any?) {
            guard let table, table.clickedRow >= 0, rows.indices.contains(table.clickedRow) else { return }
            switch rows[table.clickedRow] {
            case .playlist(let id, _):
                if enabled && connected { parent.onRename(id) }
            case .diskModeWarning, .noDevice:
                parent.onShowDiskModeHelp()
            default:
                break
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
            case .localMusic(let name):
                cell.showLocalMusic(title: name)
            case .music:
                cell.showDevice(title: deviceName, ejectable: connected) { [weak self] in
                    self?.parent.onEject()
                }
            case .playlist(_, let name):
                cell.showPlaylist(title: name)
            case .diskModeWarning(let name):
                cell.showStatus(title: "\(name) (Disk Mode Off)", warning: true)
            case .noDevice:
                cell.showStatus(title: "No iPod Connected", warning: false)
            }
            return cell
        }

        public func tableView(_ tableView: NSTableView, rowViewForRow row: Int) -> NSTableRowView? {
            let nonSelectable = rows.indices.contains(row) && !rows[row].isSelectable
            let ident = NSUserInterfaceItemIdentifier(nonSelectable ? "sourceHeader" : "sourceItem")
            let view = tableView.makeView(withIdentifier: ident, owner: self) as? SourceRowView ?? SourceRowView()
            view.identifier = ident
            view.drawsAsHeader = nonSelectable
            view.needsDisplay = true
            return view
        }

        public func tableView(_ tableView: NSTableView, selectionIndexesForProposedSelection proposed: IndexSet) -> IndexSet {
            guard enabled else { return tableView.selectedRowIndexes }
            let allowed = proposed.filteredIndexSet { rows.indices.contains($0) && rows[$0].isSelectable }
            return allowed.isEmpty ? tableView.selectedRowIndexes : allowed
        }

        public func tableView(_ tableView: NSTableView, shouldSelectRow row: Int) -> Bool {
            guard rows.indices.contains(row) else { return false }
            return enabled && rows[row].isSelectable
        }

        public func tableViewSelectionDidChange(_ notification: Notification) {
            // The highlight is drawn by SourceRowView (AppKit's is off), and
            // AppKit doesn't repaint the row that lost the selection.
            if let table { refreshRowFocus(in: table) }
            guard !applyingSelection, let table, rows.indices.contains(table.selectedRow) else { return }
            let item: SourceItem?
            switch rows[table.selectedRow] {
            case .localMusic: item = .localMusic
            case .music: item = .library
            case .playlist(let id, _): item = .playlist(id)
            case .header, .diskModeWarning, .noDevice: item = nil
            }
            if let item, item != parent.selection.wrappedValue {
                parent.selection.wrappedValue = item
            }
        }

        public func tableView(_ tableView: NSTableView, validateDrop info: NSDraggingInfo, proposedRow row: Int, proposedDropOperation dropOperation: NSTableView.DropOperation) -> NSDragOperation {
            guard enabled, rows.indices.contains(row) else { return [] }
            let dragSource = info.draggingSource as? SongTableView
            let fallbackIDs = dragSource?.draggedTrackIDs ?? []
            let fallbackLocal = dragSource?.draggedLocalURLs ?? []
            guard let intent = DropIntent.resolve(
                pasteboard: info.draggingPasteboard,
                fallbackTrackIDs: fallbackIDs,
                fallbackLocalURLs: fallbackLocal
            ) else { return [] }

            switch (rows[row], intent) {
            // Drop Finder files or iPod tracks onto Mac's Music folder (bi-directional!)
            case (.localMusic, .files), (.localMusic, .tracks):
                tableView.setDropRow(row, dropOperation: .on)
                return .copy
            // Drop Finder files or Mac Music tracks onto connected iPod
            case (.music, .files) where connected, (.music, .localFiles) where connected:
                tableView.setDropRow(row, dropOperation: .on)
                return .copy
            // Drop Finder files, Mac Music tracks, or iPod tracks onto an iPod playlist
            case (.playlist, .files) where connected,
                 (.playlist, .localFiles) where connected,
                 (.playlist, .tracks) where connected:
                tableView.setDropRow(row, dropOperation: .on)
                return .copy
            default:
                return []
            }
        }

        public func tableView(_ tableView: NSTableView, acceptDrop info: NSDraggingInfo, row: Int, dropOperation: NSTableView.DropOperation) -> Bool {
            guard enabled, rows.indices.contains(row) else { return false }
            let dragSource = info.draggingSource as? SongTableView
            let fallbackIDs = dragSource?.draggedTrackIDs ?? []
            let fallbackLocal = dragSource?.draggedLocalURLs ?? []
            guard let intent = DropIntent.resolve(
                pasteboard: info.draggingPasteboard,
                fallbackTrackIDs: fallbackIDs,
                fallbackLocalURLs: fallbackLocal
            ) else { return false }

            switch rows[row] {
            case .localMusic:
                switch intent {
                case .files(let urls):
                    parent.onImportToLocal(urls)
                    return true
                case .tracks(let ids):
                    parent.onExportTracksToLocal(ids)
                    return true
                case .localFiles:
                    return false
                }
            case .music where connected:
                switch intent {
                case .files(let urls), .localFiles(let urls):
                    parent.onImportFiles(urls, nil)
                    return true
                case .tracks:
                    return false
                }
            case .playlist(let id, _) where connected:
                switch intent {
                case .files(let urls), .localFiles(let urls):
                    parent.onImportFiles(urls, id)
                    return true
                case .tracks(let ids):
                    parent.onAddTracks(id, ids)
                    return true
                }
            default:
                return false
            }
        }
    }
}

enum SourceRow: Equatable {
    case header(String)
    case localMusic(name: String)
    case music
    case playlist(id: UInt64, name: String)
    case diskModeWarning(name: String)
    case noDevice

    var isHeader: Bool {
        if case .header = self { return true }
        return false
    }

    var isSelectable: Bool {
        switch self {
        case .localMusic, .music, .playlist: return true
        case .header, .diskModeWarning, .noDevice: return false
        }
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

    override func mouseDown(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        let row = self.row(at: point)
        if row >= 0, let coord = dataSource as? SourceList.Coordinator, coord.rows.indices.contains(row) {
            switch coord.rows[row] {
            case .diskModeWarning, .noDevice:
                coord.parent.onShowDiskModeHelp()
                return
            default:
                break
            }
        }
        super.mouseDown(with: event)
    }

    override func menu(for event: NSEvent) -> NSMenu? {
        let row = self.row(at: convert(event.locationInWindow, from: nil))
        guard row >= 0, let coord = dataSource as? SourceList.Coordinator, coord.rows.indices.contains(row) else { return nil }
        switch coord.rows[row] {
        case .localMusic:
            selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
            let menu = NSMenu()
            let show = NSMenuItem(title: "Show Music Folder in Finder", action: #selector(SourceList.Coordinator.revealLocalFromMenu), keyEquivalent: "")
            show.target = coord
            menu.addItem(show)
            let choose = NSMenuItem(title: "Choose Music Folder…", action: #selector(SourceList.Coordinator.chooseLocalFromMenu), keyEquivalent: "")
            choose.target = coord
            choose.isEnabled = coord.enabled
            menu.addItem(choose)
            let refresh = NSMenuItem(title: "Refresh", action: #selector(SourceList.Coordinator.refreshLocalFromMenu), keyEquivalent: "")
            refresh.target = coord
            refresh.isEnabled = coord.enabled
            menu.addItem(refresh)
            return menu
        case .music:
            selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
            let menu = NSMenu()
            let newPL = NSMenuItem(title: "New Playlist…", action: #selector(SourceList.Coordinator.newPlaylistFromMenu), keyEquivalent: "")
            newPL.target = coord
            newPL.isEnabled = coord.enabled && coord.connected
            menu.addItem(newPL)
            menu.addItem(.separator())
            let eject = NSMenuItem(title: "Eject \(coord.deviceName)", action: #selector(SourceList.Coordinator.ejectFromMenu), keyEquivalent: "")
            eject.target = coord
            eject.isEnabled = coord.enabled && coord.connected
            menu.addItem(eject)
            return menu
        case .playlist(let id, _):
            selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
            let menu = NSMenu()
            let rename = NSMenuItem(title: "Rename…", action: #selector(SourceList.Coordinator.renameFromMenu(_:)), keyEquivalent: "")
            rename.target = coord
            rename.representedObject = NSNumber(value: id)
            rename.isEnabled = coord.enabled && coord.connected
            menu.addItem(rename)
            let delete = NSMenuItem(title: "Delete Playlist", action: #selector(SourceList.Coordinator.deleteFromMenu(_:)), keyEquivalent: "")
            delete.target = coord
            delete.representedObject = NSNumber(value: id)
            delete.isEnabled = coord.enabled && coord.connected
            menu.addItem(delete)
            return menu
        case .diskModeWarning, .noDevice:
            let menu = NSMenu()
            let help = NSMenuItem(title: "How to Turn On Disk Mode…", action: #selector(SourceList.Coordinator.diskModeHelpFromMenu), keyEquivalent: "")
            help.target = coord
            menu.addItem(help)
            return menu
        case .header:
            return nil
        }
    }

    override func keyDown(with event: NSEvent) {
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        if event.charactersIgnoringModifiers == " ",
           flags.isDisjoint(with: [.command, .option, .control, .shift]) {
            if !event.isARepeat { (dataSource as? SourceList.Coordinator)?.parent.onPlayPause() }
            return
        }
        // Up / Down arrows jump over non-selectable headers and status rows.
        if (event.keyCode == 125 || event.keyCode == 126),
           let coord = dataSource as? SourceList.Coordinator, coord.enabled {
            let step = event.keyCode == 125 ? 1 : -1
            var next = selectedRow + step
            while coord.rows.indices.contains(next) && !coord.rows[next].isSelectable {
                next += step
            }
            if coord.rows.indices.contains(next) {
                selectRowIndexes(IndexSet(integer: next), byExtendingSelection: false)
                scrollRowToVisible(next)
            }
            return
        }
        if event.keyCode == 51 || event.keyCode == 117 {
            guard let coord = dataSource as? SourceList.Coordinator,
                  coord.enabled, coord.connected,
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
    @objc func newPlaylistFromMenu() { parent.onNewPlaylist() }
    @objc func ejectFromMenu() { parent.onEject() }
    @objc func revealLocalFromMenu() { parent.onRevealMusicFolder() }
    @objc func chooseLocalFromMenu() { parent.onChooseMusicFolder() }
    @objc func refreshLocalFromMenu() { parent.onRefreshLocal() }
    @objc func diskModeHelpFromMenu() { parent.onShowDiskModeHelp() }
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
    /// Classic iTunes blue beamed-eighth-notes icon for the Mac Music library.
    static let musicLibrary: NSImage = {
        let image = NSImage(size: NSSize(width: 16, height: 16))
        image.lockFocus()
        let note = "\u{266B}" as NSString
        let attrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.boldSystemFont(ofSize: 13),
            .foregroundColor: NSColor(calibratedRed: 0.22, green: 0.48, blue: 0.86, alpha: 1)
        ]
        let size = note.size(withAttributes: attrs)
        note.draw(at: NSPoint(x: 8 - size.width / 2, y: 8 - size.height / 2), withAttributes: attrs)
        image.unlockFocus()
        return image
    }()

    /// White beamed-eighth-notes for when the Music row is selected.
    static let musicLibrarySelected: NSImage = {
        let image = NSImage(size: NSSize(width: 16, height: 16))
        image.lockFocus()
        let note = "\u{266B}" as NSString
        let attrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.boldSystemFont(ofSize: 13),
            .foregroundColor: NSColor.white
        ]
        let size = note.size(withAttributes: attrs)
        note.draw(at: NSPoint(x: 8 - size.width / 2, y: 8 - size.height / 2), withAttributes: attrs)
        image.unlockFocus()
        return image
    }()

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

    /// Amber warning triangle for an iPod connected without Disk Mode.
    static let warning: NSImage = {
        let img = NSImage(systemSymbolName: "exclamationmark.triangle.fill", accessibilityDescription: "Disk Mode Off")
        let cfg = NSImage.SymbolConfiguration(pointSize: 12, weight: .semibold)
            .applying(.init(paletteColors: [NSColor(calibratedRed: 0.78, green: 0.48, blue: 0.04, alpha: 1)]))
        return img?.withSymbolConfiguration(cfg) ?? iPod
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
    private enum Kind { case header, localMusic, device, playlist, status(warning: Bool) }
    private var kind: Kind = .device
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
        switch kind {
        case .header:
            return
        case .status(let warning):
            textField?.textColor = warning
                ? NSColor(calibratedRed: 0.56, green: 0.34, blue: 0.02, alpha: 1)
                : iTunesTheme.sourceHeader
            textField?.font = warning ? iTunesTheme.bold(11) : iTunesTheme.text(11)
            return
        case .localMusic:
            iconView.image = selected ? SourceIcons.musicLibrarySelected : SourceIcons.musicLibrary
        case .device, .playlist:
            break
        }
        textField?.textColor = selected ? .white : iTunesTheme.sourceText
        textField?.font = selected ? iTunesTheme.bold(11) : iTunesTheme.text(11)
        disclosure.tint = selected ? .white : NSColor(calibratedWhite: 0.40, alpha: 1)
        eject.tint = selected ? .white : NSColor(calibratedWhite: 0.30, alpha: 1)
    }

    func showHeader(_ title: String) {
        kind = .header
        iconView.isHidden = true
        disclosure.isHidden = true
        eject.isHidden = true
        eject.onClick = nil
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

    func showLocalMusic(title: String) {
        kind = .localMusic
        textField?.attributedStringValue = NSAttributedString(string: "")
        iconView.isHidden = false
        iconView.alphaValue = 1
        disclosure.isHidden = true
        eject.isHidden = true
        eject.onClick = nil
        iconLeading.constant = 16
        textLeading.constant = 36
        textTrailing.constant = -6
        textField?.stringValue = title
        applyColors()
    }

    func showDevice(title: String, ejectable: Bool, onEject: @escaping () -> Void) {
        kind = .device
        textField?.attributedStringValue = NSAttributedString(string: "")
        iconView.isHidden = false
        iconView.alphaValue = 1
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
        kind = .playlist
        textField?.attributedStringValue = NSAttributedString(string: "")
        iconView.isHidden = false
        iconView.alphaValue = 1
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

    func showStatus(title: String, warning: Bool) {
        kind = .status(warning: warning)
        textField?.attributedStringValue = NSAttributedString(string: "")
        iconView.isHidden = false
        iconView.image = warning ? SourceIcons.warning : SourceIcons.iPod
        iconView.alphaValue = warning ? 1 : 0.45
        disclosure.isHidden = true
        eject.isHidden = true
        eject.onClick = nil
        iconLeading.constant = 16
        textLeading.constant = 36
        textTrailing.constant = -6
        textField?.stringValue = title
        applyColors()
    }
}
