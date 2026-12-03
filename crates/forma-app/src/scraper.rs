//! The scraper (`forma.scraper` in the SDK): its sources, the user's choices and accounts, and
//! a run over a game, a system or the whole library, in the background, with progress events.
//! The service is `forma_core::scraper::service`, shared with the Godot UI; this is the app's
//! glue: permissions, events, the theme's needs, and its runs taking turns with other tasks.

use std::collections::BTreeMap;
use std::sync::atomic::Ordering;
use std::time::{Duration, Instant};

use forma_core::themes::ThemeManifest;

use forma_core::library::NameStyle;
use forma_core::scraper::service::{ConfigChange, RunHooks, ScraperSettings, ThemeNeedsInfo};
pub use forma_core::scraper::service::{CredentialInfo, RunStatus, Scope, Scraping};
use forma_core::scraper::{self, MediaKind, SourceChoice, pick};
use tauri::{AppHandle, Emitter, Manager, Runtime};

use crate::api::{ApiError, ApiResult, ErrorCode};
use crate::commands::{
    EVENT_LIBRARY_CHANGED, EVENT_MEDIA_CHANGED, LibraryChanged, MediaChanged, off_thread,
};
use crate::permissions;
use crate::shell::Caller;
use crate::state::AppState;
use crate::tasks::{TaskKind, Turn};

/// After each game of a run, and when it ends: a [`RunStatus`].
pub const EVENT_SCRAPER_PROGRESS: &str = "scraper:progress";

/// What the theme in use asks the scraper for, from its manifest.
fn theme_needs(state: &AppState) -> Option<scraper::Needs> {
    let manifest = state.current_theme().and_then(|t| t.manifest)?;
    let view = view_in_use(state, &manifest);
    Some(scraper::Needs::from_theme(
        &manifest.scraper,
        view.as_deref(),
    ))
}

/// The view whose needs apply: the value of the theme's `viewSetting` when it names one (the
/// user's, else its default), otherwise the view the theme says it is showing.
fn view_in_use(state: &AppState, manifest: &ThemeManifest) -> Option<String> {
    if let Some(key) = &manifest.scraper.view_setting {
        let setting = manifest.settings.iter().find(|s| &s.key == key)?;
        let stored = state
            .library()
            .setting(&format!("theme.{}.{key}", manifest.id))
            .ok()
            .flatten()
            .and_then(|raw| serde_json::from_str::<serde_json::Value>(&raw).ok())
            .filter(|v| setting.accepts(v));
        return stored
            .unwrap_or_else(|| setting.default.clone())
            .as_str()
            .map(str::to_owned);
    }
    state.shell.view()
}

fn settings(state: &AppState) -> ApiResult<ScraperSettings> {
    let theme = state
        .current_theme()
        .and_then(|t| t.manifest)
        .filter(|m| m.scraper != forma_core::themes::ThemeScraper::default())
        .map(|m| {
            let view = view_in_use(state, &m);
            let needs = scraper::Needs::from_theme(&m.scraper, view.as_deref());
            ThemeNeedsInfo {
                view: view.filter(|v| m.scraper.views.contains_key(v)),
                name: m.name,
                media: needs.media,
                fields: needs
                    .age_rating
                    .then(|| "ageRating".to_owned())
                    .into_iter()
                    .collect(),
                shows: scraper::known_kinds(&m.scraper.shows),
                backups: m
                    .scraper
                    .backups
                    .iter()
                    .filter_map(|(kind, main)| {
                        let main = scraper::known_kinds([main]).pop()?;
                        scraper::known_kinds([kind]).pop()?;
                        Some((kind.clone(), main))
                    })
                    .collect(),
            }
        });
    let needs = theme_needs(state);
    Ok(state
        .scraper
        .settings(&state.paths, &state.library(), needs, theme)?)
}

#[tauri::command]
pub async fn scraper_settings<R: Runtime>(
    app: AppHandle<R>,
    caller: Caller,
) -> ApiResult<ScraperSettings> {
    off_thread(app, move |state| {
        caller.require(state, permissions::SCRAPER_MANAGE)?;
        settings(state)
    })
    .await
}

