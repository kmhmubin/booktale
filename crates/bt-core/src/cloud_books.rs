//! Books in the reader's own Dropbox or OneDrive: list folders and download files, nothing else. Sign-in is OAuth 2
//! PKCE through the browser, with read-only scopes, apart from Sync's Dropbox (which only sees its own app folder).

use std::path::Path;

use serde::Deserialize;

use crate::drive::{CLIENT, CloudError, json, net};
use crate::dropbox;

const MS_TOKEN: &str = "https://login.microsoftonline.com/common/oauth2/v2.0/token";
const GRAPH: &str = "https://graph.microsoft.com/v1.0/me/drive";
const MS_SCOPE: &str = "Files.Read offline_access";

/// A folder, or a file Booktale can open.
#[derive(Debug, Clone, PartialEq)]
pub struct CloudItem {
    /// What to list or download next.
    pub id: String,
    pub name: String,
    pub folder: bool,
    /// Files: "EPUB", "PDF" or "TXT".
    pub format: String,
    pub size: u64,
    /// Folders: how much is inside, when the service says.
    pub count: Option<u32>,
}

fn item(id: String, name: String, folder: bool, size: u64, count: Option<u32>) -> Option<CloudItem> {
    let (stem, end) = name.rsplit_once('.').unwrap_or((&name, ""));
    let format = end.to_uppercase();
    if folder {
        return Some(CloudItem { id, name, folder, format: String::new(), size, count });
    }
    ["EPUB", "PDF", "TXT"].contains(&format.as_str()).then(|| CloudItem { id, name: stem.to_owned(), folder, format, size, count })
}

fn ms(req: reqwest::blocking::RequestBuilder) -> Result<reqwest::blocking::Response, CloudError> {
    let res = req.send().map_err(net)?;
    match res.status().as_u16() {
        200..=299 => Ok(res),
        401 => Err(CloudError::SignIn),
        400 if res.url().as_str() == MS_TOKEN => Err(CloudError::SignIn),
        429 => Err(crate::drive::busy(&res)),
        s => Err(CloudError::Net(format!("OneDrive answered {s}."))),
    }
}

#[derive(Deserialize)]
struct Tokens {
    access_token: String,
    #[serde(default)]
    refresh_token: Option<String>,
}

/// The code from the browser → a refresh token to keep (sealed) on the device.
pub fn connect(service: &str, key: &str, code: &str, verifier: &str, redirect: &str) -> Result<String, CloudError> {
    if service == "dropbox" {
        return dropbox::connect(key, code, verifier, redirect);
    }
    let form = [
        ("grant_type", "authorization_code"),
        ("code", code),
        ("code_verifier", verifier),
        ("client_id", key),
        ("redirect_uri", redirect),
        ("scope", MS_SCOPE),
    ];
    let t: Tokens = json(ms(CLIENT.post(MS_TOKEN).form(&form))?)?;
    t.refresh_token.ok_or_else(|| CloudError::Net("OneDrive didn’t keep the sign-in.".into()))
}

/// An access token for a few calls, and the refresh token to keep from now on (Microsoft swaps it each time).
pub fn access(service: &str, key: &str, refresh: &str) -> Result<(String, String), CloudError> {
    if service == "dropbox" {
        return Ok((dropbox::access(key, refresh)?, refresh.to_owned()));
    }
    let form = [("grant_type", "refresh_token"), ("refresh_token", refresh), ("client_id", key), ("scope", MS_SCOPE)];
    let t: Tokens = json(ms(CLIENT.post(MS_TOKEN).form(&form))?)?;
    Ok((t.access_token, t.refresh_token.unwrap_or_else(|| refresh.to_owned())))
}

/// What's in a folder ("" = the top): folders first, then books, by name.
pub fn list(service: &str, token: &str, folder: &str) -> Result<Vec<CloudItem>, CloudError> {
    let mut out = if service == "dropbox" { list_dropbox(token, folder)? } else { list_onedrive(token, folder)? };
    out.sort_by_cached_key(|i| (!i.folder, i.name.to_lowercase()));
    Ok(out)
}

