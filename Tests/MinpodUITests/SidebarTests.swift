import XCTest
import AppKit
import SwiftUI
@testable import MinpodUI
import MinpodKit

/// Clicks through the sidebar the way a person does, with the whole window
/// wired like the app: the chosen source picks which songs the list shows.
@MainActor
final class SidebarTests: XCTestCase {
    private var window: NSWindow!
    private var state: SidebarState!
    private var sidebar: SourceTableView!
    private var songs: SongTableView!

    override func setUp() async throws {
        _ = NSApplication.shared
        state = SidebarState()
        let host = NSHostingView(rootView: SidebarHarness(state: state).frame(width: 980, height: 620))
        host.frame = NSRect(x: 0, y: 0, width: 980, height: 620)
        window = NSWindow(contentRect: host.frame, styleMask: [.titled, .closable, .resizable],
                          backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = host
        window.makeKeyAndOrderFront(nil)
        settle(0.4)
        sidebar = try XCTUnwrap(Self.find(SourceTableView.self, in: host))
        songs = try XCTUnwrap(Self.find(SongTableView.self, in: host))
    }

    override func tearDown() async throws {
        window.close()
    }

    /// Row of the sidebar showing `item`.
    private func row(of item: SourceItem) -> Int {
        let coord = sidebar.dataSource as! SourceList.Coordinator
        return coord.rows.firstIndex {
            switch ($0, item) {
            case (.localMusic, .localMusic): return true
            case (.music, .library): return true
            case (.playlist(let id, _), .playlist(let want)): return id == want
            default: return false
            }
        }!
    }

    func testStartsOnTheLibraryWithAllSongs() {
        XCTAssertEqual(state.source, .library)
        XCTAssertEqual(sidebar.selectedRowIndexes, IndexSet(integer: row(of: .library)))
        XCTAssertEqual(songs.numberOfRows, state.allTracks.count)
        assertOnlyRowPainted(row(of: .library))
    }

    func testClickingEachPlaylistShowsItsSongsAndOnlyItIsHighlighted() {
        let order: [SourceItem] = [.playlist(1), .playlist(2), .library, .playlist(3), .playlist(1),
                                   .playlist(2), .playlist(3), .library, .playlist(2)]
        for item in order {
            click(row(of: item))
            XCTAssertEqual(state.source, item, "clicked \(item)")
            XCTAssertEqual(sidebar.selectedRowIndexes, IndexSet(integer: row(of: item)), "selected row for \(item)")
            XCTAssertEqual(songs.numberOfRows, state.tracks(for: item).count, "songs shown for \(item)")
            assertOnlyRowPainted(row(of: item), "\(item)")
        }
    }

    func testClickingTheHeaderChangesNothing() {
        click(row(of: .playlist(2)))
        click(0) // LIBRARY header
        click(2) // DEVICES header
        XCTAssertEqual(state.source, .playlist(2))
        XCTAssertEqual(sidebar.selectedRowIndexes, IndexSet(integer: row(of: .playlist(2))))
        assertOnlyRowPainted(row(of: .playlist(2)))
    }

    func testPlaylistsChangingKeepsTheSameItemSelected() {
        click(row(of: .playlist(3)))
        // A write to the iPod reloads the playlists: one added before it.
        state.playlists.insert(ITunesDB.PlaylistInfo(id: 9, name: "Aaa New", trackIds: [100]), at: 0)
        settle(0.2)
        XCTAssertEqual(state.source, .playlist(3))
        XCTAssertEqual(sidebar.selectedRowIndexes, IndexSet(integer: row(of: .playlist(3))))
        XCTAssertEqual(songs.numberOfRows, state.tracks(for: .playlist(3)).count)
        assertOnlyRowPainted(row(of: .playlist(3)))
        // …and the selected playlist removed: fall back to the library.
        state.playlists.removeAll { $0.id == 3 }
        if case .playlist(3) = state.source { state.source = .library }
        settle(0.2)
        XCTAssertEqual(sidebar.selectedRowIndexes, IndexSet(integer: row(of: .library)))
        assertOnlyRowPainted(row(of: .library))
    }

    func testArrowKeysMoveThroughTheSidebar() {
        click(row(of: .library))
        window.makeFirstResponder(sidebar)
        key(125)
        XCTAssertEqual(state.source, .playlist(1))
        key(125)
        XCTAssertEqual(state.source, .playlist(2))
        key(126)
        key(126)
        XCTAssertEqual(state.source, .library)
        key(126) // skips DEVICES header onto local Mac Music
        XCTAssertEqual(state.source, .localMusic)
        key(126) // can't move onto the LIBRARY header
        XCTAssertEqual(state.source, .localMusic)
        XCTAssertEqual(sidebar.selectedRowIndexes, IndexSet(integer: row(of: .localMusic)))
        assertOnlyRowPainted(row(of: .localMusic))
    }

    func testDiskModeWarningRowOpensGuideWithoutChangingSelection() {
        state.source = .localMusic
        state.deviceName = nil
        state.unmountedIPodName = "iPod classic"
        settle(0.2)
        let coord = sidebar.dataSource as! SourceList.Coordinator
        let diskRow = coord.rows.firstIndex {
            if case .diskModeWarning = $0 { return true }
            return false
        }!
        click(diskRow)
        XCTAssertTrue(state.diskModeHelpShown)
        XCTAssertEqual(state.source, .localMusic)
        XCTAssertEqual(sidebar.selectedRowIndexes, IndexSet(integer: row(of: .localMusic)))
    }

    // MARK: helpers

    private func settle(_ seconds: TimeInterval = 0.05) {
        RunLoop.current.run(until: Date().addingTimeInterval(seconds))
    }

    /// A real click: SourceTableView's own mouseDown runs. Under xctest the
    /// window is never key and AppKit can drop the click, so if nothing changed
    /// apply the selection the way NSTableView would — through the same
    /// shouldSelectRow check.
    private func click(_ row: Int) {
        let before = sidebar.selectedRowIndexes
        let point = sidebar.convert(NSPoint(x: 60, y: sidebar.rect(ofRow: row).midY), to: nil)
        let down = NSEvent.mouseEvent(with: .leftMouseDown, location: point, modifierFlags: [],
                                      timestamp: ProcessInfo.processInfo.systemUptime,
                                      windowNumber: window.windowNumber, context: nil,
                                      eventNumber: 0, clickCount: 1, pressure: 1)!
        let up = NSEvent.mouseEvent(with: .leftMouseUp, location: point, modifierFlags: [],
                                    timestamp: ProcessInfo.processInfo.systemUptime,
                                    windowNumber: window.windowNumber, context: nil,
                                    eventNumber: 0, clickCount: 1, pressure: 0)!
        NSApp.postEvent(up, atStart: false)
        sidebar.mouseDown(with: down)
        settle()
        if sidebar.selectedRowIndexes == before,
           sidebar.delegate?.tableView?(sidebar, shouldSelectRow: row) ?? true {
            sidebar.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
            settle()
        }
    }

    private func key(_ code: UInt16) {
        let c = code == 125 ? "\u{F701}" : "\u{F700}"
        let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [.numericPad, .function],
                                     timestamp: ProcessInfo.processInfo.systemUptime,
                                     windowNumber: window.windowNumber, context: nil,
                                     characters: c, charactersIgnoringModifiers: c,
                                     isARepeat: false, keyCode: code)!
        sidebar.keyDown(with: event)
        settle()
    }

