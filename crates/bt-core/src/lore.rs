//! What the AI helpers know about a novel (spec 2026-12-22-ai-system-design.md): chapter summaries, Who's Who
//! entries and pictures, all bounded by how far the reader has read. Prompts and parsing are pure; the job that
//! walks chapters lives in bt-ffi (it needs the sources to fetch missing chapter text).

use std::collections::HashSet;

use rusqlite::{OptionalExtension, params};
use serde_json::Value;

use crate::ai::json_text;
use crate::storage::{Result, Store, now};

#[derive(Debug, Clone, PartialEq, Default)]
pub struct LoreRelation {
    pub name: String,
    pub relation: String,
}

/// One Who's Who entry (Figma 2.31, 2.32, 2.41).
#[derive(Debug, Clone, PartialEq, Default)]
pub struct LoreEntry {
    pub id: i64,
    pub name: String,
    /// person, place or term.
    pub kind: String,
    pub role: String,
    pub aka: Vec<String>,
    pub about: String,
    /// Chapter number (1-based) of the first mention.
    pub since: u32,
    /// Chapters it appears in (graph links), in order.
    pub chapters: Vec<u32>,
    /// Appears with: the entries sharing the most chapters, worked out locally ("12 chapters together").
    pub relations: Vec<LoreRelation>,
    /// Keep my changes: the AI never rewrites it.
    pub keep: bool,
}

#[derive(Debug, Clone, PartialEq)]
pub struct AiPicture {
    pub id: i64,
    pub path: String,
    pub title: String,
    pub caption: String,
    pub style: String,
    /// Who's Who entry it shows, by name ("For Character").
    pub subject: Option<String>,
}

/// A chapter the helpers may read: (chapter id, chapter number 1-based).
pub type ReadChapter = (i64, u32);

/// Summaries per call when building.
pub const BATCH: usize = 5;
/// Recap and Who's Who start after this many chapters read (fewer gives thin, misleading results); a shorter novel
/// needs all of its chapters. "This chapter so far" has no minimum.
pub const MIN_READ: u32 = 5;
/// A first build covers only this many of the latest chapters read ("Read Earlier Chapters" does the rest).
pub const WINDOW: u32 = 30;
/// Characters of one chapter sent at most (long chapters are cut; the start carries most names).
pub const CHAPTER_CHARS: usize = 12_000;

/// Read chapters still to summarise: the latest [WINDOW] read, or (with `earlier`) every read one. Never unread ones:
/// `read` is already bounded by [Store::ai_read_chapters].
pub fn to_summarise(read: &[ReadChapter], done: &HashSet<u32>, earlier: bool) -> Vec<ReadChapter> {
    let last = read.last().map(|c| c.1).unwrap_or(0);
    let from = if earlier { 0 } else { last.saturating_sub(WINDOW) };
    read.iter().filter(|c| c.1 > from && !done.contains(&c.1)).copied().collect()
}

fn fold(s: &str) -> String {
    s.trim().to_lowercase()
}

impl Store {
    /// Chapters read so far, in order: everything up to the furthest chapter marked read, plus the open chapter once
    /// it's 90% read. Nothing past that, ever.
    pub fn ai_read_chapters(&self, book_id: i64) -> Result<Vec<ReadChapter>> {
        let marked: Option<i64> = self.conn.query_row(
            "SELECT max(chapter_index) FROM chapters WHERE book_id = ?1 AND is_read = 1",
            [book_id],
            |r| r.get(0),
        )?;
        let open: Option<i64> = self
            .conn
            .query_row(
                "SELECT c.chapter_index FROM reading_progress p JOIN chapters c ON c.id = p.chapter_id
                 WHERE p.book_id = ?1 AND p.fraction >= 0.9",
                [book_id],
                |r| r.get(0),
            )
            .optional()?;
        let Some(last) = marked.max(open) else { return Ok(vec![]) };
        let mut st = self.conn.prepare(
            "SELECT id, chapter_index FROM chapters WHERE book_id = ?1 AND chapter_index <= ?2 ORDER BY chapter_index",
        )?;
        let rows = st.query_map(params![book_id, last], |r| Ok((r.get(0)?, r.get::<_, i64>(1)? as u32 + 1)))?;
        Ok(rows.collect::<std::result::Result<_, _>>()?)
    }

