//! AI helpers (spec 2026-12-22-ai-system-design.md). Errors are the reader-facing sentences of `AiError`.

pub use bt_core::ai::{AiCandidate, AiChoice, AiSuggestion};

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

#[flutter_rust_bridge::frb(mirror(AiSuggestion))]
pub struct _AiSuggestion {
    pub title: String,
    pub author: String,
    pub reason: String,
}

/// AI Discovery: up to 10 well-known novels outside `exclude`; the app checks each exists on a source.
pub fn ai_discover(
    service: String,
    key: String,
    model: String,
    profile: String,
    exclude: Vec<String>,
) -> Result<Vec<AiSuggestion>, String> {
    bt_core::ai::discover(&service, &key, &model, &profile, &exclude).map_err(|e| e.to_string())
}

// ── Recap, Who's Who and pictures (bt-core lore.rs, horde.rs) ────────────────

use std::collections::HashMap;
use std::sync::{LazyLock, Mutex};

pub use bt_core::lore::{AiPicture, LoreEntry, LoreRelation};

use super::library::with;

#[flutter_rust_bridge::frb(mirror(LoreRelation))]
pub struct _LoreRelation {
    pub name: String,
    pub relation: String,
}

#[flutter_rust_bridge::frb(mirror(LoreEntry))]
pub struct _LoreEntry {
    pub id: i64,
    pub name: String,
    pub kind: String,
    pub role: String,
    pub aka: Vec<String>,
    pub about: String,
    pub since: u32,
    pub chapters: Vec<u32>,
    pub relations: Vec<LoreRelation>,
    pub keep: bool,
}

#[flutter_rust_bridge::frb(mirror(AiPicture))]
pub struct _AiPicture {
    pub id: i64,
    pub path: String,
    pub title: String,
    pub caption: String,
    pub style: String,
    pub subject: Option<String>,
}

/// Everything the helpers have for one novel, up to where the reader is.
pub struct AiBookData {
    /// Chapters the helpers may use (read so far).
    pub chapters_read: u32,
    /// Of those, how many are summarised.
    pub summarised: u32,
    /// Recent read chapters not summarised yet (what the next update sends).
    pub pending: u32,
    /// Read chapters before the first build's window, not summarised ("Read Earlier Chapters").
    pub earlier: u32,
    /// First chapter summarised (0 = none): recaps say "Chapters 471–500".
    pub from_chapter: u32,
    /// Chapters to read before Recap and Who's Who can start (0 = ready): [MIN_READ], or the whole novel when shorter.
    pub to_unlock: u32,
    /// The story so far, and how many chapters it covers (0 = none yet).
    pub recap: Vec<String>,
    pub recap_upto: u32,
    /// Summary of the last chapter read.
    pub last_chapter: Option<String>,
    /// None until Who's Who is built.
    pub whos_who: Option<Vec<LoreEntry>>,
    pub images: Vec<AiPicture>,
}

#[flutter_rust_bridge::frb(sync)]
pub fn ai_book(book_id: i64) -> Result<AiBookData, String> {
    with(|s| {
        let read = s.ai_read_chapters(book_id)?;
        let last = read.last().map(|c| c.1).unwrap_or(0);
        let done = s.ai_summarised(book_id)?;
        let (recap_upto, recap) = s.ai_recap(book_id)?.unwrap_or((0, vec![]));
        let last_chapter = s.ai_summaries(book_id, last)?.into_iter().find(|(n, _)| *n == last).map(|(_, t)| t);
        let pending = bt_core::lore::to_summarise(&read, &done, false).len() as u32;
        let all = bt_core::lore::to_summarise(&read, &done, true).len() as u32;
        Ok(AiBookData {
            chapters_read: read.len() as u32,
            summarised: read.iter().filter(|c| done.contains(&c.1)).count() as u32,
            pending,
            earlier: all - pending,
            from_chapter: read.iter().map(|c| c.1).find(|n| done.contains(n)).unwrap_or(0),
            to_unlock: s.ai_to_unlock(book_id)?,
            recap,
            recap_upto,
            last_chapter,
            whos_who: if s.lore_built(book_id)? { Some(s.lore(book_id)?) } else { None },
            images: s.ai_pictures(book_id)?,
        })
    })
}

