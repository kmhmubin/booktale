//! Trackers for the UI (bt-core trackers/, Figma 2.24–2.25, 2.44–2.45, 3.57, 7.55–7.59).
//!
//! The app keeps each service's tokens sealed and passes a [`TrackerAuth`] per call. Network calls run without
//! the store lock. An error the app should answer with sign-in again reads `signin:<service>`.

use bt_core::trackers::{self, Auth, BookTrack, Status, Track, TrackError};

use flutter_rust_bridge::DartFnFuture;

use super::library::with;

pub struct TrackerAuth {
    /// Access token; for NovelUpdates the site's cookie.
    pub token: String,
    /// Account id from [tracker_me] (AniList, Hardcover need it).
    pub user_id: String,
    /// NovelUpdates: the WebView's User-Agent.
    pub agent: String,
}

pub struct TrackerTokens {
    pub access: String,
    pub refresh: String,
    /// Unix seconds, 0 = unknown.
    pub expires_at: i64,
}

pub struct TrackerAccount {
    pub id: String,
    pub name: String,
    /// "10", "10.5", "100", "5", "3", "stars", "step:N" or "none" (see bt-core `Me`).
    pub scale: String,
}

pub struct TrackerHit {
    pub remote_id: String,
    pub title: String,
    pub cover: String,
    pub detail: String,
    pub total: u32,
    pub url: String,
}

/// A novel's entry on one service, as the tracking sheet shows it (2.24).
#[derive(Clone)]
pub struct TrackerEntry {
    pub service: String,
    pub remote_id: String,
    pub title: String,
    pub url: String,
    /// reading, planning, completed, on_hold, dropped, rereading.
    pub status: String,
    pub chapter: f64,
    /// 0 = unknown.
    pub total: u32,
    /// 0–100, 0 = no score.
    pub score: f64,
    /// `YYYY-MM-DD`, "" = not set.
    pub started: String,
    pub finished: String,
    pub private: bool,
    /// Waiting to be sent.
    pub pending: bool,
    /// Why the last send failed; "signin" = sign in again.
    pub problem: String,
}

fn auth(a: TrackerAuth) -> Auth {
    Auth { token: a.token, user_id: a.user_id, agent: a.agent }
}

fn err(service: &str, e: TrackError) -> String {
    match e {
        TrackError::SignIn => format!("signin:{service}"),
        TrackError::Busy(_) => "The service asked Booktale to slow down. Try again in a minute.".into(),
        TrackError::Net(m) => m,
    }
}

fn entry(b: BookTrack) -> TrackerEntry {
    let t = b.track;
    TrackerEntry {
        service: t.service,
        remote_id: t.remote_id,
        title: t.title,
        url: t.url,
        status: t.status.code().into(),
        chapter: t.chapter,
        total: t.total,
        score: t.score,
        started: t.started,
        finished: t.finished,
        private: t.private,
        pending: b.dirty,
        problem: b.problem,
    }
}

fn stored(book_id: i64, service: &str) -> Result<BookTrack, String> {
    with(|s| s.book_tracks(book_id))?
        .into_iter()
        .find(|b| b.track.service == service)
        .ok_or_else(|| "This novel isn't tracked there.".to_owned())
}

/// Hardcover counts pages; turn its share into this novel's chapters.
fn chapters(book_id: i64, t: &mut Track) -> Result<(), String> {
    let total = with(|s| s.book(book_id))?.map_or(0, |b| b.total_chapters);
    trackers::hardcover::to_chapters(t, total);
    if t.service == "hardcover" {
        t.total = total;
    }
    Ok(())
}

/// Finish sign-in: the code and PKCE verifier from the redirect → tokens.
pub fn tracker_exchange(service: String, client_id: String, client_secret: String, code: String, verifier: String, redirect: String) -> Result<TrackerTokens, String> {
    trackers::exchange(&service, &client_id, &client_secret, &code, &verifier, &redirect)
        .map(|t| TrackerTokens { access: t.access, refresh: t.refresh, expires_at: t.expires_at })
        .map_err(|e| err(&service, e))
}

/// A fresh access token. The refresh token may change: keep the returned one.
pub fn tracker_refresh(service: String, client_id: String, client_secret: String, refresh: String) -> Result<TrackerTokens, String> {
    trackers::refresh(&service, &client_id, &client_secret, &refresh)
        .map(|t| TrackerTokens { access: t.access, refresh: t.refresh, expires_at: t.expires_at })
        .map_err(|e| err(&service, e))
}

