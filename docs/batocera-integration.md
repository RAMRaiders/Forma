# Batocera integration

## Installing on Batocera

On the box (e.g. over SSH), with `forma-godot-aarch64.tar.gz` from the **develop** pre-release
(built by the **Develop build** workflow) and this repository's `scripts/batocera/`:

```sh
./install.sh /userdata/forma-godot-aarch64.tar.gz   # unpack, install the service, enable it
batocera-services start forma                        # take over now, or reboot
```

- Forma is unpacked to `/userdata/system/forma/godot`: the Godot program, Forma's pack and the
  core's extension (`libforma_godot.so`), about 90 MB. It needs nothing Batocera lacks.
- `forma` is a **Batocera user service** (`/userdata/system/services/forma`), the supported way
  to run something at boot; Batocera's own menu lists it. EmulationStation is not started at
  boot (`system.es.atstartup=0`): the service starts the compositor (labwc) itself and Forma in
  it. EmulationStation is only a last resort.
- `forma-standalone` replaces EmulationStation's restart loop with Forma's in the same labwc
  session, and gives the screen back to EmulationStation when Forma quits (the menu's
  "Switch to EmulationStation") or fails three times in two minutes. Never becoming ready
  within 60 seconds counts as failing. A Forma still there 5 seconds after "Switch to
  EmulationStation" is killed, so the screen never stays black.
- Restart and Shut down run `shutdown -r now` / `shutdown -P -h now`, where EmulationStation's
  path ends. `batocera-es-swissknife --reboot` would do nothing: it only acts while
  EmulationStation is running.
- The log is `/userdata/system/logs/forma.log`.
- Updating is installing again: `install.sh` stops Forma, swaps the new version in and keeps
  the library, settings and saves. It also removes the old Tauri Forma (`app/`) where a box
  still has it.
- `./uninstall.sh` disables the service and removes the program; `--purge` removes Forma's data
  too. Gamelists are never written; network settings are, as below.

### A share disk on USB

Batocera can put ROMs, BIOS and saves on an external disk (`sharedevice=DEVICES` with
`sharedevice_partN=ROMS@<uuid>:/roms` lines in `/boot/batocera-boot.conf`). It tries each line
on its own, `sharewait / 4` times 4 s apart: with three lines and the disk unplugged, about
three minutes of black screen before the box boots from its card.

`scripts/batocera/share-disk.sh` mounts the same folders in one line, without that wait:

```
sharedevice=DEVICES
sharedevice_cmd1=sh /boot/forma/share-disk.sh <uuid> ROMS:/roms BIOS:/bios SAVES:/saves
```

No USB storage device 6 s after it starts means no disk: the box boots from its card at once.
With one there, it waits up to 60 s for the partition (a hard disk spinning up takes ~20 s).
It logs to `/var/log/forma-share.log`.

Forma's library follows the disk: `forma-standalone` links `/userdata/system/forma/library.db`
(and its caches) to the disk's `/userdata/saves/forma/` when the disk holds one, else to the
box's own `forma/local/`. Without the disk, Forma starts on the box's library, and the disk's
games are simply not there; with it back, the disk's library again. The two are never merged.

## What Forma reads

| Batocera file                                                | Used for                               |
| ------------------------------------------------------------ | -------------------------------------- |
| `/usr/share/emulationstation/es_systems.cfg`                 | System definitions                     |
| `/userdata/system/configs/emulationstation/es_systems_*.cfg` | User system overlays                   |
| `/userdata/roms/<system>/gamelist.xml`                       | Game metadata and media paths          |
| `/userdata/system/batocera.conf`                             | RetroAchievements and netplay settings |

For development, `FORMA_USERDATA` and `FORMA_SYSTEMS_CFG` point these at
`fixtures/userdata`.

## Magazines

Forma reads magazines from `/userdata/magazines` (Start → Magazines). ZIP-based files (CBZ)
are read in-process. RAR, 7z and tar (CBR, CB7, CBT) go through Batocera's `bsdtar`
(libarchive), and PDFs through `pdfinfo` and `pdftoppm` (poppler); all of these ship with
Batocera. Each page is turned into a JPEG at the width the screen needs, cached under
`/userdata/system/forma/cache/magazines` (trimmed to 768 MB). Where the user left each magazine
is the Forma setting `magazines.reading`.

