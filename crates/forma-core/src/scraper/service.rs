//! The scraper as a service, shared by both of Forma's UIs: its sources (built in, then the
//! scraper add-ons), the user's choices and accounts, a run over a game, a system or the whole
//! library, and the offers for one game to pick from. What the UI adds is how it hears of a
//! run (`RunHooks`) and what the theme in use asks for (`Needs`).

use std::collections::{BTreeMap, HashSet};
use std::ops::DerefMut;
use std::sync::atomic::{AtomicBool, AtomicU64, Ordering};
use std::sync::{Arc, Mutex, MutexGuard, PoisonError, RwLock};

use serde::{Deserialize, Serialize};

use super::{
    CONFIG_SETTING, CREDENTIALS_SETTING, Config, Credential, Credentials, MediaKind, Needs, Source,
    SourceChoice, pick,
};
use crate::addons::runtime::{ScraperAddon, Script};
use crate::error::{Error, Result};
use crate::host::Shell;
use crate::library::{Game, Library, NameStyle};
use crate::net::Http;
use crate::paths::Paths;
use crate::systems::System;

/// How many problems a run keeps to show.
const PROBLEMS_KEPT: usize = 20;

/// What a run is doing, or did.
#[derive(Debug, Clone, Default, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct RunStatus {
    pub running: bool,
    /// What it is over: a game's name, a system's, or "Everything".
    pub scope: Option<String>,
    /// One game's run (from its own page), not systems' or everything's.
    pub single: bool,
    pub total: usize,
    pub done: usize,
    /// Games something was found for.
    pub found: usize,
    /// Games no source knew.
    pub not_found: usize,
    /// Games that already had everything asked for.
    pub skipped: usize,
    /// Games passed by as scraped before (the run skips those), whatever they lack.
    pub scraped_before: usize,
    /// The game being scraped now.
    pub current: Option<String>,
    /// The latest problems: a source refusing, a file not written.
    pub problems: Vec<String>,
    pub stopped: bool,
}

impl RunStatus {
    /// What a run did, in a line: `12 found · 3 not found · 1736 skipped, scraped before`.
    pub fn summary(&self) -> String {
        let mut parts = vec![
            format!("{} found", self.found),
            format!("{} not found", self.not_found),
        ];
        if self.skipped > 0 {
            parts.push(format!("{} had everything", self.skipped));
        }
        if self.scraped_before > 0 {
            parts.push(format!("{} skipped, scraped before", self.scraped_before));
        }
        parts.join(" · ")
    }

    /// Keeps a problem once, the latest ones only.
    fn note(&mut self, problem: String) {
        if !self.problems.contains(&problem) {
            self.problems.push(problem);
            let extra = self.problems.len().saturating_sub(PROBLEMS_KEPT);
            self.problems.drain(..extra);
        }
    }
}

#[derive(Debug, Clone, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct CredentialInfo {
    pub key: String,
    pub label: String,
    pub secret: bool,
    pub required: bool,
    /// Whether the user entered it.
    pub set: bool,
    /// What was entered, for one that is not secret.
    pub value: Option<String>,
}

#[derive(Debug, Clone, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct SourceInfo {
    pub id: String,
    pub name: String,
    pub about: String,
    pub enabled: bool,
    /// Every required credential is entered.
    pub ready: bool,
    pub needs: Vec<CredentialInfo>,
    pub gives: Vec<MediaKind>,
    pub metadata: bool,
}

#[derive(Debug, Clone, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct MediaKindInfo {
    pub kind: MediaKind,
    pub label: &'static str,
}

#[derive(Debug, Clone, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct ScraperSettings {
    /// In the order they are asked.
    pub sources: Vec<SourceInfo>,
    /// The kinds a run fetches: the theme's ([`Config::all_media`]).
    pub media: Vec<MediaKind>,
    /// Every kind there is, with its name.
    pub media_kinds: Vec<MediaKindInfo>,
    pub replace: bool,
    /// Games already scraped are left as they are.
    pub skip_scraped: bool,
    /// The ROM's own regions come before `regions`.
    pub own_region: bool,
    /// The regions preferred, best first.
    pub regions: Vec<String>,
    /// Every region there is to prefer.
    pub all_regions: Vec<String>,
    /// Manuals are downloaded, when the theme draws them.
    pub manuals: bool,
    /// How games' names are shown and sorted.
    pub name_style: NameStyle,
    /// The phrases [`NameStyle::SubjectFirst`] moves to the end.
    pub name_prefixes: Vec<String>,
    /// What the theme in use asks for, if anything.
    pub theme: Option<ThemeNeedsInfo>,
}

