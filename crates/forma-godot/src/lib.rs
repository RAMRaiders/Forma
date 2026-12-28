//! Forma's core as a Godot 4 extension.
//!
//! Godot draws; the core knows. `FormaCore` is a node the Godot project keeps as an autoload: it
//! opens the library the way the app does (read into memory first, then opened), and answers
//! what the UI asks for with plain Godot values, so scenes and themes never touch the core's
//! types. Everything here returns at once from the database or the thumbnail cache: nothing
//! waits on the network or on decoding art.

use std::path::PathBuf;
use std::sync::atomic::{AtomicBool, AtomicI64, Ordering};
use std::sync::{Arc, Mutex, OnceLock, PoisonError};
use std::time::{Instant, SystemTime};

use forma_core::batocera::BatoceraSettings;
use forma_core::bios::{self, BiosState, Table};
use forma_core::hierarchy::{ListFilter, Listing, Page, ViewCatalog, load_views};
use forma_core::input::{self, Action, InputEvent, InputHandle, InputOptions};
use forma_core::launch::{self, LaunchRequest};
use forma_core::net::netplay;
use forma_core::options::{Options, Scope};
use forma_core::sync::{SyncEvent, SyncHandle, SyncOptions};
use forma_core::system_settings::SystemSettings;
use forma_core::systems::{System, load_systems};
use forma_core::thumbs::{self, Thumbnailer, Thumbs};
use forma_core::{Library, Paths};
use godot::classes::{
    Input, InputEventAction, InputEventJoypadButton, InputEventJoypadMotion, InputMap,
};
use godot::prelude::*;

mod keymaps;

/// The extension's entry point, in a module of its own: registering needs one `unsafe impl`.
/// The crate allows unsafe code here and in `keymaps::close` alone.
mod entry {
    #![allow(unsafe_code)]
    use godot::prelude::*;

    struct FormaExtension;

    #[gdextension]
    unsafe impl ExtensionLibrary for FormaExtension {
        fn on_stage_init(stage: InitStage) {
            if stage == InitStage::Scene {
                keep_loaded();
            }
        }
    }

    /// Keeps this library in memory until the process ends. The gamepad library starts a
    /// thread of its own to notice pads being plugged in, which nothing can stop; Godot unloads
    /// extensions at exit, and that thread, waking in code no longer there, crashed Forma on
    /// one exit in three. Asking the loader for this library again with `RTLD_NODELETE` marks
    /// it never to be unloaded.
    fn keep_loaded() {
        // SAFETY: `dladdr` only reads the loader's tables for an address in this library, and
        // `dlopen` with `RTLD_NOLOAD` only flags the library already loaded at that path.
        unsafe {
            let mut info: libc::Dl_info = std::mem::zeroed();
            let here = keep_loaded as *const () as *const libc::c_void;
            if libc::dladdr(here, &raw mut info) != 0 && !info.dli_fname.is_null() {
                libc::dlopen(
                    info.dli_fname,
                    libc::RTLD_NOW | libc::RTLD_NOLOAD | libc::RTLD_NODELETE,
                );
            }
        }
    }
}

/// What is open once `start` succeeded.
struct Core {
    paths: Paths,
    library: Library,
    views: ViewCatalog,
    thumbnails: Thumbnailer,
    /// The core's own gamepad reader. Godot moves the UI; this one knows the pads the way
    /// Batocera's launcher wants them, and is paused while a game owns them.
    input: Option<InputHandle>,
    /// Batocera's list of BIOS files, read from its script the first time it is asked.
    bios: OnceLock<Option<Table>>,
    /// Batocera's system settings; `None` off Batocera.
    system: Option<SystemSettings>,
    /// Batocera's emulator options; `None` off Batocera.
    options: Option<Options>,
    /// How games look: the shader at each level (koko-aio or Batocera's sets); `None` off
    /// Batocera.
    shaders: Option<Arc<forma_core::shaders::Shaders>>,
    /// batocera.conf's own keys (RetroAchievements, netplay…); `None` off Batocera.
    batocera: Option<BatoceraSettings>,
    /// Wi-Fi and Ethernet through connman, shared by tasks; `None` off Batocera.
    network: Option<Arc<forma_core::network::Network>>,
    /// Each user's saves folder over `saves/`; `None` off Batocera.
    saves: Option<forma_core::saves::UserSaves>,
    /// The music player (mpv in the background), shared by tasks.
    music: Arc<forma_core::music::Player>,
    /// Games' videos, in a second mpv under Forma's window.
    video: Arc<forma_core::video::VideoPlayer>,
    /// Magazines' and manuals' pages, made into pictures (Batocera's bsdtar and pdftoppm).
    pages: Arc<forma_core::magazines::Reader>,
    /// The scraper: its sources (add-ons among them), settings and the run.
    scraper: Arc<forma_core::scraper::service::Scraping>,
    /// Reads for the UI off its thread ([`FormaCore::browse_later`]), on a connection of their
    /// own, one at a time; `None` if it could not start.
    reader: Option<std::sync::mpsc::Sender<ReadJob>>,
    /// Keeps the library in line with the disk: a pass at start, then the folders watched.
    /// Dropped last, which stops it.
    _sync: SyncHandle,
}

/// A read for the reader thread: the task's number, and what to read.
type ReadJob = (i64, Box<dyn FnOnce(&Library) -> serde_json::Value + Send>);

/// The reader thread: its own connection to the library, answering each job as a task.
fn spawn_reader(
    database: PathBuf,
    notes: Arc<Mutex<Vec<TaskNote>>>,
) -> Option<std::sync::mpsc::Sender<ReadJob>> {
    let (tx, rx) = std::sync::mpsc::channel::<ReadJob>();
    std::thread::Builder::new()
        .name("forma-reader".into())
        .spawn(move || {
            let library = match Library::open(&database) {
                Ok(library) => library,
                Err(e) => {
                    godot_warn!("forma: no reader: {e}");
                    return;
                }
            };
            for (id, job) in rx {
                let value = job(&library);
                notes
                    .lock()
                    .unwrap_or_else(PoisonError::into_inner)
                    .push(TaskNote::Done(id, value));
            }
        })
        .map_err(|e| godot_warn!("forma: no reader: {e}"))
        .ok()?;
    Some(tx)
}

impl Core {
    /// The options level: every game (`system` empty, `game_id` -1), a system, or a game; and
    /// the system it needs (its emulators and cores).
    fn options_scope(&self, system: &str, game_id: i64) -> Result<(Scope, Option<System>), String> {
        let (scope, name) = if game_id >= 0 {
            let game = self
                .library
                .game(game_id)
                .map_err(|e| e.to_string())?
                .ok_or_else(|| format!("no game {game_id}"))?;
            // ES keys a game by its file name alone.
            let file = std::path::Path::new(&game.path)
                .file_name()
                .and_then(|f| f.to_str())
                .unwrap_or(&game.path)
                .to_owned();
            let name = game.system.clone();
            (
                Scope::Game {
                    system: game.system,
                    file,
                },
                name,
            )
        } else if !system.is_empty() {
            (Scope::System(system.to_owned()), system.to_owned())
        } else {
            return Ok((Scope::Global, None));
        };
        let system = load_systems(&self.paths)
            .map_err(|e| e.to_string())?
            .systems
            .into_iter()
            .find(|s| s.name == name)
            .ok_or_else(|| format!("no system `{name}`"))?;
        Ok((scope, Some(system)))
    }

    fn bios_table(&self) -> Option<&Table> {
        self.bios
            .get_or_init(|| Table::load(std::path::Path::new(bios::BATOCERA_SYSTEMS)))
            .as_ref()
    }
}

/// How a game session ended, handed from the game's thread to the next frame.
struct Ended {
    game_id: i64,
    seconds: i64,
    exit_code: i64,
    error: String,
}

/// Rooms matched to the games and cores here; `owned_only`: games on this box, answering within
/// a second (each room is pinged).
fn rooms_here(
    library: &Library,
    mut rooms: Vec<netplay::Room>,
    owned_only: bool,
) -> Vec<netplay::Room> {
    static CORES: OnceLock<netplay::Cores> = OnceLock::new();
    if let Err(e) = netplay::match_local(&mut rooms, library) {
        godot_warn!("forma: netplay rooms: {e}");
    }
    netplay::match_cores(&mut rooms, CORES.get_or_init(netplay::Cores::batocera));
    let filter = netplay::RoomFilter {
        owned: owned_only,
        max_ping_ms: owned_only.then_some(1000),
        ..Default::default()
    };
    filter.apply(&mut rooms, &netplay::tcp_ping);
    rooms
}

/// The theme catalogue to use: the user's setting, else Forma's own.
fn catalogue_url(library: &Library) -> String {
    use forma_core::themes::catalogue::{CATALOGUE_URL_SETTING, DEFAULT_CATALOGUE_URL};
    library
        .setting_text(CATALOGUE_URL_SETTING)
        .ok()
        .flatten()
        .filter(|u| !u.trim().is_empty())
        .unwrap_or_else(|| DEFAULT_CATALOGUE_URL.to_owned())
}

/// What the library's sync found, from its thread, emitted at the next frame.
enum SyncNote {
    /// A pass ended: the systems whose shown content changed (none: nothing to redraw).
    Refreshed(Vec<String>),
    /// A view file in the user's folder changed.
    Views,
}

/// What a task on a thread of its own has to say, handed to Godot at the next frame.
enum TaskNote {
    Progress(i64, String),
    Done(i64, serde_json::Value),
}

/// A task's answer: its value, or `{ error }`.
fn answer<T: serde::Serialize>(result: Result<T, forma_core::Error>) -> serde_json::Value {
    result
        .map_err(|e| e.to_string())
        .and_then(|v| serde_json::to_value(v).map_err(|e| e.to_string()))
        .unwrap_or_else(|error| serde_json::json!({ "error": error }))
}

/// Forma's core, for Godot. Call `start()` once (the loading screen does), then ask.
#[derive(GodotClass)]
#[class(base = Node, init)]
pub struct FormaCore {
    base: Base<Node>,
    core: Option<Core>,
    playing: Arc<AtomicBool>,
    ended: Arc<Mutex<Option<Ended>>>,
    /// Presses from the core's gamepad reader, handed to Godot at the next frame.
    presses: Arc<Mutex<Vec<InputEvent>>>,
    /// Tasks' notes, from their threads, emitted at the next frame.
    tasks: Arc<Mutex<Vec<TaskNote>>>,
    last_task: i64,
    /// The sync's notes, from its thread, emitted at the next frame.
    synced: Arc<Mutex<Vec<SyncNote>>>,
    /// Passes the sync has made over the disk, the start's first among them.
    passes: Arc<AtomicI64>,
    /// The connection as last looked at (every few seconds, off Godot's thread), for the status.
    link: Arc<Mutex<Option<forma_core::network::Link>>>,
    /// Forma's heavy background work, one at a time (a scrape of systems…): the shell's cards.
    jobs: Arc<forma_core::tasks::Tasks>,
    /// The jobs as they last changed, from their threads, emitted at the next frame.
    jobs_seen: Arc<Mutex<Option<Vec<forma_core::tasks::Task>>>>,
    /// Identifies the games in the background (RetroAchievements, netplay); told what changed.
    identifier: Arc<std::sync::OnceLock<forma_core::identify::Identifier>>,
    /// When the user last pressed something: background work waits a moment after.
    touched: Arc<Touched>,
    /// Closes the keyboard maps Godot's Wayland backend leaves open (#462).
    keymaps: keymaps::Sweep,
}

/// How long background work waits after a press: moving through the library has the disk and
/// the cores to itself.
const HOLD_AFTER_PRESS: std::time::Duration = std::time::Duration::from_secs(5);

/// When the user last pressed something, for the background work's threads.
#[derive(Default)]
struct Touched(Mutex<Option<Instant>>);

impl Touched {
    fn now(&self) {
        *self.0.lock().unwrap_or_else(PoisonError::into_inner) = Some(Instant::now());
    }

    fn lately(&self) -> bool {
        self.0
            .lock()
            .unwrap_or_else(PoisonError::into_inner)
            .is_some_and(|at| at.elapsed() < HOLD_AFTER_PRESS)
    }
}

/// What the background identification asks of Godot's Forma, and tells it.
struct IdentifyEvents {
    playing: Arc<AtomicBool>,
    touched: Arc<Touched>,
    since: Instant,
}

impl forma_core::identify::Events for IdentifyEvents {
    fn playing(&self) -> bool {
        self.playing.load(Ordering::SeqCst)
    }

    fn hold(&self) -> bool {
        self.playing() || self.touched.lately()
    }

    /// The first screens are drawn by then: they never wait for the disk.
    fn ui_started(&self) -> bool {
        self.since.elapsed() > std::time::Duration::from_secs(3)
    }
}

impl FormaCore {
    /// Tells the background identification, once it runs.
    fn identify(&self, tell: impl FnOnce(&forma_core::identify::Identifier)) {
        if let Some(identifier) = self.identifier.get() {
            tell(identifier);
        }
    }
}

impl FormaCore {
    /// Runs `work` on a thread of its own and returns its number; what it reports, and its
    /// answer, reach Godot as `task_progress` and `task_done` at the next frames.
    fn spawn_task(
        &mut self,
        work: impl FnOnce(&dyn Fn(&str)) -> serde_json::Value + Send + 'static,
    ) -> i64 {
        self.last_task += 1;
        let id = self.last_task;
        let notes = self.tasks.clone();
        let spawned = std::thread::Builder::new()
            .name("forma-task".into())
            .spawn(move || {
                let progress = |message: &str| {
                    notes
                        .lock()
                        .unwrap_or_else(PoisonError::into_inner)
                        .push(TaskNote::Progress(id, message.to_owned()));
                };
                let value = work(&progress);
                notes
                    .lock()
                    .unwrap_or_else(PoisonError::into_inner)
                    .push(TaskNote::Done(id, value));
            });
        if let Err(e) = spawned {
            godot_error!("forma: no thread for a task: {e}");
            self.tasks
                .lock()
                .unwrap_or_else(PoisonError::into_inner)
                .push(TaskNote::Done(
                    id,
                    serde_json::json!({ "error": e.to_string() }),
                ));
        }
        id
    }
}