/// A building job's progress (Figma 2.34, 2.40).
#[derive(Clone, Default)]
pub struct AiJobState {
    pub running: bool,
    pub done: u32,
    pub total: u32,
    /// Who's Who names so far.
    pub found: u32,
    /// Why it stopped, as a sentence; None when it finished or is running.
    pub error: Option<String>,
}

static JOBS: LazyLock<Mutex<HashMap<i64, (AiJobState, bool)>>> = LazyLock::new(Default::default);

fn job_set(book_id: i64, f: impl FnOnce(&mut AiJobState)) {
    let mut jobs = JOBS.lock().unwrap();
    f(&mut jobs.entry(book_id).or_default().0);
}

fn stopped(book_id: i64) -> bool {
    JOBS.lock().unwrap().get(&book_id).is_some_and(|j| j.1)
}

#[flutter_rust_bridge::frb(sync)]
pub fn ai_job(book_id: i64) -> Option<AiJobState> {
    JOBS.lock().unwrap().get(&book_id).map(|j| j.0.clone())
}

#[flutter_rust_bridge::frb(sync)]
pub fn ai_stop(book_id: i64) {
    if let Some(j) = JOBS.lock().unwrap().get_mut(&book_id) {
        j.1 = true;
    }
}

/// Plain text of a chapter, fetched from its source first when it isn't on the device.
fn chapter_text(chapter_id: i64) -> Result<String, String> {
    let blocks = super::library::chapter_blocks(chapter_id)?;
    Ok(blocks.into_iter().filter(|b| b.image.is_none()).map(|b| b.text).collect::<Vec<_>>().join("\n"))
}

/// Summarise read chapters the AI hasn't seen (the latest 30, or with `earlier` all of them), link names to their
/// chapters in Who's Who, then write the story so far. Runs until done or [ai_stop]; progress via [ai_job].
/// Stopping or failing keeps what's done.
pub fn ai_build(
    book_id: i64,
    title: String,
    service: String,
    key: String,
    model: String,
    earlier: bool,
) -> Result<(), String> {
    use bt_core::ai::{AiCall, complete};
    use bt_core::lore;
    {
        let mut jobs = JOBS.lock().unwrap();
        if jobs.get(&book_id).is_some_and(|j| j.0.running) {
            return Ok(()); // already building
        }
        jobs.insert(book_id, (AiJobState { running: true, ..Default::default() }, false));
    }
    let result = (|| -> Result<(), String> {
        let read = with(|s| s.ai_read_chapters(book_id))?;
        let done = with(|s| s.ai_summarised(book_id))?;
        if with(|s| s.ai_to_unlock(book_id))? > 0 {
            return Ok(()); // too few chapters read for a useful result (lore::MIN_READ)
        }
        let todo = lore::to_summarise(&read, &done, earlier);
        job_set(book_id, |j| j.total = todo.len() as u32);
        let call = |user: &str| {
            complete(&AiCall { service: &service, key: &key, model: &model, system: lore::SYSTEM, user, json: true })
                .map_err(|e| e.to_string())
        };
        for batch in todo.chunks(lore::BATCH) {
            if stopped(book_id) {
                return Ok(());
            }
            let texts: Vec<(u32, String)> =
                batch.iter().map(|(id, n)| chapter_text(*id).map(|t| (*n, t))).collect::<Result<_, _>>()?;
            let asked: Vec<u32> = batch.iter().map(|c| c.1).collect();
            let known = with(|s| s.lore_known(book_id, 40))?;
            let (mut sums, entries) = lore::parse_batch(&call(&lore::batch_prompt(&title, &known, &texts))?, &asked);
            // A chapter the model skipped still counts as done, so a rerun doesn't pay for it again.
            for n in &asked {
                if !sums.iter().any(|(m, _)| m == n) {
                    sums.push((*n, String::new()));
                }
            }
            with(|s| {
                s.ai_save_summaries(book_id, &sums)?;
                s.lore_merge(book_id, &entries)
            })?;
            let found = with(|s| s.lore(book_id))?.len() as u32;
            job_set(book_id, |j| {
                j.done += batch.len() as u32;
                j.found = found;
            });
        }
        let last = read.last().map(|c| c.1).unwrap_or(0);
        if last > 0 && with(|s| s.ai_recap(book_id))?.map(|r| r.0) != Some(last) {
            let sums: Vec<(u32, String)> =
                with(|s| s.ai_summaries(book_id, last))?.into_iter().filter(|(_, t)| !t.is_empty()).collect();
            if !sums.is_empty() {
                let paras = lore::parse_paragraphs(&call(&lore::recap_prompt(&title, &sums))?);
                if paras.is_empty() {
                    return Err(bt_core::ai::AiError::NoAnswer.to_string());
                }
                with(|s| s.ai_save_recap(book_id, last, &paras))?;
            }
        }
        Ok(())
    })();
    job_set(book_id, |j| {
        j.running = false;
        j.error = result.as_ref().err().cloned();
    });
    result
}

