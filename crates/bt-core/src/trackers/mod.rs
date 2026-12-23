//! Trackers (spec §9.6; Figma 2.24–2.25, 2.44–2.45, 3.57, 7.55–7.59): keep a novel's status, chapter, score and
//! dates on the reader's lists elsewhere. Modelled on Mihon's tracker (Apache-2.0, see NOTICE).
//!
//! Everything here is stateless HTTP plus the `book_tracks` table. Sign-in runs on the platform; the app keeps
//! tokens sealed and passes an [`Auth`] to each call. Network calls never hold the store lock: the FFI reads a
//! [`Track`], calls the service, then writes the result back.
//!
//! Outbox: reading a chapter marks the novel's links dirty with `not_before` = now + the Undo window
//! ([`Store::tracks_chapter_read`]); a flush pushes what is due. Offline marks stay dirty until a flush succeeds.

pub mod anilist;
pub mod hardcover;
pub mod hoshika;
pub mod mal;
pub mod mangabaka;
pub mod novelupdates;
pub mod novilist;

use std::sync::LazyLock;
use std::time::Duration;

use rusqlite::{OptionalExtension, params};
use serde_json::Value;

use crate::storage::{Result, Store, now};

/// Every service, in the order the app lists them.
pub const SERVICES: &[&str] = &["anilist", "myanimelist", "mangabaka", "novilist", "novelupdates", "hardcover", "hoshika"];

/// Seconds a mark waits before it is sent, so Undo (3.57) can take it back.
pub const UNDO_SECS: i64 = 6;

pub(crate) const USER_AGENT: &str =
    concat!("Booktale/", env!("CARGO_PKG_VERSION"), " (Android; https://github.com/kmhmubin/booktale)");

pub(crate) static CLIENT: LazyLock<reqwest::blocking::Client> = LazyLock::new(|| {
    reqwest::blocking::Client::builder()
        .timeout(Duration::from_secs(30))
        .user_agent(USER_AGENT)
        .build()
        .expect("TLS backend available")
});

/// Two-way sync (as Mihon/Komikku do on refresh): given the chapter read in Booktale and each list's chapter,
/// returns (chapter to mark read through here, 0 = none; the chapter lists behind should move to). A list ahead
/// only pulls Booktale forward when `pull` is on; nothing ever moves back.
pub fn plan_sync(local: f64, remotes: &[f64], pull: bool) -> (u32, f64) {
    let ahead = remotes.iter().copied().fold(0.0, f64::max);
    if pull && ahead.floor() > local {
        (ahead.floor() as u32, ahead.floor())
    } else {
        (0, local)
    }
}

#[test]
fn sync_plan() {
    // A list ahead pulls Booktale forward, and the others follow.
    assert_eq!(plan_sync(10.0, &[25.0, 12.0], true), (25, 25.0));
    // Pull off: lists behind still get Booktale's chapter.
    assert_eq!(plan_sync(10.0, &[25.0, 4.0], false), (0, 10.0));
    // Booktale ahead: nothing to mark here.
    assert_eq!(plan_sync(30.0, &[25.0], true), (0, 30.0));
    // A half chapter on a list doesn't count as read here.
    assert_eq!(plan_sync(12.0, &[12.5], true), (0, 12.0));
}

/// A request made from a real browser page instead of reqwest (NovelUpdates: Cloudflare challenges plain clients).
#[derive(Debug, Clone, Default)]
pub struct WebRequest {
    pub method: String,
    pub url: String,
    /// Urlencoded body for POST.
    pub form: Vec<(String, String)>,
    /// The account's cookies, "a=1; b=2".
    pub cookie: String,
}

/// Status and body; `Err` is a transport failure ("challenge" when the site's check needs the person).
pub type WebFetch = Box<dyn Fn(WebRequest) -> std::result::Result<(u16, String), String> + Send + Sync>;

static WEB: std::sync::RwLock<Option<WebFetch>> = std::sync::RwLock::new(None);

/// Installed by the app at start (a hidden WebView). Replaces any earlier one (hot restart).
pub fn set_web_fetch(f: WebFetch) {
    *WEB.write().unwrap_or_else(|e| e.into_inner()) = Some(f);
}

/// Through the browser hook when installed; `None` when the app gave none (tests, desktop).
pub(crate) fn web_fetch(req: WebRequest) -> Option<TrackResult<(u16, String)>> {
    let guard = WEB.read().unwrap_or_else(|e| e.into_inner());
    let f = guard.as_ref()?;
    Some(f(req).map_err(|e| match e.as_str() {
        "challenge" => TrackError::SignIn,
        // The browser's own words: net::ERR_INTERNET_DISCONNECTED, ERR_NAME_NOT_RESOLVED, …, and the page
        // script's "TypeError: Failed to fetch".
        e if e.contains("ERR_") || e.contains("Failed to fetch") => TrackError::Net(OFFLINE.into()),
        _ => TrackError::Net(e),
    }))
}

