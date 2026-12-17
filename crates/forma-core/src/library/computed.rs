//! What Forma works out for itself: RetroAchievements hashes and CRC32s (from romdex), and the
//! RA game ids they match. Stored as the lowest source, so an imported or user value always
//! wins and a hash imported from elsewhere is never replaced by one computed here.

use std::collections::HashMap;

use rusqlite::{OptionalExtension, params};
use serde::Serialize;

use super::{Library, Source, materialise};
use crate::error::Result;
use crate::field;

/// A system's match rate: games on disk, those with an RA hash, those matched to an RA game.
#[derive(Debug, Clone, PartialEq, Eq, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct RaMatch {
    pub system: String,
    pub games: i64,
    pub hashed: i64,
    pub matched: i64,
}

impl Library {
    /// Stores computed RA hashes for `system`'s games, by path relative to its folder. Returns
    /// how many changed.
    pub fn set_ra_hashes(&mut self, system: &str, hashes: &[(String, String)]) -> Result<usize> {
        // A new hash may be another game: its old match goes with it.
        self.set_computed(system, field::RA_HASH, Some(field::RA_GAME_ID), hashes)
    }

    /// Stores computed CRC32s (lowercase hex) for `system`'s games, by path relative to its
    /// folder: what netplay rooms name a game by. Returns how many changed.
    pub fn set_crc32s(&mut self, system: &str, crcs: &[(String, String)]) -> Result<usize> {
        self.set_computed(system, field::HASH_CRC32, None, crcs)
    }

    /// Stores `field` as Forma worked it out for `system`'s games, by path; a changed value
    /// drops Forma's `stale` field of that game.
    fn set_computed(
        &mut self,
        system: &str,
        field: &str,
        stale: Option<&str>,
        values: &[(String, String)],
    ) -> Result<usize> {
        let tx = self.conn.transaction()?;
        let mut changed = Vec::new();
        {
            let mut find =
                tx.prepare_cached("SELECT id FROM game WHERE system = ?1 AND path = ?2")?;
            let mut old = tx.prepare_cached(
                "SELECT value FROM game_field WHERE game_id = ?1 AND field = ?2 AND source = ?3",
            )?;
            let mut put = tx.prepare_cached(
                "INSERT OR REPLACE INTO game_field (game_id, field, source, value)
                 VALUES (?1, ?2, ?3, ?4)",
            )?;
            for (path, value) in values {
                let Some(id) = find
                    .query_row(params![system, path], |r| r.get::<_, i64>(0))
                    .ok()
                else {
                    continue;
                };
                let was: Option<String> = old
                    .query_row(params![id, field, Source::Forma as i64], |r| r.get(0))
                    .ok();
                if was.as_deref() != Some(value.as_str()) {
                    put.execute(params![id, field, Source::Forma as i64, value])?;
                    if let Some(stale) = stale {
                        tx.execute(
                            "DELETE FROM game_field WHERE game_id = ?1 AND field = ?2 AND source = ?3",
                            params![id, stale, Source::Forma as i64],
                        )?;
                    }
                    changed.push(id);
                }
            }
        }
        materialise(&tx, &changed, &[])?;
        tx.commit()?;
        Ok(changed.len())
    }

    /// The hash RetroAchievements would know this game's file by, once it has been read.
    pub fn ra_hash(&self, game_id: i64) -> Result<Option<String>> {
        Ok(self
            .conn
            .prepare_cached("SELECT ra_hash FROM game WHERE id = ?1")?
            .query_row([game_id], |r| r.get(0))
            .optional()?
            .flatten())
    }

    /// Games on disk with an RA hash but no RA game id: `(id, system, hash)`.
    pub fn unmatched_ra_hashes(&self) -> Result<Vec<(i64, String, String)>> {
        let mut stmt = self.conn.prepare_cached(
            "SELECT id, system, ra_hash FROM game
             WHERE present = 1 AND ra_hash IS NOT NULL AND ra_game_id IS NULL",
        )?;
        Ok(stmt
            .query_map([], |r| Ok((r.get(0)?, r.get(1)?, r.get(2)?)))?
            .collect::<rusqlite::Result<_>>()?)
    }

    /// Stores the RA game ids matched to games' hashes: `(game id, RA game id)`.
    pub fn set_ra_game_ids(&mut self, ids: &[(i64, i64)]) -> Result<()> {
        let tx = self.conn.transaction()?;
        {
            let mut put = tx.prepare_cached(
                "INSERT OR REPLACE INTO game_field (game_id, field, source, value)
                 VALUES (?1, ?2, ?3, ?4)",
            )?;
            for (game, ra) in ids {
                put.execute(params![
                    game,
                    field::RA_GAME_ID,
                    Source::Forma as i64,
                    ra.to_string()
                ])?;
            }
        }
        let games: Vec<i64> = ids.iter().map(|(g, _)| *g).collect();
        materialise(&tx, &games, &[])?;
        tx.commit()?;
        Ok(())
    }

    /// Per system, of `systems`: games on disk, hashed, matched.
    pub fn ra_match_report(&self, systems: &[String]) -> Result<Vec<RaMatch>> {
        let mut stmt = self.conn.prepare_cached(
            "SELECT system, COUNT(*), COUNT(ra_hash), COUNT(ra_game_id) FROM game
             WHERE present = 1 GROUP BY system ORDER BY system",
        )?;
        let all: HashMap<String, RaMatch> = stmt
            .query_map([], |r| {
                Ok(RaMatch {
                    system: r.get(0)?,
                    games: r.get(1)?,
                    hashed: r.get(2)?,
                    matched: r.get(3)?,
                })
            })?
            .map(|m| m.map(|m| (m.system.clone(), m)))
            .collect::<rusqlite::Result<_>>()?;
        Ok(systems.iter().filter_map(|s| all.get(s).cloned()).collect())
    }

    /// Stores `account`'s progress in RetroAchievements games (by RA id), as an answer gave it.
    pub fn set_ra_progress(
        &mut self,
        account: &str,
        progress: &HashMap<i64, crate::net::achievements::Progress>,
    ) -> Result<()> {
        let tx = self.conn.transaction()?;
        {
            let mut put = tx.prepare_cached(
                "INSERT OR REPLACE INTO ra_progress (account, ra_game_id, achievements, earned)
                 VALUES (?1, ?2, ?3, ?4)",
            )?;
            for (ra, p) in progress {
                put.execute(params![account, ra, p.achievements, p.earned])?;
            }
        }
        tx.commit()?;
        Ok(())
    }

    /// `account`'s progress in a game, as last stored; `None` when it is not matched to a
    /// RetroAchievements game, or that game's console has not been asked about yet.
    pub fn ra_progress(
        &self,
        account: &str,
        game: i64,
    ) -> Result<Option<crate::net::achievements::Progress>> {
        Ok(self
            .conn
            .query_row(
                "SELECT p.achievements, p.earned FROM game g
                 JOIN ra_progress p ON p.account = ?1 AND p.ra_game_id = g.ra_game_id
                 WHERE g.id = ?2",
                params![account, game],
                |r| {
                    Ok(crate::net::achievements::Progress {
                        achievements: r.get(0)?,
                        earned: r.get(1)?,
                    })
                },
            )
            .optional()?)
    }
}
