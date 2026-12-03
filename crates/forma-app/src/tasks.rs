//! Forma's queue of heavy background work (the core's `tasks`), for the shell: its event, and
//! the list on request.

use tauri::{AppHandle, Runtime};

use crate::api::ApiResult;
use crate::commands::off_thread;

pub use forma_core::tasks::{Task, TaskKind, Tasks, Turn};

/// The tasks, whenever one is added, moves on, or ends.
pub const EVENT_TASKS: &str = "tasks:changed";

#[tauri::command]
pub async fn tasks_list<R: Runtime>(app: AppHandle<R>) -> ApiResult<Vec<Task>> {
    off_thread(app, |state| Ok(state.tasks.list())).await
}
