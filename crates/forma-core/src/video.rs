//! Games' videos, played by Forma rather than by the theme.
//!
//! Forma plays them in a second `mpv` (the Pi's hardware decoder, no frames through the UI),
//! under its window; the UI leaves a hole where the video shows. One video at a time: a new one replaces the last, and the window goes when it stops.

use std::path::{Path, PathBuf};
use std::sync::atomic::{AtomicU64, Ordering};
use std::sync::{Mutex, PoisonError};
use std::time::{Duration, Instant};

use serde_json::{Value, json};

use crate::error::Result;
use crate::music::Backend;

/// How long a video may take to show its first picture before it counts as not playing.
const FIRST_PICTURE: Duration = Duration::from_millis(2500);
const POLL: Duration = Duration::from_millis(40);
/// After mpv has its picture: the compositor puts its window up the frame after.
const WINDOW_SETTLE: Duration = Duration::from_millis(80);

/// A play's or a stop's place in the order they were asked for.
#[derive(Debug, Clone, Copy, Default, PartialEq, Eq, PartialOrd, Ord)]
pub struct Turn(u64);

#[derive(Default)]
struct State {
    /// The latest play or stop carried out: a play that is no longer it gives up.
    turn: Turn,
    playing: Option<PathBuf>,
    sound: bool,
}

/// Where on the screen a video shows, as fractions of it (0–1) from its top left. The picture
/// fills it, cut to its shape.
#[derive(Debug, Clone, Copy, PartialEq, serde::Deserialize)]
pub struct Area {
    pub left: f64,
    pub top: f64,
    pub width: f64,
    pub height: f64,
}

impl Area {
    /// mpv's margins round it: left, right, top, bottom; all in 0–1, never crossing.
    fn margins(self) -> [f64; 4] {
        let c = |v: f64| {
            if v.is_finite() {
                v.clamp(0.0, 1.0)
            } else {
                0.0
            }
        };
        let left = c(self.left);
        let top = c(self.top);
        let right = c(1.0 - left - c(self.width));
        let bottom = c(1.0 - top - c(self.height));
        [left, right, top, bottom]
    }
}

pub struct VideoPlayer {
    backend: Box<dyn Backend>,
    state: Mutex<State>,
    /// Plays and stops asked for so far.
    asked: AtomicU64,
}

impl VideoPlayer {
    pub fn new(backend: Box<dyn Backend>) -> Self {
        Self {
            backend,
            state: Mutex::new(State::default()),
            asked: AtomicU64::new(0),
        }
    }

    /// The next turn, for a play or a stop carried out later on another thread: taken when it
    /// is asked for, so that one overtaken by a newer one is dropped, whichever runs first.
    pub fn turn(&self) -> Turn {
        Turn(self.asked.fetch_add(1, Ordering::SeqCst) + 1)
    }

