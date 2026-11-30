import Foundation

/// The iPod records plays, skips, bookmarks and on-device ratings in
/// `iPod_Control/iTunes/Play Counts`, one entry per track *by position* in the
/// iTunesDB track list, and the On-The-Go playlist in `OTGPlaylistInfo`, also
/// by position. iTunes folded these into the database and deleted them on
/// every sync. Minpod does the same before any write that removes tracks,
/// because removing shifts positions and the entries would land on the wrong
/// songs. Layout per libgpod (`mhdp` header; entry fields at 0x00 play count,
/// 0x04 last played, 0x08 bookmark, 0x0C rating, 0x14 skip count, 0x18 last skipped).
enum PlayCounts {
    static func fileURL(_ device: IPodDevice) -> URL {
        device.iTunesDir.appendingPathComponent("Play Counts")
    }

    static func otgURL(_ device: IPodDevice) -> URL {
        device.iTunesDir.appendingPathComponent("OTGPlaylistInfo")
    }

    /// Fold pending play data into `db` (in memory). Returns true when there was
    /// a Play Counts file, so the caller clears it after the write succeeds.
    @discardableResult
    static func merge(into db: ITunesDB, device: IPodDevice) -> Bool {
        let hasOTG = saveOnTheGo(into: db, device: device)
        guard let data = try? Data(contentsOf: fileURL(device)) else { return hasOTG }
        let b = [UInt8](data)
        guard b.count >= 16, b[0] == 0x6D, b[1] == 0x68, b[2] == 0x64, b[3] == 0x70 else { return true } // "mhdp"
        func u32(_ o: Int) -> UInt32 {
            guard o + 4 <= b.count else { return 0 }
            return UInt32(b[o]) | UInt32(b[o + 1]) << 8 | UInt32(b[o + 2]) << 16 | UInt32(b[o + 3]) << 24
        }
        let headerLen = Int(u32(4)), entryLen = Int(u32(8)), entries = Int(u32(12))
        guard headerLen >= 16, entryLen >= 12 else { return true }
        let tracks = db.trackChunks
        for i in 0..<min(entries, tracks.count) {
            let o = headerLen + i * entryLen
            guard o + entryLen <= b.count else { break }
            let mhit = tracks[i]
            let plays = u32(o)
            if plays > 0 {
                let total = mhit.u32(at: 0x50) &+ plays
                mhit.setU32(at: 0x50, total)
                mhit.setU32(at: 0x54, total)
            }
            let lastPlayed = u32(o + 4)
            if lastPlayed > mhit.u32(at: 0x58) { mhit.setU32(at: 0x58, lastPlayed) }
            let bookmark = u32(o + 8)
            if bookmark > 0 { mhit.setU32(at: 0x6C, bookmark) }
            if entryLen >= 0x10 {
                let rating = u32(o + 0x0C)
                // 0xFFFFFFFF means "not changed on the iPod".
                if rating != 0xFFFF_FFFF, rating <= 100, UInt8(rating) != mhit.u8(at: 0x1F) {
                    mhit.setU8(at: 0x1F, UInt8(rating))
                }
            }
            if entryLen >= 0x1C {
                let skips = u32(o + 0x14)
                if skips > 0 { mhit.setU32(at: 0x9C, mhit.u32(at: 0x9C) &+ skips) }
                let lastSkipped = u32(o + 0x18)
                if lastSkipped > mhit.u32(at: 0xA0) { mhit.setU32(at: 0xA0, lastSkipped) }
            }
        }
        return true
    }

    /// Keep the On-The-Go playlist made on the iPod as a regular playlist
    /// ("On-The-Go 1", "On-The-Go 2"…), as iTunes did. Layout per libgpod:
    /// "mhpo", header length, entry length, entry count, then one track
    /// position per entry. Returns true when the file exists.
    static func saveOnTheGo(into db: ITunesDB, device: IPodDevice) -> Bool {
        guard let data = try? Data(contentsOf: otgURL(device)) else { return false }
        let b = [UInt8](data)
        guard b.count >= 16, b[0] == 0x6D, b[1] == 0x68, b[2] == 0x70, b[3] == 0x6F else { return true } // "mhpo"
        func u32(_ o: Int) -> UInt32 {
            guard o + 4 <= b.count else { return 0 }
            return UInt32(b[o]) | UInt32(b[o + 1]) << 8 | UInt32(b[o + 2]) << 16 | UInt32(b[o + 3]) << 24
        }
        let headerLen = Int(u32(4)), entryLen = Int(u32(8)), entries = Int(u32(12))
        guard headerLen >= 16, entryLen >= 4 else { return true }
        let tracks = db.trackChunks
        var ids: [UInt32] = []
        for i in 0..<entries {
            let o = headerLen + i * entryLen
            guard o + 4 <= b.count else { break }
            let position = Int(u32(o))
            if tracks.indices.contains(position) { ids.append(tracks[position].u32(at: 16)) }
        }
        guard !ids.isEmpty else { return true }
        let taken = Set(db.userPlaylists.map(\.name))
        var n = 1
        while taken.contains("On-The-Go \(n)") { n += 1 }
        let pid = db.createPlaylist(name: "On-The-Go \(n)")
        db.addToPlaylist(id: pid, trackIds: ids)
        return true
    }

    /// Delete the position-indexed files once the database no longer matches them.
    static func clear(device: IPodDevice) {
        try? FileManager.default.removeItem(at: fileURL(device))
        try? FileManager.default.removeItem(at: otgURL(device))
    }
}
