import XCTest
import AppKit
import SwiftUI
@testable import MinpodUI
import MinpodKit

/// Drives the song list the way a person does: real mouse and key events sent
/// through the window, with the selection bound to SwiftUI state that echoes
/// every change back into the table (as ContentView does).
@MainActor
final class KeyboardTests: XCTestCase {
    private var window: NSWindow!
    private var table: SongTableView!
    private var state: SelectionState!

    override func setUp() async throws {
        state = SelectionState()
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)
        let host = NSHostingView(rootView: StatefulList(state: state).frame(width: 900, height: 500))
        host.frame = NSRect(x: 0, y: 0, width: 900, height: 500)
        window = NSWindow(contentRect: host.frame, styleMask: [.titled, .closable, .resizable],
                          backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = host
        window.makeKeyAndOrderFront(nil)
        settle(0.3)
        table = try XCTUnwrap(Self.findSongTable(in: host))
        window.makeFirstResponder(table)
    }

    override func tearDown() async throws {
        window.close()
    }

    func testClickThenArrowsMoveOneRowAtATime() throws {
        click(row: 3)
        XCTAssertEqual(table.selectedRowIndexes, [3])
        XCTAssertEqual(state.selection, [3 + 100])

        for expected in 4...8 {
            key(125)
            XCTAssertEqual(table.selectedRowIndexes, IndexSet(integer: expected), "down → row \(expected)")
            XCTAssertEqual(state.selection, [UInt32(expected + 100)])
            assertOnlyRowPaintedSelected(expected)
        }
        for expected in (5...7).reversed() {
            key(126)
            XCTAssertEqual(table.selectedRowIndexes, IndexSet(integer: expected), "up → row \(expected)")
            assertOnlyRowPaintedSelected(expected)
        }
    }

    func testArrowsWorkWhileTheListKeepsRedrawing() throws {
        // Playback updates the view several times a second.
        click(row: 2)
        for i in 0..<6 {
            state.tick += 1
            settle(0.05)
            key(125)
            XCTAssertEqual(table.selectedRowIndexes, IndexSet(integer: 3 + i))
            assertOnlyRowPaintedSelected(3 + i)
        }
    }

    func testShiftArrowExtendsAndPlainArrowCollapses() throws {
        click(row: 4)
        key(125, shift: true)
        key(125, shift: true)
        XCTAssertEqual(table.selectedRowIndexes, IndexSet(integersIn: 4...6))
        key(126, shift: true)
        XCTAssertEqual(table.selectedRowIndexes, IndexSet(integersIn: 4...5))
        key(125)
        XCTAssertEqual(table.selectedRowIndexes, IndexSet(integer: 6))
        assertOnlyRowPaintedSelected(6)
    }

    func testCommandClickThenArrowMovesFromLastClicked() throws {
        click(row: 2)
        click(row: 6, flags: .command)
        XCTAssertEqual(table.selectedRowIndexes, [2, 6])
        key(125)
        XCTAssertEqual(table.selectedRowIndexes, IndexSet(integer: 7))
        click(row: 9, flags: .command)
        click(row: 3, flags: .command)
        key(126)
        XCTAssertEqual(table.selectedRowIndexes, IndexSet(integer: 2))
    }

    func testSelectionSetByTheAppShowsInTheListEvenWhenFocused() throws {
        click(row: 3)
        state.selection = []
        settle(0.1)
        XCTAssertEqual(table.selectedRowIndexes, [])
        state.selection = [106]
        settle(0.1)
        XCTAssertEqual(table.selectedRowIndexes, IndexSet(integer: 6))
        assertOnlyRowPaintedSelected(6)
    }

