//! Which LaunchBox game each game is, as noted when it was scraped (see
//! `scraper::duplicates`): what it says is kept as given, read back by that module alone.

use std::collections::HashMap;

use rusqlite::params;

use super::Library;
use crate::error::Result;

impl Library {
    /// Notes what LaunchBox said of games, by id (`None`: it has no such game). A game gone
    /// meanwhile is left out.
    pub fn set_launchbox(&mut self, said: &[(i64, Option<String>)]) -> Result<()> {
        let tx = self.conn.transaction()?;
        {
            let mut put = tx.prepare_cached(
                "INSERT OR REPLACE INTO launchbox_match (game_id, found)
                 SELECT ?1, ?2 WHERE EXISTS (SELECT 1 FROM game WHERE id = ?1)",
            )?;
            for (id, found) in said {
                put.execute(params![id, found])?;
            }
        }
        tx.commit()?;
        Ok(())
    }

    /// What LaunchBox said of `system`'s games, by id: those it was asked about.
    pub fn launchbox_said(&self, system: &str) -> Result<HashMap<i64, Option<String>>> {
        let mut stmt = self.conn.prepare_cached(
            "SELECT m.game_id, m.found FROM launchbox_match m JOIN game g ON g.id = m.game_id
             WHERE g.system = ?1",
        )?;
        let said = stmt
            .query_map(params![system], |r| Ok((r.get(0)?, r.get(1)?)))?
            .collect::<rusqlite::Result<_>>()?;
        Ok(said)
    }
}