## Writing back to `gamelist.xml`

Off by default. With **System → Save to gamelist.xml** on (Forma setting
`library.gamelistWriteBack`), a change of favourite and the end of a game write that game's
`<favorite>`, `<playcount>` and `<lastplayed>` to its system's `gamelist.xml`, so
EmulationStation (the fallback) and other tools see them. Nothing else in the file changes: the
three tags are edited in place, and other tags, attributes, comments and layout keep their bytes.
A game with no entry gets one (path, name, the three tags). A file that does not parse is left
as it is (the error goes to the log), and the new file replaces the old one with a single rename.

The watcher then re-imports the file, which changes nothing: Forma's own values outrank the
gamelist's, and only a change made in Forma writes.

## RetroAchievements and netplay settings

The menus change the same `batocera.conf` keys as EmulationStation's, through
`batocera-settings-set`: `global.retroachievements.*` and `global.netplay.*`, and nothing else.
Logging in calls RetroAchievements' `dorequest.php?r=login`, as ES does, and saves the account
with its token (the emulators use the token; RetroArch clears the password). The netplay relay is
one of `none`, `nyc`, `madrid`, `montreal`, `saopaulo` or `custom` (with
`global.netplay.customserver`).

## Updates

Start → Batocera updates does what EmulationStation's Updates menu does:

- **Check:** `https://updates.batocera.org/<board>/<channel>/last/batocera.version` against
  `/usr/share/batocera/batocera.version`. The board is `/boot/boot/batocera.board` (`rpi4`
  downloads `rpi464`, as `batocera-upgrade` does), the channel `updates.type`, the server
  `updates.url` when set.
- **Install:** `batocera-upgrade`, only after the user confirms on a second page. Its
  `… >>> 13%` lines become progress. The box restarts when the user chooses.

## Downloads

Start → Downloads is EmulationStation's content downloader: Batocera's free games, ports,
decorations and music, all through `batocera-store` (pacman underneath), so what Forma installs
EmulationStation sees too. EmulationStation themes are left out.

- The page lists **Update all** (when any installed package has a newer version), **Refresh the
  list**, **Installed**, then the categories: Decorations, Music, Ports, each system's games under
  the system's name from `es_systems.cfg`, and Other.
- A on a package offers Install or Update, with the download's `>>>42` lines as progress, and
  Remove, which needs A twice.
- Games land in the ROM folders, and the library's watcher picks them up.
- Only the admin can use it, and pacman runs one operation at a time: a second one is refused as
  busy. `FORMA_BATOCERA_STORE` names a stand-in program; the bench uses
  `fixtures/batocera/fake-batocera-store`.

## Controllers

The menu's Controllers screen shows the pads in use by player and drives Batocera's `batocera-bluetooth`, so EmulationStation
sees the same pairings:

| Change          | How                                                                                      |
| --------------- | ---------------------------------------------------------------------------------------- |
| Paired devices  | `batocera-bluetooth list`: trusted devices from `/var/lib/bluetooth`                     |
| Pair            | `batocera-bluetooth trust input`: Batocera's agent looks for a minute, trusting each pad |
| Connect, forget | `batocera-bluetooth connect`, `remove` (saved to `/userdata/system/bluetooth`)           |
| On, off         | `batocera-bluetooth enable`/`disable`: `controllers.bluetooth.enabled` and its services  |

## Network settings

The menu's Network screen changes the box's connections the way Batocera does, so EmulationStation sees the same settings:

| Change                 | How                                                                                                                             |
| ---------------------- | ------------------------------------------------------------------------------------------------------------------------------- |
| Join a Wi-Fi network   | `batocera-wifi enable <ssid> <key> <country>`: saved in `batocera.conf`                                                         |
| Wi-Fi off              | `wifi.enabled=0`, then `S08connman reload` (`batocera-wifi disable` waits for every address to go, ten seconds with a cable in) |
| Static Ethernet / DHCP | Forma's own `[service_forma_ethernet]` section in `/userdata/system/network-connman.config`, then `S08connman restart`          |

