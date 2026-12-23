//! For You's personal Top Picks (bt-core recommend.rs).

pub use bt_core::recommend::{RecCard, RecFeedback, RecPick};

use super::library::with;

#[flutter_rust_bridge::frb(mirror(RecCard))]
pub struct _RecCard {
    pub source_id: String,
    pub url: String,
    pub title: String,
    pub cover: Option<String>,
    pub genres: Vec<String>,
}

#[flutter_rust_bridge::frb(mirror(RecFeedback))]
pub struct _RecFeedback {
    pub not_for_me: Vec<String>,
    pub hidden_authors: Vec<String>,
    pub liked: Vec<String>,
    pub avoided: Vec<String>,
}

#[flutter_rust_bridge::frb(mirror(RecPick))]
pub struct _RecPick {
    pub source_id: String,
    pub url: String,
    pub title: String,
    pub cover: Option<String>,
    pub genre: Option<String>,
    pub score: f32,
    pub reason: String,
    pub anchor: Option<String>,
}

/// Remember `fresh` source-list novels, then rank everything For You has seen for this reader.
pub fn rec_rank(fresh: Vec<RecCard>, feedback: RecFeedback, limit: u32) -> Result<Vec<RecPick>, String> {
    with(|s| s.recommend(&fresh, &feedback, limit as usize))
}

/// "Fantasy, Action" → ["Fantasy", "Action"].
#[flutter_rust_bridge::frb(sync)]
pub fn rec_split_genres(text: String) -> Vec<String> {
    bt_core::recommend::split_genres(&text)
}
