import SwiftUI
import AppKit
import MinpodKit
import MinpodUI

private enum PendingDelete: Identifiable {
    case library(Set<UInt32>)
    case playlist(UInt64, Set<UInt32>)
    var id: String {
        switch self {
        case .library(let ids): return "lib-\(ids.sorted().map(String.init).joined(separator: ","))"
        case .playlist(let pid, let ids): return "pl-\(pid)-\(ids.count)"
        }
    }
}

/// Caches the sorted, filtered list so a playback tick (4×/s) doesn't re-sort
/// the whole library. Recomputed only when one of its inputs changes.
@MainActor
final class ListCache {
    private var key: AnyHashable?
    private var value: [Track] = []

    func list(key: AnyHashable, compute: () -> [Track]) -> [Track] {
        if key != self.key {
            value = compute()
            self.key = key
        }
        return value
    }
}

struct ContentView: View {
    @EnvironmentObject var model: AppModel
    @State private var search = ""
    @State private var selection = Set<UInt32>()
    @State private var nowArtwork: NSImage?
    /// Defaults to the Mac's Music folder so Minpod works immediately without an iPod connected.
    @State private var source: SourceItem = .localMusic
    @State private var sortKey: String?
    @State private var sortAscending = true
    @State private var unchecked = Set<UInt32>()
    @State private var pendingDelete: PendingDelete?
    @State private var playlistPendingDelete: UInt64?
    @State private var editingTrack: Track?
    @State private var nameSheet: NameSheet?
    @State private var showDiskModeSheet = false
    @State private var browseMode: BrowseMode = .songs
    @State private var browseValue: String?
    @State private var cache = ListCache()

