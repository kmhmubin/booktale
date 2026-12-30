//! App settings, stored as JSON values in the `settings` table (one row per group).

use serde::{Deserialize, Serialize};

use crate::storage::{Error, Store, now};

/// A slider's number; older versions saved one of three words, given here in the order of `words`.
fn number<'de, D: serde::Deserializer<'de>>(d: D, words: [(&str, f64); 3]) -> Result<f64, D::Error> {
    #[derive(Deserialize)]
    #[serde(untagged)]
    enum Saved {
        Number(f64),
        Word(String),
    }
    Ok(match Saved::deserialize(d)? {
        Saved::Number(n) => n,
        Saved::Word(w) => words.iter().find(|(name, _)| *name == w).unwrap_or(&words[1]).1,
    })
}

fn line<'de, D: serde::Deserializer<'de>>(d: D) -> Result<f64, D::Error> {
    number(d, [("Tight", 1.45), ("Normal", 1.6), ("Loose", 1.85)])
}
fn margins<'de, D: serde::Deserializer<'de>>(d: D) -> Result<f64, D::Error> {
    number(d, [("Narrow", 16.0), ("Normal", 24.0), ("Wide", 40.0)])
}
fn paragraph<'de, D: serde::Deserializer<'de>>(d: D) -> Result<f64, D::Error> {
    number(d, [("Tight", 8.0), ("Normal", 16.0), ("Loose", 28.0)])
}
fn letter<'de, D: serde::Deserializer<'de>>(d: D) -> Result<f64, D::Error> {
    number(d, [("Tight", -1.5), ("Normal", 0.0), ("Loose", 4.0)])
}
fn word<'de, D: serde::Deserializer<'de>>(d: D) -> Result<f64, D::Error> {
    number(d, [("Tight", -6.0), ("Normal", 0.0), ("Loose", 16.0)])
}

/// Reader appearance (Figma 3.22 Themes & Text, 3.30 Customize).
#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
#[serde(default)]
pub struct ReaderSettings {
    /// Theme id: paper, sepia, focus, quiet, night, black.
    pub theme: String,
    /// Use the Night theme while the system is in dark mode.
    pub night_in_dark_mode: bool,
    /// Font family name, e.g. "Newsreader".
    pub font: String,
    /// Text size as a fraction of the default (1.0 = 100%).
    pub text_scale: f64,
    /// Line height as a multiple of the text size.
    #[serde(deserialize_with = "line")]
    pub line_spacing: f64,
    /// Space at the sides of the page, in dp.
    #[serde(deserialize_with = "margins")]
    pub margins: f64,
    pub justify: bool,
    pub bold: bool,
    /// Space after a paragraph, in dp.
    #[serde(deserialize_with = "paragraph")]
    pub paragraph_spacing: f64,
    /// Extra space between letters, in % of the text size.
    #[serde(deserialize_with = "letter")]
    pub letter_spacing: f64,
    /// Extra space between words, in % of the text size.
    #[serde(deserialize_with = "word")]
    pub word_spacing: f64,
    /// Reading behaviour (Figma 7.52 Settings › Reader, 3.66 Customize › Reading).
    pub keep_screen_on: bool,
    pub volume_keys: bool,
    /// Tap the left or right edge to move a screen back or on (Tap Zones "Left · Right").
    pub tap_edges: bool,
    /// "9 min left in chapter" under the page.
    pub show_progress: bool,
    pub hide_status_bar: bool,
    /// Pages mode instead of scrolling (Figma 3.32, 3.66 Customize › Mode).
    pub paged: bool,
    /// How a page turns in Pages mode: slide, curl, fade (3.66), or none (E-ink, 7.47).
    pub page_turn: String,
    /// Warmer colours for night reading, 0 (off) to 1.
    pub warmth: f64,
    /// auto, portrait, landscape: held while reading.
    pub orientation: String,
    /// Hide the chapter title repeated in the text and translator credits ([crate::bloat]).
    pub hide_bloat: bool,
}

