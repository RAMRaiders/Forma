//! Identifying the library's games in the background (#41): romdex hashes one system at a
//! time, never while a game runs; the hashes are matched through RetroAchievements' Web API
//! once an account and key are set, and checked against the DATs (dumps). It runs at start,
//! for systems whose files change, and again when the RetroAchievements key or login changes.
//! One of Forma's jobs (`tasks`): its card shows while files are read. Each UI starts one
//! ([`start`]) and tells it what changed.

use std::collections::{HashMap, HashSet};
use std::sync::atomic::{AtomicBool, Ordering};
use std::sync::mpsc::{self, Receiver, RecvTimeoutError, Sender};
use std::sync::{Arc, Mutex, PoisonError};
use std::time::{Duration, Instant};

use serde::Serialize;

use crate::net::achievements;
use crate::net::{Cache, Http};
use crate::paths::Paths;
use crate::tasks::{TaskKind, Tasks};
use crate::{Library, dumps, ra_match};

/// What the worker asks of the UI that runs it, and tells it.
pub trait Events: Send + Sync {
    /// Whether a game runs: nothing is read meanwhile, a game is the box's whole job.
    fn playing(&self) -> bool;
    /// Whether work waits: a game runs, or (where the UI says) the user is moving through it,
    /// so the disk and the cores are theirs. Checked between files.
    fn hold(&self) -> bool {
        self.playing()
    }
    /// Whether the UI is up: the first screen never waits for the disk.
    fn ui_started(&self) -> bool {
        true
    }
    /// These systems' games changed (their dumps were checked): read them again.
    fn library_changed(&self, _systems: Vec<String>) {}
    /// Files being identified, as they are.
    fn identifying(&self, _now: &Identifying<'_>) {}
}

/// What the worker works with.
pub struct Context {
    pub paths: Paths,
    pub http: Box<dyn Http>,
    pub tasks: Arc<Tasks>,
    pub events: Box<dyn Events>,
}

impl Context {
    fn http_cache(&self) -> Cache {
        Cache::new(self.paths.cache_dir().join("http"))
    }
}

enum Work {
    /// Hash these systems (all, when empty), then match.
    Hash(Vec<String>),
    /// Only match: the account or key changed.
    Match,
    /// Check every hashed system against the DATs again: the setting was turned on.
    Dumps,
    /// Something was unlocked in a game of this system: its console's progress is asked again.
    Unlocked(String),
}

/// The worker, to tell what changed.
pub struct Identifier {
    work: Mutex<Sender<Work>>,
    running: Arc<AtomicBool>,
}

impl Identifier {
    /// After a library refresh: these systems' files changed.
    pub fn systems_changed(&self, systems: &[String]) {
        self.send(Work::Hash(systems.to_vec()));
    }

    /// The RetroAchievements key or login changed: match what is hashed.
    pub fn account_changed(&self) {
        self.send(Work::Match);
    }

    /// Achievements were unlocked in a game of `system`: the progress lists show is asked
    /// again.
    pub fn unlocked_in(&self, system: String) {
        self.send(Work::Unlocked(system));
    }

    /// The dump check was turned on: check every system (hashes come from the cache).
    pub fn dumps_changed(&self) {
        self.send(Work::Dumps);
    }

    /// Whether it is reading or matching now.
    pub fn running(&self) -> bool {
        self.running.load(Ordering::SeqCst)
    }