/// Booktale's statuses (2.24c). Each service maps them to its own; ones it lacks fall back to the nearest.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Default)]
pub enum Status {
    #[default]
    Reading,
    Planning,
    Completed,
    OnHold,
    Dropped,
    Rereading,
}

impl Status {
    pub fn code(self) -> &'static str {
        match self {
            Status::Reading => "reading",
            Status::Planning => "planning",
            Status::Completed => "completed",
            Status::OnHold => "on_hold",
            Status::Dropped => "dropped",
            Status::Rereading => "rereading",
        }
    }
    pub fn parse(s: &str) -> Status {
        match s {
            "planning" => Status::Planning,
            "completed" => Status::Completed,
            "on_hold" => Status::OnHold,
            "dropped" => Status::Dropped,
            "rereading" => Status::Rereading,
            _ => Status::Reading,
        }
    }
}

/// A novel's entry on one service.
#[derive(Debug, Clone, PartialEq, Default)]
pub struct Track {
    pub service: String,
    /// The series on the service (MAL manga id, AniList media id, NovelUpdates series id…).
    pub remote_id: String,
    /// The reader's list row when the service has its own id for it (AniList list entry, Hardcover user_book);
    /// "" otherwise or before it exists.
    pub entry_id: String,
    pub title: String,
    pub url: String,
    pub status: Status,
    /// Last chapter read.
    pub chapter: f64,
    /// Chapters the service knows of; 0 = unknown.
    pub total: u32,
    /// 0–100 on every service (0 = no score); each converts to its own scale.
    pub score: f64,
    /// `YYYY-MM-DD`, "" = not set.
    pub started: String,
    pub finished: String,
    pub private: bool,
}

/// A search result (2.25).
#[derive(Debug, Clone, PartialEq, Default)]
pub struct Hit {
    pub remote_id: String,
    pub title: String,
    pub cover: String,
    /// "Light Novel · 2018 · Ongoing".
    pub detail: String,
    pub total: u32,
    pub url: String,
}

/// The signed-in account.
#[derive(Debug, Clone, PartialEq, Default)]
pub struct Me {
    pub id: String,
    pub name: String,
    /// How scores are picked: "10" (whole 1–10), "10.5" (halves), "100", "5", "3", "stars" (½–5), or "step:N"
    /// (0–100 in steps of N), "none".
    pub scale: String,
}

/// Tokens from sign-in or a refresh.
#[derive(Debug, Clone, PartialEq, Default)]
pub struct Tokens {
    pub access: String,
    /// "" when the service has none (AniList, NoviList: a year-long token).
    pub refresh: String,
    /// Unix seconds; 0 = unknown.
    pub expires_at: i64,
}

/// How a call reaches the account: a bearer token, or for NovelUpdates the site's cookie (`token`) and the
/// WebView's User-Agent (`agent`). `user_id` is the account id from [`me`] where a service needs it.
#[derive(Debug, Clone, Default)]
pub struct Auth {
    pub token: String,
    pub user_id: String,
    pub agent: String,
}

#[derive(Debug, PartialEq)]
pub enum TrackError {
    /// Refused: sign in again (7.58).
    SignIn,
    Net(String),
    /// Too many requests: wait this many seconds.
    Busy(u64),
}

impl std::fmt::Display for TrackError {
    fn fmt(&self, f: &mut std::fmt::Formatter) -> std::fmt::Result {
        match self {
            TrackError::SignIn => write!(f, "signin"),
            TrackError::Net(m) => write!(f, "{m}"),
            TrackError::Busy(s) => write!(f, "busy:{s}"),
        }
    }
}

pub type TrackResult<T> = std::result::Result<T, TrackError>;

/// What a reader sees when the phone can't reach a service (instead of the HTTP library's own words).
pub const OFFLINE: &str = "No internet connection. Check it and try again.";

pub(crate) fn net(e: reqwest::Error) -> TrackError {
    TrackError::Net(if e.is_timeout() {
        "It took too long.".into()
    } else if e.is_connect() || e.is_request() {
        OFFLINE.into() // no network, DNS failed, or the connection dropped mid-request
    } else {
        e.to_string()
    })
}

