//! Bringing the library in line with what is on disk.

use std::collections::{BTreeMap, BTreeSet, HashMap, HashSet};
use std::path::Path;

use rusqlite::{OptionalExtension, Transaction, params};
use serde::Serialize;

use super::{Library, Source, default_name, materialise};

use crate::error::{Result, Warning};
use crate::field;
use crate::gamelist::{GAMELIST, parse_gamelist};
use crate::paths::Paths;
use crate::scan::{ScannedRom, scan_system};
use crate::scraper::regions;
use crate::systems::{System, load_systems};

/// Counts cover the systems that were refreshed (all of them, or the ones asked for).
#[derive(Debug, Default, Clone, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct RefreshReport {
    pub systems: usize,
    /// Systems whose visible content changed: games added, gone or back, metadata re-imported,
    /// or the system itself added or removed. Empty means a UI has nothing to redraw.
    pub changed_systems: Vec<String>,
    /// Of those, the systems whose files changed: added, gone or back, or rewritten in place
    /// (size or time). Not a gamelist or media written: a scraper at work changes what a UI
    /// shows, not what the files hold, so nothing needs reading again.
    pub files_changed: Vec<String>,
    /// Games present on disk after the refresh.
    pub games: usize,
    pub added: usize,
    /// Known games whose file is gone, kept (with the user's data) in case it comes back.
    pub missing: usize,
    /// Known games found at another path (moved to another folder of their system): their row,
    /// and all the data on it, follows the file.
    pub moved: usize,
    pub gamelists_imported: usize,
    pub gamelists_unchanged: usize,
    /// Import files read this refresh (0 when none changed).
    pub imports_applied: usize,
    /// Import records that matched a game.
    pub import_records: usize,
    pub warnings: Vec<Warning>,
}

impl Library {
    /// Re-reads system definitions, scans every ROM folder, and re-imports each `gamelist.xml`
    /// that changed. A gamelist is also re-imported when its system gained a game, in case the
    /// file already described it. One transaction per system, with its folder scanned before the
    /// transaction opens: a reader sees each system old or new, and the UI's own writes (a
    /// favourite, a setting) wait for one system, not for the whole library, which on a cold SD
    /// card at boot took longer than SQLite's busy timeout.
    pub fn refresh(&mut self, paths: &Paths) -> Result<RefreshReport> {
        self.refresh_where(paths, |_| true)
    }

    /// [`Library::refresh`] limited to the named systems' folders, for when a watcher knows
    /// where the change was. System definitions are always re-read: they are one small file.
    pub fn refresh_systems(&mut self, paths: &Paths, names: &[String]) -> Result<RefreshReport> {
        self.refresh_where(paths, |s| names.contains(&s.name))
    }

    fn refresh_where(
        &mut self,
        paths: &Paths,
        include: impl Fn(&System) -> bool,
    ) -> Result<RefreshReport> {
        let load = load_systems(paths)?;
        let mut report = RefreshReport {
            warnings: load.warnings,
            ..RefreshReport::default()
        };

        let tx = self.conn.transaction()?;
        report.changed_systems = sync_systems(&tx, &load.systems)?;
        report.files_changed = report.changed_systems.clone();
        tx.commit()?;
        for system in load.systems.iter().filter(|s| include(s)) {
            report.systems += 1;
            // Read off the disk before the write starts, the folder and a changed gamelist
            // (thousands of games, on a USB disk): the write then holds the library only for
            // the SQL, not the reading.
            let (roms, warnings) = scan_system(system);
            report.warnings.extend(warnings);
            let file = system.rom_path.join(GAMELIST);
            let gamelist =
                gamelist_changed(&self.conn, &file)?.then(|| read_gamelist(system, &file, paths));
            let tx = self.conn.transaction()?;
            let (changed, files) =
                refresh_system(&tx, system, &roms, gamelist, paths, &mut report)?;
            tx.commit()?;
            note(&mut report.changed_systems, &system.name, changed);
            note(&mut report.files_changed, &system.name, files);
        }
        // After the scan: a record may describe a game added just now.
        let added = report.added > 0;
        let tx = self.conn.transaction()?;
        super::imports::apply(&tx, paths, added, &mut report)?;
        tx.commit()?;
        self.load_collections(paths)?;
        Ok(report)
    }
}

