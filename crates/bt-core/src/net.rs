//! HTTP for sources. Step 1 of the challenge ladder (spec §9.1): plain request, typed challenge error.

use std::fmt;
use std::collections::HashMap;
use std::sync::{LazyLock, Mutex};
use std::time::{Duration, Instant};

/// URL parsing for callers (source host checks).
pub use reqwest::Url;

/// Browser-like User-Agent for plain requests. Replays after a WebView solve must use the WebView's own UA.
pub const DEFAULT_USER_AGENT: &str =
    "Mozilla/5.0 (Linux; Android 13; Mobile) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Mobile Safari/537.36";

// ponytail: one blocking client (shared connection pool); async when the UI needs parallel fetches.
static CLIENT: LazyLock<reqwest::blocking::Client> = LazyLock::new(|| {
    reqwest::blocking::Client::builder()
        .timeout(Duration::from_secs(30))
        .build()
        .expect("TLS backend available")
});

#[derive(Debug)]
pub struct Page {
    pub status: u16,
    pub final_url: String,
    pub body: String,
}

#[derive(Debug, PartialEq)]
pub enum FetchError {
    /// The site wants a browser check (Cloudflare). Open it in a WebView, then retry.
    ChallengeRequired { url: String },
    /// Any other non-success status.
    Http { url: String, status: u16 },
    /// The site took longer than the client timeout: up but not answering.
    Timeout { url: String },
    /// No connection (DNS, refused, offline).
    Network(String),
}

impl fmt::Display for FetchError {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        match self {
            Self::ChallengeRequired { url } => write!(f, "browser check required for {url}"),
            Self::Http { url, status } => write!(f, "HTTP {status} for {url}"),
            Self::Timeout { url } => write!(f, "timed out: {url}"),
            Self::Network(e) => write!(f, "network error: {e}"),
        }
    }
}

impl std::error::Error for FetchError {}

/// Cloudflare challenge = 403/503 **and** Cloudflare's own signal (`cf-mitigated: challenge`)
/// or a challenge-page marker. The status gate avoids false positives on prose that says "just a moment".
pub fn is_challenge(status: u16, cf_mitigated: Option<&str>, body: &str) -> bool {
    if status != 403 && status != 503 {
        return false;
    }
    if cf_mitigated.is_some_and(|v| v.eq_ignore_ascii_case("challenge")) {
        return true;
    }
    const MARKERS: &[&str] = &[
        "cf-browser-verification",
        "cf_chl_opt",
        "challenge-platform",
        "challenges.cloudflare.com",
        "cf-turnstile",
        "<title>just a moment",
    ];
    let lower = body.to_ascii_lowercase();
    MARKERS.iter().any(|m| lower.contains(m))
}

/// Cookie and User-Agent per host from a passed browser check, replayed on every request to that host (or its
/// subdomains) that brings no cookie of its own. Cloudflare ties clearance to the UA, so both travel together.
static CLEARANCE: LazyLock<Mutex<HashMap<String, (String, String)>>> = LazyLock::new(Mutex::default);

pub fn set_clearance(host: &str, cookie: &str, user_agent: &str) {
    CLEARANCE
        .lock()
        .unwrap_or_else(|e| e.into_inner())
        .insert(host.trim_start_matches("www.").to_owned(), (cookie.to_owned(), user_agent.to_owned()));
}

/// Forget a host's clearance (Clear Cookies, Figma 5.31).
pub fn remove_clearance(host: &str) {
    CLEARANCE.lock().unwrap_or_else(|e| e.into_inner()).remove(host.trim_start_matches("www."));
}

fn clearance(url: &str) -> Option<(String, String)> {
    let host = Url::parse(url).ok()?.host_str()?.to_owned();
    let all = CLEARANCE.lock().unwrap_or_else(|e| e.into_inner());
    all.iter().find(|(h, _)| host == **h || host.ends_with(&format!(".{h}"))).map(|(_, v)| v.clone())
}

