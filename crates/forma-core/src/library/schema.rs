//! The library schema and its migrations, tracked by SQLite's `user_version`.

use rusqlite::Connection;

use crate::error::{Error, Result};

/// Bump with every migration appended to [`MIGRATIONS`].
pub(crate) const SCHEMA_VERSION: i64 = 19;

const MIGRATIONS: &[&str] = &[
    V1, V2, V3, V4, V5, V6, V7, V8, V9, V10, V11, V12, V13, V14, V15, V16, V17, V18, V19,
];

/// Nothing to change: a library upgraded to v16 or v17 before its games were worked out again
/// (see [`WORK_OUT_AGAIN_BEFORE`]) has them worked out now.
const V18: &str = "";

/// Nothing to change: CERO's `FREE` counts for children now, so games are worked out again
/// (see [`WORK_OUT_AGAIN_BEFORE`]).
const V19: &str = "";

/// A user who is a child: they see only games for children (`game.kid_game`).
const V17: &str = r"
ALTER TABLE user ADD COLUMN child INTEGER NOT NULL DEFAULT 0;
";

/// Whether each game is for children (`kidgame`, else its age ratings): a column for the lists
/// a child sees, and every gamelist read again, once, for the tag.
const V16: &str = r"
ALTER TABLE game ADD COLUMN kid_game INTEGER NOT NULL DEFAULT 0;
DELETE FROM import_file WHERE path LIKE '%gamelist.xml';
";

/// Each user's picture: one of Forma's own, by name; NULL: none chosen yet.
const V15: &str = r"
ALTER TABLE user ADD COLUMN avatar TEXT;
";

/// Each RetroAchievements game's achievements and how many of them an account has earned, as
/// its console's answer said when it was last asked (matching, and after a game is played):
/// what a list shows, read without asking RetroAchievements again.
const V14: &str = r"
CREATE TABLE ra_progress (
    account     TEXT NOT NULL,
    ra_game_id  INTEGER NOT NULL,
    achievements INTEGER NOT NULL,
    earned      INTEGER NOT NULL,
    PRIMARY KEY (account, ra_game_id)
) WITHOUT ROWID;
";

/// Which LaunchBox game each game is, noted when it is scraped: its siblings (one game under
/// other names) are read from here, never worked out again over LaunchBox's data. `found` is
/// what LaunchBox said, as JSON; NULL: it has no such game.
const V13: &str = r"
CREATE TABLE launchbox_match (
    game_id  INTEGER PRIMARY KEY REFERENCES game (id) ON DELETE CASCADE,
    found    TEXT
);
";

/// Users (#301): the library's first, the admin, owns the pool; each user has their own
/// favourites, play history, list (games taken off it) and accounts. What was the user's own
/// data (`game_field` source 3) becomes the admin's.
const V12: &str = r"
CREATE TABLE user (
    id     INTEGER PRIMARY KEY AUTOINCREMENT,  -- never reused: a user's saves folder is by id
    name   TEXT NOT NULL UNIQUE COLLATE NOCASE,
    admin  INTEGER NOT NULL DEFAULT 0,
    pin    TEXT              -- salt$sha256(salt, pin); NULL: none
);
INSERT INTO user (id, name, admin) VALUES (1, 'Admin', 1);

CREATE TABLE user_field (
    user_id  INTEGER NOT NULL REFERENCES user (id) ON DELETE CASCADE,
    game_id  INTEGER NOT NULL REFERENCES game (id) ON DELETE CASCADE,
    field    TEXT NOT NULL,
    value    TEXT NOT NULL,
    PRIMARY KEY (user_id, game_id, field)
) WITHOUT ROWID;

CREATE TABLE user_setting (
    user_id  INTEGER NOT NULL REFERENCES user (id) ON DELETE CASCADE,
    key      TEXT NOT NULL,
    value    TEXT NOT NULL,
    PRIMARY KEY (user_id, key)
) WITHOUT ROWID;

INSERT INTO user_field (user_id, game_id, field, value)
    SELECT 1, game_id, field, value FROM game_field WHERE source = 3;
DELETE FROM game_field WHERE source = 3;
";

/// A playlist's discs, in its order, relative to the system's folder: their names say what the
/// playlist's does not (a translation, its languages), and the dump check reads them, not it.
const V11: &str = r"
CREATE TABLE game_disc (
    game_id  INTEGER NOT NULL REFERENCES game (id) ON DELETE CASCADE,
    n        INTEGER NOT NULL,
    path     TEXT NOT NULL,
    PRIMARY KEY (game_id, n)
) WITHOUT ROWID;
";

