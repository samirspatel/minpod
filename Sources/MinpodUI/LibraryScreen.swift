import SwiftUI
import AppKit
import MinpodKit

public struct WindowChrome: NSViewRepresentable {
    public init() {}

    public func makeCoordinator() -> Coordinator { Coordinator() }

    public func makeNSView(context: Context) -> NSView {
        let view = NSView(frame: .zero)
        DispatchQueue.main.async {
            if let w = view.window, context.coordinator.appliedWindow !== w {
                context.coordinator.appliedWindow = w
                Self.apply(w)
            }
        }
        return view
    }

    public func updateNSView(_ nsView: NSView, context: Context) {
        guard let w = nsView.window, context.coordinator.appliedWindow !== w else { return }
        context.coordinator.appliedWindow = w
        DispatchQueue.main.async { Self.apply(w) }
    }

    public final class Coordinator {
        weak var appliedWindow: NSWindow?
    }

    static func apply(_ window: NSWindow?) {
        guard let window else { return }
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.styleMask.insert(.fullSizeContentView)
        window.isMovableByWindowBackground = true
        window.appearance = NSAppearance(named: .aqua)
        window.titlebarSeparatorStyle = .none
        window.backgroundColor = iTunesTheme.chromeBottom
        window.title = "Minpod"
    }
}

/// The iTunes 11 window: transport, LCD and search on top, sidebar on the left,
/// view switcher over the song list, status bar along the bottom.
public struct LibraryScreen: View {
    public var localFolderName: String
    public var deviceName: String?
    public var unmountedIPodName: String?
    @Binding public var source: SourceItem
    @Binding public var selection: Set<UInt32>
    @Binding public var search: String
    public var playlists: [ITunesDB.PlaylistInfo]
    public var tracks: [Track]
    public var sortKey: String?
    public var sortAscending: Bool
    public var nowPlaying: UInt32?
    public var isPlaying: Bool
    public var progress: Double
    public var elapsed: String
    public var remaining: String
    public var nowTitle: String
    public var nowArtist: String
    public var summary: String
    public var notice: String
    public var isBusy: Bool
    public var transferProgress: TransferProgress?
    public var interactionsEnabled: Bool
    public var audioBytes: Int64
    public var otherBytes: Int64
    public var freeBytes: Int64
    public var showCapacity: Bool
    public var emptyMessage: String
    public var fileURL: (Track) -> URL?
    public var onSort: (String, Bool) -> Void
    public var onImportFiles: ([URL], UInt64?) -> Void
    public var onImportToLocal: ([URL]) -> Void
    public var onExportTracksToLocal: ([UInt32]) -> Void
    public var onAddTracks: (UInt64, [UInt32]) -> Void
    public var onRate: (UInt32, Int) -> Void
    public var onGetInfo: (Track) -> Void
    public var onRemoveFromLibrary: (Set<UInt32>) -> Void
    public var onRemoveFromPlaylist: (UInt64, Set<UInt32>) -> Void
    public var onExport: (Set<UInt32>) -> Void
    public var onReencode: (Set<UInt32>) -> Void
    public var onArtwork: (UInt32) -> Void
    public var onNewPlaylistWith: ([UInt32]) -> Void
    public var onNewPlaylistWithFiles: ([URL]) -> Void
    public var onRenamePlaylist: (UInt64) -> Void
    public var onDeletePlaylist: (UInt64) -> Void
    public var onRevealInFinder: (Track) -> Void
    public var onShowDiskModeHelp: () -> Void
    public var onCheckDevices: () -> Void
    public var onChooseMusicFolder: () -> Void
    public var onRevealMusicFolder: () -> Void
    public var onRefreshLocal: () -> Void
    public var onPlay: (Track) -> Void
    public var onToggle: () -> Void
    public var onPrevious: () -> Void
    public var onNext: () -> Void
    public var onSeek: (Double) -> Void
    public var onEject: () -> Void
    public var onNewPlaylist: () -> Void
    public var volume: Double
    public var onVolume: (Double) -> Void
    public var unchecked: Binding<Set<UInt32>>
    public var shuffle: Bool
    /// 0 = off, 1 = repeat all, 2 = repeat one.
    public var repeatMode: Int
    public var onShuffle: () -> Void
    public var onRepeat: () -> Void
    /// Cover of the song that's playing, shown at the left of the LCD.
    public var nowArtwork: NSImage?
    /// ← / → in the song list scrub the playing song.
    public var onScrub: (ScrubEvent) -> Void
    /// Reports live progress when Finder resolves dragged file promises.
    public var onTransferProgress: (@Sendable (TransferProgress?) -> Void)?
    /// The song's full length, shown when the remaining time is clicked.
    public var total: String
    /// Songs queued after the current one (the Up Next popover).
    public var upNext: [Track]
    public var onPlayUpNext: (Track) -> Void
    @State private var showTotal = false
    @State private var showUpNext = false
    @State private var ownMode: BrowseMode = .songs
    @State private var ownBrowseValue: String?
    /// The app can own the browse filter so playback and the status bar use the
    /// same list that's on screen; otherwise the screen keeps its own.
    private var externalMode: Binding<BrowseMode>?
    private var externalBrowseValue: Binding<String?>?
    private var mode: BrowseMode {
        get { externalMode?.wrappedValue ?? ownMode }
        nonmutating set { if let externalMode { externalMode.wrappedValue = newValue } else { ownMode = newValue } }
    }
    private var browseValue: String? {
        get { externalBrowseValue.map(\.wrappedValue) ?? ownBrowseValue }
        nonmutating set { if let externalBrowseValue { externalBrowseValue.wrappedValue = newValue } else { ownBrowseValue = newValue } }
    }

