//! Closes the keyboard maps Godot's Wayland backend leaves open.
//!
//! Each time the compositor sends a keyboard map (a keyboard plugged in, a virtual keyboard such
//! as `wtype` typing, a layout change), Godot (4.7.2, and master as of 2026-12) maps the file it
//! is given into memory and never closes it. One file is left open each time. At the process's
//! limit (1024 on Batocera) the next map's compose table cannot be read, and Godot then crashes
//! in `xkb_compose_table_ref` (#462). On the Pi, `wtype` key walks crashed Forma every 400–800
//! presses that way.
//!
//! Godot maps the file privately at once and never uses it again, so closing it changes nothing
//! for Godot. A file is closed only once it was already open at the previous look, two seconds
//! before at least, when Godot has long mapped it: one just received might not be yet.

#[cfg(target_os = "linux")]
use std::collections::HashSet;
use std::time::{Duration, Instant};

/// How often the open files are looked at.
const EVERY: Duration = Duration::from_secs(2);

/// What starts a keyboard map's text (xkbcommon's format).
#[cfg(target_os = "linux")]
const KEYMAP_START: &[u8] = b"xkb_keymap";

/// The keyboard maps seen open at the last look, and when that was.
#[derive(Default)]
pub struct Sweep {
    last: Option<Instant>,
    #[cfg(target_os = "linux")]
    seen: HashSet<(i32, u64)>,
}

impl Sweep {
    /// Called at every frame: looks every two seconds, closes the maps already seen at the last
    /// look. How many it closed.
    pub fn tick(&mut self) -> usize {
        if self.last.is_some_and(|at| at.elapsed() < EVERY) {
            return 0;
        }
        self.last = Some(Instant::now());
        self.sweep()
    }

    #[cfg(target_os = "linux")]
    fn sweep(&mut self) -> usize {
        let open = open_keymaps();
        let closed = open
            .iter()
            .filter(|file| self.seen.contains(file) && close(file.0))
            .count();
        self.seen = open
            .into_iter()
            .filter(|f| !self.seen.contains(f))
            .collect();
        closed
    }

    #[cfg(not(target_os = "linux"))]
    fn sweep(&mut self) -> usize {
        0
    }
}

/// Closes a descriptor Forma does not own: the one unsafe step, hence on its own.
#[cfg(target_os = "linux")]
#[allow(unsafe_code)]
fn close(fd: i32) -> bool {
    // SAFETY: `fd` is a keyboard map's file that Godot mapped and never uses again (see the
    // module's note), seen open two looks running with the same inode; nothing else holds it.
    unsafe { libc::close(fd) == 0 }
}

/// The process's open files that hold a keyboard map: shared memory (where compositors put
/// them) starting with `xkb_keymap`. By descriptor and inode: a number closed and reused for
/// another file is not taken for the one seen before.
#[cfg(target_os = "linux")]
fn open_keymaps() -> Vec<(i32, u64)> {
    use std::io::Read;
    use std::os::unix::fs::MetadataExt;
    let Ok(entries) = std::fs::read_dir("/proc/self/fd") else {
        return Vec::new();
    };
    let mut out = Vec::new();
    for entry in entries.flatten() {
        let Some(fd) = entry
            .file_name()
            .to_str()
            .and_then(|n| n.parse::<i32>().ok())
        else {
            continue;
        };
        // Only shared memory: never a pipe, socket or device, which a read could block on.
        let path = entry.path();
        let Ok(target) = std::fs::read_link(&path) else {
            continue;
        };
        let target = target.to_string_lossy();
        if !(target.starts_with("/dev/shm/") || target.starts_with("/memfd:")) {
            continue;
        }
        // Opened again through /proc: its own position, the descriptor left as it is.
        let mut start = [0u8; KEYMAP_START.len()];
        let Ok(mut file) = std::fs::File::open(&path) else {
            continue;
        };
        if file.read_exact(&mut start).is_err() || start != KEYMAP_START {
            continue;
        }
        if let Ok(meta) = file.metadata() {
            out.push((fd, meta.ino()));
        }
    }
    out
}

#[cfg(all(test, target_os = "linux"))]
mod tests {
    use super::*;
    use std::io::Write;
    use std::os::fd::IntoRawFd;

    /// A file in shared memory holding `text`, deleted and left open, as a compositor sends a
    /// keyboard map. Its descriptor is the sweep's to close.
    fn shm(name: &str, text: &[u8]) -> i32 {
        let path = format!("/dev/shm/forma-test-{}-{name}", std::process::id());
        let mut file = std::fs::File::create(&path).unwrap();
        file.write_all(text).unwrap();
        std::fs::remove_file(&path).unwrap();
        file.into_raw_fd()
    }

    fn is_open(fd: i32) -> bool {
        std::fs::read_link(format!("/proc/self/fd/{fd}")).is_ok()
    }

    /// One test: a sweep looks at the whole process's files, so two at once would close each
    /// other's.
    #[test]
    fn closes_keymaps_seen_at_the_last_look_only() {
        let keymap = shm("keymap", b"xkb_keymap {\n};\n");
        let other = std::fs::File::open("/proc/self/stat").unwrap();
        let other_shm = shm("other", b"not a keyboard map");
        let mut sweep = Sweep::default();
        assert_eq!(sweep.sweep(), 0);
        assert!(
            is_open(keymap),
            "just received: Godot may not have mapped it yet"
        );
        assert_eq!(sweep.sweep(), 1);
        assert!(!is_open(keymap), "seen at the last look: closed");
        assert!(is_open(other_shm), "anything else stays open");
        drop(other);

        // A number given to a new keyboard map after the last look: that one waits its turn.
        let first = shm("first", b"xkb_keymap {};");
        sweep.sweep();
        assert!(close(first));
        let second = shm("second", b"xkb_keymap {};");
        sweep.sweep();
        assert!(is_open(second));
        sweep.sweep();
        assert!(!is_open(second));
        close(other_shm);
    }
}