/// The core's answers, as Godot values: objects become Dictionaries, arrays Arrays, whole
/// numbers ints. One conversion for everything serialisable the core returns.
/// One Batocera update at a time: a second would unpack over the first.
static UPDATING: AtomicBool = AtomicBool::new(false);

/// Batocera's content downloader: one for the process, so its busy lock keeps pacman to one
/// operation at a time. `FORMA_BATOCERA_STORE` names a stand-in (the bench's).
fn content_store() -> &'static forma_core::store::Store {
    static STORE: OnceLock<forma_core::store::Store> = OnceLock::new();
    STORE.get_or_init(|| match std::env::var_os("FORMA_BATOCERA_STORE") {
        Some(program) => forma_core::store::Store::new(std::path::Path::new(&program)),
        None => forma_core::store::Store::default(),
    })
}

/// Forma's setting holding where the user is in each magazine: `{ id: page }` (the same as
/// the current Forma's).
const READING_SETTING: &str = "magazines.reading";

fn reading(library: &Library) -> std::collections::BTreeMap<String, usize> {
    library
        .setting(READING_SETTING)
        .ok()
        .flatten()
        .and_then(|raw| serde_json::from_str(&raw).ok())
        .unwrap_or_default()
}

/// What the reader opens: a magazine by its id, or a file (a game's manual).
enum Document {
    Magazine(String),
    File(PathBuf),
}

/// Whether the user in now is the admin (said in the log when not, for a refused change).
fn is_admin(library: &Library) -> bool {
    let admin = library.current_user().is_ok_and(|u| u.admin);
    if !admin {
        godot_warn!("forma: only the admin can change that");
    }
    admin
}

fn to_variant(value: &serde_json::Value) -> Variant {
    use serde_json::Value;
    match value {
        Value::Null => Variant::nil(),
        Value::Bool(b) => b.to_variant(),
        Value::Number(n) => n.as_i64().map_or_else(
            || n.as_f64().unwrap_or(0.0).to_variant(),
            |i| i.to_variant(),
        ),
        Value::String(s) => s.as_str().to_variant(),
        Value::Array(items) => {
            let mut out = VarArray::new();
            for item in items {
                out.push(&to_variant(item));
            }
            out.to_variant()
        }
        Value::Object(fields) => {
            let mut out = VarDictionary::new();
            for (key, field) in fields {
                out.set(key.as_str(), &to_variant(field));
            }
            out.to_variant()
        }
    }
}

/// A Godot value as JSON, for the core to read: the other way from [`to_variant`].
fn from_variant(value: &Variant) -> serde_json::Value {
    use serde_json::Value;
    match value.get_type() {
        VariantType::BOOL => Value::Bool(value.to::<bool>()),
        VariantType::INT => Value::from(value.to::<i64>()),
        VariantType::FLOAT => Value::from(value.to::<f64>()),
        VariantType::STRING | VariantType::STRING_NAME => {
            Value::String(value.to::<GString>().to_string())
        }
        VariantType::ARRAY => Value::Array(
            value
                .to::<VarArray>()
                .iter_shared()
                .map(|v| from_variant(&v))
                .collect(),
        ),
        VariantType::PACKED_STRING_ARRAY => Value::Array(
            value
                .to::<PackedStringArray>()
                .as_slice()
                .iter()
                .map(|s| Value::String(s.to_string()))
                .collect(),
        ),
        VariantType::DICTIONARY => Value::Object(
            value
                .to::<VarDictionary>()
                .iter_shared()
                .map(|(k, v)| (k.to::<GString>().to_string(), from_variant(&v)))
                .collect(),
        ),
        _ => Value::Null,
    }
}

/// A Godot value read as one of the core's types; the default, with the reason printed, when
/// it does not fit.
fn read<T: serde::de::DeserializeOwned + Default>(what: &str, value: &Variant) -> T {
    serde_json::from_value(from_variant(value)).unwrap_or_else(|e| {
        godot_error!("forma: {what}: {e}");
        T::default()
    })
}

/// `value` serialised, as a Godot value; nil, with the reason printed, when it cannot be.
fn serialised(what: &str, value: Result<impl serde::Serialize, forma_core::Error>) -> Variant {
    match value.map(|v| serde_json::to_value(v)) {
        Ok(Ok(json)) => to_variant(&json),
        Ok(Err(e)) => {
            godot_error!("forma: {what}: {e}");
            Variant::nil()
        }
        Err(e) => {
            godot_error!("forma: {what}: {e}");
            Variant::nil()
        }
    }
}

/// The Godot input action for a core action. The UI listens to these: `ui_*` where Godot has
/// one, `forma_*` for the rest.
fn action_name(action: Action) -> &'static str {
    match action {
        Action::Up => "ui_up",
        Action::Down => "ui_down",
        Action::Left => "ui_left",
        Action::Right => "ui_right",
        Action::Confirm => "ui_accept",
        Action::Back => "ui_cancel",
        Action::PageUp => "ui_page_up",
        Action::PageDown => "ui_page_down",
        Action::West => "forma_west",
        Action::North => "forma_north",
        Action::L2 => "forma_l2",
        Action::R2 => "forma_r2",
        Action::L3 => "forma_l3",
        Action::R3 => "forma_r3",
        Action::Start => "forma_start",
        Action::Select => "forma_select",
        Action::Hotkey => "forma_hotkey",
    }
}

/// The `forma_*` actions, made at start so the UI can ask for them.
const FORMA_ACTIONS: [&str; 9] = [
    "forma_west",
    "forma_north",
    "forma_l2",
    "forma_r2",
    "forma_l3",
    "forma_r3",
    "forma_start",
    "forma_select",
    "forma_hotkey",
];

#[godot_api]
impl INode for FormaCore {
    /// A game that ended on its thread is announced here, on Godot's.
    fn process(&mut self, _delta: f64) {
        self.keymaps.tick();
        let presses =
            std::mem::take(&mut *self.presses.lock().unwrap_or_else(PoisonError::into_inner));
        for press in presses {
            let mut event = InputEventAction::new_gd();
            event.set_action(action_name(press.action));
            event.set_pressed(press.pressed);
            if press.pressed {
                event.set_strength(1.0);
            }
            Input::singleton().parse_input_event(&event);
        }
        let notes = std::mem::take(&mut *self.tasks.lock().unwrap_or_else(PoisonError::into_inner));
        for note in notes {
            match note {
                TaskNote::Progress(id, message) => self
                    .signals()
                    .task_progress()
                    .emit(id, &GString::from(message.as_str())),
                TaskNote::Done(id, value) => {
                    self.signals().task_done().emit(id, &to_variant(&value));
                }
            }
        }
        let jobs = self
            .jobs_seen
            .lock()
            .unwrap_or_else(PoisonError::into_inner)
            .take();
        if let Some(jobs) = jobs {
            self.signals()
                .jobs_changed()
                .emit(&to_variant(&serde_json::to_value(jobs).unwrap_or_default()));
        }
        let synced =
            std::mem::take(&mut *self.synced.lock().unwrap_or_else(PoisonError::into_inner));
        for note in synced {
            match note {
                SyncNote::Refreshed(systems) => {
                    let systems: PackedStringArray =
                        systems.iter().map(|s| GString::from(s.as_str())).collect();
                    self.signals().library_changed().emit(&systems);
                }
                SyncNote::Views => {
                    if let Some(core) = &mut self.core {
                        core.views = load_views(&core.paths);
                    }
                    self.signals().views_changed().emit();
                }
            }
        }
        let ended = self
            .ended
            .lock()
            .unwrap_or_else(PoisonError::into_inner)
            .take();
        let Some(ended) = ended else { return };
        if let Some(core) = &self.core {
            if let Some(input) = &core.input {
                input.set_paused(false);
            }
            core.music.game(false);
        }
        self.playing.store(false, Ordering::SeqCst);
        self.signals().game_ended().emit(
            ended.game_id,
            ended.seconds,
            ended.exit_code,
            &GString::from(ended.error.as_str()),
        );
    }
}

#[godot_api]
impl FormaCore {
    /// A game started: the UI steps aside until `game_ended`.
    #[signal]
    fn game_started(game_id: i64, name: GString);

    /// The game closed. `exit_code` is -1 when it was killed, `error` empty unless the launch
    /// failed. Its play time is already recorded.
    #[signal]
    fn game_ended(game_id: i64, seconds: i64, exit_code: i64, error: GString);

    /// A task (see `bluetooth`) says what it is doing.
    #[signal]
    fn task_progress(task: i64, message: GString);

    /// A task finished: its answer, or `{ error }`.
    #[signal]
    fn task_done(task: i64, result: Variant);

    /// After each of the sync's passes over the disk: the systems whose games or details
    /// changed (empty: nothing to draw again).
    #[signal]
    fn library_changed(systems: PackedStringArray);

    /// A view file in the user's folder changed; the views were read again.
    #[signal]
    fn views_changed();

    /// Forma's background work changed (`jobs()`'s list): one began, moved on, or ended (its
    /// `ended` then says what it did, and it leaves the list).
    #[signal]
    fn jobs_changed(jobs: Variant);

    /// What the status shows: `{ controllers: [{ player, name, kind }], network: { kind,
    /// internet } | null }`; `kind` of a pad is xbox, playstation, nintendo or generic, of the
    /// connection ethernet, wifi or none. The network is null where Forma cannot tell.
    #[func]
    fn status(&self) -> Variant {
        let controllers: Vec<serde_json::Value> = self
            .core
            .as_ref()
            .and_then(|core| core.input.as_ref())
            .map(InputHandle::controllers)
            .unwrap_or_default()
            .into_iter()
            .map(|c| {
                serde_json::json!({
                    "player": c.index + 1,
                    "kind": input::controller_kind(&c.guid, &c.name),
                    "name": c.name,
                })
            })
            .collect();
        let network = *self.link.lock().unwrap_or_else(PoisonError::into_inner);
        to_variant(&serde_json::json!({ "controllers": controllers, "network": network }))
    }

    /// The sync's passes over the disk so far: the loading screen waits for the first.
    #[func]
    fn passes(&self) -> i64 {
        self.passes.load(Ordering::SeqCst)
    }

