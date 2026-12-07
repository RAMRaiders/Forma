# Theme authoring

A Forma theme is a Godot 4 script (or scene) that draws the browsing: the levels of groups, a
group's games, the selected game. Forma owns everything else: the menus, settings, launching,
the pad, the video player, the status and the button hints (a theme may draw those last two
itself). Changing theme never loses a feature.

Forma's own theme, **Plain** (`godot/themes/plain/`), is the reference: read it beside this page.

## Files

A theme with the id `mytheme` is a folder `res://themes/mytheme/` holding:

- `theme.json`, its manifest;
- its `main` script or scene, which extends `FormaTheme` (`godot/shell/forma_theme.gd`);
- whatever it draws with: scripts, shaders, fonts, pictures.

```json
{
  "name": "My Theme",
  "version": "1.0.0",
  "author": "Me",
  "description": "One line on what it looks like",
  "main": "res://themes/mytheme/mytheme.gd",
  "settings": [
    {
      "key": "colour",
      "label": "Colour",
      "description": "The background's colour",
      "group": "Look",
      "type": "choice",
      "choices": [
        { "value": "month", "label": "The month's" },
        { "value": "blue", "label": "Blue" }
      ],
      "default": "month"
    }
  ]
}
```

`settings` are shown and set by Forma, under Start → Theme (and in Select on the lists named in
a setting's `select`). A setting is a `toggle` or a `choice`. The theme reads one with
`setting(key)` and hears of a change in `setting_changed(key, value)`.

## Making and trying one

Work in Forma's Godot project (`godot/`): add your folder under `godot/themes/`, then run the
project on a PC against the fixtures:

```sh
cd godot
FORMA_USERDATA=../fixtures/userdata \
FORMA_SYSTEMS_CFG=../fixtures/usr-share-emulationstation/es_systems.cfg \
FORMA_LAUNCHER=mock godot --path .
```

Start → Theme lists every theme it finds; choose yours there.

To ship it, export only your folder as a pack (Project → Export, "Export PCK/ZIP", resources
`res://themes/mytheme/*`), and make it a [theme add-on](addons.md#a-theme). A pack is mounted
beside Forma's own files and never over them, so it can only add.

## The contract

Forma calls these; each has a default, so a theme overrides only what it needs. Coordinates are
in a 1920×1080 layout whatever the screen (at `light` Forma draws it at 720p and scales).

**Drawing the library**

| Method                         | When                                                                                                            |
| ------------------------------ | --------------------------------------------------------------------------------------------------------------- |
| `warm_up(groups, games)`       | Once, behind the loading screen: prepare what the first screens draw, so the first move costs nothing.          |
| `show_screen(which)`           | `groups`, `games`, or `""` (loading, a game running).                                                           |
| `show_path(parents)`           | The levels above the one showing (`[{ items, groupBy, index }]`), before it shows.                              |
| `show_trail(labels)`           | The groups opened to get here, for breadcrumbs.                                                                 |
| `show_groups(items, group_by)` | A level of groups. `group_by` is `system` when they are systems (`system_of(item, group_by)` gives the system). |
| `select_group(index, animate)` | A group is selected.                                                                                            |
| `show_preview(items, kind)`    | What is in the selected group (`kind`: `groups` or `games`), where `previews(group_by)` says so.                |
| `show_games(games)`            | A group's games: `{ id, name, system, releaseDate, genre, players, favorite… }`.                                |
| `select_game(index, animate)`  | A game is selected.                                                                                             |
| `show_message(text)`           | A word where the selection is: "No games yet".                                                                  |

**How the pad moves through it**

| Method                  | Default | Says                                                                                  |
| ----------------------- | ------- | ------------------------------------------------------------------------------------- |
| `suggested_view()`      | `""`    | The view the theme shows best (`kind-system`, `systems`…), where the user chose none. |
| `down_opens(group_by)`  | false   | Up and down open the selected group, as A does.                                       |
| `groups_down(group_by)` | false   | These groups run down: up and down choose, left and right step the level above.       |
| `previews(group_by)`    | false   | What is in the selected group shows before it is opened (`show_preview`).             |
| `steps_top(group_by)`   | false   | LB and RB step the view's top level from anywhere under it.                           |
| `page_size()`           | 13      | How many games left and right move by.                                                |
| `turns()` / `turn(dir)` | false   | Left and right turn something of the game (a box) rather than page.                   |

**Video, rest and the rest of the screen**

| Method                   | Says                                                                                               |
| ------------------------ | -------------------------------------------------------------------------------------------------- |
| `video_area()`           | Where the selected game's video plays (empty: none). Forma plays it there, under everything.       |
| `video_wait()`           | Seconds the selection rests before the video is asked for.                                         |
| `video_shown(on)`        | The video shows or has gone: hide what is drawn over its area, then show it again.                 |
| `pressed()` / `rest(on)` | Someone pressed something; the screensaver shows. Stop what moves by itself while resting.         |
| `show_hints(hints)`      | The buttons and what they do: answer true to draw them yourself, else Forma draws its bar.         |
| `show_status(status)`    | User, pads and network: answer true to draw it yourself, else Forma draws it at `status_corner()`. |
| `status_ink()`           | The colour Forma draws its status in on this screen.                                               |
| `show_unlocks(session)`  | What a session earned on RetroAchievements: answer true to draw it yourself.                       |

**Given to the theme**

- `quality`: `light` (a Pi 4), `normal` (a Pi 5) or `full` (a PC). Draw less at `light`.
- `systems`: every system with games, `{ name, fullname, maker, year, hardware, games, theme }`.
- `request_art(game_id, kind, width, done)`: a game's art (`image`, `thumbnail`, `marquee`,
  `wheel`…), decoded off the main thread and cached. Check the game is still the one wanted.
  `width` is in the 1080p layout; at `light` Forma reads two thirds of it. `cached_art(game_id,
kind, width)` gives it at once if it was read already.
- `system_logo_file(system)`: Batocera's SVG logo for a system.
- `systems_of_kind(kind)`, `game_facts(game)`, `item_name(item)`, `number(n)`.

## Keep it light

A Pi redraws the whole screen for anything that moves, and filling 1080p is what costs: every
full-screen layer is about 2 ms of a Pi 5's GPU a frame. Bake what does not move into textures
once, let animations end, and stop what moves by itself in `rest(true)`. Forma lowers the frame
rate when nobody presses anything; a theme that keeps animating keeps the GPU busy.
