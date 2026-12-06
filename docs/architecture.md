# Architecture

## Layers

```
 theme (Godot script/scene, a FormaTheme)  ◀──draws──  Forma's shell (godot/shell)
                                                          │ calls, signals
                                                          ▼
                                     forma-godot (GDExtension: `Core`)  ──▶  forma-core
                                                                               │
                     Batocera: es_systems.cfg, gamelist.xml, batocera.conf  ◀──┤
                     emulatorlauncher, mpv                                  ◀──┘
```

- **forma-core** owns every decision that is not about a window: parsing Batocera's files,
  the SQLite library index, the hierarchy engine, scraping, achievements, building
  `emulatorlauncher` commands and normalising gamepad input. It depends on no UI, so it is
  testable anywhere.
- **forma-godot** is the bridge: the core as a Godot extension (the `Core` singleton), its
  answers as Godot values and its events as signals. Slow calls run as tasks, off Godot's thread.
- **The shell** (`godot/shell`) is Forma's own UI, the same in every theme: the loading screen,
  the Start and Select menus and every page under them, launching, the video player's place, the
  status, the button hints, the screensaver. All input goes to it first.
- **A theme** draws the browsing (the levels of groups, a group's games) through the
  `FormaTheme` contract ([theme authoring](theme-authoring.md)). Plain is built in; others are
  Godot packs installed as add-ons.

## The library database

SQLite (WAL) is Forma's **primary store**. Boot reads it directly, so the UI appears without
parsing any XML. `gamelist.xml` is not the store, for four reasons: it has to be parsed in full
per system before anything shows, it has no indexes for grouping or search, every change
rewrites the whole file, and it has nowhere to keep Forma's own data (RetroAchievements ids,
ROM hashes, playtime, custom collections).

Data flows in from three sources, and each field records which one set it:

| Source                                       | How it arrives                                                     | Precedence |
| -------------------------------------------- | ------------------------------------------------------------------ | ---------- |
| The user, in Forma                           | Favourites, collections, settings                                  | highest    |
| External import ([format](import-format.md)) | Versioned JSON Lines dropped in a watched folder, e.g. RetroWorker | middle     |
| `gamelist.xml` (#9)                          | Whatever Batocera's or any other scraper wrote                     | lowest     |

- **Batocera's files are read, never owned.** Batocera, Skraper and other scrapers keep writing
  `gamelist.xml`; Forma re-imports only the files that changed (#55 watches for them).
- **RetroWorker feeds the richer route.** It can export what `gamelist.xml` cannot carry —
  notably the ROM hashes it already computes for RetroAchievements, so a device never has to
  re-hash its library. The import format is a documented contract, not shared code, so the
  two projects stay independent.
- **Write-back is optional and later** (#58, M3): favourites and play stats only, atomically,
  so EmulationStation still sees them when it is the fallback.

Forma still launches through Batocera's own `emulatorlauncher`.

### Into memory first

Before anything else touches the disk, Forma reads `library.db` and its WAL once, start to end
(`forma_core::warm_library`), and again after each game in the background. On a Pi 5 with the
library on a USB hard disk, the same list query took 43 ms with the file in memory, 1.4 s
without, and 8 s without while big files were read off the same disk; in memory, other reads of
the disk made no difference. The read-ahead (39 MB) takes ~0.2 s; the theme was ready 2.5 s
after a cold start instead of 24 s. `examples/bench_browse` times every view against a real
library file.

### Staying current

Boot reads the database as it is; a background thread (`forma_core::sync`) then reconciles it
with the disk on its own connection, which WAL lets run alongside the UI's reads. After that it
follows changes:

- A file watcher (inotify on Batocera) says **where** something changed, so only that system's
  folder is rescanned. A change to `es_systems*.cfg` or a new folder in `roms/` triggers a full
  refresh and re-watches.
- Changes are merged until 500 ms of quiet (at most 5 s), so a scraper writing thousands of
  images causes one refresh, not thousands.
- Every refresh reports `changed_systems`; an empty list means the UI has nothing to redraw.
- A full rescan every 5 minutes catches what no watcher reported. Network shares rarely
  report changes made by another machine.

### Artwork

Themes ask for images at the width they show them (`Core.art(game, kind, width)`). Forma snaps that up to one of a
few sizes (160–1280 px), makes a resized copy on a single background thread (JPEG, or PNG when
the art has transparency), and serves the original until the copy exists. Copies are keyed by
the source's path, size and modification time, and live in `/userdata/system/forma/cache/thumbs`,
safe to delete. The cache is capped at 2 GB, and a copy served is marked used (at most once a
day), so eviction removes the least recently used: at 512 MB with the oldest-made evicted, a Pi's
library thrashed, each list pushing out copies the next one made again. WebP would be smaller, but the
pure-Rust encoder only writes lossless WebP, which is larger than JPEG for box art.

### Measured

`cargo run --release -p forma-core --example bench_library` generates 10 systems × 2,000 games
with full gamelists and times what a user feels. On an Apple M-series laptop, 2026-10-30:

| Operation                                  |   Time |
| ------------------------------------------ | -----: |
| First import (scan + parse every gamelist) | 1.19 s |
| Refresh with nothing changed (scan only)   |  98 ms |
| Cold boot to the first list (2,000 games)  |  14 ms |
| Search, top 50                             | 2–4 ms |

The first import was 3.2 s while the search index was kept up by triggers; maintaining it from
code, only for games whose searchable text changed, cut it to 1.19 s. Expect a Raspberry Pi to be
several times slower: the spike (#39) measures it on real hardware. Cold boot is the number that
matters most and is independent of library size, since it reads one system's rows.

## Offline first

Everything works without the internet; online features add to it when there is a connection.

- **Nothing waits on the network.** Forma's HTTP clients go through `net::Gated`, which asks the
  status check (connman, every 5 s) before each request. With no internet, requests fail at once
  and callers serve what they stored (`stale: true`). "Unknown" (not a Batocera box, or not
  checked yet) counts as online.
- **Stored first, refreshed after.** Answers from services (RetroAchievements, the netplay lobby,
  catalogues) are kept on disk. A UI call is answered from that copy; when it is old and the box
  is online, a background fetch updates it and a signal tells the UI. Only something never fetched waits for the network.
- **Computed once.** What takes long (file hashes, LaunchBox matches) is worked out once, at a
  natural moment (a file change, a scrape), stored, and read from then on.

## Input

Gamepads are read in Rust (gilrs, using SDL's controller database and Batocera's own pad
mappings) and handed to Godot as its input actions, so the pad works the same in every theme and
menu. `confirm`/`back` swap for a Nintendo layout.

The left stick acts as a D-pad, with a press threshold above its release threshold so a stick
resting near the edge does not flicker. Held directions repeat after 400 ms, every 80 ms.
Input pauses while a game runs, since the emulator owns the controllers then.
