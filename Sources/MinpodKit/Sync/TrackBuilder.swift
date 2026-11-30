import Foundation

/// Builds the iTunesDB chunks for a newly added track.
///
/// New mhit/mhip entries are cloned from an existing entry on the device so they
/// inherit the exact header size and media-type/flag bytes that this iPod's
/// iTunes version expects; only the fields specific to the new track are
/// overwritten.
enum TrackBuilder {
    // mhit field offsets (see MhitHeader).
    enum MHIT {
        static let numMhod = 0x0C
        static let trackId = 0x10
        static let visible = 0x14
        static let dateAdded = 0x20
        static let size = 0x24
        static let length = 0x28
        static let trackNumber = 0x2C
        static let trackTotal = 0x30
        static let year = 0x34
        static let bitrate = 0x38
        static let sampleRate32 = 0x3C  // stored as rate << 16
        static let soundCheck = 0x4C
        static let sampleRate2 = 0x88   // 32-bit float, must match sampleRate32
        static let pregap = 0xB8        // 0x184 in libgpod terms (seek+184)
        static let sampleCount = 0xBC   // 64-bit: total audio samples the iPod plays
        static let postgap = 0xC8       // seek+200
        static let gaplessData = 0xF8   // seek+248
        static let gaplessTrackFlag = 0x100
        static let gaplessAlbumFlag = 0x102
        static let playCount = 0x50
        static let playCount2 = 0x54
        static let lastPlayed = 0x58
        static let lastModified = 0x68
        static let bookmarkTime = 0x6C
        static let songId = 0x70        // 8-byte persistent dbid
        static let artworkCount = 0x7C  // i16
        static let artworkSize = 0x80
        static let hasArtwork = 0xA4    // 1 byte: 1 = has artwork
        static let mhiiLink = 0x160     // 4 bytes: references the ArtworkDB mhii image_id
    }
    enum MHIP {
        static let trackId = 0x18
        static let timestamp = 0x1C
    }

    static let macEpochOffset: UInt32 = 2082844800 // seconds between 1904 and 1970

    static func macTimeNow() -> UInt32 {
        UInt32(truncatingIfNeeded: Int64(Date().timeIntervalSince1970) + Int64(macEpochOffset))
    }

    /// Construct a UTF-16LE string data-object (mhod).
    static func makeStringMHOD(type: MHODType, _ string: String) -> Chunk {
        let utf16 = Array(string.utf16).flatMap { [UInt8($0 & 0xff), UInt8($0 >> 8)] }
        let w = ByteWriter()
        w.appendMagic("mhod")
        w.appendUInt32(24)            // header_len
        w.appendUInt32(0)            // total_len (serializer patches)
        w.appendUInt32(type.rawValue)
        w.appendUInt32(0)            // unknown1
        w.appendUInt32(0)            // unknown2
        let header = w.bytes

        let body = ByteWriter()
        body.appendUInt32(1)                      // position
        body.appendUInt32(UInt32(utf16.count))    // string length (bytes)
        body.appendUInt32(1)                      // unknown3 (matches iTunes)
        body.appendUInt32(0)                      // unknown4
        body.append(utf16)

        return Chunk(magic: "mhod", header: header, children: [], trailing: body.bytes, hasTotalLen: true)
    }

