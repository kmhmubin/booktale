//! Hardcover (https://docs.hardcover.app): GraphQL over a book's `user_books` row and its reads
//! (`user_book_reads`). OAuth 2.1 + PKCE S256 for a public "native" client; access tokens last a week and refresh
//! tokens rotate. Hardcover counts progress in pages, not chapters, so the chapter is sent as the same share of
//! the book's pages (`total` = the novel's chapter count in Booktale) and read back the same way.
//! Ratings are ½–5 stars (0–100 here in steps of 10). Statuses: 1 Want to Read, 2 Reading, 3 Read, 4 Paused, 5 DNF.

use serde_json::{Value, json};

use super::{Auth, Hit, Me, Status, Track, TrackError, TrackResult, day, detail, graphql, s};

const API: &str = "https://api.hardcover.app/v1/graphql";
pub const AUTHORIZE: &str = "https://hardcover.app/oauth2/authorize";
pub const TOKEN: &str = "https://api.hardcover.app/oauth2/token";
pub const SCOPES: &str = "read:catalog read:library write:library read:me:content offline_access";
pub const ISSUER: &str = "https://api.hardcover.app";
const SITE: &str = "https://hardcover.app/books";

fn q(auth: &Auth, query: &str, vars: Value) -> TrackResult<Value> {
    graphql(API, "Hardcover", Some(&auth.token), query, vars)
}

fn status(s: Status) -> i64 {
    match s {
        Status::Planning => 1,
        Status::Reading | Status::Rereading => 2,
        Status::Completed => 3,
        Status::OnHold => 4,
        Status::Dropped => 5,
    }
}

fn parse_status(id: i64) -> Status {
    match id {
        1 => Status::Planning,
        3 => Status::Completed,
        4 => Status::OnHold,
        5 => Status::Dropped,
        _ => Status::Reading,
    }
}

pub fn me(auth: &Auth) -> TrackResult<Me> {
    let d = q(auth, "query { me { id username } }", json!({}))?;
    let v = d["me"].get(0).cloned().unwrap_or(d["me"].clone());
    Ok(Me { id: s(&v["id"]), name: s(&v["username"]), scale: "stars".into() })
}

pub fn search(auth: &Auth, query: &str) -> TrackResult<Vec<Hit>> {
    let d = q(
        auth,
        r#"query($q: String!) { search(query: $q, query_type: "Book", per_page: 25) { results } }"#,
        json!({ "q": query }),
    )?;
    let hits = d["search"]["results"]["hits"].as_array().cloned().unwrap_or_default();
    Ok(hits
        .iter()
        .map(|h| {
            let b = &h["document"];
            let authors = b["author_names"].as_array().and_then(|a| a.first()).map(s).unwrap_or_default();
            Hit {
                remote_id: s(&b["id"]),
                title: s(&b["title"]),
                cover: s(&b["image"]["url"]),
                detail: detail(&[&authors, &s(&b["release_year"])]),
                total: 0,
                url: format!("{SITE}/{}", s(&b["slug"])),
            }
        })
        .collect())
}

struct Row {
    id: i64,
    status_id: i64,
    rating: f64,
    private: bool,
    title: String,
    slug: String,
    pages: i64,
    read: Value,
}

fn row(auth: &Auth, book_id: i64) -> TrackResult<Option<Row>> {
    let user: i64 = auth.user_id.parse().map_err(|_| TrackError::SignIn)?;
    let d = q(
        auth,
        "query($u: Int!, $b: Int!) { user_books(where: {user_id: {_eq: $u}, book_id: {_eq: $b}}, limit: 1) {
           id status_id rating privacy_setting_id book { title slug pages }
           user_book_reads(order_by: {id: desc}, limit: 1) { id started_at finished_at progress_pages edition { pages } } } }",
        json!({ "u": user, "b": book_id }),
    )?;
    let Some(r) = d["user_books"].get(0) else { return Ok(None) };
    let read = r["user_book_reads"].get(0).cloned().unwrap_or(Value::Null);
    let pages = read["edition"]["pages"].as_i64().or(r["book"]["pages"].as_i64()).unwrap_or(0);
    Ok(Some(Row {
        id: r["id"].as_i64().unwrap_or(0),
        status_id: r["status_id"].as_i64().unwrap_or(2),
        rating: r["rating"].as_f64().unwrap_or(0.0),
        private: r["privacy_setting_id"].as_i64() == Some(3),
        title: s(&r["book"]["title"]),
        slug: s(&r["book"]["slug"]),
        pages,
        read,
    }))
}

pub fn fetch(auth: &Auth, remote_id: &str) -> TrackResult<Option<Track>> {
    let Some(r) = row(auth, remote_id.parse().unwrap_or(0))? else { return Ok(None) };
    let page = r.read["progress_pages"].as_f64().unwrap_or(0.0);
    Ok(Some(Track {
        service: "hardcover".into(),
        remote_id: remote_id.into(),
        entry_id: r.id.to_string(),
        title: r.title,
        url: format!("{SITE}/{}", r.slug),
        status: parse_status(r.status_id),
        // Pages → chapter happens in the app, which knows the chapter count; until then the share in ‰.
        chapter: if r.pages > 0 { (page / r.pages as f64 * 1000.0).round() } else { 0.0 },
        total: if r.pages > 0 { 1000 } else { 0 },
        score: r.rating * 20.0,
        started: day(&r.read["started_at"]),
        finished: day(&r.read["finished_at"]),
        private: r.private,
    }))
}

