//! The Booktale folder (Downloads, Backups, Local, Logs) for the UI. Picking happens in Kotlin (`booktale/folder`
//! channel); these move things there and back.

use std::sync::Arc;

use bt_core::folder::Folder;

use super::library::with;

#[cfg(target_os = "android")]
pub(crate) fn picked() -> Option<Arc<dyn Folder>> {
    crate::jni_folder::picked()
}

#[cfg(not(target_os = "android"))]
pub(crate) fn picked() -> Option<Arc<dyn Folder>> {
    None
}

/// Whether Downloads, Backups, Local and Logs are in a picked folder.
#[flutter_rust_bridge::frb(sync)]
pub fn folder_on() -> bool {
    with(|s| Ok(s.has_folder())).unwrap_or(false)
}

/// Move everything to the folder just picked (`true`), or back inside the app (`false`), then use it. Copies
/// first; on a failure nothing changes and the new folder is forgotten.
#[cfg(target_os = "android")]
pub fn folder_move(to_picked: bool) -> Result<(), String> {
    let to = if to_picked { Some(crate::jni_folder::pending().ok_or("No folder was picked.")?) } else { None };
    use crate::jni_folder::{Outcome, commit};
    if let Err(e) = with(|s| s.move_shared(to)) {
        let _ = commit(Outcome::Cancel); // the current folder stays
        return Err(e);
    }
    commit(if to_picked { Outcome::Switch } else { Outcome::Forget }).map_err(|e| e.to_string())?;
    with(|s| {
        s.set_folder(picked());
        Ok(())
    })
}

#[cfg(not(target_os = "android"))]
pub fn folder_move(_to_picked: bool) -> Result<(), String> {
    Err("The Booktale folder is Android only.".into())
}

pub struct LocalResult {
    pub added: u32,
    /// Files in Local that aren't readable books.
    pub failed: Vec<String>,
}

/// Bring in EPUB and TXT files dropped in Booktale/Local.
pub fn import_local() -> Result<LocalResult, String> {
    with(|s| s.import_local()).map(|r| LocalResult { added: r.added.len() as u32, failed: r.failed })
}

/// One line in today's log (Booktale/Logs), stamped in the phone's time. Never fails: logging mustn't break anything.
#[flutter_rust_bridge::frb(sync)]
pub fn app_log(line: String, offset_minutes: i32) {
    let _ = with(|s| s.log(&line, i64::from(offset_minutes) * 60));
}

/// Today's and yesterday's log, newest last, for Report a Problem.
pub fn recent_log(max_lines: u32) -> String {
    with(|s| Ok(s.recent_log(max_lines as usize))).unwrap_or_default()
}