impl Default for ReaderSettings {
    fn default() -> Self {
        Self {
            theme: "paper".into(),
            night_in_dark_mode: true,
            font: "Newsreader".into(),
            text_scale: 1.0,
            line_spacing: 1.6,
            margins: 24.0,
            justify: false,
            bold: false,
            paragraph_spacing: 16.0,
            letter_spacing: 0.0,
            word_spacing: 0.0,
            keep_screen_on: true,
            volume_keys: false,
            tap_edges: false,
            show_progress: true,
            hide_status_bar: true,
            paged: false,
            page_turn: "curl".into(),
            warmth: 0.0,
            orientation: "auto".into(),
            hide_bloat: false,
        }
    }
}

pub const THEMES: [&str; 10] =
    ["paper", "parchment", "aged-gold", "clean", "sepia", "focus", "quiet", "midnight", "night", "black"];
pub const PAGE_TURNS: [&str; 4] = ["slide", "curl", "fade", "none"];
pub const TEXT_SCALE: (f64, f64) = (0.7, 2.0);

/// `v` inside `lo..=hi`, or `usual` when it isn't a number.
fn within(v: f64, lo: f64, hi: f64, usual: f64) -> f64 {
    if v.is_finite() { v.clamp(lo, hi) } else { usual }
}

impl ReaderSettings {
    /// This look with `from`'s reading behaviour.
    fn with_behaviour(self, from: &Self) -> Self {
        Self {
            keep_screen_on: from.keep_screen_on,
            volume_keys: from.volume_keys,
            tap_edges: from.tap_edges,
            show_progress: from.show_progress,
            hide_status_bar: from.hide_status_bar,
            paged: from.paged,
            page_turn: from.page_turn.clone(),
            warmth: from.warmth,
            orientation: from.orientation.clone(),
            hide_bloat: from.hide_bloat,
            ..self
        }
    }

    /// Unknown themes fall back to Paper; text size is clamped and rounded to 5% steps.
    fn sanitized(mut self) -> Self {
        // Custom themes (Figma 3.27) are "custom-<n>"; the UI keeps their colours and falls back if one is gone.
        if !THEMES.contains(&self.theme.as_str()) && !self.theme.starts_with("custom-") {
            self.theme = "paper".into();
        }
        if !PAGE_TURNS.contains(&self.page_turn.as_str()) {
            self.page_turn = "curl".into();
        }
        if !["auto", "portrait", "landscape"].contains(&self.orientation.as_str()) {
            self.orientation = "auto".into();
        }
        self.warmth = if self.warmth.is_finite() { self.warmth.clamp(0.0, 1.0) } else { 0.0 };
        self.line_spacing = within(self.line_spacing, 1.2, 2.2, 1.6);
        self.margins = within(self.margins, 8.0, 48.0, 24.0);
        self.paragraph_spacing = within(self.paragraph_spacing, 0.0, 40.0, 16.0);
        self.word_spacing = within(self.word_spacing, -10.0, 30.0, 0.0);
        self.letter_spacing = within(self.letter_spacing, -3.0, 8.0, 0.0);
        if self.font.trim().is_empty() {
            self.font = "Newsreader".into();
        }
        let s = if self.text_scale.is_finite() { self.text_scale } else { 1.0 };
        self.text_scale = (s.clamp(TEXT_SCALE.0, TEXT_SCALE.1) * 20.0).round() / 20.0;
        self
    }
}

const READER: &str = "reader";
const LIBRARY: &str = "library";

/// Library view (Figma 1.14 Library menu and its submenus 1.15–1.18). Values are the lowercase option names.
#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
#[serde(default)]
pub struct LibrarySettings {
    /// grid, list, bookshelf
    pub layout: String,
    /// last_read, latest_chapter, unread, title, date_added
    pub sort: String,
    /// Newest First (Oldest First when false); for Title, A–Z when true.
    pub newest_first: bool,
    /// all, unread, downloaded, started, completed
    pub filter: String,
    /// number, dot, off
    pub badge: String,
    /// small, medium, large
    pub cover_size: String,
}