    /// Opens the library (reading it into memory first) and the thumbnail cache. On the first
    /// run, with nothing in the library yet, it imports the ROM folders once. False, with the
    /// reason printed, when it cannot.
    #[func]
    fn start(&mut self) -> bool {
        let since = Instant::now();
        let seen = self.jobs_seen.clone();
        self.jobs.on_change(move |list| {
            *seen.lock().unwrap_or_else(PoisonError::into_inner) = Some(list);
        });
        let paths = Paths::from_env();
        let _ = forma_core::warm_library(&paths.database());
        // Theme packs from before themes were add-ons become theme add-ons, once.
        forma_core::addons::adopt_theme_packs(&paths);
        let mut library = match Library::open(&paths.database()) {
            Ok(library) => library,
            Err(e) => {
                godot_error!("forma: no library: {e}");
                return false;
            }
        };
        if library.systems().is_ok_and(|s| s.is_empty())
            && let Err(e) = library.refresh(&paths)
        {
            godot_error!("forma: first import failed: {e}");
        }
        let thumbnails = Thumbnailer::spawn(Thumbs::new(
            paths.cache_dir().join("thumbs"),
            thumbs::DEFAULT_MAX_BYTES,
        ));
        let views = load_views(&paths);
        // Pads SDL's database does not list, as ES knows them: Batocera's file, then the user's.
        let mappings = input::es_input::mappings_from(
            &paths.systems_cfg.with_file_name("es_input.cfg"),
            &paths.systems_overlay_dir().join("es_input.cfg"),
        );
        // The core reads the pads (Batocera's mappings, the Nintendo swap, held-direction
        // repeat) and Godot gets its actions; Godot's own pad reading is turned off.
        let mut map = InputMap::singleton();
        for name in [
            "ui_up",
            "ui_down",
            "ui_left",
            "ui_right",
            "ui_accept",
            "ui_cancel",
            "ui_page_up",
            "ui_page_down",
        ] {
            let name = StringName::from(name);
            for event in map.action_get_events(&name).iter_shared() {
                if event.clone().try_cast::<InputEventJoypadButton>().is_ok()
                    || event.clone().try_cast::<InputEventJoypadMotion>().is_ok()
                {
                    map.action_erase_event(&name, &event);
                }
            }
        }
        for name in FORMA_ACTIONS {
            if !map.has_action(name) {
                map.add_action(name);
            }
        }
        let presses = self.presses.clone();
        let input = input::spawn(InputOptions::default(), mappings, move |event| {
            presses
                .lock()
                .unwrap_or_else(PoisonError::into_inner)
                .push(event);
        })
        .map_err(|e| godot_warn!("forma: no gamepads for launches: {e}"))
        .ok();
        let system = forma_core::host::on_batocera().then(|| {
            SystemSettings::new(
                Box::new(forma_core::host::SystemShell),
                &paths.batocera_conf(),
            )
        });
        let options = forma_core::host::on_batocera().then(|| {
            Options::new(
                Box::new(forma_core::host::SystemShell),
                &paths.batocera_conf(),
                &paths.systems_cfg.with_file_name("es_features.cfg"),
                &paths.userdata,
            )
        });
        let shaders = forma_core::host::on_batocera().then(|| {
            let shaders = Arc::new(forma_core::shaders::Shaders::new(
                Box::new(forma_core::host::SystemShell),
                &paths.batocera_conf(),
                &paths.userdata,
            ));
            // Batocera's shader keys from before Forma owned them, as Forma's choices from now
            // on: once, off the first screen's way.
            let adopting = shaders.clone();
            std::thread::spawn(move || {
                if let Err(e) = adopting.adopt() {
                    eprintln!("forma: shader keys: {e}");
                }
            });
            shaders
        });
        let batocera = forma_core::host::on_batocera().then(|| {
            BatoceraSettings::new(
                Box::new(forma_core::host::SystemShell),
                &paths.batocera_conf(),
            )
        });
        let network = forma_core::host::on_batocera().then(|| {
            Arc::new(forma_core::network::Network::new(
                Box::new(forma_core::host::SystemShell),
                &paths,
            ))
        });
        let saves = forma_core::host::on_batocera().then(|| {
            forma_core::saves::UserSaves::new(
                Box::new(forma_core::host::SystemShell),
                &paths.userdata.join("saves"),
            )
        });
        // The saves of the user who was in last, before anything can be launched.
        if let Some(saves) = &saves {
            let user = library
                .current_user()
                .map_or(forma_core::library::ADMIN, |u| u.id);
            if let Err(e) = saves.switch(user) {
                godot_error!("forma: user {user}'s saves could not be put in place: {e}");
            }
        }
        let run = paths.forma_dir().join("run");
        let music = Arc::new(forma_core::music::Player::new(
            forma_core::music::Library {
                music: paths.music_dir(),
                fallback: forma_core::music::BATOCERA_MUSIC.into(),
                addon_radios: Default::default(),
            },
            Box::new(forma_core::music::Mpv::new(run.join("mpv.sock"))),
            run.clone(),
            forma_core::music::saved_volume(&library),
        ));
        let video = Arc::new(forma_core::video::VideoPlayer::new(Box::new(
            forma_core::music::Mpv::video(run.join("video.sock")),
        )));
        let pages = Arc::new(forma_core::magazines::Reader::new(
            &paths,
            Box::new(forma_core::magazines::HostTools),
        ));
        let scraper = Arc::new(forma_core::scraper::service::Scraping::new(
            Arc::new(forma_core::net::UreqHttp::default()),
            Arc::new(forma_core::host::SystemShell),
        ));
        // The library brought in line with the disk: a first pass (only what changed since the
        // last start is read: folders by name, size and time, gamelists that changed), which
        // the loading screen waits for a moment; then the folders are watched.
        let synced = self.synced.clone();
        let passes = self.passes.clone();
        let identifier = self.identifier.clone();
        let sync = forma_core::sync::spawn(
            paths.clone(),
            paths.database(),
            SyncOptions::default(),
            move |event| {
                let note = match event {
                    SyncEvent::Refreshed(report) => {
                        passes.fetch_add(1, Ordering::SeqCst);
                        // Files read again only when files changed, not each gamelist written.
                        if !report.files_changed.is_empty()
                            && let Some(identifier) = identifier.get()
                        {
                            identifier.systems_changed(&report.files_changed);
                        }
                        SyncNote::Refreshed(report.changed_systems)
                    }
                    SyncEvent::ViewsChanged => SyncNote::Views,
                    SyncEvent::Failed(e) => {
                        eprintln!("forma: library refresh failed: {e}");
                        return;
                    }
                    SyncEvent::WatchUnavailable(w) => {
                        eprintln!("forma: {}: {}", w.file.display(), w.message);
                        return;
                    }
                };
                synced
                    .lock()
                    .unwrap_or_else(PoisonError::into_inner)
                    .push(note);
            },
        );
        let _ = self
            .identifier
            .set(forma_core::identify::start(forma_core::identify::Context {
                paths: paths.clone(),
                http: Box::new(forma_core::net::UreqHttp::default()),
                tasks: self.jobs.clone(),
                events: Box::new(IdentifyEvents {
                    playing: self.playing.clone(),
                    touched: self.touched.clone(),
                    since: Instant::now(),
                }),
            }));
        // LaunchBox's data built again when an older Forma built it (a job, after the first
        // screens and never during a game), so the scrape pages have its alternate names.
        {
            let (paths, jobs, playing, touched) = (
                paths.clone(),
                self.jobs.clone(),
                self.playing.clone(),
                self.touched.clone(),
            );
            let _ = std::thread::Builder::new()
                .name("forma-launchbox".into())
                .spawn(move || {
                    forma_core::scraper::upgrade_launchbox_job(
                        &forma_core::net::UreqHttp::default(),
                        &paths,
                        &jobs,
                        std::time::Duration::from_secs(90),
                        || playing.load(Ordering::SeqCst) || touched.lately(),
                    );
                });
        }
        // The connection for the status, looked at every few seconds on a thread of its own:
        // connman answers through a command, too slow for a frame.
        if let Some(network) = &network {
            let network = network.clone();
            let link = self.link.clone();
            std::thread::Builder::new()
                .name("forma-link".into())
                .spawn(move || {
                    loop {
                        let now = network.link().ok();
                        *link.lock().unwrap_or_else(PoisonError::into_inner) = now;
                        std::thread::sleep(std::time::Duration::from_secs(5));
                    }
                })
                .map_err(|e| godot_warn!("forma: no connection status: {e}"))
                .ok();
        }
        let reader = spawn_reader(paths.database(), self.tasks.clone());
        self.core = Some(Core {
            reader,
            paths,
            library,
            views,
            thumbnails,
            input,
            bios: OnceLock::new(),
            system,
            options,
            shaders,
            batocera,
            network,
            saves,
            music,
            video,
            pages,
            scraper,
            _sync: sync,
        });
        godot_print!("forma: core started in {} ms", since.elapsed().as_millis());
        true
    }

    /// The systems with games, in the user's order: `{ name, fullname, maker, year, hardware,
    /// games, theme }` (hardware: Batocera's word for what it is: console, portable, computer…;
    /// theme: the name Batocera's themes know it by).
    #[func]
    fn systems(&self) -> Array<VarDictionary> {
        let mut out = Array::new();
        let Some(core) = &self.core else { return out };
        let systems = match core.library.systems_in_order() {
            Ok(systems) => systems,
            Err(e) => {
                godot_error!("forma: systems: {e}");
                return out;
            }
        };
        for s in systems {
            let mut d = VarDictionary::new();
            d.set("name", s.name.as_str());
            d.set("fullname", s.fullname.as_str());
            d.set("maker", s.manufacturer.as_deref().unwrap_or(""));
            d.set("year", s.release_year.unwrap_or(0));
            d.set("hardware", s.hardware.as_deref().unwrap_or(""));
            d.set("games", s.game_count);
            d.set("theme", s.theme.as_str());
            out.push(&d);
        }
        out
    }

    /// The library's views (hierarchies): `{ id, name, description }`.
    #[func]
    fn views(&self) -> Array<VarDictionary> {
        let mut out = Array::new();
        let Some(core) = &self.core else { return out };
        for entry in &core.views.views {
            let mut d = VarDictionary::new();
            d.set("id", entry.view.id.as_str());
            d.set("name", entry.view.name.as_str());
            d.set(
                "description",
                entry.view.description.as_deref().unwrap_or(""),
            );
            out.push(&d);
        }
        out
    }

    /// The view Forma opens on: the user's choice, else the theme's (`theme_view`, "" for
    /// none), else Forma's default.
    #[func]
    fn default_view(&self, theme_view: GString) -> GString {
        let Some(core) = &self.core else {
            return GString::new();
        };
        let setting = core
            .library
            .setting_text(forma_core::hierarchy::DEFAULT_VIEW_SETTING)
            .ok()
            .flatten();
        let theme_view = theme_view.to_string();
        let (view, _) = core.views.boot_view(
            setting.as_deref(),
            (!theme_view.is_empty()).then_some(theme_view.as_str()),
        );
        GString::from(view.map_or("", |v| v.id.as_str()))
    }

    /// The page of `view` at `path` (group keys and branch ids, from the root down), as the
    /// core's `Browse`: `{ view, path, trail, listing: { kind: groups|branches|games, items,
    /// total, groupBy }, filtered }`. Nil when the view does not exist.
    #[func]
    fn browse(&self, view: GString, path: PackedStringArray, offset: i64, limit: i64) -> Variant {
        self.browse_filtered(view, path, offset, limit, VarDictionary::new())
    }

    /// [`Self::browse`] read off the main thread: a task's number, its answer (what `browse`
    /// gives, or nil) in `task_done`. -1 when it cannot be asked (then call `browse`).
    #[func]
    fn browse_later(
        &mut self,
        view: GString,
        path: PackedStringArray,
        offset: i64,
        limit: i64,
    ) -> i64 {
        let Some(core) = &self.core else { return -1 };
        let (Some(reader), Some(view)) = (&core.reader, core.views.get(&view.to_string())) else {
            return -1;
        };
        let view = view.clone();
        let path: Vec<String> = path.as_slice().iter().map(ToString::to_string).collect();
        let page = Page {
            offset: u32::try_from(offset.max(0)).unwrap_or(0),
            limit: u32::try_from(limit.clamp(1, 1000)).unwrap_or(100),
        };
        self.last_task += 1;
        let id = self.last_task;
        let job: ReadJob = (
            id,
            Box::new(move |library: &Library| {
                library
                    .browse_filtered(&view, &path, page, &ListFilter::default())
                    .ok()
                    .and_then(|b| serde_json::to_value(b).ok())
                    .unwrap_or_default()
            }),
        );
        if reader.send(job).is_err() {
            return -1;
        }
        id
    }

    /// [`Self::browse`] with a game list narrowed by `filter`, the core's `ListFilter`:
    /// `{ name, letter, genre, developer, publisher, region, year, players, favorites, games }`.
    #[func]
    fn browse_filtered(
        &self,
        view: GString,
        path: PackedStringArray,
        offset: i64,
        limit: i64,
        filter: VarDictionary,
    ) -> Variant {
        let Some(core) = &self.core else {
            return Variant::nil();
        };
        let Some(view) = core.views.get(&view.to_string()) else {
            godot_error!("forma: no view `{view}`");
            return Variant::nil();
        };
        let path: Vec<String> = path.as_slice().iter().map(ToString::to_string).collect();
        let page = Page {
            offset: u32::try_from(offset.max(0)).unwrap_or(0),
            limit: u32::try_from(limit.clamp(1, 1000)).unwrap_or(100),
        };
        let filter: ListFilter = read("filter", &filter.to_variant());
        serialised(
            "browse",
            core.library.browse_filtered(view, &path, page, &filter),
        )
    }

    /// What a game list can be filtered by, each choice with the games it would leave, given
    /// `filter` already: the core's `FilterOptions`. Nil when `path` is not a game list.
    #[func]
    fn filter_options(
        &self,
        view: GString,
        path: PackedStringArray,
        filter: VarDictionary,
    ) -> Variant {
        let Some(core) = &self.core else {
            return Variant::nil();
        };
        let Some(view) = core.views.get(&view.to_string()) else {
            return Variant::nil();
        };
        let path: Vec<String> = path.as_slice().iter().map(ToString::to_string).collect();
        let filter: ListFilter = read("filter", &filter.to_variant());
        serialised(
            "filter options",
            core.library.filter_options(view, &path, &filter),
        )
    }

    /// A page of a system's games, as the `systems` view lists them: `{ id, name, year,
    /// genre, players, favorite }`.
    #[func]
    fn games(&self, system: GString, offset: i64, limit: i64) -> Array<VarDictionary> {
        let mut out = Array::new();
        let Some(core) = &self.core else { return out };
        let Some(view) = core.views.get("systems") else {
            godot_error!("forma: no `systems` view");
            return out;
        };
        let page = Page {
            offset: u32::try_from(offset.max(0)).unwrap_or(0),
            limit: u32::try_from(limit.clamp(1, 1000)).unwrap_or(100),
        };
        let browse = match core.library.browse(view, &[system.to_string()], page) {
            Ok(b) => b,
            Err(e) => {
                godot_error!("forma: games of {system}: {e}");
                return out;
            }
        };
        let Listing::Games { items, .. } = browse.listing else {
            return out;
        };
        for g in items {
            let mut d = VarDictionary::new();
            d.set("id", g.id);
            d.set("name", g.name.as_str());
            let year = g
                .release_date
                .as_deref()
                .and_then(|r| r.get(..4))
                .unwrap_or("");
            d.set("year", year);
            d.set("genre", g.genre.as_deref().unwrap_or(""));
            d.set("players", g.players.as_deref().unwrap_or(""));
            d.set("favorite", g.favorite);
            out.push(&d);
        }
        out
    }

    /// Forma's version: the workspace's, or for a development build (0.0.0) `dev`; then the
    /// commit it was built from (`dev a0d0346`).
    #[func]
    fn version(&self) -> GString {
        let release = env!("CARGO_PKG_VERSION");
        let name = if release == "0.0.0" { "dev" } else { release };
        let commit = env!("FORMA_COMMIT");
        GString::from(
            if commit.is_empty() {
                name.to_owned()
            } else {
                format!("{name} {commit}")
            }
            .as_str(),
        )
    }

    /// What the box is: `[{ label, value }]` (Batocera's version, model, storage…). Empty off
    /// Batocera.
    #[func]
    fn system_info(&self) -> Variant {
        let Some(system) = self.core.as_ref().and_then(|c| c.system.as_ref()) else {
            return VarArray::new().to_variant();
        };
        serialised("system info", Ok(system.info()))
    }

    /// Batocera's system settings: `[{ key, label, section, description, kind, choices,
    /// min, max, step, value, applies }]`. Empty off Batocera.
    #[func]
    fn system_settings(&self) -> Variant {
        let Some(system) = self.core.as_ref().and_then(|c| c.system.as_ref()) else {
            return VarArray::new().to_variant();
        };
        serialised("system settings", Ok(system.get()))
    }

    /// Sets a system setting, or unsets it with null (Batocera's default applies). Empty when
    /// done, or why not.
    #[func]
    fn set_system_setting(&self, key: GString, value: Variant) -> GString {
        let Some(system) = self.core.as_ref().and_then(|c| c.system.as_ref()) else {
            return GString::from("System settings are only on Batocera");
        };
        let value = (!value.is_nil()).then(|| value.to_string());
        match system.set(&key.to_string(), value.as_deref()) {
            Ok(()) => GString::new(),
            Err(e) => GString::from(e.to_string().as_str()),
        }
    }

    /// The shader at a level (as `emulator_options`): the core's `ShaderPage` (`available`,
    /// `enabled`, `shader: { value, inherited, choices }`, `essentials`, `sections`,
    /// `drawsBezel`); null off Batocera.
    #[func]
    fn shaders(&self, system: GString, game_id: i64) -> Variant {
        let Some(core) = &self.core else {
            return Variant::nil();
        };
        let Some(shaders) = &core.shaders else {
            return Variant::nil();
        };
        match core.options_scope(&system.to_string(), game_id) {
            Ok((scope, _)) => serialised("shaders", shaders.page(&scope)),
            Err(e) => {
                godot_error!("forma: shaders: {e}");
                Variant::nil()
            }
        }
    }

