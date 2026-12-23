//! AI helpers (spec 2026-12-22-ai-system-design.md). Errors are the reader-facing sentences of `AiError`.

pub use bt_core::ai::{AiCandidate, AiChoice};

#[flutter_rust_bridge::frb(mirror(AiCandidate))]
pub struct _AiCandidate {
    pub id: String,
    pub title: String,
    pub genres: String,
    pub source: String,
}

#[flutter_rust_bridge::frb(mirror(AiChoice))]
pub struct _AiChoice {
    pub id: String,
    pub reason: String,
}

/// Model ids the key can use; also the key check.
pub fn ai_models(service: String, key: String) -> Result<Vec<String>, String> {
    bt_core::ai::models(&service, &key).map_err(|e| e.to_string())
}

/// AI Picks: up to 8 of `candidates`, each with why it fits.
pub fn ai_picks(
    service: String,
    key: String,
    model: String,
    profile: String,
    candidates: Vec<AiCandidate>,
) -> Result<Vec<AiChoice>, String> {
    bt_core::ai::picks(&service, &key, &model, &profile, &candidates).map_err(|e| e.to_string())
}