impl Default for LibrarySettings {
    fn default() -> Self {
        Self {
            layout: "grid".into(),
            sort: "last_read".into(),
            newest_first: true,
            filter: "all".into(),
            badge: "number".into(),
            cover_size: "medium".into(),
        }
    }
}

impl LibrarySettings {
    /// Unknown values fall back to the default for that field.
    fn sanitized(mut self) -> Self {
        let d = Self::default();
        let fix = |v: &mut String, ok: &[&str], def: String| {
            if !ok.contains(&v.as_str()) {
                *v = def;
            }
        };
        // Compact was a layout of its own once: Grid with small covers looks the same.
        if self.layout == "compact" {
            self.layout = "grid".into();
            self.cover_size = "small".into();
        }
        fix(&mut self.layout, &["grid", "list", "bookshelf"], d.layout);
        fix(&mut self.sort, &["last_read", "latest_chapter", "unread", "title", "date_added"], d.sort);
        fix(&mut self.filter, &["all", "unread", "downloaded", "started", "completed"], d.filter);
        fix(&mut self.badge, &["number", "dot", "off"], d.badge);
        fix(&mut self.cover_size, &["small", "medium", "large"], d.cover_size);
        self
    }
}

/// Browse > Sources state: pinned ids in pin order, last-opened time (unix s) by id.
#[derive(Debug, Default, Clone, PartialEq, Serialize, Deserialize)]
#[serde(default)]
pub struct SourcePrefs {
    pub pinned: Vec<String>,
    pub last_used: std::collections::HashMap<String, i64>,
    /// Browse a source as a list instead of a cover grid (Figma 5.40).
    pub list_view: bool,
}

impl Store {
    /// A settings group; defaults if none or unreadable.
    pub(crate) fn group<T: serde::de::DeserializeOwned + Default>(&self, key: &str) -> Result<T, Error> {
        let json: Option<String> = self
            .conn
            .query_row("SELECT value FROM settings WHERE key = ?1", [key], |r| r.get(0))
            .map(Some)
            .or_else(|e| if matches!(e, rusqlite::Error::QueryReturnedNoRows) { Ok(None) } else { Err(e) })?;
        Ok(json.and_then(|j| serde_json::from_str::<T>(&j).ok()).unwrap_or_default())
    }

    pub(crate) fn set_group<T: Serialize>(&self, key: &str, value: &T) -> Result<(), Error> {
        let json = serde_json::to_string(value).map_err(|e| Error::Invalid(e.to_string()))?;
        self.conn.execute(
            "INSERT INTO settings(key, value, updated_at) VALUES(?1, ?2, ?3)
             ON CONFLICT(key) DO UPDATE SET value = excluded.value, updated_at = excluded.updated_at",
            rusqlite::params![key, json, now()],
        )?;
        Ok(())
    }

    /// Small app-wide choices kept as plain strings: theme, light/dark, Search In.
    /// Every app-wide choice at once (the FFI keeps them in memory).
    pub fn app_prefs(&self) -> Result<std::collections::HashMap<String, String>, Error> {
        self.group("app")
    }

    pub fn app_pref(&self, key: &str) -> Result<Option<String>, Error> {
        let m: std::collections::HashMap<String, String> = self.group("app")?;
        Ok(m.get(key).cloned())
    }

    pub fn set_app_pref(&self, key: &str, value: &str) -> Result<(), Error> {
        let mut m: std::collections::HashMap<String, String> = self.group("app")?;
        m.insert(key.to_owned(), value.to_owned());
        self.set_group("app", &m)
    }