    /// Changes the shader at a level, the admin's: `choice` set (`none`, `crt:<preset>`,
    /// `set:<name>`, or "" for the level above's), or with `key` one of koko-aio's settings set
    /// to `value` (nil: the level above's). Answers `""` or why not.
    #[func]
    fn set_shader(
        &mut self,
        system: GString,
        game_id: i64,
        key: GString,
        value: Variant,
    ) -> GString {
        let Some(core) = &self.core else {
            return GString::new();
        };
        if !is_admin(&core.library) {
            return "Only the admin can change that".into();
        }
        let Some(shaders) = &core.shaders else {
            return "Only on Batocera".into();
        };
        let done = core
            .options_scope(&system.to_string(), game_id)
            .map_err(forma_core::Error::Invalid)
            .and_then(|(scope, _)| {
                if key == "choice" {
                    let choice = value.try_to::<GString>().ok().map(|c| c.to_string());
                    shaders.choose(&scope, choice.as_deref().filter(|c| !c.is_empty()))
                } else {
                    shaders.set(&scope, &key.to_string(), value.try_to::<f64>().ok())
                }
            });
        GString::from(&done.err().map(|e| e.to_string()).unwrap_or_default())
    }

    /// Emulator options at a level: every game (`system` empty, `game_id` -1), a system, or one
    /// game. `{ options: [{ key, label, group, submenu, description, kind, choices, min, max,
    /// step, default, value, inherited: { value, from } }], flags, cores: [{ emulator, core,
    /// label, default }] }`; null off Batocera.
    #[func]
    fn emulator_options(&self, system: GString, game_id: i64) -> Variant {
        let Some(core) = &self.core else {
            return Variant::nil();
        };
        let Some(options) = &core.options else {
            return Variant::nil();
        };
        match core.options_scope(&system.to_string(), game_id) {
            Ok((scope, system)) => serialised("options", options.page(&scope, system.as_ref())),
            Err(e) => {
                godot_error!("forma: options: {e}");
                Variant::nil()
            }
        }
    }

    /// Sets an emulator option at a level, or unsets it with null (the level then inherits).
    /// Empty when done, or why not.
    #[func]
    fn set_emulator_option(
        &self,
        system: GString,
        game_id: i64,
        key: GString,
        value: Variant,
    ) -> GString {
        let Some(core) = &self.core else {
            return GString::from("Forma has not started");
        };
        let Some(options) = &core.options else {
            return GString::from("Emulator options are only on Batocera");
        };
        let value = (!value.is_nil()).then(|| value.to_string());
        let done = core
            .options_scope(&system.to_string(), game_id)
            .and_then(|(scope, system)| {
                options
                    .set(&scope, system.as_ref(), &key.to_string(), value.as_deref())
                    .map_err(|e| e.to_string())
            });
        match done {
            Ok(()) => GString::new(),
            Err(e) => GString::from(e.as_str()),
        }
    }

    /// batocera.conf's keys under `prefix`: `[{ key, value, kind, set, choices }]` (a secret's
    /// value is null; `set` says whether one is saved). Empty off Batocera.
    #[func]
    fn batocera_settings(&self, prefix: GString) -> Variant {
        let Some(batocera) = self.core.as_ref().and_then(|c| c.batocera.as_ref()) else {
            return VarArray::new().to_variant();
        };
        serialised("batocera settings", Ok(batocera.get(&prefix.to_string())))
    }

    /// Sets a batocera.conf key. Empty when done, or why not.
    #[func]
    fn batocera_set(&self, key: GString, value: GString) -> GString {
        let Some(batocera) = self.core.as_ref().and_then(|c| c.batocera.as_ref()) else {
            return GString::from("Only on Batocera");
        };
        match batocera.set(&key.to_string(), &value.to_string()) {
            Ok(()) => GString::new(),
            Err(e) => GString::from(e.to_string().as_str()),
        }
    }

    /// Signs in to RetroAchievements and saves the account and its token, as ES does:
    /// `{ name }` as RetroAchievements spells it, or `{ error }`. Blocks while it asks.
    #[func]
    fn ra_login(&self, username: GString, password: GString) -> VarDictionary {
        let mut out = VarDictionary::new();
        let Some(batocera) = self.core.as_ref().and_then(|c| c.batocera.as_ref()) else {
            out.set("error", "Only on Batocera");
            return out;
        };
        let http = forma_core::net::UreqHttp::default();
        match batocera.ra_login(&http, &username.to_string(), &password.to_string()) {
            Ok(name) => {
                out.set("name", name.as_str());
                self.identify(|i| i.account_changed());
            }
            Err(e) => out.set("error", e.to_string().as_str()),
        }
        out
    }

    /// Signs out of RetroAchievements. Empty when done, or why not.
    #[func]
    fn ra_logout(&self) -> GString {
        let Some(batocera) = self.core.as_ref().and_then(|c| c.batocera.as_ref()) else {
            return GString::from("Only on Batocera");
        };
        match batocera.ra_logout() {
            Ok(()) => {
                self.identify(|i| i.account_changed());
                GString::new()
            }
            Err(e) => GString::from(e.to_string().as_str()),
        }
    }

    /// One of Forma's own settings (stored as JSON), or null.
    #[func]
    fn setting(&self, key: GString) -> Variant {
        let Some(core) = &self.core else {
            return Variant::nil();
        };
        match core.library.setting(&key.to_string()) {
            Ok(Some(raw)) => {
                to_variant(&serde_json::from_str(&raw).unwrap_or(serde_json::Value::String(raw)))
            }
            _ => Variant::nil(),
        }
    }

    /// Sets one of Forma's own settings, or removes it with null.
    #[func]
    fn set_setting(&mut self, key: GString, value: Variant) -> bool {
        let Some(core) = &mut self.core else {
            return false;
        };
        let json = (!value.is_nil()).then(|| from_variant(&value).to_string());
        let saved = core
            .library
            .set_setting(&key.to_string(), json.as_deref())
            .map_err(|e| godot_error!("forma: setting {key}: {e}"))
            .is_ok();
        let key = key.to_string();
        if saved
            && (key == forma_core::net::achievements::API_KEY_SETTING
                || key == forma_core::net::achievements::USERNAME_SETTING)
        {
            self.identify(|i| i.account_changed());
        }
        saved
    }

    /// The BIOS files of every system with games that lists some: `{ system, fullname,
    /// needed, missing, files: [{ file, md5, state }] }`. Empty off Batocera.
    #[func]
    fn bios(&self) -> Variant {
        let Some(core) = &self.core else {
            return Variant::nil();
        };
        let Some(table) = core.bios_table() else {
            return VarArray::new().to_variant();
        };
        let systems = core.library.systems_in_order().map(|systems| {
            systems
                .into_iter()
                .filter(|s| s.game_count > 0)
                .filter_map(|s| {
                    let bios = table.check(&s.name, &core.paths.userdata)?;
                    let mut value = serde_json::to_value(bios).ok()?;
                    value["fullname"] = serde_json::Value::String(s.fullname);
                    Some(value)
                })
                .collect::<Vec<_>>()
        });
        serialised("bios", systems)
    }

    /// The BIOS files `game_id` lacks to start (`{ file, md5, state }`): empty when it has them,
    /// or its system needs none.
    #[func]
    fn bios_missing(&self, game_id: i64) -> Variant {
        let Some(core) = &self.core else {
            return Variant::nil();
        };
        let Ok(Some(game)) = core.library.game(game_id) else {
            return VarArray::new().to_variant();
        };
        let missing: Vec<_> = core
            .bios_table()
            .and_then(|t| t.check(&game.system, &core.paths.userdata))
            .filter(|b| b.missing)
            .map(|b| {
                b.files
                    .into_iter()
                    .filter(|f| f.state != BiosState::Ok)
                    .collect()
            })
            .unwrap_or_default();
        serialised("bios", Ok::<_, forma_core::Error>(missing))
    }

    /// Starts a game through Batocera's launcher, on a thread of its own: `game_started` now,
    /// `game_ended` when it closes, with its play time recorded and written back to the
    /// gamelist. False, with the reason printed, when it cannot start (or one is running).
    #[func]
    fn launch(&mut self, game_id: i64) -> bool {
        self.start_game(game_id, LaunchRequest::default())
    }

    /// `launch` with a request: `{ emulator, core, netplay: { mode: "host", password } or
    /// { mode: "client", host, port, session, password, spectate } }`.
    #[func]
    fn launch_with(&mut self, game_id: i64, request: VarDictionary) -> bool {
        match serde_json::from_value::<LaunchRequest>(from_variant(&request.to_variant())) {
            Ok(request) => self.start_game(game_id, request),
            Err(e) => {
                godot_error!("forma: launch request: {e}");
                false
            }
        }
    }

    /// Open rooms in the libretro lobby, each matched to a game and core here, as a task (see
    /// `bluetooth`): `{ data: [room], stale }` (stale: saved from a moment ago, offline), or
    /// `{ error }`. With `owned_only`, only rooms for games on this box answering within a
    /// second. A room: `{ username, gameName, coreName, pingMs, hasPassword,
    /// hasSpectatePassword, localGameId, core, join: { host, port, session } }`.
    #[func]
    fn netplay_lobby(&mut self, owned_only: bool) -> i64 {
        let Some(core) = &self.core else { return -1 };
        let paths = core.paths.clone();
        self.spawn_task(move |_| {
            let http = forma_core::net::UreqHttp::default();
            let cache = forma_core::net::Cache::new(paths.cache_dir().join("http"));
            answer(netplay::lobby(&http, &cache).and_then(|mut fetched| {
                let library = Library::open(&paths.database())?;
                fetched.data = rooms_here(&library, fetched.data, owned_only);
                Ok(fetched)
            }))
        })
    }

    /// RetroArch hosts on the local network, listened for a second and a half, as a task.
    #[func]
    fn netplay_lan(&mut self) -> i64 {
        let Some(core) = &self.core else { return -1 };
        let paths = core.paths.clone();
        self.spawn_task(move |_| {
            let rooms = netplay::discover_lan(std::time::Duration::from_millis(1500));
            answer(
                Library::open(&paths.database()).map(|library| rooms_here(&library, rooms, false)),
            )
        })
    }

    fn start_game(&mut self, game_id: i64, request: LaunchRequest) -> bool {
        let Some(core) = &self.core else { return false };
        if self.playing.swap(true, Ordering::SeqCst) {
            return false;
        }
        let controllers = core
            .input
            .as_ref()
            .map(InputHandle::controllers)
            .unwrap_or_default();
        let prepared =
            match launch::prepare(&core.library, &core.paths, game_id, &request, &controllers) {
                Ok(p) => p,
                Err(e) => {
                    godot_error!("forma: cannot launch {game_id}: {e}");
                    self.playing.store(false, Ordering::SeqCst);
                    return false;
                }
            };
        // Never in the way of the game: at worst the emulator asks RetroAchievements as before.
        let cache = forma_core::net::Cache::new(core.paths.cache_dir().join("http"));
        if let Err(e) =
            forma_core::ra_match::before_launch(&core.library, &core.paths, &cache, &prepared.game)
        {
            godot_warn!("forma: achievements setting for the launch: {e}");
        }
        if let Some(input) = &core.input {
            input.set_paused(true);
        }
        // The game has the screen and the sound: a video under the window stops first.
        if let Err(e) = core.video.stop() {
            godot_warn!("forma: video before the game: {e}");
        }
        core.music.duck(false);
        core.music.game(true);
        let name = GString::from(prepared.game.name.as_str());
        let paths = core.paths.clone();
        let ended = self.ended.clone();
        let spawned = std::thread::Builder::new()
            .name("forma-game".into())
            .spawn(move || {
                let result = launch::launcher_from_env().run(&prepared.command);
                let _ = forma_core::warm_library(&paths.database());
                if let Err(e) = forma_core::ra_match::after_launch(&paths) {
                    eprintln!("forma: achievements setting after the launch: {e}");
                }
                let end = match result {
                    Ok(exit) => {
                        let recorded = Library::open(&paths.database()).and_then(|mut lib| {
                            launch::finish(&mut lib, game_id, &exit, SystemTime::now())?;
                            lib.write_back_to_gamelist(&paths, game_id)
                        });
                        Ended {
                            game_id,
                            seconds: i64::try_from(exit.duration.as_secs()).unwrap_or(i64::MAX),
                            exit_code: exit.code.map_or(-1, i64::from),
                            error: recorded.err().map(|e| e.to_string()).unwrap_or_default(),
                        }
                    }
                    Err(e) => Ended {
                        game_id,
                        seconds: 0,
                        exit_code: -1,
                        error: e.to_string(),
                    },
                };
                *ended.lock().unwrap_or_else(PoisonError::into_inner) = Some(end);
            });
        if let Err(e) = spawned {
            godot_error!("forma: no thread for the game: {e}");
            if let Some(input) = &core.input {
                input.set_paused(false);
            }
            self.playing.store(false, Ordering::SeqCst);
            return false;
        }
        self.signals().game_started().emit(game_id, &name);
        true
    }

    /// Everything known about a game, as the core's `Game`; nil when there is none.
    #[func]
    fn game(&self, id: i64) -> Variant {
        let Some(core) = &self.core else {
            return Variant::nil();
        };
        match core.library.game(id) {
            Ok(Some(game)) => serialised("game", Ok::<_, forma_core::Error>(game)),
            Ok(None) => Variant::nil(),
            Err(e) => serialised("game", Err::<(), _>(e)),
        }
    }

    /// Marks a game a favourite or not, and writes it back to Batocera's gamelist. False, with
    /// the reason printed, when it could not.
    #[func]
    fn set_favorite(&mut self, id: i64, favorite: bool) -> bool {
        let Some(core) = &mut self.core else {
            return false;
        };
        if let Err(e) = core.library.set_favorite(id, favorite) {
            godot_error!("forma: favourite {id}: {e}");
            return false;
        }
        if let Err(e) = core.library.write_back_to_gamelist(&core.paths, id) {
            godot_warn!("forma: gamelist write-back: {e}");
        }
        true
    }

