//! Sync across devices (Figma 7.32–7.35, onboarding 0.10–0.12).
//!
//! Each device keeps a register of synced records (`sync_state`) and publishes all of it as its own file in the
//! cloud (`booktale-sync-<device>.json.zst`). A device only ever writes its own file, so two devices can never
//! overwrite each other. Syncing reads every other device's file and merges it in:
//!
//! - Most records (a novel, its reading position, a note, a shelf) are last-writer-wins by `(at, device)`.
//! - Read chapters and bookmarked chapters keep a stamp per chapter, so marking chapter 5 read on the phone and
//!   chapter 90 on the tablet while offline keeps both.
//!
//! Merging is commutative, associative and idempotent: devices end up the same whatever order files are read in
//! and however often. Records are keyed by stable keys (`book_key`, chapter index, shelf name), never row ids.
//! Synced: library, hidden, shelves, reading position, read and bookmarked chapters, highlights and notes,
//! bookmarks, find & replace rules. Not synced: settings, reading statistics, downloaded text, covers, voice-note audio.

use std::collections::{BTreeMap, BTreeSet, HashMap, HashSet};

use rusqlite::{OptionalExtension, Transaction, params};
use serde::{Deserialize, Serialize};
use serde_json::{Value, json};
use sha2::Digest;

use crate::storage::{Error, Result, Store};

/// One record as a device last knew it.
#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)]
pub struct Entry {
    pub v: Value,
    /// Hybrid clock, unix milliseconds: never earlier than the stamp it replaced.
    pub at: i64,
    pub dev: String,
}

pub type Map = BTreeMap<String, Entry>;

/// A device's file in the cloud.
#[derive(Serialize, Deserialize, Default)]
#[serde(default)]
pub struct DeviceFile {
    pub format: u32,
    /// Shown in Choose a Backup (0.12): "Pixel 8".
    pub device: String,
    /// Unix seconds.
    pub at: i64,
    pub novels: u32,
    pub notes: u32,
    pub entries: Map,
}

/// Newer formats are refused rather than half-read.
pub const FORMAT: u32 = 1;

const SEP: char = '\u{1f}';

fn key(parts: &[&str]) -> String {
    parts.join(&SEP.to_string())
}

/// The app's reader settings, one record (only while [SyncPrefs::reader] is on).
const READER: &str = "rset";

fn kind(k: &str) -> &str {
    k.split(SEP).next().unwrap_or("")
}

/// The `book_key` a record belongs to (none for shelves).
fn book_of(k: &str) -> Option<&str> {
    let mut p = k.split(SEP);
    (p.next()? != "shelf").then(|| p.next()).flatten()
}

/// Read and bookmarked chapters: a stamp per chapter index.
fn is_set(k: &str) -> bool {
    matches!(kind(k), "read" | "cbm")
}

/// Chapter index → (stamp, present). Stored as runs `[first, last, at, present]` so chapters changed together
/// take one entry.
type Elems = BTreeMap<i64, (i64, bool)>;

fn decode(v: &Value) -> Elems {
    let mut out = Elems::new();
    for run in v.as_array().into_iter().flatten() {
        let r = run.as_array().map(|a| a.iter().map(|x| x.as_i64().unwrap_or(0)).collect::<Vec<_>>());
        if let Some([a, b, at, p]) = r.as_deref() {
            for i in *a..=(*b).min(a + 100_000) {
                out.insert(i, (*at, *p != 0));
            }
        }
    }
    out
}

fn encode(e: &Elems) -> Value {
    let mut runs: Vec<[i64; 4]> = Vec::new();
    for (&i, &(at, p)) in e {
        match runs.last_mut() {
            Some(r) if r[1] + 1 == i && r[2] == at && (r[3] != 0) == p => r[1] = i,
            _ => runs.push([i, i, at, p as i64]),
        }
    }
    json!(runs)
}

fn present(e: &Elems) -> BTreeSet<i64> {
    e.iter().filter(|(_, (_, p))| *p).map(|(i, _)| *i).collect()
}

/// What the library holds now: key → (value, when it changed if the row knows, ms). Set records hold a plain
/// array of present chapter indices.
pub(crate) type Scan = BTreeMap<String, (Value, Option<i64>)>;

#[derive(Clone, Debug, PartialEq)]
pub(crate) struct Row {
    pub e: Entry,
    /// From another device and not written to the library yet.
    pub pending: bool,
}

/// Fold this device's changes (`scan`) and other devices' files into `state`. Rows changed by another device are
/// marked pending, to be written to the library. Pending rows are skipped by the scan comparison: the library
/// doesn't have them yet, so their absence isn't a local change.
pub(crate) fn merge(state: &mut BTreeMap<String, Row>, scan: Scan, remotes: &[&Map], me: &str, now: i64) {
    for (k, (v, hint)) in scan {
        let old = state.get(&k);
        if old.is_some_and(|r| r.pending) {
            continue;
        }
        let floor = old.map_or(i64::MIN, |r| r.e.at + 1);
        if is_set(&k) {
            let mut cur = old.map(|r| decode(&r.e.v)).unwrap_or_default();
            let want: BTreeSet<i64> = v.as_array().into_iter().flatten().filter_map(Value::as_i64).collect();
            let mut changed = false;
            for i in &want {
                if !cur.get(i).is_some_and(|(_, p)| *p) {
                    let at = now.max(cur.get(i).map_or(i64::MIN, |(a, _)| a + 1));
                    cur.insert(*i, (at, true));
                    changed = true;
                }
            }
            for (i, (at, p)) in cur.iter_mut() {
                if *p && !want.contains(i) {
                    *at = now.max(*at + 1);
                    *p = false;
                    changed = true;
                }
            }
            if changed {
                let at = cur.values().map(|(a, _)| *a).max().unwrap_or(now).max(floor);
                state.insert(k, Row { e: Entry { v: encode(&cur), at, dev: me.into() }, pending: false });
            }
        } else if old.is_none_or(|r| r.e.v != v) {
            let at = hint.unwrap_or(now).max(floor);
            state.insert(k, Row { e: Entry { v, at, dev: me.into() }, pending: false });
        }
    }
    for m in remotes {
        for (k, e) in m.iter() {
            let cur = state.get(k);
            if is_set(k) {
                let mut mine = cur.map(|r| decode(&r.e.v)).unwrap_or_default();
                let before = present(&mine);
                for (i, (at, p)) in decode(&e.v) {
                    // Newer stamp wins; on a tie, present wins.
                    if mine.get(&i).is_none_or(|&(a, q)| (at, p) > (a, q)) {
                        mine.insert(i, (at, p));
                    }
                }
                let v = encode(&mine);
                if cur.is_none_or(|r| r.e.v != v) {
                    let pending = cur.is_some_and(|r| r.pending) || present(&mine) != before;
                    let at = cur.map_or(e.at, |r| r.e.at.max(e.at));
                    let dev = cur.map_or(e.dev.clone(), |r| r.e.dev.clone());
                    state.insert(k.clone(), Row { e: Entry { v, at, dev }, pending });
                }
            } else if cur.is_none_or(|r| (e.at, &e.dev) > (r.e.at, &r.e.dev)) {
                state.insert(k.clone(), Row { e: e.clone(), pending: true });
            }
        }
    }
}