    /// Saved site clearances by host: `(cookie, user_agent)` from a passed browser check (spec §9.1 step 3).
    // ponytail: plain settings row, fine for Cloudflare clearance; sign-in session cookies (Figma 5.62) go to
    // vault.enc when sign-in sources arrive.
    pub fn clearances(&self) -> Result<std::collections::HashMap<String, (String, String)>, Error> {
        self.group("clearances")
    }

    pub fn set_clearance(&self, host: &str, cookie: &str, user_agent: &str) -> Result<(), Error> {
        let mut all = self.clearances()?;
        all.insert(host.to_owned(), (cookie.to_owned(), user_agent.to_owned()));
        self.set_group("clearances", &all)
    }

    pub fn remove_clearance(&self, host: &str) -> Result<(), Error> {
        let mut all = self.clearances()?;
        all.remove(host.trim_start_matches("www."));
        self.set_group("clearances", &all)
    }

    /// Read-aloud choices (Figma 3.39–3.41, 7.53).
    pub fn listen_settings(&self) -> Result<ListenSettings, Error> {
        self.group("listen")
    }

    pub fn set_listen_settings(&self, s: &ListenSettings) -> Result<(), Error> {
        self.set_group("listen", s)
    }

    /// Pause History (Figma 4.25).
    pub fn history_paused(&self) -> Result<bool, Error> {
        self.group("history_paused")
    }

    pub fn set_history_paused(&self, on: bool) -> Result<(), Error> {
        self.set_group("history_paused", &on)
    }

    /// Recent searches on the Search tab (Figma 6.1), newest first.
    pub fn search_recents(&self) -> Result<Vec<String>, Error> {
        self.group("search_recents")
    }

    /// Put `query` first (once, case-insensitive), keeping the last 10.
    pub fn search_remember(&self, query: &str) -> Result<(), Error> {
        let q = query.trim();
        if q.is_empty() {
            return Ok(());
        }
        let mut all = self.search_recents()?;
        all.retain(|x| !x.eq_ignore_ascii_case(q));
        all.insert(0, q.to_owned());
        all.truncate(10);
        self.set_group("search_recents", &all)
    }

    /// Forget one recent search, or all of them (Clear).
    pub fn search_forget(&self, query: Option<&str>) -> Result<(), Error> {
        let mut all = self.search_recents()?;
        match query {
            Some(q) => all.retain(|x| x != q),
            None => all.clear(),
        }
        self.set_group("search_recents", &all)
    }

    /// Pinned sources and when each source was last opened (Figma 5.22).
    pub fn source_prefs(&self) -> Result<SourcePrefs, Error> {
        self.group("sources")
    }

    pub fn set_source_pinned(&self, id: &str, on: bool) -> Result<(), Error> {
        let mut p = self.source_prefs()?;
        p.pinned.retain(|x| x != id);
        if on {
            p.pinned.push(id.to_owned());
        }
        self.set_group("sources", &p)
    }

    pub fn set_browse_list_view(&self, on: bool) -> Result<(), Error> {
        let mut p = self.source_prefs()?;
        p.list_view = on;
        self.set_group("sources", &p)
    }

    pub fn source_used(&self, id: &str) -> Result<(), Error> {
        let mut p = self.source_prefs()?;
        p.last_used.insert(id.to_owned(), now());
        self.set_group("sources", &p)
    }

    /// When the library was last checked for new chapters (unix s), for "Updated 5 min ago".
    pub fn updates_checked(&self) -> Result<Option<i64>, Error> {
        Ok(self.update_prefs()?.checked)
    }

    pub fn set_updates_checked(&self, at: i64) -> Result<(), Error> {
        let mut p = self.update_prefs()?;
        p.checked = Some(at);
        self.set_group(UPDATES, &p)
    }

    /// Update Settings (Figma 4.10); defaults match the design.
    pub fn update_prefs(&self) -> Result<UpdatePrefs, Error> {
        self.group(UPDATES)
    }

