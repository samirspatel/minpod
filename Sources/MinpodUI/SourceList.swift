import AppKit
import SwiftUI
import MinpodKit

/// iTunes source list: Music, then playlists. Accepts files and songs dropped onto a row.
public struct SourceList: NSViewRepresentable {
    public var deviceName: String?
    public var playlists: [ITunesDB.PlaylistInfo]
    public var selection: Binding<SourceItem>
    public var enabled: Bool
    public var onImportFiles: ( _ urls: [URL], _ playlistID: UInt64?) -> Void
    public var onAddTracks: (_ playlistID: UInt64, _ trackIDs: [UInt32]) -> Void
    public var onRename: (UInt64) -> Void
    public var onDeletePlaylist: (UInt64) -> Void

    public init(
        deviceName: String?,
        playlists: [ITunesDB.PlaylistInfo],
        selection: Binding<SourceItem>,
        enabled: Bool,
        onImportFiles: @escaping ([URL], UInt64?) -> Void,
        onAddTracks: @escaping (UInt64, [UInt32]) -> Void,
        onRename: @escaping (UInt64) -> Void,
        onDeletePlaylist: @escaping (UInt64) -> Void
    ) {
        self.deviceName = deviceName
        self.playlists = playlists
        self.selection = selection
        self.enabled = enabled
        self.onImportFiles = onImportFiles
        self.onAddTracks = onAddTracks
        self.onRename = onRename
        self.onDeletePlaylist = onDeletePlaylist
    }

    public func makeCoordinator() -> Coordinator { Coordinator(parent: self) }

    public func makeNSView(context: Context) -> NSScrollView {
        let table = SourceTableView()
        table.headerView = nil
        table.style = .plain
        table.selectionHighlightStyle = .none
        table.allowsMultipleSelection = false
        table.allowsEmptySelection = false
        table.backgroundColor = .white
        table.intercellSpacing = NSSize(width: 0, height: 0)
        table.rowHeight = 18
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
        scroll.backgroundColor = .white
        scroll.borderType = .noBorder
        scroll.documentView = table
        installAquaScrollers(scroll, horizontal: false)
        return scroll
    }

    public func updateNSView(_ scroll: NSScrollView, context: Context) {
        let coord = context.coordinator
        coord.parent = self
        let rows = Self.rows(deviceName: deviceName, playlists: playlists)
        if coord.rows != rows {
            coord.rows = rows
            coord.table?.reloadData()
        }
        coord.enabled = enabled
        coord.applySelection(selection.wrappedValue)
    }

    static func rows(deviceName: String?, playlists: [ITunesDB.PlaylistInfo]) -> [SourceRow] {
        _ = deviceName
        var rows: [SourceRow] = [.music]
        for pl in playlists {
            rows.append(.playlist(id: pl.id, name: pl.name))
        }
        return rows
    }

    @MainActor
    public final class Coordinator: NSObject, NSTableViewDataSource, NSTableViewDelegate {
        var parent: SourceList
        var rows: [SourceRow] = []
        var enabled = true
        weak var table: SourceTableView?
        private var applyingSelection = false

        init(parent: SourceList) { self.parent = parent }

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
            guard let index, table.selectedRow != index else { return }
            applyingSelection = true
            table.selectRowIndexes(IndexSet(integer: index), byExtendingSelection: false)
            applyingSelection = false
        }

        @objc func doubleClicked(_ sender: Any?) {
            guard let table, table.clickedRow >= 0, rows.indices.contains(table.clickedRow) else { return }
            if case .playlist(let id, _) = rows[table.clickedRow] {
                parent.onRename(id)
            }
        }

        public func numberOfRows(in tableView: NSTableView) -> Int { rows.count }

        public func tableView(_ tableView: NSTableView, heightOfRow row: Int) -> CGFloat { 18 }

        public func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
            guard rows.indices.contains(row) else { return nil }
            let id = NSUserInterfaceItemIdentifier("sourceCell")
            let cell = tableView.makeView(withIdentifier: id, owner: self) as? SourceCell ?? SourceCell()
            cell.identifier = id
            switch rows[row] {
            case .header(let title):
                cell.showHeader(title)
            case .music:
                cell.showItem(title: "Music", symbol: "music.note", colors: [
                    NSColor(calibratedRed: 0.95, green: 0.72, blue: 0.15, alpha: 1),
                    NSColor(calibratedRed: 0.18, green: 0.42, blue: 0.82, alpha: 1)
                ])
            case .playlist(_, let name):
                cell.showItem(title: name, symbol: "music.note", colors: [
                    NSColor(calibratedRed: 0.20, green: 0.45, blue: 0.86, alpha: 1)
                ])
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

        public func tableView(_ tableView: NSTableView, shouldSelectRow row: Int) -> Bool {
            guard enabled, rows.indices.contains(row) else { return false }
            return !rows[row].isHeader
        }

        public func tableViewSelectionDidChange(_ notification: Notification) {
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

    override var interiorBackgroundStyle: NSView.BackgroundStyle { .normal }

    override func drawBackground(in dirtyRect: NSRect) {
        if isSelected, !drawsAsHeader {
            let gradient = NSGradient(colors: [
                NSColor(calibratedRed: 0.72, green: 0.78, blue: 0.84, alpha: 1),
                NSColor(calibratedRed: 0.55, green: 0.64, blue: 0.74, alpha: 1)
            ])
            gradient?.draw(in: bounds, angle: -90)
        } else {
            NSColor.white.setFill()
            bounds.fill()
        }
    }
}

final class SourceCell: NSTableCellView {
    private let iconView = NSImageView()
    private var textLeading: NSLayoutConstraint!

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        iconView.translatesAutoresizingMaskIntoConstraints = false
        iconView.imageScaling = .scaleProportionallyDown
        let text = NSTextField(labelWithString: "")
        text.translatesAutoresizingMaskIntoConstraints = false
        text.lineBreakMode = .byTruncatingTail
        text.maximumNumberOfLines = 1
        text.font = iTunesTheme.text(12)
        addSubview(iconView)
        addSubview(text)
        textField = text
        textLeading = text.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 32)
        NSLayoutConstraint.activate([
            iconView.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 12),
            iconView.centerYAnchor.constraint(equalTo: centerYAnchor),
            iconView.widthAnchor.constraint(equalToConstant: 15),
            iconView.heightAnchor.constraint(equalToConstant: 15),
            textLeading,
            text.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -8),
            text.centerYAnchor.constraint(equalTo: centerYAnchor)
        ])
    }

    required init?(coder: NSCoder) { fatalError() }

    func showHeader(_ title: String) {
        iconView.isHidden = true
        textLeading.constant = 10
        textField?.stringValue = title
        textField?.font = iTunesTheme.bold(11)
        textField?.textColor = iTunesTheme.sourceHeader
    }

    func showItem(title: String, symbol: String, colors: [NSColor]) {
        iconView.isHidden = false
        let symbolConfig = NSImage.SymbolConfiguration(pointSize: 12, weight: .regular)
            .applying(NSImage.SymbolConfiguration(paletteColors: colors))
        iconView.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)?
            .withSymbolConfiguration(symbolConfig)
        iconView.contentTintColor = nil
        textLeading.constant = 28
        textField?.stringValue = title
        textField?.font = iTunesTheme.text(12)
        textField?.textColor = NSColor(calibratedWhite: 0.1, alpha: 1)
    }
}