    /// Build a new track entry by templating an existing mhit.
    static func makeTrack(template: Chunk, id: UInt32, dbid: UInt64,
                          meta: AudioMetadata, ipodPath: String,
                          artworkSize: UInt32? = nil) -> Chunk {
        let mhit = template.deepCopy()
        // The persistent track id (dbid) is stored in more than one place in the
        // (large) mhit header. The iPod keys its library by this id, so every
        // copy of the template's dbid must be replaced or the new track collides
        // with the template and is deduped away. Capture before overwriting.
        let templateDbid = mhit.u64(at: MHIT.songId)

        var mhods: [Chunk] = [makeStringMHOD(type: .title, meta.title)]
        if !meta.artist.isEmpty { mhods.append(makeStringMHOD(type: .artist, meta.artist)) }
        if !meta.album.isEmpty { mhods.append(makeStringMHOD(type: .album, meta.album)) }
        if !meta.genre.isEmpty { mhods.append(makeStringMHOD(type: .genre, meta.genre)) }
        mhods.append(makeStringMHOD(type: .filetype, fileTypeDescription(meta.fileExtension)))
        mhods.append(makeStringMHOD(type: .location, ipodPath))
        mhit.children = mhods

        let now = macTimeNow()
        mhit.setU32(at: MHIT.numMhod, UInt32(mhods.count))
        mhit.setU32(at: MHIT.trackId, id)
        mhit.setU32(at: MHIT.visible, 1)
        mhit.setU32(at: MHIT.dateAdded, now)
        mhit.setU32(at: MHIT.size, meta.fileSize)
        mhit.setU32(at: MHIT.length, meta.durationMS)
        mhit.setU32(at: MHIT.trackNumber, meta.trackNumber)
        mhit.setU32(at: MHIT.trackTotal, meta.trackTotal)
        mhit.setU32(at: MHIT.year, meta.year)
        mhit.setU32(at: MHIT.bitrate, meta.bitrate)
        resetInheritedFields(mhit, fileExtension: meta.fileExtension)
        // Stored as rate << 16 in 32 bits; anything above 65535 Hz would wrap
        // (callers convert hi-res audio to 44.1 kHz first). Fall back to 44.1 kHz
        // if a container omitted its sample rate so the iPod doesn't refuse playback.
        let effectiveRate = meta.sampleRate > 0 ? meta.sampleRate : 44100
        mhit.setU32(at: MHIT.sampleRate32, min(effectiveRate, 65535) << 16)
        mhit.setU32(at: MHIT.sampleRate2, Float(effectiveRate).bitPattern) // must match
        mhit.setU32(at: MHIT.soundCheck, 0) // no sound-check data of our own
        // Total samples the iPod plays — cloning the template's value made songs
        // stop near the end; compute it and disable gapless trimming.
        let samples = UInt64((Double(meta.durationMS) / 1000.0) * Double(effectiveRate))
        mhit.setU64(at: MHIT.sampleCount, samples)
        mhit.setU32(at: MHIT.pregap, 0)
        mhit.setU32(at: MHIT.postgap, 0)
        mhit.setU32(at: MHIT.gaplessData, 0)
        mhit.setU16(at: MHIT.gaplessTrackFlag, 0)
        mhit.setU16(at: MHIT.gaplessAlbumFlag, 0)
        mhit.setU32(at: MHIT.playCount, 0)
        mhit.setU32(at: MHIT.playCount2, 0)
        mhit.setU32(at: MHIT.lastPlayed, 0)
        mhit.setU32(at: MHIT.lastModified, now)
        mhit.setU32(at: MHIT.bookmarkTime, 0)
        if let artSize = artworkSize {
            mhit.setU16(at: MHIT.artworkCount, 1)      // 1 artwork
            mhit.setU16(at: 0x7E, 0xFFFF)              // matches iTunes "has art"
            mhit.setU32(at: MHIT.artworkSize, artSize) // original cover byte size
            mhit.setU8(at: MHIT.hasArtwork, 1)
            // mhii_link is set after the ArtworkDB assigns the image_id; until
            // then it must not point at the template's cover.
            mhit.setU32(at: MHIT.mhiiLink, 0)
        } else {
            mhit.setU16(at: MHIT.artworkCount, 0)
            mhit.setU16(at: 0x7E, 0)
            mhit.setU32(at: MHIT.artworkSize, 0)
            mhit.setU8(at: MHIT.hasArtwork, 0)
            mhit.setU32(at: MHIT.mhiiLink, 0)
        }
        // Replace every copy of the template's dbid (e.g. at 0x70 and 0xA8) with
        // the new unique id. A 64-bit id won't collide coincidentally elsewhere.
        replaceDbid(in: mhit, from: templateDbid, to: dbid)
        return mhit
    }

