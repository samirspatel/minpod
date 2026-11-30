import XCTest
@testable import MinpodKit

/// End-to-end checks of every write Minpod makes, run against a copy of a real
/// iPod's database. Skipped unless MINPOD_IPOD_COPY points at a folder holding
/// `iPod_Control/iTunes/iTunesDB` (and optionally `iPod_Control/Device` and
/// `iPod_Control/Artwork`). Each test works on its own fresh copy, so the
/// original is never modified and no real iPod is touched.
///
///   MINPOD_IPOD_COPY=/path/to/copy swift test --filter DeviceCopyTests
final class DeviceCopyTests: XCTestCase {
    private var root: URL!
    private var device: IPodDevice!
    private var engine: SyncEngine!
    private var originalTrackCount = 0
    private var originalPlaylistCount = 0

    override func setUpWithError() throws {
        guard let source = ProcessInfo.processInfo.environment["MINPOD_IPOD_COPY"] else {
            throw XCTSkip("Set MINPOD_IPOD_COPY to a copy of an iPod's iPod_Control folder's parent.")
        }
        root = FileManager.default.temporaryDirectory.appendingPathComponent("minpod-copy-\(UUID().uuidString)")
        try FileManager.default.copyItem(at: URL(fileURLWithPath: source), to: root)
        try FileManager.default.createDirectory(at: root.appendingPathComponent("iPod_Control/Music"),
                                                withIntermediateDirectories: true)
        let info = DeviceInfo.read(deviceDir: root.appendingPathComponent("iPod_Control/Device"))
        device = IPodDevice(mountPoint: root, volumeName: "Copy", firewireGUID: info.firewireGUID,
                            modelNumber: info.modelNumber, serialNumber: info.serialNumber,
                            family: IPodModelTable.family(modelNumber: info.modelNumber,
                                                          hasSysInfoExtended: info.hasSysInfoExtended))
        engine = SyncEngine(device: device)
        let db = try ITunesDB.read(from: device)
        originalTrackCount = db.tracks.count
        originalPlaylistCount = db.userPlaylists.count
    }

    override func tearDownWithError() throws {
        if let root { try? FileManager.default.removeItem(at: root) }
    }

    // MARK: helpers

    private func reread() throws -> ITunesDB { try ITunesDB.read(from: device) }

    /// The database on disk parses, re-serializes identically, every track is
    /// in every master playlist, and every playlist only names real tracks.
    private func assertHealthy(_ note: String, file: StaticString = #filePath, line: UInt = #line) throws {
        let db = try reread()
        XCTAssertTrue(db.roundTripsExactly(), "round-trip after \(note)", file: file, line: line)
        let ids = Set(db.tracks.map(\.id))
        XCTAssertEqual(ids.count, db.tracks.count, "duplicate track ids after \(note)", file: file, line: line)
        for mpl in db.masterPlaylists {
            let inMaster = Set(mpl.children.filter { $0.magic == "mhip" }.map { $0.u32(at: 0x18) })
            XCTAssertEqual(inMaster, ids, "master playlist matches track list after \(note)", file: file, line: line)
        }
        for pl in db.userPlaylists {
            XCTAssertTrue(Set(pl.trackIds).isSubset(of: ids), "playlist \(pl.name) names missing tracks after \(note)",
                          file: file, line: line)
        }
        // The file size field must equal the real size.
        let bytes = try Data(contentsOf: device.iTunesDBURL)
        let total = bytes.withUnsafeBytes { $0.load(fromByteOffset: 8, as: UInt32.self) }
        XCTAssertEqual(Int(UInt32(littleEndian: total)), bytes.count, "mhbd length after \(note)", file: file, line: line)
    }

