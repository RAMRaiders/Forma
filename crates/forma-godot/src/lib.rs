//! Forma's core as a Godot 4 extension.
//!
//! Godot draws; the core knows. `FormaCore` is a node the Godot project keeps as an autoload: it
//! opens the library the way the app does (read into memory first, then opened), and answers
//! what the UI asks for with plain Godot values, so scenes and themes never touch the core's
//! types. Everything here returns at once from the database or the thumbnail cache: nothing
//! waits on the network or on decoding art.

use std::path::PathBuf;
use std::time::Instant;

use forma_core::hierarchy::{Listing, Page, ViewCatalog, load_views};
use forma_core::thumbs::{self, Thumbnailer, Thumbs};
use forma_core::{Library, Paths};
use godot::prelude::*;

/// The extension's entry point, in a module of its own: registering needs one `unsafe impl`,
/// and this is the only place the crate allows unsafe code.
mod entry {
    #![allow(unsafe_code)]
    use godot::prelude::*;

    struct FormaExtension;

    #[gdextension]
    unsafe impl ExtensionLibrary for FormaExtension {}
}

/// What is open once `start` succeeded.
struct Core {
    library: Library,
    views: ViewCatalog,
    thumbnails: Thumbnailer,
}

/// Forma's core, for Godot. Call `start()` once (the loading screen does), then ask.
#[derive(GodotClass)]
#[class(base = Node, init)]
pub struct FormaCore {
    base: Base<Node>,
    core: Option<Core>,
}

#[godot_api]
impl FormaCore {
    /// Opens the library (reading it into memory first) and the thumbnail cache. On the first
    /// run, with nothing in the library yet, it imports the ROM folders once. False, with the
    /// reason printed, when it cannot.
    #[func]
    fn start(&mut self) -> bool {
        let since = Instant::now();
        let paths = Paths::from_env();
        let _ = forma_core::warm_library(&paths.database());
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
        self.core = Some(Core {
            library,
            views,
            thumbnails,
        });
        godot_print!("forma: core started in {} ms", since.elapsed().as_millis());
        true
    }

    /// The systems with games, in the user's order: `{ name, fullname, maker, year, games }`.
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
            d.set("games", s.game_count);
            out.push(&d);
        }
        out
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
}
