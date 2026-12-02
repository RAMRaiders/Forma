<p align="center">
  <img src="crates/forma-app/boot/forma-logo.svg" alt="Forma" width="96">
</p>

<h1 align="center">Forma</h1>

<p align="center">
  <strong>A modern frontend for <a href="https://batocera.org/">Batocera</a>, built to replace EmulationStation.</strong><br>
  Fast on a Raspberry Pi 5, offline first, and themed any way you like.
</p>

> **Status: early development.** Forma runs as the daily frontend on a Raspberry Pi 5 and is
> being made to run flawlessly there and on PCs ([#316](https://github.com/RAMRaiders/Forma/issues/316)).
> Its UI renderer is being measured against a Godot 4 alternative
> ([#322](https://github.com/RAMRaiders/Forma/issues/322)). Follow along on the
> [Forma Roadmap](https://github.com/orgs/RAMRaiders/projects/5).

## Why Forma

EmulationStation themes are XML layouts with a fixed set of elements, and the library is organised
one way: system, then games. Forma keeps everything Batocera already does well (its systems,
`gamelist.xml` and `emulatorlauncher`) and replaces the part you look at and use.

- **Forma is the skeleton, themes are the look.** Menus, settings, scraping and every feature
  live in Forma, the same in every theme. A theme decides how it all looks and moves, so
  switching themes never strands you.
- **Offline first.** Everything works without the internet. Nothing ever waits on the network;
  online features (achievements, netplay, scraping, updates) join in when there is a connection.
- **Your library, your way.** Browse by console, handheld, computer, maker, genre, year,
  collections, favourites, last played or recommended, or define your own views in JSON.
- **RetroAchievements and netplay** built in: progress and badges per game, unlocks after a
  session, hosting and joining rooms.
- **Scraping built in.** ScreenScraper, TheGamesDB, IGDB, MobyGames, SteamGridDB, ArcadeDB,
  LaunchBox and libretro thumbnails, written where EmulationStation expects them. You choose the
  sources and the media.
- **Add-ons.** Scrapers, web radios and menu pages, installed from Forma's catalogue in its
  menu, sandboxed to what they declare. Installing from anywhere, after a clear warning, is
  planned ([#76](https://github.com/RAMRaiders/Forma/issues/76)).
- **Computed once, stored.** File hashes, matches and online answers are worked out once and
  kept, so the menus only read stored results.
- **Batocera stays in charge of games.** Games launch through `emulatorlauncher`, so emulator
  settings, per-game overrides, shaders and RetroArch achievements keep working.

It also brings its own controller and Bluetooth pages, network settings, Batocera updates,
multiple users with their own saves, collections, magazines, menu music and a screensaver.

## Forma compared with EmulationStation

|                       | EmulationStation                               | Forma                                                                                                     |
| --------------------- | ---------------------------------------------- | --------------------------------------------------------------------------------------------------------- |
| **Themes**            | XML layouts over a fixed set of elements       | Any layout and animation; a public SDK gives themes the whole library and every feature                   |
| **Look vs function**  | One program draws both                         | Forma owns menus and features, the theme owns the look: changing theme never loses a feature              |
| **Browsing**          | System first, with collections beside it       | Any hierarchy: console, handheld, computer, maker, genre, year, or your own views in JSON                 |
| **Identifying games** | The scraper looks each game up when it scrapes | Every file hashed once and kept, checked against No-Intro/Redump DATs; a game's regional versions grouped |
| **Achievements**      | Account and progress in the menus              | Every game matched by hash, per-game progress and badges, and a card of what a session unlocked           |
| **Internet**          | Features ask the network when used             | Offline first: stored answers serve at once, refreshed in the background when online                      |
| **Users**             | One                                            | Several, each with their own favourites, history and saves                                                |
| **Extending it**      | No add-ons                                     | Add-ons: scrapers, web radios, menu pages, sandboxed to what they declare                                 |

Forma keeps what EmulationStation relies on: Batocera's systems, `gamelist.xml` and
`emulatorlauncher`. Your scraped media and settings carry over, and EmulationStation stays
available as a fallback.

## The default theme: Cyber

Forma ships with [Cyber](https://github.com/RAMRaiders/forma-theme-cyber), a neon theme built in
its own repository on nothing but the SDK, like any theme could be.

## What it is not

- **Not an emulator.** Batocera and its emulators run the games.
- **Not a ROM source.** Forma reads the library you already have.

## Install on Batocera

Forma installs as a Batocera service, takes over the screen at boot, and falls back to
EmulationStation only if it keeps failing. See
[Installing on Batocera](docs/batocera-integration.md#installing-on-batocera), and
[A share disk on USB](docs/batocera-integration.md#a-share-disk-on-usb) if your games live on an
external disk.

## Architecture

| Path                     | What it is                                                              |
| ------------------------ | ----------------------------------------------------------------------- |
| `crates/forma-core`      | Rust core: library, views, scraping, achievements, launching, input.    |
| `crates/forma-app`       | Tauri 2 app that runs the core and hosts the shell and themes.          |
| `packages/shell`         | Forma's own menus, settings and entry screen, over every theme.         |
| `packages/sdk`           | `@ramraiders/forma-sdk`, the public TypeScript API themes are built on. |
| `packages/theme-default` | The reference theme, built only on the SDK.                             |
| `fixtures/userdata`      | A fake Batocera `/userdata` for tests and development.                  |

More in [docs/architecture.md](docs/architecture.md).

## Development

Requirements: Node.js 24 (see `.nvmrc`) and Rust (pinned in `rust-toolchain.toml`). On Linux,
Tauri also needs the WebKitGTK development packages.

```sh
npm install
npm run dev          # Tauri window with the default theme, hot reloading
npm run verify       # every quality gate: format, lint, types, tests, build, clippy, knip
```

Pull requests target `develop`; every push there builds a test release. Commits follow
[Conventional Commits](https://www.conventionalcommits.org/), enforced by a hook.

## Documentation

- [Architecture](docs/architecture.md)
- [Theme authoring](docs/theme-authoring.md) and the [SDK reference](docs/sdk.md)
- [Views](docs/hierarchy.md): the library's hierarchies
- [Scraper](docs/scraper.md) and [Add-ons](docs/addons.md)
- [Batocera integration](docs/batocera-integration.md)
- [Import format](docs/import-format.md), for RetroWorker and other tools

## Licence

[Apache-2.0](LICENSE).
