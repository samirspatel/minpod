import AppKit
import SwiftUI
import MinpodKit

/// Song list that supports bi-directional drag & drop (between Local Music,
/// iPod, iPod playlists, and Finder) and iTunes 11 keyboard navigation.
public struct SongTable: NSViewRepresentable {
    public var tracks: [Track]
    public var selection: Binding<Set<UInt32>>
    public var sortKey: String?
    public var sortAscending: Bool
    public var nowPlaying: UInt32?
    public var enabled: Bool
    public var emptyMessage: String
    public var playlists: [ITunesDB.PlaylistInfo]
    public var fileURL: (Track) -> URL?
    public var onSort: (String, Bool) -> Void
    public var onImportFiles: ([URL]) -> Void
    public var onRate: (UInt32, Int) -> Void
    public var onGetInfo: (Track) -> Void
    public var inPlaylist: Bool
    public var isLocalSource: Bool
    public var deviceName: String?
    public var onRemove: (Set<UInt32>) -> Void
    public var onDeleteFromDevice: (Set<UInt32>) -> Void
    public var onExport: (Set<UInt32>) -> Void
    public var onCopyToLocalMusic: (Set<UInt32>) -> Void
    public var onCopyToDevice: ([URL], UInt64?) -> Void
    public var onNewPlaylistWithFiles: ([URL]) -> Void
    public var onRevealInFinder: (Track) -> Void
    public var onReencode: (Set<UInt32>) -> Void
    public var onArtwork: (UInt32) -> Void
    public var onAddToPlaylist: (UInt64, [UInt32]) -> Void
    public var onNewPlaylist: ([UInt32]) -> Void
    public var onPlay: (Track) -> Void
    public var onToggle: () -> Void
    public var unchecked: Binding<Set<UInt32>>
    public var onScrub: (ScrubEvent) -> Void
    public var onTransferProgress: (@Sendable (TransferProgress?) -> Void)?

    public init(
        tracks: [Track],
        selection: Binding<Set<UInt32>>,
        sortKey: String?,
        sortAscending: Bool,
        nowPlaying: UInt32?,
        enabled: Bool,
        emptyMessage: String,
        playlists: [ITunesDB.PlaylistInfo],
        fileURL: @escaping (Track) -> URL?,
        onSort: @escaping (String, Bool) -> Void,
        onImportFiles: @escaping ([URL]) -> Void,
        onRate: @escaping (UInt32, Int) -> Void,
        onGetInfo: @escaping (Track) -> Void,
        inPlaylist: Bool,
        isLocalSource: Bool = false,
        deviceName: String? = nil,
        onRemove: @escaping (Set<UInt32>) -> Void,
        onDeleteFromDevice: @escaping (Set<UInt32>) -> Void,
        onExport: @escaping (Set<UInt32>) -> Void,
        onCopyToLocalMusic: @escaping (Set<UInt32>) -> Void = { _ in },
        onCopyToDevice: @escaping ([URL], UInt64?) -> Void = { _, _ in },
        onNewPlaylistWithFiles: @escaping ([URL]) -> Void = { _ in },
        onRevealInFinder: @escaping (Track) -> Void = { _ in },
        onReencode: @escaping (Set<UInt32>) -> Void,
        onArtwork: @escaping (UInt32) -> Void,
        onAddToPlaylist: @escaping (UInt64, [UInt32]) -> Void,
        onNewPlaylist: @escaping ([UInt32]) -> Void,
        onPlay: @escaping (Track) -> Void,
        onToggle: @escaping () -> Void,
        unchecked: Binding<Set<UInt32>>,
        onScrub: @escaping (ScrubEvent) -> Void = { _ in },
        onTransferProgress: (@Sendable (TransferProgress?) -> Void)? = nil
    ) {
        self.tracks = tracks
        self.selection = selection
        self.sortKey = sortKey
        self.sortAscending = sortAscending
        self.nowPlaying = nowPlaying
        self.enabled = enabled
        self.emptyMessage = emptyMessage
        self.playlists = playlists
        self.fileURL = fileURL
        self.onSort = onSort
        self.onImportFiles = onImportFiles
        self.onRate = onRate
        self.onGetInfo = onGetInfo
        self.inPlaylist = inPlaylist
        self.isLocalSource = isLocalSource
        self.deviceName = deviceName
        self.onRemove = onRemove
        self.onDeleteFromDevice = onDeleteFromDevice
        self.onExport = onExport
        self.onCopyToLocalMusic = onCopyToLocalMusic
        self.onCopyToDevice = onCopyToDevice
        self.onNewPlaylistWithFiles = onNewPlaylistWithFiles
        self.onRevealInFinder = onRevealInFinder
        self.onReencode = onReencode
        self.onArtwork = onArtwork
        self.onAddToPlaylist = onAddToPlaylist
        self.onNewPlaylist = onNewPlaylist
        self.onPlay = onPlay
        self.onToggle = onToggle
        self.unchecked = unchecked
        self.onScrub = onScrub
        self.onTransferProgress = onTransferProgress
    }

    public func makeCoordinator() -> Coordinator { Coordinator(parent: self) }

    public func makeNSView(context: Context) -> NSScrollView {
        let table = SongTableView()
        table.style = .plain
        table.selectionHighlightStyle = .none
        table.allowsMultipleSelection = true
        table.allowsEmptySelection = true
        table.allowsColumnReordering = true
        table.allowsColumnResizing = true
        table.allowsColumnSelection = false
        table.usesAlternatingRowBackgroundColors = false
        table.backgroundColor = .white
        table.gridStyleMask = []
        table.intercellSpacing = NSSize(width: 2, height: 0)
        table.rowHeight = 18
        table.allowsTypeSelect = true
        table.focusRingType = .none
        table.columnAutoresizingStyle = .uniformColumnAutoresizingStyle
        table.autoresizingMask = [.width]
        table.headerView = NSTableHeaderView()
        table.setDraggingSourceOperationMask(.copy, forLocal: true)
        table.setDraggingSourceOperationMask(.copy, forLocal: false)
        table.registerForDraggedTypes([.fileURL, DragPasteboard.filenames, DragPasteboard.trackID, DragPasteboard.localFile])
        table.draggingDestinationFeedbackStyle = .regular
        table.dataSource = context.coordinator
        table.delegate = context.coordinator
        table.target = context.coordinator
        table.doubleAction = #selector(Coordinator.doubleClicked(_:))
        context.coordinator.table = table

        let columns: [(String, String, CGFloat, NSTextAlignment)] = [
            ("check", "", 24, .center),
            ("title", "Name", 175, .left),
            ("time", "Time", 52, .right),
            ("artist", "Artist", 120, .left),
            ("album", "Album", 130, .left),
            ("genre", "Genre", 80, .left),
            ("rating", "My Rating", 72, .left),
            ("plays", "Play Count", 64, .right),
        ]
        for (key, title, width, align) in columns {
            let col = NSTableColumn(identifier: NSUserInterfaceItemIdentifier(key))
            let header = iTunesHeaderCell()
            header.stringValue = title
            header.sortKey = key
            header.alignment = align
            col.headerCell = header
            col.title = title
            col.width = width
            col.minWidth = key == "check" ? 22 : (key == "title" ? 120 : 48)
            let flexible = key == "title" || key == "artist" || key == "album"
            col.resizingMask = flexible ? [.autoresizingMask, .userResizingMask] : .userResizingMask
            if key != "check" {
                col.sortDescriptorPrototype = NSSortDescriptor(key: key, ascending: true)
            }
            table.addTableColumn(col)
        }
        table.columnAutoresizingStyle = .uniformColumnAutoresizingStyle
        if let header = table.headerView {
            header.frame.size.height = 19
        }

        let scroll = SongScrollView()
        scroll.drawsBackground = true
        scroll.backgroundColor = .white
        scroll.borderType = .noBorder
        scroll.documentView = table
        installAquaScrollers(scroll, horizontal: true)

        let empty = EmptyMessageView(frame: scroll.contentView.frame)
        scroll.emptyMessage = empty
        empty.autoresizingMask = [.width, .height]
        scroll.addSubview(empty, positioned: .above, relativeTo: nil)
        context.coordinator.empty = empty
        return scroll
    }