/// The value of cookie `name` among those kept for `url`'s host (a sign-in), for sites that copy a token from a
/// cookie into a header (an access token).
pub fn cookie(url: &str, name: &str) -> Option<String> {
    let (all, _) = clearance(url)?;
    all.split(';').find_map(|kv| {
        let (k, v) = kv.trim().split_once('=')?;
        (k == name).then(|| v.to_owned())
    })
}

/// Pages rendered by the app's browser (hidden WebView) for plugins whose sites build the text by script behind a
/// check: the app puts the page here, then retries; the plugin's next `bt.http.render` reads it.
/// Pages stay two minutes, so a call that renders several (a novel, then its chapters) finds the earlier ones
/// on each retry.
static RENDERED: LazyLock<Mutex<HashMap<String, (Instant, String)>>> = LazyLock::new(Mutex::default);
const RENDERED_FOR: Duration = Duration::from_secs(120);

pub fn set_rendered(url: &str, html: &str) {
    let mut all = RENDERED.lock().unwrap_or_else(|e| e.into_inner());
    all.retain(|_, (at, _)| at.elapsed() < RENDERED_FOR);
    all.insert(url.to_owned(), (Instant::now(), html.to_owned()));
}

/// The rendered page for `url`, while fresh.
pub fn rendered(url: &str) -> Option<String> {
    let all = RENDERED.lock().unwrap_or_else(|e| e.into_inner());
    all.get(url).filter(|(at, _)| at.elapsed() < RENDERED_FOR).map(|(_, html)| html.clone())
}

/// Pages the app's browser fetched because the site turns away every plain request, a passed check's cookies
/// included (it ties them to the browser): `get` answers from here. Kept like [RENDERED], apart from it because
/// those hold only the part a plugin asked for.
static FETCHED: LazyLock<Mutex<HashMap<String, (Instant, String)>>> = LazyLock::new(Mutex::default);

pub fn set_fetched(url: &str, html: &str) {
    let mut all = lock(&FETCHED);
    all.retain(|_, (at, _)| at.elapsed() < RENDERED_FOR);
    all.insert(url.to_owned(), (Instant::now(), html.to_owned()));
}

fn fetched(url: &str) -> Option<Raw> {
    let html = lock(&FETCHED).get(url).filter(|(at, _)| at.elapsed() < RENDERED_FOR)?.1.clone();
    Some(Raw { status: 200, final_url: url.to_owned(), bytes: html.into_bytes(), charset: None })
}

static MOVED: LazyLock<Mutex<HashMap<String, String>>> = LazyLock::new(Mutex::default);

/// A source's site moved (Figma 5.30): requests to host `from` go to origin `to` (`https://new.example`)
/// instead; `None` puts it back. Novel and chapter addresses keep the old host, so the library stays the same.
pub fn set_moved(from: &str, to: Option<&str>) {
    let mut all = MOVED.lock().unwrap_or_else(|e| e.into_inner());
    let from = from.trim_start_matches("www.").to_owned();
    match to {
        Some(to) => {
            all.insert(from, to.to_owned());
        }
        None => {
            all.remove(&from);
        }
    }
}

/// `url` on its site's new address, when that site moved.
pub fn moved(url: &str) -> String {
    let Ok(mut u) = Url::parse(url) else { return url.to_owned() };
    let host = u.host_str().unwrap_or_default().trim_start_matches("www.").to_owned();
    let to = MOVED.lock().unwrap_or_else(|e| e.into_inner()).get(&host).and_then(|t| Url::parse(t).ok());
    let Some(to) = to else { return url.to_owned() };
    if u.set_scheme(to.scheme()).is_err() || u.set_host(to.host_str()).is_err() || u.set_port(to.port()).is_err() {
        return url.to_owned();
    }
    u.into()
}

/// Minimum gap between requests to one host.
const HOST_GAP: Duration = Duration::from_millis(350);
static LAST: LazyLock<Mutex<HashMap<String, Instant>>> = LazyLock::new(Mutex::default);

static RATE: LazyLock<Mutex<HashMap<String, Duration>>> = LazyLock::new(Mutex::default);

/// A source's own gap between requests to its host (plugin `rate`, ms), instead of `HOST_GAP`.
pub fn set_rate(host: &str, ms: u64) {
    RATE.lock().unwrap_or_else(|e| e.into_inner()).insert(host.to_owned(), Duration::from_millis(ms));
}

