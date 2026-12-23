//! NovelUpdates has no API (spec §9.6): this drives the website with the account's cookies from signing in on
//! the site in a WebView, and that WebView's User-Agent (Cloudflare ties one to the other). Best effort: when the
//! site changes this breaks without touching the other trackers.
//!
//! What the site offers, found in its own scripts (2026-12): `updatelist.php?sid&lid&act=move` puts a series on
//! reading list `lid` (0 = "Reading"; the others are the reader's own lists, matched by name), and
//! `readinglist_update.php?rid&sid&checked=yes` marks release `rid` read; `admin-ajax.php` with
//! `action=nd_getchapters` lists a series' releases. There are no scores, dates or private entries.
//!
//! The site keeps no reading position (the release bookmark is one tick, and the series page shows only the
//! newest releases), so progress also goes into the series' list note as a `total chapters read: N` line,
//! read and written with `admin-ajax.php` actions `wi_notestagsfic` / `wi_rlnotes`, as Reikai's
//! NovelUpdates tracker does. The rest of the reader's note is never touched.

use regex::Regex;
use scraper::{Html, Selector};

use super::{Auth, Hit, Me, Status, Track, TrackError, TrackResult, detail};

const AJAX: &str = "https://www.novelupdates.com/wp-admin/admin-ajax.php";

const SITE: &str = "https://www.novelupdates.com";

/// One request, through the app's browser page when it gave one (Cloudflare challenges reqwest here), else
/// directly with the sign-in's cookies and User-Agent.
fn call(auth: &Auth, method: &str, url: &str, form: &[(&str, &str)]) -> TrackResult<String> {
    let req = super::WebRequest {
        method: method.into(),
        url: url.into(),
        form: form.iter().map(|(k, v)| ((*k).to_owned(), (*v).to_owned())).collect(),
        cookie: auth.token.clone(),
    };
    let (status, body) = match super::web_fetch(req) {
        Some(r) => r?,
        None => {
            let req = if method == "POST" { super::CLIENT.post(url).form(form) } else { super::CLIENT.get(url) };
            let res = req.header("Cookie", &auth.token).header("User-Agent", &auth.agent).send().map_err(super::net)?;
            (res.status().as_u16(), res.text().map_err(super::net)?)
        }
    };
    if crate::net::is_challenge(status, None, &body) || status == 401 || status == 403 {
        return Err(TrackError::SignIn);
    }
    if status == 429 {
        return Err(TrackError::Busy(60)); // "asked Booktale to slow down", as for the other services
    }
    if !(200..300).contains(&status) {
        return Err(TrackError::Net(format!("NovelUpdates answered {status}.")));
    }
    Ok(body)
}

fn get(auth: &Auth, url: &str) -> TrackResult<String> {
    call(auth, "GET", url, &[])
}

fn sel(s: &str) -> Selector {
    Selector::parse(s).expect("valid selector")
}

fn signed_in(doc: &Html) -> bool {
    doc.select(&sel("a[href*='logout']")).next().is_some()
}

pub fn me(auth: &Auth) -> TrackResult<Me> {
    let doc = Html::parse_document(&get(auth, &format!("{SITE}/"))?);
    if !signed_in(&doc) {
        return Err(TrackError::SignIn);
    }
    // The account menu links to the profile: /user/<id>/<name>/.
    let re = Regex::new(r"/user/(\d+)/([^/]+)/?").expect("valid regex");
    let (id, name) = doc
        .select(&sel("a[href*='/user/']"))
        .filter_map(|a| re.captures(a.value().attr("href")?).map(|c| (c[1].to_owned(), c[2].replace('-', " "))))
        .next()
        .unwrap_or_default();
    Ok(Me { id, name, scale: "none".into() })
}

/// `https://www.novelupdates.com/series/<slug>/` → `<slug>`.
fn slug(href: &str) -> String {
    href.trim_end_matches('/').rsplit('/').next().unwrap_or_default().to_owned()
}

pub fn search(auth: &Auth, query: &str) -> TrackResult<Vec<Hit>> {
    let url = reqwest::Url::parse_with_params(
        &format!("{SITE}/series-finder/"),
        &[("sf", "1"), ("sh", query), ("sort", "sread"), ("order", "desc")],
    )
    .map_err(|e| TrackError::Net(e.to_string()))?;
    let doc = Html::parse_document(&get(auth, url.as_str())?);
    let (title, img, kind) = (sel(".search_title a"), sel(".search_img_nu img"), sel(".search_ratings, .search_genre"));
    Ok(doc
        .select(&sel(".search_main_box_nu"))
        .filter_map(|b| {
            let a = b.select(&title).next()?;
            let href = a.value().attr("href")?;
            let years = b.select(&kind).next().map(|k| k.text().collect::<String>()).unwrap_or_default();
            Some(Hit {
                remote_id: slug(href),
                title: a.text().collect::<String>().trim().to_owned(),
                cover: b.select(&img).next().and_then(|i| i.value().attr("src")).unwrap_or_default().to_owned(),
                detail: detail(&["Web Novel", years.split_whitespace().take(3).collect::<Vec<_>>().join(" ").as_str()]),
                total: 0,
                url: href.to_owned(),
            })
        })
        .collect())
}