    public init(
        localFolderName: String = "Music",
        deviceName: String?,
        unmountedIPodName: String? = nil,
        source: Binding<SourceItem>,
        selection: Binding<Set<UInt32>>,
        search: Binding<String>,
        playlists: [ITunesDB.PlaylistInfo],
        tracks: [Track],
        sortKey: String?,
        sortAscending: Bool,
        nowPlaying: UInt32?,
        isPlaying: Bool,
        progress: Double,
        elapsed: String,
        remaining: String,
        nowTitle: String,
        nowArtist: String,
        summary: String,
        notice: String,
        isBusy: Bool,
        transferProgress: TransferProgress? = nil,
        interactionsEnabled: Bool,
        audioBytes: Int64,
        otherBytes: Int64,
        freeBytes: Int64,
        showCapacity: Bool,
        emptyMessage: String,
        fileURL: @escaping (Track) -> URL?,
        onSort: @escaping (String, Bool) -> Void,
        onImportFiles: @escaping ([URL], UInt64?) -> Void,
        onImportToLocal: @escaping ([URL]) -> Void = { _ in },
        onExportTracksToLocal: @escaping ([UInt32]) -> Void = { _ in },
        onAddTracks: @escaping (UInt64, [UInt32]) -> Void,
        onRate: @escaping (UInt32, Int) -> Void,
        onGetInfo: @escaping (Track) -> Void,
        onRemoveFromLibrary: @escaping (Set<UInt32>) -> Void,
        onRemoveFromPlaylist: @escaping (UInt64, Set<UInt32>) -> Void,
        onExport: @escaping (Set<UInt32>) -> Void,
        onReencode: @escaping (Set<UInt32>) -> Void,
        onArtwork: @escaping (UInt32) -> Void,
        onNewPlaylistWith: @escaping ([UInt32]) -> Void,
        onNewPlaylistWithFiles: @escaping ([URL]) -> Void = { _ in },
        onRenamePlaylist: @escaping (UInt64) -> Void,
        onDeletePlaylist: @escaping (UInt64) -> Void,
        onRevealInFinder: @escaping (Track) -> Void = { _ in },
        onShowDiskModeHelp: @escaping () -> Void = {},
        onCheckDevices: @escaping () -> Void = {},
        onChooseMusicFolder: @escaping () -> Void = {},
        onRevealMusicFolder: @escaping () -> Void = {},
        onRefreshLocal: @escaping () -> Void = {},
        onPlay: @escaping (Track) -> Void,
        onToggle: @escaping () -> Void,
        onPrevious: @escaping () -> Void,
        onNext: @escaping () -> Void,
        onSeek: @escaping (Double) -> Void,
        onEject: @escaping () -> Void,
        onNewPlaylist: @escaping () -> Void,
        volume: Double,
        onVolume: @escaping (Double) -> Void,
        unchecked: Binding<Set<UInt32>>,
        shuffle: Bool = false,
        repeatMode: Int = 0,
        onShuffle: @escaping () -> Void = {},
        onRepeat: @escaping () -> Void = {},
        nowArtwork: NSImage? = nil,
        onScrub: @escaping (ScrubEvent) -> Void = { _ in },
        onTransferProgress: (@Sendable (TransferProgress?) -> Void)? = nil,
        total: String = "",
        upNext: [Track] = [],
        onPlayUpNext: @escaping (Track) -> Void = { _ in },
        browseMode: Binding<BrowseMode>? = nil,
        browseValue: Binding<String?>? = nil
    ) {
        self.localFolderName = localFolderName
        self.deviceName = deviceName
        self.unmountedIPodName = unmountedIPodName
        _source = source
        _selection = selection
        _search = search
        self.playlists = playlists
        self.tracks = tracks
        self.sortKey = sortKey
        self.sortAscending = sortAscending
        self.nowPlaying = nowPlaying
        self.isPlaying = isPlaying
        self.progress = progress
        self.elapsed = elapsed
        self.remaining = remaining
        self.nowTitle = nowTitle
        self.nowArtist = nowArtist
        self.summary = summary
        self.notice = notice
        self.isBusy = isBusy
        self.transferProgress = transferProgress
        self.interactionsEnabled = interactionsEnabled
        self.audioBytes = audioBytes
        self.otherBytes = otherBytes
        self.freeBytes = freeBytes
        self.showCapacity = showCapacity
        self.emptyMessage = emptyMessage
        self.fileURL = fileURL
        self.onSort = onSort
        self.onImportFiles = onImportFiles
        self.onImportToLocal = onImportToLocal
        self.onExportTracksToLocal = onExportTracksToLocal
        self.onAddTracks = onAddTracks
        self.onRate = onRate
        self.onGetInfo = onGetInfo
        self.onRemoveFromLibrary = onRemoveFromLibrary
        self.onRemoveFromPlaylist = onRemoveFromPlaylist
        self.onExport = onExport
        self.onReencode = onReencode
        self.onArtwork = onArtwork
        self.onNewPlaylistWith = onNewPlaylistWith
        self.onNewPlaylistWithFiles = onNewPlaylistWithFiles
        self.onRenamePlaylist = onRenamePlaylist
        self.onDeletePlaylist = onDeletePlaylist
        self.onRevealInFinder = onRevealInFinder
        self.onShowDiskModeHelp = onShowDiskModeHelp
        self.onCheckDevices = onCheckDevices
        self.onChooseMusicFolder = onChooseMusicFolder
        self.onRevealMusicFolder = onRevealMusicFolder
        self.onRefreshLocal = onRefreshLocal
        self.onPlay = onPlay
        self.onToggle = onToggle
        self.onPrevious = onPrevious
        self.onNext = onNext
        self.onSeek = onSeek
        self.onEject = onEject
        self.onNewPlaylist = onNewPlaylist
        self.volume = volume
        self.onVolume = onVolume
        self.unchecked = unchecked
        self.shuffle = shuffle
        self.repeatMode = repeatMode
        self.onShuffle = onShuffle
        self.onRepeat = onRepeat
        self.nowArtwork = nowArtwork
        self.onScrub = onScrub
        self.onTransferProgress = onTransferProgress
        self.total = total
        self.upNext = upNext
        self.onPlayUpNext = onPlayUpNext
        self.externalMode = browseMode
        self.externalBrowseValue = browseValue
    }