    /// Only `row` looks selected, both by the row views and by the pixels
    /// actually in the window (rows that were never repainted show up here).
    private func assertOnlyRowPainted(_ row: Int, _ note: String = "", file: StaticString = #filePath, line: UInt = #line) {
        window.displayIfNeeded()
        var flagged: [Int] = []
        sidebar.enumerateAvailableRowViews { view, r in if view.isSelected { flagged.append(r) } }
        XCTAssertEqual(flagged, [row], "row views selected \(note)", file: file, line: line)

        guard let cg = CGWindowListCreateImage(.null, .optionIncludingWindow, CGWindowID(window.windowNumber),
                                               [.boundsIgnoreFraming, .nominalResolution]) else { return }
        let rep = NSBitmapImageRep(cgImage: cg)
        let scale = CGFloat(rep.pixelsWide) / window.frame.width
        let titleBar = window.frame.height - window.contentView!.frame.height
        var painted: [Int] = []
        for r in 0..<sidebar.numberOfRows {
            // Sample near the right edge, clear of the icon and text.
            let p = sidebar.convert(NSPoint(x: sidebar.bounds.width - 30, y: sidebar.rect(ofRow: r).midY), to: nil)
            let x = Int(p.x * scale)
            let y = Int((window.contentView!.frame.height - p.y + titleBar) * scale)
            guard let c = rep.colorAt(x: x, y: y)?.usingColorSpace(.deviceRGB) else { continue }
            // Sidebar background is pale blue-gray (~0.87, 0.89, 0.92); either
            // highlight (blue or slate) is clearly darker.
            if c.redComponent < 0.78 { painted.append(r) }
        }
        XCTAssertEqual(painted, [row], "rows painted selected \(note)", file: file, line: line)
    }