/// What one sync round did, for the status line and Choose a Backup.
#[derive(Debug, Default, PartialEq)]
pub struct Round {
    /// This device's file, zstd JSON, to upload.
    pub file: Vec<u8>,
    pub novels: u32,
    pub notes: u32,
    /// Records written to this library from other devices.
    pub applied: u32,
    /// Whether this device's file differs from last round's: if not, and it's already in the cloud, the upload
    /// is skipped and a quiet sync is just the list request.
    pub changed: bool,
}

pub fn read_file(bytes: &[u8]) -> Result<DeviceFile> {
    let raw = zstd::decode_all(bytes).map_err(|_| Error::Invalid("A sync file in your Drive is damaged.".into()))?;
    let f: DeviceFile = serde_json::from_slice(&raw)?;
    if f.format > FORMAT {
        return Err(Error::Invalid("Another device uses a newer Booktale. Update the app to sync.".into()));
    }
    Ok(f)
}

/// Sync as the Backup & Sync page shows it (7.32, 7.33), and when it runs (Sync Settings).
#[derive(Serialize, Deserialize, Clone, Debug, PartialEq)]
#[serde(default)]
pub struct SyncPrefs {
    /// Background sync every this many minutes, 0 = off (Komikku's list: 30 min … weekly).
    pub every: u32,
    /// Background sync only on Wi-Fi.
    pub wifi: bool,
    /// Also sync on opening the app, coming back to it, leaving it, and closing a novel.
    pub on_start: bool,
    pub on_resume: bool,
    pub on_leave: bool,
    pub on_close: bool,
    /// Also sync reader settings (theme, font, layout). Off by default: a phone and a tablet often want different
    /// sizes. Off means this device neither sends its own nor takes other devices'.
    pub reader: bool,
    /// The service asked to slow down: no sync before this (Unix seconds).
    pub wait_until: i64,
    pub on: bool,
    /// Where: "drive" or "dropbox" ("" = never set up).
    pub provider: String,
    /// Unix seconds of the last good sync, 0 = never.
    pub last: i64,
    /// Why the last sync failed ("" = it didn't): the Couldn't sync banner (7.33).
    pub problem: String,
    /// The last sync failed because Google wants the person to sign in again.
    pub sign_in: bool,
    /// This device's file in the cloud, once made.
    pub file_id: String,
    /// The `version` (Drive) or `rev` (Dropbox) of each other device's file when last read: unchanged files aren't downloaded again.
    pub seen: BTreeMap<String, String>,
}

impl Default for SyncPrefs {
    fn default() -> Self {
        Self {
            every: 720,
            wifi: false,
            on_start: true,
            on_resume: true,
            on_leave: true,
            on_close: true,
            reader: false,
            wait_until: 0,
            on: false,
            provider: String::new(),
            last: 0,
            problem: String::new(),
            sign_in: false,
            file_id: String::new(),
            seen: BTreeMap::new(),
        }
    }
}

impl Store {
    pub fn sync_prefs(&self) -> Result<SyncPrefs> {
        self.group("sync")
    }

    pub fn set_sync_prefs(&self, p: &SyncPrefs) -> Result<()> {
        self.set_group("sync", p)
    }

    /// This install's id, kept beside the database (not in it) so a backup restored on another phone doesn't make
    /// two devices write the same sync file.
    pub fn device_id(&self) -> Result<String> {
        let path = self.root.join("device-id");
        if let Ok(id) = std::fs::read_to_string(&path)
            && id.len() == 16
        {
            return Ok(id);
        }
        let seed = format!("{:?}{}{:?}", std::time::SystemTime::now(), std::process::id(), self.root);
        let id = crate::storage::hex(&sha2::Sha256::digest(seed.as_bytes()))[..16].to_owned();
        std::fs::write(&path, &id)?;
        Ok(id)
    }

    /// One sync round: record local changes, merge `remotes` (other devices' files), write what they changed into
    /// the library, and return this device's file. All in one transaction: a failure changes nothing.
    pub fn sync_round(&self, me: &str, device: &str, remotes: &[DeviceFile]) -> Result<Round> {
        let tx = self.conn.unchecked_transaction()?;
        let mut state = load(&tx)?;
        let before: BTreeMap<String, Entry> = state.iter().map(|(k, r)| (k.clone(), r.e.clone())).collect();
        let ms = crate::storage::now() * 1000;
        // Clock: never behind anything seen, so an edit made here after reading the cloud always wins.
        let seen = state.values().map(|r| r.e.at).chain(remotes.iter().flat_map(|f| f.entries.values().map(|e| e.at)));
        let now = seen.max().map_or(ms, |m| ms.max(m + 1));

        let reader = self.sync_prefs()?.reader;
        if !reader {
            state.remove(READER); // off: not sent, and turning it on later starts from this device's own
        }
        let applied_before = apply_pending(&tx, &mut state)?;
        let scan = scan(&tx, &state, reader, me)?;
        // ponytail: clones the maps only while reader sync is off; fine at a few MB.
        let owned: Vec<Map> = if reader {
            Vec::new()
        } else {
            remotes.iter().map(|f| f.entries.iter().filter(|(k, _)| *k != READER).map(|(k, e)| (k.clone(), e.clone())).collect()).collect()
        };
        let maps: Vec<&Map> = if reader { remotes.iter().map(|f| &f.entries).collect() } else { owned.iter().collect() };
        merge(&mut state, scan, &maps, me, now);
        let applied = applied_before + apply_pending(&tx, &mut state)?;
        save(&tx, &state)?;
        tx.commit()?;
        let changed = state.len() != before.len() || state.iter().any(|(k, r)| before.get(k) != Some(&r.e));

        let novels = state
            .iter()
            .filter(|(k, r)| kind(k) == "book" && !r.pending && r.e.v["lib"] == true)
            .count() as u32;
        let notes = state.iter().filter(|(k, r)| kind(k) == "mark" && r.e.v["del"] != true).count() as u32;
        let file = DeviceFile {
            format: FORMAT,
            device: device.into(),
            at: ms / 1000,
            novels,
            notes,
            entries: state.into_iter().map(|(k, r)| (k, r.e)).collect(),
        };
        let file = zstd::encode_all(&serde_json::to_vec(&file)?[..], 9)?;
        Ok(Round { file, novels, notes, applied, changed })
    }

}