    /// The chosen album/artist/genre, if it's still one of the choices (a
    /// search or delete can remove it; then the list shows "All" again).
    private var activeBrowseValue: String? { mode.activeValue(browseValue, in: tracks) }

    private var shownTracks: [Track] { mode.filter(tracks, value: browseValue) }

    private var isLocalSource: Bool { source == .localMusic }

    public var body: some View {
        VStack(spacing: 0) {
            topBar
            Rectangle().fill(Color(nsColor: iTunesTheme.chromeEdge)).frame(height: 1)
            HStack(spacing: 0) {
                sourceColumn
                Rectangle().fill(Color(nsColor: iTunesTheme.sourceEdge)).frame(width: 1)
                songColumn
            }
            Rectangle().fill(Color(nsColor: iTunesTheme.sourceEdge)).frame(height: 1)
            bottomBar
        }
        .ignoresSafeArea(.container, edges: .top)
        // A filter chosen in Albums/Artists/Genres belongs to the list it was
        // picked from; carried over it can hide every song in the next one.
        .onChange(of: source) { _, _ in browseValue = nil }
        .onChange(of: nowPlaying == nil) { _, stopped in if stopped { showUpNext = false } }
        .background(WindowChrome())
        .background(Color(nsColor: iTunesTheme.chromeBottom))
        .preferredColorScheme(.light)
    }

