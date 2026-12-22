//! Google Drive REST v3 in the app's hidden `appDataFolder` (scope `drive.appdata`): only Booktale can see these
//! files, and they don't count against what the person sees in Drive. The access token comes from the platform
//! (Android `AuthorizationClient`); nothing here signs in.

use std::sync::LazyLock;
use std::time::Duration;

use serde::Deserialize;

const API: &str = "https://www.googleapis.com/drive/v3/files";
const UPLOAD: &str = "https://www.googleapis.com/upload/drive/v3/files";
/// Sync files: `booktale-sync-<device id>.json.zst`.
pub const PREFIX: &str = "booktale-sync-";

pub(crate) static CLIENT: LazyLock<reqwest::blocking::Client> = LazyLock::new(|| {
    reqwest::blocking::Client::builder().timeout(Duration::from_secs(60)).build().expect("TLS backend available")
});

/// A Drive or Dropbox failure; the app words it with the service's name.
#[derive(Debug, PartialEq)]
pub enum CloudError {
    /// The token was refused: sign in again (7.33).
    SignIn,
    /// Offline, timed out, or the service had a problem; try later.
    Net(String),
    /// No space left.
    Full,
    /// Too many requests: the service asked to wait this many seconds.
    Busy(u64),
}

/// "Slow down": `Retry-After` when the service sends one, else 5 minutes; at most an hour.
pub(crate) fn busy(res: &reqwest::blocking::Response) -> CloudError {
    let secs = res.headers().get("retry-after").and_then(|v| v.to_str().ok()?.trim().parse::<u64>().ok());
    CloudError::Busy(secs.unwrap_or(300).clamp(30, 3600))
}

pub(crate) fn net(e: reqwest::Error) -> CloudError {
    CloudError::Net(if e.is_timeout() { "It took too long.".into() } else { e.to_string() })
}

/// A sync file in the cloud.
#[derive(Debug, Clone, Deserialize)]
pub struct CloudFile {
    pub id: String,
    pub name: String,
    /// Changes whenever the file does (Drive `version`, Dropbox `rev`): unchanged = nothing new to read.
    #[serde(default, alias = "rev")]
    pub version: String,
}

fn send(req: reqwest::blocking::RequestBuilder) -> Result<reqwest::blocking::Response, CloudError> {
    let res = req.send().map_err(net)?;
    match res.status().as_u16() {
        200..=299 => Ok(res),
        401 => Err(CloudError::SignIn),
        429 => Err(busy(&res)),
        403 => {
            let wait = busy(&res);
            let body = res.text().unwrap_or_default();
            if body.contains("storageQuotaExceeded") {
                Err(CloudError::Full)
            } else if body.contains("ateLimitExceeded") {
                Err(wait) // rateLimitExceeded / userRateLimitExceeded
            } else {
                Err(CloudError::Net("Drive answered 403.".into()))
            }
        }
        s => Err(CloudError::Net(format!("Drive answered {s}."))),
    }
}

pub(crate) fn json<T: serde::de::DeserializeOwned>(res: reqwest::blocking::Response) -> Result<T, CloudError> {
    let bytes = res.bytes().map_err(|e| CloudError::Net(e.to_string()))?;
    serde_json::from_slice(&bytes).map_err(|e| CloudError::Net(e.to_string()))
}

/// Every sync file in the app folder.
pub fn list(token: &str) -> Result<Vec<CloudFile>, CloudError> {
    #[derive(Deserialize)]
    struct Page {
        #[serde(default)]
        files: Vec<CloudFile>,
        #[serde(rename = "nextPageToken")]
        next: Option<String>,
    }
    let mut out = Vec::new();
    let mut next: Option<String> = None;
    loop {
        let mut q = vec![
            ("spaces", "appDataFolder".to_owned()),
            ("q", format!("name contains '{PREFIX}' and trashed = false")),
            ("fields", "nextPageToken,files(id,name,version)".into()),
            ("pageSize", "1000".into()),
        ];
        if let Some(t) = next.take() {
            q.push(("pageToken", t));
        }
        let page: Page = json(send(CLIENT.get(API).bearer_auth(token).query(&q))?)?;
        out.extend(page.files.into_iter().filter(|f| f.name.starts_with(PREFIX)));
        match page.next {
            Some(t) => next = Some(t),
            None => return Ok(out),
        }
    }
}

pub fn download(token: &str, id: &str) -> Result<Vec<u8>, CloudError> {
    let res = send(CLIENT.get(format!("{API}/{id}")).bearer_auth(token).query(&[("alt", "media")]))?;
    res.bytes().map(|b| b.to_vec()).map_err(|e| CloudError::Net(e.to_string()))
}

/// Replace file `id`, or create `name` in the app folder when `id` is None. Returns the file's id.
pub fn upload(token: &str, id: Option<&str>, name: &str, bytes: Vec<u8>) -> Result<String, CloudError> {
    #[derive(Deserialize)]
    struct Created {
        id: String,
    }
    let res = match id {
        Some(id) => send(
            CLIENT
                .patch(format!("{UPLOAD}/{id}"))
                .bearer_auth(token)
                .query(&[("uploadType", "media")])
                .header("Content-Type", "application/octet-stream")
                .body(bytes),
        )?,
        None => {
            // multipart/related: JSON metadata, then the file.
            let boundary = "booktale-sync-boundary-7c1e";
            let meta = serde_json::json!({ "name": name, "parents": ["appDataFolder"] });
            let mut body = format!(
                "--{boundary}\r\nContent-Type: application/json; charset=UTF-8\r\n\r\n{meta}\r\n--{boundary}\r\n\
                 Content-Type: application/octet-stream\r\n\r\n"
            )
            .into_bytes();
            body.extend(bytes);
            body.extend(format!("\r\n--{boundary}--").into_bytes());
            send(
                CLIENT
                    .post(UPLOAD)
                    .bearer_auth(token)
                    .query(&[("uploadType", "multipart"), ("fields", "id")])
                    .header("Content-Type", format!("multipart/related; boundary={boundary}"))
                    .body(body),
            )?
        }
    };
    if let Some(id) = id {
        return Ok(id.to_owned());
    }
    json::<Created>(res).map(|c| c.id)
}
