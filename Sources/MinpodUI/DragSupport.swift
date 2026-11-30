import AppKit
import UniformTypeIdentifiers
import MinpodKit

enum DragPasteboard {
    static let trackID = NSPasteboard.PasteboardType("com.minpod.track-id")
    static let localFile = NSPasteboard.PasteboardType("com.minpod.local-file")
    static let filenames = NSPasteboard.PasteboardType("NSFilenamesPboardType")

    static func fileURLs(from pasteboard: NSPasteboard) -> [URL] {
        let options: [NSPasteboard.ReadingOptionKey: Any] = [
            .urlReadingFileURLsOnly: true
        ]
        if let urls = pasteboard.readObjects(forClasses: [NSURL.self], options: options) as? [URL], !urls.isEmpty {
            return urls
        }
        var urls: [URL] = []
        for item in pasteboard.pasteboardItems ?? [] {
            if let raw = item.string(forType: .fileURL), let url = URL(string: raw), url.isFileURL {
                urls.append(url)
            }
        }
        if !urls.isEmpty { return urls }
        if let paths = pasteboard.propertyList(forType: filenames) as? [String] {
            return paths.map { URL(fileURLWithPath: $0) }
        }
        return []
    }

    static func trackIDs(from pasteboard: NSPasteboard) -> [UInt32] {
        (pasteboard.pasteboardItems ?? []).compactMap { item in
            item.string(forType: trackID).flatMap { UInt32($0) }
        }
    }

    static func localFileURLs(from pasteboard: NSPasteboard) -> [URL] {
        (pasteboard.pasteboardItems ?? []).compactMap { item in
            guard let path = item.string(forType: localFile), !path.isEmpty else { return nil }
            return URL(fileURLWithPath: path)
        }
    }
}

/// What a drop onto Minpod means.
/// - `.tracks`: dragged from the connected iPod's song list (track IDs)
/// - `.localFiles`: dragged from Minpod's own Mac Music list (file URLs)
/// - `.files`: dragged from Finder or another external app (file/folder URLs)
enum DropIntent: Equatable {
    case files([URL])
    case localFiles([URL])
    case tracks([UInt32])

    static func resolve(
        pasteboard: NSPasteboard,
        fallbackTrackIDs: [UInt32] = [],
        fallbackLocalURLs: [URL] = []
    ) -> DropIntent? {
        let ids = DragPasteboard.trackIDs(from: pasteboard)
        if !ids.isEmpty { return .tracks(ids) }
        if !fallbackTrackIDs.isEmpty { return .tracks(fallbackTrackIDs) }
        let local = DragPasteboard.localFileURLs(from: pasteboard)
        if !local.isEmpty { return .localFiles(local) }
        if !fallbackLocalURLs.isEmpty { return .localFiles(fallbackLocalURLs) }
        let urls = DragPasteboard.fileURLs(from: pasteboard)
        if !urls.isEmpty { return .files(urls) }
        return nil
    }
}

/// Builds a pasteboard item for dragging songs from Minpod's local Mac Music list:
/// carries `.fileURL` (so Finder/external apps accept it normally) PLUS
/// `DragPasteboard.localFile` so Minpod recognizes the drag's origin and
/// transfers it to an iPod/playlist without duplicating it onto Local Music.
enum LocalFilePasteboardItem {
    static func make(url: URL) -> NSPasteboardItem {
        let item = NSPasteboardItem()
        item.setString(url.absoluteString, forType: .fileURL)
        item.setString(url.path, forType: DragPasteboard.localFile)
        return item
    }
}

final class PromisePayload: NSObject, @unchecked Sendable {
    let trackID: UInt32
    let sourceURL: URL
    let fileName: String
    let title: String

    init(trackID: UInt32, sourceURL: URL, fileName: String, title: String) {
        self.trackID = trackID
        self.sourceURL = sourceURL
        self.fileName = fileName
        self.title = title
    }
}

/// File promise Finder can copy, with the iPod track id added so an in-app drop is not imported again.
final class TrackPromise: NSFilePromiseProvider {
    override init() {
        super.init()
    }