- `/var` is in memory, so `connmanctl config` alone is forgotten at boot. The provisioning file
  is linked into `/var/lib/connman` by Batocera and read when connman starts; Forma rewrites
  only its own section of it.
- Batocera runs connman with `SingleConnectedTechnology` and Ethernet preferred. With a cable
  in, joining Wi-Fi saves the network and the box switches to it once the cable is unplugged.
- 802.1X (enterprise) networks cannot be joined: `batocera-wifi` has no way to set them up.
- Status and scans come from `connmanctl technologies`, `services` and `services <id>`.

## Launching

Games launch with the system's own `<command>` template from `es_systems.cfg`, as
EmulationStation does, so emulator choice, per-game settings and RetroArch achievements are
still decided by Batocera's configgen. Forma fills the same placeholders:

| Placeholder           | Becomes                                                |
| --------------------- | ------------------------------------------------------ |
| `%ROM%`, `%ROM_RAW%`  | Full path of the game file                             |
| `%BASENAME%`          | File name without extension                            |
| `%SYSTEM%`            | System id, e.g. `nes`                                  |
| `%SYSTEMNAME%`        | System full name                                       |
| `%GAMEINFOXML%`       | A gamelist-style file with the game's metadata         |
| `%HOME%`              | `/userdata/system`                                     |
| `%CONTROLLERSCONFIG%` | `-pNindex`, `-pNguid`, `-pNname` per connected gamepad |

Two deliberate differences from EmulationStation:

- **No shell.** The template is split into arguments first and each placeholder fills its own
  argument, so a ROM named `$(rm -rf ~).nes` is just a file name.
- **Overrides and netplay are appended** as `-emulator`, `-core`, and
  `-netplaymode host|client -netplayip … -netplayport …`.

The emulator's output goes to `/userdata/system/forma/run/launch.log`. After a session Forma
records play count, last played and time played as the user's own data; a launch that fails
within 10 seconds is not counted.

**Not yet matched:** EmulationStation also passes each pad's button, hat and axis counts and
its `/dev/input` path. gilrs does not expose them; configgen matches controllers by GUID and
name, which Forma does pass. Whether that is enough on real hardware is part of the spike
(#39).

For development without Batocera, `FORMA_LAUNCHER=mock` logs the command it would run and
"plays" for two seconds.

## RetroAchievements and netplay

RetroAchievements unlocking stays in RetroArch, set up by Batocera from `batocera.conf`. Forma
only shows progress, through the Web API, which needs the user's **web API key**: Batocera stores
the account password for RetroArch, not that key. It is the Forma setting `ra.apiKey`; the
username comes from `global.retroachievements.username` unless `ra.username` overrides it.

**Matching games (#41).** Forma links [romdex](https://github.com/RAMRaiders/romdex), vendored in
`vendor/romdex` at the commit in `PINNED` (`scripts/pin-romdex.sh` updates it), which hashes ROMs
with rcheevos' own code, archives and discs included. After start-up, a background thread hashes
one system at a time, waiting while a game runs; its cache (`romdex.sqlite` in
`/userdata/system/forma`) keeps path, size and time, so after the first pass only changed files
are read (11 minutes for 12,000 cartridge and arcade games on a Pi 5 the first time, 2 seconds
after). Hashes are matched through `API_GetGameList.php?i=<console>&h=1&f=1`, once per console a
week, when the web API key is set. CHD discs are not hashed yet (romdex R2).

**Netplay (#43, #44).** Forma launches through Batocera's launcher as EmulationStation does:
`-netplaymode host|client|spectator`, `-netplayip`, `-netplayport`, `-netplaypass` and, for a room
behind a relay (`host_method` 3), the relay's address and `-netplaysession`. Joining picks the
installed core whose `.info` `corename` (in `/usr/share/libretro/info`) is the room's core name,
with `-emulator libretro`. Nickname, relay and port stay Batocera's `global.netplay.*`. Rooms on
the local network are found with RetroArch's own discovery: a `RANQ` broadcast to UDP 55435,
answered by every host not behind a relay with its `ad_packet` (`netplay_frontend.c`, RetroArch
1.22).

The netplay lobby is read from `lobby.libretro.com`. Answers from both are cached under
`/userdata/system/forma/cache/`, and served marked stale when offline.