fn list_dropbox(token: &str, folder: &str) -> Result<Vec<CloudItem>, CloudError> {
    let mut out = Vec::new();
    let mut page = dropbox::folder(token, serde_json::json!({ "path": folder }), false)?;
    loop {
        out.extend(from_dropbox(&page));
        if page["has_more"] != true {
            return Ok(out);
        }
        page = dropbox::folder(token, serde_json::json!({ "cursor": page["cursor"] }), true)?;
    }
}

fn from_dropbox(page: &serde_json::Value) -> Vec<CloudItem> {
    let s = |v: &serde_json::Value| v.as_str().unwrap_or_default().to_owned();
    page["entries"]
        .as_array()
        .into_iter()
        .flatten()
        .filter_map(|e| item(s(&e["id"]), s(&e["name"]), e[".tag"] == "folder", e["size"].as_u64().unwrap_or(0), None))
        .collect()
}

fn list_onedrive(token: &str, folder: &str) -> Result<Vec<CloudItem>, CloudError> {
    let at = if folder.is_empty() { "root".to_owned() } else { format!("items/{folder}") };
    let mut url = format!("{GRAPH}/{at}/children?$select=id,name,size,folder,file&$top=200");
    let mut out = Vec::new();
    loop {
        let page: serde_json::Value = json(ms(CLIENT.get(&url).bearer_auth(token))?)?;
        out.extend(from_onedrive(&page));
        // The token goes to Microsoft's own address only.
        match page["@odata.nextLink"].as_str().filter(|n| n.starts_with("https://graph.microsoft.com/")) {
            Some(next) => url = next.to_owned(),
            None => return Ok(out),
        }
    }
}

fn from_onedrive(page: &serde_json::Value) -> Vec<CloudItem> {
    let s = |v: &serde_json::Value| v.as_str().unwrap_or_default().to_owned();
    page["value"]
        .as_array()
        .into_iter()
        .flatten()
        .filter_map(|e| {
            let count = e["folder"]["childCount"].as_u64().map(|n| n as u32);
            item(s(&e["id"]), s(&e["name"]), e["folder"].is_object(), e["size"].as_u64().unwrap_or(0), count)
        })
        .collect()
}

/// Download a file; [crate::catalog::progress] of its id says how far it is.
pub fn download(service: &str, token: &str, id: &str, size: u64, to: &Path) -> Result<(), CloudError> {
    let long = std::time::Duration::from_secs(1800);
    let res = if service == "dropbox" {
        dropbox::open(token, id, long)?
    } else {
        ms(CLIENT.get(format!("{GRAPH}/items/{id}/content")).bearer_auth(token).timeout(long))?
    };
    crate::catalog::save(id, res, Some(size), to).map_err(|e| {
        let _ = std::fs::remove_file(to);
        CloudError::Net(e.to_string())
    })
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn only_folders_and_books_are_listed() {
        let d = from_dropbox(&serde_json::json!({ "entries": [
            { ".tag": "folder", "id": "id:1", "name": "Sci.fi" },
            { ".tag": "file", "id": "id:2", "name": "Emma.v2.EPUB", "size": 10 },
            { ".tag": "file", "id": "id:3", "name": "holiday.jpg", "size": 10 },
        ]}));
        assert_eq!(d.iter().map(|i| (i.name.as_str(), i.format.as_str())).collect::<Vec<_>>(), [("Sci.fi", ""), ("Emma.v2", "EPUB")]);
        let o = from_onedrive(&serde_json::json!({ "value": [
            { "id": "a", "name": "Novels", "size": 9, "folder": { "childCount": 4 } },
            { "id": "b", "name": "notes.txt", "size": 9, "file": {} },
        ]}));
        assert_eq!((o[0].count, o[1].format.as_str()), (Some(4), "TXT"));
    }
}