    static func make(track: Track, sourceURL: URL, delegate: TrackPromiseDelegate) -> TrackPromise {
        let promise = TrackPromise()
        let name = TrackExport.fileName(for: track)
        let ext = sourceURL.pathExtension
        let payload = PromisePayload(trackID: track.id, sourceURL: sourceURL, fileName: name, title: track.title)
        promise.fileType = (UTType(filenameExtension: ext) ?? .data).identifier
        promise.delegate = delegate
        promise.userInfo = payload
        return promise
    }

    override func writableTypes(for pasteboard: NSPasteboard) -> [NSPasteboard.PasteboardType] {
        super.writableTypes(for: pasteboard) + [DragPasteboard.trackID]
    }

    override func writingOptions(forType type: NSPasteboard.PasteboardType, pasteboard: NSPasteboard) -> NSPasteboard.WritingOptions {
        if type == DragPasteboard.trackID { return [] }
        return super.writingOptions(forType: type, pasteboard: pasteboard)
    }

    override func pasteboardPropertyList(forType type: NSPasteboard.PasteboardType) -> Any? {
        if type == DragPasteboard.trackID {
            return (userInfo as? PromisePayload).map { String($0.trackID) }
        }
        return super.pasteboardPropertyList(forType: type)
    }
}

final class TrackPromiseDelegate: NSObject, NSFilePromiseProviderDelegate, @unchecked Sendable {
    private let queue: OperationQueue = {
        let q = OperationQueue()
        q.name = "minpod.file-promise"
        q.qualityOfService = .userInitiated
        // One at a time, so two songs with the same name can't both claim "Name (1)".
        q.maxConcurrentOperationCount = 1
        return q
    }()

    private let lock = NSLock()
    private var totalInBatch = 0
    private var completedInBatch = 0
    /// Called on arbitrary threads when Finder resolves dragged file promises.
    var onProgress: (@Sendable (TransferProgress?) -> Void)?

    /// Reset counters when a new drag session starts from the song list.
    func beginBatch(count: Int) {
        lock.lock()
        totalInBatch = max(1, count)
        completedInBatch = 0
        lock.unlock()
    }

    func filePromiseProvider(_ filePromiseProvider: NSFilePromiseProvider, fileNameForType fileType: String) -> String {
        (filePromiseProvider.userInfo as? PromisePayload)?.fileName ?? "Song"
    }

    func filePromiseProvider(_ filePromiseProvider: NSFilePromiseProvider, writePromiseTo url: URL, completionHandler: @escaping (Error?) -> Void) {
        guard let payload = filePromiseProvider.userInfo as? PromisePayload else {
            completionHandler(CocoaError(.fileNoSuchFile))
            return
        }
        let source = payload.sourceURL
        let title = payload.title

        lock.lock()
        let total = max(totalInBatch, completedInBatch + 1)
        let index = completedInBatch
        let callback = onProgress
        lock.unlock()

        callback?(TransferProgress(
            phase: .exporting,
            completed: index,
            total: total,
            currentItem: title,
            fraction: Double(index) / Double(total)
        ))

        do {
            // Never replace a file that's already there (one of the user's, or
            // another song with the same name): pick "Name (1).mp3" instead.
            let dest = Self.freeURL(for: url)
            try LocalLibrary.copyItemWithProgress(from: source, to: dest) { fileFrac in
                callback?(TransferProgress(
                    phase: .exporting,
                    completed: index,
                    total: total,
                    currentItem: title,
                    fraction: (Double(index) + fileFrac) / Double(total)
                ))
            }
            lock.lock()
            completedInBatch += 1
            let doneCount = completedInBatch
            let batchTotal = totalInBatch
            if doneCount >= batchTotal {
                totalInBatch = 0
                completedInBatch = 0
            }
            lock.unlock()

            if doneCount >= batchTotal {
                callback?(nil)
            }
            completionHandler(nil)
        } catch {
            lock.lock()
            totalInBatch = 0
            completedInBatch = 0
            lock.unlock()
            callback?(nil)
            completionHandler(error)
        }
    }

    /// `url`, or "Name (1).ext", "Name (2).ext"… — the first that doesn't exist.
    static func freeURL(for url: URL) -> URL {
        LocalLibrary.uniqueDestination(forFileName: url.lastPathComponent, in: url.deletingLastPathComponent())
    }

    func operationQueue(for filePromiseProvider: NSFilePromiseProvider) -> OperationQueue {
        queue
    }
}
