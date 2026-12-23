//! MangaBaka (https://mangabaka.org/developers, OpenAPI at /api.json), ported from Mihon's tracker. OAuth 2
//! authorization code + PKCE S256; access tokens last 7 days and refresh tokens rotate (a reused one revokes
//! everything, so the app refreshes one at a time). Search keeps `type=novel`. Ratings are 0–100 in the step
//! from the reader's profile. Data is CC BY-NC-SA 4.0: the app credits MangaBaka and links each series.

use serde_json::{Value, json};

use super::{Auth, CLIENT, Hit, Me, Status, Track, TrackResult, day, detail, s, send, words, year};

const API: &str = "https://api.mangabaka.org";
const SITE: &str = "https://mangabaka.org";
pub const AUTHORIZE: &str = "https://mangabaka.org/auth/oauth2/authorize";
pub const TOKEN: &str = "https://mangabaka.org/auth/oauth2/token";
pub const SCOPES: &str = "openid library.read library.write offline_access";

fn status(s: Status) -> &'static str {
    match s {
        Status::Reading => "reading",
        Status::Planning => "plan_to_read",
        Status::Completed => "completed",
        Status::OnHold => "paused",
        Status::Dropped => "dropped",
        Status::Rereading => "rereading",
    }
}

fn parse_status(s: &str) -> Status {
    match s {
        "plan_to_read" | "considering" => Status::Planning,
        "completed" => Status::Completed,
        "paused" => Status::OnHold,
        "dropped" => Status::Dropped,
        "rereading" => Status::Rereading,
        _ => Status::Reading,
    }
}

fn get(auth: &Auth, path: &str) -> TrackResult<Option<Value>> {
    let res = send(CLIENT.get(format!("{API}{path}")).bearer_auth(&auth.token), "MangaBaka")?;
    if res.status().as_u16() == 404 {
        return Ok(None);
    }
    super::json(res).map(|v| Some(v["data"].clone()))
}

pub fn me(auth: &Auth) -> TrackResult<Me> {
    let v = get(auth, "/v1/my/profile")?.unwrap_or_default();
    let step = v["rating_steps"].as_u64().unwrap_or(1);
    let name = [&v["nickname"], &v["preferred_username"], &v["id"]].into_iter().map(s).find(|n| !n.is_empty());
    Ok(Me { id: s(&v["id"]), name: name.unwrap_or_default(), scale: format!("step:{step}") })
}

/// The title to show: English, then romanised Japanese, Japanese, Korean…, preferring the primary one.
fn title(item: &Value) -> String {
    let titles = item["titles"].as_array().cloned().unwrap_or_default();
    for lang in ["en", "ja-Latn", "ja", "ko-Latn", "ko", "zh-Latn", "zh"] {
        let best = titles.iter().filter(|t| t["language"] == lang).min_by_key(|t| {
            let traits = t["traits"].as_array().cloned().unwrap_or_default();
            if t["is_primary"].as_bool() == Some(true) {
                0
            } else if traits.iter().any(|x| x == "official") {
                1
            } else if traits.iter().any(|x| x == "native") {
                2
            } else {
                3
            }
        });
        if let Some(b) = best {
            return s(&b["title"]);
        }
    }
    titles.first().map(|t| s(&t["title"])).filter(|t| !t.is_empty()).unwrap_or_else(|| s(&item["title"]))
}

fn hit(item: &Value) -> Hit {
    let id = s(&item["id"]);
    Hit {
        title: title(item),
        cover: s(&item["cover"]["x250"]["x1"]),
        detail: detail(&[&words(&s(&item["type"])), &year(&item["published"]["start_date"]), &words(&s(&item["status"]))]),
        total: item["total_chapters"].as_str().and_then(|c| c.parse().ok()).or(item["total_chapters"].as_u64().map(|c| c as u32)).unwrap_or(0),
        url: format!("{SITE}/{id}"),
        remote_id: id,
    }
}

pub fn search(auth: &Auth, query: &str) -> TrackResult<Vec<Hit>> {
    if let Some(id) = query.strip_prefix("id:") {
        return Ok(get(auth, &format!("/v1/series/{}", id.trim()))?.map(|i| vec![hit(&i)]).unwrap_or_default());
    }
    let url = reqwest::Url::parse_with_params(&format!("{API}/v1/series/search"), &[("q", query), ("type", "novel")])
        .map_err(|e| super::TrackError::Net(e.to_string()))?;
    let v = super::json(send(CLIENT.get(url), "MangaBaka")?)?;
    Ok(v["data"].as_array().map(|a| a.iter().map(hit).collect()).unwrap_or_default())
}

pub fn fetch(auth: &Auth, remote_id: &str) -> TrackResult<Option<Track>> {
    let Some(e) = get(auth, &format!("/v1/my/library/{remote_id}"))? else { return Ok(None) };
    let h = get(auth, &format!("/v1/series/{remote_id}"))?.map(|i| hit(&i)).unwrap_or_default();
    Ok(Some(Track {
        service: "mangabaka".into(),
        remote_id: remote_id.into(),
        title: h.title,
        url: format!("{SITE}/{remote_id}"),
        status: parse_status(e["state"].as_str().unwrap_or_default()),
        chapter: e["progress_chapter"].as_f64().unwrap_or(0.0),
        total: h.total,
        score: e["rating"].as_f64().unwrap_or(0.0),
        started: day(&e["start_date"]),
        finished: day(&e["finish_date"]),
        private: e["is_private"].as_bool().unwrap_or(false),
        ..Track::default()
    }))
}

fn or_null(s: &str) -> Value {
    if s.is_empty() { Value::Null } else { json!(s) }
}

/// PUT updates an entry, POST adds one; try the update first and add on 404 (one round trip when linked).
pub fn save(auth: &Auth, t: &Track) -> TrackResult<Track> {
    let body = json!({
        "state": status(t.status),
        "is_private": t.private,
        "progress_chapter": if t.chapter > 0.0 { json!(t.chapter) } else { Value::Null },
        "rating": if t.score > 0.0 { json!((t.score.round() as i64).clamp(0, 100)) } else { Value::Null },
        "start_date": or_null(&t.started),
        "finish_date": or_null(&t.finished),
    });
    let url = format!("{API}/v1/my/library/{}", t.remote_id);
    let res = send(super::with_json(CLIENT.put(&url).bearer_auth(&auth.token), &body), "MangaBaka")?;
    if res.status().as_u16() == 404 {
        let res = send(super::with_json(CLIENT.post(&url).bearer_auth(&auth.token), &body), "MangaBaka")?;
        if res.status().as_u16() == 404 {
            return Err(super::TrackError::Net("MangaBaka doesn't have this series any more.".into()));
        }
    }
    Ok(t.clone())
}

pub fn remove(auth: &Auth, t: &Track) -> TrackResult<()> {
    send(CLIENT.delete(format!("{API}/v1/my/library/{}", t.remote_id)).bearer_auth(&auth.token), "MangaBaka")?;
    Ok(())
}