    /// A game's saves: `{ battery, states, latest }`.
    #[func]
    fn saves(&self, id: i64) -> Variant {
        let Some(core) = &self.core else {
            return Variant::nil();
        };
        let saves = core.library.game(id).map(|game| {
            game.map(|g| {
                forma_core::saves::of(&core.paths.userdata.join("saves"), &g.system, &g.path)
            })
            .unwrap_or_default()
        });
        serialised("saves", saves)
    }

    /// A game picked at random, from `system` when not empty; -1 when there is none.
    #[func]
    fn random_game(&self, system: GString) -> i64 {
        let Some(core) = &self.core else {
            return -1;
        };
        let system = system.to_string();
        let system = (!system.is_empty()).then_some(system.as_str());
        core.library
            .random_games(&[], 1, false, system)
            .ok()
            .and_then(|games| games.first().map(|g| g.id))
            .unwrap_or(-1)
    }

    /// Deletes a game's files from the box and takes it out of the list. Empty when done, or
    /// why it could not.
    #[func]
    fn delete_game(&mut self, id: i64) -> GString {
        let Some(core) = &mut self.core else {
            return GString::from("Forma has not started");
        };
        let target = match core.library.launch_target(id) {
            Ok(Some(target)) => target,
            Ok(None) => return GString::from("That game is not in the library"),
            Err(e) => return GString::from(e.to_string().as_str()),
        };
        let (game, system) = target;
        if let Err(e) = forma_core::delete::delete_game(&core.paths, &game, &system) {
            return GString::from(e.as_str());
        }
        if let Err(e) = core.library.mark_gone(id) {
            godot_warn!("forma: deleted game {id} stays listed until the next refresh: {e}");
        }
        GString::new()
    }

    /// The user's collections: `{ name, games }`.
    #[func]
    fn collections(&self) -> Variant {
        let Some(core) = &self.core else {
            return Variant::nil();
        };
        serialised("collections", core.library.collections())
    }

    /// The names of the collections `game_id` is in.
    #[func]
    fn collections_of(&self, game_id: i64) -> PackedStringArray {
        let Some(core) = &self.core else {
            return PackedStringArray::new();
        };
        core.library
            .collections_of(game_id)
            .unwrap_or_default()
            .iter()
            .map(|n| GString::from(n.as_str()))
            .collect()
    }

    /// Makes a collection; its name as kept (made safe for a file name). Empty, with the
    /// reason printed, when it could not. Collections are the admin's to change, as in the
    /// current Forma.
    #[func]
    fn create_collection(&mut self, name: GString) -> GString {
        let Some(core) = &mut self.core else {
            return GString::new();
        };
        if !is_admin(&core.library) {
            return GString::new();
        }
        match core
            .library
            .create_collection(&core.paths, &name.to_string())
        {
            Ok(name) => {
                core.views = load_views(&core.paths);
                GString::from(name.as_str())
            }
            Err(e) => {
                godot_error!("forma: new collection: {e}");
                GString::new()
            }
        }
    }

    /// Deletes a collection (its games stay in the library).
    #[func]
    fn delete_collection(&mut self, name: GString) -> bool {
        let Some(core) = &mut self.core else {
            return false;
        };
        if !is_admin(&core.library) {
            return false;
        }
        let done = core
            .library
            .delete_collection(&core.paths, &name.to_string());
        core.views = load_views(&core.paths);
        done.map_err(|e| godot_error!("forma: delete collection: {e}"))
            .is_ok()
    }

    /// Puts a game in a collection (`member`), or takes it out.
    #[func]
    fn set_in_collection(&mut self, name: GString, game_id: i64, member: bool) -> bool {
        let Some(core) = &mut self.core else {
            return false;
        };
        if !is_admin(&core.library) {
            return false;
        }
        core.library
            .set_in_collection(&core.paths, &name.to_string(), game_id, member)
            .map_err(|e| godot_error!("forma: collection {name}: {e}"))
            .is_ok()
    }

    /// `restart` or `shutdown` the console (only on Batocera). Empty when done, else why not.
    #[func]
    fn power(&self, action: GString) -> GString {
        let result =
            forma_core::host::Power::parse(&action.to_string()).and_then(forma_core::host::power);
        GString::from(
            result
                .err()
                .map(|e| e.to_string())
                .unwrap_or_default()
                .as_str(),
        )
    }

    /// The pads connected now, in player order: `[{ player, name, kind }]`, `kind` one of
    /// `xbox`, `playstation`, `nintendo`, `generic`.
    #[func]
    fn controllers(&self) -> Array<VarDictionary> {
        let mut out = Array::new();
        let Some(input) = self.core.as_ref().and_then(|c| c.input.as_ref()) else {
            return out;
        };
        for c in input.controllers() {
            let kind = serde_json::to_value(input::controller_kind(&c.guid, &c.name))
                .ok()
                .and_then(|v| v.as_str().map(str::to_owned))
                .unwrap_or_default();
            let mut pad = VarDictionary::new();
            pad.set("player", i64::try_from(c.index + 1).unwrap_or(0));
            pad.set("name", c.name.as_str());
            pad.set("kind", kind.as_str());
            out.push(&pad);
        }
        out
    }

    /// Bluetooth, through Batocera's own tool, on a thread: returns the task's number, and
    /// `task_done` brings its answer. `action`: `status` (`{ enabled, devices: [{ address, name,
    /// controller, connected }] }`), `enable`, `disable`, `pair` (looks for a minute, saying what
    /// it finds through `task_progress`; answers the devices it paired), and `connect`,
    /// `disconnect`, `forget` with an `address`. Off Batocera every answer is an `{ error }`.
    #[func]
    fn bluetooth(&mut self, action: GString, address: GString) -> i64 {
        let Some(core) = &self.core else { return -1 };
        let paths = core.paths.clone();
        let (action, address) = (action.to_string(), address.to_string());
        self.spawn_task(move |progress| {
            if !forma_core::host::on_batocera() {
                return answer::<()>(Err(forma_core::Error::Invalid(
                    "Bluetooth is only available on Batocera".into(),
                )));
            }
            let bt = forma_core::bluetooth::Bluetooth::new(
                Box::new(forma_core::host::SystemShell),
                &paths,
            );
            match action.as_str() {
                "status" => answer(bt.status()),
                "enable" | "disable" => answer(bt.set_enabled(action == "enable")),
                "pair" => answer(bt.pair(|line| progress(line))),
                "connect" => answer(bt.connect(&address)),
                "disconnect" => answer(bt.disconnect(&address)),
                "forget" => answer(bt.forget(&address)),
                other => answer::<()>(Err(forma_core::Error::Invalid(format!(
                    "no Bluetooth action `{other}`"
                )))),
            }
        })
    }

    /// Wi-Fi and Ethernet, as a task (see `bluetooth`). `action`: `status` (`{ ethernet: {
    /// connected, ipv4, nameservers, config }, wifi: { enabled, connected, ipv4, saved } }`,
    /// either nil when the box has none), `scan` (Wi-Fi networks in range: `[{ ssid, strength,
    /// security, connected, saved }]`, a few seconds), `join` with `{ ssid, passphrase }`
    /// (answers `connected`, or `saved` while a cable is in use; up to 30 s), `wifi` with
    /// `{ enabled }`, and `ethernet` with `{ config }` (`{ method: dhcp }` or `{ method: manual,
    /// address, netmask, gateway, nameservers }`). Off Batocera every answer is an `{ error }`.
    #[func]
    fn network(&mut self, action: GString, args: VarDictionary) -> i64 {
        let Some(core) = &self.core else { return -1 };
        let network = core.network.clone();
        let action = action.to_string();
        let args = from_variant(&args.to_variant());
        self.spawn_task(move |_| {
            let Some(network) = network else {
                return answer::<()>(Err(forma_core::Error::Invalid(
                    "Network settings are only available on Batocera".into(),
                )));
            };
            let text = |key: &str| args.get(key).and_then(|v| v.as_str()).map(str::to_owned);
            match action.as_str() {
                "status" => answer(network.status()),
                "scan" => answer(network.wifi_scan()),
                "join" => answer(network.wifi_join(
                    &text("ssid").unwrap_or_default(),
                    text("passphrase").as_deref(),
                )),
                "wifi" => answer(
                    network.wifi_set_enabled(
                        args.get("enabled")
                            .and_then(serde_json::Value::as_bool)
                            .unwrap_or(true),
                    ),
                ),
                "ethernet" => answer(
                    serde_json::from_value(args.get("config").cloned().unwrap_or_default())
                        .map_err(|e| forma_core::Error::Invalid(format!("ethernet: {e}")))
                        .and_then(|config| network.ethernet_configure(&config)),
                ),
                other => answer::<()>(Err(forma_core::Error::Invalid(format!(
                    "no network action `{other}`"
                )))),
            }
        })
    }

    /// Who plays here: `{ users: [{ id, name, admin, pin }], current }`, the admin first.
    #[func]
    fn users(&self) -> Variant {
        let Some(core) = &self.core else {
            return Variant::nil();
        };
        let users = core.library.users().and_then(|users| {
            Ok(serde_json::json!({ "users": users, "current": core.library.current_user()? }))
        });
        serialised("users", users)
    }

    /// Enters as user `id` (`pin` when they have one): their list, favourites, accounts and
    /// saves from now on. Empty when done, else why not.
    #[func]
    fn user_enter(&mut self, id: i64, pin: GString) -> GString {
        if self.playing.load(Ordering::SeqCst) {
            return GString::from("A game is running: quit it first");
        }
        let Some(core) = &mut self.core else {
            return GString::from("Forma has not started");
        };
        let pin = pin.to_string();
        let result = (|| -> Result<(), String> {
            let fail = |e: forma_core::Error| e.to_string();
            if !core
                .library
                .users()
                .map_err(fail)?
                .iter()
                .any(|u| u.id == id)
            {
                return Err(format!("No user {id}"));
            }
            if !core
                .library
                .pin_matches(id, Some(pin.as_str()).filter(|p| !p.is_empty()))
                .map_err(fail)?
            {
                return Err("Wrong PIN".into());
            }
            let from = core.library.current_user().map_err(fail)?.id;
            forma_core::users::switch(
                &mut core.library,
                core.batocera.as_ref(),
                core.saves.as_ref(),
                from,
                id,
            )
            .map_err(fail)
        })();
        // Another account's achievements: matched and their progress asked again.
        if result.is_ok() {
            self.identify(|i| i.account_changed());
        }
        GString::from(result.err().unwrap_or_default().as_str())
    }

    /// The admin's: `add` a user (`name`), `rename` one (`id`, `name`), `remove` one (`id`;
    /// their saves stay on disk), or `pin` (`name` is the PIN, 4 to 8 digits; empty takes it
    /// off). Empty when done, else why not.
    #[func]
    fn manage_user(&mut self, action: GString, id: i64, name: GString) -> GString {
        let Some(core) = &mut self.core else {
            return GString::from("Forma has not started");
        };
        let name = name.to_string();
        let library = &mut core.library;
        let result = match library.current_user() {
            Ok(user) if !user.admin => Err(forma_core::Error::Invalid(
                "Only the admin can do this".into(),
            )),
            Err(e) => Err(e),
            Ok(_) => match action.to_string().as_str() {
                "add" => library.add_user(&name).map(drop),
                "rename" => library.rename_user(id, &name).map(drop),
                "remove" => library.remove_user(id),
                "child" => library.set_child(id, true),
                "adult" => library.set_child(id, false),
                "pin" => library.set_pin(Some(name.as_str()).filter(|p| !p.is_empty())),
                other => Err(forma_core::Error::Invalid(format!(
                    "no user action `{other}`"
                ))),
            },
        };
        GString::from(
            result
                .err()
                .map(|e| e.to_string())
                .unwrap_or_default()
                .as_str(),
        )
    }

    /// Sets user `id`'s picture (one of Forma's own, by name; empty takes it off): the admin
    /// sets anyone's, every user their own. Empty when done, else why not.
    #[func]
    fn user_avatar(&mut self, id: i64, avatar: GString) -> GString {
        let Some(core) = &mut self.core else {
            return GString::from("Forma has not started");
        };
        let library = &mut core.library;
        let result = match library.current_user() {
            Ok(user) if !user.admin && user.id != id => Err(forma_core::Error::Invalid(
                "Only the admin can do this".into(),
            )),
            Err(e) => Err(e),
            Ok(_) => library.set_avatar(id, &avatar.to_string()),
        };
        GString::from(
            result
                .err()
                .map(|e| e.to_string())
                .unwrap_or_default()
                .as_str(),
        )
    }

    /// Takes a game off the user's own list (it stays in the library), or puts it back.
    #[func]
    fn set_listed(&mut self, game_id: i64, listed: bool) -> bool {
        let Some(core) = &mut self.core else {
            return false;
        };
        core.library
            .set_listed(game_id, listed)
            .map_err(|e| godot_error!("forma: list game {game_id}: {e}"))
            .is_ok()
    }

    /// The games of `system` the user took off their list, by name, as `games` gives them.
    #[func]
    fn unlisted(&self, system: GString) -> Variant {
        let Some(core) = &self.core else {
            return Variant::nil();
        };
        serialised("unlisted", core.library.unlisted_games(&system.to_string()))
    }

    /// Every add-on installed (the core's `AddonInfo`s, by id: themes among them, by their
    /// `category`), with updates the catalogue fetched last offers. The admin's only: anyone
    /// else gets `[]`.
    #[func]
    fn addons(&mut self) -> Variant {
        let Some(core) = &self.core else {
            return Variant::nil();
        };
        if !is_admin(&core.library) {
            return to_variant(&serde_json::json!([]));
        }
        let cached = forma_core::themes::catalogue::cached_catalogue(
            &forma_core::net::Cache::new(core.paths.cache_dir().join("http")),
            &catalogue_url(&core.library),
        );
        serialised(
            "addons",
            forma_core::addons::service::list(&core.paths, &core.library, cached.as_ref()),
        )
    }

