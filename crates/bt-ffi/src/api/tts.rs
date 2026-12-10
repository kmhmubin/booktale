/// Load text into the read-aloud queue. Returns the number of segments (sentences).
#[flutter_rust_bridge::frb(sync)]
pub fn tts_load(text: String) -> u32 {
    crate::tts().load(&text) as u32
}

/// Load reader blocks (paragraphs) into the read-aloud queue. Returns each block's first segment index.
#[flutter_rust_bridge::frb(sync)]
pub fn tts_load_blocks(blocks: Vec<String>) -> Vec<u32> {
    crate::tts().load_blocks(&blocks).into_iter().map(|i| i as u32).collect()
}

pub struct TtsProgress {
    /// Segment audible now, if playback started.
    pub playing: Option<u32>,
    pub total: u32,
}

#[flutter_rust_bridge::frb(sync)]
pub fn tts_progress() -> TtsProgress {
    let (playing, total) = crate::tts().progress();
    TtsProgress { playing: playing.map(|i| i as u32), total: total as u32 }
}
