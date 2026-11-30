//! Forma's heavy background work (a scrape, game files identified, LaunchBox's data built again)
//! in one queue: one piece of work at a time, so they never read the card and the network all at
//! once. Each takes a turn, and gives it up between its steps (a game, a file) when another is
//! waiting: two tasks go on side by side, a step each, rather than one waiting hours for the
//! other. Every task shows at the top of the screen (`tasks:changed`), waiting or running.

use std::collections::VecDeque;
use std::sync::atomic::{AtomicBool, Ordering};
use std::sync::{Condvar, Mutex, MutexGuard, OnceLock, PoisonError};
use std::time::Duration;

use serde::Serialize;
use tauri::{AppHandle, Runtime};

use crate::api::ApiResult;
use crate::commands::off_thread;

/// The tasks, whenever one is added, moves on, or ends.
pub const EVENT_TASKS: &str = "tasks:changed";

#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize)]
#[serde(rename_all = "camelCase")]
pub enum TaskKind {
    Scrape,
    Identify,
    Launchbox,
}

/// A task as the screen shows it.
#[derive(Debug, Clone, PartialEq, Eq, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct Task {
    pub id: u64,
    pub kind: TaskKind,
    /// What it does: `Scraping PlayStation`.
    pub title: String,
    /// Working now; `false` while it waits for its turn.
    pub running: bool,
    /// How far, of how many (0 of 0: no count).
    pub done: usize,
    pub total: usize,
    /// What it is on: a game, a file.
    pub current: Option<String>,
    /// Once it ended, what it did, in a line; it then leaves the list. Empty: nothing worth a
    /// word (no files were new), and it goes at once.
    pub ended: Option<String>,
}

#[derive(Default)]
struct Inner {
    list: Vec<Task>,
    /// Shown on screen: a task is quiet until it has something to show (files to read).
    shown: Vec<u64>,
    /// Waiting for a turn, first first.
    queue: VecDeque<u64>,
    /// Whose turn it is.
    holder: Option<u64>,
    next: u64,
}

type Emit = Box<dyn Fn(Vec<Task>) + Send + Sync>;

#[derive(Default)]
pub struct Tasks {
    inner: Mutex<Inner>,
    free: Condvar,
    emit: OnceLock<Emit>,
}

/// While it is held, it is this task's turn; dropped, the next waiting gets it.
pub struct Turn<'a> {
    tasks: &'a Tasks,
    id: u64,
}

/// How often one waiting for its turn looks whether it was stopped meanwhile.
const STOP_CHECK: Duration = Duration::from_millis(500);

impl Tasks {
    /// Where the list goes when it changes (the shell's event).
    pub fn on_change(&self, emit: impl Fn(Vec<Task>) + Send + Sync + 'static) {
        let _ = self.emit.set(Box::new(emit));
    }

    fn inner(&self) -> MutexGuard<'_, Inner> {
        self.inner.lock().unwrap_or_else(PoisonError::into_inner)
    }

    /// The tasks on screen, in the order they came.
    pub fn list(&self) -> Vec<Task> {
        visible(&self.inner())
    }

    fn changed(&self, inner: &Inner) {
        if let Some(emit) = self.emit.get() {
            emit(visible(inner));
        }
    }

    /// A new task, shown at once.
    pub fn add(&self, kind: TaskKind, title: impl Into<String>) -> u64 {
        self.add_as(kind, title.into(), true)
    }

    /// A new task, shown only once [`Tasks::update`] gives it something to count.
    pub fn add_quiet(&self, kind: TaskKind, title: impl Into<String>) -> u64 {
        self.add_as(kind, title.into(), false)
    }

    fn add_as(&self, kind: TaskKind, title: String, shown: bool) -> u64 {
        let mut inner = self.inner();
        inner.next += 1;
        let id = inner.next;
        inner.list.push(Task {
            id,
            kind,
            title,
            running: false,
            done: 0,
            total: 0,
            current: None,
            ended: None,
        });
        if shown {
            inner.shown.push(id);
            self.changed(&inner);
        }
        id
    }

    /// Waits for `id`'s turn: when no other holds it and those that asked first had theirs.
    pub fn turn(&self, id: u64) -> Turn<'_> {
        self.turn_unless(id, &AtomicBool::new(false))
            .expect("never stopped")
    }

    /// As [`Tasks::turn`], but gives up (`None`) once `stop` is set: a task stopped while it
    /// waits.
    pub fn turn_unless(&self, id: u64, stop: &AtomicBool) -> Option<Turn<'_>> {
        let mut inner = self.inner();
        if !inner.queue.contains(&id) {
            inner.queue.push_back(id);
        }
        loop {
            if stop.load(Ordering::SeqCst) {
                inner.queue.retain(|q| *q != id);
                self.free.notify_all();
                return None;
            }
            if inner.holder.is_none() && inner.queue.front() == Some(&id) {
                inner.queue.pop_front();
                inner.holder = Some(id);
                let changed = set(&mut inner, id, |t| t.running = true);
                if changed {
                    self.changed(&inner);
                }
                return Some(Turn { tasks: self, id });
            }
            inner = self
                .free
                .wait_timeout(inner, STOP_CHECK)
                .unwrap_or_else(PoisonError::into_inner)
                .0;
        }
    }

    /// Changes what `id` shows (how far, what it is on). A quiet task with something to count
    /// is shown from now.
    pub fn update(&self, id: u64, change: impl FnOnce(&mut Task)) {
        let mut inner = self.inner();
        set(&mut inner, id, change);
        let counts = inner.list.iter().any(|t| t.id == id && t.total > 0);
        if counts && !inner.shown.contains(&id) {
            inner.shown.push(id);
        }
        if inner.shown.contains(&id) {
            self.changed(&inner);
        }
    }

    /// `id` is done: `said` is what it did (`None`: nothing worth a word). It leaves the list.
    pub fn end(&self, id: u64, said: Option<String>) {
        let mut inner = self.inner();
        inner.queue.retain(|q| *q != id);
        if inner.holder == Some(id) {
            inner.holder = None;
        }
        let shown = inner.shown.contains(&id);
        set(&mut inner, id, |t| {
            t.running = false;
            t.current = None;
            t.ended = Some(said.unwrap_or_default());
        });
        if shown {
            self.changed(&inner);
        }
        inner.list.retain(|t| t.id != id);
        inner.shown.retain(|s| *s != id);
        self.free.notify_all();
    }

    fn release(&self, id: u64) {
        let mut inner = self.inner();
        if inner.holder == Some(id) {
            inner.holder = None;
            if set(&mut inner, id, |t| t.running = false) && inner.shown.contains(&id) {
                self.changed(&inner);
            }
        }
        self.free.notify_all();
    }

    fn waited_for(&self) -> bool {
        !self.inner().queue.is_empty()
    }
}

