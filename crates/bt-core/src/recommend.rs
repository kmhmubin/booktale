//! Personal recommendations for For You's Top Picks (Figma 5.3), ported from Kothagolp's TasteModel.
//!
//! Every novel becomes a TF-IDF-weighted bag of genres (`t:`), synopsis keywords (`k:`) and author (`a:`), so rare
//! signals ("necromancer") outweigh common ones ("fantasy"). Taste = the weighted sum of what the reader keeps,
//! reads, finishes and opens, minus Not for Me. Candidates come from a pool of every novel For You has seen
//! (`rec_pool`), so picks improve over time instead of starting from one page each refresh.

use std::collections::{HashMap, HashSet};

use rusqlite::params;

use crate::storage::{Result, Store, now};

/// A novel seen on a source list.
#[derive(Debug, Clone, PartialEq)]
pub struct RecCard {
    pub source_id: String,
    pub url: String,
    pub title: String,
    pub cover: Option<String>,
    pub genres: Vec<String>,
}

/// What the reader told For You (Dart keeps these in app prefs).
#[derive(Debug, Clone, Default, PartialEq)]
pub struct RecFeedback {
    /// Not for Me / Hidden novels, by url.
    pub not_for_me: Vec<String>,
    pub hidden_authors: Vec<String>,
    /// Your Taste (5.17).
    pub liked: Vec<String>,
    pub avoided: Vec<String>,
}

#[derive(Debug, Clone, PartialEq)]
pub struct RecPick {
    pub source_id: String,
    pub url: String,
    pub title: String,
    pub cover: Option<String>,
    pub genre: Option<String>,
    pub score: f32,
    /// "Because you liked Shadow Slave" / "More Magic and Academy".
    pub reason: String,
    /// The library novel it's like, when there is one.
    pub anchor: Option<String>,
}

/// A saved novel that shapes taste: in the library, or only opened.
#[derive(Debug, Clone, Default)]
pub struct Seed {
    pub title: String,
    pub url: Option<String>,
    pub author: Option<String>,
    pub genres: Vec<String>,
    pub synopsis: Option<String>,
    pub in_library: bool,
    pub read: u32,
    pub total: u32,
    pub last_read: Option<i64>,
    /// Urls of the source's related novels.
    pub similar: Vec<String>,
}

/// A pool card, plus what's known when it was opened before.
#[derive(Debug, Clone)]
pub struct Candidate {
    pub card: RecCard,
    pub author: Option<String>,
    pub synopsis: Option<String>,
    pub rating: Option<f32>,
}

type Features = HashMap<String, f32>;

const TAG_W: f32 = 1.0;
const KEYWORD_W: f32 = 0.45;
const AUTHOR_W: f32 = 0.8;

pub fn norm(s: &str) -> String {
    s.trim().to_lowercase().replace('&', "and").split_whitespace().collect::<Vec<_>>().join(" ")
}

/// "Fantasy, Action / Magic" → three genres.
pub fn split_genres(s: &str) -> Vec<String> {
    s.split([',', '/', ';', '|']).map(str::trim).filter(|g| !g.is_empty()).map(String::from).collect()
}

const STOP: &[&str] = &[
    "about", "after", "again", "against", "always", "among", "another", "around", "because", "become", "becomes",
    "before", "being", "between", "chapter", "chapters", "could", "every", "everything", "first", "found", "great",
    "himself", "herself", "into", "itself", "knows", "later", "little", "makes", "never", "night", "novel", "other",
    "people", "place", "really", "should", "since", "something", "start", "starts", "still", "story", "their",
    "there", "these", "thing", "things", "those", "three", "through", "until", "under", "using", "where", "which",
    "while", "whose", "within", "without", "world", "would", "years", "young",
];

/// The synopsis words that say something: long, not common, most frequent first.
fn keywords(text: &str) -> Vec<String> {
    let mut count: HashMap<String, u32> = HashMap::new();
    for w in text.split(|c: char| !c.is_alphabetic()).map(str::to_lowercase) {
        if w.chars().count() >= 5 && !STOP.contains(&w.as_str()) {
            *count.entry(w).or_default() += 1;
        }
    }
    let mut v: Vec<_> = count.into_iter().collect();
    v.sort_by(|a, b| b.1.cmp(&a.1).then(a.0.cmp(&b.0)));
    v.into_iter().take(12).map(|(w, _)| w).collect()
}