    func testShiftRangeSurvivesTheListReloading() throws {
        click(row: 4)
        for _ in 0..<4 { key(125, shift: true) }
        XCTAssertEqual(table.selectedRowIndexes, IndexSet(integersIn: 4...8))
        state.tick += 1 // the next song starts, play counts change: the list reloads
        settle(0.1)
        XCTAssertEqual(table.selectedRowIndexes, IndexSet(integersIn: 4...8), "selection kept across reload")
        key(126, shift: true)
        XCTAssertEqual(table.selectedRowIndexes, IndexSet(integersIn: 4...7), "Shift-↑ shrinks from the same anchor")
    }

    func testSongsThatDisappearLeaveTheSelection() throws {
        click(row: 2)
        key(125, shift: true)
        XCTAssertEqual(state.selection, [102, 103])
        state.hidden = [103] // e.g. filtered out by search
        settle(0.2)
        XCTAssertEqual(state.selection, [102], "the app no longer acts on a hidden song")
    }

    func testShiftClickThenArrowCollapses() throws {
        click(row: 2)
        click(row: 5, flags: .shift)
        XCTAssertEqual(table.selectedRowIndexes, IndexSet(integersIn: 2...5))
        key(125)
        XCTAssertEqual(table.selectedRowIndexes, IndexSet(integer: 6))
    }

    func testHomeEndAndPageKeys() throws {
        click(row: 5)
        key(119) // End
        XCTAssertEqual(table.selectedRowIndexes, IndexSet(integer: 5), "End scrolls, it doesn't select")
        key(115) // Home
        XCTAssertEqual(table.selectedRowIndexes, IndexSet(integer: 5))
    }

