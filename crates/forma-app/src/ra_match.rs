//! Identifying the library's games in the background (the core's `identify`), for the HTML
//! shell: the worker started with the app's state, its events, and what lists ask of it.

use std::sync::OnceLock;
use std::sync::atomic::Ordering;

use forma_core::identify::{self, Events, Identifier, Identifying};
use forma_core::library::RaMatch;
use forma_core::{dumps, ra_match};
use serde::Serialize;
use tauri::{AppHandle, Emitter, Manager, Runtime};

use crate::api::ApiResult;
use crate::commands::{EVENT_LIBRARY_CHANGED, LibraryChanged, off_thread};
use crate::state::AppState;

pub const EVENT_IDENTIFYING: &str = "library:identifying";

static WORKER: OnceLock<Identifier> = OnceLock::new();

/// After a library refresh: these systems' files changed.
pub fn systems_changed(systems: &[String]) {
    if let Some(worker) = WORKER.get() {
        worker.systems_changed(systems);
    }
}

/// The RetroAchievements key or login changed: match what is hashed.
pub fn account_changed() {
    if let Some(worker) = WORKER.get() {
        worker.account_changed();
    }
}

/// Achievements were unlocked in a game of `system`: the progress lists show is asked again.
pub fn unlocked_in(system: String) {
    if let Some(worker) = WORKER.get() {
        worker.unlocked_in(system);
    }
}

/// The dump check was turned on: check every system (hashes come from the cache).
pub fn dumps_changed() {
    if let Some(worker) = WORKER.get() {
        worker.dumps_changed();
    }
}

fn running() -> bool {
    WORKER.get().is_some_and(Identifier::running)
}

struct AppEvents<R: Runtime>(AppHandle<R>);

impl<R: Runtime> Events for AppEvents<R> {
    fn playing(&self) -> bool {
        self.0.state::<AppState>().playing.load(Ordering::SeqCst)
    }

    fn ui_started(&self) -> bool {
        self.0
            .state::<AppState>()
            .shell
            .ui_started
            .load(Ordering::SeqCst)
    }

    fn library_changed(&self, systems: Vec<String>) {
        let _ = self
            .0
            .emit(EVENT_LIBRARY_CHANGED, LibraryChanged { systems });
    }

    fn identifying(&self, now: &Identifying<'_>) {
        let _ = self.0.emit(EVENT_IDENTIFYING, now);
    }
}

/// Starts the worker once the UI is up, so the first screen never waits for the disk.
pub fn start<R: Runtime>(app: AppHandle<R>) {
    let state = app.state::<AppState>();
    let ctx = identify::Context {
        paths: state.paths.clone(),
        // Offline, nothing waits on the network: requests fail at once and stored answers serve.
        http: Box::new(forma_core::net::Gated::new(
            forma_core::net::UreqHttp::default(),
            crate::status::internet,
        )),
        tasks: state.tasks.clone(),
        events: Box::new(AppEvents(app.clone())),
    };
    let _ = WORKER.set(identify::start(ctx));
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
            running: running(),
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
            on: identify::dumps_enabled(&state.library()),
            running: running(),
            systems,
        })
    })
    .await
}