/// Writes the system definitions; returns the names of systems added or removed.
fn sync_systems(tx: &Transaction<'_>, systems: &[System]) -> Result<Vec<String>> {
    let known: HashSet<String> = {
        let mut stmt = tx.prepare_cached("SELECT name FROM system")?;
        stmt.query_map([], |r| r.get(0))?
            .collect::<rusqlite::Result<_>>()?
    };
    let mut changed: Vec<String> = systems
        .iter()
        .filter(|s| !known.contains(&s.name))
        .map(|s| s.name.clone())
        .collect();

    let mut upsert = tx.prepare_cached(
        "INSERT INTO system (name, fullname, manufacturer, release_year, hardware, rom_path,
                             sort_order, definition)
         VALUES (?1, ?2, ?3, ?4, ?5, ?6, ?7, ?8)
         ON CONFLICT (name) DO UPDATE SET
             fullname = excluded.fullname, manufacturer = excluded.manufacturer,
             release_year = excluded.release_year, hardware = excluded.hardware,
             rom_path = excluded.rom_path, sort_order = excluded.sort_order,
             definition = excluded.definition",
    )?;
    for (order, s) in systems.iter().enumerate() {
        let definition = serde_json::to_string(s).unwrap_or_default();
        upsert.execute(params![
            s.name,
            s.fullname,
            s.manufacturer,
            s.release_year,
            s.hardware,
            s.rom_path.to_string_lossy(),
            i64::try_from(order).unwrap_or(i64::MAX),
            definition,
        ])?;
    }

    // A system removed from every config takes its games with it (ON DELETE CASCADE).
    for name in known {
        if !systems.iter().any(|s| s.name == name) {
            tx.execute("DELETE FROM system WHERE name = ?1", [&name])?;
            changed.push(name);
        }
    }
    Ok(changed)
}

/// Adds `name` to `list` once, if `yes`.
fn note(list: &mut Vec<String>, name: &str, yes: bool) {
    if yes && !list.iter().any(|n| n == name) {
        list.push(name.to_owned());
    }
}

/// A game the library knows: its id, whether its file was there, and the file's size and time
/// when last seen.
struct Known {
    id: i64,
    present: bool,
    stamp: (Option<i64>, Option<i64>),
}

/// Known games whose file is gone, that a file new to the library can be: the same file name
/// and size, with no other gone game and no other new file alike (two copies stay apart).
struct Moves {
    gone: HashMap<(String, i64), Vec<i64>>,
    new: HashMap<(String, i64), usize>,
    followed: HashSet<i64>,
}

impl Moves {
    fn new(known: &HashMap<String, Known>, roms: &[ScannedRom]) -> Self {
        let on_disk: HashSet<String> = roms
            .iter()
            .map(|r| r.path.to_string_lossy().into_owned())
            .collect();
        let mut gone: HashMap<(String, i64), Vec<i64>> = HashMap::new();
        for (path, game) in known {
            if let (false, Some(size)) = (on_disk.contains(path), game.stamp.0) {
                gone.entry((file_name(Path::new(path)), size))
                    .or_default()
                    .push(game.id);
            }
        }
        let mut new: HashMap<(String, i64), usize> = HashMap::new();
        if !gone.is_empty() {
            for rom in roms {
                if !known.contains_key(rom.path.to_string_lossy().as_ref()) {
                    *new.entry(Self::key(rom)).or_default() += 1;
                }
            }
        }
        Self {
            gone,
            new,
            followed: HashSet::new(),
        }
    }

    fn key(rom: &ScannedRom) -> (String, i64) {
        (
            file_name(&rom.path),
            i64::try_from(rom.size).unwrap_or(i64::MAX),
        )
    }

    /// The gone game `rom` is, when only one can be and `rom` is the only new file like it.
    fn take(&mut self, rom: &ScannedRom) -> Option<i64> {
        let key = Self::key(rom);
        match (self.gone.get(&key).map(Vec::as_slice), self.new.get(&key)) {
            (Some(&[id]), Some(1)) => {
                self.gone.remove(&key);
                self.followed.insert(id);
                Some(id)
            }
            _ => None,
        }
    }

    fn followed(&self, id: i64) -> bool {
        self.followed.contains(&id)
    }
}

fn file_name(path: &Path) -> String {
    path.file_name()
        .map(|n| n.to_string_lossy().into_owned())
        .unwrap_or_default()
}

