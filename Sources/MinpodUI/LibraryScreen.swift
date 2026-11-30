import SwiftUI
import AppKit
import MinpodKit

public struct iTunesSearchField: NSViewRepresentable {
    @Binding var text: String

    public init(text: Binding<String>) { _text = text }

    public func makeCoordinator() -> Coordinator { Coordinator(text: $text) }

    public func makeNSView(context: Context) -> NSSearchField {
        let field = NSSearchField()
        field.placeholderString = ""
        field.controlSize = .small
        field.focusRingType = .none
        field.font = iTunesTheme.text(11)
        field.sendsSearchStringImmediately = true
        field.sendsWholeSearchString = false
        field.target = context.coordinator
        field.action = #selector(Coordinator.submit(_:))
        NotificationCenter.default.addObserver(
            context.coordinator,
            selector: #selector(Coordinator.edited(_:)),
            name: NSControl.textDidChangeNotification,
            object: field
        )
        return field
    }

    public func updateNSView(_ nsView: NSSearchField, context: Context) {
        context.coordinator.text = $text
        if nsView.stringValue != text { nsView.stringValue = text }
    }

    public final class Coordinator: NSObject {
        var text: Binding<String>
        init(text: Binding<String>) { self.text = text }
        @objc func edited(_ note: Notification) {
            guard let field = note.object as? NSSearchField else { return }
            if field.stringValue != text.wrappedValue { text.wrappedValue = field.stringValue }
        }
        @objc func submit(_ sender: NSSearchField) {
            if sender.stringValue != text.wrappedValue { text.wrappedValue = sender.stringValue }
        }
    }
}


public struct WindowChrome: NSViewRepresentable {
    public init() {}

    public func makeNSView(context: Context) -> NSView {
        let view = NSView(frame: .zero)
        DispatchQueue.main.async { Self.apply(view.window) }
        return view
    }

    public func updateNSView(_ nsView: NSView, context: Context) {
        DispatchQueue.main.async { Self.apply(nsView.window) }
    }

    static func apply(_ window: NSWindow?) {
        guard let window else { return }
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.styleMask.insert(.fullSizeContentView)
        window.isMovableByWindowBackground = true
        window.appearance = NSAppearance(named: .aqua)
        window.titlebarSeparatorStyle = .none
        window.backgroundColor = NSColor(calibratedWhite: 0.74, alpha: 1)
        window.title = "Minpod"
    }
}

/// The classic iTunes window: transport and LCD on top, source list, song table, capacity bar.
public struct LibraryScreen: View {
    public var deviceName: String?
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
    public var interactionsEnabled: Bool
    public var audioBytes: Int64
    public var otherBytes: Int64
    public var freeBytes: Int64
    public var showCapacity: Bool
    public var emptyMessage: String
    public var fileURL: (Track) -> URL?
    public var onSort: (String, Bool) -> Void
    public var onImportFiles: ([URL], UInt64?) -> Void
    public var onAddTracks: (UInt64, [UInt32]) -> Void
    public var onRate: (UInt32, Int) -> Void
    public var onGetInfo: (Track) -> Void
    public var onRemoveFromLibrary: (Set<UInt32>) -> Void
    public var onRemoveFromPlaylist: (UInt64, Set<UInt32>) -> Void
    public var onExport: (Set<UInt32>) -> Void
    public var onReencode: (Set<UInt32>) -> Void
    public var onArtwork: (UInt32) -> Void
    public var onNewPlaylistWith: ([UInt32]) -> Void
    public var onRenamePlaylist: (UInt64) -> Void
    public var onDeletePlaylist: (UInt64) -> Void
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
    @State private var showBrowser = false
    @State private var browseGenre: String?
    @State private var browseArtist: String?
    @State private var browseAlbum: String?