    public func updateNSView(_ scroll: NSScrollView, context: Context) {
        let coord = context.coordinator
        coord.parent = self
        coord.promises.onProgress = onTransferProgress
        guard let table = coord.table else { return }
        table.onToggle = { [weak coord] in coord?.parent.onToggle() }
        table.scrubber.onScrub = { [weak coord] delta in coord?.parent.onScrub(.move(delta)) }
        table.scrubber.onPhase = { [weak coord] phase in coord?.parent.onScrub(phase) }
        table.onPlaySelection = { [weak coord] in
            guard let coord else { return }
            let ids = coord.selectedIDs()
            if let track = coord.tracks.first(where: { ids.contains($0.id) }) ?? coord.tracks.first {
                coord.parent.onPlay(track)
            }
        }
        table.onGetInfo = { [weak coord] in
            guard let coord, coord.enabled, !coord.parent.isLocalSource,
                  coord.selectedIDs().count == 1,
                  let track = coord.tracks.first(where: { $0.id == coord.selectedIDs().first }) else { return }
            coord.parent.onGetInfo(track)
        }
        table.onDelete = { [weak coord] in
            guard let coord, coord.enabled, !coord.parent.isLocalSource else { return }
            let ids = coord.selectedIDs()
            if !ids.isEmpty { coord.parent.onRemove(ids) }
        }
        table.onDeleteFromDevice = { [weak coord] in
            guard let coord, coord.enabled, !coord.parent.isLocalSource else { return }
            let ids = coord.selectedIDs()
            if !ids.isEmpty { coord.parent.onDeleteFromDevice(ids) }
        }

        let uncheckedNow = unchecked.wrappedValue
        let changed = coord.tracks != tracks
            || coord.nowPlaying != nowPlaying
            || coord.shownUnchecked != uncheckedNow
            || coord.isLocalSource != isLocalSource
        // reloadData clears the selection, so remember it by song (using the
        // rows as they were) and put it back afterwards.
        let kept = changed ? coord.selectionSnapshot() : nil
        coord.tracks = tracks
        coord.nowPlaying = nowPlaying
        coord.shownUnchecked = uncheckedNow
        coord.isLocalSource = isLocalSource
        coord.enabled = enabled
        emptyMessageUpdate(coord)
        if changed {
            table.reloadData()
            if let kept { coord.restore(kept) }
        }
        coord.applySelection(selection.wrappedValue)
        coord.applySort(key: sortKey, ascending: sortAscending, table: table)
        coord.empty?.frame = scroll.contentView.frame
    }

    private func emptyMessageUpdate(_ coord: Coordinator) {
        coord.empty?.text = tracks.isEmpty ? emptyMessage : ""
    }

    @MainActor
    public final class Coordinator: NSObject, NSTableViewDataSource, NSTableViewDelegate {
        var parent: SongTable
        var tracks: [Track] = []
        var nowPlaying: UInt32?
        var shownUnchecked = Set<UInt32>()
        var isLocalSource = false
        var enabled = true
        weak var table: SongTableView?
        weak var empty: EmptyMessageView?
        let promises = TrackPromiseDelegate()
        private var applyingSelection = false
        private var applyingSort = false
        /// When the table changes its selection it writes the new value to the
        /// binding; until SwiftUI catches up, an update can still carry the
        /// value from *before* that write. Remember it so it's not re-applied.
        private var staleBinding: Set<UInt32>?

        struct SelectionSnapshot {
            var ids: Set<UInt32>
            var anchor: UInt32?
            var lead: UInt32?
        }

        func selectionSnapshot() -> SelectionSnapshot? {
            guard let table else { return nil }
            func id(at row: Int) -> UInt32? { tracks.indices.contains(row) ? tracks[row].id : nil }
            return SelectionSnapshot(ids: selectedIDs(), anchor: id(at: table.selectionAnchor), lead: id(at: table.selectionLead))
        }

        /// Reselect the same songs after a reload, keeping the Shift-anchor.
        /// Songs that are no longer listed (deleted, filtered out) drop out of
        /// the selection, and the app is told so it doesn't act on hidden songs.
        func restore(_ snap: SelectionSnapshot) {
            guard let table else { return }
            let rowOf = Dictionary(tracks.enumerated().map { ($1.id, $0) }, uniquingKeysWith: { a, _ in a })
            let rows = IndexSet(snap.ids.compactMap { rowOf[$0] })
            applyingSelection = true
            table.selectRowIndexes(rows, byExtendingSelection: false)
            if let a = snap.anchor.flatMap({ rowOf[$0] }) { table.selectionAnchor = a }
            if let l = snap.lead.flatMap({ rowOf[$0] }) { table.selectionLead = l }
            applyingSelection = false
            refreshRowFocus(in: table)
            let visible = selectedIDs()
            if visible != snap.ids {
                // Defer: this runs inside a SwiftUI update.
                DispatchQueue.main.async { [weak self] in
                    guard let self, self.parent.selection.wrappedValue == snap.ids else { return }
                    self.parent.selection.wrappedValue = visible
                }
            }
        }

        init(parent: SongTable) { self.parent = parent }

        func selectedIDs() -> Set<UInt32> {
            guard let table else { return [] }
            var ids = Set<UInt32>()
            for row in table.selectedRowIndexes where tracks.indices.contains(row) {
                ids.insert(tracks[row].id)
            }
            return ids
        }

        func selectedTracks() -> [Track] {
            guard let table else { return [] }
            return table.selectedRowIndexes.compactMap { tracks.indices.contains($0) ? tracks[$0] : nil }
        }

        func selectedFileURLs() -> [URL] {
            selectedTracks().compactMap { parent.fileURL($0) }
        }