/// Send, mapping 401/403 to sign-in and 429 to busy. 404 passes through for "not on the list".
pub(crate) fn send(req: reqwest::blocking::RequestBuilder, name: &str) -> TrackResult<reqwest::blocking::Response> {
    let res = req.send().map_err(net)?;
    match res.status().as_u16() {
        200..=299 | 404 => Ok(res),
        401 | 403 => Err(TrackError::SignIn),
        429 => {
            let secs = res.headers().get("retry-after").and_then(|v| v.to_str().ok()?.trim().parse::<u64>().ok());
            Err(TrackError::Busy(secs.unwrap_or(60).clamp(5, 3600)))
        }
        s => Err(TrackError::Net(format!("{name} answered {s}{}", reason(res)))),
    }
}

/// ": <the service's own error>" from an error body, so a refusal can be told apart (OAuth `error`, GraphQL
/// `errors[0].message`, NoviList's `code`), or "." when there is none.
fn reason(res: reqwest::blocking::Response) -> String {
    let body = res.text().unwrap_or_default();
    let v: Value = serde_json::from_str(&body).unwrap_or(Value::Null);
    let pick = |p: &str| v.pointer(p).and_then(Value::as_str).filter(|x| !x.is_empty()).map(str::to_owned);
    let msg = pick("/error_description")
        .or_else(|| pick("/errors/0/message"))
        .or_else(|| pick("/message"))
        .or_else(|| pick("/error"))
        .map(|m| match pick("/code") {
            Some(c) => format!("{m} ({c})"),
            None => m,
        });
    match msg {
        Some(m) => format!(": {}", m.chars().take(200).collect::<String>()),
        None => ".".into(),
    }
}

pub(crate) fn json(res: reqwest::blocking::Response) -> TrackResult<Value> {
    let bytes = res.bytes().map_err(net)?;
    serde_json::from_slice(&bytes).map_err(|e| TrackError::Net(format!("Unexpected answer: {e}")))
}

/// Attach `body` as JSON (reqwest's `json` feature isn't built in).
pub(crate) fn with_json(req: reqwest::blocking::RequestBuilder, body: &Value) -> reqwest::blocking::RequestBuilder {
    req.header("Content-Type", "application/json").body(body.to_string())
}

/// A GraphQL call; errors in the body become [`TrackError`] (an auth error means sign in again).
pub(crate) fn graphql(url: &str, name: &str, auth: Option<&str>, query: &str, vars: Value) -> TrackResult<Value> {
    let mut req = with_json(CLIENT.post(url), &serde_json::json!({ "query": query, "variables": vars }));
    if let Some(t) = auth {
        req = req.bearer_auth(t);
    }
    let res = send(req, name)?;
    let status = res.status().as_u16();
    let body = json(res)?;
    if let Some(errs) = body.get("errors").and_then(Value::as_array).filter(|e| !e.is_empty()) {
        let msg = errs[0].get("message").and_then(Value::as_str).unwrap_or("error").to_owned();
        let code = errs[0].pointer("/extensions/code").and_then(Value::as_str).unwrap_or_default();
        let lower = msg.to_ascii_lowercase();
        if lower.contains("invalid token") || lower.contains("unauthorized") || code.contains("AUTH") || code.contains("TOKEN") {
            return Err(TrackError::SignIn);
        }
        // AniList answers a missing list entry with 404 + "Not Found."; callers read `data` as null.
        if status != 404 && body.get("data").is_none_or(Value::is_null) {
            return Err(TrackError::Net(format!("{name}: {msg}")));
        }
    }
    Ok(body.get("data").cloned().unwrap_or(Value::Null))
}

/// OAuth 2 token endpoint: authorization code (+ PKCE verifier) or refresh.
pub(crate) fn token(url: &str, name: &str, form: &[(&str, &str)]) -> TrackResult<Tokens> {
    let res = CLIENT.post(url).form(form).send().map_err(net)?;
    let status = res.status().as_u16();
    if !(200..300).contains(&status) {
        let why = reason(res);
        // A used, expired or revoked code/refresh token: sign in again. Anything else (a wrong redirect or client)
        // keeps the service's words so it can be fixed.
        if why.contains("invalid_grant") || why == "." && (status == 400 || status == 401) {
            return Err(TrackError::SignIn);
        }
        return Err(TrackError::Net(format!("{name} answered {status}{why}")));
    }
    let v = json(res)?;
    let access = v["access_token"].as_str().unwrap_or_default().to_owned();
    if access.is_empty() {
        return Err(TrackError::SignIn);
    }
    let expires_in = v["expires_in"].as_i64().unwrap_or(0);
    Ok(Tokens {
        access,
        refresh: v["refresh_token"].as_str().unwrap_or_default().to_owned(),
        expires_at: if expires_in > 0 { now() + expires_in } else { 0 },
    })
}

pub(crate) fn s(v: &Value) -> String {
    match v {
        Value::String(s) => s.clone(),
        Value::Number(n) => n.to_string(),
        _ => String::new(),
    }
}