    public init(
        deviceName: String?,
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
        interactionsEnabled: Bool,
        audioBytes: Int64,
        otherBytes: Int64,
        freeBytes: Int64,
        showCapacity: Bool,
        emptyMessage: String,
        fileURL: @escaping (Track) -> URL?,
        onSort: @escaping (String, Bool) -> Void,
        onImportFiles: @escaping ([URL], UInt64?) -> Void,
        onAddTracks: @escaping (UInt64, [UInt32]) -> Void,
        onRate: @escaping (UInt32, Int) -> Void,
        onGetInfo: @escaping (Track) -> Void,
        onRemoveFromLibrary: @escaping (Set<UInt32>) -> Void,
        onRemoveFromPlaylist: @escaping (UInt64, Set<UInt32>) -> Void,
        onExport: @escaping (Set<UInt32>) -> Void,
        onReencode: @escaping (Set<UInt32>) -> Void,
        onArtwork: @escaping (UInt32) -> Void,
        onNewPlaylistWith: @escaping ([UInt32]) -> Void,
        onRenamePlaylist: @escaping (UInt64) -> Void,
        onDeletePlaylist: @escaping (UInt64) -> Void,
        onPlay: @escaping (Track) -> Void,
        onToggle: @escaping () -> Void,
        onPrevious: @escaping () -> Void,
        onNext: @escaping () -> Void,
        onSeek: @escaping (Double) -> Void,
        onEject: @escaping () -> Void,
        onNewPlaylist: @escaping () -> Void,
        volume: Double,
        onVolume: @escaping (Double) -> Void,
        unchecked: Binding<Set<UInt32>>
    ) {
        self.deviceName = deviceName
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
        self.interactionsEnabled = interactionsEnabled
        self.audioBytes = audioBytes
        self.otherBytes = otherBytes
        self.freeBytes = freeBytes
        self.showCapacity = showCapacity
        self.emptyMessage = emptyMessage
        self.fileURL = fileURL
        self.onSort = onSort
        self.onImportFiles = onImportFiles
        self.onAddTracks = onAddTracks
        self.onRate = onRate
        self.onGetInfo = onGetInfo
        self.onRemoveFromLibrary = onRemoveFromLibrary
        self.onRemoveFromPlaylist = onRemoveFromPlaylist
        self.onExport = onExport
        self.onReencode = onReencode
        self.onArtwork = onArtwork
        self.onNewPlaylistWith = onNewPlaylistWith
        self.onRenamePlaylist = onRenamePlaylist
        self.onDeletePlaylist = onDeletePlaylist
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
    }

    private var shownTracks: [Track] {
        guard showBrowser else { return tracks }
        return tracks.filter { track in
            (browseGenre == nil || track.genre == browseGenre)
                && (browseArtist == nil || track.artist == browseArtist)
                && (browseAlbum == nil || track.album == browseAlbum)
        }
    }

    public var body: some View {
        VStack(spacing: 0) {
            titleRow
            controlRow
            Rectangle().fill(Color.black.opacity(0.35)).frame(height: 1)
            Rectangle().fill(Color.white.opacity(0.55)).frame(height: 1)
            HStack(spacing: 0) {
                sourceColumn
                Rectangle().fill(Color(white: 0.45)).frame(width: 1)
                songColumn
            }
            Rectangle().fill(Color.black.opacity(0.28)).frame(height: 1)
            statusBar
        }
        .background(WindowChrome())
        .background(BrushedMetal())
        .preferredColorScheme(.light)
    }

    private var titleRow: some View {
        Text("Minpod")
            .font(Font(iTunesTheme.bold(13)))
            .foregroundStyle(Color(white: 0.15))
            .frame(maxWidth: .infinity)
            .frame(height: 26)
    }

    private var controlRow: some View {
        ZStack {
            HStack(alignment: .center) {
                transport
                Spacer(minLength: 12)
                searchCluster
            }
            lcd
                .frame(maxWidth: 380)
                .padding(.horizontal, 150)
        }
        .padding(.horizontal, 10)
        .padding(.bottom, 6)
        .frame(height: 62)
    }

    private var transport: some View {
        VStack(spacing: 3) {
            HStack(spacing: 3) {
                RoundMetalButton(symbol: "backward.fill", help: "Previous", action: onPrevious)
                RoundMetalButton(symbol: isPlaying ? "pause.fill" : "play.fill", help: isPlaying ? "Pause" : "Play", action: onToggle)
                RoundMetalButton(symbol: "forward.fill", help: "Next", action: onNext)
            }
            VolumeSlider(volume: volume, onChange: onVolume)
        }
        .frame(width: 130, alignment: .leading)
    }

    private var lcd: some View {
        VStack(spacing: 1) {
            if nowPlaying == nil {
                Text(deviceName ?? "Minpod")
                    .font(Font(iTunesTheme.bold(13)))
                    .foregroundStyle(Color(nsColor: iTunesTheme.lcdText))
                    .lineLimit(1)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                Text(nowTitle)
                    .font(Font(iTunesTheme.bold(12)))
                    .foregroundStyle(Color(nsColor: iTunesTheme.lcdText))
                    .lineLimit(1)
                Text("Elapsed Time: \(elapsed)")
                    .font(Font(iTunesTheme.text(11)))
                    .foregroundStyle(Color(nsColor: iTunesTheme.lcdText))
                    .lineLimit(1)
                LCDSlider(progress: progress, enabled: true, onSeek: onSeek)
            }
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 4)
        .frame(height: 48)
        .background(
            LinearGradient(
                colors: [
                    Color(red: 0.90, green: 0.91, blue: 0.78),
                    Color(red: 0.82, green: 0.84, blue: 0.70)
                ],
                startPoint: .top, endPoint: .bottom
            )
        )
        .clipShape(Capsule())
        .overlay(Capsule().stroke(Color.black.opacity(0.35), lineWidth: 1))
        .shadow(color: .white.opacity(0.7), radius: 0, y: 1)
    }