    /// Chapters still to read before Recap and Who's Who start (0 = ready).
    pub fn ai_to_unlock(&self, book_id: i64) -> Result<u32> {
        let total: u32 = self.conn.query_row("SELECT count(*) FROM chapters WHERE book_id = ?1", [book_id], |r| r.get(0))?;
        Ok(MIN_READ.min(total).saturating_sub(self.ai_read_chapters(book_id)?.len() as u32))
    }

    /// Chapter numbers that already have a summary.
    pub fn ai_summarised(&self, book_id: i64) -> Result<HashSet<u32>> {
        let mut st = self.conn.prepare("SELECT chapter FROM ai_summaries WHERE book_id = ?1")?;
        let rows = st.query_map([book_id], |r| r.get(0))?;
        Ok(rows.collect::<std::result::Result<_, _>>()?)
    }

    pub fn ai_save_summaries(&self, book_id: i64, summaries: &[(u32, String)]) -> Result<()> {
        let t = now();
        for (ch, text) in summaries {
            self.conn.execute(
                "INSERT INTO ai_summaries(book_id, chapter, text, created_at) VALUES (?1, ?2, ?3, ?4)
                 ON CONFLICT(book_id, chapter) DO UPDATE SET text = excluded.text, created_at = excluded.created_at",
                params![book_id, ch, text, t],
            )?;
        }
        Ok(())
    }

    /// Summaries up to and including chapter `upto`, in order.
    pub fn ai_summaries(&self, book_id: i64, upto: u32) -> Result<Vec<(u32, String)>> {
        let mut st =
            self.conn.prepare("SELECT chapter, text FROM ai_summaries WHERE book_id = ?1 AND chapter <= ?2 ORDER BY chapter")?;
        let rows = st.query_map(params![book_id, upto], |r| Ok((r.get(0)?, r.get(1)?)))?;
        Ok(rows.collect::<std::result::Result<_, _>>()?)
    }

    /// The story so far, when made for exactly `upto` chapters.
    pub fn ai_recap(&self, book_id: i64) -> Result<Option<(u32, Vec<String>)>> {
        let row: Option<(u32, String)> = self
            .conn
            .query_row("SELECT upto, paragraphs FROM ai_recaps WHERE book_id = ?1", [book_id], |r| Ok((r.get(0)?, r.get(1)?)))
            .optional()?;
        Ok(row.map(|(u, p)| (u, serde_json::from_str(&p).unwrap_or_default())))
    }

    pub fn ai_save_recap(&self, book_id: i64, upto: u32, paragraphs: &[String]) -> Result<()> {
        self.conn.execute(
            "INSERT OR REPLACE INTO ai_recaps(book_id, upto, paragraphs, created_at) VALUES (?1, ?2, ?3, ?4)",
            params![book_id, upto, serde_json::to_string(paragraphs).unwrap_or_default(), now()],
        )?;
        Ok(())
    }

    /// Who's Who, people first then by first mention; empty when not built. Each entry carries its chapters and
    /// who it appears with most.
    pub fn lore(&self, book_id: i64) -> Result<Vec<LoreEntry>> {
        let mut st = self.conn.prepare(
            "SELECT id, name, kind, role, aka, about, since, keep FROM lore_entries WHERE book_id = ?1
             ORDER BY CASE kind WHEN 'person' THEN 0 WHEN 'place' THEN 1 ELSE 2 END, since, name",
        )?;
        let rows = st.query_map([book_id], |r| {
            Ok(LoreEntry {
                id: r.get(0)?,
                name: r.get(1)?,
                kind: r.get(2)?,
                role: r.get(3)?,
                aka: serde_json::from_str(&r.get::<_, String>(4)?).unwrap_or_default(),
                about: r.get(5)?,
                since: r.get(6)?,
                chapters: vec![],
                relations: vec![],
                keep: r.get(7)?,
            })
        })?;
        let mut all: Vec<LoreEntry> = rows.collect::<std::result::Result<_, _>>()?;
        let mut st = self.conn.prepare(
            "SELECT m.entry_id, m.chapter FROM lore_mentions m JOIN lore_entries e ON e.id = m.entry_id
             WHERE e.book_id = ?1 ORDER BY m.chapter",
        )?;
        let links: Vec<(i64, u32)> = st.query_map([book_id], |r| Ok((r.get(0)?, r.get(1)?)))?.collect::<std::result::Result<_, _>>()?;
        let mut by_chapter: std::collections::HashMap<u32, Vec<i64>> = Default::default();
        for (id, ch) in &links {
            by_chapter.entry(*ch).or_default().push(*id);
            if let Some(e) = all.iter_mut().find(|e| e.id == *id) {
                e.chapters.push(*ch);
            }
        }
        let names: std::collections::HashMap<i64, String> = all.iter().map(|e| (e.id, e.name.clone())).collect();
        for e in &mut all {
            let mut shared: std::collections::HashMap<i64, u32> = Default::default();
            for ch in &e.chapters {
                for other in &by_chapter[ch] {
                    if *other != e.id {
                        *shared.entry(*other).or_default() += 1;
                    }
                }
            }
            let mut top: Vec<(i64, u32)> = shared.into_iter().collect();
            top.sort_by(|a, b| b.1.cmp(&a.1).then(a.0.cmp(&b.0)));
            e.relations = top
                .into_iter()
                .take(5)
                .map(|(id, n)| LoreRelation {
                    name: names[&id].clone(),
                    relation: format!("{n} chapter{} together", if n == 1 { "" } else { "s" }),
                })
                .collect();
        }
        Ok(all)
    }

