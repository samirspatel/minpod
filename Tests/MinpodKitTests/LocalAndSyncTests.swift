import XCTest
import AVFoundation
@testable import MinpodKit

private final class LockedList<T>: @unchecked Sendable {
    private let lock = NSLock()
    private var storage: [T] = []
    func append(_ value: T) { lock.withLock { storage.append(value) } }
    func snapshot() -> [T] { lock.withLock { storage } }
}

final class LocalAndSyncTests: XCTestCase {

    // MARK: - TransferProgress

    func testTransferProgressFractionsAndLabels() throws {
        let copy = TransferProgress(phase: .copying, completed: 2, total: 5, currentItem: "Blue Monday", fraction: 0.45)
        XCTAssertEqual(try XCTUnwrap(copy.effectiveFraction), 0.45, accuracy: 0.001)
        XCTAssertTrue(copy.title.contains("Copying"))
        XCTAssertTrue(copy.detail.contains("Blue Monday"))
        XCTAssertTrue(copy.detail.contains("3 of 5"))

        let noExplicit = TransferProgress(phase: .exporting, completed: 3, total: 6, currentItem: "Song")
        XCTAssertEqual(try XCTUnwrap(noExplicit.effectiveFraction), 0.5, accuracy: 0.001)

        let clamped = TransferProgress(phase: .converting, completed: 10, total: 5, currentItem: "x", fraction: 2.5)
        XCTAssertEqual(try XCTUnwrap(clamped.effectiveFraction), 1.0, accuracy: 0.001)
    }

    // MARK: - LocalLibrary

    func testLocalLibraryScanFindsNestedAudioAndSkipsPackagesAndHiddenFiles() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("minpod-local-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let nested = root.appendingPathComponent("Artist/Album", isDirectory: true)
        try FileManager.default.createDirectory(at: nested, withIntermediateDirectories: true)
        let songA = nested.appendingPathComponent("01 Alpha.m4a")
        let songB = root.appendingPathComponent("Beta.m4a")
        try makeSilentM4A(at: songA)
        try makeSilentM4A(at: songB)

        // Should be skipped: hidden file, non-audio file, and anything inside a .musiclibrary package
        try Data("hidden".utf8).write(to: root.appendingPathComponent(".hidden.mp3"))
        try Data("notes".utf8).write(to: root.appendingPathComponent("readme.txt"))
        let pkg = root.appendingPathComponent("Music Library.musiclibrary", isDirectory: true)
        try FileManager.default.createDirectory(at: pkg, withIntermediateDirectories: true)
        try makeSilentM4A(at: pkg.appendingPathComponent("inside-package.m4a"))

        let phases = LockedList<TransferProgress.Phase>()
        let result = await LocalLibrary.scan(folder: root) { progress in
            phases.append(progress.phase)
        }

        XCTAssertEqual(result.tracks.count, 2)
        XCTAssertEqual(result.fileURLs.count, 2)
        for track in result.tracks {
            XCTAssertTrue(LocalLibrary.isLocalTrackID(track.id), "Local tracks must live in disjoint high-bit ID space")
            XCTAssertNotNil(result.fileURLs[track.id])
            XCTAssertGreaterThan(track.sizeBytes, 0)
        }
        let foundPaths = Set(result.fileURLs.values.map(\.lastPathComponent))
        XCTAssertEqual(foundPaths, ["01 Alpha.m4a", "Beta.m4a"])
        XCTAssertTrue(phases.snapshot().contains(.scanning))
    }