/// Changes what is given; the rest stays. `sources` is the whole list, in order.
// One argument per setting: the SDK's `configure` names them.
#[allow(clippy::too_many_arguments)]
#[tauri::command]
pub async fn scraper_configure<R: Runtime>(
    app: AppHandle<R>,
    caller: Caller,
    sources: Option<Vec<SourceChoice>>,
    replace: Option<bool>,
    skip_scraped: Option<bool>,
    own_region: Option<bool>,
    regions: Option<Vec<String>>,
    manuals: Option<bool>,
    name_style: Option<NameStyle>,
    name_prefixes: Option<Vec<String>>,
) -> ApiResult<ScraperSettings> {
    let change = ConfigChange {
        sources,
        replace,
        skip_scraped,
        own_region,
        regions,
        manuals,
        name_style,
        name_prefixes,
    };
    let renamed = change.renames();
    let events = app.clone();
    let settings = off_thread(app, move |state| {
        caller.require(state, permissions::SCRAPER_MANAGE)?;
        state
            .scraper
            .configure(&state.paths, &mut state.library(), change)?;
        settings(state)
    })
    .await?;
    // Every list shows its names anew.
    if renamed {
        let systems = events.state::<AppState>().library().systems()?;
        let _ = events.emit(
            EVENT_LIBRARY_CHANGED,
            LibraryChanged {
                systems: systems.into_iter().map(|s| s.name).collect(),
            },
        );
    }
    Ok(settings)
}

/// Sets (or, with no value, clears) one of a source's credentials.
#[tauri::command]
pub async fn scraper_set_credential<R: Runtime>(
    app: AppHandle<R>,
    caller: Caller,
    source: String,
    key: String,
    value: Option<String>,
) -> ApiResult<ScraperSettings> {
    off_thread(app, move |state| {
        caller.require(state, permissions::SCRAPER_MANAGE)?;
        state.scraper.set_credential(
            &state.paths,
            &mut state.library(),
            &source,
            &key,
            value.as_deref(),
        )?;
        settings(state)
    })
    .await
}

/// Starts a run in the background and returns at once; `scraper:progress` follows it. One
/// run at a time.
#[tauri::command]
pub async fn scraper_start<R: Runtime>(
    app: AppHandle<R>,
    caller: Caller,
    scope: Scope,
) -> ApiResult<RunStatus> {
    let runner = app.clone();
    off_thread(app, move |state| {
        caller.require(state, permissions::SCRAPER_MANAGE)?;
        let (started, ids) = state.scraper.begin(&state.library(), &scope)?;
        std::thread::Builder::new()
            .name("forma-scraper".into())
            .spawn(move || run(&runner, &ids))
            .map_err(internal)?;
        Ok(started)
    })
    .await
}

#[tauri::command]
pub async fn scraper_status<R: Runtime>(app: AppHandle<R>) -> ApiResult<RunStatus> {
    off_thread(app, move |state| Ok(state.scraper.status())).await
}

/// Stops the run after the game it is on.
#[tauri::command]
pub async fn scraper_stop<R: Runtime>(app: AppHandle<R>, caller: Caller) -> ApiResult<()> {
    off_thread(app, move |state| {
        caller.require(state, permissions::SCRAPER_MANAGE)?;
        state.scraper.stop();
        Ok(())
    })
    .await
}

/// A game and its system, or why not.
fn target(
    state: &AppState,
    id: i64,
) -> ApiResult<(forma_core::library::Game, forma_core::systems::System)> {
    Ok(scraper::service::target(&state.library(), id)?)
}

/// Asks every source that is on and set up about a game, for the user to pick from.
#[tauri::command]
pub async fn scraper_offers<R: Runtime>(
    app: AppHandle<R>,
    caller: Caller,
    id: i64,
) -> ApiResult<pick::Offers> {
    off_thread(app, move |state| {
        caller.require(state, permissions::SCRAPER_MANAGE)?;
        let needs = theme_needs(state);
        Ok(state
            .scraper
            .offers(&*state.http, &state.paths, &state.library(), needs, id)?)
    })
    .await
}

/// A small picture of one of the offers; `null` when it is not a picture or cannot be fetched.
#[tauri::command]
pub async fn scraper_preview<R: Runtime>(
    app: AppHandle<R>,
    caller: Caller,
    offer: usize,
) -> ApiResult<Option<String>> {
    off_thread(app, move |state| {
        caller.require(state, permissions::SCRAPER_MANAGE)?;
        Ok(state.scraper.preview(&*state.http, offer))
    })
    .await
}