/// Returns whether what a UI shows of the system changed, and whether its files did.
/// `gamelist`: its gamelist, read already when it changed since the last import.
fn refresh_system(
    tx: &Transaction<'_>,
    system: &System,
    roms: &[ScannedRom],
    gamelist: Option<ReadGamelist>,
    paths: &Paths,
    report: &mut RefreshReport,
) -> Result<(bool, bool)> {
    let mut known: HashMap<String, Known> = HashMap::new();
    let mut moved = Vec::new();
    {
        let mut stmt = tx.prepare_cached(
            "SELECT path, id, present, size, mtime_ns FROM game WHERE system = ?1",
        )?;
        let mut rows = stmt.query([&system.name])?;
        while let Some(r) = rows.next()? {
            let game = Known {
                id: r.get(1)?,
                present: r.get(2)?,
                stamp: (r.get(3)?, r.get(4)?),
            };
            known.insert(r.get(0)?, game);
        }
    }
    // Files added, gone, back or rewritten; what a UI shows changes with them, and more.
    let mut files = false;

    // Files on disk.
    let mut added = Vec::new();
    let mut seen = HashMap::with_capacity(roms.len());
    let mut moves = Moves::new(&known, roms);
    {
        let mut insert = tx.prepare_cached(
            "INSERT INTO game (system, path, size, mtime_ns, name) VALUES (?1, ?2, ?3, ?4, ?5)",
        )?;
        let mut update = tx.prepare_cached(
            "UPDATE game SET present = 1, size = ?2, mtime_ns = ?3 WHERE id = ?1",
        )?;
        let mut follow = tx.prepare_cached(
            "UPDATE game SET path = ?2, present = 1, size = ?3, mtime_ns = ?4, name = ?5 WHERE id = ?1",
        )?;
        for rom in roms {
            let path = rom.path.to_string_lossy().into_owned();
            let size = i64::try_from(rom.size).unwrap_or(i64::MAX);
            let id = match known.get(&path) {
                Some(game) => {
                    // Written only when it changed: a refresh of 2,000 games as they were
                    // wrote every row, and held the library for it.
                    if !game.present || game.stamp != (Some(size), Some(rom.mtime_ns)) {
                        update.execute(params![game.id, size, rom.mtime_ns])?;
                        files = true;
                    }
                    game.id
                }
                None => match moves.take(rom) {
                    // The same file in another folder: its row follows it.
                    Some(id) => {
                        follow.execute(params![
                            id,
                            path,
                            size,
                            rom.mtime_ns,
                            default_name(&path)
                        ])?;
                        report.moved += 1;
                        files = true;
                        moved.push((path.clone(), id));
                        id
                    }
                    None => {
                        insert.execute(params![
                            system.name,
                            path,
                            size,
                            rom.mtime_ns,
                            default_name(&path)
                        ])?;
                        let id = tx.last_insert_rowid();
                        added.push((path.clone(), id));
                        id
                    }
                },
            };
            seen.insert(path, id);
        }
    }
    let mut mark_missing = tx.prepare_cached("UPDATE game SET present = 0 WHERE id = ?1")?;
    for (path, game) in &known {
        if !seen.contains_key(path) && !moves.followed(game.id) {
            report.missing += 1;
            if game.present {
                mark_missing.execute([game.id])?;
                files = true;
            }
        }
    }
    // Every game known, gone ones too (a gamelist keeps describing them), and those added.
    let ids: HashMap<String, i64> = known
        .iter()
        .map(|(path, game)| (path.clone(), game.id))
        .chain(added.iter().cloned())
        .chain(moved.iter().cloned())
        .collect();
    let added: Vec<i64> = added.into_iter().map(|(_, id)| id).collect();
    report.games += roms.len();
    report.added += added.len();
    files |= !added.is_empty();
    let mut changed = files;
    let regions = playlist_regions(tx, roms, &seen)?;
    changed |= !regions.is_empty();
    changed |= playlist_discs(tx, roms, &seen)?;

    // The gamelist, only when it (or the set of games it can describe) changed.
    let file = system.rom_path.join(GAMELIST);
    // A game added may be in it already: read now, if it was not.
    let gamelist = match gamelist {
        Some(read) => Some(read),
        None if !added.is_empty() => Some(read_gamelist(system, &file, paths)),
        None => None,
    };
    // Games to build again: those added, those the gamelist describes anew, new regions.
    let mut affected: BTreeSet<i64> = added
        .iter()
        .copied()
        .chain(moved.iter().map(|(_, id)| *id))
        .collect();
    if let Some(read) = gamelist {
        let described = import_gamelist(tx, system, &file, read, &ids, report)?;
        report.gamelists_imported += usize::from(file.exists());
        changed |= !described.is_empty();
        affected.extend(described);
    } else {
        report.gamelists_unchanged += usize::from(file.exists());
    }
    affected.extend(regions);
    let affected: Vec<i64> = affected.into_iter().collect();
    materialise(tx, &affected, &added)?;
    Ok((changed, files))
}