/// What the theme in use asks the scraper for.
#[derive(Debug, Clone, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct ThemeNeedsInfo {
    /// The theme's name.
    pub name: String,
    /// The view these needs are for, when the theme asks for more in some views.
    pub view: Option<String>,
    pub media: Vec<MediaKind>,
    /// Details beyond the usual ones, e.g. `ageRating`.
    pub fields: Vec<String>,
    /// Every kind the theme draws; empty when it does not say.
    pub shows: Vec<MediaKind>,
    /// Kinds drawn only when another is missing: the kind, and the one it replaces.
    pub backups: BTreeMap<String, MediaKind>,
}

/// What the user changes of the scraper's settings: the rest stays. `sources` is the whole
/// list, in order.
#[derive(Debug, Clone, Default, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct ConfigChange {
    pub sources: Option<Vec<SourceChoice>>,
    pub replace: Option<bool>,
    pub skip_scraped: Option<bool>,
    pub own_region: Option<bool>,
    pub regions: Option<Vec<String>>,
    pub manuals: Option<bool>,
    pub name_style: Option<NameStyle>,
    pub name_prefixes: Option<Vec<String>>,
}

impl ConfigChange {
    /// Games' names change: every list shows them anew.
    pub fn renames(&self) -> bool {
        self.name_style.is_some() || self.name_prefixes.is_some()
    }
}

/// What to scrape.
#[derive(Debug, Clone, Deserialize)]
#[serde(tag = "kind", rename_all = "camelCase")]
pub enum Scope {
    Game {
        id: i64,
    },
    System {
        name: String,
    },
    /// Several systems, in the library's order.
    Systems {
        names: Vec<String>,
    },
    All,
}

/// How a UI hears of a run, and what it does around it.
pub trait RunHooks {
    /// After each game, and at the end.
    fn progress(&mut self, _status: &RunStatus) {}
    /// A game's pictures were replaced, often under the same names: show them afresh.
    fn media_changed(&mut self, _game: i64) {}
    /// Before each game: a UI that runs its background work in turns waits for its turn.
    fn before_game(&mut self, _status: &RunStatus) {}
    /// The run wrote a system's gamelist: read it into the library again.
    fn refresh(&mut self, system: &str);
    /// The run is over.
    fn ended(&mut self, _status: &RunStatus) {}
}

/// The sources, the run going on (or the last one) and the offers last asked for.
pub struct Scraping {
    sources: RwLock<Arc<Vec<Box<dyn Source>>>>,
    /// The add-ons' sources must be read again (at start, and after an add-on changed).
    stale: AtomicBool,
    /// How add-ons reach the network: theirs, so a script never holds Forma's state.
    addon_http: Arc<dyn Http>,
    /// What runs a verified add-on's system part.
    addon_shell: Arc<dyn Shell>,
    /// The music add-ons' stations must be fetched again.
    pub music_stale: AtomicBool,
    status: Mutex<RunStatus>,
    stop: AtomicBool,
    /// The offers last asked for, for the user to pick from.
    picking: Mutex<Option<pick::Picking>>,
    /// Counts the asks for offers: only the latest keeps its answer in `picking`, so one the
    /// user cancelled, answering late, does not replace the offers of the game after it.
    asks: AtomicU64,
}

/// The sources, the user's choices, and their accounts.
pub type Loaded = (
    Arc<Vec<Box<dyn Source>>>,
    Config,
    BTreeMap<String, Credentials>,
);

