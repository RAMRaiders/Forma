//! Matching the library to RetroAchievements in the background (#41): romdex hashes one system
//! at a time, never while a game runs, and the hashes are matched through RetroAchievements'
//! Web API once an account and key are set. It runs at start, for systems whose files change,
//! and again when the RetroAchievements key or login changes.

use std::collections::{HashMap, HashSet};
use std::sync::atomic::{AtomicBool, Ordering};
use std::sync::mpsc::{self, Receiver, RecvTimeoutError, Sender};
use std::sync::{Mutex, OnceLock};
use std::time::{Duration, Instant};

use forma_core::library::RaMatch;
use forma_core::net::achievements;
use forma_core::{Library, dumps, ra_match};
use serde::Serialize;
use tauri::{AppHandle, Emitter, Manager, Runtime};

use crate::api::ApiResult;
use crate::commands::{EVENT_LIBRARY_CHANGED, LibraryChanged, off_thread};
use crate::state::AppState;
use crate::tasks::TaskKind;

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

static WORK: OnceLock<Mutex<Sender<Work>>> = OnceLock::new();
static RUNNING: AtomicBool = AtomicBool::new(false);

/// After a library refresh: these systems' files changed.
pub fn systems_changed(systems: &[String]) {
    send(Work::Hash(systems.to_vec()));
}

/// The RetroAchievements key or login changed: match what is hashed.
pub fn account_changed() {
    send(Work::Match);
}

/// Achievements were unlocked in a game of `system`: the progress lists show is asked again.
pub fn unlocked_in(system: String) {
    send(Work::Unlocked(system));
}

/// The dump check was turned on: check every system (hashes come from the cache).
pub fn dumps_changed() {
    send(Work::Dumps);
}

fn send(work: Work) {
    if let Some(tx) = WORK.get() {
        let _ = tx.lock().unwrap_or_else(|e| e.into_inner()).send(work);
    }
}

/// Starts the worker once the UI is up, so the first screen never waits for the disk.
pub fn start<R: Runtime>(app: AppHandle<R>) {
    let (tx, rx) = mpsc::channel();
    let _ = WORK.set(Mutex::new(tx));
    send(Work::Hash(Vec::new()));
    std::thread::spawn(move || {
        let state = app.state::<AppState>();
        let since = Instant::now();
        while !state.shell.ui_started.load(Ordering::SeqCst) && since.elapsed() < UI_WAIT {
            std::thread::sleep(Duration::from_millis(200));
        }
        run(&app, &state, &rx);
    });
}

const UI_WAIT: Duration = Duration::from_secs(60);
/// Work waits for this long without more before it runs…
const SETTLE: Duration = Duration::from_secs(5);
/// …but no longer than this after the first, however busy the files.
const SETTLE_MAX: Duration = Duration::from_secs(60);

