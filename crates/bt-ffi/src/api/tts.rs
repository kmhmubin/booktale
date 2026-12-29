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

// --- Listening session (Phase 3): a book's chapters read aloud, walking into the next chapter. ---

use super::library::{chapter_blocks, with};
pub use bt_core::settings::ListenSettings;
use std::sync::{LazyLock, Mutex};

/// Speech rate at 1× used for time estimates (characters per second).
const CHARS_PER_SECOND: f64 = 15.0;
/// Load the next chapter once fewer segments than this are left.
#[cfg_attr(not(target_os = "android"), allow(dead_code))] // used by jni_tts
const LOAD_AHEAD: usize = 25;

#[cfg_attr(not(target_os = "android"), allow(dead_code))] // used by jni_tts
struct Session {
    book_id: i64,
    /// (chapter id, title) in reading order.
    chapters: Vec<(i64, String)>,
    /// Index into `chapters` of the last chapter queued.
    queued: usize,
    loading: bool,
    /// Couldn't load the next chapter: stop there.
    failed: bool,
    settings: ListenSettings,
    /// Last (chapter, block) saved as the reading position.
    saved: Option<(i64, u32)>,
    /// The listener went to another chapter: the one left behind wasn't heard out.
    jumped: bool,
}

static SESSION: LazyLock<Mutex<Option<Session>>> = LazyLock::new(Default::default);

fn session() -> std::sync::MutexGuard<'static, Option<Session>> {
    SESSION.lock().unwrap_or_else(|p| p.into_inner())
}

/// Queue a chapter's blocks (from `from_block` when starting). Fetches an online chapter first.
fn queue_chapter(chapter_id: i64, from_block: Option<u32>, read_titles: bool) -> Result<(), String> {
    let blocks = chapter_blocks(chapter_id)?;
    let hide = with(|s| s.reader_settings())?.hide_bloat;
    let mut q = crate::tts();
    let mut start = None;
    for (i, b) in blocks.iter().enumerate() {
        // A title that is the first paragraph is still said with Read Chapter Titles on.
        let hidden = hide && b.bloat && !(i == 0 && read_titles);
        if (b.heading && !read_titles) || b.image.is_some() || hidden {
            continue;
        }
        let first = q.append(chapter_id, i as u32, &b.text);
        if start.is_none() && from_block.is_some_and(|f| i as u32 >= f) {
            start = Some(first);
        }
    }
    if from_block.is_some() {
        let end = q.progress().1;
        q.skip_to(start.unwrap_or(end));
    }
    Ok(())
}

/// Start reading `book_id` aloud at `chapter_id`, paragraph `block`. Call before starting the player.
pub fn tts_start(book_id: i64, chapter_id: i64, block: u32) -> Result<(), String> {
    let settings = with(|s| s.listen_settings())?;
    let chapters: Vec<(i64, String)> = with(|s| s.chapters(book_id))?.into_iter().map(|c| (c.id, c.title)).collect();
    let at = chapters.iter().position(|c| c.0 == chapter_id).ok_or("chapter not found")?;
    crate::tts().clear();
    queue_chapter(chapter_id, Some(block), settings.read_titles)?;
    *session() = Some(Session {
        book_id,
        chapters,
        queued: at,
        loading: false,
        failed: false,
        settings,
        saved: None,
        jumped: false,
    });
    Ok(())
}

/// Stop: forget the session (the player is stopped by the caller).
#[flutter_rust_bridge::frb(sync)]
pub fn tts_end() {
    *session() = None;
    crate::tts().clear();
}

/// Next segment for the player (JNI): `"<index>|<chapter id>|<lang>:<text>"`, `"~"` while the next chapter is
/// loading, or `""` when there is nothing more to read.
#[cfg_attr(not(target_os = "android"), allow(dead_code))] // used by jni_tts
pub(crate) fn next_for_player() -> String {
    let (seg, remaining) = {
        let mut q = crate::tts();
        let seg = q.next_segment().map(|(i, s)| format!("{i}|{}|{}:{}", s.chapter, s.lang, s.text));
        (seg, q.remaining())
    };
    let mut guard = session();
    let Some(sess) = guard.as_mut() else { return seg.unwrap_or_default() };
    let more = sess.settings.keep_playing && !sess.failed && sess.queued + 1 < sess.chapters.len();
    if more && !sess.loading && remaining < LOAD_AHEAD {
        sess.loading = true;
        let (id, read_titles) = (sess.chapters[sess.queued + 1].0, sess.settings.read_titles);
        std::thread::spawn(move || {
            let ok = queue_chapter(id, None, read_titles).is_ok();
            if let Some(s) = session().as_mut() {
                s.loading = false;
                if ok {
                    s.queued += 1;
                } else {
                    s.failed = true;
                }
            }
        });
    }
    match seg {
        Some(s) => s,
        None if sess.loading => "~".into(),
        None => String::new(),
    }
}