/// The series page: its numeric id, title, the reading list it's on (`None` = not on one) and the reader's
/// lists by name.
struct Series {
    sid: String,
    title: String,
    list: Option<String>,
    lists: Vec<(String, String)>,
    chapter: f64,
}

fn chapter_of(label: &str) -> Option<f64> {
    let re = Regex::new(r"(?i)(?:^|\b)(?:c|ch|chapter)\s*\.?\s*(\d+(?:\.\d+)?)").expect("valid regex");
    re.captures(label).and_then(|c| c[1].parse().ok())
}

fn series(auth: &Auth, slug: &str) -> TrackResult<Series> {
    let doc = Html::parse_document(&get(auth, &format!("{SITE}/series/{slug}/"))?);
    if !signed_in(&doc) {
        return Err(TrackError::SignIn);
    }
    let sid = doc.select(&sel("#mypostid")).next().and_then(|i| i.value().attr("value")).unwrap_or_default().to_owned();
    if sid.is_empty() {
        return Err(TrackError::Net("NovelUpdates changed its series page.".into()));
    }
    let title = doc.select(&sel(".seriestitlenu")).next().map(|t| t.text().collect::<String>()).unwrap_or_default();
    let mut lists = Vec::new();
    for o in doc.select(&sel("select.stmove option")) {
        let (Some(v), name) = (o.value().attr("value"), o.text().collect::<String>()) else { continue };
        lists.push((v.to_owned(), name.trim().to_owned()));
    }
    // The list it sits on, from the list panel (the dropdown always preselects "Select..."): an "add me"
    // button means none, otherwise the panel's title links to `?list=<id>` (as Reikai's parser reads it).
    let panel = doc.select(&sel("div.sticon")).next();
    let list = match panel {
        Some(p) if p.select(&sel("img[src*='addme.png']")).next().is_none() => p
            .select(&sel("span.sttitle a"))
            .next()
            .and_then(|a| Regex::new(r"list=(\d+)").expect("valid regex").captures(a.value().attr("href")?).map(|c| c[1].to_owned())),
        _ => None,
    };
    // Releases ticked as read on the page (its latest ones).
    let label = sel("label, a.chp-release");
    let chapter = doc
        .select(&sel("input[type=checkbox][id^='chklist']"))
        .filter(|c| c.value().attr("checked").is_some())
        .filter_map(|c| {
            let row = c.parent()?.parent()?;
            let text: String = scraper::ElementRef::wrap(row)?.select(&label).flat_map(|l| l.text()).collect();
            chapter_of(&text)
        })
        .fold(0.0, f64::max);
    Ok(Series { sid, title: title.trim().to_owned(), list, lists, chapter })
}

fn status_of(name: &str) -> Status {
    let n = name.to_lowercase();
    if n.contains("complete") || n.contains("finished") {
        Status::Completed
    } else if n.contains("plan") || n.contains("later") || n.contains("want") {
        Status::Planning
    } else if n.contains("hold") || n.contains("pause") {
        Status::OnHold
    } else if n.contains("drop") {
        Status::Dropped
    } else {
        Status::Reading
    }
}

pub fn fetch(auth: &Auth, remote_id: &str) -> TrackResult<Option<Track>> {
    let s = series(auth, remote_id)?;
    let Some(list) = s.list else { return Ok(None) };
    let name = s.lists.iter().find(|(v, _)| *v == list).map(|(_, n)| n.clone()).unwrap_or_default();
    let noted = notes(auth, &s.sid)?.and_then(|(n, _)| progress_from(&n)).unwrap_or(0);
    Ok(Some(Track {
        service: "novelupdates".into(),
        remote_id: remote_id.into(),
        chapter: s.chapter.max(noted as f64),
        entry_id: s.sid,
        title: s.title,
        url: format!("{SITE}/series/{remote_id}/"),
        status: status_of(&name),
        ..Track::default()
    }))
}

/// The release id of chapter `n` from the series' release list.
fn release(auth: &Auth, sid: &str, n: f64) -> TrackResult<Option<String>> {
    let html = call(
        auth,
        "POST",
        &format!("{SITE}/wp-admin/admin-ajax.php"),
        &[("action", "nd_getchapters"), ("mygrr", "0"), ("mypostid", sid)],
    )?;
    let doc = Html::parse_fragment(&html);
    let id = Regex::new(r"(\d{4,})").expect("valid regex");
    Ok(doc
        .select(&sel("li a[href*='/extnu/'], li a[data-id]"))
        .find(|a| chapter_of(&a.text().collect::<String>()) == Some(n) || chapter_of(a.value().attr("title").unwrap_or("")) == Some(n))
        .and_then(|a| {
            a.value().attr("data-id").map(str::to_owned).or_else(|| id.captures(a.value().attr("href")?).map(|c| c[1].to_owned()))
        }))
}

