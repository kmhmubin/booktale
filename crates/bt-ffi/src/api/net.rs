/// Spike probe: plain fetch from the phone. Returns `OK status bytes`, `CHALLENGE ...` or `ERROR ...`.
// ponytail: string result for the Phase 0.5 probe; sources get typed SourceError in Phase 2.
pub fn fetch_probe(url: String) -> String {
    match bt_core::net::get(&url, None, bt_core::net::DEFAULT_USER_AGENT) {
        Ok(p) => format!("OK {} {} bytes", p.status, p.body.len()),
        Err(e @ bt_core::net::FetchError::ChallengeRequired { .. }) => format!("CHALLENGE {e}"),
        Err(e) => format!("ERROR {e}"),
    }
}