/// `{year, month, day}` → `YYYY-MM-DD` ("" when there's no full date).
pub(crate) fn from_fuzzy(v: &Value) -> String {
    match (v["year"].as_i64(), v["month"].as_i64(), v["day"].as_i64()) {
        (Some(y), Some(m), Some(d)) => format!("{y:04}-{m:02}-{d:02}"),
        _ => String::new(),
    }
}

/// `YYYY-MM-DD` → `{year, month, day}`; "" clears it.
pub(crate) fn to_fuzzy(d: &str) -> Value {
    let p: Vec<i64> = d.split('-').filter_map(|x| x.parse().ok()).collect();
    if p.len() == 3 {
        serde_json::json!({ "year": p[0], "month": p[1], "day": p[2] })
    } else {
        serde_json::json!({ "year": null, "month": null, "day": null })
    }
}

/// The date part of an ISO timestamp or date.
pub(crate) fn day(v: &Value) -> String {
    v.as_str().map(|s| s.chars().take(10).collect()).unwrap_or_default()
}

/// The year of a date or timestamp.
pub(crate) fn year(v: &Value) -> String {
    s(v).chars().take(4).collect()
}

/// "Light Novel · 2018 · Ongoing", skipping blanks.
pub(crate) fn detail(parts: &[&str]) -> String {
    parts.iter().filter(|p| !p.is_empty()).copied().collect::<Vec<_>>().join(" · ")
}

/// "light_novel" / "RELEASING" → "Light novel" / "Releasing".
pub(crate) fn words(s: &str) -> String {
    let s = s.replace('_', " ").to_lowercase();
    let mut c = s.chars();
    c.next().map(|f| f.to_uppercase().chain(c).collect()).unwrap_or_default()
}

fn unknown(service: &str) -> TrackError {
    TrackError::Net(format!("Unknown tracker {service}."))
}

/// Finish sign-in: the code from the redirect → tokens. (AniList's token comes in the redirect itself.)
/// `secret` goes along only when the service registered Booktale as a confidential client (Hoshika).
pub fn exchange(service: &str, client_id: &str, secret: &str, code: &str, verifier: &str, redirect: &str) -> TrackResult<Tokens> {
    let mut form = vec![
        ("grant_type", "authorization_code"),
        ("client_id", client_id),
        ("code", code),
        ("code_verifier", verifier),
        ("redirect_uri", redirect),
    ];
    if !secret.is_empty() {
        form.push(("client_secret", secret));
    }
    match service {
        "hoshika" => token(hoshika::TOKEN, "Hoshika", &form),
        "myanimelist" => token(mal::TOKEN, "MyAnimeList", &form),
        "mangabaka" => token(mangabaka::TOKEN, "MangaBaka", &form),
        "novilist" => token(novilist::TOKEN, "NoviList", &form),
        "hardcover" => token(hardcover::TOKEN, "Hardcover", &form),
        _ => Err(unknown(service)),
    }
}

/// A new access token from a refresh token. Refresh tokens rotate: keep the new one, never reuse the old.
pub fn refresh(service: &str, client_id: &str, secret: &str, refresh: &str) -> TrackResult<Tokens> {
    let mut form = vec![("grant_type", "refresh_token"), ("client_id", client_id), ("refresh_token", refresh)];
    if !secret.is_empty() {
        form.push(("client_secret", secret));
    }
    let mut t = match service {
        "hoshika" => token(hoshika::TOKEN, "Hoshika", &form),
        "myanimelist" => token(mal::TOKEN, "MyAnimeList", &form),
        "mangabaka" => token(mangabaka::TOKEN, "MangaBaka", &form),
        "hardcover" => token(hardcover::TOKEN, "Hardcover", &form),
        _ => Err(TrackError::SignIn), // no refresh: sign in again
    }?;
    if t.refresh.is_empty() {
        t.refresh = refresh.to_owned();
    }
    Ok(t)
}

pub fn me(service: &str, auth: &Auth) -> TrackResult<Me> {
    match service {
        "anilist" => anilist::me(auth),
        "myanimelist" => mal::me(auth),
        "mangabaka" => mangabaka::me(auth),
        "hoshika" => hoshika::me(auth),
        "novilist" => novilist::me(auth),
        "hardcover" => hardcover::me(auth),
        "novelupdates" => novelupdates::me(auth),
        _ => Err(unknown(service)),
    }
}

