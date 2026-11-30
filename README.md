<div align="center">

<img src="assets/cover.png" width="280" alt="Minpod" />

# Minpod

**A macOS music manager for your click-wheel iPod that looks and works like iTunes 11 — no iTunes required.**

</div>

<p align="center">
  <img src="assets/screenshot.png" width="820" alt="Minpod window: transport controls and display on top, iPod and playlists in the sidebar, song list on the right" />
</p>

---

## About

Minpod brings your old iPod back to life on modern macOS. It talks to the iPod's
own `iTunesDB` database directly, so you can add songs (with album art), manage
playlists, edit song info, and remove or copy songs back to your Mac — all
without iTunes. It **adds** to the library already on your iPod instead of
wiping it, and recomputes the device checksum so the iPod accepts every change.

The window is modeled on iTunes 11: transport controls and a silver display
along the top, your iPod and its playlists in the sidebar, and a sortable song
list with a Songs · Albums · Artists · Genres switcher.

Supports the iPod Video (5G/5.5G), iPod Classic (all generations), and iPod
nano (1G–4G).

## Download

1. Download **`Minpod.dmg`** from the [latest release](https://github.com/samirspatel/minpod/releases/latest).
2. Open it and drag **Minpod** into **Applications**.

> [!IMPORTANT]
> Minpod is **not notarized**, so on first launch macOS says *"Minpod is
> damaged"* or *"cannot be opened because Apple cannot check it."* That's
> expected. Run this once in Terminal, then open Minpod normally:
>
> ```bash
> xattr -dr com.apple.quarantine /Applications/Minpod.app
> ```
>
> Or open it once, then go to **System Settings → Privacy & Security** and click
> **Open Anyway**.

The first time Minpod writes to the iPod, macOS asks to allow access to files on
a removable volume — **click Allow**. (Minpod isn't sandboxed, so it can read
and write the iPod.)

Requires macOS 14 Sonoma or later.

## Getting started

1. Connect your iPod with **disk use enabled**. Minpod finds it automatically
   and lists its songs.
2. Add music: drag files or whole folders onto the window, or choose
   **File ▸ Add to Library…** (⌘O).
3. Organize: make playlists with **+** (or ⌘N), drag songs onto a playlist,
   edit info with **Get Info** (⌘I), and rate songs.
4. Click the **eject** button next to the iPod (or ⌘E) before unplugging. The
   iPod reloads its database and the changes appear. (If they don't show right
   away, a hard reset — hold Menu + Select — forces the reload.)

> [!TIP]
> Set the iPod to **manually manage music** in Finder, and don't let Finder or
> the Music app sync it — a sync can replace everything Minpod added.

## Features

- **Add songs** — drag files or folders onto the window or a playlist, or use
  File ▸ Add to Library. Folders are added recursively, and songs already on the
  iPod are skipped.
- **Format conversion** — FLAC and other formats the iPod can't play, and
  hi-res audio above 48 kHz, are converted to AAC on the way in. Files that
  aren't playable audio are skipped.
- **Album art** — embedded covers are converted to the iPod's thumbnail formats
  and shown on the device. You can also set a cover from any image.
- **Playlists** — create, rename, delete, and add or remove songs.
- **Song info** — edit title, artist, album, genre, and star rating.
- **Remove and export** — delete songs (and their files) from the iPod, or copy
  songs back to your Mac by exporting or dragging them to Finder.
- **Browse and search** — sort by any column, search the library, or switch to
  Albums, Artists, or Genres to narrow the list.
- **Playback** — play songs straight from the iPod with shuffle, repeat, an Up
  Next queue, and keyboard scrubbing. Untick a song to skip it while playing in
  Minpod (this isn't saved to the iPod).
- **Capacity** — the status bar shows song count, total time, size, and free
  space.
- **Safe writes** — before every change the database is backed up (Minpod
  keeps the original from before its first change plus the three most recent,
  as `iTunesDB.minpod-backup*` in `iPod_Control/iTunes`), then written in one
  step with the device checksum recomputed so the iPod accepts it. Minpod only
  ever deletes song files inside `iPod_Control/Music`, and on iPods with a
  checksum it confirms it has the right device ID before writing anything.
- **Play counts** — plays, skips and ratings the iPod recorded are folded into
  the library before songs are removed, as iTunes did.

## Keyboard shortcuts

| Key | Action |
| --- | --- |
| ↑ / ↓ | Select the previous / next song |
| Shift ↑ / ↓ | Extend or shrink the selection |
| → / ← | Tap: jump 5 seconds. Hold: scrub silently, faster the longer you hold |
| Space | Play / pause (from the song list or the sidebar) |
| Return | Play the selected song |
| ⌘O | Add to Library… |
| ⌘N | New playlist |
| ⌘I | Get Info |
| ⌘A | Select all |
| Delete | Remove the selection (from a playlist, or from the iPod in the library) |
| ⌥ Delete | Delete the selection from the iPod, even inside a playlist |
| ⌘E | Eject the iPod |

In the display, click the remaining time to switch to the song's length, and
click **☰** to see Up Next. Click a song's checkbox to skip it during
playback; to check or uncheck several songs, select them and use the
right-click menu.

## Supported iPods

| Model | Checksum | Status |
| --- | --- | --- |
| iPod Video (5G / 5.5G) | none | ✅ |
| iPod nano 1G / 2G | none | ✅ |
| iPod nano 3G / 4G | hash58 | ✅ |
| iPod Classic (all generations) | hash58 | ✅ |
| iPod nano 5G+ / Touch / iPhone | hash72 / hashAB | ❌ not supported |

## Build from source

Requires macOS 14+ and Xcode (or the Swift 6 toolchain).

```bash
git clone https://github.com/samirspatel/minpod.git
cd minpod
make run      # build and open the app
make dmg      # build, package and verify build/Minpod.dmg
```

| Command | What it does |
| --- | --- |
| `make build` | Compile the debug app |
| `make run` | Build and open the window |
| `make test` | Run the test suite |
| `make release` | Compile the optimized app |
| `make app` | Assemble `build/Minpod.app` |
| `make open` | Build the `.app` and open it |
| `make dmg` | Build `build/Minpod.dmg` and check that it mounts, holds a signed app of the right version, and has the Applications shortcut |
| `make release-github` | Run the tests, build the DMG, tag `v<VERSION>`, push, and publish a GitHub release with the DMG attached (`NOTES=file` for custom notes) |
| `make doctor` | Scan a connected iPod and report what Minpod sees (`ARGS="…"` forwarded) |
| `make icon SRC=image.png` | Rebuild the app icon |
| `make clean` | Remove build products |

### Testing against a real iPod's database

`make test` runs the unit and UI tests. The end-to-end tests in
`Tests/MinpodKitTests/DeviceCopyTests.swift` run every kind of change Minpod
makes (add, convert, playlists, edit, export, remove) against a **copy** of a
real iPod's database and check the result after each step. Copy the iPod's
`iPod_Control/iTunes/iTunesDB` and `iPod_Control/Device` folder into a folder
laid out the same way, then:

```bash
MINPOD_IPOD_COPY=/path/to/copy swift test --filter DeviceCopyTests
```

Each test works on a fresh copy of that folder, so neither it nor the iPod is
changed. Without the variable these tests are skipped.

### Releasing

The version lives in the [`VERSION`](VERSION) file. To ship a release, bump it,
commit on `main`, then run `make release-github`. You need the
[GitHub CLI](https://cli.github.com) signed in (`gh auth login`).

### Project layout

| Path | Contents |
| --- | --- |
| `Sources/MinpodKit` | iTunesDB parser and writer, checksums, artwork, device detection, sync |
| `Sources/MinpodUI` | The iTunes 11 style window: toolbar, sidebar, song list |
| `Sources/Minpod` | The app: state, playback, menus |
| `Sources/MinpodDoctor` | Command-line diagnostics for a connected iPod |
| `Tests` | Database round-trip and end-to-end write tests, drag and drop, keyboard and sidebar tests |
| `scripts` | App bundling, DMG, release, and icon scripts |

## How it works

Putting a song on a click-wheel iPod is much more than copying a file. Minpod
reproduces what iTunes used to do:

- **iTunesDB engine** — a byte-exact parser and writer for the `iTunesDB` chunk
  format. It checks that it can round-trip the device's real database exactly
  before it ever writes.
- **hash58 checksum** — iPod Classic and nano 3G+ reject a database whose
  checksum doesn't match. Minpod recomputes the HMAC-SHA1 checksum keyed by the
  device's FireWire GUID.
- **Browse indices** — the iPod builds its Songs / Artists / Albums menus from
  sort indices (mhod 52/53) on the master playlist, which Minpod regenerates on
  every change.
- **Both master playlists** — the library playlist is stored in two places;
  Minpod keeps both in sync so added songs actually appear.
- **Artwork** — covers are scaled and converted to RGB565 thumbnails, appended
  to the `.ithmb` files, and linked into the `ArtworkDB`.

## Limitations

- hash72 / hashAB devices (nano 5G+, Touch, iPhone) aren't supported.
- Smart playlists aren't supported.
- An iPod with **no songs at all** (for example, one just restored) can't be
  filled by Minpod yet: it copies the layout of a song already on the iPod. Add
  one song with Finder or iTunes first. For the same reason Minpod won't remove
  the last song on an iPod.
- Albums, Artists and Genres narrow the list by name; there's no album-art grid.
- ← / → scrub through the playing song (iTunes used them for previous/next).
- Minpod isn't notarized (see [Download](#download)).

## Acknowledgements

Minpod is a fork of [moerdowo/Minpod](https://github.com/moerdowo/Minpod). The
iTunesDB / ArtworkDB format details and the hash58 algorithm are based on the
work of the [libgpod](https://gitlab.gnome.org/GNOME/libgpod) project.

iPod and iTunes are trademarks of Apple. Minpod is not affiliated with or
endorsed by Apple.

## License

Released under the [MIT License](LICENSE).