    // MARK: Top bar

    /// One unified toolbar: window buttons and transport on the left, the LCD
    /// in the middle, search on the right.
    private var topBar: some View {
        ZStack {
            HStack(alignment: .center, spacing: 0) {
                // Room for the close, minimize and zoom buttons.
                Color.clear.frame(width: 70, height: 1)
                transport
                Spacer(minLength: 12)
                CapsuleSearchField(text: $search)
                    .frame(width: 160)
            }
            lcd
                .frame(minWidth: 300, maxWidth: 460)
                .padding(.horizontal, 290)
        }
        .padding(.leading, 10)
        .padding(.trailing, 12)
        .frame(height: 60)
        .background(ChromeGradient())
    }

    private var transport: some View {
        HStack(spacing: 6) {
            HStack(spacing: 0) {
                TransportButton(symbol: "backward.fill", size: 15, help: "Previous", action: onPrevious)
                TransportButton(symbol: isPlaying ? "pause.fill" : "play.fill", size: 21,
                                help: isPlaying ? "Pause" : "Play", action: onToggle)
                TransportButton(symbol: "forward.fill", size: 15, help: "Next", action: onNext)
            }
            VolumeSlider(volume: volume, onChange: onVolume)
        }
    }

    /// iTunes 11's display: cover art on the left, then three evenly spaced
    /// lines (title, "Artist — Album", time and position), Up Next on the right.
    /// When a file transfer is running and nothing is playing, shows the live
    /// transfer progress right inside the silver LCD, just like iTunes 11.
    private var lcd: some View {
        LCDPanel {
            if let tp = transferProgress, nowPlaying == nil {
                VStack(spacing: 3) {
                    Text(tp.title)
                        .font(Font(iTunesTheme.bold(11)))
                        .foregroundStyle(Color(nsColor: iTunesTheme.lcdText))
                        .lineLimit(1)
                    if !tp.currentItem.isEmpty {
                        Text(tp.currentItem)
                            .font(Font(iTunesTheme.text(10)))
                            .foregroundStyle(Color(nsColor: iTunesTheme.lcdSubtext))
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }
                    HStack(spacing: 6) {
                        TransferProgressBar(fraction: tp.effectiveFraction, height: 7)
                        if let frac = tp.effectiveFraction {
                            Text("\(Int((frac * 100).rounded()))%")
                                .font(Font(iTunesTheme.text(10)))
                                .monospacedDigit()
                                .foregroundStyle(Color(nsColor: iTunesTheme.lcdSubtext))
                                .frame(minWidth: 28, alignment: .trailing)
                        }
                    }
                }
                .padding(.horizontal, 12)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if nowPlaying == nil {
                VStack(spacing: 3) {
                    Text(nowTitle)
                        .font(Font(iTunesTheme.text(12)))
                        .foregroundStyle(Color(nsColor: iTunesTheme.lcdText))
                    Text(nowArtist)
                        .font(Font(iTunesTheme.text(11)))
                        .foregroundStyle(Color(nsColor: iTunesTheme.lcdSubtext))
                }
                .lineLimit(1)
                .padding(.horizontal, 12)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                HStack(spacing: 0) {
                    LCDArtwork(image: nowArtwork)
                    VStack(spacing: 0) {
                        Text(nowTitle)
                            .font(Font(iTunesTheme.text(12)))
                            .foregroundStyle(Color(nsColor: iTunesTheme.lcdText))
                            .frame(height: 15)
                        Text(nowArtist.trimmingCharacters(in: .whitespaces).isEmpty ? " " : nowArtist)
                            .font(Font(iTunesTheme.text(11)))
                            .foregroundStyle(Color(nsColor: iTunesTheme.lcdSubtext))
                            .frame(height: 14)
                        timeRow
                            .frame(height: 13)
                    }
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .padding(.leading, 8)
                    .padding(.trailing, 2)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    upNextButton
                }
            }
        }
    }

    private var timeRow: some View {
        HStack(spacing: 5) {
            BarButton(symbol: repeatSymbol, help: repeatHelp, on: repeatMode != 0, size: 9, action: onRepeat)
            Text(elapsed)
                .frame(minWidth: 30, alignment: .trailing)
            LCDProgress(progress: progress, enabled: true, onSeek: onSeek)
            // Click to switch between time left and the song's length.
            Text(showTotal && !total.isEmpty ? total : remaining)
                .frame(minWidth: 34, alignment: .leading)
                .contentShape(Rectangle())
                .onTapGesture { showTotal.toggle() }
                .help(showTotal ? "Show time remaining" : "Show song length")
            BarButton(symbol: "shuffle", help: shuffle ? "Shuffle On" : "Shuffle Off", on: shuffle, size: 9, action: onShuffle)
        }
        .font(Font(iTunesTheme.text(10)))
        .monospacedDigit()
        .foregroundStyle(Color(nsColor: iTunesTheme.lcdSubtext))
    }

    private var upNextButton: some View {
        Button { showUpNext.toggle() } label: {
            Image(systemName: "list.bullet")
                .font(.system(size: 13, weight: .medium))
                .frame(width: 30, height: 44)
        }
        .buttonStyle(FlatGlyphStyle(on: showUpNext))
        .focusable(false)
        .help("Up Next")
        .popover(isPresented: $showUpNext, arrowEdge: .bottom) {
            UpNextList(tracks: upNext) { track in
                showUpNext = false
                onPlayUpNext(track)
            }
        }
    }

    // MARK: Sidebar

    private var sourceColumn: some View {
        SourceList(
            localFolderName: localFolderName,
            deviceName: deviceName,
            unmountedIPodName: unmountedIPodName,
            playlists: playlists,
            selection: $source,
            enabled: interactionsEnabled,
            onImportFiles: onImportFiles,
            onAddTracks: onAddTracks,
            onImportToLocal: onImportToLocal,
            onExportTracksToLocal: onExportTracksToLocal,
            onRename: onRenamePlaylist,
            onDeletePlaylist: onDeletePlaylist,
            onEject: onEject,
            onShowDiskModeHelp: onShowDiskModeHelp,
            onNewPlaylist: onNewPlaylist,
            onChooseMusicFolder: onChooseMusicFolder,
            onRevealMusicFolder: onRevealMusicFolder,
            onRefreshLocal: onRefreshLocal
        ).playPause(onToggle)
        .frame(width: 192)
        .background(Color(nsColor: iTunesTheme.sourceBackground))
    }

    // MARK: Songs

    /// Songs · Albums · Artists · Genres, centered over the list.
    private var viewSwitcher: some View {
        HStack(spacing: 4) {
            ForEach(BrowseMode.allCases, id: \.self) { item in
                Button {
                    if mode != item {
                        mode = item
                        browseValue = nil
                    }
                } label: {
                    Text(item.title)
                        .font(Font(iTunesTheme.text(11)))
                        .foregroundStyle(Color(white: 0.12))
                        .padding(.horizontal, 10)
                        .frame(height: 18)
                        .background {
                            if mode == item {
                                Capsule()
                                    .fill(LinearGradient(colors: [Color(white: 0.80), Color(white: 0.88)], startPoint: .top, endPoint: .bottom))
                                    .overlay(Capsule().strokeBorder(Color(white: 0.58), lineWidth: 0.8))
                                    .shadow(color: Color.white.opacity(0.9), radius: 0, x: 0, y: 1)
                            }
                        }
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
            }
        }
        .frame(maxWidth: .infinity)
        .frame(height: 26)
        .background(ChromeGradient(top: iTunesTheme.stripTop, bottom: iTunesTheme.stripBottom))
        .overlay(alignment: .bottom) {
            Rectangle().fill(Color(nsColor: iTunesTheme.headerLine)).frame(height: 1)
        }
    }

    private var browseChoices: [String] { mode.choices(in: tracks) }

    private var songColumn: some View {
        VStack(spacing: 0) {
            if let unmounted = unmountedIPodName, deviceName == nil {
                DiskModeBanner(
                    deviceName: unmounted,
                    onShowInstructions: onShowDiskModeHelp,
                    onCheckAgain: onCheckDevices
                )
            }
            viewSwitcher
            HStack(spacing: 0) {
                if mode != .songs {
                    FilterColumn(title: mode.singular, plural: mode.title, choices: browseChoices,
                                 selection: activeBrowseValue) { browseValue = $0 }
                        .id(mode) // fresh column (header, "All (n Albums)") per mode
                        .frame(width: 210)
                    Rectangle().fill(Color(nsColor: iTunesTheme.sourceEdge)).frame(width: 1)
                }
                songTable
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color.white)
    }

    private var songTable: some View {
        SongTable(
            tracks: shownTracks,
            selection: $selection,
            sortKey: sortKey,
            sortAscending: sortAscending,
            nowPlaying: nowPlaying,
            enabled: interactionsEnabled,
            emptyMessage: shownTracks.isEmpty && !tracks.isEmpty ? "No songs match." : emptyMessage,
            playlists: playlists,
            fileURL: fileURL,
            onSort: onSort,
            onImportFiles: { urls in
                if isLocalSource {
                    onImportToLocal(urls)
                } else {
                    let playlistID: UInt64? = {
                        if case .playlist(let id) = source { return id }
                        return nil
                    }()
                    onImportFiles(urls, playlistID)
                }
            },
            onRate: onRate,
            onGetInfo: onGetInfo,
            inPlaylist: {
                if case .playlist = source { return true }
                return false
            }(),
            isLocalSource: isLocalSource,
            deviceName: deviceName,
            onRemove: { ids in
                if case .playlist(let id) = source {
                    onRemoveFromPlaylist(id, ids)
                } else {
                    onRemoveFromLibrary(ids)
                }
            },
            onDeleteFromDevice: onRemoveFromLibrary,
            onExport: onExport,
            onCopyToLocalMusic: { ids in onExportTracksToLocal(Array(ids)) },
            onCopyToDevice: { urls, playlistID in onImportFiles(urls, playlistID) },
            onNewPlaylistWithFiles: onNewPlaylistWithFiles,
            onRevealInFinder: onRevealInFinder,
            onReencode: onReencode,
            onArtwork: onArtwork,
            onAddToPlaylist: onAddTracks,
            onNewPlaylist: onNewPlaylistWith,
            onPlay: onPlay,
            onToggle: onToggle,
            unchecked: unchecked,
            onScrub: onScrub,
            onTransferProgress: onTransferProgress
        )
    }

    private var statusLine: String {
        if let tp = transferProgress { return tp.detail }
        if !notice.isEmpty { return notice }
        if showCapacity && !isLocalSource {
            return "\(summary), \(LibrarySummary.bytePhrase(freeBytes)) free"
        }
        return summary
    }

    private var repeatSymbol: String { repeatMode == 2 ? "repeat.1" : "repeat" }

    private var repeatHelp: String {
        switch repeatMode {
        case 1: return "Repeat All"
        case 2: return "Repeat One"
        default: return "Repeat Off"
        }
    }

    // MARK: Status bar

    /// Add and action buttons under the sidebar, the library summary (or live
    /// transfer progress bar) centered.
    private var bottomBar: some View {
        ZStack {
            HStack(spacing: 8) {
                if let tp = transferProgress {
                    if let frac = tp.effectiveFraction {
                        TransferProgressBar(fraction: frac, height: 7)
                            .frame(width: 110)
                    } else {
                        ProgressView().controlSize(.mini)
                    }
                } else if isBusy {
                    ProgressView().controlSize(.mini)
                }
                Text(statusLine)
                    .font(Font(iTunesTheme.text(11)))
                    .foregroundStyle(notice.lowercased().contains("fail") && transferProgress == nil
                        ? Color(red: 0.55, green: 0.1, blue: 0.1)
                        : Color(white: 0.15))
                    .shadow(color: Color.white.opacity(0.6), radius: 0, x: 0, y: 1)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            .padding(.leading, 200)
            .padding(.trailing, 20)
            HStack(spacing: 2) {
                BarButton(symbol: "plus", help: "New Playlist", enabled: deviceName != nil && !isBusy, action: onNewPlaylist)
                Menu {
                    Button("New Playlist…", action: onNewPlaylist)
                        .disabled(deviceName == nil || isBusy)
                    Divider()
                    Button("Choose Music Folder…", action: onChooseMusicFolder)
                        .disabled(isBusy)
                    Button("Show Music Folder in Finder", action: onRevealMusicFolder)
                    Button("Refresh Music Folder", action: onRefreshLocal)
                        .disabled(isBusy)
                    Divider()
                    Button("How to Turn On Disk Mode…", action: onShowDiskModeHelp)
                    Button("Eject iPod", action: onEject)
                        .disabled(deviceName == nil || isBusy)
                } label: {
                    Image(systemName: "gearshape.fill")
                        .font(.system(size: 12))
                        .foregroundStyle(Color(nsColor: iTunesTheme.glyph))
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.visible)
                .fixedSize()
                .help("Actions")
                Spacer()
            }
            .padding(.leading, 8)
        }
        .frame(height: 24)
        .background(ChromeGradient(top: iTunesTheme.barTop, bottom: iTunesTheme.barBottom))
    }
}

/// The view switcher over the song list. Every mode but Songs adds a column
/// on the left that narrows the list to one album, artist or genre.
public enum BrowseMode: CaseIterable, Hashable, Sendable {
    case songs, albums, artists, genres

    var title: String {
        switch self {
        case .songs: return "Songs"
        case .albums: return "Albums"
        case .artists: return "Artists"
        case .genres: return "Genres"
        }
    }

    var singular: String {
        switch self {
        case .songs: return "Song"
        case .albums: return "Album"
        case .artists: return "Artist"
        case .genres: return "Genre"
        }
    }

    var key: KeyPath<Track, String>? {
        switch self {
        case .songs: return nil
        case .albums: return \.album
        case .artists: return \.artist
        case .genres: return \.genre
        }
    }

    /// The albums / artists / genres to choose from, sorted like Finder.
    public func choices(in tracks: [Track]) -> [String] {
        guard let key else { return [] }
        return Array(Set(tracks.map { $0[keyPath: key] })).sorted {
            $0.localizedStandardCompare($1) == .orderedAscending
        }
    }

    /// `value` if it still narrows the list (a search or delete can remove it).
    public func activeValue(_ value: String?, in tracks: [Track]) -> String? {
        guard let value, let key, tracks.contains(where: { $0[keyPath: key] == value }) else { return nil }
        return value
    }

    /// The songs shown for this mode and chosen value.
    public func filter(_ tracks: [Track], value: String?) -> [Track] {
        guard let key, let v = activeValue(value, in: tracks) else { return tracks }
        return tracks.filter { $0[keyPath: key] == v }
    }
}

/// Round search field from the iTunes 11 toolbar.
struct CapsuleSearchField: View {
    @Binding var text: String

    var body: some View {
        HStack(spacing: 4) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(Color(white: 0.35))
            TextField("Search Library", text: $text)
                .textFieldStyle(.plain)
                .font(Font(iTunesTheme.text(11)))
                .foregroundStyle(Color(white: 0.1))
            if !text.isEmpty {
                Button { text = "" } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 11))
                        .foregroundStyle(Color(white: 0.55))
                }
                .buttonStyle(.plain)
                .help("Clear")
            }
        }
        .padding(.horizontal, 8)
        .frame(height: 21)
        .background(Capsule().fill(Color.white))
        .overlay(
            Capsule().strokeBorder(
                LinearGradient(colors: [Color(white: 0.45), Color(white: 0.62)], startPoint: .top, endPoint: .bottom),
                lineWidth: 1)
        )
        .overlay(alignment: .top) {
            // Faint inner shadow along the top edge.
            Capsule().stroke(Color.black.opacity(0.10), lineWidth: 1).offset(y: 1).mask(Capsule())
        }
        .shadow(color: Color.white.opacity(0.8), radius: 0, x: 0, y: 1)
    }
}