/// Writes what the user picked from the offers; returns what could not be saved.
#[tauri::command]
pub async fn scraper_apply<R: Runtime>(
    app: AppHandle<R>,
    caller: Caller,
    id: i64,
    text: BTreeMap<String, String>,
    media: Vec<usize>,
) -> ApiResult<Vec<String>> {
    let events = app.clone();
    let refresh = app.clone();
    let replaced = !media.is_empty();
    let problems = off_thread(app, move |state| {
        caller.require(state, permissions::SCRAPER_MANAGE)?;
        Ok(state.scraper.apply(
            &*state.http,
            &state.paths,
            || Ok(state.library()),
            id,
            &text,
            &media,
            |system| crate::boot::refresh_now(&refresh, system),
        )?)
    })
    .await?;
    if replaced {
        let _ = events.emit(EVENT_MEDIA_CHANGED, MediaChanged { game: id });
    }
    Ok(problems)
}

/// Takes pictures, videos or manuals off a game and deletes their files; returns what could
/// not be deleted.
#[tauri::command]
pub async fn scraper_remove_media<R: Runtime>(
    app: AppHandle<R>,
    caller: Caller,
    id: i64,
    kinds: Vec<MediaKind>,
) -> ApiResult<Vec<String>> {
    let events = app.clone();
    let refresh = app.clone();
    let removed = !kinds.is_empty();
    let problems = off_thread(app, move |state| {
        caller.require(state, permissions::SCRAPER_MANAGE)?;
        let (game, system) = target(state, id)?;
        // A file another game shows too stays.
        let shared = state
            .library()
            .games(&system.name)?
            .into_iter()
            .filter(|g| g.id != id)
            .flat_map(|g| g.media.into_values())
            .collect();
        let problems =
            pick::remove_media(&state.paths, &game, &system, &kinds, &shared).map_err(internal)?;
        crate::boot::refresh_now(&refresh, &system.name);
        Ok(problems)
    })
    .await?;
    if removed {
        let _ = events.emit(EVENT_MEDIA_CHANGED, MediaChanged { game: id });
    }
    Ok(problems)
}

/// Turns a game's picture of one kind half round, in place (a spine scanned upside down).
#[tauri::command]
pub async fn scraper_turn_media<R: Runtime>(
    app: AppHandle<R>,
    caller: Caller,
    id: i64,
    kind: MediaKind,
) -> ApiResult<()> {
    let events = app.clone();
    off_thread(app, move |state| {
        caller.require(state, permissions::SCRAPER_MANAGE)?;
        let (game, system) = target(state, id)?;
        pick::turn_media(&game, &system, kind).map_err(|e| ApiError::new(ErrorCode::Invalid, e))
    })
    .await?;
    let _ = events.emit(EVENT_MEDIA_CHANGED, MediaChanged { game: id });
    Ok(())
}

/// Changes a game's details by hand; an empty value clears one.
#[tauri::command]
pub async fn scraper_edit<R: Runtime>(
    app: AppHandle<R>,
    caller: Caller,
    id: i64,
    fields: BTreeMap<String, String>,
) -> ApiResult<()> {
    let refresh = app.clone();
    off_thread(app, move |state| {
        caller.require(state, permissions::SCRAPER_MANAGE)?;
        let (game, system) = target(state, id)?;
        pick::edit(&state.paths, &game, &system, &fields)
            .map_err(|e| ApiError::new(ErrorCode::Invalid, e))?;
        crate::boot::refresh_now(&refresh, &system.name);
        Ok(())
    })
    .await
}

/// A system's games that are one game under different names, by what LaunchBox said of them
/// when they were scraped; `null` without its data.
#[tauri::command]
pub async fn library_duplicates<R: Runtime>(
    app: AppHandle<R>,
    system: String,
) -> ApiResult<Option<Vec<scraper::duplicates::DuplicateGroup>>> {
    off_thread(app, move |state| {
        scraper::duplicates::duplicates(&state.paths, &state.library(), &system).map_err(internal)
    })
    .await
}

/// Before rebuilding LaunchBox's data from an older Forma: the first screens go first.
const LAUNCHBOX_AFTER: Duration = Duration::from_secs(90);
/// The longest it waits for the first screen before counting LAUNCHBOX_AFTER.
const LAUNCHBOX_UI_WAIT: Duration = Duration::from_secs(60);