/// Who is signed in, and how they score (7.57).
pub fn tracker_me(service: String, auth: TrackerAuth) -> Result<TrackerAccount, String> {
    trackers::me(&service, &self::auth(auth))
        .map(|m| TrackerAccount { id: m.id, name: m.name, scale: m.scale })
        .map_err(|e| err(&service, e))
}

/// Link to… search (2.25).
pub fn tracker_search(service: String, auth: TrackerAuth, query: String) -> Result<Vec<TrackerHit>, String> {
    let hits = trackers::search(&service, &self::auth(auth), query.trim()).map_err(|e| err(&service, e))?;
    Ok(hits
        .into_iter()
        .map(|h| TrackerHit { remote_id: h.remote_id, title: h.title, cover: h.cover, detail: h.detail, total: h.total, url: h.url })
        .collect())
}

/// A novel's links, as last known (no network).
pub fn book_trackers(book_id: i64) -> Result<Vec<TrackerEntry>, String> {
    Ok(with(|s| s.book_tracks(book_id))?.into_iter().map(entry).collect())
}

/// The 1-based chapter the reader has read up to in Booktale.
pub fn tracker_local_chapter(book_id: i64) -> Result<f64, String> {
    with(|s| s.read_up_to(book_id))
}

/// Link and Sync Progress / Track Privately (2.25 → 2.24j): copy an existing list entry in, or add one at the
/// chapter read here.
pub fn tracker_link(book_id: i64, service: String, auth: TrackerAuth, remote_id: String, title: String, private: bool, today: String) -> Result<TrackerEntry, String> {
    let chapter = with(|s| s.read_up_to(book_id))?;
    let a = self::auth(auth);
    let mut t = trackers::link(&a, &service, &remote_id, chapter, private, &today).map_err(|e| err(&service, e))?;
    if t.title.is_empty() {
        t.title = title;
    }
    chapters(book_id, &mut t)?;
    with(|s| s.put_book_track(book_id, &t, false, 0))?;
    Ok(entry(stored(book_id, &service)?))
}

/// The entry as it is on the service now (opening the sheet). `None` when it was taken off the list there.
/// Title, total and url are refreshed locally; status and progress are only returned, so the app can offer
/// to use them ("Get progress from trackers").
pub fn tracker_pull(book_id: i64, service: String, auth: TrackerAuth) -> Result<Option<TrackerEntry>, String> {
    let local = stored(book_id, &service)?;
    let Some(mut remote) = trackers::fetch(&service, &self::auth(auth), &local.track.remote_id).map_err(|e| err(&service, e))? else {
        return Ok(None);
    };
    chapters(book_id, &mut remote)?;
    let mut keep = local.track.clone();
    if !remote.title.is_empty() {
        keep.title = remote.title.clone();
    }
    if remote.total > 0 {
        keep.total = remote.total;
    }
    if !remote.url.is_empty() {
        keep.url = remote.url.clone();
    }
    if !remote.entry_id.is_empty() {
        keep.entry_id = remote.entry_id.clone();
    }
    // Not dirty: take the service's values, they are the newest.
    if !local.dirty {
        keep = Track { entry_id: keep.entry_id, title: keep.title, total: keep.total, url: keep.url, ..remote.clone() };
    }
    with(|s| s.put_book_track(book_id, &keep, local.dirty, 0))?;
    Ok(Some(entry(BookTrack { book_id, track: remote, dirty: false, problem: String::new() })))
}

pub struct TrackerSync {
    /// Booktale now has chapters read through this one (1-based); 0 when nothing changed here.
    pub read_to: u32,
    /// Lists moved up to Booktale's chapter.
    pub pushed: Vec<String>,
    /// Services that need sign-in again.
    pub signin: Vec<String>,
}