    /// Makes a short spoken audio file in the given format.
    private func makeAudio(_ name: String, format: String, dataFormat: String) throws -> URL {
        let dir = root.deletingLastPathComponent().appendingPathComponent("minpod-audio-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: dir) }
        let aiff = dir.appendingPathComponent("\(name).aiff")
        try run("/usr/bin/say", ["-o", aiff.path, "Testing \(name)"])
        let out = dir.appendingPathComponent("\(name).\(format)")
        try run("/usr/bin/afconvert", ["-f", ["m4a": "m4af", "wav": "WAVE"][format] ?? format, "-d", dataFormat, aiff.path, out.path])
        return out
    }

    private func run(_ tool: String, _ args: [String]) throws {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: tool)
        p.arguments = args
        try p.run()
        p.waitUntilExit()
        guard p.terminationStatus == 0 else { throw XCTSkip("\(tool) failed; can't make test audio") }
    }

    private func audioFiles() -> Set<String> {
        let music = root.appendingPathComponent("iPod_Control/Music")
        let all = FileManager.default.enumerator(atPath: music.path)?.compactMap { $0 as? String } ?? []
        return Set(all.filter { !$0.hasSuffix("/") && $0.contains(".") })
    }

    // MARK: tests

    func testUntouchedCopyIsHealthy() throws {
        try assertHealthy("nothing")
    }

    func testAddEditPlaylistExportRemoveRoundTrip() async throws {
        let m4a = try makeAudio("Café Señor 🎵", format: "m4a", dataFormat: "aac")
        let flac = try makeAudio("Needs Converting", format: "flac", dataFormat: "flac")
        let filesBefore = audioFiles()

        // Add one native file and one that has to be converted.
        let added = try await engine.add(files: [m4a, flac])
        XCTAssertEqual(added.added.count, 2, "skipped: \(added.skipped)")
        try assertHealthy("add")
        var db = try reread()
        XCTAssertEqual(db.tracks.count, originalTrackCount + 2)
        let newIDs = added.addedTrackIds
        let newTracks = db.tracks.filter { newIDs.contains($0.id) }
        XCTAssertEqual(Set(newTracks.map(\.title)), ["Café Señor 🎵", "Needs Converting"])
        for t in newTracks {
            XCTAssertTrue(FileManager.default.fileExists(atPath: engine.fileURL(forIPodPath: t.ipodPath).path),
                          "file for \(t.title) copied")
            XCTAssertTrue(t.ipodPath.lowercased().hasSuffix(".m4a"), "converted to AAC: \(t.ipodPath)")
            XCTAssertGreaterThan(t.lengthMS, 0)
        }
        XCTAssertEqual(audioFiles().subtracting(filesBefore).count, 2)

        // Adding the same songs again is skipped, not duplicated.
        let again = try await engine.add(files: [m4a])
        XCTAssertEqual(again.added.count, 0)
        XCTAssertEqual(try reread().tracks.count, originalTrackCount + 2)

        // Playlists.
        let pid = try engine.createPlaylist(name: "Minpod Test ✓")
        try engine.addToPlaylist(id: pid, trackIds: newIDs)
        try assertHealthy("playlist add")
        try engine.renamePlaylist(id: pid, name: "Renamed — 日本語")
        db = try reread()
        let pl = try XCTUnwrap(db.userPlaylists.first { $0.id == pid })
        XCTAssertEqual(pl.name, "Renamed — 日本語")
        XCTAssertEqual(pl.trackIds, newIDs)
        try engine.removeFromPlaylist(id: pid, trackIds: [newIDs[0]])
        XCTAssertEqual(try reread().userPlaylists.first { $0.id == pid }?.trackIds, [newIDs[1]])
        try assertHealthy("playlist remove")

        // Edit info, including a long non-ASCII title and a rating.
        let longTitle = String(repeating: "Ünïcødé ", count: 40)
        try engine.editTrack(id: newIDs[1], title: longTitle, artist: "Ärtist", album: "Ålbum", genre: "Ambient", rating: 4)
        db = try reread()
        let edited = try XCTUnwrap(db.tracks.first { $0.id == newIDs[1] })
        XCTAssertEqual(edited.title, longTitle)
        XCTAssertEqual(edited.artist, "Ärtist")
        XCTAssertEqual(edited.album, "Ålbum")
        XCTAssertEqual(edited.genre, "Ambient")
        XCTAssertEqual(edited.rating, 4)
        try assertHealthy("edit")

        // Export copies the files out with readable names.
        let out = root.deletingLastPathComponent().appendingPathComponent("minpod-export-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: out) }
        XCTAssertEqual(try engine.export(trackIds: Set(newIDs), to: out), 2)
        XCTAssertEqual(try engine.export(trackIds: Set(newIDs), to: out), 2, "second export doesn't overwrite")
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: out.path).count, 4)

