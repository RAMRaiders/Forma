//! Hashes already computed, keyed by path, size and modification time: a re-scan reads only
//! what changed. Kept, not rebuilt: hashing a collection of discs again is hours of reading on a
//! Pi, so a change of format migrates what is there, and a store a newer romdex wrote is used
//! as it is.

use std::path::Path;

use rusqlite::{Connection, OptionalExtension, params};

use crate::error::{Error, Result};
use crate::hash::{Hashes, Headerless};

/// What identifies a file's contents without reading them.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct Stamp {
    pub size: u64,
    pub mtime_ns: i64,
}

impl Stamp {
    pub fn of(path: &Path) -> Result<Self> {
        let meta = std::fs::metadata(path).map_err(|e| Error::io(path, e))?;
        let mtime_ns = meta
            .modified()
            .ok()
            .and_then(|t| t.duration_since(std::time::UNIX_EPOCH).ok())
            .map_or(0, |d| i64::try_from(d.as_nanos()).unwrap_or(i64::MAX));
        Ok(Self {
            size: meta.len(),
            mtime_ns,
        })
    }
}

pub struct Cache {
    conn: Connection,
}

/// What was learnt about a file.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct Entry {
    /// Of the ROM: the file itself, or the one file inside its archive.
    pub hashes: Hashes,
    /// The file the hashes are of, when not the file itself: the one inside a single-file
    /// archive, or a disc's main track (a CUE sheet's file, a CHD's `Track 03`).
    pub inner: Option<String>,
    /// The ROM's size: uncompressed, for an archive.
    pub size: u64,
    /// The RetroAchievements hash, and the console it was computed for: a hash for another
    /// console is not this file's, so a changed system mapping recomputes it.
    pub ra: Option<String>,
    pub ra_console: Option<u32>,
}

/// Bump when what is kept changes meaning, with a step from the version before (as
/// [`FROM_4`]): only what the change makes wrong is read again, never the whole store.
const VERSION: i64 = 5;
/// Before this, the store was a different table (no archives' inner files, no headers): those
/// early formats alone are built anew.
const FIRST_KEPT: i64 = 4;

/// From version 4: only archives that were not identified (several files inside) are read
/// again, as one named after a file it holds now is; the rest of the cache stands.
const FROM_4: &str = r"
DELETE FROM hash
WHERE inner IS NULL AND (lower(path) LIKE '%.zip' OR lower(path) LIKE '%.7z');
";

const SCHEMA: &str = r"
DROP TABLE IF EXISTS hash;
CREATE TABLE hash (
    path      TEXT PRIMARY KEY,
    size      INTEGER NOT NULL,
    mtime_ns  INTEGER NOT NULL,
    crc32     TEXT NOT NULL,
    md5       TEXT NOT NULL,
    sha1      TEXT NOT NULL,
    inner     TEXT,
    rom_size  INTEGER NOT NULL,
    ra        TEXT,
    ra_console INTEGER,
    -- Past a known header: its length and the hashes of what follows it.
    bare_header INTEGER,
    bare_crc32  TEXT,
    bare_md5    TEXT,
    bare_sha1   TEXT
) WITHOUT ROWID;
";

/// RetroAchievements hashes of discs taken before their whole contents are (a quick pass over a
/// collection that takes hours to read whole). Added beside `hash`, whatever its version.
const RA_SCHEMA: &str = r"
CREATE TABLE IF NOT EXISTS ra (
    path       TEXT PRIMARY KEY,
    size       INTEGER NOT NULL,
    mtime_ns   INTEGER NOT NULL,
    ra_console INTEGER NOT NULL,
    ra         TEXT
) WITHOUT ROWID;
";

impl Cache {
    pub fn open(path: &Path) -> Result<Self> {
        if let Some(dir) = path.parent() {
            std::fs::create_dir_all(dir).map_err(|e| Error::io(dir, e))?;
        }
        Self::init(Connection::open(path)?)
    }

    pub fn in_memory() -> Result<Self> {
        Self::init(Connection::open_in_memory()?)
    }

    fn init(conn: Connection) -> Result<Self> {
        conn.pragma_update(None, "journal_mode", "WAL")?;
        conn.pragma_update(None, "synchronous", "NORMAL")?;
        let version: i64 = conn.pragma_query_value(None, "user_version", |r| r.get(0))?;
        if version < FIRST_KEPT {
            conn.execute_batch(SCHEMA)?;
            conn.pragma_update(None, "user_version", VERSION)?;
        } else if version < VERSION {
            if version == 4 {
                conn.execute_batch(FROM_4)?;
            }
            conn.pragma_update(None, "user_version", VERSION)?;
        }
        // Newer than this romdex (an update rolled back): used as it is, and kept for the
        // newer one to come back to.
        conn.execute_batch(RA_SCHEMA)?;
        // Finds a moved file's hashes by its size and time (see `follow`).
        conn.execute_batch("CREATE INDEX IF NOT EXISTS hash_stamp ON hash (size, mtime_ns);")?;
        Ok(Self { conn })
    }