    /// Has Who's Who been built (even if it found nobody)?
    pub fn lore_built(&self, book_id: i64) -> Result<bool> {
        Ok(self.conn.query_row("SELECT count(*) FROM ai_summaries WHERE book_id = ?1", [book_id], |r| r.get::<_, i64>(0))? > 0
            || self.conn.query_row("SELECT count(*) FROM lore_entries WHERE book_id = ?1", [book_id], |r| r.get::<_, i64>(0))? > 0)
    }

    /// Save an entry as the reader edited it (always kept from then on when `keep`). id 0 = new.
    pub fn lore_save(&self, book_id: i64, e: &LoreEntry) -> Result<i64> {
        // ponytail: lore_entries.relations (from the first schema) stays unused; relations are worked out in lore().
        let aka = serde_json::to_string(&e.aka).unwrap_or_default();
        if e.id == 0 {
            self.conn.execute(
                "INSERT INTO lore_entries(book_id, name, kind, role, aka, about, since, keep)
                 VALUES (?1, ?2, ?3, ?4, ?5, ?6, ?7, ?8)",
                params![book_id, e.name, e.kind, e.role, aka, e.about, e.since, e.keep],
            )?;
            return Ok(self.conn.last_insert_rowid());
        }
        self.conn.execute(
            "UPDATE lore_entries SET name = ?2, kind = ?3, role = ?4, aka = ?5, about = ?6, since = ?7, keep = ?8
             WHERE id = ?1",
            params![e.id, e.name, e.kind, e.role, aka, e.about, e.since, e.keep],
        )?;
        Ok(e.id)
    }

    pub fn lore_delete(&self, id: i64) -> Result<()> {
        self.conn.execute("DELETE FROM lore_entries WHERE id = ?1", [id])?;
        Ok(())
    }

    /// Fold what the AI found into Who's Who: matched by name or another name, kept entries untouched (their chapter
    /// links still grow: those are facts, not edits), the first mention kept, other names added, the newest
    /// description and role winning.
    pub fn lore_merge(&self, book_id: i64, found: &[LoreEntry]) -> Result<()> {
        let mut all = self.lore(book_id)?;
        for f in found {
            let names: HashSet<String> = std::iter::once(&f.name).chain(&f.aka).map(|n| fold(n)).collect();
            let hit = all.iter_mut().find(|e| std::iter::once(&e.name).chain(&e.aka).any(|n| names.contains(&fold(n))));
            let id = match hit {
                Some(e) if e.keep => e.id,
                Some(e) => {
                    for a in std::iter::once(&f.name).chain(&f.aka) {
                        if fold(a) != fold(&e.name) && !e.aka.iter().any(|x| fold(x) == fold(a)) {
                            e.aka.push(a.clone());
                        }
                    }
                    if !f.about.is_empty() {
                        e.about = f.about.clone();
                    }
                    if !f.role.is_empty() {
                        e.role = f.role.clone();
                    }
                    e.since = e.since.min(f.since);
                    let e = e.clone();
                    self.lore_save(book_id, &e)?
                }
                None => {
                    let id = self.lore_save(book_id, &LoreEntry { id: 0, keep: false, ..f.clone() })?;
                    all.push(LoreEntry { id, ..f.clone() });
                    id
                }
            };
            for ch in f.chapters.iter().chain([&f.since]) {
                self.conn.execute("INSERT OR IGNORE INTO lore_mentions(entry_id, chapter) VALUES (?1, ?2)", params![id, ch])?;
            }
        }
        Ok(())
    }

