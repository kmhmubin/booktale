//! Backup & Sync › Backup and Restore (Figma 7.30, 7.31, 7.36–7.38).

use super::library::with;

pub struct BackupItem {
    pub path: String,
    /// Unix seconds.
    pub at: i64,
    pub novels: u32,
    pub bytes: u64,
}

pub struct BackupState {
    pub auto: bool,
    /// Unix seconds of the last backup, 0 = never.
    pub last: i64,
}

pub fn backup_state() -> Result<BackupState, String> {
    with(|s| s.backup_prefs()).map(|p| BackupState { auto: p.auto, last: p.last })
}

pub fn set_backup_auto(enabled: bool) -> Result<(), String> {
    with(|s| s.set_backup_auto(enabled))
}

/// Backups on this device, newest first.
pub fn backup_list() -> Result<Vec<BackupItem>, String> {
    with(|s| s.backups()).map(|all| {
        all.into_iter()
            .map(|b| BackupItem { path: b.path.display().to_string(), at: b.at, novels: b.novels, bytes: b.bytes })
            .collect()
    })
}

/// Back Up Now. Returns how many novels it holds.
pub fn backup_now() -> Result<u32, String> {
    with(|s| s.backup_now()).map(|b| b.novels)
}

/// Replace the library with the backup at `path`. Returns its novel count.
pub fn restore_backup(path: String) -> Result<u32, String> {
    let n = with(|s| s.restore_backup(std::path::Path::new(&path)))?;
    // The restored library brings its own site checks; drop cached source lists from the old one.
    for (host, (cookie, ua)) in with(|s| s.clearances())? {
        bt_core::net::set_clearance(&host, &cookie, &ua);
    }
    super::sources::forget_all_lists();
    Ok(n)
}