impl Scraping {
    pub fn new(addon_http: Arc<dyn Http>, addon_shell: Arc<dyn Shell>) -> Self {
        Self {
            sources: RwLock::new(Arc::new(super::builtin())),
            stale: AtomicBool::new(true),
            addon_http,
            addon_shell,
            music_stale: AtomicBool::new(true),
            status: Mutex::new(RunStatus::default()),
            stop: AtomicBool::new(false),
            picking: Mutex::new(None),
            asks: AtomicU64::new(0),
        }
    }

    /// The add-ons changed: read them again before the sources are next used.
    pub fn addons_changed(&self) {
        self.stale.store(true, Ordering::SeqCst);
        self.music_stale.store(true, Ordering::SeqCst);
    }

    /// An add-on's script, ready to call; `None` for one that cannot run.
    pub fn script(&self, addon: &crate::addons::Addon) -> Option<Script> {
        Script::new(addon, self.addon_http.clone(), self.addon_shell.clone())
    }

    pub fn shell(&self) -> &dyn Shell {
        &*self.addon_shell
    }

    /// Every source: built in, then each usable scraper add-on that is turned on. A run holds
    /// its own copy, so changing add-ons never waits for it.
    pub fn sources(&self, paths: &Paths, library: &Library) -> Arc<Vec<Box<dyn Source>>> {
        if self.stale.swap(false, Ordering::SeqCst) {
            let disabled = crate::addons::disabled(
                library
                    .setting(crate::addons::DISABLED_SETTING)
                    .ok()
                    .flatten()
                    .as_deref(),
            );
            let mut all = super::builtin();
            for addon in crate::addons::discover(paths) {
                if disabled.contains(&addon.id) {
                    continue;
                }
                if let Some(source) = self
                    .script(&addon)
                    .and_then(|script| ScraperAddon::new(&addon, script))
                {
                    all.push(Box::new(source));
                }
            }
            *self.sources.write().unwrap_or_else(PoisonError::into_inner) = Arc::new(all);
        }
        self.sources
            .read()
            .unwrap_or_else(PoisonError::into_inner)
            .clone()
    }

