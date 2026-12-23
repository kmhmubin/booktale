//! MyAnimeList API v2 (https://myanimelist.net/apiconfig/references/api/v2). Sign-in is OAuth 2 with PKCE
//! `plain` only (the verifier is the challenge); tokens refresh. Light novels live under `manga` with
//! `media_type` `light_novel` or `novel`, so search keeps only those (Mihon does the opposite). Scores are 0–10.

use serde_json::Value;

use super::{Auth, CLIENT, Hit, Me, Status, Track, TrackResult, day, detail, json, s, send, words, year};

const API: &str = "https://api.myanimelist.net/v2";
pub const AUTHORIZE: &str = "https://myanimelist.net/v1/oauth2/authorize";
pub const TOKEN: &str = "https://myanimelist.net/v1/oauth2/token";
const FIELDS: &str = "id,title,num_chapters,main_picture,media_type,status,start_date";

fn status(s: Status) -> &'static str {
    match s {
        Status::Reading | Status::Rereading => "reading",
        Status::Planning => "plan_to_read",
        Status::Completed => "completed",
        Status::OnHold => "on_hold",
        Status::Dropped => "dropped",
    }
}

fn parse_status(s: &str, rereading: bool) -> Status {
    match s {
        _ if rereading => Status::Rereading,
        "plan_to_read" => Status::Planning,
        "completed" => Status::Completed,
        "on_hold" => Status::OnHold,
        "dropped" => Status::Dropped,
        _ => Status::Reading,
    }
}

fn get(auth: &Auth, url: &str) -> TrackResult<Option<Value>> {
    let res = send(CLIENT.get(url).bearer_auth(&auth.token), "MyAnimeList")?;
    if res.status().as_u16() == 404 {
        return Ok(None);
    }
    json(res).map(Some)
}

pub fn me(auth: &Auth) -> TrackResult<Me> {
    let v = get(auth, &format!("{API}/users/@me"))?.unwrap_or_default();
    Ok(Me { id: s(&v["id"]), name: s(&v["name"]), scale: "10".into() })
}

fn hit(n: &Value) -> Hit {
    let id = s(&n["id"]);
    Hit {
        title: s(&n["title"]),
        cover: s(&n["main_picture"]["large"]),
        detail: detail(&[&words(&s(&n["media_type"])), &year(&n["start_date"]), &words(&s(&n["status"]))]),
        total: n["num_chapters"].as_u64().unwrap_or(0) as u32,
        url: format!("https://myanimelist.net/manga/{id}"),
        remote_id: id,
    }
}

pub fn search(auth: &Auth, query: &str) -> TrackResult<Vec<Hit>> {
    if let Some(id) = query.strip_prefix("id:") {
        return Ok(get(auth, &format!("{API}/manga/{}?fields={FIELDS}", id.trim()))?.map(|n| vec![hit(&n)]).unwrap_or_default());
    }
    let q: String = query.chars().take(64).collect();
    let url = reqwest::Url::parse_with_params(
        &format!("{API}/manga"),
        &[("q", q.as_str()), ("limit", "50"), ("nsfw", "true"), ("fields", FIELDS)],
    )
    .map_err(|e| super::TrackError::Net(e.to_string()))?;
    let v = get(auth, url.as_str())?.unwrap_or_default();
    Ok(v["data"]
        .as_array()
        .map(|a| {
            a.iter()
                .map(|d| &d["node"])
                .filter(|n| n["media_type"].as_str().is_some_and(|m| m.contains("novel")))
                .map(hit)
                .collect()
        })
        .unwrap_or_default())
}

pub fn fetch(auth: &Auth, remote_id: &str) -> TrackResult<Option<Track>> {
    let url = format!("{API}/manga/{remote_id}?fields={FIELDS},my_list_status{{start_date,finish_date}}");
    let Some(n) = get(auth, &url)? else { return Ok(None) };
    let e = &n["my_list_status"];
    if e.is_null() {
        return Ok(None);
    }
    let h = hit(&n);
    Ok(Some(Track {
        service: "myanimelist".into(),
        remote_id: remote_id.into(),
        title: h.title,
        url: h.url,
        status: parse_status(e["status"].as_str().unwrap_or_default(), e["is_rereading"].as_bool().unwrap_or(false)),
        chapter: e["num_chapters_read"].as_f64().unwrap_or(0.0),
        total: h.total,
        score: e["score"].as_f64().unwrap_or(0.0) * 10.0,
        started: day(&e["start_date"]),
        finished: day(&e["finish_date"]),
        private: false,
        ..Track::default()
    }))
}

pub fn save(auth: &Auth, t: &Track) -> TrackResult<Track> {
    let score = ((t.score / 10.0).round() as i64).clamp(0, 10).to_string();
    let mut form = vec![
        ("status", status(t.status).to_owned()),
        ("is_rereading", (t.status == Status::Rereading).to_string()),
        ("score", score),
        ("num_chapters_read", (t.chapter as i64).to_string()),
    ];
    // MAL keeps a date until it's replaced; an empty value is refused, so only set ones are sent.
    if !t.started.is_empty() {
        form.push(("start_date", t.started.clone()));
    }
    if !t.finished.is_empty() {
        form.push(("finish_date", t.finished.clone()));
    }
    let url = format!("{API}/manga/{}/my_list_status", t.remote_id);
    send(CLIENT.patch(url).bearer_auth(&auth.token).form(&form), "MyAnimeList")?;
    Ok(t.clone())
}

pub fn remove(auth: &Auth, t: &Track) -> TrackResult<()> {
    let url = format!("{API}/manga/{}/my_list_status", t.remote_id);
    send(CLIENT.delete(url).bearer_auth(&auth.token), "MyAnimeList")?;
    Ok(())
}