fn raw(genres: &[String], synopsis: Option<&str>, author: Option<&str>) -> Features {
    let mut f = Features::new();
    for g in genres {
        f.insert(format!("t:{}", norm(g)), TAG_W);
    }
    for k in synopsis.map(keywords).unwrap_or_default() {
        f.insert(format!("k:{k}"), KEYWORD_W);
    }
    if let Some(a) = author.filter(|a| !a.trim().is_empty()) {
        f.insert(format!("a:{}", norm(a)), AUTHOR_W);
    }
    f
}

fn idf<'a>(docs: impl Iterator<Item = &'a Features>) -> HashMap<String, f32> {
    let (mut df, mut n) = (HashMap::<String, u32>::new(), 0f32);
    for d in docs {
        n += 1.0;
        for k in d.keys() {
            *df.entry(k.clone()).or_default() += 1;
        }
    }
    df.into_iter().map(|(k, d)| (k, ((n + 1.0) / (d as f32 + 1.0)).ln() + 1.0)).collect()
}

fn normalize(mut v: Features) -> Features {
    let n = v.values().map(|x| x * x).sum::<f32>().sqrt();
    if n == 0.0 {
        return Features::new();
    }
    v.values_mut().for_each(|x| *x /= n);
    v
}

fn vectorize(f: &Features, idf: &HashMap<String, f32>) -> Features {
    normalize(f.iter().map(|(k, w)| (k.clone(), w * idf.get(k).copied().unwrap_or(1.0))).collect())
}

fn cosine(a: &Features, b: &Features) -> f32 {
    let (s, l) = if a.len() <= b.len() { (a, b) } else { (b, a) };
    s.iter().filter_map(|(k, w)| l.get(k).map(|x| w * x)).sum()
}

/// How far to trust a similarity: a novel known by two features would otherwise match perfectly by accident.
fn evidence(f: &Features) -> f32 {
    (f.len() as f32 / 6.0).min(1.0)
}

/// How much a saved novel shapes taste. Kept and read = most; finished more; recent more; only opened = a little.
pub fn seed_weight(s: &Seed, now: i64) -> f32 {
    if !s.in_library {
        return if s.read > 0 { 0.4 } else { 0.15 };
    }
    let progress = if s.total > 0 {
        (s.read as f32 / s.total as f32).min(1.0) * 1.5
    } else {
        ((1.0 + s.read as f32).ln() * 0.3).min(1.5)
    };
    let base = if s.read == 0 { 0.5 } else { 1.0 + progress };
    let days = s.last_read.map(|t| (now - t) as f32 / 86_400.0);
    base * match days {
        Some(d) if d <= 30.0 => 1.3,
        Some(d) if d > 365.0 => 0.7,
        _ => 1.0,
    }
}