/// Whether each game's file is a catalogued dump (#115): what its hashes found in the No-Intro
/// and Redump DATs. Worked out by Forma, so kept apart from what gamelists say.
const V10: &str = r"
CREATE TABLE game_dump (
    game_id    INTEGER PRIMARY KEY REFERENCES game (id) ON DELETE CASCADE,
    status     TEXT NOT NULL,   -- verified, crcOnly, badDump, notCatalogued
    catalogue  TEXT,            -- no-intro, redump; NULL when not catalogued
    name       TEXT,            -- the DAT's name for the game
    region     TEXT,
    sha1       TEXT NOT NULL
) WITHOUT ROWID;
";

/// A game's age ratings (`agerating`, Forma's own tag): a column for themes, and every gamelist
/// read again, once, for the tag.
const V9: &str = r"
ALTER TABLE game ADD COLUMN age_rating TEXT;
DELETE FROM import_file WHERE path LIKE '%gamelist.xml';
";

/// The gamelist importer learned `boxfull`, `banner`, `flyer` and `cabinet`: read every
/// gamelist again, once.
const V8: &str = r"
DELETE FROM import_file WHERE path LIKE '%gamelist.xml';
";

/// The gamelist importer learned `boxside` (a box's spine): read every gamelist again, once.
const V7: &str = r"
DELETE FROM import_file WHERE path LIKE '%gamelist.xml';
";

/// The user's collections, as EmulationStation's `custom-<name>.cfg` files hold them (see
/// `collections.rs`): the files stay the truth, this is their index for browsing. Paths are
/// absolute, as in the files, so a game that is missing keeps its place.
/// The gamelist importer learned new tags (`boxback`, `boxart`, `wheel`, `titleshot`,
/// `cartridge`, `map`, `bezel`, `mix`): gamelists read before kept none of them, and are only
/// read again when they change. Forgetting when they were read makes the next refresh read
/// each one again, once. Do the same whenever the importer learns to read more.
const V6: &str = r"
DELETE FROM import_file WHERE path LIKE '%gamelist.xml';
";

const V5: &str = r"
CREATE TABLE collection (
    name  TEXT PRIMARY KEY COLLATE NOCASE
);
CREATE TABLE collection_game (
    collection  TEXT NOT NULL COLLATE NOCASE REFERENCES collection (name) ON DELETE CASCADE,
    path        TEXT NOT NULL,
    PRIMARY KEY (collection, path)
) WITHOUT ROWID;
";

/// Visible games per system from the index alone: counting them read every game row, 2.6 s on
/// a cold SD card at boot, and far longer while the start-up refresh read the disk too.
const V4: &str = r"
CREATE INDEX game_visible ON game (system) WHERE present = 1 AND hidden = 0;
";

/// Total time played, in seconds, recorded by Forma or imported from Batocera's `gametime`.
const V3: &str = r"
ALTER TABLE game ADD COLUMN game_time INTEGER NOT NULL DEFAULT 0;
";

/// Forma's own settings (boot view, selected theme…), kept with the library so one file holds
/// everything a user would lose on a reinstall.
const V2: &str = r"
CREATE TABLE setting (
    key    TEXT PRIMARY KEY,
    value  TEXT NOT NULL
);
";

const V1: &str = r"
CREATE TABLE system (
    name          TEXT PRIMARY KEY,
    fullname      TEXT NOT NULL,
    manufacturer  TEXT,
    release_year  INTEGER,
    hardware      TEXT,
    rom_path      TEXT NOT NULL,
    sort_order    INTEGER NOT NULL,
    -- JSON: the full definition (extensions, platforms, emulators…) for the launcher.
    definition    TEXT NOT NULL
);
CREATE INDEX system_manufacturer ON system (manufacturer);

-- One row per game file. The metadata columns are materialised from game_field: the value
-- from the highest-precedence source wins. Never write them directly.
CREATE TABLE game (
    id            INTEGER PRIMARY KEY,
    system        TEXT NOT NULL REFERENCES system (name) ON DELETE CASCADE,
    path          TEXT NOT NULL,             -- relative to the system's ROM folder
    present       INTEGER NOT NULL DEFAULT 1, -- 0 while the file is missing (e.g. drive unplugged)
    size          INTEGER,
    mtime_ns      INTEGER,
    name          TEXT NOT NULL,
    description   TEXT,
    developer     TEXT,
    publisher     TEXT,
    genre         TEXT,
    players       TEXT,
    players_max   INTEGER,
    release_date  TEXT,
    release_year  INTEGER,
    rating        REAL,
    region        TEXT,
    lang          TEXT,
    hidden        INTEGER NOT NULL DEFAULT 0,
    favorite      INTEGER NOT NULL DEFAULT 0,
    play_count    INTEGER NOT NULL DEFAULT 0,
    last_played   TEXT,
    ra_game_id    INTEGER,
    ra_hash       TEXT,
    UNIQUE (system, path)
);
-- One index per column a hierarchy view can group or sort by.
CREATE INDEX game_system_name ON game (system, name COLLATE NOCASE);
CREATE INDEX game_genre ON game (genre);
CREATE INDEX game_developer ON game (developer);
CREATE INDEX game_publisher ON game (publisher);
CREATE INDEX game_release_year ON game (release_year);
CREATE INDEX game_players_max ON game (players_max);
CREATE INDEX game_region ON game (region);
CREATE INDEX game_favorite ON game (favorite) WHERE favorite = 1;
CREATE INDEX game_last_played ON game (last_played) WHERE last_played IS NOT NULL;