    /// The RetroAchievements hash taken of a disc on its own (see [`crate::ra_first`]), if it
    /// has not changed since: `Some(None)` when rcheevos could not hash it.
    pub fn get_ra(
        &self,
        path: &Path,
        stamp: Stamp,
        console: u32,
    ) -> Result<Option<Option<String>>> {
        Ok(self
            .conn
            .prepare_cached(
                "SELECT ra FROM ra WHERE path = ?1 AND size = ?2 AND mtime_ns = ?3
                 AND ra_console = ?4",
            )?
            .query_row(
                params![key(path), size(stamp.size), stamp.mtime_ns, console],
                |r| r.get(0),
            )
            .optional()?)
    }

    pub fn put_ra(&self, path: &Path, stamp: Stamp, console: u32, ra: Option<&str>) -> Result<()> {
        self.conn
            .prepare_cached(
                "INSERT OR REPLACE INTO ra (path, size, mtime_ns, ra_console, ra)
                 VALUES (?1, ?2, ?3, ?4, ?5)",
            )?
            .execute(params![
                key(path),
                size(stamp.size),
                stamp.mtime_ns,
                console,
                ra
            ])?;
        Ok(())
    }

    /// What is cached for the file, if it has not changed since. A file new to the store takes
    /// what is kept of one with its name, size and time (moved to another folder, or copied):
    /// it is not read again.
    pub fn get(&self, path: &Path, stamp: Stamp) -> Result<Option<Entry>> {
        if let Some(entry) = self.lookup(path, stamp)? {
            return Ok(Some(entry));
        }
        if self.follow(path, stamp)? {
            return self.lookup(path, stamp);
        }
        Ok(None)
    }

    /// The one kept file with `path`'s name, size and time, if there is only one: its row moves
    /// to `path` when its own file is gone, else it is copied there.
    fn follow(&self, path: &Path, stamp: Stamp) -> Result<bool> {
        let Some(name) = path.file_name() else {
            return Ok(false);
        };
        let mut found = Vec::new();
        {
            let mut stmt = self
                .conn
                .prepare_cached("SELECT path FROM hash WHERE size = ?1 AND mtime_ns = ?2")?;
            let mut rows = stmt.query(params![size(stamp.size), stamp.mtime_ns])?;
            while let Some(r) = rows.next()? {
                let other: String = r.get(0)?;
                if Path::new(&other).file_name() == Some(name) && other != key(path) {
                    found.push(other);
                }
            }
        }
        let [from] = found.as_slice() else {
            return Ok(false);
        };
        let sql = if Path::new(from).exists() {
            "INSERT OR REPLACE INTO hash (path, size, mtime_ns, crc32, md5, sha1, inner, rom_size,
                    ra, ra_console, bare_header, bare_crc32, bare_md5, bare_sha1)
             SELECT ?2, size, mtime_ns, crc32, md5, sha1, inner, rom_size, ra, ra_console,
                    bare_header, bare_crc32, bare_md5, bare_sha1 FROM hash WHERE path = ?1"
        } else {
            "UPDATE OR REPLACE hash SET path = ?2 WHERE path = ?1"
        };
        self.conn
            .prepare_cached(sql)?
            .execute(params![from, key(path)])?;
        Ok(true)
    }

    fn lookup(&self, path: &Path, stamp: Stamp) -> Result<Option<Entry>> {
        Ok(self
            .conn
            .prepare_cached(
                "SELECT crc32, md5, sha1, inner, rom_size, ra, ra_console, bare_header, bare_crc32,
                        bare_md5, bare_sha1 FROM hash
                 WHERE path = ?1 AND size = ?2 AND mtime_ns = ?3",
            )?
            .query_row(params![key(path), size(stamp.size), stamp.mtime_ns], |r| {
                Ok(Entry {
                    hashes: Hashes {
                        crc32: r.get(0)?,
                        md5: r.get(1)?,
                        sha1: r.get(2)?,
                        headerless: match (
                            r.get::<_, Option<i64>>(7)?,
                            r.get::<_, Option<String>>(8)?,
                            r.get::<_, Option<String>>(9)?,
                            r.get::<_, Option<String>>(10)?,
                        ) {
                            (Some(header), Some(crc32), Some(md5), Some(sha1)) => {
                                Some(Headerless {
                                    header: u64::try_from(header).unwrap_or(0),
                                    crc32,
                                    md5,
                                    sha1,
                                })
                            }
                            _ => None,
                        },
                    },
                    inner: r.get(3)?,
                    size: u64::try_from(r.get::<_, i64>(4)?).unwrap_or(0),
                    ra: r.get(5)?,
                    ra_console: r.get(6)?,
                })
            })
            .optional()?)
    }

    pub fn put(&self, path: &Path, stamp: Stamp, entry: &Entry) -> Result<()> {
        let bare = entry.hashes.headerless.as_ref();
        self.conn
            .prepare_cached(
                "INSERT INTO hash (path, size, mtime_ns, crc32, md5, sha1, inner, rom_size, ra,
                                   ra_console, bare_header, bare_crc32, bare_md5, bare_sha1)
                 VALUES (?1, ?2, ?3, ?4, ?5, ?6, ?7, ?8, ?9, ?10, ?11, ?12, ?13, ?14)
                 ON CONFLICT (path) DO UPDATE SET size = excluded.size,
                     mtime_ns = excluded.mtime_ns, crc32 = excluded.crc32, md5 = excluded.md5,
                     sha1 = excluded.sha1, inner = excluded.inner, rom_size = excluded.rom_size,
                     ra = excluded.ra, ra_console = excluded.ra_console,
                     bare_header = excluded.bare_header, bare_crc32 = excluded.bare_crc32,
                     bare_md5 = excluded.bare_md5, bare_sha1 = excluded.bare_sha1",
            )?
            .execute(params![
                key(path),
                size(stamp.size),
                stamp.mtime_ns,
                entry.hashes.crc32,
                entry.hashes.md5,
                entry.hashes.sha1,
                entry.inner,
                size(entry.size),
                entry.ra,
                entry.ra_console,
                bare.map(|b| size(b.header)),
                bare.map(|b| &b.crc32),
                bare.map(|b| &b.md5),
                bare.map(|b| &b.sha1),
            ])?;
        Ok(())
    }
}