/// Two-way sync for one novel (opening it, after linking, library update): fetch each linked list; one that is
/// further ahead marks those chapters read here (when `pull`), and lists that are behind are moved up. Lists
/// with a change still waiting to be sent, or marked Completed, are left alone; nothing moves back.
pub fn tracker_sync(book_id: i64, auths: Vec<(String, TrackerAuth)>, pull: bool) -> Result<TrackerSync, String> {
    let auths: Vec<(String, Auth)> = auths.into_iter().map(|(s, a)| (s, auth(a))).collect();
    let local = with(|s| s.read_up_to(book_id))?;
    let mut out = TrackerSync { read_to: 0, pushed: Vec::new(), signin: Vec::new() };
    let mut fetched = Vec::new();
    for b in with(|s| s.book_tracks(book_id))? {
        let Some((_, a)) = auths.iter().find(|(s, _)| *s == b.track.service) else { continue };
        match trackers::fetch(&b.track.service, a, &b.track.remote_id) {
            Ok(Some(mut r)) => {
                chapters(book_id, &mut r)?;
                if !b.dirty {
                    // Take the service's values; keep what it didn't send.
                    let mut keep = Track { entry_id: b.track.entry_id.clone(), title: b.track.title.clone(), url: b.track.url.clone(), total: b.track.total, ..r.clone() };
                    for (k, v) in [(&mut keep.entry_id, &r.entry_id), (&mut keep.title, &r.title), (&mut keep.url, &r.url)] {
                        if !v.is_empty() {
                            k.clone_from(v);
                        }
                    }
                    if r.total > 0 {
                        keep.total = r.total;
                    }
                    with(|s| s.put_book_track(book_id, &keep, false, 0))?;
                    fetched.push((keep, a));
                }
            }
            Ok(None) => {} // taken off the list there: leave the link as it is
            Err(TrackError::SignIn) => out.signin.push(b.track.service.clone()),
            Err(_) => {} // offline or busy: try next time
        }
    }
    let (read_to, target) = trackers::plan_sync(local, &fetched.iter().map(|(t, _)| t.chapter).collect::<Vec<_>>(), pull);
    if read_to > 0 {
        with(|s| s.read_through(book_id, read_to))?;
        out.read_to = read_to;
    }
    for (mut t, a) in fetched {
        if t.chapter >= target || t.status == Status::Completed {
            continue;
        }
        t.chapter = target;
        if t.status == Status::Planning {
            t.status = Status::Reading;
        }
        with(|s| s.put_book_track(book_id, &t, true, 0))?;
        match send_one(book_id, &t, a).as_deref() {
            None => out.pushed.push(t.service),
            Some("signin") => out.signin.push(t.service),
            Some(_) => {} // queued; the next flush retries
        }
    }
    Ok(out)
}

/// A change from the sheet (Status, Chapter, Score, Dates, Track Privately: 2.24c–f, h). Sent now; if that
/// fails it stays queued and the entry comes back with `pending` and the problem.
pub fn tracker_update(book_id: i64, changed: TrackerEntry, auth: Option<TrackerAuth>) -> Result<TrackerEntry, String> {
    let old = stored(book_id, &changed.service)?;
    let t = Track {
        service: changed.service.clone(),
        remote_id: old.track.remote_id.clone(),
        entry_id: old.track.entry_id.clone(),
        title: old.track.title.clone(),
        url: old.track.url.clone(),
        status: Status::parse(&changed.status),
        chapter: changed.chapter.max(0.0),
        total: old.track.total,
        score: changed.score.clamp(0.0, 100.0),
        started: changed.started,
        finished: changed.finished,
        private: changed.private,
    };
    with(|s| s.put_book_track(book_id, &t, true, 0))?;
    if let Some(a) = auth {
        send_one(book_id, &t, &self::auth(a));
    }
    Ok(entry(stored(book_id, &changed.service)?))
}

fn send_one(book_id: i64, t: &Track, a: &Auth) -> Option<String> {
    let remote = if t.service == "hardcover" {
        // Hardcover's share is of this novel's chapters.
        let mut h = t.clone();
        h.total = with(|s| s.book(book_id)).ok().flatten().map_or(t.total, |b| b.total_chapters);
        h
    } else {
        t.clone()
    };
    let r = trackers::save(a, &remote);
    let problem = r.as_ref().err().map(|e| match e {
        TrackError::SignIn => "signin".to_owned(),
        e => e.to_string(),
    });
    let entry_id = r.map(|s| s.entry_id).unwrap_or_default();
    let _ = with(|s| s.book_track_sent(book_id, &t.service, &entry_id, problem.as_deref()));
    problem
}

/// Stop Tracking (2.24g, 2.24k). `remote` also takes it off the list there (needs `auth`).
pub fn tracker_unlink(book_id: i64, service: String, remote: bool, auth: Option<TrackerAuth>) -> Result<(), String> {
    let old = stored(book_id, &service)?;
    if remote && let Some(a) = auth {
        trackers::remove(&self::auth(a), &old.track).map_err(|e| err(&service, e))?;
    }
    with(|s| s.delete_book_track(book_id, &service))
}

