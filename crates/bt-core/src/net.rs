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

fn clearance(url: &str) -> Option<(String, String)> {
    let host = Url::parse(url).ok()?.host_str()?.to_owned();
    let all = CLEARANCE.lock().unwrap_or_else(|e| e.into_inner());
    all.iter().find(|(h, _)| host == **h || host.ends_with(&format!(".{h}"))).map(|(_, v)| v.clone())
}

/// Minimum gap between requests to one host.
const HOST_GAP: Duration = Duration::from_millis(350);
static LAST: LazyLock<Mutex<HashMap<String, Instant>>> = LazyLock::new(Mutex::default);

/// Wait until `HOST_GAP` has passed since the last request to `url`'s host, then book this one.
// ponytail: fixed gap for every host; per-source rates come with plugin manifests if a site needs it.
fn pace(url: &str) {
    let host = Url::parse(url).ok().and_then(|u| u.host_str().map(str::to_owned)).unwrap_or_default();
    let wait = {
        let mut last = LAST.lock().unwrap_or_else(|e| e.into_inner());
        let now = Instant::now();
        let at = last.get(&host).map_or(now, |t| (*t + HOST_GAP).max(now));
        last.insert(host, at);
        at - now
    };
    std::thread::sleep(wait);
}

/// GET `url`. `cookie` is a ready `Cookie:` header value (e.g. saved `cf_clearance=...`).
/// Paced per host; a 429 is retried once after the site's `Retry-After` (at most 10 s).
pub fn get(url: &str, cookie: Option<&str>, user_agent: &str) -> Result<Page, FetchError> {
    let saved = if cookie.is_none() { clearance(url) } else { None };
    let (cookie, user_agent) = match &saved {
        Some((c, ua)) => (Some(c.as_str()), ua.as_str()),
        None => (cookie, user_agent),
    };
    match get_once(url, cookie, user_agent) {
        Err(FetchError::Http { status: 429, .. }) => {
            std::thread::sleep(*RETRY_AFTER.lock().unwrap_or_else(|e| e.into_inner()));
            get_once(url, cookie, user_agent)
        }
        r => r,
    }
}

static RETRY_AFTER: LazyLock<Mutex<Duration>> = LazyLock::new(|| Mutex::new(Duration::from_secs(3)));

fn get_once(url: &str, cookie: Option<&str>, user_agent: &str) -> Result<Page, FetchError> {
    pace(url);
    let mut req = CLIENT
        .get(url)
        .header("User-Agent", user_agent)
        .header("Accept", "text/html,application/xhtml+xml,application/xml;q=0.9,*/*;q=0.8")
        .header("Accept-Language", "en-US,en;q=0.9");
    if let Some(c) = cookie {
        req = req.header("Cookie", c);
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
    let body = res.text().map_err(|e| FetchError::Network(e.to_string()))?;
    if is_challenge(status, cf.as_deref(), &body) {
        return Err(FetchError::ChallengeRequired { url: final_url });
    }
    if !(200..300).contains(&status) {
        return Err(FetchError::Http { url: final_url, status });
    }
    Ok(Page { status, final_url, body })
}

#[cfg(test)]
mod tests {
    use super::{clearance, is_challenge, set_clearance};

    #[test]
    fn replays_clearance_for_host_and_subdomains() {
        set_clearance("www.cf.example", "cf_clearance=x", "UA/1");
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