/// Gives each playlist whose name has no region its discs' (see [`regions::of_playlist`]), as
/// Forma's own value: a gamelist's, an import's or the user's still wins. Returns the games
/// whose value changed.
fn playlist_regions(
    tx: &Transaction<'_>,
    roms: &[ScannedRom],
    ids: &HashMap<String, i64>,
) -> Result<Vec<i64>> {
    let mut old = tx.prepare_cached(
        "SELECT value FROM game_field WHERE game_id = ?1 AND field = ?2 AND source = ?3",
    )?;
    let mut put = tx.prepare_cached(
        "INSERT OR REPLACE INTO game_field (game_id, field, source, value) VALUES (?1, ?2, ?3, ?4)",
    )?;
    let mut drop = tx.prepare_cached(
        "DELETE FROM game_field WHERE game_id = ?1 AND field = ?2 AND source = ?3",
    )?;
    let forma = Source::Forma as i64;
    let mut changed = Vec::new();
    for rom in roms.iter().filter(|r| !r.discs.is_empty()) {
        let Some(&id) = ids.get(rom.path.to_string_lossy().as_ref()) else {
            continue;
        };
        let stem = |p: &Path| {
            p.file_stem()
                .map(|s| s.to_string_lossy().into_owned())
                .unwrap_or_default()
        };
        let discs: Vec<String> = rom.discs.iter().map(|d| stem(d)).collect();
        let discs: Vec<&str> = discs.iter().map(String::as_str).collect();
        let region = regions::of_playlist(&stem(&rom.path), &discs);
        let was: Option<String> = old
            .query_row(params![id, field::REGION, forma], |r| r.get(0))
            .optional()?;
        if was == region {
            continue;
        }
        match &region {
            Some(region) => put.execute(params![id, field::REGION, forma, region])?,
            None => drop.execute(params![id, field::REGION, forma])?,
        };
        changed.push(id);
    }
    Ok(changed)
}

/// Keeps each game's discs (`game_disc`) as its playlist lists them now: none for a game that
/// is not one. Whether any changed.
fn playlist_discs(
    tx: &Transaction<'_>,
    roms: &[ScannedRom],
    ids: &HashMap<String, i64>,
) -> Result<bool> {
    let mut old = tx.prepare_cached("SELECT path FROM game_disc WHERE game_id = ?1 ORDER BY n")?;
    let mut clear = tx.prepare_cached("DELETE FROM game_disc WHERE game_id = ?1")?;
    let mut put =
        tx.prepare_cached("INSERT INTO game_disc (game_id, n, path) VALUES (?1, ?2, ?3)")?;
    let mut changed = false;
    for rom in roms {
        let Some(&id) = ids.get(rom.path.to_string_lossy().as_ref()) else {
            continue;
        };
        let discs: Vec<String> = rom
            .discs
            .iter()
            .map(|d| d.to_string_lossy().into_owned())
            .collect();
        let was: Vec<String> = old
            .query_map([id], |r| r.get(0))?
            .collect::<rusqlite::Result<_>>()?;
        if was == discs {
            continue;
        }
        clear.execute([id])?;
        for (n, disc) in discs.iter().enumerate() {
            put.execute(params![id, i64::try_from(n).unwrap_or(i64::MAX), disc])?;
        }
        changed = true;
    }
    Ok(changed)
}

/// Compares the file's size and mtime with the last import. A file that disappeared counts
/// as changed, so its fields are dropped.
fn gamelist_changed(conn: &rusqlite::Connection, file: &Path) -> Result<bool> {
    let key = file.to_string_lossy();
    let previous: Option<(i64, i64)> = conn
        .query_row(
            "SELECT size, mtime_ns FROM import_file WHERE path = ?1",
            [&key],
            |r| Ok((r.get(0)?, r.get(1)?)),
        )
        .optional()?;
    Ok(file_stamp(file) != previous)
}