    fn status_mut(&self) -> MutexGuard<'_, RunStatus> {
        self.status.lock().unwrap_or_else(PoisonError::into_inner)
    }

    /// What the run is doing, or did.
    pub fn status(&self) -> RunStatus {
        self.status_mut().clone()
    }

    fn picking(&self) -> MutexGuard<'_, Option<pick::Picking>> {
        self.picking.lock().unwrap_or_else(PoisonError::into_inner)
    }

    /// The sources, the user's choices (what the theme in use `needs` among them) and accounts.
    pub fn load(&self, paths: &Paths, library: &Library, needs: Option<Needs>) -> Result<Loaded> {
        let sources = self.sources(paths, library);
        let mut config = Config::load(library.setting(CONFIG_SETTING)?.as_deref(), &sources);
        if let Some(needs) = needs {
            config.needs = needs;
        }
        let credentials = super::load_credentials(library.setting(CREDENTIALS_SETTING)?.as_deref());
        Ok((sources, config, credentials))
    }

    /// The settings as the UI shows them; `theme` what the theme in use asks for.
    pub fn settings(
        &self,
        paths: &Paths,
        library: &Library,
        needs: Option<Needs>,
        theme: Option<ThemeNeedsInfo>,
    ) -> Result<ScraperSettings> {
        let (all, config, credentials) = self.load(paths, library, needs)?;
        let names = library.name_rule()?;
        let empty = Credentials::new();
        let sources = config
            .sources
            .iter()
            .filter_map(|choice| {
                let source = all.iter().find(|s| s.id() == choice.id)?;
                let mine = credentials.get(source.id()).unwrap_or(&empty);
                Some(SourceInfo {
                    id: source.id().to_owned(),
                    name: source.name().to_owned(),
                    about: source.about().to_owned(),
                    enabled: choice.enabled,
                    ready: source.ready(mine),
                    needs: source
                        .needs()
                        .iter()
                        .map(|c: &Credential| {
                            let value = mine.get(c.key.as_ref()).filter(|v| !v.trim().is_empty());
                            CredentialInfo {
                                key: c.key.to_string(),
                                label: c.label.to_string(),
                                secret: c.secret,
                                required: c.required,
                                set: value.is_some(),
                                value: value.filter(|_| !c.secret).cloned(),
                            }
                        })
                        .collect(),
                    gives: source.gives().to_vec(),
                    metadata: source.has_metadata(),
                })
            })
            .collect();
        Ok(ScraperSettings {
            sources,
            media: config.all_media(),
            media_kinds: MediaKind::ALL
                .iter()
                .map(|k| MediaKindInfo {
                    kind: *k,
                    label: k.label(),
                })
                .collect(),
            replace: config.replace,
            skip_scraped: config.skip_scraped,
            own_region: config.own_region,
            regions: config.regions,
            all_regions: super::regions::REGIONS.map(str::to_owned).to_vec(),
            manuals: config.manuals,
            name_style: names.style,
            name_prefixes: names.prefixes,
            theme,
        })
    }

    /// Changes what is given; the rest stays.
    pub fn configure(
        &self,
        paths: &Paths,
        library: &mut Library,
        change: ConfigChange,
    ) -> Result<()> {
        let (all, mut config, _) = self.load(paths, library, None)?;
        if let Some(sources) = change.sources {
            config.sources = sources;
        }
        if let Some(replace) = change.replace {
            config.replace = replace;
        }
        if let Some(skip_scraped) = change.skip_scraped {
            config.skip_scraped = skip_scraped;
        }
        if let Some(own_region) = change.own_region {
            config.own_region = own_region;
        }
        if let Some(regions) = change.regions {
            config.regions = regions;
        }
        if let Some(manuals) = change.manuals {
            config.manuals = manuals;
        }
        if change.name_style.is_some() || change.name_prefixes.is_some() {
            let mut names = library.name_rule()?;
            if let Some(style) = change.name_style {
                names.style = style;
            }
            if let Some(prefixes) = change.name_prefixes {
                names.prefixes = prefixes;
            }
            library.set_name_rule(&names)?;
        }
        // Through `load` again: unknown sources dropped, missing ones added.
        let config = Config::load(Some(&json(&config)?), &all);
        library.set_setting(CONFIG_SETTING, Some(&json(&config)?))
    }

    /// Sets (or, with no value, clears) one of a source's credentials.
    pub fn set_credential(
        &self,
        paths: &Paths,
        library: &mut Library,
        source: &str,
        key: &str,
        value: Option<&str>,
    ) -> Result<()> {
        let (all, _, mut credentials) = self.load(paths, library, None)?;
        let known = all
            .iter()
            .find(|s| s.id() == source)
            .ok_or_else(|| Error::NotFound(format!("no source `{source}`")))?;
        if !known.needs().iter().any(|c| c.key == key) {
            return Err(Error::Invalid(format!("{} has no `{key}`", known.name())));
        }
        let mine = credentials.entry(source.to_owned()).or_default();
        match value.map(str::trim).filter(|v| !v.is_empty()) {
            Some(v) => {
                mine.insert(key.to_owned(), v.to_owned());
            }
            None => {
                mine.remove(key);
            }
        }
        credentials.retain(|_, c| !c.is_empty());
        library.set_setting(CREDENTIALS_SETTING, Some(&json(&credentials)?))
    }

    /// Sets up a run over `scope`: its name and games, and the status it starts from. One run
    /// at a time: `Busy` while one goes on. The run itself is `run`, on its own thread.
    pub fn begin(&self, library: &Library, scope: &Scope) -> Result<(RunStatus, Vec<i64>)> {
        let (label, ids) = games_in(library, scope)?;
        let mut status = self.status_mut();
        if status.running {
            return Err(Error::Busy("the scraper is already running".into()));
        }
        *status = RunStatus {
            running: true,
            scope: Some(label),
            single: matches!(scope, Scope::Game { .. }),
            total: ids.len(),
            ..RunStatus::default()
        };
        self.stop.store(false, Ordering::SeqCst);
        Ok((status.clone(), ids))
    }

    /// Stops the run after the game it is on.
    pub fn stop(&self) {
        self.stop.store(true, Ordering::SeqCst);
    }

    /// Whether the run was asked to stop.
    pub fn stopping(&self) -> &AtomicBool {
        &self.stop
    }

    /// The run itself, one game at a time, after `begin`. `library` gives the library for a
    /// moment each time it is read (a run must not hold it).
    pub fn run<L: DerefMut<Target = Library>>(
        &self,
        http: &dyn Http,
        paths: &Paths,
        library: impl Fn() -> Result<L>,
        needs: Option<Needs>,
        ids: &[i64],
        hooks: &mut dyn RunHooks,
    ) {
        let loaded = library().and_then(|lib| self.load(paths, &lib, needs));
        let (sources, config, credentials) = match loaded {
            Ok(loaded) => loaded,
            Err(e) => {
                let mut status = self.status_mut();
                status.running = false;
                status.problems.push(e.to_string());
                hooks.progress(&status);
                hooks.ended(&status);
                return;
            }
        };
        let mut out_of_service = HashSet::new();
        // Systems whose gamelists the run wrote, brought in line at its end, and their games.
        let mut written: BTreeMap<String, (System, Vec<i64>)> = BTreeMap::new();
        for id in ids {
            hooks.before_game(&self.status());
            if self.stop.load(Ordering::SeqCst) {
                self.status_mut().stopped = true;
                break;
            }
            let target = library().and_then(|lib| lib.launch_target(*id));
            let (game, system) = match target {
                Ok(Some(found)) => found,
                Ok(None) => continue,
                Err(e) => {
                    self.status_mut().note(e.to_string());
                    continue;
                }
            };
            {
                let mut status = self.status_mut();
                status.current = Some(game.name.clone());
                hooks.progress(&status);
            }
            written
                .entry(system.name.clone())
                .or_insert_with(|| (system.clone(), Vec::new()))
                .1
                .push(*id);
            let outcome = super::scrape_game(
                http,
                paths,
                &sources,
                &config,
                &credentials,
                &game,
                &system,
                &mut out_of_service,
            );
            if outcome.as_ref().is_ok_and(|o| !o.media.is_empty()) {
                hooks.media_changed(*id);
            }
            let mut status = self.status_mut();
            status.done += 1;
            match outcome {
                Ok(o) if o.scraped_before => status.scraped_before += 1,
                Ok(o) if o.skipped => status.skipped += 1,
                Ok(o) => {
                    if o.found() {
                        status.found += 1;
                    } else {
                        status.not_found += 1;
                    }
                    for p in o.problems {
                        status.note(p);
                    }
                }
                Err(e) => {
                    status.not_found += 1;
                    status.note(format!("{}: {e}", game.name));
                }
            }
            // Every source is out of service: nothing more can be found.
            let usable = config.sources.iter().filter(|c| c.enabled).any(|c| {
                !out_of_service.contains(&c.id)
                    && sources.iter().any(|s| {
                        s.id() == c.id
                            && s.ready(credentials.get(&c.id).unwrap_or(&BTreeMap::new()))
                    })
            });
            if !usable {
                status.note("No source can be asked: check their settings".to_owned());
                break;
            }
        }
        for (name, (system, ids)) in &written {
            hooks.refresh(name);
            note_launchbox(paths, &library, system, ids);
        }
        let mut status = self.status_mut();
        status.running = false;
        status.current = None;
        hooks.progress(&status);
        hooks.ended(&status);
    }

    /// Asks every source that is on and set up about a game, for the user to pick from.
    pub fn offers(
        &self,
        http: &dyn Http,
        paths: &Paths,
        library: &Library,
        needs: Option<Needs>,
        id: i64,
    ) -> Result<pick::Offers> {
        let ask = self.asks.fetch_add(1, Ordering::SeqCst) + 1;
        let (sources, config, credentials) = self.load(paths, library, needs)?;
        let (game, system) = target(library, id)?;
        let picking = pick::gather(http, paths, &sources, &config, &credentials, &game, &system);
        let offers = picking.offers.clone();
        let mut last = self.picking();
        if self.asks.load(Ordering::SeqCst) == ask {
            *last = Some(picking);
        }
        Ok(offers)
    }

    /// A small picture of one of the offers; `None` when it is not a picture or cannot be
    /// fetched.
    pub fn preview(&self, http: &dyn Http, offer: usize) -> Option<String> {
        let picking = self.picking().clone();
        picking.and_then(|p| p.preview(http, offer))
    }

    /// Writes what the user picked from the offers, then `refresh`es its system; returns what
    /// could not be saved.
    // The picked text and media, and how the UI reads the system again: each its own.
    #[allow(clippy::too_many_arguments)]
    pub fn apply<L: DerefMut<Target = Library>>(
        &self,
        http: &dyn Http,
        paths: &Paths,
        library: impl Fn() -> Result<L>,
        id: i64,
        text: &BTreeMap<String, String>,
        media: &[usize],
        refresh: impl FnOnce(&str),
    ) -> Result<Vec<String>> {
        let picking = self
            .picking()
            .clone()
            .filter(|p| p.game == id)
            .ok_or_else(|| Error::Invalid("these offers are out of date".into()))?;
        let (game, system) = target(&*library()?, id)?;
        let problems = pick::apply(http, paths, &picking, &game, &system, text, media)?;
        refresh(&system.name);
        note_launchbox(paths, &library, &system, &[id]);
        Ok(problems)
    }
}