    fn send(&self, work: Work) {
        let _ = self
            .work
            .lock()
            .unwrap_or_else(PoisonError::into_inner)
            .send(work);
    }
}

/// Starts the worker: every system is read once the UI is up (or after a minute).
pub fn start(ctx: Context) -> Identifier {
    let (tx, rx) = mpsc::channel();
    let _ = tx.send(Work::Hash(Vec::new()));
    let running = Arc::new(AtomicBool::new(false));
    let flag = running.clone();
    let spawned = std::thread::Builder::new()
        .name("forma-identify".into())
        .spawn(move || {
            let since = Instant::now();
            while !ctx.events.ui_started() && since.elapsed() < UI_WAIT {
                std::thread::sleep(Duration::from_millis(200));
            }
            run(&ctx, &rx, &flag);
        });
    if let Err(e) = spawned {
        eprintln!("forma: games will not be identified: {e}");
    }
    Identifier {
        work: Mutex::new(tx),
        running,
    }
}

const UI_WAIT: Duration = Duration::from_secs(60);
/// Work waits for this long without more before it runs…
const SETTLE: Duration = Duration::from_secs(5);
/// …but no longer than this after the first, however busy the files.
const SETTLE_MAX: Duration = Duration::from_secs(60);

fn run(ctx: &Context, rx: &Receiver<Work>, running: &AtomicBool) {
    let mut cache = match ra_match::open_cache(&ctx.paths) {
        Ok(cache) => cache,
        Err(e) => {
            eprintln!("forma: RetroAchievements matching is off: {e}");
            return;
        }
    };
    // Its own connection to the library, as the watcher has: its writes (thousands of hashes
    // and checks) waiting their turn held the UI's, and Select and Start did nothing until done.
    let mut lib = match Library::open(&ctx.paths.database()) {
        Ok(lib) => lib,
        Err(e) => {
            eprintln!("forma: RetroAchievements matching is off: {e}");
            return;
        }
    };
    // Systems with files still coming in, and when to read them again. Meanwhile, changes the
    // watcher reports in them wait for that: a disc copied in grows at every refresh, and each
    // was a pass over the whole system.
    let mut later: HashMap<String, Instant> = HashMap::new();
    let mut progress = Progressed::default();
    loop {
        let first = match later.values().min() {
            None => match rx.recv() {
                Ok(work) => work,
                Err(_) => return,
            },
            Some(&due) => match rx.recv_timeout(due.saturating_duration_since(Instant::now())) {
                Ok(work) => work,
                Err(RecvTimeoutError::Timeout) => {
                    let now = Instant::now();
                    let due: Vec<String> = later
                        .iter()
                        .filter(|(_, at)| **at <= now)
                        .map(|(system, _)| system.clone())
                        .collect();
                    later.retain(|_, at| *at > now);
                    Work::Hash(due)
                }
                Err(RecvTimeoutError::Disconnected) => return,
            },
        };
        // Merge what queued up meanwhile, and what comes while files keep changing: games
        // deleted or scraped one after another are one pass over their system, not one each
        // (each a whole system read, checked and redrawn).
        let mut queued = vec![first];
        let started = Instant::now();
        while let Some(left) = SETTLE_MAX.checked_sub(started.elapsed()) {
            match rx.recv_timeout(SETTLE.min(left)) {
                Ok(work) => queued.push(work),
                Err(_) => break,
            }
        }
        let mut all = false;
        let mut systems: Vec<String> = Vec::new();
        let mut hash = false;
        let mut match_only = false;
        let mut unlocked: Vec<u32> = Vec::new();
        for work in queued {
            match work {
                Work::Hash(s) if s.is_empty() => (all, hash) = (true, true),
                Work::Hash(s) => {
                    let ready: Vec<String> =
                        s.into_iter().filter(|s| !later.contains_key(s)).collect();
                    hash |= !ready.is_empty();
                    systems.extend(ready);
                }
                Work::Match => match_only = true,
                Work::Dumps => (all, hash) = (true, true),
                Work::Unlocked(system) => {
                    unlocked.extend(ra_match::console(&system));
                }
            }
        }
        if !hash && !match_only {
            if !unlocked.is_empty() {
                progress_now(ctx, &mut lib, &mut progress, &unlocked);
            }
            continue;
        }
        running.store(true, Ordering::SeqCst);
        // New or changed files identified this pass, for Forma's shell: shown only when there
        // are. Not those that could not be read: one that fails fails again at every pass (a
        // game deleted, the system read again), and "1 file" came up each time for nothing.
        let mut read = 0;
        // Whether the shell was told of files being read: it is told when they are done too.
        let mut told_any = false;
        // One of the background tasks: shown once there are files to read, taking a turn a
        // system at a time and letting a waiting one (a scrape) have a step between files.
        let task = ctx.tasks.add_quiet(TaskKind::Identify, "Identifying games");
        let names: HashMap<String, String> = lib
            .systems()
            .map(|all| all.into_iter().map(|s| (s.name, s.fullname)).collect())
            .unwrap_or_default();
        if hash {
            // First the discs' achievements alone, a few MB of each: matched in minutes, before
            // hours of reading every disc whole.
            let mut quick = 0;
            // Per system, the discs RetroAchievements identified: not read whole after.
            let mut known: HashMap<String, HashSet<String>> = HashMap::new();
            for target in ra_match::targets(&ctx.paths) {
                if (!all && !systems.contains(&target.system))
                    || !ra_match::has_console(&target.system)
                {
                    continue;
                }
                let mut told = Instant::now();
                let mut turn = ctx.tasks.turn(task);
                let mut on_read = |p: ra_match::Progress<'_>| {
                    while ctx.events.hold() {
                        std::thread::sleep(Duration::from_secs(2));
                    }
                    turn.share();
                    quick += 1;
                    if p.done == 0 || told.elapsed() >= TELL_EVERY {
                        told = Instant::now();
                        told_any = true;
                        tell(ctx, task, &names, Pass::Achievements, &p);
                    }
                };
                match ra_match::ra_first(&target, &mut cache, &mut on_read) {
                    Ok(found) if !found.is_empty() => {
                        if let Err(e) = lib.set_ra_hashes(&target.system, &found) {
                            eprintln!("forma: {}: {e}", target.system);
                        }
                        let ids = ra_match::known_discs(
                            &*ctx.http,
                            &ctx.http_cache(),
                            &target.system,
                            &found,
                        );
                        known.insert(target.system.clone(), ids);
                    }
                    Ok(_) => {}
                    Err(e) => {
                        eprintln!("forma: RetroAchievements hashes of {}: {e}", target.system)
                    }
                }
            }
            if quick > 0 {
                eprintln!("forma: RetroAchievements hashes of {quick} discs taken first");
                match_now(ctx, &mut lib);
            }
            for target in ra_match::targets(&ctx.paths) {
                if !all && !systems.contains(&target.system) {
                    continue;
                }
                // A game is the box's whole job while it runs.
                while ctx.events.hold() {
                    std::thread::sleep(Duration::from_secs(2));
                }
                let mut told = Instant::now();
                let mut turn = ctx.tasks.turn(task);
                let mut on_read = |p: ra_match::Progress<'_>| {
                    // Between files too: a system of discs is hours of reading.
                    while ctx.events.hold() {
                        std::thread::sleep(Duration::from_secs(2));
                    }
                    turn.share();
                    // The first of a system at once, then a few a second: not one per file.
                    if p.done == 0 || told.elapsed() >= TELL_EVERY {
                        told = Instant::now();
                        told_any = true;
                        tell(ctx, task, &names, Pass::Whole, &p);
                    }
                };
                let skip = known.remove(&target.system).unwrap_or_default();
                let settle = ra_match::STILL_WRITTEN;
                match ra_match::hash_system(&target, &mut cache, &skip, settle, &mut on_read) {
                    Ok((found, report, unsettled)) => {
                        read += report.hashed;
                        // Files still coming in: read once they are done, not half-copied.
                        if unsettled {
                            later.insert(target.system.clone(), Instant::now() + settle);
                        }
                        for problem in &report.skipped {
                            eprintln!("forma: not identified in {}: {problem}", target.system);
                        }
                        let stored = if ra_match::has_console(&target.system) {
                            lib.set_ra_hashes(&target.system, &ra_match::ra_hashes(&found))
                                .map(drop)
                        } else {
                            Ok(())
                        };
                        check_dumps(ctx, &mut lib, &target.system, &found);
                        if report.hashed > 0 && ra_match::has_console(&target.system) {
                            eprintln!(
                                "forma: RetroAchievements hashes for {}: {} of {} files read, {} hashed, {} unknown, {} identified discs not read",
                                target.system,
                                report.hashed,
                                report.files,
                                report.ra_hashed,
                                report.ra_unknown,
                                report.not_read
                            );
                        }
                        if let Err(e) = stored {
                            eprintln!("forma: {}: {e}", target.system);
                        }
                    }
                    Err(e) => eprintln!("forma: hashing {}: {e}", target.system),
                }
            }
        }
        if read > 0 || told_any {
            ctx.events.identifying(&Identifying {
                pass: Pass::Whole,
                running: false,
                system: "",
                done: read,
                total: read,
                current: None,
            });
        }
        ctx.tasks
            .update(task, |t| t.title = "Games identified".to_owned());
        let files = if read == 1 { "file" } else { "files" };
        ctx.tasks.end(
            task,
            (read > 0).then(|| format!("{read} new and changed {files} read")),
        );
        match_now(ctx, &mut lib);
        progress_now(ctx, &mut lib, &mut progress, &unlocked);
        running.store(false, Ordering::SeqCst);
    }
}

