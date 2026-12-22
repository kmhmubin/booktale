//! Sync across devices through Google Drive or Dropbox (Figma 7.32–7.35) and restoring from them (0.10–0.12).
//! Both hold the same files and merge the same way (bt-core sync.rs); only the transport differs.
//!
//! The app passes credentials each call: for Drive a fresh access token (Android `AuthorizationClient`), for
//! Dropbox the app key and the refresh token it keeps sealed. A refused credential comes back as an error starting
//! with `signin:` so the app can ask for sign-in again (7.33).

use std::sync::Mutex;

use bt_core::drive::{self, CloudError, CloudFile, PREFIX};
use bt_core::dropbox;
use bt_core::sync::read_file;

use super::library::with;

/// One sync at a time: a timer and Sync Now never interleave.
static RUNNING: Mutex<()> = Mutex::new(());

pub struct SyncStatus {
    pub enabled: bool,
    /// "drive" or "dropbox"; "" before the first sync.
    pub provider: String,
    /// Unix seconds of the last good sync, 0 = never.
    pub last: i64,
    /// Why the last sync failed, "" when it didn't.
    pub problem: String,
    /// The problem is fixed by signing in again.
    pub sign_in: bool,
}

/// When sync runs (Sync Settings).
pub struct SyncSchedule {
    /// Background sync every this many minutes, 0 = off.
    pub every: u32,
    pub wifi: bool,
    pub on_start: bool,
    pub on_resume: bool,
    pub on_leave: bool,
    pub on_close: bool,
    /// Also sync reader settings; off by default.
    pub reader: bool,
}

pub fn sync_schedule() -> Result<SyncSchedule, String> {
    with(|s| s.sync_prefs()).map(|p| SyncSchedule {
        every: p.every,
        wifi: p.wifi,
        on_start: p.on_start,
        on_resume: p.on_resume,
        on_leave: p.on_leave,
        on_close: p.on_close,
        reader: p.reader,
    })
}

pub fn set_sync_schedule(schedule: SyncSchedule) -> Result<(), String> {
    with(|s| {
        let mut p = s.sync_prefs()?;
        (p.every, p.wifi, p.on_start, p.on_resume, p.on_leave, p.on_close, p.reader) = (
            schedule.every,
            schedule.wifi,
            schedule.on_start,
            schedule.on_resume,
            schedule.on_leave,
            schedule.on_close,
            schedule.reader,
        );
        s.set_sync_prefs(&p)
    })
}

/// For the background job (jni_sync.rs): whether sync is on, where, and the sealed Dropbox credentials the app
/// keeps in its prefs.
#[cfg_attr(not(target_os = "android"), allow(dead_code))] // jni_sync.rs is Android-only
pub(crate) fn background_state() -> Result<serde_json::Value, String> {
    let p = with(|s| s.sync_prefs())?;
    let pref = |k: &str| with(|s| s.app_pref(k)).ok().flatten().unwrap_or_default();
    Ok(serde_json::json!({
        "on": p.on,
        "provider": p.provider,
        "dropbox_token": pref("dropbox.token"),
        "dropbox_key": pref("dropbox.key"),
    }))
}

/// Where sync goes and how to get in.
pub struct CloudAuth {
    /// "drive" or "dropbox".
    pub provider: String,
    /// Drive: an access token. Dropbox: the refresh token.
    pub token: String,
    /// Dropbox app key; "" for Drive.
    pub app_key: String,
}

/// A device's copy in the cloud (Choose a Backup, 0.12).
pub struct CloudBackup {
    pub id: String,
    /// "Pixel 8".
    pub device: String,
    /// Unix seconds.
    pub at: i64,
    pub novels: u32,
    pub notes: u32,
    /// This phone's own file.
    pub mine: bool,
}

/// A signed-in connection: Dropbox's refresh token is swapped for an access token once per call.
enum Cloud {
    Drive(String),
    Dropbox(String),
}

impl Cloud {
    fn open(a: &CloudAuth) -> Result<Cloud, String> {
        match a.provider.as_str() {
            "drive" => Ok(Cloud::Drive(a.token.clone())),
            "dropbox" => dropbox::access(&a.app_key, &a.token).map(Cloud::Dropbox).map_err(|e| err("dropbox", e)),
            p => Err(format!("Unknown sync service “{p}”.")),
        }
    }