impl Turn<'_> {
    /// Between two steps: if another task waits, it has a step, then this goes on.
    pub fn share(&mut self) {
        if self.tasks.waited_for() {
            self.tasks.release(self.id);
            let again = self.tasks.turn(self.id);
            std::mem::forget(again);
        }
    }
}

impl Drop for Turn<'_> {
    fn drop(&mut self) {
        self.tasks.release(self.id);
    }
}

/// Changes task `id`; whether it was there.
fn set(inner: &mut Inner, id: u64, change: impl FnOnce(&mut Task)) -> bool {
    match inner.list.iter_mut().find(|t| t.id == id) {
        Some(task) => {
            change(task);
            true
        }
        None => false,
    }
}

fn visible(inner: &Inner) -> Vec<Task> {
    inner
        .list
        .iter()
        .filter(|t| inner.shown.contains(&t.id))
        .cloned()
        .collect()
}

/// The heavy work going on or waiting, as shown at the top of the screen.
#[tauri::command]
pub async fn tasks_list<R: Runtime>(app: AppHandle<R>) -> ApiResult<Vec<Task>> {
    off_thread(app, |state| Ok(state.tasks.list())).await
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::sync::Arc;
    use std::sync::mpsc;

    #[test]
    fn one_at_a_time_and_a_waiting_one_has_a_step_between_two() {
        let tasks = Arc::new(Tasks::default());
        let seen = Arc::new(Mutex::new(Vec::<Vec<Task>>::new()));
        let log = seen.clone();
        tasks.on_change(move |list| log.lock().unwrap().push(list));

        let scrape = tasks.add(TaskKind::Scrape, "Scraping PlayStation");
        let mut turn = tasks.turn(scrape);

        // Identifying asks meanwhile: it waits, shown as waiting.
        let identify = tasks.add(TaskKind::Identify, "Identifying Mega Drive");
        let (tx, rx) = mpsc::channel();
        let other = tasks.clone();
        let worker = std::thread::spawn(move || {
            let _turn = other.turn(identify);
            tx.send("identify step").unwrap();
        });
        assert!(rx.recv_timeout(Duration::from_millis(200)).is_err());
        let now = tasks.list();
        assert!(now[0].running && !now[1].running);

        // Between two games, the scrape lets it have its step.
        while !tasks.waited_for() {
            std::thread::sleep(Duration::from_millis(5));
        }
        turn.share();
        assert_eq!(rx.recv().unwrap(), "identify step");
        worker.join().unwrap();
        assert!(tasks.list()[0].running);

        drop(turn);
        tasks.end(scrape, Some("12 found".into()));
        let last = seen.lock().unwrap().last().cloned().unwrap();
        assert_eq!(last[0].ended.as_deref(), Some("12 found"));
        assert!(!tasks.list().iter().any(|t| t.id == scrape));
    }

    #[test]
    fn a_quiet_task_shows_once_it_has_something_to_count() {
        let tasks = Tasks::default();
        let id = tasks.add_quiet(TaskKind::Identify, "Identifying NES");
        let _turn = tasks.turn(id);
        assert!(tasks.list().is_empty());
        tasks.update(id, |t| {
            t.done = 0;
            t.total = 3;
        });
        assert_eq!(tasks.list().len(), 1);
    }

    #[test]
    fn a_task_stopped_while_it_waits_gives_up_its_place() {
        let tasks = Tasks::default();
        let first = tasks.add(TaskKind::Launchbox, "LaunchBox");
        let _turn = tasks.turn(first);
        let second = tasks.add(TaskKind::Scrape, "Scraping NES");
        let stop = AtomicBool::new(true);
        assert!(tasks.turn_unless(second, &stop).is_none());
        assert!(!tasks.waited_for());
    }
}