/// What [`progress_now`] last stored: for whom, and each console's answer by when it was
/// fetched. An answer stored already is not written again.
#[derive(Default)]
struct Progressed {
    account: String,
    consoles: HashMap<u32, String>,
}

/// Stores the account's progress in the games of every console the library has matched games
/// of, as lists show it: from the answer matching keeps (a week), so a pass mostly asks
/// nothing. Consoles in `unlocked`, and all of them for another account, are asked again.
fn progress_now(ctx: &Context, lib: &mut Library, done: &mut Progressed, unlocked: &[u32]) {
    let Ok(account) = achievements::account(lib, &ctx.paths) else {
        return;
    };
    // Another account: what is on disk may be the last one's.
    let switched = !done.account.is_empty() && done.account != account.username;
    if done.account != account.username {
        *done = Progressed {
            account: account.username.clone(),
            consoles: HashMap::new(),
        };
    }
    let consoles: std::collections::BTreeSet<u32> = match lib.systems().and_then(|systems| {
        let names: Vec<String> = systems.into_iter().map(|s| s.name).collect();
        lib.ra_match_report(&names)
    }) {
        Ok(report) => report
            .into_iter()
            .filter(|s| s.matched > 0)
            .filter_map(|s| ra_match::console(&s.system))
            .collect(),
        Err(e) => return eprintln!("forma: RetroAchievements progress: {e}"),
    };
    let cache = ctx.http_cache();
    for console in consoles {
        let max_age = if switched || unlocked.contains(&console) {
            Duration::ZERO
        } else {
            achievements::HASHES_MAX_AGE
        };
        let fetched =
            match achievements::console_progress(&*ctx.http, &cache, &account, console, max_age) {
                Ok(fetched) => fetched,
                Err(e) => {
                    eprintln!("forma: RetroAchievements progress for console {console}: {e}");
                    continue;
                }
            };
        if done.consoles.get(&console) == Some(&fetched.fetched_at) {
            continue;
        }
        match lib.set_ra_progress(&account.username, &fetched.data) {
            Ok(()) => {
                done.consoles.insert(console, fetched.fetched_at);
            }
            Err(e) => eprintln!("forma: RetroAchievements progress for console {console}: {e}"),
        }
    }
}