/// Top picks for the reader, best first, varied (MMR) so a row isn't five copies of one story.
pub fn rank(seeds: &[Seed], cands: &[Candidate], fb: &RecFeedback, now: i64, limit: usize) -> Vec<RecPick> {
    let avoided: HashSet<String> = fb.avoided.iter().map(|g| norm(g)).collect();
    let hidden_authors: HashSet<String> = fb.hidden_authors.iter().map(|a| norm(a)).collect();
    let not_for_me: HashSet<&str> = fb.not_for_me.iter().map(String::as_str).collect();
    let owned_urls: HashSet<&str> = seeds.iter().filter(|s| s.in_library).filter_map(|s| s.url.as_deref()).collect();
    let owned_titles: HashSet<String> = seeds.iter().filter(|s| s.in_library).map(|s| norm(&s.title)).collect();
    let lib_authors: HashSet<String> =
        seeds.iter().filter(|s| s.in_library && s.read > 0).filter_map(|s| s.author.as_deref()).map(norm).collect();

    let seed_raw: Vec<Features> = seeds.iter().map(|s| raw(&s.genres, s.synopsis.as_deref(), s.author.as_deref())).collect();
    let cand_raw: Vec<Features> =
        cands.iter().map(|c| raw(&c.card.genres, c.synopsis.as_deref(), c.author.as_deref())).collect();
    let idf = idf(seed_raw.iter().chain(cand_raw.iter()));
    let seed_vec: Vec<Features> = seed_raw.iter().map(|f| vectorize(f, &idf)).collect();
    let cand_vec: Vec<Features> = cand_raw.iter().map(|f| vectorize(f, &idf)).collect();

    // Taste: weighted seeds, liked genres, minus Not for Me novels we know features of. Only positive features stay.
    let weights: Vec<f32> = seeds.iter().map(|s| seed_weight(s, now)).collect();
    let mut acc = Features::new();
    let mut push = |v: &Features, w: f32| v.iter().for_each(|(k, x)| *acc.entry(k.clone()).or_default() += x * w);
    for (v, w) in seed_vec.iter().zip(&weights) {
        push(v, *w);
    }
    for g in &fb.liked {
        push(&Features::from([(format!("t:{}", norm(g)), 1.0)]), 1.5);
    }
    for (c, v) in cands.iter().zip(&cand_vec) {
        if not_for_me.contains(c.card.url.as_str()) {
            push(v, -1.0);
        }
    }
    let profile = normalize(acc.into_iter().filter(|(_, x)| *x > 0.0).collect());
    if profile.is_empty() && !seeds.iter().any(|s| s.in_library && !s.similar.is_empty()) {
        return vec![]; // no taste yet: nothing is personal (For You shows Getting Started, 5.21)
    }
    let max_w = weights.iter().copied().fold(0.0, f32::max).max(f32::EPSILON);

    struct Scored {
        i: usize,
        score: f32,
        reason: String,
        anchor: Option<String>,
    }
    let mut scored: Vec<Scored> = vec![];
    let mut seen_titles = HashSet::new();
    for (i, c) in cands.iter().enumerate() {
        let t = norm(&c.card.title);
        if owned_urls.contains(c.card.url.as_str())
            || owned_titles.contains(&t)
            || not_for_me.contains(c.card.url.as_str())
            || c.card.genres.iter().any(|g| avoided.contains(&norm(g)))
            || c.author.as_deref().is_some_and(|a| hidden_authors.contains(&norm(a)))
            || !seen_titles.insert(t)
        {
            continue;
        }
        let f = &cand_vec[i];
        let taste = cosine(&profile, f) * evidence(f);
        let related = seeds
            .iter()
            .zip(&weights)
            .filter(|(s, _)| s.in_library && s.similar.contains(&c.card.url))
            .max_by(|a, b| a.1.total_cmp(b.1));
        let quality = c.rating.map(|r| (r / 5.0).clamp(0.0, 1.0)).unwrap_or(0.5);
        let author = c.author.as_deref().is_some_and(|a| lib_authors.contains(&norm(a)));
        let score = 0.55 * taste
            + 0.25 * related.map(|(_, w)| w / max_w).unwrap_or(0.0)
            + 0.10 * quality
            + if author { 0.10 } else { 0.0 };
        // Why: the related seed, else the closest kept novel, else the strongest shared genres.
        let close = seeds
            .iter()
            .zip(&seed_vec)
            .filter(|(s, _)| s.in_library)
            .map(|(s, v)| (s, cosine(v, f)))
            .max_by(|a, b| a.1.total_cmp(&b.1));
        let anchor = related.map(|(s, _)| s).or(close.filter(|(_, x)| *x >= 0.35).map(|(s, _)| s)).map(|s| s.title.clone());
        let reason = match &anchor {
            Some(a) => format!("Because you liked {a}"),
            None => {
                let mut shared: Vec<&String> =
                    c.card.genres.iter().filter(|g| profile.contains_key(&format!("t:{}", norm(g)))).collect();
                shared.sort_by(|a, b| {
                    let w = |g: &&String| profile.get(&format!("t:{}", norm(g))).copied().unwrap_or(0.0);
                    w(b).total_cmp(&w(a))
                });
                match shared.as_slice() {
                    [] => "Popular on your sources".into(),
                    [a] => format!("More {a}"),
                    [a, b, ..] => format!("More {a} and {b}"),
                }
            }
        };
        scored.push(Scored { i, score, reason, anchor });
    }

    // MMR: each next pick balances its own score against looking like the picks already chosen.
    let mut out: Vec<Scored> = vec![];
    while out.len() < limit && !scored.is_empty() {
        let best = (0..scored.len())
            .max_by(|&a, &b| {
                let mmr = |s: &Scored| {
                    let sim = out.iter().map(|o| cosine(&cand_vec[o.i], &cand_vec[s.i])).fold(0.0, f32::max);
                    0.75 * s.score - 0.25 * sim
                };
                mmr(&scored[a]).total_cmp(&mmr(&scored[b]))
            })
            .unwrap();
        out.push(scored.swap_remove(best));
    }
    out.into_iter()
        .map(|s| {
            let c = &cands[s.i].card;
            RecPick {
                source_id: c.source_id.clone(),
                url: c.url.clone(),
                title: c.title.clone(),
                cover: c.cover.clone(),
                genre: c.genres.first().cloned(),
                score: s.score,
                reason: s.reason,
                anchor: s.anchor,
            }
        })
        .collect()
}