/// Builds LaunchBox's data again in the background when an older Forma built it, so the
/// Scrape page has its alternate names. Waits for games.
pub fn upgrade_launchbox<R: Runtime>(app: AppHandle<R>) {
    std::thread::spawn(move || {
        let state = app.state::<AppState>();
        let since = Instant::now();
        while !state.shell.ui_started.load(Ordering::SeqCst) && since.elapsed() < LAUNCHBOX_UI_WAIT
        {
            std::thread::sleep(Duration::from_millis(200));
        }
        std::thread::sleep(LAUNCHBOX_AFTER);
        while state.playing.load(Ordering::SeqCst) {
            std::thread::sleep(Duration::from_secs(5));
        }
        if !scraper::launchbox_outdated(&state.paths) {
            return;
        }
        let task = state
            .tasks
            .add(TaskKind::Launchbox, "Updating LaunchBox's data");
        let turn = state.tasks.turn(task);
        let said = match scraper::upgrade_launchbox(&*state.http, &state.paths) {
            Ok(true) => {
                eprintln!("forma: LaunchBox's data built again, with alternate names");
                Some("Alternate names ready".to_owned())
            }
            Ok(false) => None,
            Err(e) => {
                eprintln!("forma: LaunchBox's data not built again: {e}");
                Some("Could not be updated: see the log".to_owned())
            }
        };
        drop(turn);
        state.tasks.end(task, said);
    });
}

/// How the app follows a run: its events, and a run over systems taking turns with the other
/// background tasks (one game's own scrape has its page, and is over in moments).
struct AppRun<'a, R: Runtime> {
    app: &'a AppHandle<R>,
    state: &'a AppState,
    task: Option<u64>,
    turn: Option<Turn<'a>>,
}

impl<R: Runtime> RunHooks for AppRun<'_, R> {
    fn progress(&mut self, status: &RunStatus) {
        let _ = self.app.emit(EVENT_SCRAPER_PROGRESS, status);
        if let (Some(task), Some(current)) = (self.task, &status.current) {
            self.state.tasks.update(task, |t| {
                t.done = status.done;
                t.total = status.total;
                t.current = Some(current.clone());
            });
        }
    }

    fn media_changed(&mut self, game: i64) {
        // Its pictures were replaced, often under the same names: as after a pick, so the
        // theme reads them again (their URLs change) rather than showing what it has.
        let _ = self.app.emit(EVENT_MEDIA_CHANGED, MediaChanged { game });
    }

    fn before_game(&mut self, _status: &RunStatus) {
        if let Some(task) = self.task {
            match self.turn.as_mut() {
                Some(turn) => turn.share(),
                None => {
                    self.turn = self
                        .state
                        .tasks
                        .turn_unless(task, self.state.scraper.stopping());
                }
            }
        }
    }

    fn refresh(&mut self, system: &str) {
        crate::boot::refresh_now(self.app, system);
    }

    fn ended(&mut self, status: &RunStatus) {
        self.turn = None;
        if let Some(task) = self.task {
            self.state.tasks.update(task, |t| {
                t.done = status.done;
                t.title = if status.stopped {
                    "Scraping stopped".to_owned()
                } else {
                    "Scraping done".to_owned()
                };
            });
            self.state.tasks.end(task, Some(status.summary()));
        }
    }
}

/// The run itself, on its own thread: one game at a time, the library held only to read.
fn run<R: Runtime>(app: &AppHandle<R>, ids: &[i64]) {
    let state = app.state::<AppState>();
    let status = state.scraper.status();
    let task = (!status.single).then(|| {
        state.tasks.add(
            TaskKind::Scrape,
            format!("Scraping {}", status.scope.as_deref().unwrap_or_default()).trim_end(),
        )
    });
    let mut hooks = AppRun {
        app,
        state: &state,
        task,
        turn: None,
    };
    let needs = theme_needs(&state);
    state.scraper.run(
        &*state.http,
        &state.paths,
        || Ok(state.library()),
        needs,
        ids,
        &mut hooks,
    );
}

fn internal(e: impl std::fmt::Display) -> ApiError {
    ApiError::new(ErrorCode::Internal, e.to_string())
}