    /// The template is some other song on the iPod. Clear everything about *that*
    /// song that isn't overwritten above — otherwise a new song can inherit its
    /// rating, start/stop times, podcast/video media type, compilation flag,
    /// play history and so on. Offsets follow libgpod's mhit layout; writes past
    /// a shorter (older) header are ignored by Chunk.
    static func resetInheritedFields(_ mhit: Chunk, fileExtension ext: String) {
        let isMP3 = ext.lowercased() == "mp3"
        mhit.setU32(at: 0x18, fileTypeMarker(ext))  // "MP3 " / "M4A " …
        mhit.setU8(at: 0x1C, 0)                      // type1 (VBR flag)
        mhit.setU8(at: 0x1D, isMP3 ? 1 : 0)          // type2: 1 for MP3
        mhit.setU8(at: 0x1E, 0)                      // compilation
        mhit.setU8(at: 0x1F, 0)                      // rating
        mhit.setU32(at: 0x40, 0)                     // volume adjustment
        mhit.setU32(at: 0x44, 0)                     // start time
        mhit.setU32(at: 0x48, 0)                     // stop time
        mhit.setU32(at: 0x5C, 0)                     // disc number
        mhit.setU32(at: 0x60, 0)                     // disc count
        mhit.setU32(at: 0x64, 0)                     // DRM user id
        mhit.setU8(at: 0x78, 0)                      // checked (0 = checked)
        mhit.setU8(at: 0x79, 0)                      // app rating
        mhit.setU16(at: 0x7A, 0)                     // BPM
        mhit.setU32(at: 0x8C, 0)                     // release date
        mhit.setU32(at: 0x9C, 0)                     // skip count
        mhit.setU32(at: 0xA0, 0)                     // last skipped
        mhit.setU8(at: 0xA5, 0)                      // skip when shuffling
        mhit.setU8(at: 0xA6, 0)                      // remember position
        mhit.setU8(at: 0xA7, 0)                      // podcast flag
        mhit.setU8(at: 0xB0, 0)                      // lyrics flag
        mhit.setU8(at: 0xB1, 0)                      // movie flag
        mhit.setU8(at: 0xB2, 0)                      // played/unplayed mark
        mhit.setU32(at: 0xD0, 1)                     // media type: audio
        mhit.setU32(at: 0xD4, 0)                     // season
        mhit.setU32(at: 0xD8, 0)                     // episode
        mhit.setU32(at: MHIT.mhiiLink, 0)            // artwork link (set later if any)
    }

    /// iTunes stores the file type as four ASCII bytes, read little-endian.
    static func fileTypeMarker(_ ext: String) -> UInt32 {
        let tag: String
        switch ext.lowercased() {
        case "mp3": tag = "MP3 "
        case "m4b": tag = "M4B "
        case "wav": tag = "WAV "
        case "aif", "aiff": tag = "AIFF"
        default: tag = "M4A "
        }
        return tag.utf8.reduce(UInt32(0)) { $0 << 8 | UInt32($1) }
    }

    /// Overwrite every 4-byte-aligned 64-bit occurrence of `from` with `to`.
    static func replaceDbid(in mhit: Chunk, from: UInt64, to: UInt64) {
        guard from != 0 else { mhit.setU64(at: MHIT.songId, to); return }
        var off = 0
        while off + 8 <= mhit.header.count {
            if mhit.u64(at: off) == from { mhit.setU64(at: off, to) }
            off += 4
        }
    }

    /// Build a master-playlist entry (mhip) referencing the new track.
    static func makePlaylistItem(template: Chunk, trackId: UInt32) -> Chunk {
        let mhip = template.deepCopy()
        mhip.setU32(at: 0x10, 0)             // podcastgroupflag = 0
        mhip.setU32(at: MHIP.trackId, trackId)
        mhip.setU32(at: MHIP.timestamp, macTimeNow())
        mhip.setU32(at: 0x20, 0)             // podcastgroupref = 0
        return mhip
    }

    private static func fileTypeDescription(_ ext: String) -> String {
        switch ext.lowercased() {
        case "mp3": return "MPEG audio file"
        case "m4a", "aac", "alac": return "AAC audio file"
        case "m4b": return "AAC audio book file"
        case "wav": return "WAV audio file"
        case "aif", "aiff": return "AIFF audio file"
        default: return "\(ext.uppercased()) audio file"
        }
    }
}