    /// The themes installed and usable, for anyone: `[{ id, name, version, author,
    /// description, pack, enabled }]`; the UI mounts each pack.
    #[func]
    fn theme_addons(&mut self) -> Variant {
        let Some(core) = &self.core else {
            return Variant::nil();
        };
        let off = forma_core::addons::service::disabled(&core.library).unwrap_or_default();
        let themes: Vec<serde_json::Value> = forma_core::addons::discover(&core.paths)
            .into_iter()
            .filter_map(|a| {
                let pack = a.theme_pack()?;
                let m = a.manifest.as_ref()?;
                Some(serde_json::json!({
                    "id": a.id, "name": m.name, "version": m.version, "author": m.author,
                    "description": m.description, "pack": pack.to_string_lossy(),
                    "enabled": !off.contains(&a.id),
                }))
            })
            .collect();
        to_variant(&serde_json::Value::Array(themes))
    }

    /// Changes an add-on, the admin's only: `action` `enable` with `{ id, on }`, `setting` with
    /// `{ id, key, value }` (no value clears it). Answers `""` or why not.
    #[func]
    fn addon_change(&mut self, action: GString, args: VarDictionary) -> GString {
        let Some(core) = &mut self.core else {
            return GString::new();
        };
        if !is_admin(&core.library) {
            return "Only the admin can change add-ons".into();
        }
        let args = from_variant(&args.to_variant());
        let text = |key: &str| args.get(key).and_then(|v| v.as_str()).map(str::to_owned);
        let id = text("id").unwrap_or_default();
        let done = match action.to_string().as_str() {
            "enable" => forma_core::addons::service::set_enabled(
                &core.scraper,
                &core.paths,
                &mut core.library,
                &id,
                args.get("on")
                    .and_then(serde_json::Value::as_bool)
                    .unwrap_or(true),
            ),
            "setting" => forma_core::addons::service::set_setting(
                &core.scraper,
                &core.paths,
                &mut core.library,
                &id,
                &text("key").unwrap_or_default(),
                text("value").as_deref(),
            ),
            other => Err(forma_core::Error::Invalid(format!(
                "no add-on change `{other}`"
            ))),
        };
        GString::from(&done.err().map(|e| e.to_string()).unwrap_or_default())
    }

    /// The add-ons in the catalogue, as a task: `{ addons: [the core's CatalogueAddon], stale,
    /// skipped }`, or `{ error }`. From the cache while it is young; offline, the last one
    /// fetched (`stale`). The admin's only.
    #[func]
    fn addon_catalogue(&mut self) -> i64 {
        let Some(core) = &self.core else { return -1 };
        let admin = is_admin(&core.library);
        let (paths, url) = (core.paths.clone(), catalogue_url(&core.library));
        self.spawn_task(move |_| {
            if !admin {
                return serde_json::json!({ "error": "Only the admin can install add-ons" });
            }
            let http = forma_core::net::UreqHttp::default();
            let cache = forma_core::net::Cache::new(paths.cache_dir().join("http"));
            answer(
                forma_core::themes::catalogue::fetch_catalogue(&http, &cache, &url).map(|f| {
                    let mut out = serde_json::to_value(forma_core::addons::service::catalogue(
                        &f.data, &paths,
                    ))
                    .unwrap_or_default();
                    out["stale"] = f.stale.into();
                    out["skipped"] = serde_json::to_value(&f.data.skipped).unwrap_or_default();
                    out
                }),
            )
        })
    }

    /// Installs or updates an add-on, as a task: `source` is the catalogue's id, or an
    /// `https://` link to a package nobody checked (`link` true). Answers the add-on's
    /// `AddonInfo`, or `{ error }`. The admin's only.
    #[func]
    fn addon_install(&mut self, source: GString, link: bool) -> i64 {
        let Some(core) = &self.core else { return -1 };
        let admin = is_admin(&core.library);
        let (service, paths, url) = (
            core.scraper.clone(),
            core.paths.clone(),
            catalogue_url(&core.library),
        );
        let source = source.to_string();
        self.spawn_task(move |_| {
            if !admin {
                return serde_json::json!({ "error": "Only the admin can install add-ons" });
            }
            let http = forma_core::net::UreqHttp::default();
            answer(Library::open(&paths.database()).and_then(|library| {
                if link {
                    return forma_core::addons::service::install_from_link(
                        &service, &http, &paths, &library, &source,
                    );
                }
                let cache = forma_core::net::Cache::new(paths.cache_dir().join("http"));
                let fetched = forma_core::themes::catalogue::fetch_catalogue(&http, &cache, &url)?;
                forma_core::addons::service::install(
                    &service,
                    &http,
                    &paths,
                    &library,
                    &fetched.data,
                    &source,
                    url == forma_core::themes::catalogue::DEFAULT_CATALOGUE_URL,
                )
            }))
        })
    }

    /// Removes an add-on (its system part's remove script first), as a task: `{}` or
    /// `{ error }`. The admin's only.
    #[func]
    fn addon_remove(&mut self, id: GString) -> i64 {
        let Some(core) = &self.core else { return -1 };
        let admin = is_admin(&core.library);
        let (service, paths, id) = (core.scraper.clone(), core.paths.clone(), id.to_string());
        self.spawn_task(move |_| {
            if !admin {
                return serde_json::json!({ "error": "Only the admin can remove add-ons" });
            }
            answer(forma_core::addons::service::remove(&service, &paths, &id).map(|()| {}))
        })
    }

    /// A tool add-on's page (`path`, [] for its first), as a task: `{ title, rows }` (see
    /// `docs/addons.md`), or `{ error }`. With `action` given, runs that action instead
    /// (`input`: what the user typed, or the step of an adjust) and answers `{ notify, open,
    /// back }`. The admin's only.
    #[func]
    fn addon_page(
        &mut self,
        id: GString,
        path: PackedStringArray,
        action: GString,
        input: Variant,
    ) -> i64 {
        let Some(core) = &self.core else { return -1 };
        let admin = is_admin(&core.library);
        let (service, paths, id) = (core.scraper.clone(), core.paths.clone(), id.to_string());
        let path: Vec<String> = path.as_slice().iter().map(ToString::to_string).collect();
        let action = action.to_string();
        let input = from_variant(&input);
        self.spawn_task(move |_| {
            if !admin {
                return serde_json::json!({ "error": "Only the admin can open add-ons" });
            }
            let library = || Library::open(&paths.database()).map(Box::new);
            answer(if action.is_empty() {
                forma_core::addons::service::page(&service, &paths, library, &id, &path)
            } else {
                forma_core::addons::service::action(&service, &paths, library, &id, &action, input)
            })
        })
    }

    /// The music, as a task (see `bluetooth`). `action`: `status` (`{ state: playing|paused|
    /// stopped, source: { id, name, kind }, title, artist, album, position, duration, track,
    /// tracks, volume, shuffle }`), `sources` (`[{ id, name, kind: folder|playlist|radio,
    /// tracks }]`), `play` with `{ source, shuffle }` (remembered for the next start), `toggle`,
    /// `next`, `previous`, `stop` (forgotten: nothing plays at the next start), `volume` with
    /// `{ volume }` (remembered), `add_radio` with `{ name, url }`, `remove_radio` with
    /// `{ url }`, and `menu` with `{ on }`: Batocera's menu music turned on (the source last
    /// chosen, else the first with songs) or off; `{ on }` left out, as batocera.conf's
    /// `audio.bgmusic` says (at start). Answers the status, or `{ error }`.
    #[func]
    fn music(&mut self, action: GString, args: VarDictionary) -> i64 {
        let Some(core) = &self.core else { return -1 };
        let (music, paths) = (core.music.clone(), core.paths.clone());
        let scraper = core.scraper.clone();
        let action = action.to_string();
        let args = from_variant(&args.to_variant());
        self.spawn_task(move |_| {
            use forma_core::music;
            let text = |key: &str| args.get(key).and_then(|v| v.as_str()).unwrap_or_default();
            let library = || Library::open(&paths.database());
            match action.as_str() {
                "status" => answer(music.status()),
                "sources" => {
                    // The music add-ons' stations, when they may have changed.
                    if let Some(radios) =
                        forma_core::addons::service::stations(&scraper, &paths, || {
                            library().map(Box::new)
                        })
                    {
                        music.library().set_addon_radios(radios);
                    }
                    answer::<Vec<music::Source>>(Ok(music.library().sources()))
                }
                "play" => {
                    let shuffle = args.get("shuffle").and_then(serde_json::Value::as_bool);
                    answer(
                        music
                            .play(text("source"), shuffle.unwrap_or(false))
                            .and_then(|s| {
                                music::remember(
                                    &mut library()?,
                                    Some(text("source")),
                                    shuffle.unwrap_or(false),
                                )?;
                                Ok(s)
                            }),
                    )
                }
                "toggle" => answer(music.toggle()),
                "next" => answer(music.next()),
                "previous" => answer(music.previous()),
                "stop" => answer(music.stop().and_then(|s| {
                    music::remember(&mut library()?, None, false)?;
                    Ok(s)
                })),
                "volume" => {
                    let volume = args
                        .get("volume")
                        .and_then(serde_json::Value::as_u64)
                        .map_or(music::DEFAULT_VOLUME, |v| v.min(100) as u8);
                    answer(music.set_volume(volume).and_then(|s| {
                        library()?
                            .set_setting(music::VOLUME_SETTING, Some(&s.volume.to_string()))?;
                        Ok(s)
                    }))
                }
                "add_radio" => answer(
                    music
                        .library()
                        .add_radio(text("name"), text("url"))
                        .and_then(|()| music.status()),
                ),
                "remove_radio" => answer(
                    music
                        .library()
                        .remove_radio(text("url"))
                        .and_then(|()| music.status()),
                ),
                "menu" => {
                    let on = args
                        .get("on")
                        .and_then(serde_json::Value::as_bool)
                        .unwrap_or_else(|| {
                            forma_core::host::on_batocera()
                                && forma_core::net::batocera_conf(&paths.batocera_conf())
                                    .get("audio.bgmusic")
                                    .is_some_and(|v| v == "1")
                        });
                    if !on {
                        return answer(music.stop());
                    }
                    if music.status().is_ok_and(|s| s.source.is_some()) {
                        return answer(music.status());
                    }
                    let sources = music.library().sources();
                    match library().map(|lib| music::menu_source(&lib, &sources)) {
                        Ok(Some((id, shuffle))) => answer(music.play(&id, shuffle)),
                        Ok(None) => answer(music.status()),
                        Err(e) => answer::<()>(Err(e)),
                    }
                }
                other => answer::<()>(Err(forma_core::Error::Invalid(format!(
                    "no music action `{other}`"
                )))),
            }
        })
    }

    /// Plays game `game_id`'s video under Forma's window, in `area` (fractions of the screen;
    /// an empty one is the whole screen, the video stretched to it whole), as a task: answers
    /// `{ playing, sound, duration }` (seconds, one time through; null when not known) once
    /// its first picture is up (`playing` false: the game has none, it could not play, or another play or
    /// a stop came first). Heard unless `muted` or Forma's `video.sound` is off; the music goes
    /// down while it is heard. The window must let it through where it shows.
    #[func]
    fn video_play(&mut self, game_id: i64, area: Rect2, muted: bool) -> i64 {
        let Some(core) = &self.core else { return -1 };
        let sound = !muted
            && core
                .library
                .setting_text(forma_core::music::VIDEO_SOUND_SETTING)
                .ok()
                .flatten()
                .is_none_or(|v| v != "false");
        let file = core
            .library
            .game(game_id)
            .ok()
            .flatten()
            .and_then(|g| g.media.get("video").cloned())
            .map(PathBuf::from)
            .filter(|f| f.is_file());
        let (video, music) = (core.video.clone(), core.music.clone());
        let area = (area.size.x > 0.0 && area.size.y > 0.0).then(|| forma_core::video::Area {
            left: f64::from(area.position.x),
            top: f64::from(area.position.y),
            width: f64::from(area.size.x),
            height: f64::from(area.size.y),
        });
        // Taken here, not in the task: tasks may run in another order than they were asked for.
        let turn = video.turn();
        self.spawn_task(move |_| {
            let Some(file) = file else {
                return serde_json::json!({ "playing": false, "sound": sound });
            };
            music.duck(sound);
            let playing = video.play_at(turn, &file, sound, area).unwrap_or_else(|e| {
                eprintln!("forma: video: {e}");
                false
            });
            if !playing && !video.playing() {
                music.duck(false);
            }
            let duration = playing.then(|| video.duration()).flatten();
            serde_json::json!({ "playing": playing, "sound": sound, "duration": duration })
        })
    }

    /// The user pressed something: background work (identifying games, LaunchBox's data)
    /// waits a few seconds, so moving through the library has the box to itself.
    #[func]
    fn touched(&self) {
        self.touched.now();
    }

    /// Stops the game's video, as a task; the music comes back.
    #[func]
    fn video_stop(&mut self) -> i64 {
        let Some(core) = &self.core else { return -1 };
        let (video, music) = (core.video.clone(), core.music.clone());
        let turn = video.turn();
        self.spawn_task(move |_| {
            let stopped = video.stop_at(turn);
            // Not when a newer video already plays: it keeps the music down.
            if !video.playing() {
                music.duck(false);
            }
            answer(stopped)
        })
    }

    /// The game and every other that may be the same game, as a task: its versions (other
    /// files of one game) and its siblings (one game under other names, by LaunchBox's data
    /// noted when they were scraped). Answers their ids, the game's first; just its own when
    /// there is none.
    #[func]
    fn same_game(&mut self, game_id: i64) -> i64 {
        let Some(core) = &self.core else { return -1 };
        let paths = core.paths.clone();
        let system = core.library.game(game_id).ok().flatten().map(|g| g.system);
        self.spawn_task(move |_| {
            let mut ids = vec![game_id];
            let Some(system) = system else {
                return serde_json::json!(ids);
            };
            let library = match Library::open(&paths.database()) {
                Ok(library) => library,
                Err(e) => return serde_json::json!({ "error": e.to_string() }),
            };
            let mut groups: Vec<Vec<i64>> = library
                .versions(&system)
                .unwrap_or_default()
                .into_iter()
                .map(|g| g.games.into_iter().map(|v| v.id).collect())
                .collect();
            if let Ok(Some(found)) =
                forma_core::scraper::duplicates::duplicates(&paths, &library, &system)
            {
                groups.extend(
                    found
                        .into_iter()
                        .map(|g| g.games.into_iter().map(|f| f.id).collect()),
                );
            }
            for group in groups.into_iter().filter(|g| g.contains(&game_id)) {
                for id in group {
                    if !ids.contains(&id) {
                        ids.push(id);
                    }
                }
            }
            serde_json::json!(ids)
        })
    }