/// What a pass over the files reads: discs' achievements alone, or every file whole.
/// Which pass reads the files: the discs' achievements first (a few MB each), then whole.
#[derive(Serialize, Clone, Copy, Debug)]
#[serde(rename_all = "camelCase")]
pub enum Pass {
    Achievements,
    Whole,
}

/// How often a system's reading is told, at most.
const TELL_EVERY: Duration = Duration::from_millis(250);

/// Files being identified, as the HTML shell shows it (its `library:identifying`).
#[derive(Serialize, Clone, Debug)]
#[serde(rename_all = "camelCase")]
pub struct Identifying<'a> {
    pub pass: Pass,
    pub running: bool,
    /// The system being read (Batocera's folder name); empty once all are done.
    pub system: &'a str,
    /// Of its new or changed files: how many were read, of how many. Once done, of the pass.
    pub done: usize,
    pub total: usize,
    /// The file being read, relative to the system's folder.
    pub current: Option<&'a str>,
}

/// A file being read, as the shell's event says it and as its task shows it.
fn tell(
    ctx: &Context,
    task: u64,
    names: &HashMap<String, String>,
    pass: Pass,
    p: &ra_match::Progress<'_>,
) {
    ctx.events.identifying(&Identifying {
        pass,
        running: true,
        system: p.system,
        done: p.done,
        total: p.total,
        current: Some(p.path),
    });
    let name = names.get(p.system).map_or(p.system, String::as_str);
    ctx.tasks.update(task, |t| {
        t.title = match pass {
            Pass::Achievements => format!("Finding achievements: {name}"),
            Pass::Whole => format!("Identifying {name}"),
        };
        t.done = p.done;
        t.total = p.total;
        t.current = Some(p.path.rsplit('/').next().unwrap_or(p.path).to_owned());
    });
}