/// The player reports the segment audible now (JNI). Saves the reading position per paragraph and marks a
/// chapter read when listening moves past it; Statistics counts it if it was heard out.
#[cfg_attr(not(target_os = "android"), allow(dead_code))] // used by jni_tts
pub(crate) fn on_playing(index: usize, offset_minutes: i32) {
    let now = {
        let mut q = crate::tts();
        q.set_playing(index);
        q.segment(index).map(|s| (s.chapter, s.block))
    };
    let Some((chapter, block)) = now else { return };
    let (book, prev, jumped) = {
        let mut g = session();
        let Some(sess) = g.as_mut() else { return };
        if sess.saved == Some((chapter, block)) {
            return;
        }
        (sess.book_id, sess.saved.replace((chapter, block)), std::mem::take(&mut sess.jumped))
    };
    let _ = with(|s| {
        if let Some((p, _)) = prev.filter(|p| p.0 != chapter) {
            s.set_chapters_read(&[p], true)?;
            if !jumped {
                s.record_chapter_read(p, offset_minutes)?;
            }
        }
        s.save_progress(book, chapter, block, 0, 0.0)
    });
}

/// The player played everything there was (JNI): the last chapter was heard out too.
#[cfg_attr(not(target_os = "android"), allow(dead_code))] // used by jni_tts
pub(crate) fn on_finished(offset_minutes: i32) {
    let Some((chapter, _)) = session().as_ref().and_then(|s| s.saved) else { return };
    let _ = with(|s| {
        s.set_chapters_read(&[chapter], true)?;
        s.record_chapter_read(chapter, offset_minutes)
    });
}

/// Back or forward about `seconds` (Figma 3.38 ±15): the player restarts from there (`restart` on the channel).
#[flutter_rust_bridge::frb(sync)]
pub fn tts_seek(seconds: f64) {
    let mut q = crate::tts();
    let i = q.seek_index((seconds * CHARS_PER_SECOND) as i64);
    q.skip_to(i);
}

/// Listen from the top of another chapter of the session's book (previous / next, Chapters sheet 3.38c);
/// then `restart` the player.
pub fn tts_play_chapter(chapter_id: i64) -> Result<(), String> {
    let read_titles = {
        let g = session();
        g.as_ref().ok_or("not listening")?.settings.read_titles
    };
    crate::tts().clear();
    queue_chapter(chapter_id, Some(0), read_titles)?;
    if let Some(s) = session().as_mut() {
        s.queued = s.chapters.iter().position(|c| c.0 == chapter_id).unwrap_or(s.queued);
        s.failed = false;
        s.jumped = true;
    }
    Ok(())
}

/// Lock-screen ⏮ / ⏭ (JNI): queue the start of the chapter before (`dir` < 0) or after the one being
/// spoken. False at either end of the book or when nothing is playing.
#[cfg_attr(not(target_os = "android"), allow(dead_code))] // used by jni_tts
pub(crate) fn skip_chapter(dir: i32) -> bool {
    let target = {
        let g = session();
        let Some(s) = g.as_ref() else { return false };
        let Some((now, _)) = s.saved else { return false };
        let Some(i) = s.chapters.iter().position(|c| c.0 == now) else { return false };
        let j = if dir < 0 { i.checked_sub(1) } else { Some(i + 1) };
        match j.and_then(|j| s.chapters.get(j)) {
            Some(c) => c.0,
            None => return false,
        }
    };
    tts_play_chapter(target).is_ok()
}

/// Title of a chapter of the book being read aloud (lock screen, JNI).
#[cfg_attr(not(target_os = "android"), allow(dead_code))] // used by jni_tts
pub(crate) fn chapter_title(chapter_id: i64) -> String {
    session()
        .as_ref()
        .and_then(|s| s.chapters.iter().find(|c| c.0 == chapter_id).map(|c| c.1.clone()))
        .unwrap_or_default()
}

pub struct ListenState {
    pub book_id: i64,
    pub chapter_id: i64,
    pub chapter_title: String,
    /// Paragraph (reader block) being read, and its place among the chapter's paragraphs ("3 of 24").
    pub block: u32,
    /// Where in that block's text the sentence being read starts (UTF-16 units).
    pub at: u32,
    pub paragraph: u32,
    pub paragraphs: u32,
    /// Position of the chapter in the book (0-based).
    pub chapter_index: u32,
    /// Seconds into / left in the chapter at 1× (divide by the speed).
    pub elapsed: f64,
    pub remaining: f64,
    /// The chapter listening moves on to, if Keep Playing is on and there is one.
    pub next_title: Option<String>,
}