    func testLocalLibraryCopyFilesIsNonDestructiveAndReportsProgress() throws {
        let srcDir = FileManager.default.temporaryDirectory.appendingPathComponent("minpod-src-\(UUID().uuidString)")
        let dstDir = FileManager.default.temporaryDirectory.appendingPathComponent("minpod-dst-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: srcDir, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: dstDir, withIntermediateDirectories: true)
        defer {
            try? FileManager.default.removeItem(at: srcDir)
            try? FileManager.default.removeItem(at: dstDir)
        }

        // Create a >1MB file to exercise chunked copy progress as well as a small file
        let bigFile = srcDir.appendingPathComponent("BigTrack.mp3")
        try Data(repeating: 0x5A, count: 1_500_000).write(to: bigFile)
        let smallFile = srcDir.appendingPathComponent("SmallTrack.m4a")
        try Data("small".utf8).write(to: smallFile)

        // Pre-populate destination with a file of the same name to verify no overwrite
        let existing = dstDir.appendingPathComponent("SmallTrack.m4a")
        try Data("keep-me".utf8).write(to: existing)

        let updates = LockedList<TransferProgress>()
        let copied = try LocalLibrary.copyFiles([bigFile, smallFile], into: dstDir) { progress in
            updates.append(progress)
        }

        XCTAssertEqual(copied, 2)
        XCTAssertEqual(try Data(contentsOf: existing), Data("keep-me".utf8))
        XCTAssertEqual(try Data(contentsOf: dstDir.appendingPathComponent("SmallTrack (1).m4a")), Data("small".utf8))
        XCTAssertEqual(try Data(contentsOf: dstDir.appendingPathComponent("BigTrack.mp3")).count, 1_500_000)

        let snap = updates.snapshot()
        XCTAssertGreaterThanOrEqual(snap.count, 3, "Chunked copy of >1MB file should emit multiple progress updates")
        XCTAssertEqual(try XCTUnwrap(snap.last?.effectiveFraction), 1.0, accuracy: 0.001)
    }

    // MARK: - Master Playlist Compatibility & Single-Write Playlist Sync

    func testOlderIPodMasterPlaylistDetectionAndSyncToPlaylist() async throws {
        // Build a synthetic iPod volume whose iTunesDB has a master playlist (flag 0x14 == 1)
        // WITHOUT type-52 sort indices (like iPod Video 5G / Nano 1G-2G).
        let ipodRoot = FileManager.default.temporaryDirectory.appendingPathComponent("minpod-ipod-\(UUID().uuidString)")
        let dbDir = ipodRoot.appendingPathComponent("iPod_Control/iTunes", isDirectory: true)
        let f00Dir = ipodRoot.appendingPathComponent("iPod_Control/Music/F00", isDirectory: true)
        try FileManager.default.createDirectory(at: dbDir, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: f00Dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: ipodRoot) }

        let seedSong = f00Dir.appendingPathComponent("SEED.m4a")
        try makeSilentM4A(at: seedSong)
        let dbBytes = makeMinimalDBWithoutType52(seedTrackId: 100, seedPath: ":iPod_Control:Music:F00:SEED.m4a")
        let dbURL = dbDir.appendingPathComponent("iTunesDB")
        try Data(dbBytes).write(to: dbURL)

        let parsed = try ITunesDB.parse(Data(dbBytes))
        XCTAssertEqual(parsed.masterPlaylists.count, 1, "Master playlist without type-52 MHOD must still be detected")

        let device = IPodDevice(
            mountPoint: ipodRoot,
            volumeName: "Test iPod",
            firewireGUID: nil,
            modelNumber: "MA146",
            serialNumber: "TESTSERIAL",
            family: .video
        )
        let engine = SyncEngine(device: device)
        let playlistID = try engine.createPlaylist(name: "Road Trip")

        // Create a new audio file on the Mac and add it directly to the playlist with progress tracking
        let macDir = FileManager.default.temporaryDirectory.appendingPathComponent("minpod-mac-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: macDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: macDir) }
        let newSong = macDir.appendingPathComponent("Mac Track.m4a")
        try makeSilentM4A(at: newSong)

        let progressEvents = LockedList<TransferProgress>()
        let first = try await engine.add(files: [newSong], toPlaylist: playlistID) { p in
            progressEvents.append(p)
        }

        XCTAssertEqual(first.added.count, 1)
        XCTAssertEqual(first.addedTrackIds.count, 1)
        XCTAssertEqual(first.addedToPlaylistCount, 1)
        let seenPhases = Set(progressEvents.snapshot().map(\.phase))
        XCTAssertTrue(seenPhases.contains(.copying))
        XCTAssertTrue(seenPhases.contains(.savingDatabase))

        // Verify track is in both master playlist and target playlist
        let afterFirst = try ITunesDB.parse(Data(contentsOf: dbURL))
        XCTAssertEqual(afterFirst.tracks.count, 2)
        let roadTrip = try XCTUnwrap(afterFirst.userPlaylists.first { $0.id == playlistID })
        XCTAssertEqual(roadTrip.trackIds, first.addedTrackIds)

        // Now drag the SAME file onto a SECOND playlist: it shouldn't duplicate the song on the iPod,
        // yet it MUST still add the matched existing track to the second playlist!
        let secondPlaylistID = try engine.createPlaylist(name: "Favorites")
        let second = try await engine.add(files: [newSong], toPlaylist: secondPlaylistID)
        XCTAssertEqual(second.added.count, 0, "Duplicate song should not be copied twice")
        XCTAssertEqual(second.matchedTrackIds, first.addedTrackIds)
        XCTAssertEqual(second.addedToPlaylistCount, 1, "Already-on-iPod song should still be added to target playlist")

        let afterSecond = try ITunesDB.parse(Data(contentsOf: dbURL))
        XCTAssertEqual(afterSecond.tracks.count, 2)
        let favorites = try XCTUnwrap(afterSecond.userPlaylists.first { $0.id == secondPlaylistID })
        XCTAssertEqual(favorites.trackIds, first.addedTrackIds)
    }

    // MARK: - Helpers

    private func makeSilentM4A(at url: URL) throws {
        let format = try XCTUnwrap(AVAudioFormat(standardFormatWithSampleRate: 44100, channels: 2))
        let wavURL = url.deletingPathExtension().appendingPathExtension("wav")
        defer { try? FileManager.default.removeItem(at: wavURL) }
        do {
            let file = try AVAudioFile(forWriting: wavURL, settings: format.settings)
            let buffer = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 4410))
            buffer.frameLength = 4410
            try file.write(from: buffer)
        }
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/usr/bin/afconvert")
        proc.arguments = ["-f", "m4af", "-d", "aac@44100", "-b", "128000", wavURL.path, url.path]
        try proc.run()
        proc.waitUntilExit()
        XCTAssertEqual(proc.terminationStatus, 0, "afconvert failed to create test m4a")
    }

    private func makeMinimalDBWithoutType52(seedTrackId: UInt32, seedPath: String) -> [UInt8] {
        func stringMHOD(type: UInt32, _ s: String) -> [UInt8] {
            let utf16 = Array(s.utf16).flatMap { [UInt8($0 & 0xff), UInt8($0 >> 8)] }
            let w = ByteWriter()
            w.appendMagic("mhod")
            w.appendUInt32(24)
            w.appendUInt32(UInt32(24 + 16 + utf16.count))
            w.appendUInt32(type)
            w.appendUInt32(0)
            w.appendUInt32(0)
            w.appendUInt32(1)
            w.appendUInt32(UInt32(utf16.count))
            w.appendUInt32(0)
            w.appendUInt32(0)
            w.append(utf16)
            return w.bytes
        }

        func listHeader(_ magic: String, count: Int, headerLen: Int) -> [UInt8] {
            let w = ByteWriter()
            w.appendMagic(magic)
            w.appendUInt32(UInt32(headerLen))
            w.appendUInt32(UInt32(count))
            while w.count < headerLen { w.appendUInt8(0) }
            return w.bytes
        }

        // Seed mhit (0x9C header with basic fields + title + location)
        let mhods = [
            stringMHOD(type: MHODType.title.rawValue, "Seed Track"),
            stringMHOD(type: MHODType.artist.rawValue, "Seed Artist"),
            stringMHOD(type: MHODType.album.rawValue, "Seed Album"),
            stringMHOD(type: MHODType.location.rawValue, seedPath),
        ]
        let mhitBody = mhods.flatMap { $0 }
        let mhit = ByteWriter()
        mhit.appendMagic("mhit")
        mhit.appendUInt32(0x9C)
        mhit.appendUInt32(UInt32(0x9C + mhitBody.count))
        mhit.appendUInt32(UInt32(mhods.count))
        mhit.appendUInt32(seedTrackId)
        while mhit.count < 0x28 { mhit.appendUInt8(0) }
        mhit.appendUInt32(1000) // lengthMS
        while mhit.count < 0x70 { mhit.appendUInt8(0) }
        mhit.appendUInt64(9999) // dbid
        while mhit.count < 0x9C { mhit.appendUInt8(0) }
        mhit.append(mhitBody)

        let mhlt = listHeader("mhlt", count: 1, headerLen: 0x5C) + mhit.bytes

        // Master playlist mhyp with master flag at 0x14 == 1 and NO type-52 mhod
        let mhip = ByteWriter()
        mhip.appendMagic("mhip")
        mhip.appendUInt32(0x4C)
        mhip.appendUInt32(0x4C)
        mhip.appendUInt32(0) // mhod count
        mhip.appendUInt32(0)
        mhip.appendUInt32(0)
        mhip.appendUInt32(seedTrackId) // @0x18 trackId
        while mhip.count < 0x4C { mhip.appendUInt8(0) }

        let plName = stringMHOD(type: MHODType.title.rawValue, "Test iPod")
        let mhyp = ByteWriter()
        mhyp.appendMagic("mhyp")
        mhyp.appendUInt32(0x6C)
        mhyp.appendUInt32(UInt32(0x6C + plName.count + mhip.count))
        mhyp.appendUInt32(1) // mhod count
        mhyp.appendUInt32(1) // mhip count
        mhyp.appendUInt8(1)  // @0x14 isMaster = 1
        while mhyp.count < 0x1C { mhyp.appendUInt8(0) }
        mhyp.appendUInt64(1) // persistent ID
        while mhyp.count < 0x6C { mhyp.appendUInt8(0) }
        mhyp.append(plName)
        mhyp.append(mhip.bytes)

        let mhlp = listHeader("mhlp", count: 1, headerLen: 0x5C) + mhyp.bytes

        func mhsd(type: UInt32, payload: [UInt8]) -> [UInt8] {
            let w = ByteWriter()
            w.appendMagic("mhsd")
            w.appendUInt32(0x60)
            w.appendUInt32(UInt32(0x60 + payload.count))
            w.appendUInt32(type)
            while w.count < 0x60 { w.appendUInt8(0) }
            w.append(payload)
            return w.bytes
        }

        let ds1 = mhsd(type: 1, payload: mhlt)
        let ds2 = mhsd(type: 2, payload: mhlp)
        let body = ds1 + ds2
        let mhbd = ByteWriter()
        mhbd.appendMagic("mhbd")
        mhbd.appendUInt32(0x68)
        mhbd.appendUInt32(UInt32(0x68 + body.count))
        mhbd.appendUInt32(1)
        mhbd.appendUInt32(0x13) // version <= 0x13: no hash58 required
        mhbd.appendUInt32(2)
        while mhbd.count < 0x68 { mhbd.appendUInt8(0) }
        mhbd.append(body)
        return mhbd.bytes
    }
}