    /// Names already known, most recently seen first, for the next building call (so descriptions grow instead of
    /// starting over each batch). At most `max`.
    pub fn lore_known(&self, book_id: i64, max: usize) -> Result<Vec<(String, String)>> {
        let mut all = self.lore(book_id)?;
        all.sort_by_key(|e| std::cmp::Reverse(e.chapters.last().copied().unwrap_or(e.since)));
        Ok(all.into_iter().take(max).map(|e| (e.name, e.about)).collect())
    }

    /// Forget everything the helpers made for a novel (the reader's kept entries stay).
    pub fn ai_forget(&self, book_id: i64) -> Result<()> {
        self.conn.execute("DELETE FROM ai_summaries WHERE book_id = ?1", [book_id])?;
        self.conn.execute("DELETE FROM ai_recaps WHERE book_id = ?1", [book_id])?;
        self.conn.execute("DELETE FROM lore_entries WHERE book_id = ?1 AND keep = 0", [book_id])?;
        Ok(())
    }

    /// Forget for every novel (More › AI Features › Privacy). Pictures and kept entries stay.
    pub fn ai_forget_all(&self) -> Result<()> {
        self.conn.execute_batch("DELETE FROM ai_summaries; DELETE FROM ai_recaps; DELETE FROM lore_entries WHERE keep = 0;")?;
        Ok(())
    }

    pub fn ai_pictures(&self, book_id: i64) -> Result<Vec<AiPicture>> {
        let mut st = self.conn.prepare(
            "SELECT id, path, title, caption, style, subject FROM ai_images WHERE book_id = ?1 ORDER BY created_at DESC",
        )?;
        let root = self.path("");
        let rows = st.query_map([book_id], |r| {
            Ok(AiPicture {
                id: r.get(0)?,
                path: root.join(r.get::<_, String>(1)?).display().to_string(),
                title: r.get(2)?,
                caption: r.get(3)?,
                style: r.get(4)?,
                subject: r.get(5)?,
            })
        })?;
        Ok(rows.collect::<std::result::Result<_, _>>()?)
    }

    /// Keep a picture's bytes under `ai_images/` and list it. Returns it.
    pub fn ai_add_picture(&self, book_id: i64, png: &[u8], title: &str, caption: &str, style: &str, subject: Option<&str>) -> Result<AiPicture> {
        let dir = self.path("ai_images");
        std::fs::create_dir_all(&dir)?;
        let t = now();
        let rel = format!("ai_images/{book_id}-{t}-{}.webp", png.len());
        std::fs::write(self.path(&rel), png)?;
        self.conn.execute(
            "INSERT INTO ai_images(book_id, path, title, caption, style, subject, created_at) VALUES (?1, ?2, ?3, ?4, ?5, ?6, ?7)",
            params![book_id, rel, title, caption, style, subject, t],
        )?;
        let id = self.conn.last_insert_rowid();
        Ok(AiPicture {
            id,
            path: self.path(&rel).display().to_string(),
            title: title.into(),
            caption: caption.into(),
            style: style.into(),
            subject: subject.map(String::from),
        })
    }

    pub fn ai_delete_picture(&self, id: i64) -> Result<()> {
        let rel: Option<String> =
            self.conn.query_row("SELECT path FROM ai_images WHERE id = ?1", [id], |r| r.get(0)).optional()?;
        if let Some(rel) = rel {
            let _ = std::fs::remove_file(self.path(&rel));
        }
        self.conn.execute("DELETE FROM ai_images WHERE id = ?1", [id])?;
        Ok(())
    }

    /// "For Character": the picture becomes that entry's portrait.
    pub fn ai_set_picture_subject(&self, id: i64, subject: &str) -> Result<()> {
        self.conn.execute("UPDATE ai_images SET subject = ?2 WHERE id = ?1", params![id, subject])?;
        Ok(())
    }
}