/// Wait until the host's gap has passed since the last request to `url`'s host, then book this one.
fn pace(url: &str) {
    let host = Url::parse(url).ok().and_then(|u| u.host_str().map(str::to_owned)).unwrap_or_default();
    let gap = RATE.lock().unwrap_or_else(|e| e.into_inner()).get(&host).copied().unwrap_or(HOST_GAP);
    let wait = {
        let mut last = LAST.lock().unwrap_or_else(|e| e.into_inner());
        let now = Instant::now();
        let at = last.get(&host).map_or(now, |t| (*t + gap).max(now));
        last.insert(host, at);
        at - now
    };
    std::thread::sleep(wait);
}

/// GET `url`. `cookie` is a ready `Cookie:` header value (e.g. saved `cf_clearance=...`).
/// Paced per host; a 429 is retried up to three times, each after the site's `Retry-After` (at most 10 s): busy sites
/// answer one to about every other request, however far apart they come.
pub fn get(url: &str, cookie: Option<&str>, user_agent: &str) -> Result<Page, FetchError> {
    send(url, cookie, user_agent, Body::None).map(Raw::page)
}

/// POST `form` (urlencoded) to `url`, like `get` otherwise: a site's search form.
pub fn post_form(url: &str, form: &[(String, String)], user_agent: &str) -> Result<Page, FetchError> {
    send(url, None, user_agent, Body::Form(form)).map(Raw::page)
}

/// Any request a site's API needs (a JSON POST, gRPC-web): `headers` replace the defaults, `data` is the body
/// (empty: none). Returns the reply's bytes and charset; paced, cleared and retried like `get`.
pub fn request(
    url: &str,
    method: &str,
    headers: &[(String, String)],
    data: &[u8],
    user_agent: &str,
) -> Result<(Vec<u8>, Option<String>), FetchError> {
    send(url, None, user_agent, Body::Raw { method, headers, data }).map(|r| (r.bytes, r.charset))
}

/// Bytes as text in `charset` (UTF-8 when unknown).
pub fn decode_text(bytes: &[u8], charset: Option<&str>) -> String {
    decode(bytes, charset)
}

