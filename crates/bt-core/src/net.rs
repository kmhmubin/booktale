//! HTTP for sources. Step 1 of the challenge ladder (spec §9.1): plain request, typed challenge error.

use std::fmt;
use std::sync::LazyLock;
use std::time::Duration;

/// Browser-like User-Agent for plain requests. Replays after a WebView solve must use the WebView's own UA.
pub const DEFAULT_USER_AGENT: &str =
    "Mozilla/5.0 (Linux; Android 13; Mobile) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Mobile Safari/537.36";

// ponytail: one blocking client (shared connection pool); async + per-host rate limiter come with the source engine.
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
    Network(String),
}

impl fmt::Display for FetchError {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        match self {
            Self::ChallengeRequired { url } => write!(f, "browser check required for {url}"),
            Self::Http { url, status } => write!(f, "HTTP {status} for {url}"),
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

/// GET `url`. `cookie` is a ready `Cookie:` header value (e.g. saved `cf_clearance=...`).
pub fn get(url: &str, cookie: Option<&str>, user_agent: &str) -> Result<Page, FetchError> {
    let mut req = CLIENT
        .get(url)
        .header("User-Agent", user_agent)
        .header("Accept", "text/html,application/xhtml+xml,application/xml;q=0.9,*/*;q=0.8")
        .header("Accept-Language", "en-US,en;q=0.9");
    if let Some(c) = cookie {
        req = req.header("Cookie", c);
    }
    let res = req.send().map_err(|e| FetchError::Network(e.to_string()))?;
    let status = res.status().as_u16();
    let final_url = res.url().to_string();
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
    use super::is_challenge;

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