fn load(tx: &Transaction) -> Result<BTreeMap<String, Row>> {
    let mut st = tx.prepare("SELECT key, value, at, dev, pending FROM sync_state")?;
    let rows = st.query_map([], |r| {
        Ok((r.get::<_, String>(0)?, r.get::<_, String>(1)?, r.get(2)?, r.get(3)?, r.get(4)?))
    })?;
    let mut out = BTreeMap::new();
    for row in rows {
        let (k, v, at, dev, pending) = row?;
        out.insert(k, Row { e: Entry { v: serde_json::from_str(&v)?, at, dev }, pending });
    }
    Ok(out)
}

fn save(tx: &Transaction, state: &BTreeMap<String, Row>) -> Result<()> {
    // ponytail: rewrites every row each round; diff against `load` if sync of huge libraries gets slow.
    tx.execute("DELETE FROM sync_state", [])?;
    let mut st = tx.prepare("INSERT INTO sync_state(key, value, at, dev, pending) VALUES (?1, ?2, ?3, ?4, ?5)")?;
    for (k, r) in state {
        st.execute(params![k, r.e.v.to_string(), r.e.at, r.e.dev, r.pending])?;
    }
    Ok(())
}

/// Books that take part: in the library, or already known to sync (so taking one out is synced too).
fn scope(tx: &Transaction, state: &BTreeMap<String, Row>) -> Result<HashMap<String, i64>> {
    let known: HashSet<&str> = state.keys().filter_map(|k| book_of(k)).collect();
    let mut st = tx.prepare("SELECT book_key, id, in_library FROM books WHERE deleted_at IS NULL")?;
    let rows = st.query_map([], |r| Ok((r.get::<_, String>(0)?, r.get::<_, i64>(1)?, r.get::<_, bool>(2)?)))?;
    let mut out = HashMap::new();
    for row in rows {
        let (k, id, lib) = row?;
        if lib || known.contains(k.as_str()) {
            out.insert(k, id);
        }
    }
    Ok(out)
}