#[derive(Clone, Copy)]
enum Body<'a> {
    None,
    Form(&'a [(String, String)]),
    Raw { method: &'a str, headers: &'a [(String, String)], data: &'a [u8] },
}

struct Raw {
    status: u16,
    final_url: String,
    bytes: Vec<u8>,
    charset: Option<String>,
}

impl Raw {
    fn page(self) -> Page {
        Page { status: self.status, body: decode(&self.bytes, self.charset.as_deref()), final_url: self.final_url }
    }
}

fn send(url: &str, cookie: Option<&str>, user_agent: &str, body: Body) -> Result<Raw, FetchError> {
    let url = &moved(url);
    let plain = matches!(body, Body::None);
    if plain && let Some(page) = fetched(url) {
        return Ok(page);
    }
    let saved = if cookie.is_none() { clearance(url) } else { None };
    let (cookie, user_agent) = match &saved {
        Some((c, ua)) => (Some(c.as_str()), ua.as_str()),
        None => (cookie, user_agent),
    };
    let mut reply = get_once(url, cookie, user_agent, body);
    for _ in 0..3 {
        if !matches!(reply, Err(FetchError::Http { status: 429, .. })) {
            break;
        }
        std::thread::sleep(*RETRY_AFTER.lock().unwrap_or_else(|e| e.into_inner()));
        reply = get_once(url, cookie, user_agent, body);
    }
    match reply {
        // A redirect to a page the browser fetched.
        Err(FetchError::ChallengeRequired { url }) if plain => fetched(&url).ok_or(FetchError::ChallengeRequired { url }),
        r => r,
    }
}

/// GET an image (a cover): paced and with the host's clearance like `get`, body kept as bytes.
pub fn get_bytes(url: &str, user_agent: &str) -> Result<Vec<u8>, FetchError> {
    if crate::catalog::signed_in(url) {
        return crate::catalog::bytes(url).map_err(|_| FetchError::Network("The catalogue didn’t send this picture.".into()));
    }
    let url = &moved(url);
    // A burst of covers makes busy sites drop a few: each gets a second try.
    match bytes_once(url, user_agent) {
        Err(FetchError::Network(_) | FetchError::Http { status: 429 | 500..=599, .. }) => {
            std::thread::sleep(Duration::from_secs(1));
            bytes_once(url, user_agent)
        }
        r => r,
    }
}

fn bytes_once(url: &str, user_agent: &str) -> Result<Vec<u8>, FetchError> {
    let saved = clearance(url);
    pace(url);
    let mut req = CLIENT.get(url).header("User-Agent", saved.as_ref().map_or(user_agent, |s| s.1.as_str()));
    // Some sites serve images only to their own pages.
    if let Ok(u) = Url::parse(url) {
        req = req.header("Referer", format!("{}://{}/", u.scheme(), u.host_str().unwrap_or_default()));
    }
    if let Some((c, _)) = &saved {
        req = req.header("Cookie", c);
    }
    let res = req.send().map_err(|e| FetchError::Network(e.to_string()))?;
    let status = res.status().as_u16();
    if !(200..300).contains(&status) {
        return Err(FetchError::Http { url: url.to_owned(), status });
    }
    Ok(res.bytes().map_err(|e| FetchError::Network(e.to_string()))?.to_vec())
}

static RETRY_AFTER: LazyLock<Mutex<Duration>> = LazyLock::new(|| Mutex::new(Duration::from_secs(3)));

fn get_once(url: &str, cookie: Option<&str>, user_agent: &str, body: Body) -> Result<Raw, FetchError> {
    pace(url);
    // Kothagolp's OkHttp header set, in its order. Cloudflare scores these: some sites challenged Booktale's
    // shorter set on every request (23 Dec 2026) and lets this one through. A full Chrome set fails too (it
    // claims Chrome over a TLS handshake that isn't), so don't "upgrade" it to look more like a browser.
    let referer = Url::parse(url).map(|u| format!("{}://{}/", u.scheme(), u.host_str().unwrap_or_default()));
    let req = match body {
        Body::Form(f) => CLIENT.post(url).form(f),
        Body::None => CLIENT.get(url),
        Body::Raw { method, data, .. } => {
            let m = reqwest::Method::from_bytes(method.as_bytes()).map_err(|e| FetchError::Network(e.to_string()))?;
            let r = CLIENT.request(m, url);
            if data.is_empty() { r } else { r.body(data.to_vec()) }
        }
    };
    let mut req = req
        .header("User-Agent", user_agent)
        .header("Accept", "text/html,application/xhtml+xml,application/xml;q=0.9,image/webp,*/*;q=0.8")
        .header("Upgrade-Insecure-Requests", "1")
        .header("Cache-Control", "max-age=0")
        .header("Accept-Language", "en-US,en;q=0.9");
    if let Ok(r) = referer {
        req = req.header("Referer", r);
    }
    if let Some(c) = cookie {
        req = req.header("Cookie", c);
    }
    if let Body::Raw { headers, .. } = body {
        let mut map = reqwest::header::HeaderMap::new();
        for (k, v) in headers {
            let (Ok(k), Ok(v)) = (reqwest::header::HeaderName::from_bytes(k.as_bytes()), v.parse()) else { continue };
            map.insert(k, v);
        }
        req = req.headers(map);
    }
    let res = req.send().map_err(|e| match e.is_timeout() {
        true => FetchError::Timeout { url: url.to_owned() },
        false => FetchError::Network(e.to_string()),
    })?;
    let status = res.status().as_u16();
    let final_url = res.url().to_string();
    if status == 429 {
        let secs = res.headers().get("retry-after").and_then(|v| v.to_str().ok()?.trim().parse::<u64>().ok());
        *RETRY_AFTER.lock().unwrap_or_else(|e| e.into_inner()) = Duration::from_secs(secs.unwrap_or(3).min(10));
    }
    let cf = res.headers().get("cf-mitigated").and_then(|v| v.to_str().ok()).map(str::to_owned);
    let (bytes, charset) = read_bytes(res, url)?;
    if (status == 403 || status == 503) && is_challenge(status, cf.as_deref(), &String::from_utf8_lossy(&bytes)) {
        return Err(FetchError::ChallengeRequired { url: final_url });
    }
    if !(200..300).contains(&status) {
        return Err(FetchError::Http { url: final_url, status });
    }
    Ok(Raw { status, final_url, bytes, charset })
}

fn lock<T>(m: &Mutex<T>) -> std::sync::MutexGuard<'_, T> {
    m.lock().unwrap_or_else(|e| e.into_inner())
}