/// Novels matching `query` (light novels and web novels only where the service mixes in manga).
pub fn search(service: &str, auth: &Auth, query: &str) -> TrackResult<Vec<Hit>> {
    match service {
        "anilist" => anilist::search(auth, query),
        "myanimelist" => mal::search(auth, query),
        "mangabaka" => mangabaka::search(auth, query),
        "hoshika" => hoshika::search(auth, query),
        "novilist" => novilist::search(auth, query),
        "hardcover" => hardcover::search(auth, query),
        "novelupdates" => novelupdates::search(auth, query),
        _ => Err(unknown(service)),
    }
}

/// The reader's entry for `remote_id`, or `None` when it isn't on their list. Title, total and url are filled
/// either way when the service gives them.
pub fn fetch(service: &str, auth: &Auth, remote_id: &str) -> TrackResult<Option<Track>> {
    match service {
        "anilist" => anilist::fetch(auth, remote_id),
        "myanimelist" => mal::fetch(auth, remote_id),
        "mangabaka" => mangabaka::fetch(auth, remote_id),
        "hoshika" => hoshika::fetch(auth, remote_id),
        "novilist" => novilist::fetch(auth, remote_id),
        "hardcover" => hardcover::fetch(auth, remote_id),
        "novelupdates" => novelupdates::fetch(auth, remote_id),
        _ => Err(unknown(service)),
    }
}

/// Write `t` to the reader's list (adding it when new). Returns it with `entry_id` filled.
pub fn save(auth: &Auth, t: &Track) -> TrackResult<Track> {
    match t.service.as_str() {
        "anilist" => anilist::save(auth, t),
        "myanimelist" => mal::save(auth, t),
        "mangabaka" => mangabaka::save(auth, t),
        "hoshika" => hoshika::save(auth, t),
        "novilist" => novilist::save(auth, t),
        "hardcover" => hardcover::save(auth, t),
        "novelupdates" => novelupdates::save(auth, t),
        s => Err(unknown(s)),
    }
}

/// Take the entry off the reader's list (2.24g, "also remove from" option). NoviList has no delete.
pub fn remove(auth: &Auth, t: &Track) -> TrackResult<()> {
    match t.service.as_str() {
        "anilist" => anilist::remove(auth, t),
        "myanimelist" => mal::remove(auth, t),
        "mangabaka" => mangabaka::remove(auth, t),
        "hoshika" => hoshika::remove(auth, t),
        "hardcover" => hardcover::remove(auth, t),
        "novelupdates" => novelupdates::remove(auth, t),
        "novilist" => Ok(()),
        s => Err(unknown(s)),
    }
}

/// Link a novel (2.25): copy the reader's existing entry in when there is one, otherwise start one at
/// `chapter` (Reading when any chapter is read, else Plan to Read). Mihon's `bind`.
pub fn link(auth: &Auth, hit_service: &str, remote_id: &str, chapter: f64, private: bool, today: &str) -> TrackResult<Track> {
    let mut t = match fetch(hit_service, auth, remote_id)? {
        Some(existing) => {
            let mut t = existing;
            // Never backwards: only raise the remote chapter.
            if chapter > t.chapter && t.status != Status::Completed {
                t.chapter = chapter;
                if t.status == Status::Planning {
                    t.status = Status::Reading;
                }
            }
            t
        }
        None => Track {
            service: hit_service.to_owned(),
            remote_id: remote_id.to_owned(),
            status: if chapter > 0.0 { Status::Reading } else { Status::Planning },
            chapter,
            started: if chapter > 0.0 { today.to_owned() } else { String::new() },
            private,
            ..Track::default()
        },
    };
    if private {
        t.private = true;
    }
    let saved = save(auth, &t)?;
    t.entry_id = saved.entry_id;
    if t.title.is_empty() {
        t.title = saved.title;
    }
    Ok(t)
}

// ── book_tracks ─────────────────────────────────────────────────────────

/// A link with its outbox state.
#[derive(Debug, Clone, PartialEq, Default)]
pub struct BookTrack {
    pub book_id: i64,
    pub track: Track,
    /// A change not sent yet.
    pub dirty: bool,
    /// Why the last send failed ("" when it didn't; "signin" = sign in again).
    pub problem: String,
}

const COLS: &str = "book_id, service, remote_id, entry_id, title, url, status, chapter, total, score, started, finished, private, dirty, problem";

fn row(r: &rusqlite::Row) -> rusqlite::Result<BookTrack> {
    Ok(BookTrack {
        book_id: r.get(0)?,
        track: Track {
            service: r.get(1)?,
            remote_id: r.get(2)?,
            entry_id: r.get(3)?,
            title: r.get(4)?,
            url: r.get(5)?,
            status: Status::parse(&r.get::<_, String>(6)?),
            chapter: r.get(7)?,
            total: r.get(8)?,
            score: r.get(9)?,
            started: r.get(10)?,
            finished: r.get(11)?,
            private: r.get(12)?,
        },
        dirty: r.get(13)?,
        problem: r.get(14)?,
    })
}