fn scan(tx: &Transaction, state: &BTreeMap<String, Row>, reader: bool, me: &str) -> Result<Scan> {
    let books = scope(tx, state)?;
    let mut out = Scan::new();
    if reader
        && let Some((v, at)) = tx
            .query_row("SELECT value, updated_at FROM settings WHERE key = 'reader'", [], |r| {
                Ok((r.get::<_, String>(0)?, r.get::<_, i64>(1)?))
            })
            .optional()?
        && let Ok(v) = serde_json::from_str::<Value>(&v)
    {
        out.insert(READER.into(), (v, Some(at * 1000)));
    }
    {
        let mut st = tx.prepare(
            // A local book shares its originals (from `local_meta`), never the details fetched or edited here.
            "SELECT book_key, source_id, remote_id, coalesce(lm.title, books.title),
                    CASE WHEN lm.book_id IS NULL THEN books.author ELSE lm.author END,
                    CASE WHEN lm.book_id IS NULL THEN books.synopsis ELSE lm.synopsis END,
                    cover_url, in_library, hidden_at, CASE WHEN lm.book_id IS NULL THEN edited ELSE 0 END,
                    recent_hidden_at, history_cleared_at, max(updated_at, coalesce(recent_hidden_at, 0),
                    coalesce(history_cleared_at, 0))
             FROM books LEFT JOIN local_meta lm ON lm.book_id = books.id WHERE deleted_at IS NULL",
        )?;
        let mut rows = st.query([])?;
        while let Some(r) = rows.next()? {
            let k: String = r.get(0)?;
            if !books.contains_key(&k) {
                continue;
            }
            let v = json!({
                "src": r.get::<_, Option<String>>(1)?, "url": r.get::<_, Option<String>>(2)?,
                "title": r.get::<_, String>(3)?, "author": r.get::<_, Option<String>>(4)?,
                "synopsis": r.get::<_, Option<String>>(5)?, "cover": r.get::<_, Option<String>>(6)?,
                "lib": r.get::<_, bool>(7)?, "hidden": r.get::<_, Option<i64>>(8)?, "edited": r.get::<_, bool>(9)?,
                "rh": r.get::<_, Option<i64>>(10)?, "hc": r.get::<_, Option<i64>>(11)?,
            });
            // When the row last changed: a library that turns sync on for the first time doesn't beat newer
            // changes from other devices just by being synced later.
            out.insert(key(&["book", &k]), (v, Some(r.get::<_, i64>(12)? * 1000)));
            out.insert(key(&["read", &k]), (json!([]), None));
            out.insert(key(&["cbm", &k]), (json!([]), None));
        }
    }
    {
        let mut st = tx.prepare(
            "SELECT b.book_key, c.chapter_index, c.is_read, c.bookmarked FROM chapters c JOIN books b ON b.id = c.book_id
             WHERE c.is_read = 1 OR c.bookmarked = 1",
        )?;
        let mut rows = st.query([])?;
        while let Some(r) = rows.next()? {
            let k: String = r.get(0)?;
            let i: i64 = r.get(1)?;
            for (on, kind) in [(r.get::<_, bool>(2)?, "read"), (r.get::<_, bool>(3)?, "cbm")] {
                if let Some((Value::Array(a), _)) = on.then(|| out.get_mut(&key(&[kind, &k]))).flatten() {
                    a.push(json!(i));
                }
            }
        }
    }
    {
        let mut st = tx.prepare(
            "SELECT b.book_key, c.chapter_index, p.paragraph_index, p.char_offset, p.fraction, p.furthest_chapter_index,
                    p.updated_at, b.last_read_at
             FROM reading_progress p JOIN books b ON b.id = p.book_id JOIN chapters c ON c.id = p.chapter_id",
        )?;
        let mut rows = st.query([])?;
        while let Some(r) = rows.next()? {
            let k: String = r.get(0)?;
            if books.contains_key(&k) {
                let v = json!({
                    "ch": r.get::<_, i64>(1)?, "para": r.get::<_, i64>(2)?, "off": r.get::<_, i64>(3)?,
                    "frac": r.get::<_, f64>(4)?, "far": r.get::<_, i64>(5)?, "last": r.get::<_, Option<i64>>(7)?,
                });
                out.insert(key(&["prog", &k]), (v, Some(r.get::<_, i64>(6)? * 1000)));
            }
        }
    }
    {
        let mut st = tx.prepare(
            "SELECT b.book_key, c.chapter_index, m.paragraph_index, m.start_offset, m.created_at, m.end_offset, m.colour,
                    m.note, m.selected_text, m.media, m.deleted_at IS NOT NULL, m.updated_at
             FROM marks m JOIN books b ON b.id = m.book_id JOIN chapters c ON c.id = m.chapter_id",
        )?;
        let mut rows = st.query([])?;
        while let Some(r) = rows.next()? {
            let k: String = r.get(0)?;
            if books.contains_key(&k) {
                let id = [r.get::<_, i64>(1)?, r.get(2)?, r.get(3)?, r.get(4)?].map(|n| n.to_string());
                let v = json!({
                    "end": r.get::<_, i64>(5)?, "colour": r.get::<_, i64>(6)?, "note": r.get::<_, String>(7)?,
                    "text": r.get::<_, String>(8)?, "media": r.get::<_, String>(9)?, "del": r.get::<_, bool>(10)?,
                });
                out.insert(key(&["mark", &k, &id[0], &id[1], &id[2], &id[3]]), (v, Some(r.get::<_, i64>(11)? * 1000)));
            }
        }
    }
    {
        let mut st = tx.prepare(
            "SELECT b.book_key, c.chapter_index, m.paragraph_index, m.created_at, m.start_offset, m.selected_text,
                    m.deleted_at IS NOT NULL, m.updated_at
             FROM bookmarks m JOIN books b ON b.id = m.book_id JOIN chapters c ON c.id = m.chapter_id",
        )?;
        let mut rows = st.query([])?;
        while let Some(r) = rows.next()? {
            let k: String = r.get(0)?;
            if books.contains_key(&k) {
                let id = [r.get::<_, i64>(1)?, r.get(2)?, r.get(3)?].map(|n| n.to_string());
                let v = json!({ "start": r.get::<_, i64>(4)?, "text": r.get::<_, String>(5)?, "del": r.get::<_, bool>(6)? });
                out.insert(key(&["bmk", &k, &id[0], &id[1], &id[2]]), (v, Some(r.get::<_, i64>(7)? * 1000)));
            }
        }
    }
    {
        // Find & replace: a novel's whole list, newest edit wins; a cleared list stays as [].
        let mut st = tx.prepare(
            "SELECT b.book_key, s.value, s.updated_at FROM settings s JOIN books b ON s.key = 'rules.' || b.id",
        )?;
        let mut rows = st.query([])?;
        while let Some(r) = rows.next()? {
            let k: String = r.get(0)?;
            if books.contains_key(&k)
                && let Ok(v) = serde_json::from_str::<Value>(&r.get::<_, String>(1)?)
            {
                out.insert(key(&["rules", &k]), (v, Some(r.get::<_, i64>(2)? * 1000)));
            }
        }
    }
    {
        // Statistics (7.3). Reading time adds up across devices, so each device sends only what it recorded, under
        // its own id (`time␟book␟device␟day` → {hour: seconds}), and stats sum every device's rows.
        let mut st = tx.prepare(
            "SELECT b.book_key, t.day, t.hour, t.seconds FROM reading_time t JOIN books b ON b.id = t.book_id WHERE t.src = ''",
        )?;
        let mut rows = st.query([])?;
        while let Some(r) = rows.next()? {
            let (k, day): (String, String) = (r.get(0)?, r.get(1)?);
            if books.contains_key(&k) {
                out.entry(key(&["time", &k, me, &day])).or_insert((json!({}), None)).0[r.get::<_, i64>(2)?.to_string()] =
                    json!(r.get::<_, i64>(3)?);
            }
        }
        // Chapters read to the end, with the day: a grow-only set (apply only adds, keeping the earlier day), so
        // devices that each read different chapters end up with all of them after a round or two.
        let mut st = tx.prepare(
            "SELECT b.book_key, c.chapter_index, r.day FROM chapter_reads r JOIN chapters c ON c.id = r.chapter_id
             JOIN books b ON b.id = r.book_id",
        )?;
        let mut rows = st.query([])?;
        while let Some(r) = rows.next()? {
            let k: String = r.get(0)?;
            if books.contains_key(&k) {
                out.entry(key(&["cday", &k])).or_insert((json!({}), None)).0[r.get::<_, i64>(1)?.to_string()] =
                    json!(r.get::<_, String>(2)?);
            }
        }
    }
    {
        // Live shelves last, so a live shelf wins over a deleted one with the same name.
        let mut st = tx.prepare(
            "SELECT name, sort_order, deleted_at IS NOT NULL, updated_at FROM shelves ORDER BY deleted_at IS NULL, id",
        )?;
        let mut rows = st.query([])?;
        while let Some(r) = rows.next()? {
            let name: String = r.get(0)?;
            let v = json!({ "name": name, "order": r.get::<_, i64>(1)?, "del": r.get::<_, bool>(2)? });
            out.insert(key(&["shelf", &name.to_lowercase()]), (v, Some(r.get::<_, i64>(3)? * 1000)));
        }
    }
    {
        let mut st = tx.prepare(
            "SELECT b.book_key, lower(s.name) FROM book_shelves bs JOIN books b ON b.id = bs.book_id
             JOIN shelves s ON s.id = bs.shelf_id WHERE s.deleted_at IS NULL",
        )?;
        let mut rows = st.query([])?;
        while let Some(r) = rows.next()? {
            let (k, s): (String, String) = (r.get(0)?, r.get(1)?);
            if books.contains_key(&k) {
                out.insert(key(&["on", &k, &s]), (json!(true), None));
            }
        }
        // A membership sync knows that's gone now is a removal.
        for k in state.keys().filter(|k| kind(k) == "on") {
            if book_of(k).is_some_and(|b| books.contains_key(b)) && !out.contains_key(k) {
                out.insert(k.clone(), (json!(false), None));
            }
        }
    }
    Ok(out)
}

/// Write pending rows into the library, shelves before memberships. A row whose novel isn't here stays pending.
fn apply_pending(tx: &Transaction, state: &mut BTreeMap<String, Row>) -> Result<u32> {
    const ORDER: [&str; 12] = ["book", "shelf", "on", "read", "cbm", "prog", "mark", "bmk", "rules", "time", "cday", READER];
    let mut n = 0;
    for kind_ in ORDER {
        let keys: Vec<String> = state.iter().filter(|(k, r)| r.pending && kind(k) == kind_).map(|(k, _)| k.clone()).collect();
        for k in keys {
            let r = state.get_mut(&k).unwrap();
            if apply(tx, &k, &r.e)? {
                r.pending = false;
                n += 1;
            }
        }
    }
    Ok(n)
}

fn book_id(tx: &Transaction, book: &str) -> Result<Option<(i64, bool)>> {
    Ok(tx
        .query_row("SELECT id, source_id IS NOT NULL FROM books WHERE book_key = ?1", [book], |r| Ok((r.get(0)?, r.get(1)?)))
        .optional()?)
}