    private var sourceTracks: [Track] {
        switch source {
        case .localMusic:
            return model.localTracks
        case .library:
            return model.tracks
        case .playlist(let id):
            guard let pl = model.playlists.first(where: { $0.id == id }) else { return model.tracks }
            let byId = Dictionary(model.tracks.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
            return pl.trackIds.compactMap { byId[$0] }
        }
    }

    private var filtered: [Track] {
        guard !search.isEmpty else { return sourceTracks }
        let q = search.lowercased()
        return sourceTracks.filter {
            $0.title.lowercased().contains(q) || $0.artist.lowercased().contains(q)
                || $0.album.lowercased().contains(q) || $0.genre.lowercased().contains(q)
        }
    }

    private struct ListKey: Hashable {
        var library: Int
        var source: SourceItem
        var search: String
        var sortKey: String?
        var ascending: Bool
    }

    /// Source + search + sort: what the song list is built from.
    private var displayed: [Track] {
        cache.list(key: ListKey(library: model.libraryVersion, source: source, search: search,
                                sortKey: sortKey, ascending: sortAscending)) {
            SongSort.apply(filtered, key: sortKey, ascending: sortAscending)
        }
    }

    /// What's actually on screen (after the Albums/Artists/Genres filter).
    /// Playback, Up Next, the status bar and Get Info all use this.
    private func visible(_ displayed: [Track]) -> [Track] {
        browseMode.filter(displayed, value: browseValue)
    }

    private func summary(_ shown: [Track]) -> String {
        let selected = shown.filter { selection.contains($0.id) }
        if !selected.isEmpty {
            return LibrarySummary.selectionLine(selected: selected, total: shown.count)
        }
        return LibrarySummary.libraryLine(tracks: shown)
    }

    private func emptyMessage(_ shown: [Track]) -> String {
        if !search.isEmpty && shown.isEmpty { return "No songs match your search." }
        switch source {
        case .localMusic:
            if model.isScanningLocal && model.localTracks.isEmpty {
                return "Scanning \(model.localFolderDisplayName)…"
            }
            if shown.isEmpty {
                return "No audio files in \(model.localMusicFolder.path).\nDrag songs here or choose a different Music folder."
            }
            return ""
        case .library:
            if model.device == nil {
                return "Connect an iPod with Disk Mode enabled to manage its library."
            }
            if model.isBusy && model.tracks.isEmpty { return "Reading library…" }
            if shown.isEmpty { return "No songs.\nDrag songs from \(model.localFolderDisplayName) or Finder here." }
            return ""
        case .playlist:
            if shown.isEmpty {
                return "This playlist is empty.\nDrag songs from \(model.localFolderDisplayName), your iPod, or Finder here."
            }
            return ""
        }
    }

    /// The play queue starting from `track`: the checked songs on screen, plus
    /// `track` itself even if it's unchecked (you chose it).
    private func queue(startingAt track: Track, in shown: [Track]) -> [Track] {
        shown.filter { !unchecked.contains($0.id) || $0.id == track.id }
    }

    /// "Artist — Album" under the title in the LCD, as iTunes 11 shows it.
    private var nowSubtitle: String? {
        guard let t = nowTrack else { return nil }
        let parts = [t.artist, t.album].filter { !$0.isEmpty }
        return parts.isEmpty ? " " : parts.joined(separator: " — ")
    }

    private var nowTrack: Track? {
        guard let id = model.nowPlaying else { return nil }
        return model.track(forID: id)
    }

    private var idleTitle: String {
        switch source {
        case .localMusic:
            return model.localFolderDisplayName
        case .library:
            return model.device?.displayName ?? "Minpod"
        case .playlist(let id):
            return model.playlists.first(where: { $0.id == id })?.name ?? model.device?.displayName ?? "Minpod"
        }
    }

    private var idleSubtitle: String {
        switch source {
        case .localMusic:
            let count = LibrarySummary.countPhrase(model.localTracks.count, "song", "songs")
            if let dev = model.device {
                return "\(count) · Drag onto \(dev.displayName) or a playlist"
            }
            return count
        case .library:
            guard model.device != nil else { return "No iPod connected" }
            return LibrarySummary.countPhrase(model.tracks.count, "song", "songs")
        case .playlist:
            return LibrarySummary.countPhrase(sourceTracks.count, "song", "songs")
        }
    }

    private var capacity: (audio: Int64, other: Int64, free: Int64) {
        let audio = model.tracks.reduce(Int64(0)) { $0 + Int64($1.sizeBytes) }
        let used = max(0, model.volumeTotal - model.volumeFree)
        let barAudio = min(audio, used)
        let other = max(0, used - barAudio)
        return (barAudio, other, max(0, model.volumeFree))
    }

    var body: some View {
        let list = displayed
        let shown = visible(list)
        let cap = capacity
        LibraryScreen(
            localFolderName: model.localFolderDisplayName,
            deviceName: model.device?.displayName,
            unmountedIPodName: model.unmountedUSBIPod?.productName,
            source: $source,
            selection: $selection,
            search: $search,
            playlists: model.playlists,
            tracks: list,
            sortKey: sortKey,
            sortAscending: sortAscending,
            nowPlaying: model.nowPlaying,
            isPlaying: model.isPlaying,
            progress: model.playDuration > 0 ? model.playhead / model.playDuration : 0,
            elapsed: clock(model.playhead),
            remaining: model.playDuration > 0 ? "-\(clock(max(0, model.playDuration - model.playhead)))" : "-0:00",
            nowTitle: nowTrack?.title ?? idleTitle,
            nowArtist: nowSubtitle ?? idleSubtitle,
            summary: summary(shown),
            notice: model.notice,
            isBusy: model.isBusy,
            transferProgress: model.transferProgress,
            interactionsEnabled: !model.isBusy,
            audioBytes: cap.audio,
            otherBytes: cap.other,
            freeBytes: cap.free,
            showCapacity: model.device != nil && model.volumeTotal > 0,
            emptyMessage: emptyMessage(shown),
            fileURL: { model.fileURL(for: $0) },
            onSort: { key, ascending in
                sortKey = key
                sortAscending = ascending
            },
            onImportFiles: { urls, playlistID in model.handleDrop(urls: urls, playlistID: playlistID) },
            onImportToLocal: { urls in model.importToLocalMusic(urls: urls) },
            onExportTracksToLocal: { ids in model.exportTracksToLocalMusic(ids: ids) },
            onAddTracks: { id, trackIDs in model.addToPlaylist(id: id, trackIds: trackIDs) },
            onRate: { id, rating in model.setRating(id: id, rating: rating) },
            onGetInfo: { editingTrack = $0 },
            onRemoveFromLibrary: { pendingDelete = .library($0) },
            onRemoveFromPlaylist: { pendingDelete = .playlist($0, $1) },
            onExport: { model.exportSelected(ids: $0) },
            onReencode: { model.reencode(ids: $0) },
            onArtwork: { model.chooseAndSetArtwork(id: $0) },
            onNewPlaylistWith: { nameSheet = .createWith($0) },
            onNewPlaylistWithFiles: { nameSheet = .createWithFiles($0) },
            onRenamePlaylist: { id in
                if let pl = model.playlists.first(where: { $0.id == id }) {
                    nameSheet = .rename(id, pl.name)
                }
            },
            onDeletePlaylist: { playlistPendingDelete = $0 },
            onRevealInFinder: { model.revealInFinder(track: $0) },
            onShowDiskModeHelp: { showDiskModeSheet = true },
            onCheckDevices: { model.recheckDevices() },
            onChooseMusicFolder: { model.chooseLocalMusicFolder() },
            onRevealMusicFolder: { model.revealLocalMusicFolder() },
            onRefreshLocal: { model.loadLocalLibrary() },
            onPlay: { track in
                model.play(track: track, queue: queue(startingAt: track, in: shown))
            },
            onToggle: {
                // A selected song plays even if it's unchecked; otherwise the
                // checked songs (all of them if every song is unchecked).
                if let start = shown.first(where: { selection.contains($0.id) }) {
                    model.togglePlayback(queue: queue(startingAt: start, in: shown), selected: [start.id])
                } else {
                    let checked = shown.filter { !unchecked.contains($0.id) }
                    model.togglePlayback(queue: checked.isEmpty ? shown : checked, selected: [])
                }
            },
            onPrevious: { model.previousTrack() },
            onNext: { model.nextTrack() },
            onSeek: { model.seek(to: $0) },
            onEject: { model.eject() },
            onNewPlaylist: { nameSheet = .create },
            volume: model.playbackVolume,
            onVolume: { model.setPlaybackVolume($0) },
            unchecked: $unchecked,
            shuffle: model.shuffle,
            repeatMode: model.repeatMode,
            onShuffle: { model.toggleShuffle() },
            onRepeat: { model.cycleRepeat() },
            nowArtwork: nowArtwork,
            onScrub: { model.scrub($0) },
            onTransferProgress: { progress in
                Task { @MainActor in model.updateExternalDragProgress(progress) }
            },
            total: clock(model.playDuration),
            upNext: model.nowPlaying == nil ? [] : model.upNext,
            onPlayUpNext: { model.playFromUpNext($0.id) },
            browseMode: $browseMode,
            browseValue: $browseValue
        )
        .frame(minWidth: 920, minHeight: 540)
        .onChange(of: source) { _, _ in selection = [] }
        .onChange(of: model.device?.mountPoint) { oldMount, newMount in
            // If an iPod disconnects while we were viewing it, switch back to local Mac Music.
            if newMount == nil {
                if source != .localMusic {
                    source = .localMusic
                    selection = []
                }
                unchecked = unchecked.filter { LocalLibrary.isLocalTrackID($0) }
            } else if oldMount != newMount {
                // New iPod connected: forget old iPod track IDs, keep local Music intact.
                unchecked = unchecked.filter { LocalLibrary.isLocalTrackID($0) }
                if source != .localMusic {
                    selection = []
                    source = .library
                    search = ""
                }
            }
        }
        .onChange(of: model.libraryVersion) { _, _ in
            // Forget songs that are gone (ids can be reused by new songs).
            let ids = Set(model.tracks.map(\.id)).union(model.localTracks.map(\.id))
            if !unchecked.isSubset(of: ids) { unchecked.formIntersection(ids) }
            if !selection.isSubset(of: ids) { selection.formIntersection(ids) }
        }
        .task(id: model.nowPlaying) {
            // Load the playing song's embedded cover for the LCD (works for Mac and iPod).
            nowArtwork = nil
            guard let track = nowTrack, let url = model.fileURL(for: track) else { return }
            let meta = await AudioMetadata.read(url: url)
            guard !Task.isCancelled, let data = meta.artworkData else { return }
            nowArtwork = NSImage(data: data)
        }
        .onChange(of: model.playlists.map(\.id)) { _, ids in
            if case .playlist(let id) = source, !ids.contains(id) {
                source = model.device != nil ? .library : .localMusic
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: .minpodGetInfo)) { _ in openInfo() }
        .onReceive(NotificationCenter.default.publisher(for: .minpodNewPlaylist)) { _ in
            if model.device != nil, !model.isBusy, editingTrack == nil { nameSheet = .create }
        }
        .onReceive(NotificationCenter.default.publisher(for: .minpodDiskModeHelp)) { _ in
            showDiskModeSheet = true
        }
        .onReceive(NotificationCenter.default.publisher(for: .minpodChooseMusicFolder)) { _ in
            model.chooseLocalMusicFolder()
        }
        .onReceive(NotificationCenter.default.publisher(for: .minpodRefreshLocal)) { _ in
            model.loadLocalLibrary()
        }
        .onReceive(NotificationCenter.default.publisher(for: .minpodAddFiles)) { _ in
            model.chooseAndAddFiles(for: source)
        }
        .sheet(item: $nameSheet) { kind in nameSheetView(kind) }
        .sheet(item: $editingTrack) { track in
            EditTrackSheet(track: track) { title, artist, album, genre, rating in
                model.editTrack(id: track.id, title: title, artist: artist, album: album, genre: genre, rating: rating)
            }
        }
        .sheet(isPresented: $showDiskModeSheet) {
            DiskModeGuideSheet(
                detectedName: model.unmountedUSBIPod?.productName,
                connectedDeviceName: model.device?.displayName,
                onCheckAgain: { model.recheckDevices() }
            )
        }
        .alert("Delete this playlist?", isPresented: Binding(
            get: { playlistPendingDelete != nil },
            set: { if !$0 { playlistPendingDelete = nil } }
        )) {
            Button("Delete", role: .destructive) {
                if let id = playlistPendingDelete { model.deletePlaylist(id: id) }
                playlistPendingDelete = nil
            }
            Button("Cancel", role: .cancel) { playlistPendingDelete = nil }
        } message: {
            Text("The songs stay in the library.")
        }
        .confirmationDialog(deleteTitle, isPresented: deletePresented, titleVisibility: .visible) {
            Button(deleteButton, role: .destructive) { performDelete() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text(deleteMessage)
        }
    }

    private var deletePresented: Binding<Bool> {
        Binding(get: { pendingDelete != nil }, set: { if !$0 { pendingDelete = nil } })
    }

    private var deleteTitle: String {
        switch pendingDelete {
        case .library(let ids):
            return "Delete \(ids.count) song\(ids.count == 1 ? "" : "s") from the iPod?"
        case .playlist(_, let ids):
            return "Remove \(ids.count) song\(ids.count == 1 ? "" : "s") from this playlist?"
        case nil:
            return ""
        }
    }

    private var deleteButton: String {
        switch pendingDelete {
        case .playlist: return "Remove"
        default: return "Delete"
        }
    }

    private var deleteMessage: String {
        switch pendingDelete {
        case .library:
            return "The song files will be deleted from the iPod. Click Eject when you're done."
        case .playlist:
            return "The songs stay in the library. Hold Option and press Delete to delete them from the iPod."
        case nil:
            return ""
        }
    }

    private func performDelete() {
        let busy = model.isBusy
        switch pendingDelete {
        case .library(let ids):
            model.remove(ids: ids)
        case .playlist(let pid, let ids):
            model.removeFromPlaylist(id: pid, trackIds: Array(ids))
        case nil:
            break
        }
        if !busy { selection = [] }
        pendingDelete = nil
    }

    /// Get Info for the one selected iPod song that's on screen.
    private func openInfo() {
        guard source != .localMusic, model.device != nil, !model.isBusy, nameSheet == nil else { return }
        let onScreen = visible(displayed).filter { selection.contains($0.id) }
        guard onScreen.count == 1 else { return }
        editingTrack = onScreen[0]
    }

    private func clock(_ t: TimeInterval) -> String {
        let s = max(0, Int(t.rounded()))
        let h = s / 3600
        let m = (s % 3600) / 60
        let sec = s % 60
        if h > 0 { return String(format: "%d:%02d:%02d", h, m, sec) }
        return String(format: "%d:%02d", m, sec)
    }

    @ViewBuilder
    private func nameSheetView(_ kind: NameSheet) -> some View {
        switch kind {
        case .create:
            NameSheetView(title: "New Playlist", initial: "") { model.createPlaylist(name: $0) }
        case .createWith(let ids):
            NameSheetView(title: "New Playlist", initial: "") { model.createPlaylist(name: $0, withTracks: ids) }
        case .createWithFiles(let urls):
            NameSheetView(title: "New iPod Playlist", initial: "") { model.createPlaylist(name: $0, withFiles: urls) }
        case .rename(let id, let current):
            NameSheetView(title: "Rename Playlist", initial: current) { model.renamePlaylist(id: id, name: $0) }
        }
    }
}

extension Notification.Name {
    static let minpodAddFiles = Notification.Name("minpodAddFiles")
}

enum NameSheet: Identifiable {
    case create
    case createWith([UInt32])
    case createWithFiles([URL])
    case rename(UInt64, String)
    var id: String {
        switch self {
        case .create: return "create"
        case .createWith: return "createWith"
        case .createWithFiles: return "createWithFiles"
        case .rename(let id, _): return "rename-\(id)"
        }
    }
}

/// Small sheet to enter a playlist name.
struct NameSheetView: View {
    let title: String
    let onConfirm: (String) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var name: String

    init(title: String, initial: String, onConfirm: @escaping (String) -> Void) {
        self.title = title
        self.onConfirm = onConfirm
        _name = State(initialValue: initial)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(title).font(.headline)
            TextField("Name", text: $name).textFieldStyle(.roundedBorder).frame(width: 260)
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("OK") { onConfirm(name); dismiss() }
                    .keyboardShortcut(.defaultAction)
                    .disabled(name.trimmingCharacters(in: .whitespaces).isEmpty)
            }
        }
        .padding(18)
    }
}