fn run<R: Runtime>(app: &AppHandle<R>, state: &AppState, rx: &Receiver<Work>) {
    let mut cache = match ra_match::open_cache(&state.paths) {
        Ok(cache) => cache,
        Err(e) => {
            eprintln!("forma: RetroAchievements matching is off: {e}");
            return;
        }
    };
    // Its own connection to the library, as the watcher has: its writes (thousands of hashes
    // and checks) waiting their turn held the UI's, and Select and Start did nothing until done.
    let mut lib = match Library::open(&state.paths.database()) {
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
                progress_now(state, &mut lib, &mut progress, &unlocked);
            }
            continue;
        }
        RUNNING.store(true, Ordering::SeqCst);
        // New or changed files identified this pass, for Forma's shell: shown only when there
        // are. Not those that could not be read: one that fails fails again at every pass (a
        // game deleted, the system read again), and "1 file" came up each time for nothing.
        let mut read = 0;
        // Whether the shell was told of files being read: it is told when they are done too.
        let mut told_any = false;
        // One of the background tasks: shown once there are files to read, taking a turn a
        // system at a time and letting a waiting one (a scrape) have a step between files.
        let task = state
            .tasks
            .add_quiet(TaskKind::Identify, "Identifying games");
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
            for target in ra_match::targets(&state.paths) {
                if (!all && !systems.contains(&target.system))
                    || !ra_match::has_console(&target.system)
                {
                    continue;
                }
                let mut told = Instant::now();
                let mut turn = state.tasks.turn(task);
                let mut on_read = |p: ra_match::Progress<'_>| {
                    while state.playing.load(Ordering::SeqCst) {
                        std::thread::sleep(Duration::from_secs(2));
                    }
                    turn.share();
                    quick += 1;
                    if p.done == 0 || told.elapsed() >= TELL_EVERY {
                        told = Instant::now();
                        told_any = true;
                        tell(app, state, task, &names, Pass::Achievements, &p);
                    }
                };
                match ra_match::ra_first(&target, &mut cache, &mut on_read) {
                    Ok(found) if !found.is_empty() => {
                        if let Err(e) = lib.set_ra_hashes(&target.system, &found) {
                            eprintln!("forma: {}: {e}", target.system);
                        }
                        let ids = ra_match::known_discs(
                            &*state.http,
                            &state.http_cache(),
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
                match_now(state, &mut lib);
            }
            for target in ra_match::targets(&state.paths) {
                if !all && !systems.contains(&target.system) {
                    continue;
                }
                // A game is the box's whole job while it runs.
                while state.playing.load(Ordering::SeqCst) {
                    std::thread::sleep(Duration::from_secs(2));
                }
                let mut told = Instant::now();
                let mut turn = state.tasks.turn(task);
                let mut on_read = |p: ra_match::Progress<'_>| {
                    // Between files too: a system of discs is hours of reading.
                    while state.playing.load(Ordering::SeqCst) {
                        std::thread::sleep(Duration::from_secs(2));
                    }
                    turn.share();
                    // The first of a system at once, then a few a second: not one per file.
                    if p.done == 0 || told.elapsed() >= TELL_EVERY {
                        told = Instant::now();
                        told_any = true;
                        tell(app, state, task, &names, Pass::Whole, &p);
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
                        check_dumps(app, state, &mut lib, &target.system, &found);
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
            identifying(app, Pass::Whole, false, "", read, read, None);
        }
        state
            .tasks
            .update(task, |t| t.title = "Games identified".to_owned());
        let files = if read == 1 { "file" } else { "files" };
        state.tasks.end(
            task,
            (read > 0).then(|| format!("{read} new and changed {files} read")),
        );
        match_now(state, &mut lib);
        progress_now(state, &mut lib, &mut progress, &unlocked);
        RUNNING.store(false, Ordering::SeqCst);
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
fn progress_now(state: &AppState, lib: &mut Library, done: &mut Progressed, unlocked: &[u32]) {
    let Ok(account) = achievements::account(lib, &state.paths) else {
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
    let cache = state.http_cache();
    for console in consoles {
        let max_age = if switched || unlocked.contains(&console) {
            Duration::ZERO
        } else {
            achievements::HASHES_MAX_AGE
        };
        let fetched = match achievements::console_progress(
            &*state.http,
            &cache,
            &account,
            console,
            max_age,
        ) {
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
#[derive(Serialize, Clone, Copy)]
#[serde(rename_all = "camelCase")]
enum Pass {
    Achievements,
    Whole,
}

/// Files being identified, as Forma's shell shows it: `library:identifying`.
pub const EVENT_IDENTIFYING: &str = "library:identifying";
/// How often a system's reading is told, at most.
const TELL_EVERY: Duration = Duration::from_millis(250);

#[derive(Serialize, Clone)]
#[serde(rename_all = "camelCase")]
struct Identifying<'a> {
    pass: Pass,
    running: bool,
    /// The system being read (Batocera's folder name); empty once all are done.
    system: &'a str,
    /// Of its new or changed files: how many were read, of how many. Once done, of the pass.
    done: usize,
    total: usize,
    /// The file being read, relative to the system's folder.
    current: Option<&'a str>,
}

/// A file being read, as the shell's event says it and as its task shows it.
fn tell<R: Runtime>(
    app: &AppHandle<R>,
    state: &AppState,
    task: u64,
    names: &HashMap<String, String>,
    pass: Pass,
    p: &ra_match::Progress<'_>,
) {
    identifying(app, pass, true, p.system, p.done, p.total, Some(p.path));
    let name = names.get(p.system).map_or(p.system, String::as_str);
    state.tasks.update(task, |t| {
        t.title = match pass {
            Pass::Achievements => format!("Finding achievements: {name}"),
            Pass::Whole => format!("Identifying {name}"),
        };
        t.done = p.done;
        t.total = p.total;
        // Its file name alone: the folders above it say nothing new.
        t.current = Some(p.path.rsplit('/').next().unwrap_or(p.path).to_owned());
    });
}

fn identifying<R: Runtime>(
    app: &AppHandle<R>,
    pass: Pass,
    running: bool,
    system: &str,
    done: usize,
    total: usize,
    current: Option<&str>,
) {
    let _ = app.emit(
        EVENT_IDENTIFYING,
        Identifying {
            pass,
            running,
            system,
            done,
            total,
            current,
        },
    );
}

/// The dump check of one hashed system (#115), when it is on and a DAT covers the system:
/// its DATs fetched if missing or old, each file looked up, themes told what changed.
fn check_dumps<R: Runtime>(
    app: &AppHandle<R>,
    state: &AppState,
    lib: &mut Library,
    system: &str,
    found: &[dumps::Identified],
) {
    // An empty folder fetches nothing: DATs only for the systems with games.
    if found.is_empty() || !dumps_enabled(lib) || !dumps::has_dats(system) {
        return;
    }
    if let Err(e) = dumps::fetch(&*state.http, &state.paths, system) {
        eprintln!("forma: dump check: {e}");
    }
    let Some(index) = dumps::index(&state.paths, system) else {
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
            let _ = app.emit(
                EVENT_LIBRARY_CHANGED,
                LibraryChanged {
                    systems: vec![system.to_owned()],
                },
            );
        }
        Err(e) => eprintln!("forma: dump check for {system}: {e}"),
    }
}

/// Forma's setting, on unless turned off.
pub fn dumps_on(state: &AppState) -> bool {
    dumps_enabled(&state.library())
}

fn dumps_enabled(lib: &Library) -> bool {
    lib.setting_text(dumps::SETTING)
        .ok()
        .flatten()
        .is_none_or(|v| v.trim() != "false")
}

fn match_now(state: &AppState, lib: &mut Library) {
    let account = achievements::account(lib, &state.paths);
    // Not signed in yet: hashes wait until there is an account.
    let Ok(account) = account else { return };
    // The library stays free while RetroAchievements answers.
    let result = (|| {
        let pending = ra_match::unmatched(lib)?;
        if pending.is_empty() {
            return Ok(0);
        }
        let matched = ra_match::look_up(&*state.http, &state.http_cache(), &account, pending)?;
        lib.set_ra_game_ids(&matched)?;
        Ok::<_, forma_core::Error>(matched.len())
    })();
    match result {
        Ok(0) => {}
        Ok(n) => eprintln!("forma: matched {n} games to RetroAchievements"),
        Err(e) => eprintln!("forma: RetroAchievements matching: {e}"),
    }
}

#[derive(Debug, Clone, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct RaMatches {
    /// Hashing or matching now.
    pub running: bool,
    /// Per system RetroAchievements supports: games, hashed, matched.
    pub systems: Vec<RaMatch>,
}

/// How much of the library is matched to RetroAchievements, per system.
#[tauri::command]
pub async fn ra_matches<R: Runtime>(app: AppHandle<R>) -> ApiResult<RaMatches> {
    off_thread(app, move |state| {
        let names: Vec<String> = ra_match::targets(&state.paths)
            .into_iter()
            .map(|t| t.system)
            .filter(|s| ra_match::has_console(s))
            .collect();
        let systems = state.library().ra_match_report(&names)?;
        Ok(RaMatches {
            running: RUNNING.load(Ordering::SeqCst),
            systems: systems.into_iter().filter(|s| s.games > 0).collect(),
        })
    })
    .await
}

#[derive(Debug, Clone, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct DumpChecks {
    /// Whether the check is on (Forma's setting `library.verifyDumps`).
    pub on: bool,
    /// Hashing or checking now.
    pub running: bool,
    /// Per system a No-Intro or Redump DAT covers: games, checked, and how they came out.
    pub systems: Vec<forma_core::library::DumpReport>,
}

/// How much of the library is checked against the No-Intro and Redump DATs, per system.
#[tauri::command]
pub async fn library_dump_checks<R: Runtime>(app: AppHandle<R>) -> ApiResult<DumpChecks> {
    off_thread(app, move |state| {
        let names: Vec<String> = ra_match::targets(&state.paths)
            .into_iter()
            .map(|t| t.system)
            .filter(|s| dumps::has_dats(s))
            .collect();
        let systems = state.library().dump_report(&names)?;
        Ok(DumpChecks {
            on: dumps_on(state),
            running: RUNNING.load(Ordering::SeqCst),
            systems,
        })
    })
    .await
}
