//! Games of a system that are one game under different names: `Rockman (Japan)` and `Mega Man
//! (USA)`. LaunchBox says which game each one is, by its name and alternate names, from Forma's
//! own copy of its data: nothing is asked of the network. Each game's is noted when it is
//! scraped ([`identify`]); its siblings are read from that ([`duplicates`]), never worked out
//! again over LaunchBox's data (a minute for a system on a Pi's disk, every time).
//!
//! LaunchBox sometimes holds one game twice: on PlayStation `Descent Maximum`, called
//! `Descent 2` in Europe, and a `Descent II` of its own. Two of its games are taken for one when
//! one gives the other's name as its name in a region, a file of the other is from that region,
//! and they came out within a year of each other. Names alone are not enough: LaunchBox's
//! regional names often belong to another game of the series (`Adventures of Lolo II` is Japan's
//! name for `Adventures of Lolo 3`, and a library's `Adventures of Lolo 2` is from the USA).

use std::collections::{BTreeMap, BTreeSet, HashMap, HashSet};
use std::path::Path;

use serde::{Deserialize, Serialize};

use super::regions;
use super::sources::launchbox;
use super::text::title_key;
use crate::library::{GameFile, Library};
use crate::paths::Paths;
use crate::systems::System;

/// Games LaunchBox says are one, under its name for it.
#[derive(Debug, Clone, PartialEq, Eq, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct DuplicateGroup {
    pub title: String,
    pub games: Vec<GameFile>,
}

/// The games of `system` that are another of its games under a different name, by what was
/// noted when they were scraped; `None` without LaunchBox's data. A group whose files all have
/// one title is left out: those are versions of one another, which Game versions lists.
pub fn duplicates(
    paths: &Paths,
    library: &Library,
    system: &str,
) -> Result<Option<Vec<DuplicateGroup>>, String> {
    if !data(paths).exists() {
        return Ok(None);
    }
    let text = |e: crate::Error| e.to_string();
    let games = library.game_files(system).map_err(text)?;
    let found: HashMap<i64, Found> = library
        .launchbox_said(system)
        .map_err(text)?
        .into_iter()
        .filter_map(|(id, said)| Some((id, serde_json::from_str(&said?).ok()?)))
        .collect();
    Ok(Some(groups(&games, &found)))
}

fn groups(games: &[GameFile], found: &HashMap<i64, Found>) -> Vec<DuplicateGroup> {
    let entries: BTreeMap<i64, &Found> = found.values().map(|f| (f.id, f)).collect();
    let mut from: HashMap<i64, HashSet<&str>> = HashMap::new();
    for game in games {
        if let Some(lb) = found.get(&game.id) {
            let stem = Path::new(&game.path)
                .file_stem()
                .map(|s| s.to_string_lossy().into_owned())
                .unwrap_or_default();
            let theirs: Vec<String> = regions::in_name(&stem)
                .into_iter()
                .map(str::to_owned)
                .collect();
            from.entry(lb.id)
                .or_default()
                .extend(launchbox::regions_of(&theirs));
        }
    }
    let one = same_game(&entries, &from);
    let mut groups: BTreeMap<i64, (String, Vec<&GameFile>)> = BTreeMap::new();
    for game in games {
        if let Some(lb) = found.get(&game.id) {
            let id = one[&lb.id];
            groups
                .entry(id)
                .or_insert_with(|| (entries[&id].title.clone(), Vec::new()))
                .1
                .push(game);
        }
    }
    let title_of = |game: &GameFile| {
        let stem = Path::new(&game.path)
            .file_stem()
            .map(|s| s.to_string_lossy().into_owned())
            .unwrap_or_default();
        let key = title_key(&stem);
        if key.is_empty() {
            title_key(&game.name)
        } else {
            key
        }
    };
    let mut out: Vec<DuplicateGroup> = groups
        .into_values()
        .filter(|(_, games)| {
            games
                .iter()
                .map(|g| title_of(g))
                .collect::<BTreeSet<_>>()
                .len()
                > 1
        })
        .map(|(title, games)| DuplicateGroup {
            title,
            games: games.into_iter().cloned().collect(),
        })
        .collect();
    out.sort_by_key(|g| g.title.to_lowercase());
    out
}