    /// Save the sheet's choices; keeps when the library was last checked.
    pub fn set_update_prefs(&self, prefs: &UpdatePrefs) -> Result<(), Error> {
        let checked = self.update_prefs()?.checked;
        self.set_group(UPDATES, &UpdatePrefs { checked, ..prefs.clone() })
    }

    /// Saved reader settings; defaults if none or unreadable.
    pub fn reader_settings(&self) -> Result<ReaderSettings, Error> {
        Ok(self.group::<ReaderSettings>(READER)?.sanitized())
    }

    /// Save; returns what was stored (after clamping).
    pub fn set_reader_settings(&self, s: ReaderSettings) -> Result<ReaderSettings, Error> {
        let s = s.sanitized();
        self.set_group(READER, &s)?;
        Ok(s)
    }

    /// The reader settings a novel opens with: its own look when it has one (Figma 2.51 "Just for this
    /// novel"); reading behaviour (keep screen on, volume keys…) is always the app's.
    pub fn book_reader_settings(&self, book_id: i64) -> Result<ReaderSettings, Error> {
        let app = self.reader_settings()?;
        Ok(match self.novel_prefs(book_id)?.reader {
            Some(own) => own.sanitized().with_behaviour(&app),
            None => app,
        })
    }

    /// Save from the reader: into the novel's own look when it has one, else for every novel.
    pub fn set_book_reader_settings(&self, book_id: i64, s: ReaderSettings) -> Result<ReaderSettings, Error> {
        let mut p = self.novel_prefs(book_id)?;
        if p.reader.is_none() {
            return self.set_reader_settings(s);
        }
        let s = s.sanitized();
        self.set_reader_settings(self.reader_settings()?.with_behaviour(&s))?;
        p.reader = Some(s.clone());
        self.set_novel_prefs(book_id, &p)?;
        Ok(s)
    }

    pub fn library_settings(&self) -> Result<LibrarySettings, Error> {
        Ok(self.group::<LibrarySettings>(LIBRARY)?.sanitized())
    }

    /// Save; returns what was stored (unknown values replaced by defaults).
    pub fn set_library_settings(&self, s: LibrarySettings) -> Result<LibrarySettings, Error> {
        let s = s.sanitized();
        self.set_group(LIBRARY, &s)?;
        Ok(s)
    }
}

const UPDATES: &str = "updates";

/// One novel's settings (Figma 2.51). `None` follows the app setting.
#[derive(Debug, Default, Clone, PartialEq, Serialize, Deserialize)]
#[serde(default)]
pub struct NovelPrefs {
    /// "Check for new chapters" off: left out of update checks.
    pub skip_updates: bool,
    /// Download new chapters found by checks (Settings › Downloads › New chapters).
    pub auto_download: Option<bool>,
    /// Delete downloaded chapters once read (Settings › Downloads).
    pub delete_read: Option<bool>,
    /// Chapter list shows "Chapter 12" instead of the title.
    pub numbers_only: bool,
    /// Chapter list order; `None` = the order picked for all novels.
    pub newest_first: Option<bool>,
    /// Reader "Just for this novel": its own font, theme and spacing; `None` = same as other novels.
    pub reader: Option<ReaderSettings>,
}

impl Store {
    pub fn novel_prefs(&self, book_id: i64) -> Result<NovelPrefs, Error> {
        self.group(&format!("novel.{book_id}"))
    }

    pub fn set_novel_prefs(&self, book_id: i64, p: &NovelPrefs) -> Result<(), Error> {
        self.set_group(&format!("novel.{book_id}"), p)
    }

    /// "Use this sort for all novels" (2.51): newest first by default.
    pub fn novels_newest_first(&self) -> Result<bool, Error> {
        self.group("novel.default")
    }

    pub fn set_novels_newest_first(&self, on: bool) -> Result<(), Error> {
        self.set_group("novel.default", &on)
    }
}