/// What is being read now (Now Playing, mini player, reader highlight); None when not listening.
#[flutter_rust_bridge::frb(sync)]
pub fn tts_state() -> Option<ListenState> {
    let (chapter, block, at_char, (before, all), (paragraph, paragraphs)) = {
        let q = crate::tts();
        let (playing, _) = q.progress();
        let s = q.segment(playing.unwrap_or(0))?;
        (s.chapter, s.block, s.at, q.chapter_chars(s.chapter), q.paragraph_of(s.chapter, s.block))
    };
    let g = session();
    let sess = g.as_ref()?;
    let at = sess.chapters.iter().position(|c| c.0 == chapter)?;
    Some(ListenState {
        book_id: sess.book_id,
        chapter_id: chapter,
        chapter_title: sess.chapters[at].1.clone(),
        block,
        at: at_char,
        paragraph: paragraph as u32,
        paragraphs: paragraphs as u32,
        chapter_index: at as u32,
        elapsed: before as f64 / CHARS_PER_SECOND,
        remaining: (all - before) as f64 / CHARS_PER_SECOND,
        next_title: sess.chapters.get(at + 1).filter(|_| sess.settings.keep_playing).map(|c| c.1.clone()),
    })
}

pub fn listen_settings() -> Result<ListenSettings, String> {
    with(|s| s.listen_settings())
}

/// Save read-aloud choices; a running session picks up Keep Playing and Read Chapter Titles.
pub fn set_listen_settings(settings: ListenSettings) -> Result<(), String> {
    with(|s| s.set_listen_settings(&settings))?;
    if let Some(sess) = session().as_mut() {
        sess.settings = settings;
    }
    Ok(())
}

#[flutter_rust_bridge::frb(mirror(ListenSettings))]
pub struct _ListenSettings {
    pub speed: f64,
    pub pitch: f64,
    pub voice: String,
    pub keep_playing: bool,
    pub read_titles: bool,
}

// --- Online voices (spec §9.3): "gemini:…", "eleven:…" in ListenSettings.voice. ---

pub use bt_core::cloud_tts::CloudVoice;

#[flutter_rust_bridge::frb(mirror(CloudVoice))]
pub struct _CloudVoice {
    pub id: String,
    pub name: String,
    pub lang: String,
    pub detail: String,
}

/// Voices `service` (gemini | eleven) offers this key; an error means the key is wrong.
pub fn tts_cloud_voices(service: String, key: String) -> Result<Vec<CloudVoice>, String> {
    bt_core::cloud_tts::voices(&service, &key)
}

#[flutter_rust_bridge::frb(sync)]
pub fn tts_is_cloud(voice: String) -> bool {
    bt_core::cloud_tts::is_cloud(&voice)
}

/// Bytes of cloud audio kept for re-listening.
pub fn tts_cache_size() -> Result<u64, String> {
    let root = with(|s| Ok(s.path("")))?;
    Ok(bt_core::cloud_tts::cache_size(&root))
}

pub fn tts_cache_clear() -> Result<(), String> {
    let root = with(|s| Ok(s.path("")))?;
    bt_core::cloud_tts::prune(&root.join("tts_cache"), 0);
    Ok(())
}

/// Audio file for one segment in a cloud voice (JNI, player thread): path, or `"!<reason>"` so the player
/// falls back to the device voice for this sentence.
#[cfg_attr(not(target_os = "android"), allow(dead_code))] // used by jni_tts
pub(crate) fn synth(voice: &str, key: &str, text: &str) -> String {
    let root = match with(|s| Ok(s.path(""))) {
        Ok(r) => r,
        Err(e) => return format!("!{e}"),
    };
    match bt_core::cloud_tts::synthesize(&root, voice, key, text) {
        Ok(p) => p.display().to_string(),
        Err(e) => format!("!{e}"),
    }
}

// --- Downloaded neural voices via sherpa-onnx ("supertonic:<n>", "kokoro:<n>" in ListenSettings.voice). ---
// `model` is "supertonic" or "kokoro".

/// A model's voices (whether or not it's downloaded yet).
#[flutter_rust_bridge::frb(sync)]
pub fn tts_local_voices(model: String) -> Vec<CloudVoice> {
    let voices = bt_core::local_tts::model(&model).map(|m| m.voices).unwrap_or_default();
    voices
        .iter()
        .enumerate()
        .map(|(i, v)| CloudVoice {
            id: format!("{model}:{i}"),
            name: v.name.into(),
            lang: v.lang.into(),
            detail: v.detail.into(),
        })
        .collect()
}

