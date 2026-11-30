import XCTest
import AppKit
import SwiftUI
@testable import MinpodUI
import MinpodKit

@MainActor
final class DragTests: XCTestCase {
    private func track(title: String = "Blue Monday", artist: String = "New Order") -> Track {
        Track(id: 7, dbid: 7, title: title, artist: artist, album: "Substance", genre: "Electronic",
              lengthMS: 180_000, sizeBytes: 4_000_000, trackNumber: 1, year: 1983,
              ipodPath: ":iPod_Control:Music:F00:SONG.mp3", rating: 4, playCount: 12)
    }

    func testFilePromiseWritesTheSourceBytesUnderTheExportName() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let source = dir.appendingPathComponent("SONG.mp3")
        let payload = Data("audio-bytes".utf8)
        try payload.write(to: source)
        let delegate = TrackPromiseDelegate()
        let promise = TrackPromise.make(track: track(), sourceURL: source, delegate: delegate)
        let name = delegate.filePromiseProvider(promise, fileNameForType: "public.mp3")
        XCTAssertEqual(name, "New Order - Blue Monday.mp3")
        let dest = dir.appendingPathComponent(name)
        let done = expectation(description: "written")
        delegate.filePromiseProvider(promise, writePromiseTo: dest) { error in
            XCTAssertNil(error)
            done.fulfill()
        }
        wait(for: [done], timeout: 5)
        XCTAssertEqual(try Data(contentsOf: dest), payload)
    }

    func testDraggingToFinderNeverReplacesAnExistingFile() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let source = dir.appendingPathComponent("SONG.mp3")
        try Data("song".utf8).write(to: source)
        let delegate = TrackPromiseDelegate()
        let promise = TrackPromise.make(track: track(), sourceURL: source, delegate: delegate)
        let dest = dir.appendingPathComponent("New Order - Blue Monday.mp3")
        try Data("the user's own file".utf8).write(to: dest)
        for _ in 0..<2 {
            let done = expectation(description: "written")
            delegate.filePromiseProvider(promise, writePromiseTo: dest) { error in
                XCTAssertNil(error)
                done.fulfill()
            }
            wait(for: [done], timeout: 5)
        }
        XCTAssertEqual(try String(contentsOf: dest, encoding: .utf8), "the user's own file")
        XCTAssertEqual(try Data(contentsOf: dir.appendingPathComponent("New Order - Blue Monday (1).mp3")), Data("song".utf8))
        XCTAssertEqual(try Data(contentsOf: dir.appendingPathComponent("New Order - Blue Monday (2).mp3")), Data("song".utf8))
    }

    func testPasteboardRoundTripAndTrackIDsWin() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let file = dir.appendingPathComponent("a.mp3")
        try Data("x".utf8).write(to: file)

        let pb = NSPasteboard(name: NSPasteboard.Name("minpod-drag-test-\(UUID().uuidString)"))
        pb.clearContents()
        XCTAssertTrue(pb.writeObjects([file as NSURL]))
        XCTAssertEqual(DragPasteboard.fileURLs(from: pb).map(\.path), [file.path])

        let promise = TrackPromise.make(track: track(), sourceURL: file, delegate: TrackPromiseDelegate())
        pb.clearContents()
        XCTAssertTrue(pb.writeObjects([promise]))
        XCTAssertEqual(DragPasteboard.trackIDs(from: pb), [7])
        if case .tracks(let ids) = DropIntent.resolve(pasteboard: pb) {
            XCTAssertEqual(ids, [7])
        } else {
            XCTFail("expected track intent")
        }
    }

    func testSongListDragAndDrop() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let file = dir.appendingPathComponent("SONG.mp3")
        try Data("ipod".utf8).write(to: file)
        let dropped = dir.appendingPathComponent("incoming.mp3")
        try Data("in".utf8).write(to: dropped)

        let hostBox = HostBox(file: file)
        let host = NSHostingView(rootView: hostBox.view.frame(width: 980, height: 620))
        host.frame = NSRect(x: 0, y: 0, width: 980, height: 620)
        let window = NSWindow(
            contentRect: host.frame,
            styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        window.isReleasedWhenClosed = false
        window.contentView = host
        window.makeKeyAndOrderFront(nil)
        defer { window.close() }

        let ready = expectation(description: "laid out")
        DispatchQueue.main.async {
            host.layoutSubtreeIfNeeded()
            ready.fulfill()
        }
        wait(for: [ready], timeout: 3)
        RunLoop.current.run(until: Date().addingTimeInterval(0.4))

        let table = findSongTable(in: host)
        let writer = try XCTUnwrap(table?.dataSource?.tableView?(table!, pasteboardWriterForRow: 0))
        let scratch = NSPasteboard(name: NSPasteboard.Name("minpod-row-\(UUID().uuidString)"))
        scratch.clearContents()
        XCTAssertTrue(scratch.writeObjects([writer]))
        XCTAssertEqual(DragPasteboard.trackIDs(from: scratch), [7])

        let info = FakeDraggingInfo(pasteboard: {
            let board = NSPasteboard(name: NSPasteboard.Name("minpod-drop-\(UUID().uuidString)"))
            board.clearContents()
            board.writeObjects([dropped as NSURL])
            return board
        }())
        let op = table?.dataSource?.tableView?(table!, validateDrop: info, proposedRow: 0, proposedDropOperation: .above)
        XCTAssertEqual(op, .copy)
        XCTAssertEqual(table?.dataSource?.tableView?(table!, acceptDrop: info, row: -1, dropOperation: .on), true)
        XCTAssertEqual(hostBox.imported.map(\.path), [dropped.path])
        XCTAssertNil(hostBox.importedPlaylist)

        let source = try XCTUnwrap(findSourceTable(in: host))
        let coord = try XCTUnwrap(source.dataSource as? SourceList.Coordinator)
        let localRow = try XCTUnwrap(coord.rows.firstIndex { if case .localMusic = $0 { return true }; return false })
        let deviceRow = try XCTUnwrap(coord.rows.firstIndex { if case .music = $0 { return true }; return false })
        let playlistRow = try XCTUnwrap(coord.rows.firstIndex { if case .playlist(1, _) = $0 { return true }; return false })

        let sourceInfo = FakeDraggingInfo(pasteboard: {
            let board = NSPasteboard(name: NSPasteboard.Name("minpod-source-\(UUID().uuidString)"))
            board.clearContents()
            board.writeObjects([dropped as NSURL])
            return board
        }())
        XCTAssertEqual(source.dataSource?.tableView?(source, validateDrop: sourceInfo, proposedRow: playlistRow, proposedDropOperation: .on), .copy)
        XCTAssertEqual(source.dataSource?.tableView?(source, acceptDrop: sourceInfo, row: playlistRow, dropOperation: .on), true)
        XCTAssertEqual(hostBox.importedPlaylist, 1)

        // Finder files dropped onto Mac Music sidebar row import into Mac Music folder
        XCTAssertEqual(source.dataSource?.tableView?(source, validateDrop: sourceInfo, proposedRow: localRow, proposedDropOperation: .on), .copy)
        XCTAssertEqual(source.dataSource?.tableView?(source, acceptDrop: sourceInfo, row: localRow, dropOperation: .on), true)
        XCTAssertEqual(hostBox.importedToLocal.map(\.path), [dropped.path])

        // iPod track dragged to playlist adds to playlist; dragged to Mac Music exports to Mac; dragged to iPod itself is rejected
        let trackBoard = NSPasteboard(name: NSPasteboard.Name("minpod-tracks-\(UUID().uuidString)"))
        trackBoard.clearContents()
        let promise = TrackPromise.make(track: track(), sourceURL: file, delegate: TrackPromiseDelegate())
        XCTAssertTrue(trackBoard.writeObjects([promise]))
        let trackInfo = FakeDraggingInfo(pasteboard: trackBoard)
        XCTAssertEqual(source.dataSource?.tableView?(source, acceptDrop: trackInfo, row: playlistRow, dropOperation: .on), true)
        XCTAssertEqual(hostBox.addedToPlaylist?.0, 1)
        XCTAssertEqual(hostBox.addedToPlaylist?.1, [7])
        XCTAssertEqual(source.dataSource?.tableView?(source, validateDrop: trackInfo, proposedRow: deviceRow, proposedDropOperation: .on), [])
        XCTAssertEqual(source.dataSource?.tableView?(source, validateDrop: trackInfo, proposedRow: localRow, proposedDropOperation: .on), .copy)
        XCTAssertEqual(source.dataSource?.tableView?(source, acceptDrop: trackInfo, row: localRow, dropOperation: .on), true)
        XCTAssertEqual(hostBox.exportedToLocal, [7])

        // Mac Music local track dragged to iPod or iPod playlist transfers; dragged to Mac Music itself is rejected
        let localBoard = NSPasteboard(name: NSPasteboard.Name("minpod-local-\(UUID().uuidString)"))
        localBoard.clearContents()
        XCTAssertTrue(localBoard.writeObjects([LocalFilePasteboardItem.make(url: dropped)]))
        let localInfo = FakeDraggingInfo(pasteboard: localBoard)
        XCTAssertEqual(source.dataSource?.tableView?(source, validateDrop: localInfo, proposedRow: localRow, proposedDropOperation: .on), [])
        XCTAssertEqual(source.dataSource?.tableView?(source, validateDrop: localInfo, proposedRow: deviceRow, proposedDropOperation: .on), .copy)
        XCTAssertEqual(source.dataSource?.tableView?(source, acceptDrop: localInfo, row: deviceRow, dropOperation: .on), true)
        XCTAssertEqual(hostBox.imported.map(\.path), [dropped.path])
        XCTAssertNil(hostBox.importedPlaylist)
        XCTAssertEqual(source.dataSource?.tableView?(source, validateDrop: localInfo, proposedRow: playlistRow, proposedDropOperation: .on), .copy)
        XCTAssertEqual(source.dataSource?.tableView?(source, acceptDrop: localInfo, row: playlistRow, dropOperation: .on), true)
        XCTAssertEqual(hostBox.imported.map(\.path), [dropped.path])
        XCTAssertEqual(hostBox.importedPlaylist, 1)

        window.display()
        let cg = CGWindowListCreateImage(
            .null,
            .optionIncludingWindow,
            CGWindowID(window.windowNumber),
            [.boundsIgnoreFraming, .nominalResolution]
        )
        let rep = cg.map { NSBitmapImageRep(cgImage: $0) }
        let png = rep?.representation(using: .png, properties: [:])
        // Saved into the project's build/ folder so the look can be reviewed after `make test`.
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let shot = root.appendingPathComponent("build/minpod-itunes.png")
        try? FileManager.default.createDirectory(at: shot.deletingLastPathComponent(), withIntermediateDirectories: true)
        try png?.write(to: shot)
        XCTAssertGreaterThan(png?.count ?? 0, 5_000)
    }

    func testArrowKeysMoveASingleRow() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let file = dir.appendingPathComponent("SONG.mp3")
        try Data("ipod".utf8).write(to: file)

        let hostBox = HostBox(file: file)
        let host = NSHostingView(rootView: hostBox.view.frame(width: 980, height: 620))
        host.frame = NSRect(x: 0, y: 0, width: 980, height: 620)
        let window = NSWindow(
            contentRect: host.frame,
            styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        window.isReleasedWhenClosed = false
        window.contentView = host
        window.makeKeyAndOrderFront(nil)
        defer { window.close() }

        let ready = expectation(description: "laid out")
        DispatchQueue.main.async {
            host.layoutSubtreeIfNeeded()
            ready.fulfill()
        }
        wait(for: [ready], timeout: 3)
        RunLoop.current.run(until: Date().addingTimeInterval(0.3))

        let table = try XCTUnwrap(findSongTable(in: host) as? SongTableView)
        window.makeFirstResponder(table)
        XCTAssertEqual(table.selectedRow, 0)

        table.keyDown(with: try arrowEvent(keyCode: 125, window: window))
        XCTAssertEqual(table.selectedRowIndexes, IndexSet(integer: 1))

        table.keyDown(with: try arrowEvent(keyCode: 125, window: window))
        XCTAssertEqual(table.selectedRowIndexes, IndexSet(integer: 1))

        table.keyDown(with: try arrowEvent(keyCode: 126, window: window))
        XCTAssertEqual(table.selectedRowIndexes, IndexSet(integer: 0))
    }

    func testLocalFilePasteboardAndProgressReporting() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let localFile = dir.appendingPathComponent("mac-song.mp3")
        try Data("local-audio".utf8).write(to: localFile)

        // LocalFilePasteboardItem resolves as .localFiles (distinct from Finder .files)
        let pb = NSPasteboard(name: NSPasteboard.Name("minpod-local-pb-\(UUID().uuidString)"))
        pb.clearContents()
        XCTAssertTrue(pb.writeObjects([LocalFilePasteboardItem.make(url: localFile)]))
        if case .localFiles(let urls) = DropIntent.resolve(pasteboard: pb) {
            XCTAssertEqual(urls.map(\.path), [localFile.path])
        } else {
            XCTFail("expected .localFiles intent")
        }

        // TrackPromiseDelegate reports TransferProgress when writing promises
        let delegate = TrackPromiseDelegate()
        let recorder = ProgressRecorder()
        delegate.onProgress = { progress in recorder.record(progress) }
        delegate.beginBatch(count: 1)
        let promise = TrackPromise.make(track: track(), sourceURL: localFile, delegate: delegate)
        let dest = dir.appendingPathComponent("out.mp3")
        let done = expectation(description: "promise progress")
        delegate.filePromiseProvider(promise, writePromiseTo: dest) { error in
            XCTAssertNil(error)
            done.fulfill()
        }
        wait(for: [done], timeout: 5)
        let snapshots = recorder.snapshot()
        XCTAssertTrue(snapshots.contains { $0?.phase == .exporting })
        XCTAssertNil(snapshots.last ?? TransferProgress(phase: .exporting, completed: 0, total: 1, currentItem: ""))
    }

    func testLocalMusicTableRejectsSelfDropAndAcceptsFinderDrop() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let file = dir.appendingPathComponent("MAC.mp3")
        try Data("mac".utf8).write(to: file)
        let external = dir.appendingPathComponent("finder.mp3")
        try Data("ext".utf8).write(to: external)

        let hostBox = HostBox(file: file, source: .localMusic)
        let host = NSHostingView(rootView: hostBox.view.frame(width: 980, height: 620))
        host.frame = NSRect(x: 0, y: 0, width: 980, height: 620)
        let window = NSWindow(
            contentRect: host.frame,
            styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        window.isReleasedWhenClosed = false
        window.contentView = host
        window.makeKeyAndOrderFront(nil)
        defer { window.close() }

        RunLoop.current.run(until: Date().addingTimeInterval(0.3))
        let table = try XCTUnwrap(findSongTable(in: host))

        // Dragging out of local music writes LocalFilePasteboardItem
        let writer = try XCTUnwrap(table.dataSource?.tableView?(table, pasteboardWriterForRow: 0))
        let dragPB = NSPasteboard(name: NSPasteboard.Name("minpod-local-drag-\(UUID().uuidString)"))
        dragPB.clearContents()
        XCTAssertTrue(dragPB.writeObjects([writer]))
        if case .localFiles(let urls) = DropIntent.resolve(pasteboard: dragPB) {
            XCTAssertEqual(urls.map(\.path), [file.path])
        } else {
            XCTFail("expected local music drag to write localFiles")
        }

        // Dropping localFiles back onto Local Music table is rejected
        XCTAssertEqual(table.dataSource?.tableView?(table, validateDrop: FakeDraggingInfo(pasteboard: dragPB), proposedRow: 0, proposedDropOperation: .above), [])

        // Dropping Finder files onto Local Music table copies them into Mac Music
        let finderPB = NSPasteboard(name: NSPasteboard.Name("minpod-finder-local-\(UUID().uuidString)"))
        finderPB.clearContents()
        finderPB.writeObjects([external as NSURL])
        let finderInfo = FakeDraggingInfo(pasteboard: finderPB)
        XCTAssertEqual(table.dataSource?.tableView?(table, validateDrop: finderInfo, proposedRow: 0, proposedDropOperation: .above), .copy)
        XCTAssertEqual(table.dataSource?.tableView?(table, acceptDrop: finderInfo, row: -1, dropOperation: .on), true)
        XCTAssertEqual(hostBox.importedToLocal.map(\.path), [external.path])
    }

    private func arrowEvent(keyCode: UInt16, window: NSWindow) throws -> NSEvent {
        let chars = keyCode == 125 ? "\u{F701}" : "\u{F700}"
        return try XCTUnwrap(NSEvent.keyEvent(
            with: .keyDown,
            location: .zero,
            modifierFlags: [],
            timestamp: ProcessInfo.processInfo.systemUptime,
            windowNumber: window.windowNumber,
            context: nil,
            characters: chars,
            charactersIgnoringModifiers: chars,
            isARepeat: false,
            keyCode: keyCode
        ))
    }

    private func findSourceTable(in view: NSView) -> NSTableView? {
        if let table = view as? NSTableView, table.tableColumns.count == 1 { return table }
        for sub in view.subviews {
            if let found = findSourceTable(in: sub) { return found }
        }
        return nil
    }

    private func findSongTable(in view: NSView) -> NSTableView? {
        if let table = view as? NSTableView, table.tableColumns.count > 2 { return table }
        for sub in view.subviews {
            if let found = findSongTable(in: sub) { return found }
        }
        return nil
    }
}

