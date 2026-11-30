import AppKit
import UniformTypeIdentifiers
import MinpodKit

enum DragPasteboard {
    static let trackID = NSPasteboard.PasteboardType("com.minpod.track-id")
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
}

/// What a drop onto Minpod means. Track ids win over file URLs so a drag that
/// started in the song list is never imported back onto the iPod.
enum DropIntent: Equatable {
    case files([URL])
    case tracks([UInt32])

    static func resolve(pasteboard: NSPasteboard, fallbackTrackIDs: [UInt32] = []) -> DropIntent? {
        let ids = DragPasteboard.trackIDs(from: pasteboard)
        if !ids.isEmpty { return .tracks(ids) }
        if !fallbackTrackIDs.isEmpty { return .tracks(fallbackTrackIDs) }
        let urls = DragPasteboard.fileURLs(from: pasteboard)
        if !urls.isEmpty { return .files(urls) }
        return nil
    }
}

final class PromisePayload: NSObject {
    let trackID: UInt32
    let sourceURL: URL
    let fileName: String

    init(trackID: UInt32, sourceURL: URL, fileName: String) {
        self.trackID = trackID
        self.sourceURL = sourceURL
        self.fileName = fileName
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
        let payload = PromisePayload(trackID: track.id, sourceURL: sourceURL, fileName: name)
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

final class TrackPromiseDelegate: NSObject, NSFilePromiseProviderDelegate {
    private let queue: OperationQueue = {
        let q = OperationQueue()
        q.name = "minpod.file-promise"
        q.qualityOfService = .userInitiated
        return q
    }()

    func filePromiseProvider(_ filePromiseProvider: NSFilePromiseProvider, fileNameForType fileType: String) -> String {
        (filePromiseProvider.userInfo as? PromisePayload)?.fileName ?? "Song"
    }

    func filePromiseProvider(_ filePromiseProvider: NSFilePromiseProvider, writePromiseTo url: URL, completionHandler: @escaping (Error?) -> Void) {
        guard let source = (filePromiseProvider.userInfo as? PromisePayload)?.sourceURL else {
            completionHandler(CocoaError(.fileNoSuchFile))
            return
        }
        do {
            let fm = FileManager.default
            if fm.fileExists(atPath: url.path) {
                try fm.removeItem(at: url)
            }
            try fm.copyItem(at: source, to: url)
            completionHandler(nil)
        } catch {
            completionHandler(error)
        }
    }

    func operationQueue(for filePromiseProvider: NSFilePromiseProvider) -> OperationQueue {
        queue
    }
}