    static func find<T: NSView>(_ type: T.Type, in view: NSView) -> T? {
        if let v = view as? T { return v }
        for sub in view.subviews { if let v = find(type, in: sub) { return v } }
        return nil
    }
}

@MainActor
final class SidebarState: ObservableObject {
    @Published var deviceName: String? = "My iPod"
    @Published var unmountedIPodName: String? = nil
    @Published var diskModeHelpShown = false
    @Published var source: SourceItem = .library
    @Published var selection = Set<UInt32>()
    @Published var playlists: [ITunesDB.PlaylistInfo] = [
        ITunesDB.PlaylistInfo(id: 1, name: "Road Songs", trackIds: [100, 101, 102]),
        ITunesDB.PlaylistInfo(id: 2, name: "Chill", trackIds: [103]),
        ITunesDB.PlaylistInfo(id: 3, name: "Workout", trackIds: [104, 105, 106, 107, 108]),
    ]

    let allTracks: [Track] = (0..<12).map { i in
        Track(id: UInt32(100 + i), dbid: UInt64(100 + i), title: "Song \(i)", artist: "Artist \(i % 3)",
              album: "Album", genre: "Rock", lengthMS: 200_000, sizeBytes: 1, trackNumber: UInt32(i),
              year: 2005, ipodPath: ":iPod_Control:Music:F00:S\(i).mp3", rating: 0, playCount: 0)
    }

    /// What ContentView shows for a source.
    func tracks(for item: SourceItem) -> [Track] {
        guard case .playlist(let id) = item, let pl = playlists.first(where: { $0.id == id }) else { return allTracks }
        let byId = Dictionary(uniqueKeysWithValues: allTracks.map { ($0.id, $0) })
        return pl.trackIds.compactMap { byId[$0] }
    }
}

private struct SidebarHarness: View {
    @ObservedObject var state: SidebarState

    var body: some View {
        LibraryScreen(
            deviceName: state.deviceName, unmountedIPodName: state.unmountedIPodName,
            source: $state.source, selection: $state.selection, search: .constant(""),
            playlists: state.deviceName == nil ? [] : state.playlists, tracks: state.tracks(for: state.source), sortKey: nil, sortAscending: true,
            nowPlaying: nil, isPlaying: false, progress: 0, elapsed: "0:00", remaining: "-0:00",
            nowTitle: "My iPod", nowArtist: "12 songs", summary: "", notice: "", isBusy: false,
            interactionsEnabled: true, audioBytes: 0, otherBytes: 0, freeBytes: 0, showCapacity: false,
            emptyMessage: "", fileURL: { _ in nil }, onSort: { _, _ in }, onImportFiles: { _, _ in },
            onAddTracks: { _, _ in }, onRate: { _, _ in }, onGetInfo: { _ in }, onRemoveFromLibrary: { _ in },
            onRemoveFromPlaylist: { _, _ in }, onExport: { _ in }, onReencode: { _ in }, onArtwork: { _ in },
            onNewPlaylistWith: { _ in }, onRenamePlaylist: { _ in }, onDeletePlaylist: { _ in },
            onShowDiskModeHelp: { state.diskModeHelpShown = true },
            onPlay: { _ in }, onToggle: {}, onPrevious: {}, onNext: {}, onSeek: { _ in }, onEject: {},
            onNewPlaylist: {}, volume: 0.5, onVolume: { _ in }, unchecked: .constant([])
        )
        .onChange(of: state.source) { _, _ in state.selection = [] }
    }
}