/// For each LaunchBox game in `entries` (by its id), the one it is taken for: the first of
/// those it is one game with (see the module), through any chain of them. `from` holds the
/// LaunchBox regions of the library's files of each.
fn same_game(
    entries: &BTreeMap<i64, &Found>,
    from: &HashMap<i64, HashSet<&str>>,
) -> HashMap<i64, i64> {
    let mut root: HashMap<i64, i64> = entries.keys().map(|&id| (id, id)).collect();
    fn top(root: &HashMap<i64, i64>, mut id: i64) -> i64 {
        while root[&id] != id {
            id = root[&id];
        }
        id
    }
    let mut by_name: HashMap<&str, Vec<i64>> = HashMap::new();
    for (id, f) in entries {
        by_name.entry(f.own.as_str()).or_default().push(*id);
    }
    for (a, f) in entries {
        for (name, region) in &f.regional {
            for b in by_name.get(name.as_str()).into_iter().flatten() {
                let other = entries[b];
                let near = match (f.year, other.year) {
                    (Some(x), Some(y)) => (x - y).abs() <= 1,
                    _ => true,
                };
                let there = from.get(b).is_some_and(|r| r.contains(region.as_str()));
                if b != a && near && there {
                    let (x, y) = (top(&root, *a), top(&root, *b));
                    root.insert(x.max(y), x.min(y));
                }
            }
        }
    }
    entries.keys().map(|&id| (id, top(&root, id))).collect()
}

/// LaunchBox's game for one of ours: its id and name, and, as compared, its name and its
/// regional names with their regions; the year it came out.
#[derive(Clone, Serialize, Deserialize)]
struct Found {
    id: i64,
    title: String,
    own: String,
    regional: Vec<(String, String)>,
    year: Option<i32>,
}

/// Forma's copy of LaunchBox's data.
fn data(paths: &Paths) -> std::path::PathBuf {
    paths.cache_dir().join("launchbox.db")
}

/// What LaunchBox said of one game, by its id, as noted: `None` when it has no such game.
pub type Said = (i64, Option<String>);

/// Which LaunchBox game each of `games` (of `system`) is, for [`Library::set_launchbox`]:
/// what to note when they are scraped. `None` without LaunchBox's data.
pub fn identify(
    paths: &Paths,
    system: &System,
    games: &[GameFile],
) -> Result<Option<Vec<Said>>, String> {
    let file = data(paths);
    let asked: Vec<(i64, &str, &str)> = games
        .iter()
        .map(|g| (g.id, g.name.as_str(), g.path.as_str()))
        .collect();
    let Some(mut found) = launchbox::identify(&file, &system.platforms, &asked)? else {
        return Ok(None);
    };
    let lb: Vec<i64> = found
        .values()
        .map(|f| f.0)
        .collect::<BTreeSet<_>>()
        .into_iter()
        .collect();
    let names = launchbox::names(&file, &lb)?;
    Ok(Some(
        games
            .iter()
            .map(|g| {
                let said = found.remove(&g.id).map(|(id, title)| {
                    let named = names.get(&id);
                    Found {
                        id,
                        own: title_key(named.map_or(title.as_str(), |n| n.name.as_str())),
                        regional: named
                            .map(|n| {
                                n.regional
                                    .iter()
                                    .map(|(name, region)| (title_key(name), region.clone()))
                                    .filter(|(name, _)| !name.is_empty())
                                    .collect()
                            })
                            .unwrap_or_default(),
                        year: named.and_then(|n| n.year),
                        title,
                    }
                });
                (g.id, said.and_then(|f| serde_json::to_string(&f).ok()))
            })
            .collect(),
    ))
}