    /// Changes one of a game's details by hand (`name`, `description`, `developer`,
    /// `publisher`, `genre`, `players`, `releaseDate`, `rating` 0–1), as a task: written to its
    /// gamelist, and the system read again. An empty value clears it. The admin's only.
    /// Answers `{}` or `{ error }`.
    #[func]
    fn edit_game(&mut self, game_id: i64, field: GString, value: GString) -> i64 {
        let Some(core) = &self.core else { return -1 };
        let admin = core.library.current_user().is_ok_and(|u| u.admin);
        let target = core.library.launch_target(game_id);
        let paths = core.paths.clone();
        let fields = std::collections::BTreeMap::from([(field.to_string(), value.to_string())]);
        self.spawn_task(move |_| {
            if !admin {
                return serde_json::json!({ "error": "Only the admin can change a game" });
            }
            let (game, system) = match target {
                Ok(Some(found)) => found,
                Ok(None) => return serde_json::json!({ "error": "This game is gone" }),
                Err(e) => return serde_json::json!({ "error": e.to_string() }),
            };
            if let Err(e) = forma_core::scraper::pick::edit(&paths, &game, &system, &fields) {
                return serde_json::json!({ "error": e });
            }
            match Library::open(&paths.database()).and_then(|mut library| {
                library.refresh_systems(&paths, std::slice::from_ref(&system.name))
            }) {
                Ok(_) => serde_json::json!({}),
                Err(e) => serde_json::json!({ "error": e.to_string() }),
            }
        })
    }

    /// The document `kind` (`magazine` or `manual`) and `id` name.
    fn document(&self, kind: &str, id: &str) -> forma_core::Result<Document> {
        let missing = || forma_core::Error::Invalid(format!("no {kind} `{id}`"));
        match kind {
            "magazine" => Ok(Document::Magazine(id.to_owned())),
            "manual" => {
                let core = self.core.as_ref().ok_or_else(missing)?;
                let game_id: i64 = id.parse().map_err(|_| missing())?;
                core.library
                    .game(game_id)?
                    .and_then(|g| g.media.get("manual").map(PathBuf::from))
                    .ok_or_else(missing)
                    .map(Document::File)
            }
            _ => Err(missing()),
        }
    }

    /// The magazines in `<userdata>/magazines`: `{ id, title, folder, format, page }`, `page`
    /// where the user left it (from 0), when they opened it before.
    #[func]
    fn magazines(&self) -> Variant {
        let Some(core) = &self.core else {
            return Variant::nil();
        };
        let at = reading(&core.library);
        let list: Vec<serde_json::Value> = forma_core::magazines::scan(&core.paths)
            .into_iter()
            .map(|m| {
                let mut value = serde_json::to_value(&m).unwrap_or_default();
                value["page"] = at.get(&m.id).copied().into();
                value
            })
            .collect();
        to_variant(&serde_json::Value::Array(list))
    }

    /// Remembers the page the user is on in a magazine, to open there next time.
    #[func]
    fn set_magazine_page(&mut self, id: GString, page: i64) {
        let Some(core) = &mut self.core else { return };
        let mut at = reading(&core.library);
        at.insert(id.to_string(), usize::try_from(page.max(0)).unwrap_or(0));
        // Gone magazines drop out, so the setting does not grow forever.
        let known: std::collections::HashSet<String> = forma_core::magazines::scan(&core.paths)
            .into_iter()
            .map(|m| m.id)
            .collect();
        at.retain(|id, _| known.contains(id));
        let value = serde_json::to_string(&at).unwrap_or_else(|_| "{}".into());
        if let Err(e) = core.library.set_setting(READING_SETTING, Some(&value)) {
            godot_error!("forma: magazine page: {e}");
        }
    }

    /// How many pages a document has, as a task: `kind` `magazine` (`id` its id) or `manual`
    /// (`id` the game's). Answers the count, or `{ error }`. A big archive takes a moment the
    /// first time.
    #[func]
    fn document_pages(&mut self, kind: GString, id: GString) -> i64 {
        let Some(core) = &self.core else { return -1 };
        let document = self.document(&kind.to_string(), &id.to_string());
        let pages = core.pages.clone();
        self.spawn_task(move |_| {
            answer(document.and_then(|d| match d {
                Document::Magazine(id) => pages.page_count(&id),
                Document::File(file) => pages.file_page_count(&file),
            }))
        })
    }

    /// One page of a document (see `document_pages`), from 0, made into a picture about `width`
    /// pixels wide, as a task: answers its file, or `{ error }`.
    #[func]
    fn document_page(&mut self, kind: GString, id: GString, index: i64, width: i64) -> i64 {
        let Some(core) = &self.core else { return -1 };
        let document = self.document(&kind.to_string(), &id.to_string());
        let pages = core.pages.clone();
        let index = usize::try_from(index.max(0)).unwrap_or(0);
        let width = u32::try_from(width.clamp(200, 2560)).unwrap_or(1280);
        self.spawn_task(move |_| {
            answer(document.and_then(|d| match d {
                Document::Magazine(id) => pages.page(&id, index, width),
                Document::File(file) => pages.file_page(&file, index, width),
            }))
        })
    }

    /// Turns a game's picture of `kind` half round (a spine scanned upside down), as a task.
    /// The admin's only. Answers `{}` or `{ error }`.
    #[func]
    fn turn_media(&mut self, game_id: i64, kind: GString) -> i64 {
        let Some(core) = &self.core else { return -1 };
        let admin = core.library.current_user().is_ok_and(|u| u.admin);
        let target = core.library.launch_target(game_id);
        let kind: Option<forma_core::scraper::MediaKind> =
            serde_json::from_value(serde_json::json!(kind.to_string())).ok();
        self.spawn_task(move |_| {
            if !admin {
                return serde_json::json!({ "error": "Only the admin can change a game" });
            }
            let Some(kind) = kind else {
                return serde_json::json!({ "error": "No such picture" });
            };
            match target {
                Ok(Some((game, system))) => {
                    match forma_core::scraper::pick::turn_media(&game, &system, kind) {
                        Ok(()) => serde_json::json!({}),
                        Err(e) => serde_json::json!({ "error": e }),
                    }
                }
                Ok(None) => serde_json::json!({ "error": "This game is gone" }),
                Err(e) => serde_json::json!({ "error": e.to_string() }),
            }
        })
    }

    /// Takes a game's picture of `kind` off it and deletes its file (unless another game of
    /// the system shows it too), then reads the system again; as a task. The admin's only.
    /// Answers `{ problems: [...] }` or `{ error }`.
    #[func]
    fn remove_media(&mut self, game_id: i64, kind: GString) -> i64 {
        let Some(core) = &self.core else { return -1 };
        let admin = core.library.current_user().is_ok_and(|u| u.admin);
        let target = core.library.launch_target(game_id);
        let paths = core.paths.clone();
        let kind: Option<forma_core::scraper::MediaKind> =
            serde_json::from_value(serde_json::json!(kind.to_string())).ok();
        self.spawn_task(move |_| {
            if !admin {
                return serde_json::json!({ "error": "Only the admin can change a game" });
            }
            let Some(kind) = kind else {
                return serde_json::json!({ "error": "No such picture" });
            };
            let (game, system) = match target {
                Ok(Some(found)) => found,
                Ok(None) => return serde_json::json!({ "error": "This game is gone" }),
                Err(e) => return serde_json::json!({ "error": e.to_string() }),
            };
            let removed = Library::open(&paths.database()).and_then(|mut library| {
                // A file another game shows too stays.
                let shared = library
                    .games(&system.name)?
                    .into_iter()
                    .filter(|g| g.id != game_id)
                    .flat_map(|g| g.media.into_values())
                    .collect();
                let problems = forma_core::scraper::pick::remove_media(
                    &paths,
                    &game,
                    &system,
                    &[kind],
                    &shared,
                )?;
                library.refresh_systems(&paths, std::slice::from_ref(&system.name))?;
                Ok(problems)
            });
            match removed {
                Ok(problems) => serde_json::json!({ "problems": problems }),
                Err(e) => serde_json::json!({ "error": e.to_string() }),
            }
        })
    }

    /// The scraper, the admin's. `action`: `settings` (the core's `ScraperSettings`), `status`
    /// (`RunStatus`), `stop` (after the game it is on), `configure` with the fields to change
    /// (`sources`, `replace`, `skipScraped`, `ownRegion`, `regions`, `manuals`, `nameStyle`,
    /// `namePrefixes`), `credential` with `{ source, key, value }` (no value clears it).
    /// Answers the settings (or the status), or `{ error }`.
    #[func]
    fn scraper(&mut self, action: GString, args: VarDictionary) -> Variant {
        let Some(core) = &mut self.core else {
            return Variant::nil();
        };
        let args = from_variant(&args.to_variant());
        let service = core.scraper.clone();
        let paths = core.paths.clone();
        let library = &mut core.library;
        let admin = library.current_user().is_ok_and(|u| u.admin);
        let text = |key: &str| args.get(key).and_then(|v| v.as_str()).map(str::to_owned);
        let done: forma_core::Result<serde_json::Value> = (|| {
            if !admin {
                return Err(forma_core::Error::Invalid(
                    "Only the admin can scrape".into(),
                ));
            }
            let settings = |library: &Library| {
                service
                    .settings(&paths, library, None, None)
                    .map(|s| serde_json::to_value(s).unwrap_or_default())
            };
            match action.to_string().as_str() {
                "settings" => settings(library),
                "status" => Ok(serde_json::to_value(service.status()).unwrap_or_default()),
                "stop" => {
                    service.stop();
                    Ok(serde_json::to_value(service.status()).unwrap_or_default())
                }
                "configure" => {
                    let change = serde_json::from_value(args.clone())
                        .map_err(|e| forma_core::Error::Invalid(e.to_string()))?;
                    service.configure(&paths, library, change)?;
                    settings(library)
                }
                "credential" => {
                    service.set_credential(
                        &paths,
                        library,
                        &text("source").unwrap_or_default(),
                        &text("key").unwrap_or_default(),
                        text("value").as_deref(),
                    )?;
                    settings(library)
                }
                other => Err(forma_core::Error::Invalid(format!(
                    "no scraper action `{other}`"
                ))),
            }
        })();
        match done {
            Ok(value) => to_variant(&value),
            Err(e) => to_variant(&serde_json::json!({ "error": e.to_string() })),
        }
    }

    /// A scraper run over `scope` (`{ kind: game, id }`, `{ kind: system, name }`, `{ kind:
    /// systems, names }` or `{ kind: all }`), as a task: each progress message is the run's
    /// status as JSON; the answer its last status, or `{ error }` (one run at a time). The
    /// systems it wrote are read into the library again as it ends. The admin's only.
    /// Forma's heavy background work now, waiting or running: `[{ id, kind, title, running,
    /// done, total, current, ended }]`.
    #[func]
    fn jobs(&self) -> Variant {
        to_variant(&serde_json::to_value(self.jobs.list()).unwrap_or_default())
    }