fn check_dumps(ctx: &Context, lib: &mut Library, system: &str, found: &[dumps::Identified]) {
    // An empty folder fetches nothing: DATs only for the systems with games.
    if found.is_empty() || !dumps_enabled(lib) || !dumps::has_dats(system) {
        return;
    }
    if let Err(e) = dumps::fetch(&*ctx.http, &ctx.paths, system) {
        eprintln!("forma: dump check: {e}");
    }
    let Some(index) = dumps::index(&ctx.paths, system) else {
        return;
    };
    let checked = dumps::check(&index, found);
    match lib.set_dumps(system, &checked) {
        Ok(0) => {}
        Ok(changed) => {
            let verified = checked
                .iter()
                .filter(|(_, _, d)| d.status == "verified")
                .count();
            eprintln!(
                "forma: dump check for {system}: {verified} of {} verified ({changed} changed)",
                checked.len()
            );
            ctx.events.library_changed(vec![system.to_owned()]);
        }
        Err(e) => eprintln!("forma: dump check for {system}: {e}"),
    }
}

/// Forma's setting, on unless turned off.
/// Whether Forma checks dumps against the DATs (its setting; on unless turned off).
pub fn dumps_enabled(lib: &Library) -> bool {
    lib.setting_text(dumps::SETTING)
        .ok()
        .flatten()
        .is_none_or(|v| v.trim() != "false")
}

fn match_now(ctx: &Context, lib: &mut Library) {
    let account = achievements::account(lib, &ctx.paths);
    // Not signed in yet: hashes wait until there is an account.
    let Ok(account) = account else { return };
    // The library stays free while RetroAchievements answers.
    let result = (|| {
        let pending = ra_match::unmatched(lib)?;
        if pending.is_empty() {
            return Ok(0);
        }
        let matched = ra_match::look_up(&*ctx.http, &ctx.http_cache(), &account, pending)?;
        lib.set_ra_game_ids(&matched)?;
        Ok::<_, crate::Error>(matched.len())
    })();
    match result {
        Ok(0) => {}
        Ok(n) => eprintln!("forma: matched {n} games to RetroAchievements"),
        Err(e) => eprintln!("forma: RetroAchievements matching: {e}"),
    }
}