-- Every source's value for every field. source: 1 = gamelist.xml, 2 = external import,
-- 3 = the user in Forma. A higher number wins.
CREATE TABLE game_field (
    game_id  INTEGER NOT NULL REFERENCES game (id) ON DELETE CASCADE,
    field    TEXT NOT NULL,
    source   INTEGER NOT NULL,
    value    TEXT NOT NULL,
    PRIMARY KEY (game_id, field, source)
) WITHOUT ROWID;

CREATE TABLE media (
    game_id  INTEGER NOT NULL REFERENCES game (id) ON DELETE CASCADE,
    kind     TEXT NOT NULL,   -- image, video, marquee, thumbnail, fanart, manual
    path     TEXT NOT NULL,
    PRIMARY KEY (game_id, kind)
) WITHOUT ROWID;

-- What was imported, and when it last changed, so unchanged files are not re-read.
CREATE TABLE import_file (
    path      TEXT PRIMARY KEY,
    size      INTEGER NOT NULL,
    mtime_ns  INTEGER NOT NULL
);

-- Search index. Contentless (the text lives in `game`) with contentless_delete, so a row is
-- removed by rowid alone. Maintained from code, only for games whose searchable text changed:
-- per-row triggers made a 20k-game import four times slower. The one trigger left covers
-- deletes, including those cascaded from a removed system.
CREATE VIRTUAL TABLE game_fts USING fts5 (
    name, description, developer, publisher,
    content = '', contentless_delete = 1,
    tokenize = 'unicode61 remove_diacritics 2'
);
CREATE TRIGGER game_fts_delete AFTER DELETE ON game BEGIN
    DELETE FROM game_fts WHERE rowid = old.id;
END;
";

pub(crate) fn configure(conn: &Connection) -> Result<()> {
    // WAL: readers (the UI) never wait on a refresh, and a crash cannot leave a half-written
    // database. In-memory databases ignore it.
    conn.pragma_update(None, "journal_mode", "WAL")?;
    conn.pragma_update(None, "synchronous", "NORMAL")?;
    conn.pragma_update(None, "foreign_keys", "ON")?;
    // A write waits this long for another to finish rather than failing: a safety net, as a
    // refresh holds the library only to write what changed. On the share disk one held it past
    // SQLite's 5 s, and a game removed, or a menu opened, meanwhile failed.
    conn.busy_timeout(std::time::Duration::from_secs(30))?;
    Ok(())
}

/// The first version since which every column is worked out the way it is now from fields the
/// library kept already (`kid_game`, from a game's age ratings): a library from before it has
/// every game worked out again once, as reading its gamelists again changes no field and so works
/// none out.
pub(crate) const WORK_OUT_AGAIN_BEFORE: i64 = 19;

/// Brings the library up to [`SCHEMA_VERSION`]; the version it was at.
pub(crate) fn migrate(conn: &mut Connection, path: &std::path::Path) -> Result<i64> {
    let current: i64 = conn.pragma_query_value(None, "user_version", |r| r.get(0))?;
    if current > SCHEMA_VERSION {
        // Refuse rather than misread: rows written by a newer schema look like data.
        return Err(Error::Parse {
            path: path.to_path_buf(),
            message: format!(
                "library schema v{current} is newer than this Forma understands (v{SCHEMA_VERSION})"
            ),
        });
    }
    let tx = conn.transaction()?;
    for (i, sql) in MIGRATIONS
        .iter()
        .enumerate()
        .skip(usize::try_from(current).unwrap_or(0))
    {
        tx.execute_batch(sql)?;
        tx.pragma_update(
            None,
            "user_version",
            i64::try_from(i + 1).unwrap_or(i64::MAX),
        )?;
    }
    tx.commit()?;
    Ok(current)
}