        func applySelection(_ ids: Set<UInt32>) {
            guard let table, !applyingSelection else { return }
            let current = selectedIDs()
            if current == ids {
                staleBinding = nil
                return
            }
            // The value from before our own write: SwiftUI hasn't caught up yet.
            if let stale = staleBinding, stale == ids { return }
            staleBinding = nil
            applyingSelection = true
            var indexes = IndexSet()
            for (i, track) in tracks.enumerated() where ids.contains(track.id) {
                indexes.insert(i)
            }
            table.selectRowIndexes(indexes, byExtendingSelection: false)
            if let row = indexes.max() {
                table.selectionAnchor = row
                table.selectionLead = row
            }
            applyingSelection = false
        }

        func applySort(key: String?, ascending: Bool, table: NSTableView) {
            let current = table.sortDescriptors.first
            let same = current?.key == key && (key == nil || current?.ascending == ascending)
            if same { return }
            applyingSort = true
            if let key {
                table.sortDescriptors = [NSSortDescriptor(key: key, ascending: ascending)]
            } else {
                table.sortDescriptors = []
            }
            applyingSort = false
        }

        @objc func doubleClicked(_ sender: Any?) {
            guard let table, table.clickedRow >= 0, tracks.indices.contains(table.clickedRow) else { return }
            if table.clickedColumn >= 0,
               table.tableColumns.indices.contains(table.clickedColumn),
               table.tableColumns[table.clickedColumn].identifier.rawValue == "check" {
                return
            }
            parent.onPlay(tracks[table.clickedRow])
        }

        /// Clicking a checkbox toggles just that song and leaves the selection
        /// alone, as in iTunes.
        func toggleCheck(id: UInt32) {
            var set = parent.unchecked.wrappedValue
            if set.contains(id) { set.remove(id) } else { set.insert(id) }
            parent.unchecked.wrappedValue = set
        }

        /// Check or uncheck every selected song: "Uncheck" when any of them is
        /// checked (the same rule as the menu title), otherwise "Check".
        func toggleCheckSelection() {
            let ids = selectedIDs()
            guard !ids.isEmpty else { return }
            var set = parent.unchecked.wrappedValue
            if ids.contains(where: { !set.contains($0) }) { set.formUnion(ids) } else { set.subtract(ids) }
            parent.unchecked.wrappedValue = set
        }

        public func tableView(_ tableView: NSTableView, typeSelectStringFor tableColumn: NSTableColumn?, row: Int) -> String? {
            guard tracks.indices.contains(row) else { return nil }
            return tracks[row].title
        }

        public func numberOfRows(in tableView: NSTableView) -> Int { tracks.count }

        public func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
            guard tracks.indices.contains(row), let key = tableColumn?.identifier.rawValue else { return nil }
            let track = tracks[row]
            let id = NSUserInterfaceItemIdentifier(key)
            let dimmed = shownUnchecked.contains(track.id)
            switch key {
            case "check":
                let cell = tableView.makeView(withIdentifier: id, owner: self) as? CheckCell ?? CheckCell()
                cell.identifier = id
                cell.checked = !dimmed
                let trackID = track.id
                cell.onToggle = { [weak self] in self?.toggleCheck(id: trackID) }
                return cell
            case "rating":
                let cell = tableView.makeView(withIdentifier: id, owner: self) as? RatingCell ?? RatingCell()
                cell.identifier = id
                cell.stars.rating = track.rating
                cell.stars.isInteractive = !isLocalSource && enabled
                let trackID = track.id
                cell.stars.onRate = { [weak self] value in
                    guard let self, self.enabled, !self.isLocalSource else { return }
                    self.parent.onRate(trackID, value)
                }
                return cell
            case "title":
                let cell = tableView.makeView(withIdentifier: id, owner: self) as? NameCell ?? NameCell()
                cell.identifier = id
                cell.textField?.stringValue = track.title
                cell.dimmed = dimmed
                cell.setPlaying(track.id == nowPlaying)
                return cell
            default:
                let cell = tableView.makeView(withIdentifier: id, owner: self) as? SongTextCell ?? SongTextCell(align: alignment(for: key))
                cell.identifier = id
                cell.dimmed = dimmed
                cell.textField?.alignment = alignment(for: key)
                cell.textField?.stringValue = text(for: track, key: key)
                return cell
            }
        }

        public func tableView(_ tableView: NSTableView, rowViewForRow row: Int) -> NSTableRowView? {
            let id = NSUserInterfaceItemIdentifier("songRow")
            let view = tableView.makeView(withIdentifier: id, owner: self) as? SongRowView ?? SongRowView()
            view.identifier = id
            view.rowIndex = row
            view.needsDisplay = true
            return view
        }

        public func tableViewSelectionDidChange(_ notification: Notification) {
            // With the highlight style set to .none AppKit doesn't repaint rows
            // that lose the selection, so they stay blue. Repaint them all.
            if let table { refreshRowFocus(in: table) }
            guard !applyingSelection else { return }
            let ids = selectedIDs()
            let previous = parent.selection.wrappedValue
            if ids != previous {
                staleBinding = previous
                parent.selection.wrappedValue = ids
            }
        }

        public func tableView(_ tableView: NSTableView, sortDescriptorsDidChange oldDescriptors: [NSSortDescriptor]) {
            guard !applyingSort, let desc = tableView.sortDescriptors.first, let key = desc.key else { return }
            parent.onSort(key, desc.ascending)
        }

        public func tableView(_ tableView: NSTableView, pasteboardWriterForRow row: Int) -> (any NSPasteboardWriting)? {
            guard tracks.indices.contains(row) else { return nil }
            let track = tracks[row]
            guard let url = parent.fileURL(track), FileManager.default.fileExists(atPath: url.path) else { return nil }
            if isLocalSource {
                return LocalFilePasteboardItem.make(url: url)
            }
            return TrackPromise.make(track: track, sourceURL: url, delegate: promises)
        }

        public func tableView(_ tableView: NSTableView, draggingSession session: NSDraggingSession, willBeginAt screenPoint: NSPoint, forRowIndexes rowIndexes: IndexSet) {
            session.draggingFormation = .pile
            guard let songTable = tableView as? SongTableView else { return }
            if isLocalSource {
                songTable.draggedTrackIDs = []
                songTable.draggedLocalURLs = rowIndexes.compactMap { idx -> URL? in
                    guard tracks.indices.contains(idx) else { return nil }
                    return parent.fileURL(tracks[idx])
                }
            } else {
                songTable.draggedLocalURLs = []
                songTable.draggedTrackIDs = rowIndexes.compactMap { tracks.indices.contains($0) ? tracks[$0].id : nil }
                promises.beginBatch(count: songTable.draggedTrackIDs.count)
            }
        }

        public func tableView(_ tableView: NSTableView, draggingSession session: NSDraggingSession, endedAt screenPoint: NSPoint, operation: NSDragOperation) {
            (tableView as? SongTableView)?.draggedTrackIDs = []
            (tableView as? SongTableView)?.draggedLocalURLs = []
        }