/// The Up Next popover: the songs that will play after this one.
struct UpNextList: View {
    var tracks: [Track]
    var onPlay: (Track) -> Void

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text("Up Next")
                    .font(Font(iTunesTheme.bold(12)))
                Spacer()
                Text(tracks.isEmpty ? "" : "\(tracks.count) song\(tracks.count == 1 ? "" : "s")")
                    .font(Font(iTunesTheme.text(11)))
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 12)
            .frame(height: 30)
            Divider()
            if tracks.isEmpty {
                Text("No songs are queued.")
                    .font(Font(iTunesTheme.text(11)))
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, minHeight: 60)
            } else {
                ScrollView {
                    LazyVStack(spacing: 0) {
                        ForEach(Array(tracks.prefix(100).enumerated()), id: \.offset) { index, track in
                            Button { onPlay(track) } label: {
                                HStack(spacing: 8) {
                                    VStack(alignment: .leading, spacing: 1) {
                                        Text(track.title)
                                            .font(Font(iTunesTheme.text(11)))
                                            .foregroundStyle(Color(white: 0.1))
                                        Text(track.artist.isEmpty ? " " : track.artist)
                                            .font(Font(iTunesTheme.text(10)))
                                            .foregroundStyle(Color(white: 0.45))
                                    }
                                    .lineLimit(1)
                                    Spacer(minLength: 4)
                                    Text(Self.time(track.lengthMS))
                                        .font(Font(iTunesTheme.text(10)))
                                        .monospacedDigit()
                                        .foregroundStyle(Color(white: 0.45))
                                }
                                .padding(.horizontal, 12)
                                .frame(height: 34)
                                .background(index % 2 == 1 ? Color(nsColor: iTunesTheme.stripe) : Color.white)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .help("Play \(track.title)")
                        }
                    }
                }
                .frame(maxHeight: 340)
            }
        }
        .frame(width: 300)
        .background(Color.white)
    }

    static func time(_ ms: UInt32) -> String {
        let s = Int(ms / 1000)
        return String(format: "%d:%02d", s / 60, s % 60)
    }
}

extension SourceList {
    /// Space in the sidebar plays/pauses.
    func playPause(_ action: @escaping () -> Void) -> SourceList {
        var copy = self
        copy.onPlayPause = action
        return copy
    }
}