@MainActor
private final class HostBox {
    var imported: [URL] = []
    var importedPlaylist: UInt64?
    var importedToLocal: [URL] = []
    var exportedToLocal: [UInt32] = []
    var addedToPlaylist: (UInt64, [UInt32])?
    let file: URL
    let source: SourceItem

    init(file: URL, source: SourceItem = .library) {
        self.file = file
        self.source = source
    }

    var view: LibraryScreen {
        LibraryScreen(
            deviceName: "My iPod",
            source: .constant(source),
            selection: .constant([7]),
            search: .constant(""),
            playlists: [ITunesDB.PlaylistInfo(id: 1, name: "Road Songs", trackIds: [7])],
            tracks: [Track(id: 7, dbid: 7, title: "Blue Monday", artist: "New Order", album: "Substance",
                           genre: "Electronic", lengthMS: 180_000, sizeBytes: 5_200_000, trackNumber: 1,
                           year: 1983, ipodPath: ":iPod_Control:Music:F00:SONG.mp3", rating: 4, playCount: 12),
                     Track(id: 8, dbid: 8, title: "Age of Consent", artist: "New Order", album: "Power, Corruption & Lies",
                           genre: "Electronic", lengthMS: 314_000, sizeBytes: 6_100_000, trackNumber: 2,
                           year: 1983, ipodPath: ":iPod_Control:Music:F00:AGE.mp3", rating: 5, playCount: 2)],
            sortKey: nil,
            sortAscending: true,
            nowPlaying: 7,
            isPlaying: true,
            progress: 0.35,
            elapsed: "1:03",
            remaining: "-1:57",
            nowTitle: "Blue Monday",
            nowArtist: "New Order",
            summary: "2 songs, 8 minutes, 11.3 MB",
            notice: "",
            isBusy: false,
            interactionsEnabled: true,
            audioBytes: 11_300_000,
            otherBytes: 800_000,
            freeBytes: 20_000_000_000,
            showCapacity: true,
            emptyMessage: "",
            fileURL: { _ in self.file },
            onSort: { _, _ in },
            onImportFiles: { urls, playlist in
                self.imported = urls
                self.importedPlaylist = playlist
            },
            onImportToLocal: { urls in
                self.importedToLocal = urls
            },
            onExportTracksToLocal: { ids in
                self.exportedToLocal = ids
            },
            onAddTracks: { id, trackIDs in self.addedToPlaylist = (id, trackIDs) },
            onRate: { _, _ in },
            onGetInfo: { _ in },
            onRemoveFromLibrary: { _ in },
            onRemoveFromPlaylist: { _, _ in },
            onExport: { _ in },
            onReencode: { _ in },
            onArtwork: { _ in },
            onNewPlaylistWith: { _ in },
            onRenamePlaylist: { _ in },
            onDeletePlaylist: { _ in },
            onPlay: { _ in },
            onToggle: {},
            onPrevious: {},
            onNext: {},
            onSeek: { _ in },
            onEject: {},
            onNewPlaylist: {},
            volume: 0.8,
            onVolume: { _ in },
            unchecked: .constant([])
        )
    }
}