/// Raise `t` to `chapter` the way reading does: Reading (start date on the first chapter), Completed with a
/// finish date at the last known chapter. Rereading and Completed are left alone. Never lowers the chapter.
pub fn advance(t: &mut Track, chapter: f64, today: &str) -> bool {
    if chapter <= t.chapter {
        return false;
    }
    t.chapter = chapter;
    if t.status != Status::Rereading && t.status != Status::Completed {
        t.status = Status::Reading;
        if t.started.is_empty() {
            t.started = today.to_owned();
        }
    }
    if t.total > 0 && chapter >= t.total as f64 && t.status != Status::Completed {
        t.status = Status::Completed;
        if t.finished.is_empty() {
            t.finished = today.to_owned();
        }
    }
    true
}

impl Store {
    /// A novel's links, in [`SERVICES`] order.
    pub fn book_tracks(&self, book_id: i64) -> Result<Vec<BookTrack>> {
        let mut st = self.conn.prepare(&format!("SELECT {COLS} FROM book_tracks WHERE book_id = ?1"))?;
        let mut v = st.query_map([book_id], row)?.collect::<rusqlite::Result<Vec<_>>>()?;
        v.sort_by_key(|b| SERVICES.iter().position(|s| *s == b.track.service));
        Ok(v)
    }

    /// Services each novel is linked to, for the chips on the novel page (2.24).
    pub fn tracked_services(&self, book_id: i64) -> Result<Vec<String>> {
        Ok(self.book_tracks(book_id)?.into_iter().map(|b| b.track.service).collect())
    }