/// Put a link back after Stop Tracking's Undo (2.24k).
pub fn tracker_restore(book_id: i64, entry: TrackerEntry, remote_id: String) -> Result<(), String> {
    let t = Track {
        service: entry.service,
        remote_id,
        title: entry.title,
        url: entry.url,
        status: Status::parse(&entry.status),
        chapter: entry.chapter,
        total: entry.total,
        score: entry.score,
        started: entry.started,
        finished: entry.finished,
        private: entry.private,
        ..Track::default()
    };
    with(|s| s.put_book_track(book_id, &t, entry.pending, 0))
}

/// The remote id of a link (for Restore after Stop Tracking).
pub fn tracker_remote_id(book_id: i64, service: String) -> Result<String, String> {
    Ok(stored(book_id, &service)?.track.remote_id)
}

/// A chapter was read (or marked read): links that are behind move to `chapter` after the Undo window.
/// Returns the services that will be updated, for "Trackers set to chapter N" (3.57, 2.44).
pub fn tracker_chapter_read(book_id: i64, chapter: f64, today: String) -> Result<Vec<String>, String> {
    with(|s| s.tracks_chapter_read(book_id, chapter, &today))
}

/// Linked services that are behind `chapter` (Ask Before Updating, 2.45), without changing anything.
pub fn trackers_behind(book_id: i64, chapter: f64) -> Result<Vec<String>, String> {
    Ok(with(|s| s.book_tracks(book_id))?
        .into_iter()
        .filter(|b| b.track.chapter < chapter && b.track.status != Status::Completed)
        .map(|b| b.track.service)
        .collect())
}

/// Undo on the toast.
pub fn tracker_undo(book_id: i64) -> Result<(), String> {
    with(|s| s.undo_book_tracks(book_id))
}

/// Services with changes due to be sent, so the app knows whose tokens to fetch.
pub fn trackers_due() -> Result<Vec<String>, String> {
    let mut v: Vec<String> = with(|s| s.due_book_tracks())?.into_iter().map(|b| b.track.service).collect();
    v.sort();
    v.dedup();
    Ok(v)
}

/// Services with changes still to send, due now or later; the app keeps retrying while one is signed in.
pub fn trackers_waiting() -> Result<Vec<String>, String> {
    with(|s| s.waiting_services())
}

/// Send what's due for the services in `auths` (service, auth). Returns the services that need sign-in again.
pub fn trackers_flush(auths: Vec<(String, TrackerAuth)>) -> Result<Vec<String>, String> {
    let auths: Vec<(String, Auth)> = auths.into_iter().map(|(s, a)| (s, auth(a))).collect();
    let mut signin = Vec::new();
    for b in with(|s| s.due_book_tracks())? {
        let Some((_, a)) = auths.iter().find(|(s, _)| *s == b.track.service) else { continue };
        if signin.contains(&b.track.service) {
            continue;
        }
        if send_one(b.book_id, &b.track, a).as_deref() == Some("signin") {
            signin.push(b.track.service.clone());
        }
    }
    Ok(signin)
}

/// "Get progress from trackers": mark this novel read through `chapter` (1-based) in Booktale. Never moves
/// it back.
pub fn tracker_apply_progress(book_id: i64, chapter: u32) -> Result<(), String> {
    with(|s| s.read_through(book_id, chapter))
}

/// The services a novel is linked to, for the chips beside the source (2.24).
pub fn tracked_services(book_id: i64) -> Result<Vec<String>, String> {
    with(|s| s.tracked_services(book_id))
}

/// Install the app's browser fetch for trackers that need a real browser (NovelUpdates behind Cloudflare). `fetch`
/// takes `{"method","url","form":{..},"cookie"}` as JSON and answers `{"status","body"}` or `{"error"}`.
pub fn trackers_web(fetch: impl Fn(String) -> DartFnFuture<String> + Send + Sync + 'static) {
    trackers::set_web_fetch(Box::new(move |r: trackers::WebRequest| {
        let req = serde_json::json!({
            "method": r.method,
            "url": r.url,
            "form": r.form.into_iter().map(|(k, v)| (k, v.into())).collect::<serde_json::Map<_, _>>(),
            "cookie": r.cookie,
        });
        // Tracker calls run on bridge worker threads while Dart awaits them, so waiting here can't block Dart.
        let answer: serde_json::Value = serde_json::from_str(&crate::block::block_on(fetch(req.to_string()))).unwrap_or_default();
        if let Some(e) = answer["error"].as_str() {
            return Err(e.to_owned());
        }
        let status = answer["status"].as_u64().unwrap_or(0) as u16;
        Ok((status, answer["body"].as_str().unwrap_or_default().to_owned()))
    }));
}