        // Remove: songs leave the database, every playlist, and the disk;
        // nothing else on the iPod is touched.
        XCTAssertEqual(try engine.remove(trackIds: Set(newIDs)), 2)
        try assertHealthy("remove")
        db = try reread()
        XCTAssertEqual(db.tracks.count, originalTrackCount)
        XCTAssertEqual(db.userPlaylists.first { $0.id == pid }?.trackIds, [])
        XCTAssertEqual(audioFiles(), filesBefore, "only the added files were deleted")

        try engine.deletePlaylist(id: pid)
        XCTAssertEqual(try reread().userPlaylists.count, originalPlaylistCount)
        try assertHealthy("delete playlist")
    }

    /// Rewrite the database on the copy without the checksum machinery.
    private func mutateCopy(_ body: (ITunesDB) -> Void) throws {
        let db = try reread()
        body(db)
        try Data(db.serialize()).write(to: device.iTunesDBURL)
    }

    func testNewSongsDontInheritTheTemplateSong() async throws {
        // Make the first track (the template) a rated, trimmed podcast compilation.
        try mutateCopy { db in
            let first = db.trackChunks[0]
            first.setU8(at: 0x1E, 1)        // compilation
            first.setU8(at: 0x1F, 100)      // 5 stars
            first.setU32(at: 0x44, 5_000)   // start time
            first.setU32(at: 0x48, 30_000)  // stop time
            first.setU32(at: 0xD0, 4)       // podcast media type
            first.setU8(at: 0xA7, 1)        // podcast flag
            first.setU32(at: 0x160, 999)    // artwork link
        }
        let song = try makeAudio("Fresh Song", format: "m4a", dataFormat: "aac")
        let result = try await engine.add(files: [song])
        XCTAssertEqual(result.added.count, 1, "\(result.skipped)")
        let db = try reread()
        let mhit = try XCTUnwrap(db.trackChunks.first { $0.u32(at: 16) == result.addedTrackIds[0] })
        XCTAssertEqual(mhit.u8(at: 0x1E), 0, "compilation")
        XCTAssertEqual(mhit.u8(at: 0x1F), 0, "rating")
        XCTAssertEqual(mhit.u32(at: 0x44), 0, "start time")
        XCTAssertEqual(mhit.u32(at: 0x48), 0, "stop time")
        XCTAssertEqual(mhit.u32(at: 0xD0), 1, "media type is audio")
        XCTAssertEqual(mhit.u8(at: 0xA7), 0, "not a podcast")
        XCTAssertEqual(mhit.u32(at: 0x160), 0, "no borrowed artwork")
        XCTAssertEqual(Array(mhit.header[0x18..<0x1C]), Array(" A4M".utf8), "AAC file type marker")
    }

    func testRemovingATrackWithNoLocationDeletesNothingElse() throws {
        let sentinel = root.appendingPathComponent("keep-me.txt")
        try Data("precious".utf8).write(to: sentinel)
        let filesBefore = audioFiles()
        var victim: UInt32 = 0
        try mutateCopy { db in
            let mhit = db.trackChunks.last!
            victim = mhit.u32(at: 16)
            mhit.children.removeAll { $0.magic == "mhod" && $0.u32(at: 12) == MHODType.location.rawValue }
            mhit.setU32(at: 0x0C, UInt32(mhit.children.count))
        }
        XCTAssertEqual(try engine.remove(trackIds: [victim]), 1)
        XCTAssertTrue(FileManager.default.fileExists(atPath: sentinel.path), "files outside Music untouched")
        XCTAssertTrue(FileManager.default.fileExists(atPath: device.iTunesDBURL.path), "database still there")
        XCTAssertEqual(audioFiles(), filesBefore)
        try assertHealthy("remove track without location")
    }

    func testSafePathResolverRejectsEscapes() throws {
        for bad in ["", ":", ":iPod_Control", ":iPod_Control:Music", ":iPod_Control:Music:..:..:keep",
                    ":iPod_Control:iTunes:iTunesDB", ":..:etc:passwd", ":iPod_Control:Music:F00"] {
            XCTAssertNil(engine.audioFileURL(forIPodPath: bad), "rejects \(bad)")
        }
    }

    func testRemovingEverySongIsRefused() throws {
        let all = Set(try reread().tracks.map(\.id))
        let before = try Data(contentsOf: device.iTunesDBURL)
        XCTAssertThrowsError(try engine.remove(trackIds: all))
        XCTAssertEqual(try Data(contentsOf: device.iTunesDBURL), before)
    }

    func testSameTitleOnADifferentAlbumIsNotADuplicate() async throws {
        let a = try makeAudio("Intro", format: "m4a", dataFormat: "aac")
        let first = try await engine.add(files: [a])
        XCTAssertEqual(first.added.count, 1)
        let id = first.addedTrackIds[0]
        try engine.editTrack(id: id, title: "Intro", artist: "", album: "Live", genre: "", rating: 0)
        let again = try await engine.add(files: [a]) // same title/artist, no album
        XCTAssertEqual(again.added.count, 1, "different album → not a duplicate")
    }

    func testPlayCountsAreMergedBeforeRemovingAndThenCleared() throws {
        let db = try reread()
        let keep = db.trackChunks[1]
        let keepID = keep.u32(at: 16)
        let playsBefore = keep.u32(at: 0x50)
        // Play Counts with entry 1 = 7 plays; entry 0 refers to the track we remove.
        var file = [UInt8]("mhdp".utf8)
        func put(_ v: UInt32) { file += withUnsafeBytes(of: v.littleEndian, Array.init) }
        put(0x60); put(0x1C); put(UInt32(db.trackChunks.count))
        file += [UInt8](repeating: 0, count: 0x60 - file.count)
        for i in 0..<db.trackChunks.count {
            put(i == 1 ? 7 : 0); put(0); put(0); put(0xFFFF_FFFF); put(0); put(0); put(0)
        }
        try Data(file).write(to: device.iTunesDir.appendingPathComponent("Play Counts"))
        try Data([1, 2, 3]).write(to: device.iTunesDir.appendingPathComponent("OTGPlaylistInfo"))

        XCTAssertEqual(try engine.remove(trackIds: [db.trackChunks[0].u32(at: 16)]), 1)
        let after = try reread()
        let kept = try XCTUnwrap(after.trackChunks.first { $0.u32(at: 16) == keepID })
        XCTAssertEqual(kept.u32(at: 0x50), playsBefore + 7, "the right song got its plays")
        XCTAssertFalse(FileManager.default.fileExists(atPath: device.iTunesDir.appendingPathComponent("Play Counts").path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: device.iTunesDir.appendingPathComponent("OTGPlaylistInfo").path))
        try assertHealthy("play counts merge")
    }

    private func le(_ v: UInt32) -> [UInt8] { withUnsafeBytes(of: v.littleEndian, Array.init) }

    func testOnTheGoPlaylistIsKeptAsAPlaylist() throws {
        let db = try reread()
        let want = [db.trackChunks[3].u32(at: 16), db.trackChunks[5].u32(at: 16)]
        var file = [UInt8]("mhpo".utf8) + le(0x14) + le(4) + le(2) + le(0)
        file += le(3) + le(5)
        try Data(file).write(to: device.iTunesDir.appendingPathComponent("OTGPlaylistInfo"))
        try engine.renamePlaylist(id: 0, name: "unused") // any write
        let after = try reread()
        let otg = try XCTUnwrap(after.userPlaylists.first { $0.name == "On-The-Go 1" })
        XCTAssertEqual(otg.trackIds, want)
        XCTAssertFalse(FileManager.default.fileExists(atPath: device.iTunesDir.appendingPathComponent("OTGPlaylistInfo").path))
        try assertHealthy("on-the-go")
    }

    func testARatingSetInMinpodIsNotUndoneByTheIPodsOlderOne() throws {
        let db = try reread()
        let target = db.tracks[0]
        // The iPod's Play Counts says 1 star for every song.
        var file = [UInt8]("mhdp".utf8) + le(0x60) + le(0x10) + le(UInt32(db.trackChunks.count))
        file += [UInt8](repeating: 0, count: 0x60 - file.count)
        for _ in db.trackChunks { file += le(0) + le(0) + le(0) + le(20) }
        try Data(file).write(to: device.iTunesDir.appendingPathComponent("Play Counts"))
        try engine.editTrack(id: target.id, title: target.title, artist: target.artist, album: target.album,
                             genre: target.genre, rating: 5)
        // A later change (here: removing another song) must not bring back 1 star.
        XCTAssertEqual(try engine.remove(trackIds: [db.tracks[1].id]), 1)
        XCTAssertEqual(try reread().tracks.first { $0.id == target.id }?.rating, 5)
    }

    func testWritesKeepTheFirstBackupAndAFewRecentOnes() async throws {
        for i in 0..<5 {
            let pid = try engine.createPlaylist(name: "Backup test \(i)")
            _ = pid
            try await Task.sleep(nanoseconds: 5_000_000)
        }
        let names = try FileManager.default.contentsOfDirectory(atPath: device.iTunesDir.path)
        let recent = names.filter { $0.hasPrefix("iTunesDB.minpod-backup-") }
        XCTAssertEqual(recent.count, SyncEngine.backupsToKeep)
        XCTAssertTrue(names.contains("iTunesDB.minpod-backup"), "the pre-Minpod backup is kept")
    }

    func testHiResAudioIsConvertedTo44kHz() async throws {
        let wav = try makeAudio("Hi Res", format: "wav", dataFormat: "LEI16@96000")
        let result = try await engine.add(files: [wav])
        XCTAssertEqual(result.added.count, 1, "\(result.skipped)")
        let mhit = try XCTUnwrap(try reread().trackChunks.first { $0.u32(at: 16) == result.addedTrackIds[0] })
        XCTAssertEqual(mhit.u32(at: 0x3C) >> 16, 44100, "stored sample rate")
        XCTAssertTrue(Track.from(mhit: mhit).ipodPath.hasSuffix(".m4a"))
    }

    func testUnsupportedFileIsSkippedWithoutTouchingTheDatabase() async throws {
        let before = try Data(contentsOf: device.iTunesDBURL)
        let junk = root.deletingLastPathComponent().appendingPathComponent("minpod-junk-\(UUID().uuidString).mp3")
        try Data("not really audio".utf8).write(to: junk)
        defer { try? FileManager.default.removeItem(at: junk) }
        let result = try await engine.add(files: [junk])
        XCTAssertEqual(result.added.count, 0)
        XCTAssertEqual(try Data(contentsOf: device.iTunesDBURL), before, "database unchanged")
        XCTAssertTrue(audioFiles().isEmpty || !audioFiles().contains { $0.contains("junk") })
    }
}
