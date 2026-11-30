import Foundation

/// Finder-facing file names for songs copied off an iPod.
public enum TrackExport {
    public static func fileName(for track: Track) -> String {
        let stemSource = track.artist.isEmpty ? track.title : "\(track.artist) - \(track.title)"
        let stem = sanitize(stemSource)
        let ext = pathExtension(ofIPodPath: track.ipodPath)
        return ext.isEmpty ? stem : "\(stem).\(ext)"
    }

    public static func sanitize(_ s: String) -> String {
        let cleaned = s.components(separatedBy: CharacterSet(charactersIn: "/:\\?%*|\"<>")).joined(separator: "_")
        let trimmed = cleaned.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? "Untitled" : String(trimmed.prefix(180))
    }

    public static func pathExtension(ofIPodPath path: String) -> String {
        let leaf = path.split(separator: ":").last.map(String.init) ?? path
        return (leaf as NSString).pathExtension
    }
}

/// Bottom-of-window lines, in the style of the iTunes status bar.
public enum LibrarySummary {
    public static func libraryLine(tracks: [Track]) -> String {
        if tracks.isEmpty { return "0 songs" }
        let count = tracks.count
        let ms = tracks.reduce(0) { $0 + Int($1.lengthMS) }
        let bytes = tracks.reduce(Int64(0)) { $0 + Int64($1.sizeBytes) }
        return "\(countPhrase(count, "song", "songs")), \(durationPhrase(milliseconds: ms)), \(bytePhrase(bytes))"
    }

    public static func selectionLine(selected: [Track], total: Int) -> String {
        let n = selected.count
        let ms = selected.reduce(0) { $0 + Int($1.lengthMS) }
        let bytes = selected.reduce(Int64(0)) { $0 + Int64($1.sizeBytes) }
        return "\(grouped(n)) of \(grouped(total)) selected, \(durationPhrase(milliseconds: ms)), \(bytePhrase(bytes))"
    }

    public static func countPhrase(_ n: Int, _ singular: String, _ plural: String) -> String {
        "\(grouped(n)) \(n == 1 ? singular : plural)"
    }

    public static func durationPhrase(milliseconds: Int) -> String {
        let seconds = max(0, milliseconds) / 1000
        if seconds < 60 {
            return countPhrase(seconds, "second", "seconds")
        }
        let minutes = Double(seconds) / 60
        if minutes < 60 {
            return countPhrase(Int(minutes.rounded()), "minute", "minutes")
        }
        let hours = Double(seconds) / 3600
        if hours < 24 {
            let text = hours >= 10 ? String(format: "%.0f", hours) : String(format: "%.1f", hours)
            return "\(text) hours"
        }
        let days = hours / 24
        let text = days >= 10 ? String(format: "%.0f", days) : String(format: "%.1f", days)
        return "\(text) days"
    }

    public static func bytePhrase(_ bytes: Int64) -> String {
        let b = Double(max(0, bytes))
        if b < 1000 { return "\(Int(b)) bytes" }
        if b < 1_000_000 {
            let kb = b / 1000
            return String(format: kb >= 10 ? "%.0f KB" : "%.1f KB", kb)
        }
        if b < 1_000_000_000 {
            let mb = b / 1_000_000
            return String(format: mb >= 100 ? "%.0f MB" : "%.1f MB", mb)
        }
        let gb = b / 1_000_000_000
        return String(format: gb >= 10 ? "%.1f GB" : "%.2f GB", gb)
    }

    public static func grouped(_ n: Int) -> String {
        let f = NumberFormatter()
        f.numberStyle = .decimal
        f.groupingSeparator = ","
        return f.string(from: NSNumber(value: n)) ?? "\(n)"
    }
}

/// Column sort for the song list. A nil key keeps library or playlist order.
public enum SongSort {
    public static func apply(_ tracks: [Track], key: String?, ascending: Bool) -> [Track] {
        guard let key else { return tracks }
        return tracks.enumerated().sorted { a, b in
            let cmp = compare(a.element, b.element, key: key)
            if cmp == .orderedSame { return a.offset < b.offset }
            let less = cmp == .orderedAscending
            return ascending ? less : !less
        }.map(\.element)
    }

    static func compare(_ a: Track, _ b: Track, key: String) -> ComparisonResult {
        switch key {
        case "time": return number(Int(a.lengthMS), Int(b.lengthMS))
        case "rating": return number(a.rating, b.rating)
        case "plays": return number(Int(a.playCount), Int(b.playCount))
        case "artist": return a.artist.localizedStandardCompare(b.artist)
        case "album": return a.album.localizedStandardCompare(b.album)
        case "genre": return a.genre.localizedStandardCompare(b.genre)
        default: return a.title.localizedStandardCompare(b.title)
        }
    }

    private static func number(_ a: Int, _ b: Int) -> ComparisonResult {
        if a < b { return .orderedAscending }
        if a > b { return .orderedDescending }
        return .orderedSame
    }
}