    private var searchCluster: some View {
        HStack(alignment: .top, spacing: 8) {
            VStack(spacing: 1) {
                iTunesSearchField(text: $search)
                    .frame(width: 148, height: 22)
                Text("Search")
                    .font(Font(iTunesTheme.text(9)))
                    .foregroundStyle(Color(white: 0.2))
            }
            VStack(spacing: 1) {
                Button {
                    showBrowser.toggle()
                    if !showBrowser {
                        browseGenre = nil
                        browseArtist = nil
                        browseAlbum = nil
                    }
                } label: {
                    BrowseEye(on: showBrowser)
                }
                .buttonStyle(.plain)
                .help("Browse")
                Text("Browse")
                    .font(Font(iTunesTheme.text(9)))
                    .foregroundStyle(Color(white: 0.2))
            }
        }
    }

    private var columnHeader: some View {
        Text("Source")
            .font(Font(iTunesTheme.text(11)))
            .foregroundStyle(Color(white: 0.15))
            .frame(maxWidth: .infinity)
            .frame(height: 19)
            .background(
                LinearGradient(
                    colors: [Color(nsColor: iTunesTheme.headerTop), Color(nsColor: iTunesTheme.headerBottom)],
                    startPoint: .top, endPoint: .bottom
                )
            )
            .overlay(alignment: .bottom) {
                Rectangle().fill(Color(nsColor: iTunesTheme.headerLine)).frame(height: 1)
            }
    }

    private var sourceColumn: some View {
        VStack(spacing: 0) {
            columnHeader
            SourceList(
                deviceName: deviceName,
                playlists: playlists,
                selection: $source,
                enabled: interactionsEnabled,
                onImportFiles: onImportFiles,
                onAddTracks: onAddTracks,
                onRename: onRenamePlaylist,
                onDeletePlaylist: onDeletePlaylist
            )
        }
        .frame(width: 188)
        .background(Color.white)
    }

    private var songColumn: some View {
        VStack(spacing: 0) {
            if showBrowser {
                BrowserBar(tracks: tracks, genre: $browseGenre, artist: $browseArtist, album: $browseAlbum)
                Rectangle().fill(Color(white: 0.65)).frame(height: 1)
            }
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
                    let playlistID: UInt64? = {
                        if case .playlist(let id) = source { return id }
                        return nil
                    }()
                    onImportFiles(urls, playlistID)
                },
                onRate: onRate,
                onGetInfo: onGetInfo,
                inPlaylist: {
                    if case .playlist = source { return true }
                    return false
                }(),
                onRemove: { ids in
                    if case .playlist(let id) = source {
                        onRemoveFromPlaylist(id, ids)
                    } else {
                        onRemoveFromLibrary(ids)
                    }
                },
                onDeleteFromDevice: onRemoveFromLibrary,
                onExport: onExport,
                onReencode: onReencode,
                onArtwork: onArtwork,
                onAddToPlaylist: onAddTracks,
                onNewPlaylist: onNewPlaylistWith,
                onPlay: onPlay,
                onToggle: onToggle,
                unchecked: unchecked
            )
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color.white)
    }

    private var statusLine: String {
        if showCapacity {
            return "\(summary), \(LibrarySummary.bytePhrase(freeBytes)) free"
        }
        return summary
    }

    private var statusBar: some View {
        ZStack {
            HStack(spacing: 6) {
                if isBusy { ProgressView().controlSize(.mini) }
                Text(statusLine)
                    .font(Font(iTunesTheme.text(11)))
                    .foregroundStyle(Color(white: 0.12))
                    .lineLimit(1)
                if !notice.isEmpty {
                    Text(notice)
                        .font(Font(iTunesTheme.text(11)))
                        .foregroundStyle(notice.lowercased().contains("fail") ? Color(red: 0.55, green: 0.1, blue: 0.1) : Color(white: 0.28))
                        .lineLimit(1)
                }
            }
            HStack {
                SquareMetalButton(symbol: "plus", help: "New Playlist", action: onNewPlaylist)
                    .disabled(deviceName == nil || isBusy)
                Spacer()
                if deviceName != nil {
                    SquareMetalButton(symbol: "eject.fill", help: "Eject iPod", action: onEject)
                        .disabled(isBusy)
                }
            }
        }
        .padding(.horizontal, 8)
        .frame(height: 32)
    }
}