/// Author, synopsis, genres and rating of a novel opened before.
type Known = (Option<String>, Option<String>, Vec<String>, Option<f32>);

/// Most novels the pool keeps; the least recently seen go first.
pub const POOL_MAX: i64 = 3000;

impl Store {
    /// Add source-list novels to the pool (newer genres and covers win; empty genres don't erase known ones).
    pub fn remember(&self, cards: &[RecCard]) -> Result<()> {
        let t = now();
        let mut st = self.conn.prepare(
            "INSERT INTO rec_pool(url, source_id, title, cover, genres, seen_at) VALUES (?1, ?2, ?3, ?4, ?5, ?6)
             ON CONFLICT(url) DO UPDATE SET title = excluded.title, cover = COALESCE(excluded.cover, cover),
                 genres = CASE WHEN excluded.genres = '[]' THEN genres ELSE excluded.genres END, seen_at = excluded.seen_at",
        )?;
        for c in cards {
            let genres = serde_json::to_string(&c.genres).unwrap_or_else(|_| "[]".into());
            st.execute(params![c.url, c.source_id, c.title, c.cover, genres, t])?;
        }
        self.conn.execute(
            "DELETE FROM rec_pool WHERE url NOT IN (SELECT url FROM rec_pool ORDER BY seen_at DESC LIMIT ?1)",
            [POOL_MAX],
        )?;
        Ok(())
    }

    /// Seeds (saved novels, Hidden Shelf left out) and candidates (the pool, with what's known from opening them).
    pub fn rec_inputs(&self) -> Result<(Vec<Seed>, Vec<Candidate>)> {
        let mut st = self.conn.prepare(
            "SELECT b.title, b.remote_id, b.author, COALESCE(m.genres, '[]'), b.synopsis, b.in_library,
                    (SELECT count(*) FROM chapters c WHERE c.book_id = b.id AND c.is_read = 1), b.total_chapters,
                    p.updated_at, COALESCE(m.similar, '[]'), m.rating, b.hidden_at IS NOT NULL
             FROM books b LEFT JOIN novel_meta m ON m.book_id = b.id LEFT JOIN reading_progress p ON p.book_id = b.id
             WHERE b.deleted_at IS NULL",
        )?;
        let mut seeds = vec![];
        let mut known: HashMap<String, Known> = HashMap::new();
        let mut hidden: HashSet<String> = HashSet::new();
        let rows = st.query_map([], |r| {
            let similar: Vec<serde_json::Value> = serde_json::from_str(&r.get::<_, String>(9)?).unwrap_or_default();
            Ok((
                Seed {
                    title: r.get(0)?,
                    url: r.get(1)?,
                    author: r.get(2)?,
                    genres: serde_json::from_str(&r.get::<_, String>(3)?).unwrap_or_default(),
                    synopsis: r.get(4)?,
                    in_library: r.get(5)?,
                    read: r.get(6)?,
                    total: r.get(7)?,
                    last_read: r.get(8)?,
                    similar: similar.iter().filter_map(|v| v["url"].as_str().map(String::from)).collect(),
                },
                r.get::<_, Option<f32>>(10)?,
                r.get::<_, bool>(11)?,
            ))
        })?;
        for row in rows {
            let (s, rating, is_hidden) = row?;
            if let Some(u) = &s.url {
                known.insert(u.clone(), (s.author.clone(), s.synopsis.clone(), s.genres.clone(), rating));
            }
            if is_hidden {
                hidden.insert(norm(&s.title));
                hidden.extend(s.url.clone());
            } else {
                seeds.push(s);
            }
        }
        let mut st = self.conn.prepare("SELECT url, source_id, title, cover, genres FROM rec_pool")?;
        let pool = st.query_map([], |r| {
            Ok(RecCard {
                url: r.get(0)?,
                source_id: r.get(1)?,
                title: r.get(2)?,
                cover: r.get(3)?,
                genres: serde_json::from_str(&r.get::<_, String>(4)?).unwrap_or_default(),
            })
        })?;
        let mut cands = vec![];
        for card in pool {
            let mut card = card?;
            if hidden.contains(&card.url) || hidden.contains(&norm(&card.title)) {
                continue;
            }
            let (author, synopsis, genres, rating) = known.get(&card.url).cloned().unwrap_or_default();
            if card.genres.is_empty() {
                card.genres = genres;
            }
            cands.push(Candidate { card, author, synopsis, rating });
        }
        Ok((seeds, cands))
    }