    fn name(&self) -> &'static str {
        match self {
            Cloud::Drive(_) => "drive",
            Cloud::Dropbox(_) => "dropbox",
        }
    }

    fn list(&self) -> Result<Vec<CloudFile>, String> {
        match self {
            Cloud::Drive(t) => drive::list(t),
            Cloud::Dropbox(t) => dropbox::list(t),
        }
        .map_err(|e| err(self.name(), e))
    }

    fn download(&self, id: &str) -> Result<Vec<u8>, String> {
        match self {
            Cloud::Drive(t) => drive::download(t, id),
            Cloud::Dropbox(t) => dropbox::download(t, id),
        }
        .map_err(|e| err(self.name(), e))
    }

    /// Replace this device's file (`id` from the listing, Drive only) or make it.
    fn upload(&self, id: Option<&str>, name: &str, bytes: Vec<u8>) -> Result<String, String> {
        match self {
            Cloud::Drive(t) => drive::upload(t, id, name, bytes),
            Cloud::Dropbox(t) => dropbox::upload(t, name, bytes),
        }
        .map_err(|e| err(self.name(), e))
    }
}

fn err(provider: &str, e: CloudError) -> String {
    let name = if provider == "dropbox" { "Dropbox" } else { "Google Drive" };
    match e {
        CloudError::SignIn => format!("signin:{name} needs you to sign in again."),
        CloudError::Full => format!("Your {name} is full."),
        CloudError::Net(e) => format!("Couldn’t reach {name}. {e}"),
        CloudError::Busy(secs) => slow(name, secs),
    }
}

/// The "slow down" problem, also shown while waiting it out: `busy:<seconds>:<text>` until [sync_now] keeps the
/// wait and strips the prefix.
fn slow(name: &str, secs: u64) -> String {
    let mins = secs.div_ceil(60).max(1);
    format!("busy:{secs}:{name} asked Booktale to slow down. Sync tries again in {mins} minute{}.", if mins == 1 { "" } else { "s" })
}

/// `busy:<seconds>:<text>` → (seconds, text).
fn split_busy(e: &str) -> Option<(i64, &str)> {
    let (secs, text) = e.strip_prefix("busy:")?.split_once(':')?;
    Some((secs.parse().ok()?, text))
}

pub fn sync_status() -> Result<SyncStatus, String> {
    with(|s| s.sync_prefs()).map(|p| SyncStatus {
        enabled: p.on,
        provider: p.provider,
        last: p.last,
        problem: p.problem,
        sign_in: p.sign_in,
    })
}

/// Turn sync off for this device (7.35): the library and the cloud copy stay. What was synced is kept, so
/// turning it on again only sends what changed since. [sync_now] turns it on.
pub fn sync_off() -> Result<(), String> {
    with(|s| {
        let mut p = s.sync_prefs()?;
        p.on = false;
        p.problem.clear();
        p.sign_in = false;
        s.set_sync_prefs(&p)
    })
}

/// Finish Dropbox sign-in: the code from the browser redirect → the refresh token to keep sealed.
pub fn dropbox_connect(app_key: String, code: String, verifier: String, redirect: String) -> Result<String, String> {
    dropbox::connect(&app_key, &code, &verifier, &redirect).map_err(|e| err("dropbox", e))
}

/// Sync now: merge every other device's file into this library and publish this device's. Returns how many
/// records came in from other devices. The outcome is also kept for [sync_status].
pub fn sync_now(auth: CloudAuth, device: String) -> Result<u32, String> {
    let _one = RUNNING.lock().unwrap_or_else(|p| p.into_inner());
    // Still inside a "slow down" window: no request at all.
    let wait = with(|s| s.sync_prefs())?.wait_until - bt_core::storage::now();
    if wait > 0 {
        let name = if auth.provider == "dropbox" { "Dropbox" } else { "Google Drive" };
        return Err(split_busy(&slow(name, wait as u64)).map_or_else(String::new, |(_, t)| t.to_owned()));
    }
    let result = run(&auth, &device);
    with(|s| {
        let mut p = s.sync_prefs()?;
        match &result {
            Ok((_, prefs)) => {
                p = prefs.clone();
                p.problem.clear();
                p.sign_in = false;
                p.wait_until = 0;
                p.last = bt_core::storage::now();
            }
            Err(e) => {
                p.provider = auth.provider.clone();
                if let Some((secs, _)) = split_busy(e) {
                    p.wait_until = bt_core::storage::now() + secs;
                }
                p.sign_in = e.starts_with("signin:");
                p.problem = split_busy(e).map_or(e.trim_start_matches("signin:"), |(_, t)| t).to_owned();
            }
        }
        s.set_sync_prefs(&p)
    })?;
    result.map(|(n, _)| n).map_err(|e| split_busy(&e).map_or(e.clone(), |(_, t)| t.to_owned()))
}

