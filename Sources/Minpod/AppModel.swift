import SwiftUI
import AppKit
import AVFoundation
import UniformTypeIdentifiers
import MinpodKit
import MinpodUI

@MainActor
final class AppModel: ObservableObject {
    @Published var device: IPodDevice?
    /// Non-nil when a click-wheel iPod is plugged in over USB but not mounted in Disk Mode.
    @Published var unmountedUSBIPod: USBIPodInfo?
    @Published var tracks: [Track] = [] { didSet { libraryVersion &+= 1 } }
    @Published var localTracks: [Track] = [] { didSet { libraryVersion &+= 1 } }
    @Published var localMusicFolder: URL
    /// Bumped whenever iPod songs, playlists, or local Mac songs change, so views can cache work.
    private(set) var libraryVersion = 0
    @Published var isBusy = false
    @Published var isScanningLocal = false
    /// Live determinate progress for copying, converting, exporting, re-encoding, or scanning.
    @Published var transferProgress: TransferProgress?
    @Published var capacity: String = ""
    @Published var fractionUsed: Double = 0
    @Published var volumeTotal: Int64 = 0
    @Published var volumeFree: Int64 = 0
    @Published var playlists: [ITunesDB.PlaylistInfo] = [] { didSet { libraryVersion &+= 1 } }
    /// The status-bar message. Results clear themselves after a few seconds so
    /// the song count / selection summary comes back.
    @Published var notice: String = "" {
        didSet { scheduleNoticeClear() }
    }
    private var noticeClear: Task<Void, Never>?
    @Published var nowPlaying: UInt32?
    @Published var isPlaying = false
    @Published var playhead: TimeInterval = 0
    @Published var playDuration: TimeInterval = 0
    @Published var playbackVolume: Double = UserDefaults.standard.object(forKey: AppModel.volumeKey) as? Double ?? 0.8
    static let volumeKey = "playbackVolume"
    static let localFolderKey = "localMusicFolderPath"
    @Published var shuffle = false
    /// 0 = off, 1 = repeat all, 2 = repeat one.
    @Published var repeatMode = 0

    private let detector = IPodDetector()
    private var localFileURLs: [UInt32: URL] = [:]
    private var localScanTask: Task<Void, Never>?
    private var diskModeCheckTask: Task<Void, Never>?
    private var isEjecting = false

    private var audio: AVAudioPlayer?
    private let playbackBridge = PlaybackBridge()
    private var ticker: Timer?
    private var playQueue: [UInt32] = []
    /// The queue in list order, so turning shuffle off restores it.
    private var baseQueue: [UInt32] = []
    private var playIndex = 0
    /// Bumped for every song loaded; a "finished" callback from an older one is ignored.
    private var playerGeneration = 0

    init() {
        if let savedPath = UserDefaults.standard.string(forKey: Self.localFolderKey),
           FileManager.default.fileExists(atPath: savedPath) {
            localMusicFolder = URL(fileURLWithPath: savedPath)
        } else {
            localMusicFolder = LocalLibrary.defaultMusicFolder
        }
        playbackBridge.owner = self
        detector.onChange = { [weak self] devices in
            Task { @MainActor in self?.handleDevices(devices) }
        }
        detector.onUSBChange = { [weak self] usbDevices in
            Task { @MainActor in self?.handleUSBDevices(usbDevices) }
        }
        detector.start()
        handleDevices(detector.currentDevices())
        handleUSBDevices(detector.connectedUSBIPods())
        loadLocalLibrary()
    }

    var localFolderDisplayName: String {
        let name = localMusicFolder.lastPathComponent
        return name.isEmpty ? "Music" : name
    }

    /// Manually re-scan mounted volumes and USB iPods (e.g. after enabling Disk Mode).
    func recheckDevices() {
        handleDevices(detector.currentDevices())
        handleUSBDevices(detector.connectedUSBIPods())
    }

    private func scheduleNoticeClear() {
        noticeClear?.cancel()
        let shown = notice
        guard !shown.isEmpty else { return }
        // "Safe to unplug" stays until something else happens.
        if shown.hasPrefix("Ejected") { return }
        let failed = shown.localizedCaseInsensitiveContains("fail") || shown.hasPrefix("Can't")
        noticeClear = Task { [weak self] in
            try? await Task.sleep(nanoseconds: (failed ? 15 : 6) * 1_000_000_000)
            guard !Task.isCancelled, let self else { return }
            // Progress messages ("Adding…") stay until the work finishes.
            if self.notice == shown, !self.isBusy { self.notice = "" }
        }
    }

    /// Writes run one at a time. Say so instead of silently ignoring a request.
    private func refuseIfBusy() -> Bool {
        guard isBusy else { return false }
        let progress = notice
        notice = "Minpod is still working on the last change — try again in a moment"
        let refusal = notice
        // Then put the progress message ("Adding…") back.
        Task { [weak self] in
            try? await Task.sleep(nanoseconds: 3_000_000_000)
            guard let self, self.isBusy, self.notice == refusal else { return }
            self.notice = progress
        }
        return true
    }