// ── Prompts ───────────────────────────────────────────────────────────

pub const SYSTEM: &str = "You help readers keep track of long web novels. Use only the chapter text given; never \
    reveal or guess anything from later chapters. Answer with JSON only.";

/// One building call: summaries of these chapters and who/what appears in which. `known` (name, about so far)
/// lets descriptions build on earlier chapters without sending them again.
pub fn batch_prompt(title: &str, known: &[(String, String)], chapters: &[(u32, String)]) -> String {
    let mut s = format!("Novel: {title}\n\n");
    if !known.is_empty() {
        s.push_str("Known so far from earlier chapters:\n");
        for (name, about) in known {
            let short: String = about.chars().take(160).collect();
            s.push_str(&format!("- {name}: {short}\n"));
        }
        s.push('\n');
    }
    for (n, text) in chapters {
        let cut: String = text.chars().take(CHAPTER_CHARS).collect();
        s.push_str(&format!("=== Chapter {n} ===\n{cut}\n\n"));
    }
    s.push_str(
        "For each chapter, write a 2–3 sentence summary of what happens. Then list the people, places and terms \
         (skills, organisations, items) that matter in these chapters, using the same names as above for anyone \
         already known. For each: name, kind (person, place or term), role in a few words, other names used, one or \
         two sentences about them as of these chapters (building on what's known), and the chapter numbers they \
         appear in. Answer as JSON: {\"chapters\":[{\"chapter\":1,\"summary\":\"…\"}],\
         \"entries\":[{\"name\":\"…\",\"kind\":\"person\",\"role\":\"…\",\"aka\":[\"…\"],\"about\":\"…\",\
         \"chapters\":[1]}]}",
    );
    s
}

/// Summaries (only for the chapters asked about) and entries (first mention clamped into the batch).
pub fn parse_batch(text: &str, asked: &[u32]) -> (Vec<(u32, String)>, Vec<LoreEntry>) {
    let Some(v) = json_text(text) else { return (vec![], vec![]) };
    let first = asked.iter().copied().min().unwrap_or(1);
    let last = asked.iter().copied().max().unwrap_or(1);
    let num = |x: &Value| x.as_u64().map(|n| n as u32).or_else(|| x.as_str().and_then(|s| s.trim().parse().ok()));
    let summaries = v["chapters"]
        .as_array()
        .into_iter()
        .flatten()
        .filter_map(|c| {
            let n = num(&c["chapter"])?;
            let s = c["summary"].as_str()?.trim();
            (asked.contains(&n) && !s.is_empty()).then(|| (n, s.to_string()))
        })
        .collect();
    let str_of = |x: &Value| x.as_str().unwrap_or_default().trim().to_string();
    let entries = v["entries"]
        .as_array()
        .into_iter()
        .flatten()
        .filter_map(|e| {
            let name = str_of(&e["name"]);
            if name.is_empty() {
                return None;
            }
            let kind = match str_of(&e["kind"]).to_lowercase().as_str() {
                "place" | "location" => "place",
                "term" | "item" | "skill" | "organisation" | "organization" => "term",
                _ => "person",
            };
            // Chapters outside this batch are dropped: links only ever point at chapters actually sent.
            let mut chapters: Vec<u32> = e["chapters"].as_array().into_iter().flatten().filter_map(num).filter(|n| asked.contains(n)).collect();
            if let Some(n) = num(&e["chapter"]).filter(|n| asked.contains(n)) {
                chapters.push(n); // older single-chapter answers
            }
            chapters.sort_unstable();
            chapters.dedup();
            Some(LoreEntry {
                id: 0,
                name,
                kind: kind.into(),
                role: str_of(&e["role"]),
                aka: e["aka"].as_array().into_iter().flatten().map(str_of).filter(|a| !a.is_empty()).collect(),
                about: str_of(&e["about"]),
                since: chapters.first().copied().unwrap_or(first).clamp(first, last),
                chapters,
                relations: vec![],
                keep: false,
            })
        })
        .collect();
    (summaries, entries)
}

/// The story so far from chapter summaries.
pub fn recap_prompt(title: &str, summaries: &[(u32, String)]) -> String {
    let mut s = format!("Novel: {title}\n\nChapter summaries so far:\n");
    for (n, t) in summaries {
        s.push_str(&format!("{n}. {t}\n"));
    }
    s.push_str(
        "\nWrite \"the story so far\" for a reader coming back to this novel: 3–5 short paragraphs, most space on \
         recent events, naming the main characters. Answer as JSON: {\"paragraphs\":[\"…\"]}",
    );
    s
}