/// The chapter at `index`. An online novel whose chapter list hasn't been fetched here yet gets a placeholder,
/// which the next fetch of its list fills in (matched by position).
fn chapter_id(tx: &Transaction, book: (i64, bool), index: i64) -> Result<Option<i64>> {
    let (id, online) = book;
    if online {
        tx.execute(
            "INSERT OR IGNORE INTO chapters(book_id, chapter_index, title) VALUES (?1, ?2, 'Chapter ' || (?2 + 1))",
            params![id, index],
        )?;
        tx.execute("UPDATE books SET total_chapters = max(total_chapters, ?2 + 1) WHERE id = ?1", params![id, index])?;
    }
    Ok(tx
        .query_row("SELECT id FROM chapters WHERE book_id = ?1 AND chapter_index = ?2", params![id, index], |r| r.get(0))
        .optional()?)
}

fn apply(tx: &Transaction, k: &str, e: &Entry) -> Result<bool> {
    let parts: Vec<&str> = k.split(SEP).collect();
    let v = &e.v;
    let secs = e.at / 1000;
    let num = |i: usize| parts.get(i).and_then(|s| s.parse::<i64>().ok()).unwrap_or(0);
    let s = |f: &str| v[f].as_str().map(str::to_owned);
    let i = |f: &str| v[f].as_i64();
    if parts[0] == READER {
        // Stored as it came (the reader sanitises on load), so the next scan sees no change and nothing bounces.
        tx.execute(
            "INSERT INTO settings(key, value, updated_at) VALUES('reader', ?1, ?2)
             ON CONFLICT(key) DO UPDATE SET value = excluded.value, updated_at = excluded.updated_at",
            params![v.to_string(), secs],
        )?;
        return Ok(true);
    }
    if parts[0] == "shelf" {
        let name = s("name").unwrap_or_else(|| parts[1].to_owned());
        let live: Option<i64> = tx
            .query_row("SELECT id FROM shelves WHERE deleted_at IS NULL AND lower(name) = ?1", [parts[1]], |r| r.get(0))
            .optional()?;
        match (live, v["del"] == true) {
            (Some(id), true) => {
                tx.execute("DELETE FROM book_shelves WHERE shelf_id = ?1", [id])?;
                tx.execute("UPDATE shelves SET deleted_at = ?2, updated_at = ?2 WHERE id = ?1", params![id, secs])?;
            }
            (Some(id), false) => {
                tx.execute(
                    "UPDATE shelves SET name = ?2, sort_order = ?3, updated_at = ?4 WHERE id = ?1",
                    params![id, name, i("order"), secs],
                )?;
            }
            (None, false) => {
                tx.execute(
                    "INSERT INTO shelves(name, sort_order, created_at, updated_at) VALUES (?1, ?2, ?3, ?3)",
                    params![name, i("order"), secs],
                )?;
            }
            (None, true) => {}
        }
        return Ok(true);
    }
    let Some(book) = book_id(tx, parts[1])? else {
        // A novel from a source can be added here; a file from another device can't.
        if parts[0] == "book" && v["src"].is_string() && v["url"].is_string() {
            tx.execute(
                "INSERT INTO books(book_key, source_id, remote_id, title, author, synopsis, cover_url, in_library,
                                   hidden_at, edited, recent_hidden_at, history_cleared_at, added_at, updated_at)
                 VALUES (?1, ?2, ?3, ?4, ?5, ?6, ?7, ?8, ?9, ?10, ?11, ?12, ?13, ?13)",
                params![parts[1], s("src"), s("url"), s("title").unwrap_or_default(), s("author"), s("synopsis"),
                        s("cover"), v["lib"] == true, i("hidden"), v["edited"] == true, i("rh"), i("hc"), secs],
            )?;
            return Ok(true);
        }
        return Ok(false);
    };
    let id = book.0;
    match parts[0] {
        "book" if tx.query_row("SELECT EXISTS(SELECT 1 FROM local_meta WHERE book_id = ?1)", [id], |r| r.get(0))? => {
            tx.execute(
                "UPDATE books SET cover_url = ?2, in_library = ?3, hidden_at = ?4, recent_hidden_at = ?5,
                                  history_cleared_at = ?6 WHERE id = ?1",
                params![id, s("cover"), v["lib"] == true, i("hidden"), i("rh"), i("hc")],
            )?;
        }
        "book" => {
            tx.execute(
                "UPDATE books SET title = ?2, author = ?3, synopsis = ?4, cover_url = ?5, in_library = ?6, hidden_at = ?7,
                                  edited = ?8, recent_hidden_at = ?9, history_cleared_at = ?10 WHERE id = ?1",
                params![id, s("title").unwrap_or_default(), s("author"), s("synopsis"), s("cover"), v["lib"] == true,
                        i("hidden"), v["edited"] == true, i("rh"), i("hc")],
            )?;
        }
        "on" => {
            let shelf: Option<i64> = tx
                .query_row("SELECT id FROM shelves WHERE deleted_at IS NULL AND lower(name) = ?1", [parts[2]], |r| r.get(0))
                .optional()?;
            match (shelf, *v == true) {
                (Some(s), true) => {
                    tx.execute(
                        "INSERT OR IGNORE INTO book_shelves(book_id, shelf_id, added_at) VALUES (?1, ?2, ?3)",
                        params![id, s, secs],
                    )?;
                }
                (Some(s), false) => {
                    tx.execute("DELETE FROM book_shelves WHERE book_id = ?1 AND shelf_id = ?2", params![id, s])?;
                }
                (None, true) => return Ok(false),
                (None, false) => {}
            }
        }
        "read" | "cbm" => {
            let on: Vec<i64> = present(&decode(v)).into_iter().collect();
            if book.1 {
                for i in &on {
                    chapter_id(tx, book, *i)?;
                }
            }
            let list = serde_json::to_string(&on)?;
            if parts[0] == "read" {
                tx.execute(
                    "UPDATE chapters SET is_read = (chapter_index IN (SELECT value FROM json_each(?2))),
                         read_at = CASE WHEN chapter_index IN (SELECT value FROM json_each(?2)) THEN coalesce(read_at, ?3) END
                     WHERE book_id = ?1 AND is_read != (chapter_index IN (SELECT value FROM json_each(?2)))",
                    params![id, list, secs],
                )?;
            } else {
                tx.execute(
                    "UPDATE chapters SET bookmarked = (chapter_index IN (SELECT value FROM json_each(?2)))
                     WHERE book_id = ?1 AND bookmarked != (chapter_index IN (SELECT value FROM json_each(?2)))",
                    params![id, list],
                )?;
            }
        }
        "prog" => {
            let Some(ch) = chapter_id(tx, book, i("ch").unwrap_or(0))? else { return Ok(false) };
            tx.execute(
                "INSERT INTO reading_progress(book_id, chapter_id, furthest_chapter_index, paragraph_index, char_offset,
                                              fraction, updated_at)
                 VALUES (?1, ?2, ?3, ?4, ?5, ?6, ?7)
                 ON CONFLICT(book_id) DO UPDATE SET chapter_id = excluded.chapter_id,
                     furthest_chapter_index = excluded.furthest_chapter_index, paragraph_index = excluded.paragraph_index,
                     char_offset = excluded.char_offset, fraction = excluded.fraction, updated_at = excluded.updated_at",
                params![id, ch, i("far"), i("para"), i("off"), v["frac"].as_f64(), secs],
            )?;
            tx.execute("UPDATE books SET last_read_at = ?2 WHERE id = ?1", params![id, i("last")])?;
        }
        "mark" => {
            let Some(ch) = chapter_id(tx, book, num(2))? else { return Ok(false) };
            let del = (v["del"] == true).then_some(secs);
            let found: Option<i64> = tx
                .query_row(
                    "SELECT id FROM marks WHERE book_id = ?1 AND chapter_id = ?2 AND paragraph_index = ?3
                     AND start_offset = ?4 AND created_at = ?5",
                    params![id, ch, num(3), num(4), num(5)],
                    |r| r.get(0),
                )
                .optional()?;
            if let Some(m) = found {
                tx.execute(
                    "UPDATE marks SET end_offset = ?2, colour = ?3, note = ?4, selected_text = ?5, media = ?6,
                                      deleted_at = ?7, updated_at = ?8 WHERE id = ?1",
                    params![m, i("end"), i("colour"), s("note").unwrap_or_default(), s("text").unwrap_or_default(),
                            s("media").unwrap_or_default(), del, secs],
                )?;
            } else {
                tx.execute(
                    "INSERT INTO marks(book_id, chapter_id, paragraph_index, start_offset, end_offset, colour, note,
                                       selected_text, media, created_at, updated_at, deleted_at)
                     VALUES (?1, ?2, ?3, ?4, ?5, ?6, ?7, ?8, ?9, ?10, ?11, ?12)",
                    params![id, ch, num(3), num(4), i("end"), i("colour"), s("note").unwrap_or_default(),
                            s("text").unwrap_or_default(), s("media").unwrap_or_default(), num(5), secs, del],
                )?;
            }
        }
        "bmk" => {
            let Some(ch) = chapter_id(tx, book, num(2))? else { return Ok(false) };
            let del = (v["del"] == true).then_some(secs);
            let found: Option<i64> = tx
                .query_row(
                    "SELECT id FROM bookmarks WHERE book_id = ?1 AND chapter_id = ?2 AND paragraph_index = ?3 AND created_at = ?4",
                    params![id, ch, num(3), num(4)],
                    |r| r.get(0),
                )
                .optional()?;
            if let Some(m) = found {
                tx.execute(
                    "UPDATE bookmarks SET start_offset = ?2, selected_text = ?3, deleted_at = ?4, updated_at = ?5 WHERE id = ?1",
                    params![m, i("start"), s("text").unwrap_or_default(), del, secs],
                )?;
            } else {
                tx.execute(
                    "INSERT INTO bookmarks(book_id, chapter_id, paragraph_index, start_offset, selected_text, created_at,
                                           updated_at, deleted_at) VALUES (?1, ?2, ?3, ?4, ?5, ?6, ?7, ?8)",
                    params![id, ch, num(3), i("start"), s("text").unwrap_or_default(), num(4), secs, del],
                )?;
            }
        }
        "rules" => {
            tx.execute(
                "INSERT INTO settings(key, value, updated_at) VALUES('rules.' || ?1, ?2, ?3)
                 ON CONFLICT(key) DO UPDATE SET value = excluded.value, updated_at = excluded.updated_at",
                params![id, v.to_string(), secs],
            )?;
        }
        "time" => {
            for (hour, s) in v.as_object().into_iter().flatten() {
                tx.execute(
                    "INSERT INTO reading_time(src, day, hour, book_id, seconds) VALUES (?1, ?2, ?3, ?4, ?5)
                     ON CONFLICT(src, day, hour, book_id) DO UPDATE SET seconds = excluded.seconds",
                    params![parts.get(2), parts.get(3), hour.parse::<i64>().unwrap_or(0), id, s.as_i64()],
                )?;
            }
        }
        "cday" => {
            for (i, day) in v.as_object().into_iter().flatten() {
                if let Some(ch) = chapter_id(tx, book, i.parse().unwrap_or(-1))? {
                    tx.execute(
                        "INSERT INTO chapter_reads(chapter_id, book_id, day) VALUES (?1, ?2, ?3)
                         ON CONFLICT(chapter_id) DO UPDATE SET day = min(day, excluded.day)",
                        params![ch, id, day.as_str()],
                    )?;
                }
            }
        }
        _ => {}
    }
    Ok(true)
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::remote::RemoteNovel;

    fn novel(url: &str, chapters: usize) -> RemoteNovel {
        RemoteNovel {
            source_id: "rr".into(),
            url: url.into(),
            title: format!("Novel {url}"),
            author: None,
            synopsis: None,
            cover_url: None,
            chapters: (0..chapters).map(|i| (format!("Ch {i}"), format!("{url}/{i}"))).collect(),
        }
    }

    fn device() -> (tempfile::TempDir, Store) {
        let dir = tempfile::tempdir().unwrap();
        let s = Store::open(dir.path()).unwrap();
        (dir, s)
    }

    /// Run `rounds` of sync between the stores, each reading every other store's last file, in the given order.
    fn sync(stores: &[(&str, &Store)], files: &mut HashMap<String, Vec<u8>>) {
        for (me, s) in stores {
            let others: Vec<DeviceFile> =
                files.iter().filter(|(d, _)| d != me).map(|(_, b)| read_file(b).unwrap()).collect();
            let r = s.sync_round(me, me, &others).unwrap();
            files.insert((*me).into(), r.file);
        }
    }

    #[test]
    fn local_book_details_stay_on_device() {
        const T: &[u8] = b"Chapter 1\n\nHello.\n";
        let ((_d1, mut a), (_d2, mut b)) = (device(), device());
        let (ia, ib) = (a.import_bytes("x.txt", T).unwrap(), b.import_bytes("x.txt", T).unwrap());
        let mut files = HashMap::new();
        sync(&[("a", &a), ("b", &b)], &mut files);
        a.apply_local_meta(
            ia,
            &crate::local_meta::LocalMetaApply {
                title: Some("Fetched".into()), author: None, synopsis: None, tags: None, cover: None,
                provider: "p".into(), provider_id: "1".into(),
            },
        )
        .unwrap();
        for _ in 0..2 {
            sync(&[("a", &a), ("b", &b)], &mut files);
        }
        let title = |s: &Store, id| s.book(id).unwrap().unwrap().title;
        assert_eq!((title(&a, ia), title(&b, ib)), ("Fetched".into(), "x".into()));
        b.edit_book(ib, "B's own", None, None, &[]).unwrap();
        for _ in 0..2 {
            sync(&[("b", &b), ("a", &a)], &mut files);
        }
        assert_eq!((title(&a, ia), title(&b, ib)), ("Fetched".into(), "B's own".into()));
        a.remove_books(&[ia]).unwrap();
        for _ in 0..2 {
            sync(&[("a", &a), ("b", &b)], &mut files);
        }
        let lib: bool = b.conn.query_row("SELECT in_library FROM books WHERE id = ?1", [ib], |r| r.get(0)).unwrap();
        assert!(!lib);
    }

    fn read_set(s: &Store, id: i64) -> Vec<i64> {
        s.chapters(id).unwrap().into_iter().filter(|c| c.is_read).map(|c| c.chapter_index as i64).collect()
    }

    #[test]
    fn runs_round_trip() {
        let mut e = Elems::new();
        for i in 0..50 {
            e.insert(i, (7, true));
        }
        e.insert(60, (9, false));
        let v = encode(&e);
        assert_eq!(v, json!([[0, 49, 7, 1], [60, 60, 9, 0]]));
        assert_eq!(decode(&v), e);
    }

    #[test]
    fn merge_is_order_independent() {
        let mk = |dev: &str, at: i64, v: Value| Entry { v, at, dev: dev.into() };
        let a: Map = [("prog\u{1f}x".into(), mk("a", 5, json!(1))), ("read\u{1f}x".into(), mk("a", 5, json!([[0, 3, 5, 1]])))].into();
        let b: Map = [("prog\u{1f}x".into(), mk("b", 9, json!(2))), ("read\u{1f}x".into(), mk("b", 6, json!([[2, 8, 6, 1]])))].into();
        let c: Map = [("read\u{1f}x".into(), mk("c", 8, json!([[3, 3, 8, 0]])))].into();
        let run = |order: &[&Map]| {
            let mut st = BTreeMap::new();
            merge(&mut st, Scan::new(), order, "z", 100);
            st.into_iter().map(|(k, r)| (k, present(&decode(&r.e.v)), r.e.v)).collect::<Vec<_>>()
        };
        let one = run(&[&a, &b, &c]);
        assert_eq!(one, run(&[&c, &b, &a]));
        assert_eq!(one, run(&[&b, &c, &a, &b]));
        // Chapters 0..=8 read, except 3 unread later on device c.
        assert_eq!(one[1].1, [0, 1, 2, 4, 5, 6, 7, 8].into());
        assert_eq!(one[0].2, json!(2)); // newer position wins
    }

    #[test]
    fn two_devices_offline_keep_both_reads_and_converge() {
        let ((_d1, a), (_d2, b)) = (device(), device());
        let mut files = HashMap::new();
        let ia = a.save_remote(&novel("u1", 100)).unwrap();
        a.restore_books(&[ia]).unwrap();
        sync(&[("a", &a), ("b", &b)], &mut files);
        // b got the novel (placeholder chapters come later with its list).
        let ib = b.books(crate::library::Visibility::ExcludeHidden, None).unwrap()[0].id;
        b.save_remote(&novel("u1", 100)).unwrap();

        // Offline on both: a reads 0..5, b reads 90..92 and unreads nothing.
        let ca: Vec<i64> = a.chapters(ia).unwrap().iter().take(5).map(|c| c.id).collect();
        a.set_chapters_read(&ca, true).unwrap();
        let cb: Vec<i64> = b.chapters(ib).unwrap()[90..92].iter().map(|c| c.id).collect();
        b.set_chapters_read(&cb, true).unwrap();
        b.save_progress(ib, cb[1], 4, 10, 0.5).unwrap();

        sync(&[("a", &a), ("b", &b)], &mut files);
        sync(&[("a", &a), ("b", &b)], &mut files);
        let want = vec![0, 1, 2, 3, 4, 90, 91];
        assert_eq!(read_set(&a, ia), want);
        assert_eq!(read_set(&b, ib), want);
        let p = a.progress(ia).unwrap().unwrap();
        assert_eq!((p.paragraph_index, p.char_offset), (4, 10));

        // A third round changes nothing on either side (no churn).
        let before = files.clone();
        sync(&[("a", &a), ("b", &b)], &mut files);
        for d in ["a", "b"] {
            assert_eq!(read_file(&before[d]).unwrap().entries, read_file(&files[d]).unwrap().entries);
        }
    }

    #[test]
    fn removal_shelves_and_notes_travel() {
        let ((_d1, a), (_d2, b)) = (device(), device());
        let mut files = HashMap::new();
        let ia = a.save_remote(&novel("u1", 10)).unwrap();
        a.restore_books(&[ia]).unwrap();
        let shelf = a.create_shelf("Fantasy").unwrap();
        a.set_book_shelves(ia, &[shelf]).unwrap();
        let ch = a.chapters(ia).unwrap()[2].id;
        let m = a.add_mark(ia, ch, 3, 1, 9, 2, "nice", "text", "").unwrap();
        sync(&[("a", &a), ("b", &b)], &mut files);

        let ib = b.books(crate::library::Visibility::ExcludeHidden, None).unwrap()[0].id;
        assert_eq!(b.shelves().unwrap()[0].name, "Fantasy");
        assert_eq!(b.book_shelf_ids(ib).unwrap().len(), 1);
        assert_eq!(b.marks(ib).unwrap()[0].note, "nice");

        // Delete the note and take the novel off the shelf on b; remove it from the library on a.
        b.delete_mark(b.marks(ib).unwrap()[0].id).unwrap();
        b.set_book_shelves(ib, &[]).unwrap();
        a.remove_books(&[ia]).unwrap();
        sync(&[("b", &b), ("a", &a), ("b", &b)], &mut files);
        assert!(a.marks(ia).unwrap().iter().all(|x| x.id != m));
        assert!(a.book_shelf_ids(ia).unwrap().is_empty());
        assert!(b.books(crate::library::Visibility::ExcludeHidden, None).unwrap().is_empty());
    }

    #[test]
    fn reader_settings_only_while_on_newest_wins() {
        let ((_d1, a), (_d2, b)) = (device(), device());
        let mut files = HashMap::new();
        let look = |s: &Store, theme: &str, at: i64| {
            let mut r = s.reader_settings().unwrap();
            r.theme = theme.into();
            s.set_reader_settings(r).unwrap();
            s.conn.execute("UPDATE settings SET updated_at = ?1 WHERE key = 'reader'", [at]).unwrap();
        };
        look(&a, "sepia", 100);
        look(&b, "night", 200);
        // Off (the default): each keeps its own.
        sync(&[("a", &a), ("b", &b), ("a", &a)], &mut files);
        assert_eq!((a.reader_settings().unwrap().theme, b.reader_settings().unwrap().theme), ("sepia".into(), "night".into()));

        // On for both: the newest change wins everywhere, whoever syncs first.
        for s in [&a, &b] {
            let mut p = s.sync_prefs().unwrap();
            p.reader = true;
            s.set_sync_prefs(&p).unwrap();
        }
        sync(&[("a", &a), ("b", &b), ("a", &a)], &mut files);
        assert_eq!((a.reader_settings().unwrap().theme, b.reader_settings().unwrap().theme), ("night".into(), "night".into()));
        look(&a, "quiet", 300);
        sync(&[("a", &a), ("b", &b)], &mut files);
        assert_eq!(b.reader_settings().unwrap().theme, "quiet");

        // Off on b again: a's later change stays on a.
        let mut p = b.sync_prefs().unwrap();
        p.reader = false;
        b.set_sync_prefs(&p).unwrap();
        look(&a, "black", 400);
        sync(&[("a", &a), ("b", &b)], &mut files);
        assert_eq!(b.reader_settings().unwrap().theme, "quiet");
    }

    #[test]
    fn find_and_replace_rules_travel_newest_wins_and_clearing_too() {
        let ((_d1, a), (_d2, b)) = (device(), device());
        let mut files = HashMap::new();
        let ia = a.save_remote(&novel("n1", 3)).unwrap();
        a.restore_books(&[ia]).unwrap();
        let set = |s: &Store, id: i64, to: &str, at: i64| {
            let r = crate::replace::Rule { find: "Lin".into(), replace: to.into() };
            s.set_novel_rules(id, if to.is_empty() { &[] } else { std::slice::from_ref(&r) }).unwrap();
            s.conn.execute("UPDATE settings SET updated_at = ?1 WHERE key LIKE 'rules.%'", [at]).unwrap();
        };
        let get = |s: &Store, id: i64| s.novel_rules(id).unwrap().first().map(|r| r.replace.clone());
        set(&a, ia, "Rin", 100);
        sync(&[("a", &a), ("b", &b)], &mut files);
        let ib = b.books(crate::library::Visibility::ExcludeHidden, None).unwrap()[0].id;
        assert_eq!(get(&b, ib).as_deref(), Some("Rin"));
        set(&b, ib, "Leo", 300);
        set(&a, ia, "Max", 200);
        sync(&[("a", &a), ("b", &b), ("a", &a), ("b", &b)], &mut files);
        assert_eq!((get(&a, ia).as_deref(), get(&b, ib).as_deref()), (Some("Leo"), Some("Leo")));
        set(&a, ia, "", 400);
        sync(&[("a", &a), ("b", &b), ("a", &a)], &mut files);
        assert_eq!((get(&a, ia), get(&b, ib)), (None, None));
    }

    #[test]
    fn quiet_round_has_nothing_to_upload() {
        let ((_d1, a), (_d2, b)) = (device(), device());
        let id = a.save_remote(&novel("u1", 5)).unwrap();
        a.restore_books(&[id]).unwrap();
        assert!(a.sync_round("a", "A", &[]).unwrap().changed, "first round");
        assert!(!a.sync_round("a", "A", &[]).unwrap().changed, "nothing new: no upload");
        a.save_progress(id, a.chapters(id).unwrap()[1].id, 2, 0, 11.0 / 96.0).unwrap(); // a fraction JSON must round-trip exactly
        assert!(a.sync_round("a", "A", &[]).unwrap().changed, "read something");
        assert!(!a.sync_round("a", "A", &[]).unwrap().changed);
        // Taking in another device's news changes this device's file too.
        let fa = a.sync_round("a", "A", &[]).unwrap().file;
        assert!(!b.sync_round("b", "B", &[]).unwrap().changed, "empty library (its first upload is for having no file)");
        assert!(b.sync_round("b", "B", &[read_file(&fa).unwrap()]).unwrap().changed);
        assert!(!b.sync_round("b", "B", &[read_file(&fa).unwrap()]).unwrap().changed, "the same file again is nothing new");
    }

    #[test]
    fn reading_time_adds_up_and_chapters_read_union() {
        let ((_d1, a), (_d2, b)) = (device(), device());
        let mut files = HashMap::new();
        let ia = a.save_remote(&novel("u1", 5)).unwrap();
        a.restore_books(&[ia]).unwrap();
        sync(&[("a", &a), ("b", &b)], &mut files);
        let ib = b.save_remote(&novel("u1", 5)).unwrap(); // b opens it: its chapter list arrives
        let t = 20_000 * 86_400 + 3600 * 9; // the same hour on both
        a.record_reading_at(t, ia, 600, 0).unwrap();
        b.record_reading_at(t, ib, 300, 0).unwrap();
        a.record_chapter_read_at(t, a.chapters(ia).unwrap()[0].id, 0).unwrap();
        b.record_chapter_read_at(t - 86_400, b.chapters(ib).unwrap()[0].id, 0).unwrap(); // b read it a day earlier
        b.record_chapter_read_at(t, b.chapters(ib).unwrap()[2].id, 0).unwrap();
        sync(&[("a", &a), ("b", &b), ("a", &a), ("b", &b), ("a", &a)], &mut files);
        let day = crate::stats::local(t, 0).0;
        for s in [&a, &b] {
            assert_eq!(s.seconds_by_day(day, day).unwrap(), vec![900], "minutes from both devices");
            let reads: Vec<(i64, String)> = s.conn.prepare(
                "SELECT c.chapter_index, r.day FROM chapter_reads r JOIN chapters c ON c.id = r.chapter_id ORDER BY 1",
            ).unwrap().query_map([], |r| Ok((r.get(0)?, r.get(1)?))).unwrap().collect::<rusqlite::Result<_>>().unwrap();
            let day_name = crate::stats::day_name;
            assert_eq!(reads, vec![(0, day_name(day - 1)), (2, day_name(day))]);
        }
        // More reading later replaces that device's figure, not adds to it twice.
        a.record_reading_at(t, ia, 60, 0).unwrap();
        sync(&[("a", &a), ("b", &b), ("b", &b)], &mut files);
        assert_eq!(b.seconds_by_day(day, day).unwrap(), vec![960]);
    }
}