    func testSelectAll() throws {
        click(row: 1)
        NSApp.sendAction(#selector(NSResponder.selectAll(_:)), to: table, from: nil)
        settle()
        XCTAssertEqual(table.selectedRowIndexes.count, table.numberOfRows)
    }

    func testScrubRampIsLogarithmicAndCapped() {
        let r = { ScrubRamp.rate(heldFor: $0) }
        XCTAssertEqual(r(0), ScrubRamp.startRate, accuracy: 0.001)
        // Always speeds up while held…
        var last = r(0)
        for t in stride(from: 0.25, through: 300, by: 0.25) {
            XCTAssertGreaterThanOrEqual(r(t), last)
            last = r(t)
        }
        // …but each extra second adds less than the one before (log curve)…
        XCTAssertGreaterThan(r(1) - r(0), r(2) - r(1))
        XCTAssertGreaterThan(r(2) - r(1), r(5) - r(4))
        // …and never goes past the cap.
        XCTAssertEqual(r(10_000), ScrubRamp.maxRate)
        XCTAssertLessThan(r(1), 20, "a one-second hold is still controllable")
    }

    func testTapRightAndLeftJumpAndHoldAccelerates() throws {
        var moves: [TimeInterval] = []
        var phases: [ScrubEvent] = []
        table.scrubber.onScrub = { moves.append($0) }
        table.scrubber.onPhase = { phases.append($0) }

        key(124)
        keyUp(124)
        XCTAssertEqual(moves, [ScrubRamp.tapStep], "tap → jumps forward")
        XCTAssertEqual(phases, [.begin, .end], "audio is told when to go quiet and when to resume")
        phases = []
        moves = []
        key(123)
        keyUp(123)
        XCTAssertEqual(moves, [-ScrubRamp.tapStep], "tap ← jumps back")
        XCTAssertEqual(table.selectedRowIndexes, [], "← and → don't change the selection")

        // Hold → for a while: after the first jump, moves keep coming and get bigger.
        moves = []
        key(124)
        settle(ScrubRamp.holdDelay + 0.6)
        let early = moves.dropFirst().prefix(3).reduce(0, +)
        settle(1.5)
        let late = moves.suffix(3).reduce(0, +)
        keyUp(124)
        XCTAssertGreaterThan(moves.count, 10)
        XCTAssertTrue(moves.allSatisfy { $0 > 0 })
        XCTAssertGreaterThan(late, early, "holding longer scrubs faster")

        // Releasing stops it.
        let count = moves.count
        settle(0.3)
        XCTAssertEqual(moves.count, count)
        XCTAssertEqual(phases.filter { $0 == .begin }.count, 2)
        XCTAssertEqual(phases.last, .end)
    }

    // MARK: helpers

    private func keyUp(_ code: UInt16) {
        let c = code == 124 ? "\u{F703}" : "\u{F702}"
        let event = NSEvent.keyEvent(with: .keyUp, location: .zero, modifierFlags: [.numericPad, .function],
                                     timestamp: ProcessInfo.processInfo.systemUptime,
                                     windowNumber: window.windowNumber, context: nil,
                                     characters: c, charactersIgnoringModifiers: c,
                                     isARepeat: false, keyCode: code)!
        table.keyUp(with: event)
        settle()
    }

    private func settle(_ seconds: TimeInterval = 0.02) {
        RunLoop.current.run(until: Date().addingTimeInterval(seconds))
    }

    private func click(row: Int, flags: NSEvent.ModifierFlags = []) {
        let before = table.selectedRowIndexes
        let rect = table.rect(ofRow: row)
        let inTable = NSPoint(x: 250, y: rect.midY)
        let point = table.convert(inTable, to: nil)
        for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
            let event = NSEvent.mouseEvent(with: type, location: point, modifierFlags: flags,
                                           timestamp: ProcessInfo.processInfo.systemUptime,
                                           windowNumber: window.windowNumber, context: nil,
                                           eventNumber: 0, clickCount: 1, pressure: 1)!
            if type == .leftMouseDown {
                // mouseDown runs NSTableView's tracking loop, which waits for the
                // mouse-up, so queue the up first.
                let up = NSEvent.mouseEvent(with: .leftMouseUp, location: point, modifierFlags: flags,
                                            timestamp: ProcessInfo.processInfo.systemUptime,
                                            windowNumber: window.windowNumber, context: nil,
                                            eventNumber: 0, clickCount: 1, pressure: 0)!
                NSApp.postEvent(up, atStart: false)
                // The test runner's window never becomes key, so the window
                // would treat this as an activation click; route it directly.
                table.mouseDown(with: event)
                break
            }
        }
        settle()
        // AppKit reads modifier keys from the live keyboard, so it sees a
        // synthetic Command- or Shift-click as a plain click; redo it from `before`.
        if flags.isEmpty, table.selectedRowIndexes != before { return }
        // Under xctest the window isn't key, so NSTableView ignores the click
        // after SongTableView.mouseDown has recorded the anchor and lead. Apply
        // the selection change NSTableView would have made.
        if flags.contains(.command) {
            var rows = before
            if rows.contains(row) { rows.remove(row) } else { rows.insert(row) }
            table.selectRowIndexes(rows, byExtendingSelection: false)
        } else if flags.contains(.shift) {
            let a = table.selectionAnchor
            table.selectRowIndexes(IndexSet(integersIn: min(a, row)...max(a, row)), byExtendingSelection: false)
        } else {
            table.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
        }
        settle()
    }