// Download progress (Figma 4.18 "Downloading · 40%"). The download worker tracks one chapter per thread; the
// source plugin fetches on that same thread, so page bodies read here count toward that chapter.
thread_local! {
    static TRACKED: std::cell::Cell<Option<i64>> = const { std::cell::Cell::new(None) };
}
static PROGRESS: LazyLock<Mutex<HashMap<i64, u32>>> = LazyLock::new(Mutex::default);
/// Last chapter page size per host: the expected size when a site sends no Content-Length (gzip, chunked).
static PAGE_SIZE: LazyLock<Mutex<HashMap<String, u64>>> = LazyLock::new(Mutex::default);
/// The chapter page is this share of the percentage; its images (if any) are the rest.
pub const PAGE_SHARE: u64 = 90;

/// Count this thread's fetches toward `chapter` until `track(None)`, which forgets its percentage.
pub fn track(chapter: Option<i64>) {
    if let Some(old) = TRACKED.replace(chapter) {
        lock(&PROGRESS).remove(&old);
    }
}

/// The tracked chapter is `percent` done; never goes back (a chapter can span several pages) and stays under 100
/// until it is saved.
pub fn report(percent: u64) {
    if let Some(c) = TRACKED.get() {
        let mut p = lock(&PROGRESS);
        let v = p.entry(c).or_insert(0);
        *v = (*v).max(percent.min(99) as u32);
    }
}

/// How far the chapter downloading now is, when the size is known.
pub fn progress(chapter: i64) -> Option<u32> {
    lock(&PROGRESS).get(&chapter).copied()
}

/// The body as text in the page's charset (UTF-8 if none), read in chunks so a tracked chapter shows progress.
fn read_bytes(mut res: reqwest::blocking::Response, url: &str) -> Result<(Vec<u8>, Option<String>), FetchError> {
    use std::io::Read;
    let charset = res.headers().get("content-type").and_then(|v| v.to_str().ok()).and_then(|ct| {
        ct.split(';').find_map(|p| p.trim().strip_prefix("charset=").map(|c| c.trim_matches('"').to_owned()))
    });
    let host = Url::parse(url).ok().and_then(|u| u.host_str().map(str::to_owned)).unwrap_or_default();
    let tracked = TRACKED.get().is_some();
    let expected = if tracked { res.content_length().or_else(|| lock(&PAGE_SIZE).get(&host).copied()) } else { None };
    let mut bytes = Vec::new();
    let mut buf = [0u8; 16 * 1024];
    loop {
        let n = res.read(&mut buf).map_err(|e| FetchError::Network(e.to_string()))?;
        if n == 0 {
            break;
        }
        bytes.extend_from_slice(&buf[..n]);
        if let Some(total) = expected {
            report(bytes.len() as u64 * PAGE_SHARE / total.max(1));
        }
    }
    if tracked {
        lock(&PAGE_SIZE).insert(host, bytes.len() as u64);
    }
    Ok((bytes, charset))
}