/// Step-by-step instructions for enabling Disk Mode on a click-wheel iPod.
struct DiskModeGuideSheet: View {
    var detectedName: String?
    var connectedDeviceName: String?
    var onCheckAgain: () -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 10) {
                Image(systemName: connectedDeviceName != nil
                    ? "checkmark.circle.fill"
                    : (detectedName != nil ? "exclamationmark.triangle.fill" : "ipod"))
                    .font(.system(size: 24))
                    .foregroundStyle(connectedDeviceName != nil
                        ? Color.green
                        : (detectedName != nil ? Color.orange : Color.accentColor))
                VStack(alignment: .leading, spacing: 2) {
                    Text(headerTitle).font(.headline)
                    Text(headerSubtitle)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
            }

            Divider()

            VStack(alignment: .leading, spacing: 10) {
                Text("Option 1 — Turn on Disk Use in Finder (Recommended)")
                    .font(.subheadline.bold())
                VStack(alignment: .leading, spacing: 4) {
                    Text("1. Open **Finder** and click your iPod under **Locations** in the sidebar.")
                    Text("2. On the **General** tab, check **Enable disk use**.")
                    Text("3. Also check **Manually manage music, movies, and TV shows** so Finder doesn't erase songs Minpod adds.")
                    Text("4. Click **Apply** — your iPod will appear in Minpod automatically.")
                }
                .font(.callout)

                Divider()

                Text("Option 2 — Hardware Disk Mode on the iPod")
                    .font(.subheadline.bold())
                VStack(alignment: .leading, spacing: 4) {
                    Text("1. Make sure the **Hold** switch on top of the iPod is **off**.")
                    Text("2. Hold **Menu + Center (Select)** for 6–10 seconds until the Apple logo appears.")
                    Text("3. As soon as the Apple logo appears, immediately hold **Center (Select) + Play/Pause** until the screen says **Disk Mode**.")
                    Text("4. Connect your iPod to your Mac with USB. Minpod will detect it automatically.")
                }
                .font(.callout)
            }

            Divider()

            HStack {
                Button("Open Finder") {
                    if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.finder") {
                        NSWorkspace.shared.openApplication(at: url, configuration: .init())
                    }
                }
                Button("Check Again") {
                    onCheckAgain()
                }
                Spacer()
                Button("Done") { dismiss() }
                    .keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(width: 480)
        .onChange(of: connectedDeviceName) { _, newName in
            if newName != nil { dismiss() }
        }
    }

    private var headerTitle: String {
        if let connected = connectedDeviceName {
            return "\(connected) is Connected!"
        }
        if let name = detectedName {
            return "\(name) Needs Disk Mode Enabled"
        }
        return "How to Connect Your iPod in Disk Mode"
    }

    private var headerSubtitle: String {
        if connectedDeviceName != nil {
            return "Disk Mode is active and your iPod is ready in Minpod."
        }
        if detectedName != nil {
            return "Your iPod is plugged in via USB, but macOS hasn't mounted it as a disk yet."
        }
        return "Minpod reads and writes your iPod directly over USB Disk Mode."
    }
}