pub fn parse_paragraphs(text: &str) -> Vec<String> {
    json_text(text)
        .and_then(|v| v["paragraphs"].as_array().cloned())
        .unwrap_or_default()
        .iter()
        .filter_map(|p| p.as_str().map(str::trim).filter(|p| !p.is_empty()).map(String::from))
        .collect()
}

/// "This chapter so far" (reader 3.55): only the text up to where the reader is.
pub fn so_far_prompt(title: &str, chapter: u32, text: &str) -> String {
    let cut: String = text.chars().rev().take(CHAPTER_CHARS).collect::<Vec<_>>().into_iter().rev().collect();
    format!(
        "Novel: {title}\n\n=== Chapter {chapter}, up to where the reader stopped ===\n{cut}\n\n\
         Summarise what has happened in this chapter so far in 2–4 sentences. Answer as JSON: {{\"paragraphs\":[\"…\"]}}"
    )
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::remote::RemoteNovel;

    #[test]
    fn batch_parses_and_clamps() {
        let (s, e) = parse_batch(
            r#"```json
            {"chapters":[{"chapter":3,"summary":"Cale wakes up."},{"chapter":"4","summary":"He meets Choi Han."},
                         {"chapter":9,"summary":"From the future"}],
             "entries":[{"name":"Cale Henituse","kind":"person","role":"Trash of the count's family","aka":["Cale"],
                         "about":"A noble.","chapters":[1,4,9]},
                        {"name":"Western Continent","kind":"Location"},{"name":""}]}```"#,
            &[3, 4],
        );
        assert_eq!(s, [(3, "Cale wakes up.".to_string()), (4, "He meets Choi Han.".to_string())]);
        assert_eq!(e.len(), 2);
        assert_eq!(e[0].chapters, [4], "links only to chapters that were sent");
        assert_eq!(e[0].since, 4);
        assert_eq!(e[1].kind, "place");
        assert_eq!(e[1].since, 3, "no chapters given: the batch's first");
    }

    fn store_with_book(chapters: u32) -> (tempfile::TempDir, Store, i64, Vec<i64>) {
        let dir = tempfile::tempdir().unwrap();
        let store = Store::open(dir.path()).unwrap();
        let id = store
            .save_remote(&RemoteNovel {
                source_id: "s".into(),
                url: "https://x.example/trash".into(),
                title: "Trash".into(),
                author: None,
                synopsis: None,
                cover_url: None,
                chapters: (1..=chapters).map(|i| (format!("Chapter {i}"), format!("https://x.example/t/{i}"))).collect(),
            })
            .unwrap();
        let ids: Vec<i64> = {
            let mut st = store.conn.prepare("SELECT id FROM chapters WHERE book_id = ?1 ORDER BY chapter_index").unwrap();
            st.query_map([id], |r| r.get(0)).unwrap().map(|r| r.unwrap()).collect()
        };
        (dir, store, id, ids)
    }

    #[test]
    fn bound_never_passes_the_reader() {
        let (_d, store, id, ch) = store_with_book(10);
        assert!(store.ai_read_chapters(id).unwrap().is_empty(), "nothing read");
        assert_eq!(store.ai_to_unlock(id).unwrap(), 5);
        store.set_chapters_read(&ch[..3], true).unwrap();
        store.save_progress(id, ch[4], 0, 0, 0.5).unwrap();
        let got: Vec<u32> = store.ai_read_chapters(id).unwrap().into_iter().map(|c| c.1).collect();
        assert_eq!(got, [1, 2, 3], "chapter 5 is half read: not yet");
        assert_eq!(store.ai_to_unlock(id).unwrap(), 2);
        store.save_progress(id, ch[4], 0, 0, 0.95).unwrap();
        assert_eq!(store.ai_read_chapters(id).unwrap().len(), 5, "chapter 5 nearly done counts, 4 in between too");
        assert_eq!(store.ai_to_unlock(id).unwrap(), 0);
        let (_d2, short, sid, sch) = store_with_book(3);
        short.set_chapters_read(&sch, true).unwrap();
        assert_eq!(short.ai_to_unlock(sid).unwrap(), 0, "a 3-chapter novel needs only its 3");
        // Re-reading chapter 2 doesn't shrink what's known.
        store.save_progress(id, ch[1], 0, 0, 0.1).unwrap();
        assert_eq!(store.ai_read_chapters(id).unwrap().len(), 3);
    }

    #[test]
    fn merge_keeps_reader_edits() {
        let (_d, store, id, _) = store_with_book(1);
        let e = |name: &str, about: &str, since: u32| LoreEntry {
            name: name.into(),
            kind: "person".into(),
            about: about.into(),
            since,
            ..Default::default()
        };
        store.lore_merge(id, &[e("Cale Henituse", "old", 1), e("Ron", "butler", 2)]).unwrap();
        let mut ron = store.lore(id).unwrap().into_iter().find(|x| x.name == "Ron").unwrap();
        ron.about = "My notes".into();
        ron.keep = true;
        store.lore_save(id, &ron).unwrap();
        store
            .lore_merge(id, &[LoreEntry { aka: vec!["Cale Henituse".into()], ..e("Cale", "new", 5) }, e("Ron", "assassin", 9)])
            .unwrap();
        let all = store.lore(id).unwrap();
        assert_eq!(all.len(), 2);
        let cale = all.iter().find(|x| x.name == "Cale Henituse").unwrap();
        assert_eq!((cale.about.as_str(), cale.since), ("new", 1));
        assert_eq!(cale.aka, ["Cale"]);
        let ron = all.iter().find(|x| x.name == "Ron").unwrap();
        assert_eq!(ron.about, "My notes");
        assert_eq!(ron.chapters, [2, 9], "a kept entry still gains chapter links");
        assert_eq!(cale.chapters, [1, 5]);
        assert!(cale.relations.is_empty(), "no shared chapter yet");
        store.lore_merge(id, &[LoreEntry { chapters: vec![9], ..e("Cale", "", 9) }]).unwrap();
        let all = store.lore(id).unwrap();
        let cale = all.iter().find(|x| x.name == "Cale Henituse").unwrap();
        assert_eq!(cale.relations, [LoreRelation { name: "Ron".into(), relation: "1 chapter together".into() }]);
        assert_eq!(cale.about, "new", "an empty description doesn't erase one");
        assert_eq!(store.lore_known(id, 5).unwrap().len(), 2);
        store.ai_forget(id).unwrap();
        assert_eq!(store.lore(id).unwrap().len(), 1, "kept entries survive Forget");
        store.ai_forget_all().unwrap();
        assert_eq!(store.lore(id).unwrap().len(), 1);
    }

    #[test]
    fn window_covers_recent_reads_only() {
        let read: Vec<ReadChapter> = (1..=100).map(|n| (n as i64, n)).collect();
        let none = HashSet::new();
        let first: Vec<u32> = to_summarise(&read, &none, false).iter().map(|c| c.1).collect();
        assert_eq!((first[0], first.len()), (71, 30), "first build: the last 30 read");
        assert_eq!(to_summarise(&read, &none, true).len(), 100, "Read Earlier Chapters: all of them");
        let done: HashSet<u32> = (71..=95).collect();
        assert_eq!(to_summarise(&read, &done, false).len(), 5, "reading on: only the new ones");
        assert_eq!(to_summarise(&read[..8], &none, false).len(), 8, "8 read: those 8");
    }

    #[test]
    fn pictures_and_recaps_store() {
        let (_d, store, id, _) = store_with_book(1);
        let p = store.ai_add_picture(id, b"img", "Cale", "Portrait", "Anime", None).unwrap();
        assert!(std::path::Path::new(&p.path).exists());
        store.ai_set_picture_subject(p.id, "Cale").unwrap();
        assert_eq!(store.ai_pictures(id).unwrap()[0].subject.as_deref(), Some("Cale"));
        store.ai_delete_picture(p.id).unwrap();
        assert!(!std::path::Path::new(&p.path).exists());
        store.ai_save_recap(id, 7, &["One.".into()]).unwrap();
        assert_eq!(store.ai_recap(id).unwrap(), Some((7, vec!["One.".to_string()])));
        assert_eq!(parse_paragraphs(r#"{"paragraphs":["a"," ",""]}"#), ["a"]);
    }
}