    private func key(_ code: UInt16, shift: Bool = false, command: Bool = false, chars: String? = nil) {
        let arrows: [UInt16: String] = [125: "\u{F701}", 126: "\u{F700}", 124: "\u{F703}", 123: "\u{F702}", 115: "\u{F729}",
                                        119: "\u{F72B}", 116: "\u{F72C}", 121: "\u{F72D}"]
        let c = chars ?? arrows[code] ?? ""
        var flags: NSEvent.ModifierFlags = []
        if shift { flags.insert(.shift) }
        if command { flags.insert(.command) }
        if arrows[code] != nil { flags.formUnion([.numericPad, .function]) }
        let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags,
                                     timestamp: ProcessInfo.processInfo.systemUptime,
                                     windowNumber: window.windowNumber, context: nil,
                                     characters: c, charactersIgnoringModifiers: c,
                                     isARepeat: false, keyCode: code)!
        if let responder = window.firstResponder { responder.keyDown(with: event) } else { window.sendEvent(event) }
        settle()
    }

    /// Every on-screen row view agrees with the table on whether it is selected,
    /// and only `row` is painted with the selection color.
    private func assertOnlyRowPaintedSelected(_ row: Int, file: StaticString = #filePath, line: UInt = #line) {
        window.displayIfNeeded()
        var painted: [Int] = []
        table.enumerateAvailableRowViews { view, r in
            if view.isSelected { painted.append(r) }
        }
        XCTAssertEqual(painted, [row], "rows drawn selected", file: file, line: line)
        XCTAssertEqual(blueRowsOnScreen(), [row], "rows that look selected on screen", file: file, line: line)
    }

    /// Reads the window's real backing store (not a fresh redraw), so rows that
    /// were never repainted after losing the selection still show up blue.
    private func blueRowsOnScreen() -> [Int] {
        window.displayIfNeeded()
        guard let cg = CGWindowListCreateImage(.null, .optionIncludingWindow, CGWindowID(window.windowNumber),
                                               [.boundsIgnoreFraming, .nominalResolution]) else { return [-1] }
        let rep = NSBitmapImageRep(cgImage: cg)
        let scale = CGFloat(rep.pixelsWide) / window.frame.width
        var rows: [Int] = []
        let visible = table.rows(in: table.visibleRect)
        for r in visible.location..<(visible.location + visible.length) {
            let rect = table.rect(ofRow: r)
            let inWindow = table.convert(NSPoint(x: 600, y: rect.midY), to: nil)
            // Image origin is top-left; window coords are bottom-left. Include the title bar.
            let titleBar = window.frame.height - (window.contentView?.frame.height ?? window.frame.height)
            let x = Int(inWindow.x * scale)
            let y = Int((window.contentView!.frame.height - inWindow.y + titleBar) * scale)
            guard let c = rep.colorAt(x: x, y: y)?.usingColorSpace(.deviceRGB) else { continue }
            // Selected rows are Tiger blue (focused) or gray (window not key);
            // unselected rows are white or the pale blue stripe.
            if c.redComponent < 0.88 { rows.append(r) }
        }
        return rows
    }

    static func findSongTable(in view: NSView) -> SongTableView? {
        if let t = view as? SongTableView { return t }
        for sub in view.subviews { if let t = findSongTable(in: sub) { return t } }
        return nil
    }
}

@MainActor
final class SelectionState: ObservableObject {
    @Published var selection = Set<UInt32>()
    @Published var tick = 0
    @Published var hidden = Set<UInt32>()
}

private struct StatefulList: View {
    @ObservedObject var state: SelectionState

    var tracks: [Track] {
        (0..<20).map { i in
            Track(id: UInt32(100 + i), dbid: UInt64(100 + i), title: "Song \(i)", artist: "Artist",
                  album: "Album", genre: "Rock", lengthMS: 180_000, sizeBytes: 1, trackNumber: UInt32(i),
                  year: 2005, ipodPath: ":iPod_Control:Music:F00:S\(i).mp3", rating: 0, playCount: UInt32(state.tick))
        }.filter { !state.hidden.contains($0.id) }
    }

    var body: some View {
        SongTable(
            tracks: tracks, selection: $state.selection, sortKey: nil, sortAscending: true,
            nowPlaying: nil, enabled: true, emptyMessage: "", playlists: [], fileURL: { _ in nil },
            onSort: { _, _ in }, onImportFiles: { _ in }, onRate: { _, _ in }, onGetInfo: { _ in },
            inPlaylist: false, onRemove: { _ in }, onDeleteFromDevice: { _ in }, onExport: { _ in },
            onReencode: { _ in }, onArtwork: { _ in }, onAddToPlaylist: { _, _ in },
            onNewPlaylist: { _ in }, onPlay: { _ in }, onToggle: {}, unchecked: .constant([])
        )
    }
}