/// A file's size and modification time (ns), to tell whether it changed since last read.
pub(super) fn file_stamp(file: &Path) -> Option<(i64, i64)> {
    let meta = std::fs::metadata(file).ok()?;
    let mtime = meta
        .modified()
        .ok()?
        .duration_since(std::time::UNIX_EPOCH)
        .ok()?
        .as_nanos();
    Some((
        i64::try_from(meta.len()).unwrap_or(i64::MAX),
        i64::try_from(mtime).unwrap_or(i64::MAX),
    ))
}

/// A gamelist read off the disk: its size and time, and its entries; `None` when it is gone
/// or could not be read.
pub(super) struct ReadGamelist(Option<((i64, i64), crate::gamelist::Gamelist)>);

fn read_gamelist(system: &System, file: &Path, paths: &Paths) -> ReadGamelist {
    let Some(stamp) = file_stamp(file) else {
        return ReadGamelist(None);
    };
    match std::fs::read(file) {
        Ok(bytes) => {
            let xml = String::from_utf8_lossy(&bytes);
            ReadGamelist(Some((
                stamp,
                parse_gamelist(&xml, file, &system.rom_path, paths),
            )))
        }
        Err(e) => {
            let mut list = crate::gamelist::Gamelist::default();
            list.warnings
                .push(Warning::new(file, format!("cannot read: {e}")));
            ReadGamelist(Some(((-1, -1), list)))
        }
    }
}

/// Brings the system's gamelist layer in line with `read`, game by game: only a game whose
/// entries differ is written, and returned, to be built again. A scraper rewrites the file
/// after every game, and taking all of it again each time rewrote 2,000 games for one.
fn import_gamelist(
    tx: &Transaction<'_>,
    system: &System,
    file: &Path,
    read: ReadGamelist,
    ids: &HashMap<String, i64>,
    report: &mut RefreshReport,
) -> Result<Vec<i64>> {
    let source = Source::Gamelist as i64;
    let mut old: HashMap<i64, BTreeMap<String, String>> = HashMap::new();
    {
        let mut stmt = tx.prepare_cached(
            "SELECT f.game_id, f.field, f.value FROM game_field f JOIN game g ON g.id = f.game_id
             WHERE f.source = ?1 AND g.system = ?2",
        )?;
        let mut rows = stmt.query(params![source, system.name])?;
        while let Some(r) = rows.next()? {
            old.entry(r.get(0)?)
                .or_default()
                .insert(r.get(1)?, r.get(2)?);
        }
    }
    let key = file.to_string_lossy();
    // Gone, or unreadable: its fields are dropped (and an unreadable one read again next time).
    let mut new: HashMap<i64, BTreeMap<String, String>> = HashMap::new();
    match read.0 {
        None => {
            tx.execute("DELETE FROM import_file WHERE path = ?1", [&key])?;
        }
        Some((stamp, list)) => {
            report.warnings.extend(list.warnings);
            if stamp != (-1, -1) {
                for entry in list.entries {
                    let path = entry.path.to_string_lossy();
                    let Some(&id) = ids.get(path.as_ref()) else {
                        report.warnings.push(Warning::new(
                            file,
                            format!("`{path}` is listed but not on disk; skipped"),
                        ));
                        continue;
                    };
                    let fields = new.entry(id).or_default();
                    for (field, value) in entry.fields {
                        fields.insert(field.to_owned(), value);
                    }
                }
                tx.execute(
                    "INSERT INTO import_file (path, size, mtime_ns) VALUES (?1, ?2, ?3)
                     ON CONFLICT (path) DO UPDATE SET size = excluded.size,
                     mtime_ns = excluded.mtime_ns",
                    params![key, stamp.0, stamp.1],
                )?;
            }
        }
    }

    let mut clear =
        tx.prepare_cached("DELETE FROM game_field WHERE game_id = ?1 AND source = ?2")?;
    let mut insert = tx.prepare_cached(
        "INSERT INTO game_field (game_id, field, source, value) VALUES (?1, ?2, ?3, ?4)",
    )?;
    let mut changed = Vec::new();
    let games: HashSet<i64> = old.keys().chain(new.keys()).copied().collect();
    for id in games {
        let fields = new.get(&id);
        if old.get(&id) == fields {
            continue;
        }
        clear.execute(params![id, source])?;
        for (field, value) in fields.into_iter().flatten() {
            insert.execute(params![id, field, source, value])?;
        }
        changed.push(id);
    }
    Ok(changed)
}
