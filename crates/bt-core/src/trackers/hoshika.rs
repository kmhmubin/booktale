//! Hoshika (https://hoshika.app/developers): JSON API v1. OAuth 2 authorization code + PKCE S256 for a
//! confidential client (the token endpoint wants the client secret, refreshes too); access tokens last 24 hours,
//! refresh tokens 90 days. Redirects must be https, so sign-in lands on a static page that hands the code to
//! the app. Novels are `manga` entries with format LIGHT_NOVEL or NOVEL. Paths use the numeric `shortId`
//! (kept as remote_id); list writes use the media UUID (kept as entry_id). Scores are whole numbers 1–10;
//! no dates or private entries.

use serde_json::{Value, json};

use super::{Auth, CLIENT, Hit, Me, Status, Track, TrackError, TrackResult, detail, s, send, with_json, words};

const API: &str = "https://hoshika.app/api/v1";
const SITE: &str = "https://hoshika.app";
pub const TOKEN: &str = "https://hoshika.app/api/auth/oauth2/token";

fn status(s: Status) -> &'static str {
    match s {
        Status::Reading => "reading",
        Status::Planning => "plan_to_read",
        Status::Completed => "completed",
        Status::OnHold => "on_hold",
        Status::Dropped => "dropped",
        Status::Rereading => "rereading",
    }
}

fn parse_status(s: &str) -> Status {
    match s {
        "plan_to_read" => Status::Planning,
        "completed" => Status::Completed,
        "on_hold" => Status::OnHold,
        "dropped" => Status::Dropped,
        "rereading" => Status::Rereading,
        _ => Status::Reading,
    }
}

/// 0–100 → Hoshika's whole 1–10 (0 = no score).
fn score_out(score: f64) -> Value {
    if score <= 0.0 { Value::Null } else { json!(((score / 10.0).round() as i64).clamp(1, 10)) }
}

fn get(auth: &Auth, path: &str) -> TrackResult<Option<Value>> {
    let res = send(CLIENT.get(format!("{API}{path}")).bearer_auth(&auth.token), "Hoshika")?;
    if res.status().as_u16() == 404 {
        return Ok(None);
    }
    super::json(res).map(Some)
}

pub fn me(auth: &Auth) -> TrackResult<Me> {
    let v = get(auth, "/users/me")?.unwrap_or_default();
    let p = &v["profile"];
    let name = [s(&p["name"]), s(&p["username"])].into_iter().find(|n| !n.is_empty()).unwrap_or_default();
    Ok(Me { id: s(&p["username"]), name, scale: "10".into() })
}

fn title(m: &Value) -> String {
    ["titleLocalized", "titleEnglish", "title", "titleRomaji", "titleJapanese"]
        .into_iter()
        .map(|k| s(&m[k]))
        .find(|t| !t.is_empty())
        .unwrap_or_default()
}

fn hit(m: &Value) -> Hit {
    let id = s(&m["shortId"]);
    let year = m["startedPublishing"].as_str().map(|d| d.chars().take(4).collect::<String>()).unwrap_or_default();
    Hit {
        title: title(m),
        cover: s(&m["coverImage"]),
        detail: detail(&[&words(&s(&m["format"])), &year, &words(&s(&m["status"]))]),
        total: m["chapters"].as_u64().unwrap_or(0) as u32,
        url: format!("{SITE}/manga/{id}"),
        remote_id: id,
    }
}

fn is_novel(m: &Value) -> bool {
    matches!(m["format"].as_str(), Some("LIGHT_NOVEL" | "NOVEL"))
}

/// Light novels and novels first; the rest of the manga side only when there are none.
pub fn search(_auth: &Auth, query: &str) -> TrackResult<Vec<Hit>> {
    let url = reqwest::Url::parse_with_params(&format!("{API}/search"), &[("q", query), ("limit", "20")])
        .map_err(|e| TrackError::Net(e.to_string()))?;
    let v = super::json(send(CLIENT.get(url), "Hoshika")?)?;
    let all = v["manga"].as_array().cloned().unwrap_or_default();
    let novels: Vec<&Value> = all.iter().filter(|m| is_novel(m)).collect();
    let pick: Vec<&Value> = if novels.is_empty() { all.iter().collect() } else { novels };
    Ok(pick.into_iter().map(hit).collect())
}

/// The title page; with a token it carries the reader's entry as `viewer`.
fn page(auth: &Auth, remote_id: &str) -> TrackResult<Value> {
    get(auth, &format!("/manga/{remote_id}"))?
        .map(|v| v["manga"].clone())
        .ok_or_else(|| TrackError::Net("Hoshika doesn't have this title any more.".into()))
}

pub fn fetch(auth: &Auth, remote_id: &str) -> TrackResult<Option<Track>> {
    let m = page(auth, remote_id)?;
    let e = &m["viewer"];
    let Some(state) = e["status"].as_str() else { return Ok(None) };
    let h = hit(&m);
    Ok(Some(Track {
        service: "hoshika".into(),
        remote_id: remote_id.into(),
        entry_id: s(&m["id"]),
        title: h.title,
        url: h.url,
        status: parse_status(state),
        chapter: e["chaptersRead"].as_f64().unwrap_or(0.0),
        total: h.total,
        score: e["userScore"].as_f64().unwrap_or(0.0) * 10.0,
        ..Track::default()
    }))
}

/// Partial upsert by media UUID (looked up once, then kept as entry_id).
pub fn save(auth: &Auth, t: &Track) -> TrackResult<Track> {
    let media = if t.entry_id.is_empty() { s(&page(auth, &t.remote_id)?["id"]) } else { t.entry_id.clone() };
    let body = json!({
        "type": "manga",
        "mediaId": media,
        "status": status(t.status),
        "progress": t.chapter.max(0.0).floor() as i64,
        "userScore": score_out(t.score),
    });
    send(with_json(CLIENT.post(format!("{API}/library/entry")).bearer_auth(&auth.token), &body), "Hoshika")?;
    Ok(Track { entry_id: media, ..t.clone() })
}

pub fn remove(auth: &Auth, t: &Track) -> TrackResult<()> {
    let media = if t.entry_id.is_empty() { s(&page(auth, &t.remote_id)?["id"]) } else { t.entry_id.clone() };
    let body = json!({ "type": "manga", "mediaId": media });
    send(with_json(CLIENT.delete(format!("{API}/library/entry")).bearer_auth(&auth.token), &body), "Hoshika")?;
    Ok(())
}

#[test]
fn scores_are_whole_tenths() {
    assert_eq!(score_out(0.0), Value::Null);
    assert_eq!(score_out(85.0), json!(9));
    assert_eq!(score_out(4.0), json!(1));
    assert_eq!(score_out(100.0), json!(10));
}
