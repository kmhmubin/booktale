//! Dropbox API v2 in the app's own folder (`Apps/Booktale`, an "App folder" app): the same sync files as Google
//! Drive (drive.rs). Sign-in is OAuth 2 PKCE with offline access, so there is no app secret: the app key and a
//! refresh token are all it needs. The browser part runs on the platform; this exchanges and refreshes tokens.

use serde::Deserialize;

use crate::drive::{CLIENT, CloudError, CloudFile, PREFIX, json, net};

const AUTH: &str = "https://api.dropboxapi.com/oauth2/token";
const API: &str = "https://api.dropboxapi.com/2/files";
const CONTENT: &str = "https://content.dropboxapi.com/2/files";

fn send(req: reqwest::blocking::RequestBuilder) -> Result<reqwest::blocking::Response, CloudError> {
    let res = req.send().map_err(net)?;
    match res.status().as_u16() {
        200..=299 => Ok(res),
        401 => Err(CloudError::SignIn),
        429 => Err(crate::drive::busy(&res)),
        // A refused or revoked refresh token.
        400 if res.url().as_str() == AUTH => Err(CloudError::SignIn),
        409 if res.text().unwrap_or_default().contains("insufficient_space") => Err(CloudError::Full),
        s => Err(CloudError::Net(format!("Dropbox answered {s}."))),
    }
}

#[derive(Deserialize)]
struct Tokens {
    access_token: String,
    #[serde(default)]
    refresh_token: Option<String>,
}

/// Finish sign-in: the code from the redirect → a refresh token to keep (sealed) on the device.
pub fn connect(key: &str, code: &str, verifier: &str, redirect: &str) -> Result<String, CloudError> {
    let form = [
        ("grant_type", "authorization_code"),
        ("code", code),
        ("code_verifier", verifier),
        ("client_id", key),
        ("redirect_uri", redirect),
    ];
    let t: Tokens = json(send(CLIENT.post(AUTH).form(&form))?)?;
    t.refresh_token.ok_or_else(|| CloudError::Net("Dropbox didn’t keep the sign-in.".into()))
}

/// A short-lived access token from the refresh token.
pub fn access(key: &str, refresh: &str) -> Result<String, CloudError> {
    let form = [("grant_type", "refresh_token"), ("refresh_token", refresh), ("client_id", key)];
    Ok(json::<Tokens>(send(CLIENT.post(AUTH).form(&form))?)?.access_token)
}

/// Every sync file in the app folder.
pub fn list(token: &str) -> Result<Vec<CloudFile>, CloudError> {
    #[derive(Deserialize)]
    struct Page {
        entries: Vec<CloudFile>,
        has_more: bool,
        cursor: String,
    }
    let mut out = Vec::new();
    let mut page: Page = json(send(post_json(format!("{API}/list_folder"), token, serde_json::json!({ "path": "" })))?)?;
    loop {
        out.extend(page.entries.into_iter().filter(|f| f.name.starts_with(PREFIX)));
        if !page.has_more {
            return Ok(out);
        }
        let next = serde_json::json!({ "cursor": page.cursor });
        page = json(send(post_json(format!("{API}/list_folder/continue"), token, next))?)?;
    }
}

/// One page of a folder as Dropbox sends it (the reader's own books, cloud_books.rs).
pub(crate) fn folder(token: &str, ask: serde_json::Value, more: bool) -> Result<serde_json::Value, CloudError> {
    let url = format!("{API}/list_folder{}", if more { "/continue" } else { "" });
    json(send(post_json(url, token, ask))?)
}

pub(crate) fn open(token: &str, id: &str, wait: std::time::Duration) -> Result<reqwest::blocking::Response, CloudError> {
    let arg = serde_json::json!({ "path": id }).to_string();
    send(CLIENT.post(format!("{CONTENT}/download")).timeout(wait).bearer_auth(token).header("Dropbox-API-Arg", arg))
}

pub fn download(token: &str, id: &str) -> Result<Vec<u8>, CloudError> {
    let res = open(token, id, std::time::Duration::from_secs(60))?;
    res.bytes().map(|b| b.to_vec()).map_err(net)
}

/// Write `name` in the app folder, replacing it. Returns its id.
pub fn upload(token: &str, name: &str, bytes: Vec<u8>) -> Result<String, CloudError> {
    let arg = serde_json::json!({ "path": format!("/{name}"), "mode": "overwrite", "mute": true }).to_string();
    let res = send(
        CLIENT
            .post(format!("{CONTENT}/upload"))
            .bearer_auth(token)
            .header("Dropbox-API-Arg", arg)
            .header("Content-Type", "application/octet-stream")
            .body(bytes),
    )?;
    Ok(json::<CloudFile>(res)?.id)
}

/// A JSON POST (reqwest's `json` feature is off).
fn post_json(url: String, token: &str, v: serde_json::Value) -> reqwest::blocking::RequestBuilder {
    CLIENT.post(url).bearer_auth(token).header("Content-Type", "application/json").body(v.to_string())
}