fn key(path: &Path) -> String {
    path.to_string_lossy().into_owned()
}

fn size(n: u64) -> i64 {
    i64::try_from(n).unwrap_or(i64::MAX)
}

#[cfg(test)]
mod tests {
    use super::*;

    fn hashes(tag: &str) -> Entry {
        Entry {
            hashes: Hashes {
                crc32: tag.into(),
                md5: tag.into(),
                sha1: tag.into(),
                headerless: Some(Headerless {
                    header: 16,
                    crc32: format!("{tag}-bare"),
                    md5: format!("{tag}-bare"),
                    sha1: format!("{tag}-bare"),
                }),
            },
            inner: Some(format!("{tag}.nes")),
            size: 7,
            ra: Some(format!("{tag}-ra")),
            ra_console: Some(7),
        }
    }

    #[test]
    fn a_moved_file_keeps_its_hashes_and_a_copy_gets_them_too() {
        let dir = tempfile::tempdir().unwrap();
        let cache = Cache::in_memory().unwrap();
        let stamp = Stamp {
            size: 9,
            mtime_ns: 42,
        };
        let old = dir.path().join("sub/Game.gba");
        let new = dir.path().join("Game.gba");
        cache.put(&old, stamp, &hashes("game")).unwrap();
        // Another name, or another time: not the same file.
        assert_eq!(
            cache.get(&dir.path().join("Other.gba"), stamp).unwrap(),
            None
        );
        let later = Stamp {
            mtime_ns: 43,
            ..stamp
        };
        assert_eq!(cache.get(&new, later).unwrap(), None);

        // Moved (the old file is gone): the row follows it.
        assert_eq!(cache.get(&new, stamp).unwrap(), Some(hashes("game")));
        assert_eq!(cache.lookup(&old, stamp).unwrap(), None);

        // Copied (the first is still there): both keep them.
        std::fs::write(&new, b"x").unwrap();
        let copy = dir.path().join("copy/Game.gba");
        assert_eq!(cache.get(&copy, stamp).unwrap(), Some(hashes("game")));
        assert_eq!(cache.lookup(&new, stamp).unwrap(), Some(hashes("game")));
    }