    /// Remember `fresh`, then rank the whole pool for the reader.
    pub fn recommend(&self, fresh: &[RecCard], fb: &RecFeedback, limit: usize) -> Result<Vec<RecPick>> {
        self.remember(fresh)?;
        let (seeds, cands) = self.rec_inputs()?;
        Ok(rank(&seeds, &cands, fb, now(), limit))
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    const NOW: i64 = 1_800_000_000;

    fn card(url: &str, title: &str, genres: &[&str]) -> Candidate {
        Candidate {
            card: RecCard {
                source_id: "s".into(),
                url: url.into(),
                title: title.into(),
                cover: None,
                genres: genres.iter().map(|g| g.to_string()).collect(),
            },
            author: None,
            synopsis: None,
            rating: None,
        }
    }

    fn kept(title: &str, genres: &[&str], read: u32, total: u32) -> Seed {
        Seed {
            title: title.into(),
            url: Some(format!("lib/{title}")),
            genres: genres.iter().map(|g| g.to_string()).collect(),
            in_library: true,
            read,
            total,
            last_read: Some(NOW - 86_400),
            ..Default::default()
        }
    }

    #[test]
    fn taste_ranks_closest_first() {
        let seeds = [kept("Lord of Mysteries", &["Mystery", "Fantasy", "Horror", "Supernatural"], 400, 1400)];
        let cands = [
            card("a", "Romance A", &["Romance", "Slice of Life"]),
            card("b", "Mystery B", &["Mystery", "Horror", "Supernatural"]),
            card("c", "Fantasy C", &["Fantasy", "Action"]),
        ];
        let got = rank(&seeds, &cands, &RecFeedback::default(), NOW, 3);
        assert_eq!(got[0].url, "b");
        assert_eq!(got[2].url, "a");
        assert_eq!(got[0].reason, "Because you liked Lord of Mysteries");
    }

    #[test]
    fn feedback_excludes_and_steers() {
        let seeds = [kept("X", &["Fantasy"], 10, 100)];
        let mut hidden = card("d", "D", &["Fantasy"]);
        hidden.author = Some("Hidden Writer".into());
        let cands = [
            card("a", "A", &["Fantasy", "Harem"]),
            card("b", "B", &["Fantasy"]),
            card("c", "X", &["Fantasy"]), // same title as a library novel from another source
            hidden,
            card("e", "E", &["Romance"]),
        ];
        let fb = RecFeedback {
            not_for_me: vec!["b".into()],
            hidden_authors: vec!["hidden writer".into()],
            avoided: vec!["harem".into()],
            liked: vec!["Romance".into()],
        };
        let got: Vec<String> = rank(&seeds, &cands, &fb, NOW, 5).into_iter().map(|p| p.url).collect();
        assert_eq!(got, ["e"], "avoided genre, Not for Me, owned title and hidden author all gone");
    }

    #[test]
    fn related_lists_count() {
        let mut seed = kept("Shadow Slave", &["Fantasy"], 100, 2000);
        seed.similar = vec!["r".into()];
        let cands = [card("x", "Other", &["Fantasy"]), card("r", "Related", &[])];
        let got = rank(&[seed], &cands, &RecFeedback::default(), NOW, 2);
        assert_eq!(got[0].url, "r", "the source says it's like Shadow Slave");
        assert_eq!(got[0].anchor.as_deref(), Some("Shadow Slave"));
    }

    #[test]
    fn rare_keywords_outweigh_common_genres() {
        let mut seed = kept("Necro", &["Fantasy"], 50, 100);
        seed.synopsis = Some("A necromancer raises skeleton armies. The necromancer rules.".into());
        let mut a = card("a", "A", &["Fantasy"]);
        a.synopsis = Some("A young necromancer and his skeleton".into());
        let cands = [card("b", "B", &["Fantasy"]), a, card("c", "C", &["Fantasy"])];
        assert_eq!(rank(&[seed], &cands, &RecFeedback::default(), NOW, 1)[0].url, "a");
    }

    #[test]
    fn weights_follow_reading() {
        let finished = kept("F", &[], 100, 100);
        let started = kept("S", &[], 5, 100);
        let unread = kept("U", &[], 0, 100);
        assert!(seed_weight(&finished, NOW) > seed_weight(&started, NOW));
        assert!(seed_weight(&started, NOW) > seed_weight(&unread, NOW));
        let mut old = started.clone();
        old.last_read = Some(NOW - 400 * 86_400);
        assert!(seed_weight(&old, NOW) < seed_weight(&started, NOW));
        let opened = Seed { in_library: false, ..unread };
        assert!(seed_weight(&opened, NOW) < seed_weight(&finished, NOW));
    }

    #[test]
    fn varied_rows() {
        let seeds = [kept("X", &["Fantasy", "Magic", "Academy", "Action"], 50, 100)];
        let mut cands: Vec<Candidate> =
            (0..4).map(|i| card(&format!("same{i}"), &format!("S{i}"), &["Fantasy", "Magic", "Academy"])).collect();
        cands.push(card("diff", "D", &["Action", "Fantasy"]));
        let got: Vec<String> = rank(&seeds, &cands, &RecFeedback::default(), NOW, 3).into_iter().map(|p| p.url).collect();
        assert!(got.contains(&"diff".to_string()), "MMR lets a different pick in: {got:?}");
    }

    #[test]
    fn genre_reason_without_close_seed() {
        let seeds = [kept("X", &["Fantasy", "Magic"], 50, 100)];
        let mut c = card("a", "A", &["Magic", "Comedy", "School", "Drama", "Romance", "Harem", "Mecha"]);
        c.synopsis = Some("Robots robots academy pilots".into());
        let got = rank(&seeds, &[c], &RecFeedback::default(), NOW, 1);
        assert_eq!(got[0].reason, "More Magic");
    }

    #[test]
    fn pool_remembers_and_ranks() {
        let dir = tempfile::tempdir().unwrap();
        let store = Store::open(dir.path()).unwrap();
        let c = |u: &str, g: &[&str]| RecCard {
            source_id: "s".into(),
            url: u.into(),
            title: u.to_uppercase(),
            cover: None,
            genres: g.iter().map(|x| x.to_string()).collect(),
        };
        store.remember(&[c("a", &["Fantasy"]), c("b", &["Romance"])]).unwrap();
        // Seen again without genres: the known genres stay.
        let got = store.recommend(&[c("a", &[])], &RecFeedback { liked: vec!["Fantasy".into()], ..Default::default() }, 5).unwrap();
        assert_eq!(got.len(), 2, "the pool keeps both, not only this refresh's card");
        assert_eq!(got[0].url, "a");
        assert_eq!(got[0].genre.as_deref(), Some("Fantasy"));
    }

    #[test]
    fn no_taste_no_picks() {
        assert!(rank(&[], &[card("a", "A", &["Fantasy"])], &RecFeedback::default(), NOW, 5).is_empty());
    }

    #[test]
    fn splits_genres() {
        assert_eq!(split_genres("Fantasy, Action / Magic"), ["Fantasy", "Action", "Magic"]);
        assert!(keywords("the the necromancer necromancer story").starts_with(&["necromancer".to_string()]));
    }
}