        public func tableView(_ tableView: NSTableView, validateDrop info: NSDraggingInfo, proposedRow row: Int, proposedDropOperation dropOperation: NSTableView.DropOperation) -> NSDragOperation {
            guard enabled else { return [] }
            let dragSource = info.draggingSource as? SongTableView
            let fallbackIDs = dragSource?.draggedTrackIDs ?? []
            let fallbackLocal = dragSource?.draggedLocalURLs ?? []
            guard let intent = DropIntent.resolve(
                pasteboard: info.draggingPasteboard,
                fallbackTrackIDs: fallbackIDs,
                fallbackLocalURLs: fallbackLocal
            ) else { return [] }

            if isLocalSource {
                // Only accept external Finder files onto the local Music table (never local songs onto themselves).
                guard case .files = intent else { return [] }
                tableView.setDropRow(-1, dropOperation: .on)
                return .copy
            } else {
                // Accept Finder files or Mac Music files onto the iPod / playlist table.
                switch intent {
                case .files, .localFiles:
                    tableView.setDropRow(-1, dropOperation: .on)
                    return .copy
                case .tracks:
                    return []
                }
            }
        }

        public func tableView(_ tableView: NSTableView, acceptDrop info: NSDraggingInfo, row: Int, dropOperation: NSTableView.DropOperation) -> Bool {
            guard enabled else { return false }
            let dragSource = info.draggingSource as? SongTableView
            let fallbackIDs = dragSource?.draggedTrackIDs ?? []
            let fallbackLocal = dragSource?.draggedLocalURLs ?? []
            guard let intent = DropIntent.resolve(
                pasteboard: info.draggingPasteboard,
                fallbackTrackIDs: fallbackIDs,
                fallbackLocalURLs: fallbackLocal
            ) else { return false }

            if isLocalSource {
                guard case .files(let urls) = intent else { return false }
                parent.onImportFiles(urls)
                return true
            } else {
                switch intent {
                case .files(let urls), .localFiles(let urls):
                    parent.onImportFiles(urls)
                    return true
                case .tracks:
                    return false
                }
            }
        }

        private func alignment(for key: String) -> NSTextAlignment {
            switch key {
            case "time", "plays": return .right
            default: return .left
            }
        }

        private func text(for track: Track, key: String) -> String {
            switch key {
            case "title": return track.title
            case "time": return track.durationText
            case "artist": return track.artist
            case "album": return track.album
            case "genre": return track.genre
            case "plays": return track.playCount > 0 ? "\(track.playCount)" : ""
            default: return ""
            }
        }
    }
}

/// Redraw selected rows after focus moves, so the highlight switches between
/// Tiger's blue (focused) and light gray (not focused).
@MainActor
func refreshRowFocus(in table: NSTableView) {
    table.enumerateAvailableRowViews { rowView, _ in
        rowView.needsDisplay = true
        let style = rowView.interiorBackgroundStyle
        for column in 0..<rowView.numberOfColumns {
            if let cell = rowView.view(atColumn: column) as? NSTableCellView {
                cell.backgroundStyle = style
            }
        }
    }
}

/// Call `selector` on `view` whenever its window gains or loses key status.
@MainActor
func observeKeyWindow(_ view: NSView, selector: Selector) {
    let center = NotificationCenter.default
    center.removeObserver(view, name: NSWindow.didBecomeKeyNotification, object: nil)
    center.removeObserver(view, name: NSWindow.didResignKeyNotification, object: nil)
    guard let window = view.window else { return }
    center.addObserver(view, selector: selector, name: NSWindow.didBecomeKeyNotification, object: window)
    center.addObserver(view, selector: selector, name: NSWindow.didResignKeyNotification, object: window)
}

/// How fast holding ← or → scrubs through the playing song. A tap jumps a few
/// seconds; holding scrubs at a speed that climbs quickly at first, then more
/// slowly (logarithmically) the longer the key stays down, up to a cap.
public enum ScrubRamp {
    /// Seconds a single tap moves.
    public static let tapStep: TimeInterval = 5
    /// How long the key must stay down before continuous scrubbing starts.
    public static let holdDelay: TimeInterval = 0.3
    /// Speed when scrubbing starts, in seconds of song per second held.
    public static let startRate: Double = 4
    /// Fastest scrub speed.
    public static let maxRate: Double = 60
    /// How steeply the speed climbs.
    static let growth: Double = 14

    /// Scrub speed after the key has been held `seconds` past the hold delay.
    public static func rate(heldFor seconds: TimeInterval) -> Double {
        min(maxRate, startRate + growth * log(1 + max(0, seconds)))
    }
}

/// What holding ← or → asks the player to do. The player should stay silent
/// between `begin` and `end` and only move the on-screen position for `move`;
/// seeking audio dozens of times a second while it plays crackles.
public enum ScrubEvent: Equatable, Sendable {
    case begin
    case move(TimeInterval)
    case end
}

/// Runs the scrub while an arrow key is held.
@MainActor
final class ArrowScrubber {
    private var timer: Timer?
    private var pressedAt = Date()
    private var lastTick = Date()
    private(set) var direction: Double = 0
    /// Each step, in seconds (negative goes back).
    var onScrub: ((TimeInterval) -> Void)?
    /// Called once when a press starts and once when it ends.
    var onPhase: ((ScrubEvent) -> Void)?

    var isActive: Bool { direction != 0 }

    func begin(forward: Bool) {
        end()
        direction = forward ? 1 : -1
        pressedAt = Date()
        onPhase?(.begin)
        onScrub?(direction * ScrubRamp.tapStep)
        let t = Timer(timeInterval: 1.0 / 30, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
        RunLoop.main.add(t, forMode: .common)
        timer = t
        lastTick = Date()
    }

    func end() {
        timer?.invalidate()
        timer = nil
        guard direction != 0 else { return }
        direction = 0
        onPhase?(.end)
    }

    private func tick() {
        let now = Date()
        let dt = now.timeIntervalSince(lastTick)
        lastTick = now
        let held = now.timeIntervalSince(pressedAt) - ScrubRamp.holdDelay
        guard held > 0 else { return }
        onScrub?(direction * ScrubRamp.rate(heldFor: held) * dt)
    }
}

final class SongTableView: NSTableView {
    var draggedTrackIDs: [UInt32] = []
    var draggedLocalURLs: [URL] = []
    var onToggle: (() -> Void)?
    var onPlaySelection: (() -> Void)?
    var onGetInfo: (() -> Void)?
    var onDelete: (() -> Void)?
    var onDeleteFromDevice: (() -> Void)?
    /// ← and → scrub the playing song; holding speeds up.
    let scrubber = ArrowScrubber()
    /// Fixed end of a Shift range: the last row clicked without Shift.
    var selectionAnchor = 0
    /// Moving end: the row last clicked or arrowed to. Plain arrows move from
    /// here and Shift-arrows move it, so the range grows or shrinks like iTunes.
    var selectionLead = 0