fn date(d: &str) -> Value {
    if d.is_empty() { Value::Null } else { json!(d) }
}

pub fn save(auth: &Auth, t: &Track) -> TrackResult<Track> {
    let book: i64 = t.remote_id.parse().unwrap_or(0);
    let rating = if t.score > 0.0 { json!(((t.score / 10.0).round() / 2.0).clamp(0.5, 5.0)) } else { Value::Null };
    let object = json!({
        "status_id": status(t.status),
        "rating": rating,
        "privacy_setting_id": if t.private { 3 } else { 1 },
    });
    let existing = row(auth, book)?;
    let id = match &existing {
        Some(r) => {
            let m = format!("mutation {{ update_user_book(id: {}, object: {}) {{ id error }} }}", r.id, lit(&object));
            let d = q(auth, &m, json!({}))?;
            check(&d["update_user_book"])?;
            r.id
        }
        None => {
            let mut o = object.clone();
            o["book_id"] = json!(book);
            let d = q(auth, &format!("mutation {{ insert_user_book(object: {}) {{ id error }} }}", lit(&o)), json!({}))?;
            check(&d["insert_user_book"])?;
            d["insert_user_book"]["id"].as_i64().unwrap_or(0)
        }
    };
    // The status change starts or finishes a read on the server, sometimes a moment later: wait for it
    // rather than add a second read that the server's empty one would then hide. Then set dates and progress.
    let mut r = row(auth, book)?;
    for _ in 0..3 {
        if t.status == Status::Planning || r.as_ref().is_none_or(|r| !r.read.is_null()) {
            break;
        }
        std::thread::sleep(std::time::Duration::from_millis(700));
        r = row(auth, book)?;
    }
    if let Some(r) = r {
        let mut read = json!({ "started_at": date(&t.started), "finished_at": date(&t.finished) });
        if r.pages > 0 && t.total > 0 && t.chapter > 0.0 {
            let share = (t.chapter / t.total as f64).min(1.0);
            // Below the last page unless finished: reaching it would mark the book Read.
            let max = if t.status == Status::Completed { r.pages } else { (r.pages - 1).max(0) };
            read["progress_pages"] = json!(((share * r.pages as f64).round() as i64).min(max));
        }
        if let Some(read_id) = r.read["id"].as_i64().filter(|_| r.read["finished_at"].is_null() || t.status == Status::Completed) {
            let m = format!("mutation {{ update_user_book_read(id: {read_id}, object: {}) {{ id error }} }}", lit(&read));
            let d = q(auth, &m, json!({}))?;
            check(&d["update_user_book_read"])?;
        } else if t.status != Status::Planning {
            let m = format!(
                "mutation {{ insert_user_book_read(user_book_id: {}, user_book_read: {}) {{ id error }} }}",
                r.id,
                lit(&read)
            );
            let d = q(auth, &m, json!({}))?;
            check(&d["insert_user_book_read"])?;
        }
    }
    Ok(Track { entry_id: id.to_string(), ..t.clone() })
}

/// A JSON value as a GraphQL literal (object keys unquoted), so mutations don't name Hasura's input types.
fn lit(v: &Value) -> String {
    match v {
        Value::Object(m) => format!("{{{}}}", m.iter().map(|(k, v)| format!("{k}: {}", lit(v))).collect::<Vec<_>>().join(", ")),
        other => other.to_string(),
    }
}

fn check(v: &Value) -> TrackResult<()> {
    match v["error"].as_str().filter(|e| !e.is_empty()) {
        Some(e) => Err(TrackError::Net(format!("Hardcover: {e}"))),
        None => Ok(()),
    }
}

pub fn remove(auth: &Auth, t: &Track) -> TrackResult<()> {
    let id = match t.entry_id.parse::<i64>() {
        Ok(id) => Some(id),
        Err(_) => row(auth, t.remote_id.parse().unwrap_or(0))?.map(|r| r.id),
    };
    if let Some(id) = id {
        q(auth, "mutation($id: Int!) { delete_user_book(id: $id) { id } }", json!({ "id": id }))?;
    }
    Ok(())
}

/// [`fetch`] gives progress as a share in ‰ (`total` 1000); turn it into chapters of a novel with `chapters`.
pub fn to_chapters(t: &mut Track, chapters: u32) {
    if t.service == "hardcover" && t.total == 1000 && chapters > 0 {
        t.chapter = (t.chapter / 1000.0 * chapters as f64).round();
        t.total = chapters;
    }
}

#[test]
fn literal_has_bare_keys() {
    assert_eq!(lit(&json!({"status_id": 2, "started_at": "2026-01-03", "rating": null})), r#"{rating: null, started_at: "2026-01-03", status_id: 2}"#);
}