    /// Insert or replace a link. `dirty` = still to be sent; `not_before` delays the send (Undo window).
    pub fn put_book_track(&self, book_id: i64, t: &Track, dirty: bool, not_before: i64) -> Result<()> {
        self.conn.execute(
            "INSERT INTO book_tracks(book_id, service, remote_id, entry_id, title, url, status, chapter, total, score,
                 started, finished, private, dirty, not_before, synced_at, problem, undo)
             VALUES (?1, ?2, ?3, ?4, ?5, ?6, ?7, ?8, ?9, ?10, ?11, ?12, ?13, ?14, ?15, ?16, '', '')
             ON CONFLICT(book_id, service) DO UPDATE SET remote_id = ?3, entry_id = ?4, title = ?5, url = ?6,
                 status = ?7, chapter = ?8, total = ?9, score = ?10, started = ?11, finished = ?12, private = ?13,
                 dirty = ?14, not_before = ?15, synced_at = CASE WHEN ?14 THEN synced_at ELSE ?16 END,
                 problem = CASE WHEN ?14 THEN problem ELSE '' END, undo = CASE WHEN ?14 THEN undo ELSE '' END",
            params![
                book_id, t.service, t.remote_id, t.entry_id, t.title, t.url, t.status.code(), t.chapter, t.total,
                t.score, t.started, t.finished, t.private, dirty, not_before, now()
            ],
        )?;
        Ok(())
    }

    /// Stop tracking (2.24g): only the link goes; the remote list is left as it is.
    pub fn delete_book_track(&self, book_id: i64, service: &str) -> Result<()> {
        self.conn.execute("DELETE FROM book_tracks WHERE book_id = ?1 AND service = ?2", params![book_id, service])?;
        Ok(())
    }

    /// Chapter `chapter` (1-based) of a novel was read: raise every link that's behind, queue it after the Undo
    /// window and remember what it was for [`Store::undo_book_tracks`]. Returns the services that moved.
    pub fn tracks_chapter_read(&self, book_id: i64, chapter: f64, today: &str) -> Result<Vec<String>> {
        let mut moved = Vec::new();
        for mut b in self.book_tracks(book_id)? {
            let before = b.track.clone();
            if advance(&mut b.track, chapter, today) {
                self.put_book_track(book_id, &b.track, true, now() + UNDO_SECS)?;
                self.conn.execute(
                    "UPDATE book_tracks SET undo = ?3 WHERE book_id = ?1 AND service = ?2",
                    params![book_id, b.track.service, undo_json(&before)],
                )?;
                moved.push(b.track.service);
            }
        }
        Ok(moved)
    }

    /// Undo (3.57, 2.44): put back what [`Store::tracks_chapter_read`] changed, if it hasn't been sent yet.
    pub fn undo_book_tracks(&self, book_id: i64) -> Result<()> {
        let rows: Vec<(String, String)> = {
            let mut st = self.conn.prepare("SELECT service, undo FROM book_tracks WHERE book_id = ?1 AND undo != ''")?;
            st.query_map([book_id], |r| Ok((r.get(0)?, r.get(1)?)))?.collect::<rusqlite::Result<_>>()?
        };
        for (service, undo) in rows {
            let Ok(v) = serde_json::from_str::<Value>(&undo) else { continue };
            self.conn.execute(
                "UPDATE book_tracks SET status = ?3, chapter = ?4, started = ?5, finished = ?6, undo = '',
                     dirty = (synced_at = 0) WHERE book_id = ?1 AND service = ?2",
                params![
                    book_id,
                    service,
                    v["status"].as_str().unwrap_or("reading"),
                    v["chapter"].as_f64().unwrap_or(0.0),
                    v["started"].as_str().unwrap_or_default(),
                    v["finished"].as_str().unwrap_or_default()
                ],
            )?;
        }
        Ok(())
    }

    /// Links waiting to be sent whose Undo window has passed.
    /// Services with changes still to send, due now or later (in the Undo window, or waiting out "slow down").
    pub fn waiting_services(&self) -> Result<Vec<String>> {
        let mut st = self.conn.prepare("SELECT DISTINCT service FROM book_tracks WHERE dirty = 1 ORDER BY service")?;
        let v = st.query_map([], |r| r.get(0))?.collect::<rusqlite::Result<Vec<String>>>()?;
        Ok(v)
    }

    pub fn due_book_tracks(&self) -> Result<Vec<BookTrack>> {
        let mut st = self.conn.prepare(&format!(
            "SELECT {COLS} FROM book_tracks WHERE dirty = 1 AND not_before <= ?1 ORDER BY not_before"
        ))?;
        let v = st.query_map([now()], row)?.collect::<rusqlite::Result<Vec<_>>>()?;
        Ok(v)
    }

    /// After a send: clear the outbox mark, or keep it with the reason.
    pub fn book_track_sent(&self, book_id: i64, service: &str, entry_id: &str, problem: Option<&str>) -> Result<()> {
        match problem {
            None => self.conn.execute(
                "UPDATE book_tracks SET dirty = 0, undo = '', problem = '', synced_at = ?3,
                     entry_id = CASE WHEN ?4 = '' THEN entry_id ELSE ?4 END WHERE book_id = ?1 AND service = ?2",
                params![book_id, service, now(), entry_id],
            )?,
            // "busy:N": the service asked for N seconds' quiet; the change waits that long before it is due again.
            Some(p) => self.conn.execute(
                "UPDATE book_tracks SET problem = ?3, not_before = MAX(not_before, ?4) WHERE book_id = ?1 AND service = ?2",
                params![book_id, service, p, now() + p.strip_prefix("busy:").and_then(|n| n.parse::<i64>().ok()).unwrap_or(0)],
            )?,
        };
        Ok(())
    }

    /// "Get progress from trackers": chapters 1..=`n` read here too, and the place moved to the next one when
    /// it is behind. Never moves anything back.
    pub fn read_through(&self, book_id: i64, n: u32) -> Result<()> {
        if n == 0 || self.read_up_to(book_id)? >= n as f64 {
            return Ok(());
        }
        let tx = self.conn.unchecked_transaction()?;
        tx.execute(
            "UPDATE chapters SET is_read = 1, read_at = ?3 WHERE book_id = ?1 AND chapter_index < ?2 AND is_read = 0",
            params![book_id, n, now()],
        )?;
        let next: Option<i64> = tx
            .query_row(
                "SELECT id FROM chapters WHERE book_id = ?1 AND chapter_index <= ?2 ORDER BY chapter_index DESC LIMIT 1",
                params![book_id, n],
                |r| r.get(0),
            )
            .optional()?;
        if let Some(chapter_id) = next {
            tx.execute(
                "INSERT INTO reading_progress(book_id, chapter_id, furthest_chapter_index, updated_at) VALUES (?1, ?2, ?3, ?4)
                 ON CONFLICT(book_id) DO UPDATE SET furthest_chapter_index = MAX(furthest_chapter_index, ?3),
                     chapter_id = CASE WHEN furthest_chapter_index < ?3 THEN ?2 ELSE chapter_id END, updated_at = ?4",
                params![book_id, chapter_id, n as i64 - 1, now()],
            )?;
        }
        tx.commit()?;
        Ok(())
    }

    /// The 1-based chapter the reader is up to: the furthest chapter read to its end.
    pub fn read_up_to(&self, book_id: i64) -> Result<f64> {
        let n: Option<i64> = self
            .conn
            .query_row("SELECT furthest_chapter_index FROM reading_progress WHERE book_id = ?1", [book_id], |r| r.get(0))
            .optional()?;
        Ok(n.map_or(0.0, |n| (n + 1).max(0) as f64))
    }
}

