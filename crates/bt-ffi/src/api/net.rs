/// Spike probe: fetch from the phone, optionally replaying a WebView's cookie and User-Agent.
/// Returns `OK status bytes`, `CHALLENGE ...` or `ERROR ...`.
// ponytail: string result for the Phase 0.5 probe; sources get typed SourceError in Phase 2.
pub fn fetch_probe(url: String, cookie: Option<String>, user_agent: Option<String>) -> String {
    let ua = user_agent.as_deref().unwrap_or(bt_core::net::DEFAULT_USER_AGENT);
    match bt_core::net::get(&url, cookie.as_deref(), ua) {
        Ok(p) => format!("OK {} {} bytes", p.status, p.body.len()),
        Err(e @ bt_core::net::FetchError::ChallengeRequired { .. }) => format!("CHALLENGE {e}"),
        Err(e) => format!("ERROR {e}"),
    }
}

/// A remote image fetched through the host's kept browser clearance: covers on sites behind Cloudflare, which
/// refuse Flutter's plain image loader.
pub fn fetch_image(url: String) -> Result<Vec<u8>, String> {
    bt_core::net::get_bytes(&url, bt_core::net::DEFAULT_USER_AGENT).map_err(|e| e.to_string())
}

/// 64 x 96 RGBA pixels of a cover, from its file or else its address, for the bookshelf's spine colours. Read here and
/// not from a drawn `ui.Image`: some phones' graphics drivers hand back another picture's pixels.
pub fn cover_pixels(path: Option<String>, url: Option<String>) -> Option<Vec<u8>> {
    let bytes = match (path, url) {
        (Some(p), _) => std::fs::read(p).ok()?,
        (None, Some(u)) => fetch_image(u).ok()?,
        _ => return None,
    };
    bt_core::picture::cover_pixels(&bytes, 64, 96)
}