    private func handleDevices(_ devices: [IPodDevice]) {
        let previous = device
        // Stay with the iPod we have while it's still mounted; plugging in a
        // second one must not switch underneath a write or playback.
        device = devices.first { $0.mountPoint == previous?.mountPoint } ?? devices.first
        if let dev = device {
            diskModeCheckTask?.cancel()
            diskModeCheckTask = nil
            unmountedUSBIPod = nil
            if previous?.mountPoint != dev.mountPoint {
                // Only stop playback if an old iPod track was playing; keep local Mac playback going!
                if let playing = nowPlaying, !LocalLibrary.isLocalTrackID(playing) {
                    stopPlayback()
                }
                isBusy = false
                transferProgress = nil
                notice = ""
                loadLibrary()
            }
            updateCapacity()
        } else {
            if let playing = nowPlaying, !LocalLibrary.isLocalTrackID(playing) {
                stopPlayback()
            }
            tracks = []
            playlists = []
            if !isEjecting {
                isBusy = false
                transferProgress = nil
                // After our own eject, keep "safe to unplug" on screen.
                if previous != nil { notice = "" }
            }
            capacity = ""
            fractionUsed = 0
            volumeTotal = 0
            volumeFree = 0
            // Re-evaluate whether a USB iPod is still plugged in without Disk Mode.
            handleUSBDevices(detector.connectedUSBIPods())
        }
    }