    fn state(&self) -> std::sync::MutexGuard<'_, State> {
        self.state.lock().unwrap_or_else(PoisonError::into_inner)
    }

    /// Plays `file` on a loop, heard or muted, full screen or in `area`, and returns once its
    /// first picture is up: `true`. `false` if it could not, or another play or a stop came
    /// meanwhile.
    pub fn play(&self, file: &Path, sound: bool, area: Option<Area>) -> Result<bool> {
        self.play_at(self.turn(), file, sound, area)
    }

    /// [`Self::play`] at a turn taken before: `false`, and nothing done, once a newer play or
    /// stop was carried out.
    pub fn play_at(
        &self,
        turn: Turn,
        file: &Path,
        sound: bool,
        area: Option<Area>,
    ) -> Result<bool> {
        // Held until mpv has the file: a stop meanwhile (a game starting) waits, then stops it.
        // Let go sooner, the stop could reach mpv before the file did, and the video play on
        // under the game.
        let mut state = self.state();
        if state.turn > turn {
            return Ok(false);
        }
        state.turn = turn;
        state.playing = Some(file.to_path_buf());
        state.sound = sound;
        self.backend.send(json!(["set_property", "mute", !sound]))?;
        // In an area (a theme's), the picture fills it, cut to its shape; on the whole screen
        // (the screensaver) it fills the screen whole, stretched to its shape: nothing is cut
        // and there are no bars.
        let in_area = area.is_some();
        self.backend
            .send(json!(["set_property", "keepaspect", in_area]))?;
        self.backend.send(json!([
            "set_property",
            "panscan",
            if in_area { 1.0 } else { 0.0 }
        ]))?;
        let [left, right, top, bottom] = area.map_or([0.0; 4], Area::margins);
        for (side, value) in [
            ("left", left),
            ("right", right),
            ("top", top),
            ("bottom", bottom),
        ] {
            self.backend.send(json!([
                "set_property",
                format!("video-margin-ratio-{side}"),
                value
            ]))?;
        }
        self.backend.send(json!(["loadfile", file, "replace"]))?;
        self.backend.send(json!(["set_property", "pause", false]))?;
        drop(state);
        let deadline = Instant::now() + FIRST_PICTURE;
        loop {
            if self.state().turn != turn {
                return Ok(false);
            }
            // Its window stays up between videos (see `crate::music::Mpv::video`): a frame
            // counted is this video's first picture shown.
            let shown = self
                .property("estimated-frame-number")
                .is_some_and(|n| n.is_number())
                && self.property("idle-active") != Some(Value::Bool(true));
            if shown {
                std::thread::sleep(WINDOW_SETTLE);
                return Ok(self.state().turn == turn);
            }
            if Instant::now() >= deadline {
                let _ = self.stop_at(turn);
                return Ok(false);
            }
            std::thread::sleep(POLL);
        }
    }

    /// Stops what plays; its window goes black. Nothing plays: nothing is started.
    pub fn stop(&self) -> Result<()> {
        self.stop_at(self.turn())
    }

    /// [`Self::stop`] at a turn taken before: nothing done once a newer play or stop was
    /// carried out.
    pub fn stop_at(&self, turn: Turn) -> Result<()> {
        let was = {
            let mut state = self.state();
            if state.turn > turn {
                return Ok(());
            }
            state.turn = turn;
            state.playing.take()
        };
        if was.is_some() && self.backend.running() {
            self.backend.send(json!(["stop"]))?;
        }
        Ok(())
    }

    /// Video sound was turned on or off: what plays follows.
    pub fn set_sound(&self, sound: bool) {
        let playing = {
            let mut state = self.state();
            state.sound = sound;
            state.playing.is_some()
        };
        if playing && self.backend.running() {
            let _ = self.backend.send(json!(["set_property", "mute", !sound]));
        }
    }

    /// How long what plays lasts, in seconds, once it shows (it loops: one time through).
    pub fn duration(&self) -> Option<f64> {
        self.property("duration")
            .and_then(|d| d.as_f64())
            .filter(|d| d.is_finite() && *d > 0.0)
    }

    /// A video plays, or is about to.
    pub fn playing(&self) -> bool {
        self.state().playing.is_some()
    }

    fn property(&self, name: &str) -> Option<Value> {
        self.backend.send(json!(["get_property", name])).ok()
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::collections::HashMap;
    use std::sync::atomic::{AtomicBool, Ordering};

    /// mpv as far as the player sees it: shows a picture once a file is loaded, unless `blind`.
    #[derive(Default)]
    struct Fake {
        sent: Mutex<Vec<Value>>,
        props: Mutex<HashMap<String, Value>>,
        running: AtomicBool,
        blind: bool,
        /// Slow to answer its first command, as a busy mpv.
        slow: bool,
    }

    impl Backend for &'static Fake {
        fn send(&self, command: Value) -> Result<Value> {
            if self.slow && !self.running.swap(true, Ordering::SeqCst) {
                std::thread::sleep(Duration::from_millis(150));
            }
            self.running.store(true, Ordering::SeqCst);
            let args = command.as_array().unwrap().clone();
            let mut props = self.props.lock().unwrap();
            match args[0].as_str().unwrap() {
                "get_property" => {
                    return Ok(props
                        .get(args[1].as_str().unwrap())
                        .cloned()
                        .unwrap_or(Value::Null));
                }
                "set_property" => {
                    props.insert(args[1].as_str().unwrap().to_owned(), args[2].clone());
                }
                "loadfile" => {
                    props.insert("idle-active".into(), json!(false));
                    if !self.blind {
                        props.insert("estimated-frame-number".into(), json!(1));
                    }
                }
                "stop" => {
                    props.insert("idle-active".into(), json!(true));
                    props.remove("estimated-frame-number");
                }
                _ => {}
            }
            drop(props);
            self.sent.lock().unwrap().push(command);
            Ok(Value::Null)
        }
        fn running(&self) -> bool {
            self.running.load(Ordering::SeqCst)
        }
    }

    fn player(blind: bool) -> (&'static Fake, VideoPlayer) {
        fake_player(Fake {
            blind,
            ..Fake::default()
        })
    }

    fn fake_player(fake: Fake) -> (&'static Fake, VideoPlayer) {
        let fake: &'static Fake = Box::leak(Box::new(fake));
        (fake, VideoPlayer::new(Box::new(fake)))
    }

    fn sent(fake: &Fake) -> Vec<String> {
        fake.sent
            .lock()
            .unwrap()
            .iter()
            .map(|c| c[0].as_str().unwrap().to_owned())
            .collect()
    }

    #[test]
    fn plays_heard_or_muted_once_its_picture_is_up_and_stops() {
        let (fake, player) = player(false);
        assert!(player.play(Path::new("/roms/a.mp4"), false, None).unwrap());
        assert!(player.playing());
        assert_eq!(fake.props.lock().unwrap()["mute"], json!(true));
        player.set_sound(true);
        assert_eq!(fake.props.lock().unwrap()["mute"], json!(false));
        player.stop().unwrap();
        assert!(!player.playing());
        assert_eq!(sent(fake).last().unwrap(), "stop");
    }

    #[test]
    fn plays_in_an_area_of_the_screen_then_full_screen_again() {
        let (fake, player) = player(false);
        let area = Area {
            left: 0.1,
            top: 0.2,
            width: 0.5,
            height: 0.4,
        };
        assert!(
            player
                .play(Path::new("/roms/a.mp4"), false, Some(area))
                .unwrap()
        );
        {
            let props = fake.props.lock().unwrap();
            let f = |k: &str| props[k].as_f64().unwrap();
            assert!((f("video-margin-ratio-left") - 0.1).abs() < 1e-9);
            assert!((f("video-margin-ratio-right") - 0.4).abs() < 1e-9);
            assert!((f("video-margin-ratio-top") - 0.2).abs() < 1e-9);
            assert!((f("video-margin-ratio-bottom") - 0.4).abs() < 1e-9);
        }
        assert!(player.play(Path::new("/roms/a.mp4"), false, None).unwrap());
        assert_eq!(
            fake.props.lock().unwrap()["video-margin-ratio-right"],
            json!(0.0)
        );
    }

    #[test]
    fn an_area_past_the_screen_is_kept_on_it() {
        let a = Area {
            left: -1.0,
            top: 0.5,
            width: 3.0,
            height: f64::NAN,
        };
        assert_eq!(a.margins(), [0.0, 0.0, 0.5, 0.5]);
    }

    #[test]
    fn a_video_that_never_shows_counts_as_not_playing() {
        let (fake, player) = player(true);
        assert!(
            !player
                .play(Path::new("/roms/broken.mp4"), true, None)
                .unwrap()
        );
        assert!(!player.playing());
        assert_eq!(sent(fake).last().unwrap(), "stop");
    }

    #[test]
    fn a_stop_while_a_video_is_starting_stops_it_once_mpv_has_it() {
        // A game launched while its video was on its way to mpv: the video must not play on.
        let (fake, player) = fake_player(Fake {
            slow: true,
            ..Fake::default()
        });
        std::thread::scope(|s| {
            let play = s.spawn(|| player.play(Path::new("/roms/a.mp4"), true, None).unwrap());
            std::thread::sleep(Duration::from_millis(40));
            player.stop().unwrap();
            assert!(!play.join().unwrap(), "the play gave up");
        });
        let sent = sent(fake);
        let load = sent.iter().position(|c| c == "loadfile").unwrap();
        let stop = sent.iter().rposition(|c| c == "stop").unwrap();
        assert!(load < stop, "stopped after mpv had the file: {sent:?}");
        assert!(!player.playing());
    }

    #[test]
    fn a_play_that_runs_after_the_stop_asked_for_later_does_not_play() {
        // The selection moved off a game at once: the stop's thread ran before the play's, and
        // the video played on with nothing left to stop it.
        let (fake, player) = player(false);
        let (play, stop) = (player.turn(), player.turn());
        player.stop_at(stop).unwrap();
        let shown = player.play_at(play, Path::new("/roms/a.mp4"), true, None);
        assert!(!shown.unwrap());
        assert!(!player.playing());
        assert!(sent(fake).is_empty());
    }

    #[test]
    fn a_stop_that_runs_after_the_play_asked_for_later_leaves_it_playing() {
        let (fake, player) = player(false);
        let (stop, play) = (player.turn(), player.turn());
        let shown = player.play_at(play, Path::new("/roms/b.mp4"), true, None);
        assert!(shown.unwrap());
        player.stop_at(stop).unwrap();
        assert!(player.playing());
        assert!(!sent(fake).contains(&"stop".to_owned()));
    }

    #[test]
    fn stopping_with_nothing_playing_starts_nothing() {
        let (fake, player) = player(false);
        player.stop().unwrap();
        player.set_sound(false);
        assert!(sent(fake).is_empty());
        assert!(!fake.running());
    }
}