private final class ProgressRecorder: @unchecked Sendable {
    private let lock = NSLock()
    private var items: [TransferProgress?] = []
    func record(_ p: TransferProgress?) { lock.withLock { items.append(p) } }
    func snapshot() -> [TransferProgress?] { lock.withLock { items } }
}

private final class FakeDraggingInfo: NSObject, NSDraggingInfo {
    let pasteboard: NSPasteboard
    init(pasteboard: NSPasteboard) { self.pasteboard = pasteboard }

    var draggingDestinationWindow: NSWindow? { nil }
    var draggingSourceOperationMask: NSDragOperation { .copy }
    var draggingLocation: NSPoint { .zero }
    var draggedImageLocation: NSPoint { .zero }
    var draggedImage: NSImage? { nil }
    var draggingPasteboard: NSPasteboard { pasteboard }
    var draggingSource: Any? { nil }
    var draggingSequenceNumber: Int { 1 }
    func slideDraggedImage(to screenPoint: NSPoint) {}
    override func namesOfPromisedFilesDropped(atDestination dropDestination: URL) -> [String]? { [] }
    var draggingFormation: NSDraggingFormation = .default
    var animatesToDestination = false
    var numberOfValidItemsForDrop = 1
    func enumerateDraggingItems(options enumOpts: NSDraggingItemEnumerationOptions, for view: NSView?, classes classArray: [AnyClass], searchOptions: [NSPasteboard.ReadingOptionKey: Any] = [:], using block: @escaping (NSDraggingItem, Int, UnsafeMutablePointer<ObjCBool>) -> Void) {}
    var springLoadingHighlight: NSSpringLoadingHighlight { .none }
    func resetSpringLoading() {}
}
