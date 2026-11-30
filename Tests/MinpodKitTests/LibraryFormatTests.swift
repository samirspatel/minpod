import XCTest
@testable import MinpodKit

final class LibraryFormatTests: XCTestCase {
    private func track(id: UInt32 = 1, title: String = "Song", artist: String = "Artist", album: String = "Album",
                       ms: UInt32 = 180_000, bytes: UInt32 = 4_000_000, rating: Int = 0, path: String = ":iPod_Control:Music:F00:X.mp3") -> Track {
        Track(id: id, dbid: UInt64(id), title: title, artist: artist, album: album, genre: "Rock",
              lengthMS: ms, sizeBytes: bytes, trackNumber: 1, year: 2005, ipodPath: path,
              rating: rating, playCount: 0)
    }

    func testExportNameSanitizesAndKeepsExtension() {
        let t = track(title: "Hello/World", artist: "A:B", path: ":iPod_Control:Music:F00:ABCD.mp3")
        XCTAssertEqual(TrackExport.fileName(for: t), "A_B - Hello_World.mp3")
    }

    func testExportNameFallsBackWhenBlank() {
        let t = track(title: "   ", artist: "", path: ":iPod_Control:Music:F00:ABCD.m4a")
        XCTAssertEqual(TrackExport.fileName(for: t), "Untitled.m4a")
    }

    func testLibraryLine() {
        let tracks = [
            track(ms: 90_000, bytes: 1_500_000),
            track(id: 2, title: "B", ms: 30_000, bytes: 500_000)
        ]
        XCTAssertEqual(LibrarySummary.libraryLine(tracks: []), "0 songs")
        XCTAssertEqual(LibrarySummary.libraryLine(tracks: [tracks[0]]), "1 song, 2 minutes, 1.5 MB")
        XCTAssertEqual(LibrarySummary.libraryLine(tracks: tracks), "2 songs, 2 minutes, 2.0 MB")
    }

    func testSortIsStableAndReversible() {
        let tracks = [
            track(id: 1, title: "C"),
            track(id: 2, title: "A"),
            track(id: 3, title: "B")
        ]
        let asc = SongSort.apply(tracks, key: "title", ascending: true)
        XCTAssertEqual(asc.map(\.id), [2, 3, 1])
        let desc = SongSort.apply(tracks, key: "title", ascending: false)
        XCTAssertEqual(desc.map(\.id), [1, 3, 2])
        XCTAssertEqual(SongSort.apply(tracks, key: nil, ascending: true).map(\.id), [1, 2, 3])
    }
}