fn undo_json(t: &Track) -> String {
    serde_json::json!({ "status": t.status.code(), "chapter": t.chapter, "started": t.started, "finished": t.finished })
        .to_string()
}

#[cfg(test)]
mod tests {
    use super::*;

    fn store() -> (tempfile::TempDir, Store) {
        let dir = tempfile::tempdir().unwrap();
        let s = Store::open(dir.path()).unwrap();
        s.conn
            .execute("INSERT INTO books(id, book_key, title, added_at, updated_at) VALUES (1, 'k', 'T', 0, 0)", [])
            .unwrap();
        (dir, s)
    }

    #[test]
    fn advance_moves_status_and_dates() {
        let mut t = Track { status: Status::Planning, total: 3, ..Track::default() };
        assert!(advance(&mut t, 1.0, "2026-12-23"));
        assert_eq!((t.status, t.started.as_str()), (Status::Reading, "2026-12-23"));
        assert!(!advance(&mut t, 1.0, "2026-12-24"), "never backwards or sideways");
        assert!(advance(&mut t, 3.0, "2026-12-25"));
        assert_eq!((t.status, t.finished.as_str()), (Status::Completed, "2026-12-25"));
        let mut r = Track { status: Status::Rereading, total: 3, chapter: 1.0, ..Track::default() };
        advance(&mut r, 2.0, "x");
        assert_eq!(r.status, Status::Rereading);
    }

    #[test]
    fn unreachable_reads_as_offline() {
        let e = reqwest::blocking::get("http://127.0.0.1:9/").unwrap_err();
        assert_eq!(net(e).to_string(), OFFLINE);
    }

    #[test]
    fn chapter_read_queues_and_undo_restores() {
        let (_d, s) = store();
        let t = Track { service: "anilist".into(), remote_id: "9".into(), chapter: 4.0, ..Track::default() };
        s.put_book_track(1, &t, false, 0).unwrap();
        assert_eq!(s.tracks_chapter_read(1, 5.0, "2026-12-23").unwrap(), vec!["anilist"]);
        assert_eq!(s.tracks_chapter_read(1, 3.0, "2026-12-23").unwrap(), Vec::<String>::new());
        let b = &s.book_tracks(1).unwrap()[0];
        assert!(b.dirty && b.track.chapter == 5.0);
        assert!(s.due_book_tracks().unwrap().is_empty(), "held for the Undo window");
        s.undo_book_tracks(1).unwrap();
        let b = &s.book_tracks(1).unwrap()[0];
        assert_eq!(b.track.chapter, 4.0);
        assert!(!b.dirty, "it was synced before, so nothing is left to send");
        s.tracks_chapter_read(1, 6.0, "d").unwrap();
        s.conn.execute("UPDATE book_tracks SET not_before = 0", []).unwrap();
        assert_eq!(s.due_book_tracks().unwrap().len(), 1);
        s.book_track_sent(1, "anilist", "", Some("Network unreachable")).unwrap();
        assert_eq!(s.due_book_tracks().unwrap().len(), 1, "offline: still due, retried next time");
        s.book_track_sent(1, "anilist", "", Some("busy:60")).unwrap();
        assert!(s.due_book_tracks().unwrap().is_empty(), "slow down: waits the minute out");
        assert_eq!(s.waiting_services().unwrap(), vec!["anilist"], "but is still waiting to be sent");
        s.book_track_sent(1, "anilist", "77", None).unwrap();
        assert!(s.waiting_services().unwrap().is_empty());
        let b = &s.book_tracks(1).unwrap()[0];
        assert!(!b.dirty && b.track.entry_id == "77");
    }

    #[test]
    fn read_through_only_moves_forward() {
        let (_d, s) = store();
        for i in 0..5 {
            s.conn
                .execute("INSERT INTO chapters(book_id, chapter_index, title) VALUES (1, ?1, 'c')", [i])
                .unwrap();
        }
        s.read_through(1, 3).unwrap();
        let read: i64 = s.conn.query_row("SELECT COUNT(*) FROM chapters WHERE is_read = 1", [], |r| r.get(0)).unwrap();
        assert_eq!((read, s.read_up_to(1).unwrap()), (3, 3.0));
        s.read_through(1, 1).unwrap();
        assert_eq!(s.read_up_to(1).unwrap(), 3.0, "never back");
    }

    #[test]
    fn fuzzy_dates_round_trip() {
        assert_eq!(from_fuzzy(&to_fuzzy("2026-01-03")), "2026-01-03");
        assert_eq!(to_fuzzy("")["year"], Value::Null);
    }
}