/// Update Settings (Figma 4.10). `interval_hours` 0 = never check automatically.
#[derive(Debug, Clone, PartialEq, Serialize, serde::Deserialize)]
#[serde(default)]
pub struct UpdatePrefs {
    /// When the library was last checked (unix s).
    pub checked: Option<i64>,
    pub interval_hours: u32,
    pub wifi_only: bool,
    pub charging_only: bool,
    /// Only novels on this shelf; `None` = all.
    pub shelf: Option<i64>,
    pub skip_completed: bool,
    pub skip_unstarted: bool,
    pub notify: bool,
    /// Update Problems notification (Figma 7.51).
    pub notify_problems: bool,
    /// Novels left out of the New Chapters notification (2.52 "Notify me when it arrives" off).
    #[serde(default)]
    pub muted: Vec<i64>,
}

impl Default for UpdatePrefs {
    fn default() -> Self {
        UpdatePrefs {
            checked: None,
            interval_hours: 12,
            wifi_only: true,
            charging_only: false,
            shelf: None,
            skip_completed: true,
            skip_unstarted: false,
            notify: true,
            notify_problems: true,
            muted: Vec::new(),
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn source_pins_keep_order_and_last_used() {
        let dir = tempfile::tempdir().unwrap();
        let store = Store::open(dir.path()).unwrap();
        assert_eq!(store.source_prefs().unwrap(), SourcePrefs::default());
        store.set_source_pinned("b", true).unwrap();
        store.set_source_pinned("a", true).unwrap();
        store.set_source_pinned("b", true).unwrap();
        assert_eq!(store.source_prefs().unwrap().pinned, ["a", "b"], "pin order, no duplicates");
        store.set_source_pinned("a", false).unwrap();
        store.source_used("a").unwrap();
        let p = store.source_prefs().unwrap();
        assert_eq!((p.pinned, p.last_used.contains_key("a")), (vec!["b".to_owned()], true));
    }

    #[test]
    fn search_recents_newest_first_no_repeats() {
        let dir = tempfile::tempdir().unwrap();
        let store = Store::open(dir.path()).unwrap();
        for q in ["regressor", "tower", " Regressor ", ""] {
            store.search_remember(q).unwrap();
        }
        assert_eq!(store.search_recents().unwrap(), ["Regressor", "tower"]);
        for i in 0..12 {
            store.search_remember(&i.to_string()).unwrap();
        }
        assert_eq!(store.search_recents().unwrap().len(), 10);
        store.search_forget(Some("11")).unwrap();
        assert_eq!(store.search_recents().unwrap()[0], "10");
        store.search_forget(None).unwrap();
        assert!(store.search_recents().unwrap().is_empty());
    }

    #[test]
    fn reader_settings_just_for_one_novel() {
        let dir = tempfile::tempdir().unwrap();
        let store = Store::open(dir.path()).unwrap();
        let mut p = store.novel_prefs(7).unwrap();
        p.reader = Some(ReaderSettings { theme: "sepia".into(), ..Default::default() });
        store.set_novel_prefs(7, &p).unwrap();
        // The novel keeps its look; behaviour saved from it goes to every novel.
        let saved = ReaderSettings { theme: "night".into(), volume_keys: true, ..Default::default() };
        store.set_book_reader_settings(7, saved).unwrap();
        assert_eq!(store.book_reader_settings(7).unwrap().theme, "night");
        assert_eq!(store.reader_settings().unwrap().theme, "paper");
        assert!(store.reader_settings().unwrap().volume_keys);
        assert!(store.book_reader_settings(8).unwrap().volume_keys);
        // Others follow the app setting.
        store.set_book_reader_settings(8, ReaderSettings { theme: "focus".into(), ..Default::default() }).unwrap();
        assert_eq!(store.reader_settings().unwrap().theme, "focus");
        assert_eq!(store.book_reader_settings(7).unwrap().theme, "night");
    }

    #[test]
    fn reader_spacing_saves_numbers_and_reads_the_old_words() {
        let dir = tempfile::tempdir().unwrap();
        let store = Store::open(dir.path()).unwrap();
        let d = ReaderSettings::default();
        assert_eq!(
            (d.line_spacing, d.margins, d.paragraph_spacing, d.word_spacing, d.letter_spacing),
            (1.6, 24.0, 16.0, 0.0, 0.0)
        );
        // Saved by an older version.
        let old: ReaderSettings = serde_json::from_str(
            r#"{"theme":"sepia","line_spacing":"Loose","margins":"Narrow","paragraph_spacing":"Tight","word_spacing":"Loose","letter_spacing":"Normal"}"#,
        )
        .unwrap();
        assert_eq!(old.theme, "sepia");
        assert_eq!(
            (old.line_spacing, old.margins, old.paragraph_spacing, old.word_spacing, old.letter_spacing),
            (1.85, 16.0, 8.0, 16.0, 0.0)
        );
        // Kept inside what the sliders offer.
        let far = ReaderSettings { line_spacing: 9.0, margins: -4.0, letter_spacing: f64::NAN, ..Default::default() };
        let far = store.set_reader_settings(far).unwrap();
        assert_eq!((far.line_spacing, far.margins, far.letter_spacing), (2.2, 8.0, 0.0));
        assert_eq!(store.reader_settings().unwrap(), far);
    }

    #[test]
    fn reader_settings_default_save_and_clamp() {
        let dir = tempfile::tempdir().unwrap();
        let store = Store::open(dir.path()).unwrap();
        assert_eq!(store.reader_settings().unwrap(), ReaderSettings::default());

        let saved = store
            .set_reader_settings(ReaderSettings {
                theme: "night".into(),
                text_scale: 3.33,
                line_spacing: 1.85,
                ..Default::default()
            })
            .unwrap();
        assert_eq!(saved.text_scale, 2.0);
        assert_eq!(store.reader_settings().unwrap(), saved);

        let odd = store
            .set_reader_settings(ReaderSettings { theme: "neon".into(), text_scale: 1.12, ..Default::default() })
            .unwrap();
        assert_eq!((odd.theme.as_str(), odd.text_scale), ("paper", 1.1));
    }

    #[test]
    fn library_settings_default_save_and_sanitize() {
        let dir = tempfile::tempdir().unwrap();
        let store = Store::open(dir.path()).unwrap();
        assert_eq!(store.library_settings().unwrap(), LibrarySettings::default());
        let saved = store
            .set_library_settings(LibrarySettings { layout: "list".into(), sort: "bogus".into(), ..Default::default() })
            .unwrap();
        assert_eq!((saved.layout.as_str(), saved.sort.as_str()), ("list", "last_read"));
        assert_eq!(store.library_settings().unwrap(), saved);
        let shelf = LibrarySettings { layout: "bookshelf".into(), ..Default::default() };
        assert_eq!(store.set_library_settings(shelf).unwrap().layout, "bookshelf");
        // Saved by an older version.
        store.set_group(LIBRARY, &LibrarySettings { layout: "compact".into(), ..Default::default() }).unwrap();
        let old = store.library_settings().unwrap();
        assert_eq!((old.layout.as_str(), old.cover_size.as_str()), ("grid", "small"));
    }
}

/// Read-aloud choices (Figma 3.39–3.41, 7.53).
#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
#[serde(default)]
pub struct ListenSettings {
    pub speed: f64,
    /// 1 = the voice as recorded; applied by the player, so to every voice.
    pub pitch: f64,
    /// Device voice name; empty = the phone's default.
    pub voice: String,
    /// Keep Playing Next Chapters.
    pub keep_playing: bool,
    pub read_titles: bool,
}

impl Default for ListenSettings {
    fn default() -> Self {
        ListenSettings { speed: 1.0, pitch: 1.0, voice: String::new(), keep_playing: true, read_titles: false }
    }
}