/// "This chapter so far" (reader 3.55): a summary of `chapter_id` up to `fraction` of its text. Not stored.
pub fn ai_chapter_so_far(
    title: String,
    chapter: u32,
    chapter_id: i64,
    fraction: f64,
    service: String,
    key: String,
    model: String,
) -> Result<Vec<String>, String> {
    use bt_core::ai::{AiCall, AiError, complete};
    let all = chapter_text(chapter_id)?;
    let upto = (all.chars().count() as f64 * fraction.clamp(0.0, 1.0)) as usize;
    let text: String = all.chars().take(upto).collect();
    let user = bt_core::lore::so_far_prompt(&title, chapter, &text);
    let out = complete(&AiCall { service: &service, key: &key, model: &model, system: bt_core::lore::SYSTEM, user: &user, json: true })
        .map_err(|e| e.to_string())?;
    let paras = bt_core::lore::parse_paragraphs(&out);
    if paras.is_empty() { Err(AiError::NoAnswer.to_string()) } else { Ok(paras) }
}

/// Save a Who's Who entry as edited (id 0 = new). Returns its id.
pub fn ai_lore_save(book_id: i64, entry: LoreEntry) -> Result<i64, String> {
    with(|s| s.lore_save(book_id, &entry))
}

pub fn ai_lore_delete(id: i64) -> Result<(), String> {
    with(|s| s.lore_delete(id))
}

/// Forget recaps and Who's Who (kept entries stay), for one novel or, without one, all of them.
pub fn ai_forget(book_id: Option<i64>) -> Result<(), String> {
    with(|s| match book_id {
        Some(id) => s.ai_forget(id),
        None => s.ai_forget_all(),
    })
}

/// Paint a picture with AI Horde and keep it. Takes minutes when Horde is busy.
pub fn ai_image_create(
    book_id: i64,
    description: String,
    title: String,
    style: String,
    subject: Option<String>,
) -> Result<AiPicture, String> {
    let bytes = bt_core::horde::paint(&bt_core::horde::prompt(&style, &description)).map_err(|e| e.to_string())?;
    // The whole description is the caption: Create Again starts from it.
    with(|s| s.ai_add_picture(book_id, &bytes, &title, &description, &style, subject.as_deref()))
}

pub fn ai_image_delete(id: i64) -> Result<(), String> {
    with(|s| s.ai_delete_picture(id))
}

/// "For Character" (2.38): the picture becomes the entry's portrait.
pub fn ai_image_for(id: i64, subject: String) -> Result<(), String> {
    with(|s| s.ai_set_picture_subject(id, &subject))
}