fn run(auth: &CloudAuth, device: &str) -> Result<(u32, bt_core::sync::SyncPrefs), String> {
    let cloud = Cloud::open(auth)?;
    let (me, mut prefs) = with(|s| Ok((s.device_id()?, s.sync_prefs()?)))?;
    if prefs.provider != auth.provider {
        // Another service: its files and ids are new. The library's sync record carries over.
        prefs.provider = auth.provider.clone();
        prefs.seen.clear();
        prefs.file_id.clear();
    }
    let files = cloud.list()?;
    let mine_name = format!("{PREFIX}{me}.json.zst");
    let mine = files.iter().find(|f| f.name == mine_name).map(|f| f.id.clone());
    let mut remotes = Vec::new();
    let mut seen = prefs.seen.clone();
    for f in files.iter().filter(|f| f.name != mine_name) {
        if prefs.seen.get(&f.id) == Some(&f.version) {
            continue;
        }
        // A damaged or newer-format file is skipped, not fatal: the other devices still sync.
        match read_file(&cloud.download(&f.id)?) {
            Ok(file) => remotes.push(file),
            Err(e) => eprintln!("sync: skipped {}: {e}", f.name),
        }
        seen.insert(f.id.clone(), f.version.clone());
    }
    seen.retain(|id, _| files.iter().any(|f| &f.id == id));
    let round = with(|s| s.sync_round(&me, device, &remotes))?;
    prefs.file_id = match mine {
        // Nothing new and already there: a quiet sync is just the list request.
        Some(id) if !round.changed => id,
        mine => cloud.upload(mine.as_deref(), &mine_name, round.file)?,
    };
    prefs.seen = seen;
    prefs.on = true;
    Ok((round.applied, prefs))
}

/// Every device's copy in the cloud, newest first (0.12).
pub fn cloud_backups(auth: CloudAuth) -> Result<Vec<CloudBackup>, String> {
    let cloud = Cloud::open(&auth)?;
    let me = with(|s| s.device_id())?;
    let mut out = Vec::new();
    for f in cloud.list()? {
        let Ok(d) = cloud.download(&f.id).and_then(|b| read_file(&b).map_err(|e| e.to_string())) else { continue };
        let mine = f.name == format!("{PREFIX}{me}.json.zst");
        out.push(CloudBackup { id: f.id, device: d.device, at: d.at, novels: d.novels, notes: d.notes, mine });
    }
    out.sort_by_key(|b| std::cmp::Reverse(b.at));
    Ok(out)
}

/// Bring one device's copy into this library (Restore, 0.12). Sync stays off; turning it on later merges the
/// rest. Returns the novels now in the library.
pub fn cloud_restore(auth: CloudAuth, id: String, device: String) -> Result<u32, String> {
    let _one = RUNNING.lock().unwrap_or_else(|p| p.into_inner());
    let cloud = Cloud::open(&auth)?;
    let file = read_file(&cloud.download(&id)?).map_err(|e| e.to_string())?;
    with(|s| {
        let me = s.device_id()?;
        s.sync_round(&me, &device, &[file]).map(|r| r.novels)
    })
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn slow_down_keeps_its_wait_and_reads_plainly() {
        let e = err("drive", CloudError::Busy(90));
        assert_eq!(split_busy(&e), Some((90, "Google Drive asked Booktale to slow down. Sync tries again in 2 minutes.")));
        assert_eq!(split_busy(&slow("Dropbox", 30)).unwrap().1, "Dropbox asked Booktale to slow down. Sync tries again in 1 minute.");
        assert_eq!(split_busy("Couldn’t reach Dropbox. x"), None);
    }
}