/// Bytes the downloaded model takes; 0 = not downloaded.
#[flutter_rust_bridge::frb(sync)]
pub fn tts_local_size(model: String) -> u64 {
    with(|s| Ok(s.path(""))).and_then(|r| Ok(bt_core::local_tts::model(&model)?.size(&r))).unwrap_or(0)
}

/// Download size before it starts.
#[flutter_rust_bridge::frb(sync)]
pub fn tts_local_download_bytes(model: String) -> u64 {
    bt_core::local_tts::model(&model).map(|m| m.bytes).unwrap_or(0)
}

/// Download and unpack the model (about a minute on good Wi-Fi). Poll [tts_local_progress] meanwhile.
pub fn tts_local_install(model: String) -> Result<(), String> {
    let root = with(|s| Ok(s.path("")))?;
    bt_core::local_tts::model(&model)?.install(&root).map(|_| ())
}

pub struct LocalProgress {
    pub done: u64,
    pub total: u64,
    pub busy: bool,
}

#[flutter_rust_bridge::frb(sync)]
pub fn tts_local_progress(model: String) -> LocalProgress {
    let (done, total, busy) = bt_core::local_tts::model(&model).map(|m| m.progress()).unwrap_or_default();
    LocalProgress { done, total, busy }
}

#[flutter_rust_bridge::frb(sync)]
pub fn tts_local_cancel() {
    bt_core::local_tts::cancel();
}

pub fn tts_local_remove(model: String) -> Result<(), String> {
    let root = with(|s| Ok(s.path("")))?;
    bt_core::local_tts::model(&model)?.remove(&root).map_err(|e| e.to_string())
}

/// What LocalVoice.kt runs for one sentence (JNI): "folder\nspeaker\nextra", or "!reason".
#[cfg_attr(not(target_os = "android"), allow(dead_code))]
pub(crate) fn local_plan(voice: &str, text: &str, lang: &str) -> String {
    with(|s| Ok(s.path("")))
        .and_then(|r| bt_core::local_tts::plan(&r, voice, text, lang))
        .unwrap_or_else(|e| format!("!{e}"))
}

#[cfg(test)]
mod tests {
    use super::super::{extensions::tests::open, library, stats};
    use super::*;

    fn book(chapters: usize) -> (i64, Vec<i64>) {
        let text: String = (1..=chapters).map(|c| format!("Chapter {c}\n\nIt rained.\n\nThen it stopped.\n\n")).collect();
        let id = library::import_book("Rain.txt".into(), text.into_bytes()).unwrap();
        (id, library::book_chapters(id).unwrap().iter().map(|c| c.id).collect())
    }

    /// Play everything queued, as the service does.
    fn play_all() {
        loop {
            match next_for_player().as_str() {
                "" => break,
                "~" => std::thread::sleep(std::time::Duration::from_millis(5)),
                s => on_playing(s.split('|').next().unwrap().parse().unwrap(), 0),
            }
        }
    }

    fn chapters_read() -> u32 {
        stats::stats_view(stats::StatsRange::Week, 0).unwrap().chapters
    }

    #[test]
    fn listening_counts_time_and_chapters_without_the_reader() {
        let _lib = open("listen");
        let (id, ch) = book(2);
        tts_start(id, ch[0], 0).unwrap();
        play_all();
        assert_eq!(chapters_read(), 1, "the last chapter is still being heard");
        on_finished(0);
        assert_eq!(chapters_read(), 2, "heard to the end");
        assert!(library::book_chapters(id).unwrap().iter().all(|c| c.is_read));
        tts_end();
        stats::listened(id, 90, 0);
        let v = stats::stats_view(stats::StatsRange::Week, 0).unwrap();
        assert_eq!((v.today_seconds, v.listened), (90, 90));
    }

    #[test]
    fn a_skipped_chapter_was_not_heard() {
        let _lib = open("skip");
        let (id, ch) = book(3);
        tts_start(id, ch[0], 0).unwrap();
        on_playing(0, 0);
        tts_play_chapter(ch[2]).unwrap();
        play_all();
        assert_eq!(chapters_read(), 0);
        on_finished(0);
        assert_eq!(chapters_read(), 1, "only the one played through");
        tts_end();
    }

    #[test]
    fn a_goal_met_by_listening_is_told_once() {
        let _lib = open("goal");
        let (id, _) = book(1);
        let p = stats::stats_prefs().unwrap();
        stats::set_stats_prefs(stats::StatsPrefs { goal_minutes: 5, ..p }).unwrap();
        stats::listened(id, 300, 0);
        assert_eq!(stats::stats_record(id, 0, 0).unwrap(), Some(1));
        assert_eq!(stats::stats_record(id, 0, 0).unwrap(), None);
    }
}
