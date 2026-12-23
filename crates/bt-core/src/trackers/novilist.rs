//! NoviList public API v1 (https://novilist.co/developers): GraphQL. OAuth 2.1 authorization code + PKCE S256;
//! the token lasts a year and there is no refresh, so an expired one means signing in again. Its reading list
//! works like AniList's (`saveReadingListEntry`, `scoreRaw` 0–100, fuzzy dates). There is no delete in v1.

use serde_json::{Value, json};

use super::{Auth, Hit, Me, Status, Track, TrackResult, detail, from_fuzzy, graphql, s, to_fuzzy, words};

const API: &str = "https://api.novilist.co/api/v1/graphql";
pub const AUTHORIZE: &str = "https://api.novilist.co/api/v1/oauth/authorize";
pub const TOKEN: &str = "https://api.novilist.co/api/v1/oauth/token";
pub const SCOPES: &str = "user:read readinglist:read readinglist:write catalog:read";
const SITE: &str = "https://novilist.co";

fn q(auth: &Auth, query: &str, vars: Value) -> TrackResult<Value> {
    graphql(API, "NoviList", Some(&auth.token), query, vars)
}

fn status(s: Status) -> &'static str {
    match s {
        Status::Reading => "READING",
        Status::Planning => "PLANNING",
        Status::Completed => "COMPLETED",
        Status::OnHold => "PAUSED",
        Status::Dropped => "DROPPED",
        Status::Rereading => "REPEATING",
    }
}

fn parse_status(s: &str) -> Status {
    match s {
        "PLANNING" => Status::Planning,
        "COMPLETED" => Status::Completed,
        "PAUSED" => Status::OnHold,
        "DROPPED" => Status::Dropped,
        "REPEATING" => Status::Rereading,
        _ => Status::Reading,
    }
}

pub fn me(auth: &Auth) -> TrackResult<Me> {
    let d = q(auth, "query { viewer { id name displayName } }", json!({}))?;
    let v = &d["viewer"];
    let name = [s(&v["displayName"]), s(&v["name"])].into_iter().find(|n| !n.is_empty()).unwrap_or_default();
    Ok(Me { id: s(&v["id"]), name, scale: "10.5".into() })
}

const NOVEL: &str = "id title { english romanized native } coverImage { medium } status format year originalChapters siteUrl";

fn hit(n: &Value) -> Hit {
    let t = &n["title"];
    let title = [s(&t["english"]), s(&t["romanized"]), s(&t["native"])].into_iter().find(|x| !x.is_empty());
    let id = s(&n["id"]);
    let url = s(&n["siteUrl"]);
    Hit {
        title: title.unwrap_or_default(),
        cover: s(&n["coverImage"]["medium"]),
        detail: detail(&[&words(&s(&n["format"])), &s(&n["year"]), &words(&s(&n["status"]))]),
        total: n["originalChapters"].as_u64().unwrap_or(0) as u32,
        url: if url.is_empty() { format!("{SITE}/novel/{id}") } else { url },
        remote_id: id,
    }
}

pub fn search(auth: &Auth, query: &str) -> TrackResult<Vec<Hit>> {
    let gql = format!("query($q: String) {{ searchNovels(query: $q, first: 25) {{ nodes {{ {NOVEL} }} }} }}");
    let d = q(auth, &gql, json!({ "q": query }))?;
    Ok(d["searchNovels"]["nodes"].as_array().map(|a| a.iter().map(hit).collect()).unwrap_or_default())
}

pub fn fetch(auth: &Auth, remote_id: &str) -> TrackResult<Option<Track>> {
    let gql = format!(
        "query($id: ID!) {{ novel(id: $id) {{ {NOVEL} readingListEntry {{ id status progress scoreRaw: score private
         startedAt {{ year month day }} completedAt {{ year month day }} }} }} }}"
    );
    let d = q(auth, &gql, json!({ "id": remote_id }))?;
    let n = &d["novel"];
    let e = &n["readingListEntry"];
    if e.is_null() {
        return Ok(None);
    }
    let h = hit(n);
    Ok(Some(Track {
        service: "novilist".into(),
        remote_id: remote_id.into(),
        entry_id: s(&e["id"]),
        title: h.title,
        url: h.url,
        status: parse_status(e["status"].as_str().unwrap_or_default()),
        chapter: e["progress"].as_f64().unwrap_or(0.0),
        total: h.total,
        // `score` is 0–10.
        score: e["scoreRaw"].as_f64().unwrap_or(0.0) * 10.0,
        started: from_fuzzy(&e["startedAt"]),
        finished: from_fuzzy(&e["completedAt"]),
        private: e["private"].as_bool().unwrap_or(false),
    }))
}

pub fn save(auth: &Auth, t: &Track) -> TrackResult<Track> {
    let gql = "mutation($n: ID, $st: ReadingListEntryStatus, $p: Int, $sc: Float, $pr: Boolean,
        $s: CreateFuzzyDateInput, $c: CreateFuzzyDateInput) {
        saveReadingListEntry(novelId: $n, status: $st, progress: $p, score: $sc, private: $pr, startedAt: $s,
        completedAt: $c) { id } }";
    let d = q(
        auth,
        gql,
        json!({
            "n": t.remote_id,
            "st": status(t.status),
            "p": t.chapter as i64,
            "sc": t.score / 10.0,
            "pr": t.private,
            "s": to_fuzzy(&t.started),
            "c": to_fuzzy(&t.finished),
        }),
    )?;
    Ok(Track { entry_id: s(&d["saveReadingListEntry"]["id"]), ..t.clone() })
}