    private func handleUSBDevices(_ usbIPods: [USBIPodInfo]) {
        // If a mounted iPod is already visible, Disk Mode is working fine.
        if device != nil || usbIPods.isEmpty {
            diskModeCheckTask?.cancel()
            diskModeCheckTask = nil
            unmountedUSBIPod = nil
            return
        }
        // An iPod is connected over USB, not mounted yet. Give macOS ~2.5s to
        // finish mounting in case Disk Mode IS enabled; if still unmounted,
        // tell the user how to turn on Disk Mode.
        if unmountedUSBIPod != nil {
            unmountedUSBIPod = usbIPods.first
            return
        }
        diskModeCheckTask?.cancel()
        let candidate = usbIPods.first
        diskModeCheckTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 2_500_000_000)
            guard !Task.isCancelled, let self else { return }
            let mounted = self.detector.currentDevices()
            if !mounted.isEmpty {
                self.handleDevices(mounted)
                return
            }
            let stillOnUSB = self.detector.connectedUSBIPods()
            if self.device == nil, let found = stillOnUSB.first ?? candidate, !stillOnUSB.isEmpty {
                self.unmountedUSBIPod = found
            }
        }
    }

    func updateCapacity() {
        guard let dev = device,
              let vals = try? dev.mountPoint.resourceValues(forKeys: [.volumeAvailableCapacityKey, .volumeTotalCapacityKey]),
              let free = vals.volumeAvailableCapacity, let total = vals.volumeTotalCapacity, total > 0 else {
            capacity = ""; fractionUsed = 0; volumeTotal = 0; volumeFree = 0; return
        }
        let used = total - free
        fractionUsed = Double(used) / Double(total)
        volumeTotal = Int64(total)
        volumeFree = Int64(free)
        let f = ByteCountFormatter()
        f.countStyle = .file
        capacity = "\(f.string(fromByteCount: Int64(free))) free of \(f.string(fromByteCount: Int64(total)))"
    }

    func fileURL(for track: Track) -> URL? {
        if LocalLibrary.isLocalTrackID(track.id) {
            return localFileURLs[track.id]
        }
        return device?.fileURL(forIPodPath: track.ipodPath)
    }

    func track(forID id: UInt32) -> Track? {
        if LocalLibrary.isLocalTrackID(id) {
            return localTracks.first { $0.id == id }
        }
        return tracks.first { $0.id == id }
    }

    private func progressReporter(onlyWhenIdle: Bool = false) -> @Sendable (TransferProgress) -> Void {
        { [weak self] progress in
            Task { @MainActor in
                guard let self else { return }
                if onlyWhenIdle && self.isBusy { return }
                self.transferProgress = progress
            }
        }
    }

    // MARK: Local Mac Music Library

    func loadLocalLibrary() {
        localScanTask?.cancel()
        let folder = localMusicFolder
        let report = progressReporter(onlyWhenIdle: true)
        isScanningLocal = true
        localScanTask = Task.detached(priority: .userInitiated) { [weak self] in
            let result = await LocalLibrary.scan(folder: folder, onProgress: report)
            guard !Task.isCancelled else { return }
            await MainActor.run { [weak self] in
                guard let self, self.localMusicFolder == folder else { return }
                self.localFileURLs = result.fileURLs
                self.localTracks = result.tracks
                self.isScanningLocal = false
                if !self.isBusy, self.transferProgress?.phase == .scanning {
                    self.transferProgress = nil
                }
            }
        }
    }

    func chooseLocalMusicFolder() {
        let panel = NSOpenPanel()
        panel.title = "Choose Music Folder"
        panel.prompt = "Choose"
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        panel.directoryURL = localMusicFolder
        guard panel.runModal() == .OK, let dir = panel.url else { return }
        localMusicFolder = dir
        UserDefaults.standard.set(dir.path, forKey: Self.localFolderKey)
        loadLocalLibrary()
    }

    func revealLocalMusicFolder() {
        NSWorkspace.shared.activateFileViewerSelecting([localMusicFolder])
    }

    func revealInFinder(track: Track) {
        guard let url = fileURL(for: track), FileManager.default.fileExists(atPath: url.path) else { return }
        NSWorkspace.shared.activateFileViewerSelecting([url])
    }

    /// Copy external Finder files/folders into the Mac's Music folder with live progress.
    func importToLocalMusic(urls: [URL]) {
        if refuseIfBusy() { return }
        for url in urls { _ = url.startAccessingSecurityScopedResource() }
        let fm = FileManager.default
        let candidates = urls.filter { url in
            var isDir: ObjCBool = false
            guard fm.fileExists(atPath: url.path, isDirectory: &isDir) else { return false }
            if isDir.boolValue { return true }
            return LocalLibrary.supportedExtensions.contains(url.pathExtension.lowercased())
        }
        guard !candidates.isEmpty else {
            for url in urls { url.stopAccessingSecurityScopedResource() }
            notice = "No audio files or folders in drop"
            return
        }
        let destFolder = localMusicFolder
        let report = progressReporter()
        isBusy = true
        transferProgress = TransferProgress(phase: .copying, completed: 0, total: candidates.count, currentItem: "", fraction: 0)
        Task.detached(priority: .userInitiated) { [weak self] in
            defer { for url in urls { url.stopAccessingSecurityScopedResource() } }
            do {
                let n = try LocalLibrary.copyFiles(candidates, into: destFolder, onProgress: report)
                await MainActor.run { [weak self] in
                    guard let self else { return }
                    self.isBusy = false
                    self.transferProgress = nil
                    self.notice = n > 0
                        ? "Copied \(n) song\(n == 1 ? "" : "s") to \(self.localFolderDisplayName)"
                        : "Already in \(self.localFolderDisplayName)"
                    if n > 0 { self.loadLocalLibrary() }
                }
            } catch {
                await MainActor.run { [weak self] in
                    guard let self else { return }
                    self.isBusy = false
                    self.transferProgress = nil
                    self.notice = "Copy failed: \(error.localizedDescription)"
                }
            }
        }
    }

    /// Copy songs off the iPod directly into the Mac's Music folder (bi-directional sync!).
    func exportTracksToLocalMusic(ids: [UInt32]) {
        guard let dev = device, !ids.isEmpty else { return }
        if refuseIfBusy() { return }
        let idSet = Set(ids)
        let destFolder = localMusicFolder
        let report = progressReporter()
        isBusy = true
        transferProgress = TransferProgress(phase: .exporting, completed: 0, total: idSet.count, currentItem: "", fraction: 0)
        Task.detached(priority: .userInitiated) { [weak self] in
            do {
                let n = try SyncEngine(device: dev).export(trackIds: idSet, to: destFolder, onProgress: report)
                await MainActor.run { [weak self] in
                    guard let self else { return }
                    self.isBusy = false
                    self.transferProgress = nil
                    self.notice = "Copied \(n) song\(n == 1 ? "" : "s") from \(dev.displayName) to \(self.localFolderDisplayName)"
                    if n > 0 { self.loadLocalLibrary() }
                }
            } catch {
                await MainActor.run { [weak self] in
                    guard let self else { return }
                    self.isBusy = false
                    self.transferProgress = nil
                    self.notice = "Copy to Mac failed: \(error.localizedDescription)"
                }
            }
        }
    }

    /// Called by `TrackPromiseDelegate` when Finder resolves a drag-out from the iPod.
    func updateExternalDragProgress(_ progress: TransferProgress?) {
        guard !isBusy else { return }
        transferProgress = progress
    }

    // MARK: iPod Operations

    /// File ▸ Add to Library…: pick songs or folders and copy them onto the
    /// active library (iPod or current playlist if on iPod, else local Music folder).
    func chooseAndAddFiles(for source: SourceItem) {
        if refuseIfBusy() { return }
        let panel = NSOpenPanel()
        panel.title = source == .localMusic ? "Add to \(localFolderDisplayName)" : "Add to \(device?.displayName ?? "iPod")"
        panel.prompt = "Choose"
        panel.canChooseFiles = true
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = true
        guard panel.runModal() == .OK else { return }
        switch source {
        case .localMusic:
            importToLocalMusic(urls: panel.urls)
        case .library:
            handleDrop(urls: panel.urls, playlistID: nil)
        case .playlist(let id):
            handleDrop(urls: panel.urls, playlistID: id)
        }
    }

    /// Dropped files (from Finder OR from Minpod's Local Music view) are copied
    /// onto the iPod. A playlist id also adds the songs — including any already
    /// on the iPod — to that playlist in a single atomic database write.
    func handleDrop(urls: [URL], playlistID: UInt64? = nil) {
        guard let dev = device else { return }
        if refuseIfBusy() { return }
        for url in urls { _ = url.startAccessingSecurityScopedResource() }
        let fm = FileManager.default
        let candidates = urls.filter { url in
            var isDir: ObjCBool = false
            guard fm.fileExists(atPath: url.path, isDirectory: &isDir) else { return false }
            if isDir.boolValue { return true }
            let ext = url.pathExtension.lowercased()
            return AudioMetadata.supportedExtensions.contains(ext) || AudioConverter.convertibleExtensions.contains(ext)
        }
        guard !candidates.isEmpty else {
            for url in urls { url.stopAccessingSecurityScopedResource() }
            notice = "No audio files or folders in drop"
            return
        }
        let report = progressReporter()
        isBusy = true
        notice = "Copying to \(dev.displayName)…"
        transferProgress = TransferProgress(phase: .copying, completed: 0, total: candidates.count, currentItem: "", fraction: 0)
        let playlistName = playlistID.flatMap { id in playlists.first { $0.id == id }?.name }
        Task.detached(priority: .userInitiated) { [weak self] in
            defer { for url in urls { url.stopAccessingSecurityScopedResource() } }
            do {
                let engine = SyncEngine(device: dev)
                let result = try await engine.add(files: candidates, toPlaylist: playlistID, onProgress: report)
                let n = result.added.count
                let plCount = result.addedToPlaylistCount
                var msg: String
                if n > 0 {
                    msg = "Added \(n) song\(n == 1 ? "" : "s")"
                    if let playlistName, plCount > 0 { msg += " to \(playlistName)" }
                    msg += " — click Eject, then they appear on the iPod"
                } else if let playlistName, plCount > 0 {
                    msg = "Added \(plCount) existing song\(plCount == 1 ? "" : "s") to \(playlistName) — click Eject to update the iPod"
                } else {
                    msg = "Already on \(dev.displayName)"
                }
                let nonDupSkipped = result.skipped.filter { $0.1 != "already on iPod" }
                if !nonDupSkipped.isEmpty {
                    msg += " · skipped \(nonDupSkipped.count)"
                } else if n > 0, result.skipped.count > 0 {
                    msg += " · \(result.skipped.count) already on iPod"
                }
                await MainActor.run { [weak self] in
                    guard let self, self.device?.mountPoint == dev.mountPoint else { return }
                    self.transferProgress = nil
                    self.loadLibrary(finalNotice: msg)
                }
            } catch {
                await MainActor.run { [weak self] in
                    guard let self else { return }
                    self.transferProgress = nil
                    self.notice = "Sync failed: \(error.localizedDescription)"
                    self.isBusy = false
                }
            }
        }
    }

    /// Create a brand-new playlist on the iPod and immediately copy local files into it.
    func createPlaylist(name: String, withFiles urls: [URL]) {
        let trimmed = name.trimmingCharacters(in: .whitespaces)
        guard let dev = device, !trimmed.isEmpty, !urls.isEmpty else { return }
        if refuseIfBusy() { return }
        let report = progressReporter()
        isBusy = true
        notice = "Creating playlist \(trimmed)…"
        transferProgress = TransferProgress(phase: .copying, completed: 0, total: urls.count, currentItem: "", fraction: 0)
        Task.detached(priority: .userInitiated) { [weak self] in
            do {
                let engine = SyncEngine(device: dev)
                let pid = try engine.createPlaylist(name: trimmed)
                let result = try await engine.add(files: urls, toPlaylist: pid, onProgress: report)
                let totalInPL = result.addedToPlaylistCount
                let msg = "Created \(trimmed) with \(totalInPL) song\(totalInPL == 1 ? "" : "s") — click Eject to update the iPod"
                await MainActor.run { [weak self] in
                    guard let self, self.device?.mountPoint == dev.mountPoint else { return }
                    self.transferProgress = nil
                    self.loadLibrary(finalNotice: msg)
                }
            } catch {
                await MainActor.run { [weak self] in
                    guard let self else { return }
                    self.transferProgress = nil
                    self.notice = "Playlist error: \(error.localizedDescription)"
                    self.isBusy = false
                }
            }
        }
    }

    /// Remove the selected tracks from the iPod (and delete their audio files).
    func remove(ids: Set<UInt32>) {
        guard let dev = device, !ids.isEmpty else { return }
        if refuseIfBusy() { return }
        if ids.contains(where: { $0 == nowPlaying }) { stopPlayback() }
        isBusy = true
        notice = "Removing \(ids.count) song\(ids.count == 1 ? "" : "s")…"
        Task.detached(priority: .userInitiated) { [weak self] in
            do {
                let n = try SyncEngine(device: dev).remove(trackIds: ids)
                let msg = "Removed \(n) song\(n == 1 ? "" : "s") — click Eject to update the iPod"
                await MainActor.run { [weak self] in
                    guard let self, self.device?.mountPoint == dev.mountPoint else { return }
                    self.loadLibrary(finalNotice: msg)
                }
            } catch {
                await MainActor.run { [weak self] in
                    guard let self else { return }
                    self.notice = "Remove failed: \(error.localizedDescription)"
                    self.isBusy = false
                }
            }
        }
    }

    func setRating(id: UInt32, rating: Int) {
        guard !LocalLibrary.isLocalTrackID(id),
              let track = tracks.first(where: { $0.id == id }) else { return }
        editTrack(id: id, title: track.title, artist: track.artist, album: track.album,
                  genre: track.genre, rating: rating, notice: "Rating saved — click Eject to update the iPod")
    }

    /// Edit a track's metadata and rating, then write to the iPod.
    func editTrack(id: UInt32, title: String, artist: String, album: String, genre: String, rating: Int,
                   notice done: String = "Saved — click Eject to update the iPod") {
        guard let dev = device else { return }
        if refuseIfBusy() { return }
        isBusy = true
        notice = "Saving changes…"
        Task.detached(priority: .userInitiated) { [weak self] in
            do {
                try SyncEngine(device: dev).editTrack(id: id, title: title, artist: artist,
                                                       album: album, genre: genre, rating: rating)
                await MainActor.run { [weak self] in
                    guard let self, self.device?.mountPoint == dev.mountPoint else { return }
                    self.loadLibrary(finalNotice: done)
                }
            } catch {
                await MainActor.run { [weak self] in
                    guard let self else { return }
                    self.notice = "Edit failed: \(error.localizedDescription)"
                    self.isBusy = false
                }
            }
        }
    }

    /// Pick an image and set it as the selected track's cover.
    func chooseAndSetArtwork(id: UInt32) {
        guard let dev = device else { return }
        if refuseIfBusy() { return }
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.image]
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.message = "Choose a cover image"
        guard panel.runModal() == .OK, let url = panel.url, let data = try? Data(contentsOf: url) else { return }
        isBusy = true
        notice = "Setting artwork…"
        Task.detached(priority: .userInitiated) { [weak self] in
            do {
                try SyncEngine(device: dev).setArtwork(trackId: id, imageData: data)
                await MainActor.run { [weak self] in
                    guard let self, self.device?.mountPoint == dev.mountPoint else { return }
                    self.loadLibrary(finalNotice: "Artwork set — click Eject to update the iPod")
                }
            } catch {
                await MainActor.run { [weak self] in
                    guard let self else { return }
                    self.notice = "Set artwork failed: \(error.localizedDescription)"
                    self.isBusy = false
                }
            }
        }
    }

    /// Pick a folder and export the selected tracks to it, showing live progress.
    func exportSelected(ids: Set<UInt32>) {
        guard let dev = device, !ids.isEmpty else { return }
        if refuseIfBusy() { return }
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        panel.prompt = "Export Here"
        panel.message = "Choose where to export \(ids.count) song\(ids.count == 1 ? "" : "s")"
        guard panel.runModal() == .OK, let dir = panel.url else { return }
        let report = progressReporter()
        isBusy = true
        notice = "Exporting…"
        transferProgress = TransferProgress(phase: .exporting, completed: 0, total: ids.count, currentItem: "", fraction: 0)
        Task.detached(priority: .userInitiated) { [weak self] in
            do {
                let n = try SyncEngine(device: dev).export(trackIds: ids, to: dir, onProgress: report)
                await MainActor.run { [weak self] in
                    guard let self else { return }
                    self.transferProgress = nil
                    self.notice = "Exported \(n) song\(n == 1 ? "" : "s") to \(dir.lastPathComponent)"
                    self.isBusy = false
                    if dir.standardizedFileURL.path.hasPrefix(self.localMusicFolder.standardizedFileURL.path) {
                        self.loadLocalLibrary()
                    }
                }
            } catch {
                await MainActor.run { [weak self] in
                    guard let self else { return }
                    self.transferProgress = nil
                    self.notice = "Export failed: \(error.localizedDescription)"
                    self.isBusy = false
                }
            }
        }
    }

    // MARK: Playlists

    private func runPlaylist(_ statusMsg: String, _ work: @escaping @Sendable (SyncEngine) throws -> Void) {
        guard let dev = device else { return }
        if refuseIfBusy() { return }
        isBusy = true
        notice = statusMsg
        Task.detached(priority: .userInitiated) { [weak self] in
            do {
                try work(SyncEngine(device: dev))
                await MainActor.run { [weak self] in
                    guard let self, self.device?.mountPoint == dev.mountPoint else { return }
                    self.loadLibrary(finalNotice: "Done — click Eject to update the iPod")
                }
            } catch {
                await MainActor.run { [weak self] in
                    guard let self else { return }
                    self.notice = "Playlist error: \(error.localizedDescription)"
                    self.isBusy = false
                }
            }
        }
    }

    func createPlaylist(name: String, withTracks ids: [UInt32] = []) {
        let trimmed = name.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty else { return }
        runPlaylist("Creating playlist…") { eng in
            let pid = try eng.createPlaylist(name: trimmed)
            if !ids.isEmpty { try eng.addToPlaylist(id: pid, trackIds: ids) }
        }
    }
    func renamePlaylist(id: UInt64, name: String) {
        let trimmed = name.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty else { return }
        runPlaylist("Renaming playlist…") { try $0.renamePlaylist(id: id, name: trimmed) }
    }
    func deletePlaylist(id: UInt64) {
        runPlaylist("Deleting playlist…") { try $0.deletePlaylist(id: id) }
    }
    func addToPlaylist(id: UInt64, trackIds: [UInt32]) {
        runPlaylist("Adding to playlist…") { try $0.addToPlaylist(id: id, trackIds: trackIds) }
    }
    func removeFromPlaylist(id: UInt64, trackIds: [UInt32]) {
        runPlaylist("Removing from playlist…") { try $0.removeFromPlaylist(id: id, trackIds: trackIds) }
    }

    /// Re-encode the selected tracks to 44.1 kHz AAC (helps older iPods).
    func reencode(ids: Set<UInt32>) {
        guard let dev = device, !ids.isEmpty else { return }
        if refuseIfBusy() { return }
        let report = progressReporter()
        isBusy = true
        notice = "Re-encoding \(ids.count) song\(ids.count == 1 ? "" : "s") to 44.1 kHz…"
        transferProgress = TransferProgress(phase: .reencoding, completed: 0, total: ids.count, currentItem: "", fraction: 0)
        Task.detached(priority: .userInitiated) { [weak self] in
            do {
                let n = try SyncEngine(device: dev).reencode(trackIds: ids, onProgress: report)
                await MainActor.run { [weak self] in
                    guard let self, self.device?.mountPoint == dev.mountPoint else { return }
                    self.transferProgress = nil
                    self.loadLibrary(finalNotice: "Re-encoded \(n) song\(n == 1 ? "" : "s") — click Eject")
                }
            } catch {
                await MainActor.run { [weak self] in
                    guard let self else { return }
                    self.transferProgress = nil
                    self.notice = "Re-encode failed: \(error.localizedDescription)"
                    self.isBusy = false
                }
            }
        }
    }

    func eject() {
        guard let dev = device else { return }
        if refuseIfBusy() { return }
        // Only stop iPod playback (so the volume isn't busy); keep local Mac music playing!
        if let playing = nowPlaying, !LocalLibrary.isLocalTrackID(playing) {
            stopPlayback()
        }
        isEjecting = true
        isBusy = true
        notice = "Ejecting \(dev.displayName)…"
        // Unmounting waits for the iPod to flush; keep the window responsive.
        Task.detached(priority: .userInitiated) { [weak self] in
            do {
                try NSWorkspace.shared.unmountAndEjectDevice(at: dev.mountPoint)
                await MainActor.run { [weak self] in
                    guard let self else { return }
                    self.isEjecting = false
                    self.isBusy = false
                    self.transferProgress = nil
                    self.device = nil
                    self.tracks = []
                    self.playlists = []
                    self.notice = "Ejected \(dev.displayName) — safe to unplug"
                }
            } catch {
                await MainActor.run { [weak self] in
                    guard let self else { return }
                    self.isEjecting = false
                    self.isBusy = false
                    self.notice = "Eject failed: \(error.localizedDescription)"
                }
            }
        }
    }

    func loadLibrary(finalNotice: String? = nil) {
        guard let dev = device else {
            isBusy = false
            return
        }
        if finalNotice == nil {
            isBusy = true
        }
        Task.detached(priority: .userInitiated) { [weak self] in
            do {
                let db = try ITunesDB.read(from: dev)
                let loaded = db.tracks
                let pls = db.userPlaylists
                await MainActor.run { [weak self] in
                    guard let self, self.device?.mountPoint == dev.mountPoint else { return }
                    self.tracks = loaded
                    self.playlists = pls
                    self.isBusy = false
                    self.notice = finalNotice ?? ""
                    self.updateCapacity()
                }
            } catch {
                await MainActor.run { [weak self] in
                    guard let self, self.device?.mountPoint == dev.mountPoint else { return }
                    let nsErr = error as NSError
                    if nsErr.domain == NSCocoaErrorDomain && nsErr.code == NSFileReadNoPermissionError
                        || nsErr.domain == NSPOSIXErrorDomain && (nsErr.code == Int(EPERM) || nsErr.code == Int(EACCES)) {
                        self.notice = "Permission denied reading \(dev.displayName) — allow Removable Volumes in System Settings → Privacy & Security → Files & Folders"
                    } else {
                        self.notice = "Failed to read library: \(error.localizedDescription)"
                    }
                    self.isBusy = false
                }
            }
        }
    }

    // MARK: Playback

    func play(track: Track, queue: [Track]) {
        baseQueue = queue.map(\.id)
        if !baseQueue.contains(track.id) { baseQueue.insert(track.id, at: 0) }
        if shuffle {
            var rest = baseQueue.filter { $0 != track.id }
            rest.shuffle()
            playQueue = [track.id] + rest
            playIndex = 0
        } else {
            playQueue = baseQueue
            playIndex = baseQueue.firstIndex(of: track.id) ?? 0
        }
        startCurrent(autoplay: true)
    }

    func toggleShuffle() {
        shuffle.toggle()
        guard playQueue.indices.contains(playIndex) else { return }
        let current = playQueue[playIndex]
        if shuffle {
            var rest = playQueue
            rest.remove(at: playIndex)
            rest.shuffle()
            playQueue = [current] + rest
            playIndex = 0
        } else {
            playQueue = baseQueue
            playIndex = baseQueue.firstIndex(of: current) ?? 0
        }
    }

    func cycleRepeat() {
        repeatMode = (repeatMode + 1) % 3
    }

    /// Space / the play button. With nothing loaded, starts the selected song
    /// (or, with shuffle on and nothing selected, a random one).
    func togglePlayback(queue: [Track], selected: Set<UInt32>) {
        endScrub()
        if isPlaying {
            audio?.pause()
            isPlaying = false
            stopTicker()
            return
        }
        if let audio, nowPlaying != nil {
            if audio.play() {
                isPlaying = true
                startTicker()
            } else {
                stopPlayback()
            }
            return
        }
        let start = queue.first(where: { selected.contains($0.id) })
            ?? (shuffle ? queue.randomElement() : queue.first)
        guard let start else { return }
        play(track: start, queue: queue)
    }

    /// Next song. Keeps playing or stays paused, like iTunes; past the last
    /// song (without Repeat All) playback stops and the display clears.
    func nextTrack() {
        guard !playQueue.isEmpty else { return }
        let autoplay = isPlaying
        if playIndex + 1 < playQueue.count {
            playIndex += 1
        } else if repeatMode == 1 {
            wrapAround()
        } else {
            stopPlayback()
            return
        }
        startCurrent(autoplay: autoplay)
    }

    /// Previous: more than 2 s in, back to the start of the song; otherwise
    /// the song before it (wrapping to the end when Repeat All is on).
    func previousTrack() {
        endScrub()
        guard !playQueue.isEmpty else { return }
        if playhead > 2 {
            audio?.currentTime = 0
            playhead = 0
            return
        }
        let autoplay = isPlaying
        if playIndex > 0 {
            playIndex -= 1
            startCurrent(autoplay: autoplay, step: -1)
        } else if repeatMode == 1, playQueue.count > 1 {
            playIndex = playQueue.count - 1
            startCurrent(autoplay: autoplay, step: -1)
        } else {
            audio?.currentTime = 0
            playhead = 0
        }
    }

    func setPlaybackVolume(_ value: Double) {
        playbackVolume = min(1, max(0, value))
        audio?.volume = Float(playbackVolume)
        UserDefaults.standard.set(playbackVolume, forKey: Self.volumeKey)
    }

    func seek(to fraction: Double) {
        guard let audio, audio.duration.isFinite, audio.duration > 0 else { return }
        let clamped = min(1, max(0, fraction))
        if clamped >= 0.999 {
            advanceAfterFinish(autoplay: isPlaying)
            return
        }
        let t = audio.duration * clamped
        audio.currentTime = t
        playhead = t
    }

    // MARK: Up Next

    /// Songs queued after the current one, in play order (works for both Mac and iPod queues).
    var upNext: [Track] {
        guard playQueue.indices.contains(playIndex) else { return [] }
        var byID: [UInt32: Track] = [:]
        for t in tracks { byID[t.id] = t }
        for t in localTracks { byID[t.id] = t }
        return playQueue[(playIndex + 1)...].compactMap { byID[$0] }
    }

    /// Jump ahead to a song from Up Next; the songs after it stay queued.
    func playFromUpNext(_ id: UInt32) {
        guard let index = playQueue.indices.dropFirst(playIndex + 1).first(where: { playQueue[$0] == id }) else { return }
        playIndex = index
        startCurrent(autoplay: true)
    }

    // MARK: Arrow-key scrubbing
    //
    // Moving an AVAudioPlayer's playhead many times a second while it plays
    // crackles. Like iTunes, scrub silently: pause, move only the on-screen
    // position, then seek once on release and fade the sound back in.

    private var scrubPosition: TimeInterval?
    private var resumeAfterScrub = false

    func scrub(_ event: ScrubEvent) {
        guard let audio, audio.duration.isFinite, audio.duration > 0 else { return }
        switch event {
        case .begin:
            scrubPosition = audio.currentTime
            resumeAfterScrub = audio.isPlaying
            audio.pause()
        case .move(let seconds):
            guard let position = scrubPosition else { return }
            let t = min(audio.duration, max(0, position + seconds))
            scrubPosition = t
            playhead = t
        case .end:
            guard let position = scrubPosition else { return }
            let resume = resumeAfterScrub
            endScrub()
            if position >= audio.duration - 0.05 {
                // Scrubbed off the end: on to the next song, playing only if
                // it was playing before.
                advanceAfterFinish(autoplay: resume)
                return
            }
            audio.currentTime = position
            playhead = position
            if resume {
                audio.volume = 0
                audio.play()
                audio.setVolume(Float(playbackVolume), fadeDuration: 0.06)
            }
        }
    }

    /// Forget an in-progress scrub (another action took over).
    private func endScrub() {
        scrubPosition = nil
        resumeAfterScrub = false
    }

    /// The player reports a song ended (or couldn't be decoded).
    fileprivate func playerFinished(generation: Int, decodeError: Bool) {
        // A callback from a player we've already replaced (Next pressed just
        // as the song ended) must not skip another song.
        guard generation == playerGeneration, audio != nil else { return }
        // A song that can't be decoded is skipped even with Repeat One.
        advanceAfterFinish(autoplay: true, skipCurrent: decodeError)
    }

    func trackFinished() { advanceAfterFinish(autoplay: true) }

    private func advanceAfterFinish(autoplay: Bool, skipCurrent: Bool = false) {
        if repeatMode == 2, !skipCurrent {
            startCurrent(autoplay: autoplay)
        } else if playIndex + 1 < playQueue.count {
            playIndex += 1
            startCurrent(autoplay: autoplay)
        } else if repeatMode == 1, !playQueue.isEmpty {
            wrapAround()
            startCurrent(autoplay: autoplay)
        } else {
            // End of the list: iTunes stops and clears the display.
            stopPlayback()
        }
    }

    /// Back to the top for Repeat All; with shuffle on, a fresh order each pass.
    private func wrapAround() {
        if shuffle, playQueue.count > 1 {
            let last = playQueue[min(playIndex, playQueue.count - 1)]
            playQueue.shuffle()
            // Don't open the new pass with the song that just played.
            if playQueue[0] == last { playQueue.swapAt(0, Int.random(in: 1..<playQueue.count)) }
        }
        playIndex = 0
    }

    /// Load the song at `playIndex`. Songs that were deleted, whose file is
    /// missing, or that won't decode are skipped (in the `step` direction)
    /// rather than leaving the old song half-loaded; if nothing in the queue
    /// can play, playback stops.
    private func startCurrent(autoplay: Bool, step: Int = 1) {
        endScrub()
        var byID: [UInt32: Track] = [:]
        for t in tracks { byID[t.id] = t }
        for t in localTracks { byID[t.id] = t }
        var unplayable: [String] = []
        var attempts = 0
        while playQueue.indices.contains(playIndex), attempts < playQueue.count {
            attempts += 1
            if let track = byID[playQueue[playIndex]] {
                if let url = fileURL(for: track), FileManager.default.fileExists(atPath: url.path),
                   let player = try? AVAudioPlayer(contentsOf: url) {
                    load(player, track: track, autoplay: autoplay)
                    if !unplayable.isEmpty { notice = "Skipped \(unplayable.joined(separator: ", ")) — can't play it" }
                    return
                }
                unplayable.append(track.title)
            }
            let next = playIndex + step
            if playQueue.indices.contains(next) {
                playIndex = next
            } else if step > 0, repeatMode == 1 {
                playIndex = 0
            } else if step < 0, repeatMode == 1 {
                playIndex = playQueue.count - 1
            } else {
                break
            }
        }
        stopPlayback()
        if !unplayable.isEmpty { notice = "Can't play \(unplayable.first!)" }
    }

    private func load(_ player: AVAudioPlayer, track: Track, autoplay: Bool) {
        audio?.stop()
        stopTicker()
        playerGeneration += 1
        playbackBridge.generation = playerGeneration
        player.delegate = playbackBridge
        player.volume = Float(playbackVolume)
        player.prepareToPlay()
        audio = player
        nowPlaying = track.id
        playDuration = player.duration.isFinite ? player.duration : 0
        playhead = 0
        if autoplay {
            if player.play() {
                isPlaying = true
                startTicker()
            } else {
                isPlaying = false
            }
        } else {
            isPlaying = false
        }
    }

    private func stopPlayback() {
        endScrub()
        audio?.stop()
        audio = nil
        isPlaying = false
        nowPlaying = nil
        playhead = 0
        playDuration = 0
        playQueue = []
        baseQueue = []
        playIndex = 0
        stopTicker()
    }

    private func startTicker() {
        stopTicker()
        // .common so the time keeps moving while a menu is open or a slider is dragged.
        let timer = Timer(timeInterval: 0.25, repeats: true) { [weak self] _ in
            Task { @MainActor in
                guard let self, let audio = self.audio, self.scrubPosition == nil else { return }
                self.playhead = audio.currentTime
                if audio.duration.isFinite { self.playDuration = audio.duration }
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        ticker = timer
    }

    private func stopTicker() {
        ticker?.invalidate()
        ticker = nil
    }
}

final class PlaybackBridge: NSObject, AVAudioPlayerDelegate, @unchecked Sendable {
    weak var owner: AppModel?
    /// The player generation this delegate currently belongs to (set on the main actor).
    var generation = 0

    func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
        let gen = generation
        Task { @MainActor in self.owner?.playerFinished(generation: gen, decodeError: !flag) }
    }

    func audioPlayerDecodeErrorDidOccur(_ player: AVAudioPlayer, error: Error?) {
        let gen = generation
        Task { @MainActor in self.owner?.playerFinished(generation: gen, decodeError: true) }
    }
}
