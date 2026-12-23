//! AniList (GraphQL, https://docs.anilist.co). Sign-in is the implicit grant: the year-long token arrives in the
//! redirect's fragment, so there's no exchange or refresh. Light novels are `type: MANGA, format: NOVEL`.
//! Scores go through `scoreRaw` (0–100) whatever format the reader picked.

use serde_json::{Value, json};

use super::{Auth, Hit, Me, Status, Track, TrackResult, detail, from_fuzzy, graphql, s, to_fuzzy, words};

const API: &str = "https://graphql.anilist.co";
pub const AUTHORIZE: &str = "https://anilist.co/api/v2/oauth/authorize";

fn q(auth: &Auth, query: &str, vars: Value) -> TrackResult<Value> {
    graphql(API, "AniList", Some(&auth.token), query, vars)
}

fn status(s: Status) -> &'static str {
    match s {
        Status::Reading => "CURRENT",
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
    let d = q(auth, "query { Viewer { id name mediaListOptions { scoreFormat } } }", json!({}))?;
    let v = &d["Viewer"];
    let scale = match v["mediaListOptions"]["scoreFormat"].as_str().unwrap_or("POINT_10") {
        "POINT_100" => "100",
        "POINT_10_DECIMAL" => "10.5",
        "POINT_5" => "5",
        "POINT_3" => "3",
        _ => "10",
    };
    Ok(Me { id: s(&v["id"]), name: s(&v["name"]), scale: scale.into() })
}

const MEDIA: &str = "id title { userPreferred } coverImage { large } format status chapters startDate { year } siteUrl";

fn hit(m: &Value) -> Hit {
    Hit {
        remote_id: s(&m["id"]),
        title: s(&m["title"]["userPreferred"]),
        cover: s(&m["coverImage"]["large"]),
        detail: detail(&["Light Novel", &s(&m["startDate"]["year"]), &words(&s(&m["status"]))]),
        total: m["chapters"].as_u64().unwrap_or(0) as u32,
        url: s(&m["siteUrl"]),
    }
}

pub fn search(auth: &Auth, query: &str) -> TrackResult<Vec<Hit>> {
    let gql = format!(
        "query($q: String) {{ Page(perPage: 25) {{ media(search: $q, type: MANGA, format_in: [NOVEL]) {{ {MEDIA} }} }} }}"
    );
    let d = q(auth, &gql, json!({ "q": query }))?;
    Ok(d["Page"]["media"].as_array().map(|a| a.iter().map(hit).collect()).unwrap_or_default())
}

pub fn fetch(auth: &Auth, remote_id: &str) -> TrackResult<Option<Track>> {
    let id: i64 = remote_id.parse().unwrap_or(0);
    let gql = format!(
        "query($id: Int) {{ Media(id: $id) {{ {MEDIA} mediaListEntry {{ id status progress score(format: POINT_100)
         private startedAt {{ year month day }} completedAt {{ year month day }} }} }} }}"
    );
    // mediaListEntry is the signed-in reader's own entry (AniList rejects unused variables).
    let d = q(auth, &gql, json!({ "id": id }))?;
    let m = &d["Media"];
    let e = &m["mediaListEntry"];
    if e.is_null() {
        return Ok(None);
    }
    let h = hit(m);
    Ok(Some(Track {
        service: "anilist".into(),
        remote_id: remote_id.into(),
        entry_id: s(&e["id"]),
        title: h.title,
        url: h.url,
        status: parse_status(e["status"].as_str().unwrap_or_default()),
        chapter: e["progress"].as_f64().unwrap_or(0.0),
        total: h.total,
        score: e["score"].as_f64().unwrap_or(0.0),
        started: from_fuzzy(&e["startedAt"]),
        finished: from_fuzzy(&e["completedAt"]),
        private: e["private"].as_bool().unwrap_or(false),
    }))
}

pub fn save(auth: &Auth, t: &Track) -> TrackResult<Track> {
    let gql = "mutation($m: Int, $st: MediaListStatus, $p: Int, $sc: Int, $pr: Boolean, $s: FuzzyDateInput, $c: FuzzyDateInput) {
        SaveMediaListEntry(mediaId: $m, status: $st, progress: $p, scoreRaw: $sc, private: $pr, startedAt: $s, completedAt: $c) {
        id media { title { userPreferred } } } }";
    let d = q(
        auth,
        gql,
        json!({
            "m": t.remote_id.parse::<i64>().unwrap_or(0),
            "st": status(t.status),
            "p": t.chapter as i64,
            "sc": t.score.round() as i64,
            "pr": t.private,
            "s": to_fuzzy(&t.started),
            "c": to_fuzzy(&t.finished),
        }),
    )?;
    let e = &d["SaveMediaListEntry"];
    Ok(Track { entry_id: s(&e["id"]), title: s(&e["media"]["title"]["userPreferred"]), ..t.clone() })
}

pub fn remove(auth: &Auth, t: &Track) -> TrackResult<()> {
    let id = if t.entry_id.is_empty() { fetch(auth, &t.remote_id)?.map(|e| e.entry_id) } else { Some(t.entry_id.clone()) };
    if let Some(id) = id.and_then(|i| i.parse::<i64>().ok()) {
        q(auth, "mutation($id: Int) { DeleteMediaListEntry(id: $id) { deleted } }", json!({ "id": id }))?;
    }
    Ok(())
}