pub fn save(auth: &Auth, t: &Track) -> TrackResult<Track> {
    let s = series(auth, &t.remote_id)?;
    // The reader's list for this status: one with a matching name, else "Reading" (0).
    let lid = s
        .lists
        .iter()
        .find(|(v, n)| !v.is_empty() && !n.eq_ignore_ascii_case("select...") && status_of(n) == t.status)
        .map(|(v, _)| v.clone())
        .unwrap_or_else(|| "0".into());
    if s.list.as_deref() != Some(lid.as_str()) {
        get(auth, &format!("{SITE}/updatelist.php?sid={}&lid={lid}&act=move", s.sid))?;
    }
    if t.chapter > s.chapter
        && let Some(rid) = release(auth, &s.sid, t.chapter)?
    {
        get(auth, &format!("{SITE}/readinglist_update.php?rid={rid}&sid={}&checked=yes", s.sid))?;
    }
    // Progress lives in the note: rewrite only its progress line. An unreadable note is never written.
    if t.chapter >= 1.0 {
        let Some((note, tags)) = notes(auth, &s.sid)? else {
            return Err(TrackError::Net("NovelUpdates sent a note Booktale can't read, so it was left alone.".into()));
        };
        let updated = with_progress(&note, t.chapter.floor() as u32);
        if updated != note {
            call(auth, "POST", AJAX, &[("action", "wi_rlnotes"), ("strSID", &s.sid), ("strNotes", &updated), ("strTags", &tags)])?;
        }
    }
    Ok(Track { entry_id: s.sid, title: if t.title.is_empty() { s.title } else { t.title.clone() }, ..t.clone() })
}

pub fn remove(auth: &Auth, t: &Track) -> TrackResult<()> {
    let sid = if t.entry_id.is_empty() { series(auth, &t.remote_id)?.sid } else { t.entry_id.clone() };
    get(auth, &format!("{SITE}/readinglist_update.php?rid=0&sid={sid}&checked=noo"))?;
    Ok(())
}

/// The series' list note and tags. `None` when the answer doesn't parse: never write over that.
fn notes(auth: &Auth, sid: &str) -> TrackResult<Option<(String, String)>> {
    let body = call(auth, "POST", AJAX, &[("action", "wi_notestagsfic"), ("strSID", sid)])
        .map_err(|e| if matches!(&e, TrackError::Net(m) if m.contains("400")) { TrackError::SignIn } else { e })?;
    Ok(parse_notes(&body))
}

/// WordPress appends `0` after the JSON; cut at the last brace and decode it properly (a regex would stop at an
/// escaped quote and write the cut note back).
fn parse_notes(body: &str) -> Option<(String, String)> {
    let end = body.rfind('}')?;
    let v: serde_json::Value = serde_json::from_str(&body[..=end]).ok()?;
    let field = |k: &str| v.get(k).map(|x| x.as_str().map(str::to_owned).unwrap_or_default());
    Some((field("notes")?, field("tags").unwrap_or_default()))
}

fn progress_re() -> Regex {
    Regex::new(r"(?i)total\s+chapters\s+read:\s*(\d+)").expect("valid regex")
}

fn progress_from(note: &str) -> Option<u32> {
    progress_re().captures(note)?[1].parse().ok()
}

/// The note with its progress line set to `n`: rewritten in place, or added on its own line.
fn with_progress(note: &str, n: u32) -> String {
    let line = format!("total chapters read: {n}");
    let re = progress_re();
    if re.is_match(note) {
        re.replace(note, line.as_str()).into_owned()
    } else if note.trim().is_empty() {
        line
    } else {
        format!("{note}<br/>{line}")
    }
}

#[test]
fn progress_note_keeps_the_readers_text() {
    assert_eq!(with_progress("", 5), "total chapters read: 5");
    assert_eq!(with_progress("great \"arc\"", 5), "great \"arc\"<br/>total chapters read: 5");
    assert_eq!(with_progress("a<br/>Total Chapters Read: 3<br/>b", 9), "a<br/>total chapters read: 9<br/>b");
    assert_eq!(progress_from("x total chapters read: 12"), Some(12));
    assert_eq!(parse_notes(r#"{"notes":"say \"hi\"","tags":"t"}0"#), Some(("say \"hi\"".into(), "t".into())));
    assert_eq!(parse_notes("0"), None);
}

#[test]
fn reads_chapter_numbers() {
    assert_eq!(chapter_of("c140"), Some(140.0));
    assert_eq!(chapter_of("Chapter 12.5"), Some(12.5));
    assert_eq!(chapter_of("prologue"), None);
}