fn json(value: &impl Serialize) -> Result<String> {
    serde_json::to_string(value).map_err(|e| Error::Invalid(e.to_string()))
}

/// A game and its system, or why not.
pub fn target(library: &Library, id: i64) -> Result<(Game, System)> {
    library
        .launch_target(id)?
        .ok_or_else(|| Error::NotFound(format!("no game {id}")))
}

/// A run's name and its games, in library order.
pub fn games_in(library: &Library, scope: &Scope) -> Result<(String, Vec<i64>)> {
    Ok(match scope {
        Scope::Game { id } => {
            let game = library
                .game(*id)?
                .ok_or_else(|| Error::NotFound(format!("no game {id}")))?;
            (game.name, vec![*id])
        }
        Scope::System { name } => {
            let system = library
                .systems()?
                .into_iter()
                .find(|s| s.name == *name)
                .ok_or_else(|| Error::NotFound(format!("no system `{name}`")))?;
            let ids = library.game_files(name)?.iter().map(|g| g.id).collect();
            (system.fullname, ids)
        }
        Scope::Systems { names } => {
            let chosen: Vec<_> = library
                .systems_in_order()?
                .into_iter()
                .filter(|s| names.contains(&s.name))
                .collect();
            if chosen.is_empty() {
                return Err(Error::Invalid("no system chosen".into()));
            }
            let mut ids = Vec::new();
            for system in &chosen {
                ids.extend(library.game_files(&system.name)?.iter().map(|g| g.id));
            }
            let name = match chosen.as_slice() {
                [one] => one.fullname.clone(),
                many => format!("{} systems", many.len()),
            };
            (name, ids)
        }
        Scope::All => {
            let mut ids = Vec::new();
            for system in library.systems_in_order()? {
                ids.extend(library.game_files(&system.name)?.iter().map(|g| g.id));
            }
            ("Everything".to_owned(), ids)
        }
    })
}

/// Notes which LaunchBox game each of `ids` (games of `system`, just scraped) is, for their
/// siblings: LaunchBox's data is read without the library, which is held only to note it.
pub fn note_launchbox<L: DerefMut<Target = Library>>(
    paths: &Paths,
    library: &impl Fn() -> Result<L>,
    system: &System,
    ids: &[i64],
) {
    let games = match library().and_then(|lib| lib.game_files(&system.name)) {
        Ok(games) => games
            .into_iter()
            .filter(|g| ids.contains(&g.id))
            .collect::<Vec<_>>(),
        Err(e) => return eprintln!("forma: LaunchBox's games for {}: {e}", system.name),
    };
    match super::duplicates::identify(paths, system, &games) {
        Ok(Some(said)) => {
            if let Err(e) = library().and_then(|mut lib| lib.set_launchbox(&said)) {
                eprintln!("forma: LaunchBox's games for {}: {e}", system.name);
            }
        }
        Ok(None) => {}
        Err(e) => eprintln!("forma: LaunchBox's games for {}: {e}", system.name),
    }
}