    #[func]
    fn scrape(&mut self, scope: VarDictionary) -> i64 {
        let Some(core) = &self.core else { return -1 };
        let admin = core.library.current_user().is_ok_and(|u| u.admin);
        let scope: Result<forma_core::scraper::service::Scope, _> =
            serde_json::from_value(from_variant(&scope.to_variant()));
        let begun = match (admin, scope) {
            (false, _) => Err("Only the admin can scrape".to_owned()),
            (true, Err(e)) => Err(format!("what to scrape: {e}")),
            (true, Ok(scope)) => core
                .scraper
                .begin(&core.library, &scope)
                .map_err(|e| e.to_string()),
        };
        let (service, paths, jobs) = (core.scraper.clone(), core.paths.clone(), self.jobs.clone());
        self.spawn_task(move |say| {
            let ids = match begun {
                Ok((_, ids)) => ids,
                Err(e) => return serde_json::json!({ "error": e }),
            };
            use forma_core::scraper::service::RunStatus;
            use forma_core::tasks::{TaskKind, Tasks, Turn};
            /// A run is one of Forma's jobs, its card on screen saying how it goes. A run over
            /// systems takes turns with the others; one game's own, asked for and waited on,
            /// goes at once.
            struct Hooks<'a> {
                say: &'a dyn Fn(&str),
                paths: &'a forma_core::paths::Paths,
                jobs: &'a Tasks,
                job: Option<u64>,
                takes_turns: bool,
                turn: Option<Turn<'a>>,
                stopping: &'a std::sync::atomic::AtomicBool,
            }
            impl forma_core::scraper::service::RunHooks for Hooks<'_> {
                fn progress(&mut self, status: &RunStatus) {
                    (self.say)(&serde_json::to_string(status).unwrap_or_default());
                    if let (Some(job), Some(current)) = (self.job, &status.current) {
                        self.jobs.update(job, |t| {
                            t.done = status.done;
                            t.total = status.total;
                            t.current = Some(current.clone());
                        });
                    }
                }
                fn before_game(&mut self, _status: &RunStatus) {
                    if let Some(job) = self.job.filter(|_| self.takes_turns) {
                        match self.turn.as_mut() {
                            Some(turn) => turn.share(),
                            None => self.turn = self.jobs.turn_unless(job, self.stopping),
                        }
                    }
                }
                fn ended(&mut self, status: &RunStatus) {
                    self.turn = None;
                    if let Some(job) = self.job {
                        self.jobs.update(job, |t| {
                            t.done = status.done;
                            t.title = if status.stopped {
                                "Scraping stopped"
                            } else {
                                "Scraping done"
                            }
                            .to_owned();
                        });
                        self.jobs.end(job, Some(status.summary()));
                    }
                }
                fn refresh(&mut self, system: &str) {
                    let refreshed =
                        Library::open(&self.paths.database()).and_then(|mut library| {
                            library.refresh_systems(self.paths, &[system.to_owned()])
                        });
                    if let Err(e) = refreshed {
                        eprintln!("forma: {system} not read again: {e}");
                    }
                }
            }
            let http = forma_core::net::UreqHttp::default();
            let status = service.status();
            let job = jobs.add(
                TaskKind::Scrape,
                format!("Scraping {}", status.scope.as_deref().unwrap_or_default()).trim_end(),
            );
            // One game's goes at once, without a turn: its card says it runs, not waits.
            if status.single {
                jobs.update(job, |t| t.running = true);
            }
            let job = Some(job);
            service.run(
                &http,
                &paths,
                || Library::open(&paths.database()).map(Box::new),
                None,
                &ids,
                &mut Hooks {
                    say,
                    paths: &paths,
                    jobs: &jobs,
                    job,
                    takes_turns: !status.single,
                    turn: None,
                    stopping: service.stopping(),
                },
            );
            serde_json::to_value(service.status()).unwrap_or_default()
        })
    }

    /// What every source that is on and set up offers for one game, to pick from by hand, as
    /// a task: the core's `Offers`, or `{ error }`. The admin's only.
    #[func]
    fn scraper_offers(&mut self, game_id: i64) -> i64 {
        let Some(core) = &self.core else { return -1 };
        let admin = core.library.current_user().is_ok_and(|u| u.admin);
        let (service, paths) = (core.scraper.clone(), core.paths.clone());
        self.spawn_task(move |_| {
            if !admin {
                return serde_json::json!({ "error": "Only the admin can scrape" });
            }
            let http = forma_core::net::UreqHttp::default();
            let offers = Library::open(&paths.database())
                .and_then(|library| service.offers(&http, &paths, &library, None, game_id));
            match offers {
                Ok(offers) => serde_json::to_value(offers).unwrap_or_default(),
                Err(e) => serde_json::json!({ "error": e.to_string() }),
            }
        })
    }

    /// A small picture of one of the offers, as a task: `{ preview }`, a JPEG data URL, or
    /// empty when it is not a picture or cannot be fetched.
    #[func]
    fn scraper_preview(&mut self, offer: i64) -> i64 {
        let Some(core) = &self.core else { return -1 };
        let service = core.scraper.clone();
        self.spawn_task(move |_| {
            let http = forma_core::net::UreqHttp::default();
            let preview = usize::try_from(offer)
                .ok()
                .and_then(|offer| service.preview(&http, offer));
            serde_json::json!({ "preview": preview.unwrap_or_default() })
        })
    }

    /// Writes what was picked from the offers for a game (`text`: field to value; `media`: the
    /// offers' ids), then reads its system again; as a task. Answers `{ problems }` (what could
    /// not be saved) or `{ error }`. The admin's only.
    #[func]
    fn scraper_apply(&mut self, game_id: i64, text: VarDictionary, media: VarArray) -> i64 {
        let Some(core) = &self.core else { return -1 };
        let admin = core.library.current_user().is_ok_and(|u| u.admin);
        let (service, paths) = (core.scraper.clone(), core.paths.clone());
        let text: std::collections::BTreeMap<String, String> =
            serde_json::from_value(from_variant(&text.to_variant())).unwrap_or_default();
        let media: Vec<usize> =
            serde_json::from_value(from_variant(&media.to_variant())).unwrap_or_default();
        self.spawn_task(move |_| {
            if !admin {
                return serde_json::json!({ "error": "Only the admin can scrape" });
            }
            let http = forma_core::net::UreqHttp::default();
            let applied = service.apply(
                &http,
                &paths,
                || Library::open(&paths.database()).map(Box::new),
                game_id,
                &text,
                &media,
                |system| {
                    let refreshed = Library::open(&paths.database()).and_then(|mut library| {
                        library.refresh_systems(&paths, &[system.to_owned()])
                    });
                    if let Err(e) = refreshed {
                        eprintln!("forma: {system} not read again: {e}");
                    }
                },
            );
            match applied {
                Ok(problems) => serde_json::json!({ "problems": problems }),
                Err(e) => serde_json::json!({ "error": e.to_string() }),
            }
        })
    }

    /// A game's achievements as last stored, without asking RetroAchievements: `{ achievements,
    /// earned }`, or nil when the game is not matched or nobody is signed in.
    #[func]
    fn ra_progress(&mut self, game_id: i64) -> Variant {
        let Some(core) = &self.core else {
            return Variant::nil();
        };
        let Ok(account) = forma_core::net::achievements::account(&core.library, &core.paths) else {
            return Variant::nil();
        };
        match core.library.ra_progress(&account.username, game_id) {
            Ok(Some(progress)) => to_variant(&serde_json::to_value(progress).unwrap_or_default()),
            _ => Variant::nil(),
        }
    }

    /// RetroAchievements, as a task. `action`: `game` with `{ id }` (Forma's game: its
    /// achievements and the user's progress, as stored when anything is), `user` (the profile and
    /// recently played), `session` with `{ id, since }` (what a play session that started at
    /// `since`, Unix seconds, earned: asked 3 s after it ends and again 20 s later; `{}` when
    /// nothing, offline or without the web API key), `picture` with `{ path }` (a badge or icon's
    /// file, fetched once and kept). Pictures come as paths such as `Badge/1.png`. Answers that,
    /// or `{ error }`.
    #[func]
    fn ra(&mut self, action: GString, args: VarDictionary) -> i64 {
        let Some(core) = &self.core else { return -1 };
        use forma_core::net::achievements;
        let args = from_variant(&args.to_variant());
        let number = |key: &str| {
            args.get(key)
                .and_then(serde_json::Value::as_i64)
                .unwrap_or(-1)
        };
        let game = core.library.game(number("id")).ok().flatten();
        let account = achievements::account(&core.library, &core.paths);
        let paths = core.paths.clone();
        let action = action.to_string();
        let path = args
            .get("path")
            .and_then(|v| v.as_str())
            .unwrap_or_default()
            .to_owned();
        let since = number("since");
        let identifier = self.identifier.clone();
        self.spawn_task(move |_| {
            let http = forma_core::net::UreqHttp::default();
            let cache = forma_core::net::Cache::new(paths.cache_dir().join("http"));
            if action == "picture" {
                return answer(
                    achievements::media_file(&http, &paths.cache_dir().join("ra-media"), &path)
                        .map(|f| f.to_string_lossy().into_owned()),
                );
            }
            let account = match account {
                Ok(account) => account,
                Err(e) => return serde_json::json!({ "error": e.to_string() }),
            };
            let ra_game = game.as_ref().and_then(|g| g.ra_game_id);
            match action.as_str() {
                "user" => answer(achievements::user(&http, &cache, &account, "").map(|f| f.data)),
                "game" => match ra_game {
                    None => {
                        serde_json::json!({ "error": "RetroAchievements does not know this game" })
                    }
                    Some(ra) => answer(
                        achievements::game_stored_first(&http, &cache, &account, ra, "")
                            .map(|f| f.data),
                    ),
                },
                "session" => {
                    let (Some(ra), Some(game)) = (ra_game, &game) else {
                        return serde_json::json!({});
                    };
                    let started = std::time::UNIX_EPOCH
                        + std::time::Duration::from_secs(u64::try_from(since).unwrap_or(0));
                    // An unlock sent as the emulator closed can take a moment.
                    for wait in [3, 20] {
                        std::thread::sleep(std::time::Duration::from_secs(wait));
                        match achievements::session(
                            &http, &cache, &account, game.id, ra, "", started,
                        ) {
                            Ok(Some(session)) if !session.unlocked.is_empty() => {
                                // What lists show of the console's games is behind now.
                                if let Some(identifier) = identifier.get() {
                                    identifier.unlocked_in(game.system.clone());
                                }
                                return serde_json::to_value(session).unwrap_or_default();
                            }
                            Ok(_) => {}
                            Err(e) => return serde_json::json!({ "error": e.to_string() }),
                        }
                    }
                    serde_json::json!({})
                }
                other => {
                    serde_json::json!({ "error": format!("no RetroAchievements action `{other}`") })
                }
            }
        })
    }

    /// Batocera's own updates, as a task. `check`: `{ current, latest, channel, available }`
    /// from Batocera's update server. `install`: runs `batocera-upgrade` (gigabytes; it takes
    /// effect after a restart), saying `message` or `message N%` on the way; `{}` when done.
    /// The admin's only, on Batocera only, one at a time. Nothing ever starts one by itself.
    #[func]
    fn updates(&mut self, action: GString) -> i64 {
        let Some(core) = &self.core else { return -1 };
        let admin = core.library.current_user().is_ok_and(|u| u.admin);
        let conf = core.paths.batocera_conf();
        let action = action.to_string();
        self.spawn_task(move |say| {
            if !admin {
                return serde_json::json!({ "error": "Only the admin can update Batocera" });
            }
            if !forma_core::host::on_batocera() {
                return serde_json::json!({ "error": "Batocera updates are only on Batocera" });
            }
            let updates = forma_core::updates::Updates::new(conf);
            match action.as_str() {
                "check" => answer(updates.check(&forma_core::net::UreqHttp::default())),
                "install" => {
                    if UPDATING.swap(true, Ordering::SeqCst) {
                        return serde_json::json!({ "error": "An update is already running" });
                    }
                    let done = updates.install(|p| {
                        say(&match p.percent {
                            Some(n) => format!("{} {n}%", p.message),
                            None => p.message,
                        });
                    });
                    UPDATING.store(false, Ordering::SeqCst);
                    answer(done)
                }
                other => serde_json::json!({ "error": format!("no updates action `{other}`") }),
            }
        })
    }

    /// Batocera's content downloader (free games, ports, decorations, music), as a task.
    /// `list`: every package `{ name, description, group, system, systemName, version,
    /// downloadSize, installed, update, … }` (systemName: the system's full name, or null). `refresh`: reads the catalogue again. `install` `name`: says
    /// `download N%` then `install` on the way. `remove` `name`. `update`: every installed
    /// package with a newer version. `{}` when done. The admin's only, on Batocera only;
    /// a second operation while one runs is refused as busy.
    #[func]
    fn downloads(&mut self, action: GString, name: GString) -> i64 {
        let Some(core) = &self.core else { return -1 };
        let admin = core.library.current_user().is_ok_and(|u| u.admin);
        let (action, name) = (action.to_string(), name.to_string());
        let paths = core.paths.clone();
        self.spawn_task(move |say| {
            if !admin {
                return serde_json::json!({ "error": "Only the admin can download content" });
            }
            if !forma_core::host::on_batocera()
                && std::env::var_os("FORMA_BATOCERA_STORE").is_none()
            {
                return serde_json::json!({ "error": "Downloads are only on Batocera" });
            }
            let store = content_store();
            match action.as_str() {
                "list" => {
                    // Each system's name as Batocera gives it, games or not.
                    let names: std::collections::HashMap<String, String> = load_systems(&paths)
                        .map(|l| {
                            l.systems
                                .into_iter()
                                .map(|s| (s.name, s.fullname))
                                .collect()
                        })
                        .unwrap_or_default();
                    let mut packages = answer(store.list());
                    for p in packages.as_array_mut().into_iter().flatten() {
                        let system = p["system"].as_str().and_then(|s| names.get(s)).cloned();
                        p["systemName"] =
                            system.map_or(serde_json::Value::Null, serde_json::Value::String);
                    }
                    packages
                }
                "refresh" => answer(store.refresh().map(|()| serde_json::json!({}))),
                "install" => answer(
                    store
                        .install(&name, |p| say(&format!("{} {}%", p.stage, p.percent)))
                        .map(|()| serde_json::json!({})),
                ),
                "remove" => answer(store.remove(&name).map(|()| serde_json::json!({}))),
                "update" => answer(store.update().map(|()| serde_json::json!({}))),
                other => serde_json::json!({ "error": format!("no downloads action `{other}`") }),
            }
        })
    }

    /// Up to `limit` (at most 200) games in a random order, each with one of the `media` kinds;
    /// only favourites, or only `system`'s (when not empty). The screensaver's come from here.
    #[func]
    fn random_games(
        &self,
        media: PackedStringArray,
        limit: i64,
        favorites: bool,
        system: GString,
    ) -> Variant {
        let Some(core) = &self.core else {
            return Variant::nil();
        };
        let media: Vec<String> = media.as_slice().iter().map(ToString::to_string).collect();
        let kinds: Vec<&str> = media.iter().map(String::as_str).collect();
        let system = system.to_string();
        let limit = usize::try_from(limit.clamp(0, 200)).unwrap_or(0);
        match core.library.random_games(
            &kinds,
            limit,
            favorites,
            (!system.is_empty()).then_some(system.as_str()),
        ) {
            Ok(games) => to_variant(&serde_json::to_value(games).unwrap_or_default()),
            Err(e) => {
                godot_error!("forma: random games: {e}");
                Variant::nil()
            }
        }
    }

    /// The file to show for a game's art of `kind` (`image`, `thumbnail`, `marquee`…) at
    /// `width`: the resized copy when it is made, else the original (and the copy is made in
    /// the background). Empty when the game has none.
    #[func]
    fn art(&self, game_id: i64, kind: GString, width: i64) -> GString {
        let Some(core) = &self.core else {
            return GString::new();
        };
        let Ok(Some(source)) = core.library.media_file(game_id, &kind.to_string()) else {
            return GString::new();
        };
        let width = u32::try_from(width.clamp(1, 4096)).unwrap_or(480);
        let (file, _) = core.thumbnails.served(&PathBuf::from(source), width);
        GString::from(file.to_string_lossy().as_ref())
    }

    /// [`Self::art`] read off the main thread: a task's number, its answer (the file, "" when
    /// the game has none) in `task_done`. -1 when it cannot be asked (then call `art`).
    #[func]
    fn art_later(&mut self, game_id: i64, kind: GString, width: i64) -> i64 {
        let Some(core) = &self.core else { return -1 };
        let Some(reader) = &core.reader else {
            return -1;
        };
        let server = core.thumbnails.server();
        let kind = kind.to_string();
        let width = u32::try_from(width.clamp(1, 4096)).unwrap_or(480);
        self.last_task += 1;
        let id = self.last_task;
        let job: ReadJob = (
            id,
            Box::new(move |library: &Library| {
                let Ok(Some(source)) = library.media_file(game_id, &kind) else {
                    return serde_json::Value::String(String::new());
                };
                let (file, _) = server.served(&PathBuf::from(source), width);
                serde_json::Value::String(file.to_string_lossy().into_owned())
            }),
        );
        if reader.send(job).is_err() {
            return -1;
        }
        id
    }
}