    #[test]
    fn a_store_from_a_newer_romdex_is_kept_as_it_is() {
        let dir = tempfile::tempdir().unwrap();
        let file = dir.path().join("cache.db");
        let stamp = Stamp {
            size: 1,
            mtime_ns: 1,
        };
        {
            let cache = Cache::open(&file).unwrap();
            cache.put(Path::new("/a"), stamp, &hashes("kept")).unwrap();
            cache
                .conn
                .pragma_update(None, "user_version", VERSION + 1)
                .unwrap();
        }
        let cache = Cache::open(&file).unwrap();
        assert_eq!(
            cache.get(Path::new("/a"), stamp).unwrap(),
            Some(hashes("kept"))
        );
        let version: i64 = cache
            .conn
            .pragma_query_value(None, "user_version", |r| r.get(0))
            .unwrap();
        assert_eq!(version, VERSION + 1);
    }

    #[test]
    fn an_old_cache_is_dropped_not_misread() {
        let dir = tempfile::tempdir().unwrap();
        let file = dir.path().join("cache.db");
        {
            let conn = Connection::open(&file).unwrap();
            conn.execute_batch("CREATE TABLE hash (path TEXT PRIMARY KEY, crc32 TEXT);")
                .unwrap();
            conn.execute("INSERT INTO hash VALUES ('/a', 'old')", [])
                .unwrap();
        }
        let cache = Cache::open(&file).unwrap();
        let stamp = Stamp {
            size: 1,
            mtime_ns: 1,
        };
        assert_eq!(cache.get(Path::new("/a"), stamp).unwrap(), None);
        cache.put(Path::new("/a"), stamp, &hashes("new")).unwrap();
        assert_eq!(
            cache.get(Path::new("/a"), stamp).unwrap(),
            Some(hashes("new"))
        );
    }

    #[test]
    fn from_version_4_only_unidentified_archives_are_read_again() {
        let dir = tempfile::tempdir().unwrap();
        let file = dir.path().join("cache.db");
        let stamp = Stamp {
            size: 1,
            mtime_ns: 1,
        };
        let whole = Entry {
            inner: None,
            ..hashes("set")
        };
        {
            let cache = Cache::open(&file).unwrap();
            cache
                .put(Path::new("/nes/One.zip"), stamp, &hashes("one"))
                .unwrap();
            cache
                .put(Path::new("/nes/Merged (USA).zip"), stamp, &whole)
                .unwrap();
            cache
                .put(Path::new("/snes/Merged (USA).7Z"), stamp, &whole)
                .unwrap();
            cache
                .put(Path::new("/nes/Plain.nes"), stamp, &whole)
                .unwrap();
            cache.conn.pragma_update(None, "user_version", 4).unwrap();
        }
        let cache = Cache::open(&file).unwrap();
        let got = |p: &str| cache.get(Path::new(p), stamp).unwrap();
        assert_eq!(got("/nes/One.zip"), Some(hashes("one")));
        assert_eq!(got("/nes/Merged (USA).zip"), None);
        assert_eq!(got("/snes/Merged (USA).7Z"), None);
        assert_eq!(got("/nes/Plain.nes"), Some(whole));
    }

    #[test]
    fn returns_hashes_only_while_the_file_is_unchanged() {
        let cache = Cache::in_memory().unwrap();
        let path = Path::new("/roms/nes/a.nes");
        let stamp = Stamp {
            size: 40976,
            mtime_ns: 7,
        };
        cache.put(path, stamp, &hashes("one")).unwrap();
        assert_eq!(cache.get(path, stamp).unwrap(), Some(hashes("one")));
        assert_eq!(
            cache
                .get(
                    path,
                    Stamp {
                        mtime_ns: 8,
                        ..stamp
                    }
                )
                .unwrap(),
            None
        );
        assert_eq!(cache.get(path, Stamp { size: 1, ..stamp }).unwrap(), None);

        cache
            .put(
                path,
                Stamp {
                    mtime_ns: 8,
                    ..stamp
                },
                &hashes("two"),
            )
            .unwrap();
        assert_eq!(
            cache
                .get(
                    path,
                    Stamp {
                        mtime_ns: 8,
                        ..stamp
                    }
                )
                .unwrap(),
            Some(hashes("two"))
        );
    }

    #[test]
    fn persists_on_disk() {
        let dir = tempfile::tempdir().unwrap();
        let file = dir.path().join("deep/cache.db");
        let stamp = Stamp {
            size: 1,
            mtime_ns: 1,
        };
        {
            let cache = Cache::open(&file).unwrap();
            cache.put(Path::new("/a"), stamp, &hashes("a")).unwrap();
        }
        let cache = Cache::open(&file).unwrap();
        assert!(cache.get(Path::new("/a"), stamp).unwrap().is_some());
    }
}
