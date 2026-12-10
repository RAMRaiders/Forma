//! TV remotes over HDMI-CEC: the TV passes its remote's buttons to the box, and Linux makes
//! each CEC adapter a little keyboard (its remote-control device, driver `cec`). Its arrows
//! reach Forma as any keyboard's do, through the compositor; OK and Back do not (`KEY_OK` has no
//! key in the keyboard tables, `KEY_EXIT` only one Godot does not know). They are read here,
//! from the device itself, as Confirm and Back.
//!
//! One thread per device, blocked on its reads: nothing runs between presses. Not joined: a
//! read cannot be woken, so the thread ends with Forma.

use std::fs::File;
use std::io::Read;
use std::path::{Path, PathBuf};
use std::sync::atomic::{AtomicBool, Ordering};
use std::sync::{Arc, Mutex, PoisonError};

use super::{Action, Button, InputEvent};

/// The input devices of the CEC adapters: `/dev/input/eventN`, found through sysfs (`sys`,
/// `/sys` but in tests), where each one's remote-control parent names its driver.
pub(super) fn devices(sys: &Path) -> Vec<PathBuf> {
    let Ok(entries) = std::fs::read_dir(sys.join("class/input")) else {
        return Vec::new();
    };
    let mut found: Vec<PathBuf> = entries
        .flatten()
        .filter(|e| e.file_name().to_string_lossy().starts_with("event"))
        .filter(|e| {
            // eventN/device is the input device; its parent the remote control (rcN).
            std::fs::read_to_string(e.path().join("device/../uevent"))
                .is_ok_and(|u| u.lines().any(|l| l == "DRV_NAME=cec"))
        })
        .map(|e| Path::new("/dev/input").join(e.file_name()))
        .collect();
    found.sort();
    found
}

/// What a remote's key does, for those the compositor does not pass on.
pub(super) fn action(code: u16) -> Option<Action> {
    match code {
        KEY_ENTER | KEY_OK | KEY_SELECT => Some(Action::Confirm),
        KEY_EXIT | KEY_BACK => Some(Action::Back),
        _ => None,
    }
}

const EV_KEY: u16 = 1;
const KEY_ENTER: u16 = 28;
const KEY_BACK: u16 = 158;
const KEY_EXIT: u16 = 174;
const KEY_OK: u16 = 352;
const KEY_SELECT: u16 = 353;

/// One `struct input_event`: its time (two longs), type, code, value.
const EVENT_SIZE: usize = 2 * std::mem::size_of::<std::ffi::c_long>() + 8;

/// The event a record makes: a key press or release (not the key's own repeat) Forma uses.
pub(super) fn event(record: &[u8; EVENT_SIZE]) -> Option<InputEvent> {
    let at = EVENT_SIZE - 8;
    let kind = u16::from_ne_bytes([record[at], record[at + 1]]);
    let code = u16::from_ne_bytes([record[at + 2], record[at + 3]]);
    let value = i32::from_ne_bytes([
        record[at + 4],
        record[at + 5],
        record[at + 6],
        record[at + 7],
    ]);
    if kind != EV_KEY || !(value == 0 || value == 1) {
        return None;
    }
    let action = action(code)?;
    Some(InputEvent {
        action,
        button: Some(if action == Action::Confirm {
            Button::South
        } else {
            Button::East
        }),
        gamepad: 0,
        pressed: value == 1,
        repeat: false,
    })
}

/// Reads every CEC remote on its own thread, its presses to `on_event`; none while `paused`
/// (a game: the emulator's).
pub(super) fn spawn(paused: Arc<AtomicBool>, on_event: Arc<Mutex<dyn FnMut(InputEvent) + Send>>) {
    for device in devices(Path::new("/sys")) {
        let Ok(mut file) = File::open(&device) else {
            continue;
        };
        let (paused, on_event) = (paused.clone(), on_event.clone());
        let name = format!("forma-remote-{}", device.display());
        let _ = std::thread::Builder::new().name(name).spawn(move || {
            let mut record = [0u8; EVENT_SIZE];
            while file.read_exact(&mut record).is_ok() {
                if paused.load(Ordering::SeqCst) {
                    continue;
                }
                if let Some(event) = event(&record) {
                    (on_event.lock().unwrap_or_else(PoisonError::into_inner))(event);
                }
            }
        });
        eprintln!("forma: TV remote at {}", device.display());
    }
}
