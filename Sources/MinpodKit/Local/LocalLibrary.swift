import Foundation
import CryptoKit

/// Scans and manages the user's local Mac Music folder (`~/Music` by default)
/// so Minpod works as a standalone music player without an iPod connected and
/// lets the user drag songs directly between their Mac and their iPod.
public enum LocalLibrary {
    /// Local track IDs start at 2^31 so they never collide with iPod `mhit` IDs.
    public static let idBase: UInt32 = 0x8000_0000

    public static func isLocalTrackID(_ id: UInt32) -> Bool {
        id >= idBase
    }

    /// Default music directory on macOS (`~/Music`).
    public static var defaultMusicFolder: URL {
        FileManager.default.urls(for: .musicDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Music")
    }

    /// All audio extensions recognized in the local Music folder (playable or convertible).
    public static var supportedExtensions: Set<String> {
        AudioMetadata.supportedExtensions.union(AudioConverter.convertibleExtensions)
    }

    /// Result of scanning a local folder: display tracks + their exact on-disk URLs.
    public struct ScanResult: Sendable {
        public var tracks: [Track]
        public var fileURLs: [UInt32: URL]

        public init(tracks: [Track] = [], fileURLs: [UInt32: URL] = [:]) {
            self.tracks = tracks
            self.fileURLs = fileURLs
        }
    }

    /// Cached metadata entry keyed by POSIX path, invalidated when mtime or size changes.
    private struct CacheEntry: Codable, Sendable {
        var mtime: TimeInterval
        var fileSize: Int64
        var title: String
        var artist: String
        var album: String
        var genre: String
        var durationMS: UInt32
        var trackNumber: UInt32
        var year: UInt32
    }

    private static var cacheFileURL: URL? {
        guard let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first else {
            return nil
        }
        return caches
            .appendingPathComponent("Minpod", isDirectory: true)
            .appendingPathComponent("local-library-cache.json")
    }

    /// Recursively discover audio files inside `folder`, skipping hidden items
    /// and macOS package bundles (such as `.musiclibrary` or `.band` files).
    public static func discoverAudioFiles(in folder: URL) -> [URL] {
        let fm = FileManager.default
        var isDir: ObjCBool = false
        guard fm.fileExists(atPath: folder.path, isDirectory: &isDir), isDir.boolValue else {
            return []
        }
        let exts = supportedExtensions
        guard let enumerator = fm.enumerator(
            at: folder,
            includingPropertiesForKeys: [.isRegularFileKey, .contentModificationDateKey, .fileSizeKey],
            options: [.skipsHiddenFiles, .skipsPackageDescendants]
        ) else {
            return []
        }

        var files: [URL] = []
        while let url = enumerator.nextObject() as? URL {
            let ext = url.pathExtension.lowercased()
            guard exts.contains(ext) else { continue }
            if let values = try? url.resourceValues(forKeys: [.isRegularFileKey]),
               values.isRegularFile == true {
                files.append(url)
            }
        }
        files.sort {
            $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending
        }
        return files
    }

    /// Scan `folder` for audio files, reusing cached metadata for unchanged files
    /// and reading uncached files concurrently with bounded parallelism.
    public static func scan(
        folder: URL,
        useCache: Bool = true,
        onProgress: (@Sendable (TransferProgress) -> Void)? = nil
    ) async -> ScanResult {
        let files = discoverAudioFiles(in: folder)
        guard !files.isEmpty else { return ScanResult() }

        var cache: [String: CacheEntry] = useCache ? loadCache() : [:]
        var toRead: [(index: Int, url: URL, mtime: TimeInterval, size: Int64)] = []
        var entries: [CacheEntry?] = Array(repeating: nil, count: files.count)

        for (idx, url) in files.enumerated() {
            let vals = try? url.resourceValues(forKeys: [.contentModificationDateKey, .fileSizeKey])
            let mtime = vals?.contentModificationDate?.timeIntervalSince1970 ?? 0
            let size = Int64(vals?.fileSize ?? 0)
            if let hit = cache[url.path], abs(hit.mtime - mtime) < 1.0, hit.fileSize == size {
                entries[idx] = hit
            } else {
                toRead.append((idx, url, mtime, size))
            }
        }

        if !toRead.isEmpty {
            let totalToRead = toRead.count
            onProgress?(TransferProgress(
                phase: .scanning,
                completed: 0,
                total: totalToRead,
                currentItem: toRead[0].url.lastPathComponent,
                fraction: 0
            ))

            let maxConcurrency = 8
            var completed = 0
            var nextIdx = 0

            await withTaskGroup(of: (Int, String, CacheEntry).self) { group in
                func enqueueNext() {
                    guard nextIdx < toRead.count else { return }
                    let item = toRead[nextIdx]
                    nextIdx += 1
                    group.addTask {
                        let meta = await AudioMetadata.read(url: item.url)
                        let entry = CacheEntry(
                            mtime: item.mtime,
                            fileSize: item.size,
                            title: meta.title,
                            artist: meta.artist,
                            album: meta.album,
                            genre: meta.genre,
                            durationMS: meta.durationMS,
                            trackNumber: meta.trackNumber,
                            year: meta.year
                        )
                        return (item.index, item.url.path, entry)
                    }
                }

                for _ in 0..<min(maxConcurrency, toRead.count) { enqueueNext() }

                for await (idx, path, entry) in group {
                    if Task.isCancelled { break }
                    entries[idx] = entry
                    cache[path] = entry
                    completed += 1
                    if completed == totalToRead || completed % 4 == 0 {
                        let name = URL(fileURLWithPath: path).lastPathComponent
                        onProgress?(TransferProgress(
                            phase: .scanning,
                            completed: completed,
                            total: totalToRead,
                            currentItem: name,
                            fraction: Double(completed) / Double(totalToRead)
                        ))
                    }
                    enqueueNext()
                }
            }

            if useCache && !Task.isCancelled {
                // Keep cache tidy by dropping entries that are no longer on disk.
                let livePaths = Set(files.map(\.path))
                if cache.count > livePaths.count + 200 {
                    cache = cache.filter { livePaths.contains($0.key) || FileManager.default.fileExists(atPath: $0.key) }
                }
                saveCache(cache)
            }
        }

        var tracks: [Track] = []
        var fileURLs: [UInt32: URL] = [:]
        tracks.reserveCapacity(files.count)
        fileURLs.reserveCapacity(files.count)

        for (idx, url) in files.enumerated() {
            let id = idBase &+ UInt32(idx)
            let e = entries[idx]
            let title = (e?.title.isEmpty == false) ? e!.title : url.deletingPathExtension().lastPathComponent
            let track = Track(
                id: id,
                dbid: stableDBID(forPath: url.path),
                title: title,
                artist: e?.artist ?? "",
                album: e?.album ?? "",
                genre: e?.genre ?? "",
                lengthMS: e?.durationMS ?? 0,
                sizeBytes: UInt32(clamping: e?.fileSize ?? 0),
                trackNumber: e?.trackNumber ?? 0,
                year: e?.year ?? 0,
                ipodPath: url.path,
                rating: 0,
                playCount: 0
            )
            tracks.append(track)
            fileURLs[id] = url
        }

        return ScanResult(tracks: tracks, fileURLs: fileURLs)
    }

    /// Copy audio files (or folders containing audio files) into `destinationFolder`.
    /// Never overwrites existing files; skips files already inside `destinationFolder`.
    @discardableResult
    public static func copyFiles(
        _ urls: [URL],
        into destinationFolder: URL,
        onProgress: (@Sendable (TransferProgress) -> Void)? = nil
    ) throws -> Int {
        let fm = FileManager.default
        try fm.createDirectory(at: destinationFolder, withIntermediateDirectories: true)
        let destPrefix = destinationFolder.standardizedFileURL.path + "/"
        let expanded = SyncEngine.expandToAudioFiles(urls).filter {
            !$0.standardizedFileURL.path.hasPrefix(destPrefix)
        }
        guard !expanded.isEmpty else { return 0 }

        var copied = 0
        let total = expanded.count
        for (index, src) in expanded.enumerated() {
            let name = src.lastPathComponent
            onProgress?(TransferProgress(
                phase: .copying,
                completed: index,
                total: total,
                currentItem: name,
                fraction: Double(index) / Double(total)
            ))
            let dest = uniqueDestination(forFileName: name, in: destinationFolder)
            try copyItemWithProgress(from: src, to: dest) { fileFraction in
                let overall = (Double(index) + fileFraction) / Double(total)
                onProgress?(TransferProgress(
                    phase: .copying,
                    completed: index,
                    total: total,
                    currentItem: name,
                    fraction: overall
                ))
            }
            copied += 1
        }
        onProgress?(TransferProgress(
            phase: .copying,
            completed: total,
            total: total,
            currentItem: "",
            fraction: 1.0
        ))
        return copied
    }

    /// Returns `dir/fileName`, or `dir/Name (1).ext`, `dir/Name (2).ext`, … — never overwriting.
    public static func uniqueDestination(forFileName fileName: String, in dir: URL) -> URL {
        let fm = FileManager.default
        var candidate = dir.appendingPathComponent(fileName)
        guard fm.fileExists(atPath: candidate.path) else { return candidate }
        let stem = (fileName as NSString).deletingPathExtension
        let ext = (fileName as NSString).pathExtension
        var i = 1
        while true {
            let next = ext.isEmpty ? "\(stem) (\(i))" : "\(stem) (\(i)).\(ext)"
            candidate = dir.appendingPathComponent(next)
            if !fm.fileExists(atPath: candidate.path) { return candidate }
            i += 1
        }
    }

    /// Copies a file in chunks so large files report smooth byte-level progress,
    /// removing any partial destination file on failure.
    public static func copyItemWithProgress(
        from src: URL,
        to dst: URL,
        onFraction: (@Sendable (Double) -> Void)? = nil
    ) throws {
        let fm = FileManager.default
        let totalBytes = (try? fm.attributesOfItem(atPath: src.path)[.size] as? Int64) ?? 0
        // Small files (< 1 MB) copy fast in one system call.
        if totalBytes < 1_048_576 || onFraction == nil {
            try fm.copyItem(at: src, to: dst)
            onFraction?(1.0)
            return
        }

        let reader = try FileHandle(forReadingFrom: src)
        defer { try? reader.close() }
        guard fm.createFile(atPath: dst.path, contents: nil) else {
            throw CocoaError(.fileWriteUnknown)
        }
        do {
            let writer = try FileHandle(forWritingTo: dst)
            defer { try? writer.close() }
            let chunkSize = 512 * 1024 // 512 KB
            var written: Int64 = 0
            while true {
                let data = try reader.read(upToCount: chunkSize) ?? Data()
                if data.isEmpty { break }
                try writer.write(contentsOf: data)
                written += Int64(data.count)
                onFraction?(min(1.0, Double(written) / Double(totalBytes)))
            }
        } catch {
            try? fm.removeItem(at: dst)
            throw error
        }
        // Preserve original modification date where possible.
        if let attrs = try? fm.attributesOfItem(atPath: src.path),
           let mdate = attrs[.modificationDate] as? Date {
            try? fm.setAttributes([.modificationDate: mdate], ofItemAtPath: dst.path)
        }
    }

    private static func stableDBID(forPath path: String) -> UInt64 {
        let digest = SHA256.hash(data: Data(path.utf8))
        var value: UInt64 = 0
        for (i, byte) in digest.prefix(8).enumerated() {
            value |= UInt64(byte) << (8 * UInt64(i))
        }
        return value == 0 ? 1 : value
    }

    private static func loadCache() -> [String: CacheEntry] {
        guard let url = cacheFileURL,
              let data = try? Data(contentsOf: url),
              let decoded = try? JSONDecoder().decode([String: CacheEntry].self, from: data) else {
            return [:]
        }
        return decoded
    }

    private static func saveCache(_ cache: [String: CacheEntry]) {
        guard let url = cacheFileURL else { return }
        let dir = url.deletingLastPathComponent()
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        if let data = try? JSONEncoder().encode(cache) {
            try? data.write(to: url, options: .atomic)
        }
    }
}