/// Sheet for editing a track's metadata and rating.
struct EditTrackSheet: View {
    let track: Track
    let onSave: (_ title: String, _ artist: String, _ album: String, _ genre: String, _ rating: Int) -> Void
    @Environment(\.dismiss) private var dismiss

    @State private var title: String
    @State private var artist: String
    @State private var album: String
    @State private var genre: String
    @State private var rating: Int

    init(track: Track, onSave: @escaping (String, String, String, String, Int) -> Void) {
        self.track = track
        self.onSave = onSave
        _title = State(initialValue: track.title)
        _artist = State(initialValue: track.artist)
        _album = State(initialValue: track.album)
        _genre = State(initialValue: track.genre)
        _rating = State(initialValue: track.rating)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Song Info").font(.headline)
            Form {
                TextField("Title", text: $title)
                TextField("Artist", text: $artist)
                TextField("Album", text: $album)
                TextField("Genre", text: $genre)
                Picker("Rating", selection: $rating) {
                    ForEach(0...5, id: \.self) { n in
                        Text(n == 0 ? "—" : String(repeating: "★", count: n)).tag(n)
                    }
                }
            }
            .textFieldStyle(.roundedBorder)
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Save") { onSave(title, artist, album, genre, rating); dismiss() }
                    .keyboardShortcut(.defaultAction)
            }
        }
        .padding(18)
        .frame(width: 380)
    }
}