    override func becomeFirstResponder() -> Bool {
        let ok = super.becomeFirstResponder()
        perform(#selector(refreshFocusLook), with: nil, afterDelay: 0)
        return ok
    }

    override func resignFirstResponder() -> Bool {
        scrubber.end()
        let ok = super.resignFirstResponder()
        perform(#selector(refreshFocusLook), with: nil, afterDelay: 0)
        return ok
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        observeKeyWindow(self, selector: #selector(refreshFocusLook))
    }

    @objc func refreshFocusLook() {
        // A key-up can go to another app (⌘-Tab) or a sheet; don't keep scrubbing.
        if window?.isKeyWindow != true { scrubber.end() }
        refreshRowFocus(in: self)
    }

    /// iTunes keeps the blue stripes running below the last song.
    override func drawBackground(inClipRect clipRect: NSRect) {
        NSColor.white.setFill()
        clipRect.fill()
        let height = rowHeight + intercellSpacing.height
        guard height > 0 else { return }
        let first = max(0, Int((clipRect.minY / height).rounded(.down)))
        let last = max(first, Int((clipRect.maxY / height).rounded(.up)))
        iTunesTheme.stripe.setFill()
        for row in first...last where row % 2 == 1 {
            NSRect(x: clipRect.minX, y: CGFloat(row) * height, width: clipRect.width, height: height).fill()
        }
    }

    /// Check boxes and stars handle their own clicks.
    override func validateProposedFirstResponder(_ responder: NSResponder, for event: NSEvent?) -> Bool {
        if responder is CheckCell || responder is StarRatingView { return true }
        return super.validateProposedFirstResponder(responder, for: event)
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func mouseDown(with event: NSEvent) {
        window?.makeFirstResponder(self)
        let point = convert(event.locationInWindow, from: nil)
        let row = self.row(at: point)
        let flags = event.modifierFlags
        if row >= 0 {
            if !flags.contains(.shift) { selectionAnchor = row }
            selectionLead = row
        }
        super.mouseDown(with: event)
    }

    override func keyDown(with event: NSEvent) {
        let chars = event.charactersIgnoringModifiers ?? ""
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        if (event.keyCode == 123 || event.keyCode == 124),
           flags.isDisjoint(with: [.command, .option, .control, .shift]) {
            // Key repeats are ignored: the scrubber's own timer sets the pace,
            // so it doesn't depend on the keyboard repeat rate.
            if !event.isARepeat || !scrubber.isActive {
                scrubber.begin(forward: event.keyCode == 124)
            }
            return
        }
        if event.keyCode == 125 || event.keyCode == 126 {
            moveSelection(down: event.keyCode == 125, extending: flags.contains(.shift))
            return
        }
        let plain = flags.isDisjoint(with: [.command, .option, .control, .shift])
        // Holding Space, Return or Delete shouldn't fire over and over.
        if event.isARepeat, chars == " " || chars == "\r" || chars == "\u{3}" || event.keyCode == 51 || event.keyCode == 117 {
            return
        }
        if chars == " " && plain {
            onToggle?()
            return
        }
        if (chars == "\r" || chars == "\u{3}") && plain {
            onPlaySelection?()
            return
        }
        if flags.contains(.command) && chars.lowercased() == "i" {
            onGetInfo?()
            return
        }
        if event.keyCode == 51 || event.keyCode == 117 {
            if event.modifierFlags.contains(.option) {
                onDeleteFromDevice?()
            } else {
                onDelete?()
            }
            return
        }
        super.keyDown(with: event)
    }

    override func keyUp(with event: NSEvent) {
        if event.keyCode == 123 || event.keyCode == 124 {
            scrubber.end()
            return
        }
        super.keyUp(with: event)
    }

    /// Up and down move the highlight by one row from the row last clicked or
    /// arrowed to. Shift moves the free end of the range, so Shift-Down then
    /// Shift-Up shrinks it back, as in iTunes.
    private func moveSelection(down: Bool, extending: Bool) {
        let count = numberOfRows
        guard count > 0 else { return }
        if selectedRowIndexes.isEmpty {
            let row = down ? 0 : count - 1
            select(row: row)
            return
        }
        // If the lead fell out of the selection (deselected or the list changed),
        // fall back to the edge in the direction of travel.
        var lead = selectionLead
        if !selectedRowIndexes.contains(lead) || lead >= count {
            lead = down ? (selectedRowIndexes.last ?? 0) : (selectedRowIndexes.first ?? 0)
        }
        let next = down ? min(count - 1, lead + 1) : max(0, lead - 1)
        if extending {
            let anchor = selectedRowIndexes.contains(selectionAnchor) ? selectionAnchor : lead
            selectionAnchor = anchor
            selectionLead = next
            selectRowIndexes(IndexSet(integersIn: min(anchor, next)...max(anchor, next)), byExtendingSelection: false)
            scrollRowToVisible(next)
            return
        }
        select(row: next)
    }

    private func select(row: Int) {
        selectionAnchor = row
        selectionLead = row
        selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
        scrollRowToVisible(row)
    }

    override func menu(for event: NSEvent) -> NSMenu? {
        let point = convert(event.locationInWindow, from: nil)
        let row = self.row(at: point)
        guard row >= 0 else { return nil }
        if !selectedRowIndexes.contains(row) {
            select(row: row)
        }
        guard let coord = dataSource as? SongTable.Coordinator else { return nil }
        return coord.makeMenu()
    }
}

extension SongTable.Coordinator {
    func makeMenu() -> NSMenu {
        let ids = selectedIDs()
        let menu = NSMenu()
        let play = NSMenuItem(title: "Play", action: #selector(menuPlay), keyEquivalent: "")
        play.target = self
        play.isEnabled = !ids.isEmpty
        menu.addItem(play)
        let checkTitle = ids.contains(where: { !parent.unchecked.wrappedValue.contains($0) }) ? "Uncheck" : "Check"
        let check = NSMenuItem(title: checkTitle, action: #selector(menuToggleCheck), keyEquivalent: "")
        check.target = self
        check.isEnabled = !ids.isEmpty
        menu.addItem(check)

        if isLocalSource {
            if ids.count == 1 {
                let reveal = NSMenuItem(title: "Show in Finder", action: #selector(menuRevealInFinder), keyEquivalent: "")
                reveal.target = self
                menu.addItem(reveal)
            }
            if let devName = parent.deviceName {
                menu.addItem(.separator())
                let copyTitle = ids.count > 1 ? "Copy \(ids.count) Songs to \(devName)" : "Copy to \(devName)"
                let copy = NSMenuItem(title: copyTitle, action: #selector(menuCopyToDevice), keyEquivalent: "")
                copy.target = self
                copy.isEnabled = enabled && !ids.isEmpty
                menu.addItem(copy)

                let add = NSMenuItem(title: "Add to \(devName) Playlist", action: nil, keyEquivalent: "")
                let sub = NSMenu()
                let make = NSMenuItem(title: "New Playlist…", action: #selector(menuNewPlaylistWithFiles), keyEquivalent: "")
                make.target = self
                make.isEnabled = enabled && !ids.isEmpty
                sub.addItem(make)
                if !parent.playlists.isEmpty { sub.addItem(.separator()) }
                for pl in parent.playlists {
                    let item = NSMenuItem(title: pl.name, action: #selector(menuCopyToDevicePlaylist(_:)), keyEquivalent: "")
                    item.target = self
                    item.representedObject = NSNumber(value: pl.id)
                    item.isEnabled = enabled && !ids.isEmpty
                    sub.addItem(item)
                }
                add.submenu = sub
                add.isEnabled = enabled && !ids.isEmpty
                menu.addItem(add)
            }
            return menu
        }

        // iPod track context menu
        let info = NSMenuItem(title: "Get Info", action: #selector(menuGetInfo), keyEquivalent: "")
        info.target = self
        info.isEnabled = enabled && ids.count == 1
        menu.addItem(info)
        if ids.count == 1 {
            let art = NSMenuItem(title: "Set Artwork…", action: #selector(menuArtwork), keyEquivalent: "")
            art.target = self
            art.isEnabled = enabled
            menu.addItem(art)
        }
        menu.addItem(.separator())
        let add = NSMenuItem(title: "Add to Playlist", action: nil, keyEquivalent: "")
        let sub = NSMenu()
        let make = NSMenuItem(title: "New Playlist…", action: #selector(menuNewPlaylist), keyEquivalent: "")
        make.target = self
        make.isEnabled = enabled
        sub.addItem(make)
        if !parent.playlists.isEmpty { sub.addItem(.separator()) }
        for pl in parent.playlists {
            let item = NSMenuItem(title: pl.name, action: #selector(menuAddToPlaylist(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = NSNumber(value: pl.id)
            item.isEnabled = enabled
            sub.addItem(item)
        }
        add.submenu = sub
        add.isEnabled = enabled && !ids.isEmpty
        menu.addItem(add)

        let toMac = NSMenuItem(title: "Copy to Mac Music Folder", action: #selector(menuCopyToLocalMusic), keyEquivalent: "")
        toMac.target = self
        toMac.isEnabled = enabled && !ids.isEmpty
        menu.addItem(toMac)

        let export = NSMenuItem(title: "Copy to Folder…", action: #selector(menuExport), keyEquivalent: "")
        export.target = self
        export.isEnabled = enabled && !ids.isEmpty
        menu.addItem(export)

        let re = NSMenuItem(title: "Re-encode to 44.1 kHz", action: #selector(menuReencode), keyEquivalent: "")
        re.target = self
        re.isEnabled = enabled && !ids.isEmpty
        menu.addItem(re)
        menu.addItem(.separator())
        if parent.inPlaylist {
            let fromList = NSMenuItem(title: "Remove from Playlist", action: #selector(menuDelete), keyEquivalent: "")
            fromList.target = self
            fromList.isEnabled = enabled && !ids.isEmpty
            menu.addItem(fromList)
        }
        let deleteTitle = parent.inPlaylist ? "Delete from iPod" : (ids.count > 1 ? "Delete \(ids.count) Songs" : "Delete")
        let delete = NSMenuItem(title: deleteTitle, action: #selector(menuDeleteFromDevice), keyEquivalent: "")
        delete.target = self
        delete.isEnabled = enabled && !ids.isEmpty
        menu.addItem(delete)
        return menu
    }

    @objc func menuPlay() { table?.onPlaySelection?() }
    @objc func menuToggleCheck() { toggleCheckSelection() }
    @objc func menuGetInfo() { table?.onGetInfo?() }
    @objc func menuArtwork() {
        guard let id = selectedIDs().first else { return }
        parent.onArtwork(id)
    }
    @objc func menuNewPlaylist() { parent.onNewPlaylist(Array(selectedIDs())) }
    @objc func menuAddToPlaylist(_ sender: NSMenuItem) {
        guard let n = sender.representedObject as? NSNumber else { return }
        parent.onAddToPlaylist(n.uint64Value, Array(selectedIDs()))
    }
    @objc func menuCopyToLocalMusic() { parent.onCopyToLocalMusic(selectedIDs()) }
    @objc func menuExport() { parent.onExport(selectedIDs()) }
    @objc func menuReencode() { parent.onReencode(selectedIDs()) }
    @objc func menuDelete() {
        let ids = selectedIDs()
        if !ids.isEmpty { parent.onRemove(ids) }
    }
    @objc func menuDeleteFromDevice() {
        let ids = selectedIDs()
        if !ids.isEmpty { parent.onDeleteFromDevice(ids) }
    }
    @objc func menuRevealInFinder() {
        guard let track = selectedTracks().first else { return }
        parent.onRevealInFinder(track)
    }
    @objc func menuCopyToDevice() {
        let urls = selectedFileURLs()
        if !urls.isEmpty { parent.onCopyToDevice(urls, nil) }
    }
    @objc func menuCopyToDevicePlaylist(_ sender: NSMenuItem) {
        guard let n = sender.representedObject as? NSNumber else { return }
        let urls = selectedFileURLs()
        if !urls.isEmpty { parent.onCopyToDevice(urls, n.uint64Value) }
    }
    @objc func menuNewPlaylistWithFiles() {
        let urls = selectedFileURLs()
        if !urls.isEmpty { parent.onNewPlaylistWithFiles(urls) }
    }
}

final class SongScrollView: NSScrollView {
    weak var emptyMessage: EmptyMessageView?

    override func tile() {
        super.tile()
        guard let emptyMessage else { return }
        if emptyMessage.superview !== self {
            addSubview(emptyMessage, positioned: .above, relativeTo: contentView)
        }
        emptyMessage.frame = contentView.frame
    }

    override func layout() {
        super.layout()
        guard let table = documentView as? NSTableView else { return }
        let clip = contentView.bounds.width
        guard clip > 1 else { return }
        let spacing = table.intercellSpacing.width * CGFloat(max(table.tableColumns.count - 1, 0))
        let sum = table.tableColumns.reduce(CGFloat(0)) { $0 + $1.width } + spacing
        let width = table.numberOfRows == 0 ? clip : max(clip, sum)
        if abs(table.frame.size.width - width) > 2 {
            let origin = contentView.bounds.origin
            table.frame.size.width = width
            contentView.scroll(to: origin)
            reflectScrolledClipView(contentView)
        }
        emptyMessage?.frame = contentView.frame
    }
}

final class SongRowView: NSTableRowView {
    var rowIndex = 0

    /// Tiger draws the selection blue only while the list has keyboard focus,
    /// and light gray otherwise.
    private var listHasFocus: Bool {
        guard let table = superview as? NSTableView else { return true }
        return iTunesTheme.hasFocus(table)
    }

    override var interiorBackgroundStyle: NSView.BackgroundStyle {
        isSelected && listHasFocus ? .emphasized : .normal
    }

    /// AppKit decides emphasis from the window alone and would give an
    /// unfocused gray selection white text. Follow the list's own focus.
    override var isEmphasized: Bool {
        get { listHasFocus }
        set { super.isEmphasized = newValue; applyCellStyle() }
    }

    private func applyCellStyle() {
        let style = interiorBackgroundStyle
        for column in 0..<numberOfColumns {
            (view(atColumn: column) as? NSTableCellView)?.backgroundStyle = style
        }
    }

    override func didAddSubview(_ subview: NSView) {
        super.didAddSubview(subview)
        (subview as? NSTableCellView)?.backgroundStyle = interiorBackgroundStyle
    }

    /// Focus can change without a notification reaching the row, so match the
    /// cells to the background right before every draw.
    override func viewWillDraw() {
        let style = interiorBackgroundStyle
        for column in 0..<numberOfColumns {
            if let cell = view(atColumn: column) as? NSTableCellView, cell.backgroundStyle != style {
                cell.backgroundStyle = style
            }
        }
        super.viewWillDraw()
    }

    override var isSelected: Bool {
        didSet {
            guard isSelected != oldValue else { return }
            needsDisplay = true
            applyCellStyle()
        }
    }

    private var liveRow: Int {
        if let table = superview as? NSTableView {
            let row = table.row(for: self)
            if row >= 0 { return row }
        }
        return rowIndex
    }

    override func drawBackground(in dirtyRect: NSRect) {
        if isSelected {
            (listHasFocus ? iTunesTheme.songSelection : iTunesTheme.songSelectionInactive).setFill()
        } else if liveRow % 2 == 1 {
            iTunesTheme.stripe.setFill()
        } else {
            NSColor.white.setFill()
        }
        bounds.fill()
    }
}

final class CheckCell: NSView {
    var checked = true { didSet { if checked != oldValue { needsDisplay = true } } }
    var onToggle: (() -> Void)?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
    }

    required init?(coder: NSCoder) { fatalError() }

    override func mouseDown(with event: NSEvent) {
        onToggle?()
    }

    override func draw(_ dirtyRect: NSRect) {
        let box = NSRect(x: bounds.midX - 6, y: bounds.midY - 6, width: 12, height: 12)
        NSColor.white.setFill()
        let path = NSBezierPath(roundedRect: box, xRadius: 2, yRadius: 2)
        path.fill()
        NSColor(calibratedWhite: 0.45, alpha: 1).setStroke()
        path.lineWidth = 1
        path.stroke()
        guard checked else { return }
        let mark = NSBezierPath()
        mark.move(to: NSPoint(x: box.minX + 2.4, y: box.midY - 0.4))
        mark.line(to: NSPoint(x: box.minX + 5, y: box.minY + 2.6))
        mark.line(to: NSPoint(x: box.maxX - 2.2, y: box.maxY - 2.4))
        NSColor(calibratedWhite: 0.10, alpha: 1).setStroke()
        mark.lineWidth = 1.6
        mark.lineCapStyle = .round
        mark.lineJoinStyle = .round
        mark.stroke()
    }
}

final class SpeakerMark: NSView {
    var tint: NSColor = .darkGray { didSet { needsDisplay = true } }

    override func draw(_ dirtyRect: NSRect) {
        tint.setFill()
        tint.setStroke()
        let mid = bounds.midY
        NSBezierPath(rect: NSRect(x: 0.5, y: mid - 2, width: 3, height: 4)).fill()
        let cone = NSBezierPath()
        cone.move(to: NSPoint(x: 3.5, y: mid - 2.2))
        cone.line(to: NSPoint(x: 7.2, y: mid - 4.6))
        cone.line(to: NSPoint(x: 7.2, y: mid + 4.6))
        cone.line(to: NSPoint(x: 3.5, y: mid + 2.2))
        cone.close()
        cone.fill()
        let wave = NSBezierPath()
        wave.appendArc(withCenter: NSPoint(x: 7.4, y: mid), radius: 3.4, startAngle: -55, endAngle: 55, clockwise: false)
        wave.lineWidth = 0.9
        wave.stroke()
    }
}

final class NameCell: NSTableCellView {
    private let speaker = SpeakerMark()

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        speaker.translatesAutoresizingMaskIntoConstraints = false
        let text = NSTextField(labelWithString: "")
        text.translatesAutoresizingMaskIntoConstraints = false
        text.font = iTunesTheme.text(11)
        text.lineBreakMode = .byTruncatingTail
        text.maximumNumberOfLines = 1
        text.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        addSubview(speaker)
        addSubview(text)
        textField = text
        NSLayoutConstraint.activate([
            speaker.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 2),
            speaker.centerYAnchor.constraint(equalTo: centerYAnchor),
            speaker.widthAnchor.constraint(equalToConstant: 12),
            speaker.heightAnchor.constraint(equalToConstant: 11),
            text.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 16),
            text.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -4),
            text.centerYAnchor.constraint(equalTo: centerYAnchor)
        ])
    }

    required init?(coder: NSCoder) { fatalError() }

    var dimmed = false { didSet { applyColors() } }

    func setPlaying(_ on: Bool) { speaker.isHidden = !on }

    override var backgroundStyle: NSView.BackgroundStyle {
        didSet { applyColors() }
    }

    private func applyColors() {
        let selected = backgroundStyle == .emphasized
        textField?.textColor = selected ? .white : (dimmed ? NSColor(calibratedWhite: 0.55, alpha: 1) : NSColor(calibratedWhite: 0.08, alpha: 1))
        speaker.tint = selected ? .white : NSColor(calibratedWhite: 0.15, alpha: 1)
    }
}

final class iTunesHeaderCell: NSTableHeaderCell {
    var sortKey = ""

    override func draw(withFrame cellFrame: NSRect, in controlView: NSView) {
        let active = isSortColumn(in: controlView)
        iTunesTheme.drawGloss(active ? iTunesTheme.headerSortGloss : iTunesTheme.headerGloss, in: cellFrame, flipped: controlView.isFlipped)
        iTunesTheme.headerSeparator.setFill()
        NSRect(x: cellFrame.maxX - 1, y: cellFrame.minY, width: 1, height: cellFrame.height).fill()
        // The header view is flipped: maxY is the bottom edge.
        iTunesTheme.headerLine.setFill()
        let flipped = controlView.isFlipped
        NSRect(x: cellFrame.minX, y: flipped ? cellFrame.maxY - 1 : cellFrame.minY, width: cellFrame.width, height: 1).fill()

        let attrs: [NSAttributedString.Key: Any] = [
            .font: iTunesTheme.text(11),
            .foregroundColor: NSColor(calibratedWhite: 0.05, alpha: 1)
        ]
        let title = stringValue as NSString
        let size = title.size(withAttributes: attrs)
        var rect = cellFrame.insetBy(dx: 6, dy: 0)
        if active { rect.size.width -= 12 }
        rect.origin.y = cellFrame.midY - size.height / 2
        rect.size.height = size.height
        let paragraph = NSMutableParagraphStyle()
        paragraph.alignment = alignment
        paragraph.lineBreakMode = .byTruncatingTail
        var drawing = attrs
        drawing[.paragraphStyle] = paragraph
        title.draw(in: rect, withAttributes: drawing)

        if active, let header = controlView as? NSTableHeaderView,
           let desc = header.tableView?.sortDescriptors.first {
            // Ascending points up on screen; the header view is flipped.
            let apexHigherY = desc.ascending != controlView.isFlipped
            drawTriangle(in: cellFrame, apexAtHigherY: apexHigherY)
        }
    }

    private func isSortColumn(in controlView: NSView) -> Bool {
        guard let header = controlView as? NSTableHeaderView,
              let key = header.tableView?.sortDescriptors.first?.key else { return false }
        return key == sortKey
    }

    private func drawTriangle(in cellFrame: NSRect, apexAtHigherY ascending: Bool) {
        let x = cellFrame.maxX - 12
        let y = cellFrame.midY
        let path = NSBezierPath()
        if ascending {
            path.move(to: NSPoint(x: x, y: y - 3))
            path.line(to: NSPoint(x: x + 7, y: y - 3))
            path.line(to: NSPoint(x: x + 3.5, y: y + 3))
        } else {
            path.move(to: NSPoint(x: x, y: y + 3))
            path.line(to: NSPoint(x: x + 7, y: y + 3))
            path.line(to: NSPoint(x: x + 3.5, y: y - 3))
        }
        path.close()
        NSColor(calibratedWhite: 0.25, alpha: 1).setFill()
        path.fill()
    }
}

final class SongTextCell: NSTableCellView {
    init(align: NSTextAlignment) {
        super.init(frame: .zero)
        let text = NSTextField(labelWithString: "")
        text.translatesAutoresizingMaskIntoConstraints = false
        text.font = iTunesTheme.text(11)
        text.alignment = align
        text.lineBreakMode = .byTruncatingTail
        text.maximumNumberOfLines = 1
        text.textColor = NSColor(calibratedWhite: 0.08, alpha: 1)
        text.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        addSubview(text)
        textField = text
        NSLayoutConstraint.activate([
            text.leadingAnchor.constraint(equalTo: leadingAnchor, constant: align == .right ? 2 : 6),
            text.trailingAnchor.constraint(equalTo: trailingAnchor, constant: align == .right ? -8 : -4),
            text.centerYAnchor.constraint(equalTo: centerYAnchor)
        ])
    }

    var dimmed = false { didSet { applyColors() } }

    required init?(coder: NSCoder) { fatalError() }

    override var backgroundStyle: NSView.BackgroundStyle {
        didSet { applyColors() }
    }

    private func applyColors() {
        if backgroundStyle == .emphasized {
            textField?.textColor = .white
        } else if dimmed {
            textField?.textColor = NSColor(calibratedWhite: 0.55, alpha: 1)
        } else {
            textField?.textColor = NSColor(calibratedWhite: 0.08, alpha: 1)
        }
    }
}

final class SpeakerCell: NSTableCellView {
    private let speaker = NSImageView()

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        let image = NSImage(systemSymbolName: "speaker.wave.2.fill", accessibilityDescription: "Playing")
        image?.isTemplate = true
        speaker.image = image
        speaker.translatesAutoresizingMaskIntoConstraints = false
        speaker.imageScaling = .scaleProportionallyDown
        addSubview(speaker)
        NSLayoutConstraint.activate([
            speaker.centerXAnchor.constraint(equalTo: centerXAnchor),
            speaker.centerYAnchor.constraint(equalTo: centerYAnchor),
            speaker.widthAnchor.constraint(equalToConstant: 11),
            speaker.heightAnchor.constraint(equalToConstant: 11)
        ])
    }

    required init?(coder: NSCoder) { fatalError() }

    func setPlaying(_ on: Bool) { speaker.isHidden = !on }
}

final class RatingCell: NSTableCellView {
    let stars = StarRatingView()

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        stars.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stars)
        NSLayoutConstraint.activate([
            stars.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 2),
            stars.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -2),
            stars.topAnchor.constraint(equalTo: topAnchor),
            stars.bottomAnchor.constraint(equalTo: bottomAnchor)
        ])
    }

    required init?(coder: NSCoder) { fatalError() }

    override var backgroundStyle: NSView.BackgroundStyle {
        didSet { stars.emphasized = backgroundStyle == .emphasized }
    }
}

final class StarRatingView: NSView {
    var rating = 0 { didSet { if rating != oldValue { needsDisplay = true } } }
    var emphasized = false { didSet { if emphasized != oldValue { needsDisplay = true } } }
    var isInteractive = true
    var onRate: ((Int) -> Void)?

    override var isFlipped: Bool { true }

    override func draw(_ dirtyRect: NSRect) {
        let slots = 5
        let side = min(bounds.height - 4, bounds.width / CGFloat(slots))
        let color: NSColor = emphasized ? .white : iTunesTheme.starOn
        let off: NSColor = emphasized ? NSColor.white.withAlphaComponent(0.45) : iTunesTheme.starOff
        for i in 0..<slots {
            let rect = NSRect(x: CGFloat(i) * (bounds.width / CGFloat(slots)) + 1,
                              y: (bounds.height - side) / 2,
                              width: side - 2,
                              height: side)
            drawStar(in: rect, filled: i < rating, color: i < rating ? color : off)
        }
    }

    override func mouseDown(with event: NSEvent) {
        if let table = enclosingScrollView?.documentView as? NSTableView {
            let row = table.row(for: self)
            if row >= 0 {
                let extend = event.modifierFlags.contains(.command)
                table.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: extend)
            }
        }
        guard isInteractive, bounds.width > 0 else { return }
        let x = convert(event.locationInWindow, from: nil).x
        let slot = bounds.width / 5
        var n = Int(x / slot) + 1
        n = min(5, max(1, n))
        if n == rating { n = 0 }
        onRate?(n)
    }

    private func drawStar(in rect: NSRect, filled: Bool, color: NSColor) {
        let path = NSBezierPath()
        let c = NSPoint(x: rect.midX, y: rect.midY)
        let r = min(rect.width, rect.height) / 2
        let inner = r * 0.42
        for i in 0..<10 {
            let angle = -CGFloat.pi / 2 + CGFloat(i) * .pi / 5
            let radius = i.isMultiple(of: 2) ? r : inner
            let p = NSPoint(x: c.x + cos(angle) * radius, y: c.y + sin(angle) * radius)
            if i == 0 { path.move(to: p) } else { path.line(to: p) }
        }
        path.close()
        if filled {
            color.setFill()
            path.fill()
        } else {
            color.setStroke()
            path.lineWidth = 0.7
            path.stroke()
        }
    }
}

final class EmptyMessageView: NSView {
    var text = "" { didSet { needsDisplay = true; isHidden = text.isEmpty } }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        isHidden = true
    }

    required init?(coder: NSCoder) { fatalError() }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func draw(_ dirtyRect: NSRect) {
        guard !text.isEmpty else { return }
        let style = NSMutableParagraphStyle()
        style.alignment = .center
        style.lineSpacing = 3
        let attrs: [NSAttributedString.Key: Any] = [
            .font: iTunesTheme.text(13),
            .foregroundColor: NSColor(calibratedWhite: 0.35, alpha: 1),
            .paragraphStyle: style
        ]
        let size = (text as NSString).size(withAttributes: attrs)
        let rect = NSRect(x: 40, y: bounds.midY - size.height / 2 - 20, width: bounds.width - 80, height: size.height + 8)
        (text as NSString).draw(in: rect, withAttributes: attrs)
    }
}