fn decode(bytes: &[u8], charset: Option<&str>) -> String {
    let enc = charset.and_then(|c| encoding_rs::Encoding::for_label(c.as_bytes())).unwrap_or(encoding_rs::UTF_8);
    enc.decode(bytes).0.into_owned()
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn progress_follows_the_tracked_chapter_and_never_goes_back() {
        report(50); // nothing tracked: ignored
        assert_eq!(progress(7), None);
        track(Some(7));
        report(40);
        report(20);
        assert_eq!(progress(7), Some(40));
        report(150);
        assert_eq!(progress(7), Some(99));
        track(None);
        assert_eq!(progress(7), None);
    }

    #[test]
    fn a_page_the_browser_fetched_answers_the_next_get() {
        let url = "http://127.0.0.1:9/novel"; // nothing listens there: only the kept page can answer
        assert!(get(url, None, "UA").is_err());
        set_fetched(url, "<p>café</p>");
        assert_eq!(get(url, None, "UA").unwrap().body, "<p>café</p>");
        assert!(post_form(url, &[], "UA").is_err(), "only plain GETs");
    }

    #[test]
    fn a_busy_site_gets_three_more_tries() {
        use std::io::{Read, Write};
        let site = std::net::TcpListener::bind("127.0.0.1:0").unwrap();
        let url = format!("http://{}/chapter", site.local_addr().unwrap());
        std::thread::spawn(move || {
            for (i, s) in site.incoming().enumerate() {
                let mut s = s.unwrap();
                let _ = s.read(&mut [0; 2048]);
                let line = if i == 3 { "200 OK" } else { "429 Too Many Requests" };
                let _ = write!(s, "HTTP/1.1 {line}\r\nRetry-After: 0\r\nConnection: close\r\nContent-Length: 2\r\n\r\nhi");
            }
        });
        assert_eq!(get(&url, None, "UA").unwrap().body, "hi");
        assert!(matches!(get(&url, None, "UA"), Err(FetchError::Http { status: 429, .. })), "then it says so");
    }

    #[test]
    fn decodes_the_page_charset() {
        assert_eq!(decode(b"caf\xe9", Some("iso-8859-1")), "café");
        assert_eq!(decode("café".as_bytes(), None), "café");
    }

    #[test]
    fn reads_one_kept_cookie() {
        set_clearance("fz.example", "a=1; fz_access_token=tok%2B; b=2", "UA/1");
        assert_eq!(cookie("https://fz.example/api", "fz_access_token").as_deref(), Some("tok%2B"));
        assert_eq!(cookie("https://fz.example/api", "missing"), None);
        assert_eq!(cookie("https://other.example/", "a"), None);
    }

    #[test]
    fn rendered_pages_survive_rereads() {
        set_rendered("https://r.example/a", "A");
        set_rendered("https://r.example/b", "B");
        assert_eq!(rendered("https://r.example/a").as_deref(), Some("A"));
        assert_eq!(rendered("https://r.example/a").as_deref(), Some("A"));
        assert_eq!(rendered("https://r.example/b").as_deref(), Some("B"));
        assert_eq!(rendered("https://r.example/c"), None);
    }

    #[test]
    fn replays_clearance_for_host_and_subdomains() {
        set_clearance("www.cf.example", "cf_clearance=x", "UA/1");
        // A moved site: same path and query on the new origin; other hosts untouched; None puts it back.
        set_moved("www.old.example", Some("https://new.example:8443"));
        assert_eq!(moved("https://old.example/n/1?p=2"), "https://new.example:8443/n/1?p=2");
        assert_eq!(moved("https://www.old.example/c"), "https://new.example:8443/c");
        assert_eq!(moved("https://other.example/c"), "https://other.example/c");
        set_moved("old.example", None);
        assert_eq!(moved("https://old.example/c"), "https://old.example/c");
        let want = Some(("cf_clearance=x".to_owned(), "UA/1".to_owned()));
        assert_eq!(clearance("https://cf.example/novel/1"), want);
        assert_eq!(clearance("https://m.cf.example/"), want);
        assert_eq!(clearance("https://notcf.example/"), None);
    }

    #[test]
    fn detects_cloudflare_challenges_only() {
        assert!(is_challenge(403, Some("challenge"), ""));
        assert!(is_challenge(503, None, "<html><title>Just a moment...</title>"));
        assert!(is_challenge(403, None, "<script src=\"/cdn-cgi/challenge-platform/h/b\">"));
        assert!(!is_challenge(403, None, "<h1>Forbidden</h1>")); // plain 403
        assert!(!is_challenge(200, Some("challenge"), "")); // success is never a challenge
        assert!(!is_challenge(200, None, "<p>Just a moment, she said.</p>"));
        assert!(!is_challenge(404, None, "challenge-platform"));
    }
}
