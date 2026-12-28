//! Extensions (spec §9.1, Figma 5.27–5.36, 5.55–5.59): repositories publish `index.json` listing source plugins;
//! an index may name its owner's `key` and is then signed (`index.json.sig`, Ed25519 over the exact bytes). Every plugin's bytes must match its
//! `sha256`. Installed plugins and repositories are kept in settings group `extensions`.

use std::collections::BTreeMap;

use ed25519_dalek::{Signature, Signer, SigningKey, VerifyingKey};
use serde::{Deserialize, Serialize};
use sha2::{Digest, Sha256};

use crate::net::Url;
use crate::storage::{Error, Store, hex};

/// The plugin API this app provides (bootstrap.js: `bt.http.render`, `bt.http.jsonPage`, …). A plugin that uses
/// something newer sets `api` to the version that added it; older apps then don't offer it. Bump this with every
/// new host function plugins can call. 2: `bt.http.send`, `bt.http.cookie`, `bt.needSignIn`, `fetchList` (26 Dec 2026).
pub const PLUGIN_API: u32 = 2;

/// A repository's `index.json`.
#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
pub struct Index {
    pub name: String,
    /// The owner's public key (hex Ed25519) when the index is signed.
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub key: Option<String>,
    pub plugins: Vec<Entry>,
}

/// One plugin in an index. `url` is relative to the index (or absolute).
#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
pub struct Entry {
    pub id: String,
    pub name: String,
    pub lang: String,
    pub version: String,
    pub url: String,
    pub sha256: String,
    pub base_url: String,
    #[serde(default)]
    pub allowed_domains: Vec<String>,
    /// Mostly adult (18+) fiction.
    #[serde(default)]
    pub nsfw: bool,
    /// The site's logo (PNG), relative to the index like `url`.
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub icon: Option<String>,
    /// The [PLUGIN_API] version the plugin needs; 1 when the index doesn't say.
    #[serde(default = "api_one", skip_serializing_if = "is_api_one")]
    pub api: u32,
    /// One line for the Updates row ("Fixes chapter loading").
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub changes: Option<String>,
}

fn api_one() -> u32 {
    1
}

fn is_api_one(v: &u32) -> bool {
    *v == 1
}

/// An installed plugin. Off (`trusted` false) until the user reviews it (5.36): from a repository they haven't
/// trusted, or an update that reaches new domains.
#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
pub struct Installed {
    pub entry: Entry,
    /// Index URL of the repository it came from.
    pub repo: String,
    pub code: String,
    pub trusted: bool,
}

#[derive(Debug, Clone, Default, PartialEq, Serialize, Deserialize)]
pub struct Repo {
    /// Index URL.
    pub url: String,
    pub trusted: bool,
    /// Set only in libraries from early versions, for the repository those came with; the app drops it.
    #[serde(default)]
    pub official: bool,
    /// Last index fetched.
    pub index: Option<Index>,
    /// The key it signed with when first seen. From then on only an index signed with it is taken.
    #[serde(default)]
    pub key: Option<String>,
    /// It now answers with another key, or none: nothing comes from it until the user trusts it again.
    #[serde(default)]
    pub key_changed: bool,
    /// Turned off by the user: not asked, and its sources aren't offered or updated.
    #[serde(default)]
    pub off: bool,
}

impl Repo {
    /// Sources and updates may come from it.
    pub fn in_use(&self) -> bool {
        !self.off && !self.key_changed
    }
}

#[derive(Debug, Clone, Default, PartialEq, Serialize, Deserialize)]
#[serde(default)]
pub struct State {
    pub installed: BTreeMap<String, Installed>,
    pub repos: Vec<Repo>,
}

impl Store {
    pub fn extensions(&self) -> Result<State, Error> {
        self.group("extensions")
    }

    pub fn set_extensions(&self, s: &State) -> Result<(), Error> {
        self.set_group("extensions", s)
    }
}

pub fn sha256_hex(bytes: &[u8]) -> String {
    hex(&Sha256::digest(bytes))
}

/// Why an index wasn't taken.
#[derive(Debug, Clone, PartialEq)]
pub enum Refused {
    /// Signed with another key than the repository's, or no longer signed.
    OtherKey,
    /// It names a key its signature doesn't fit. Also seen for a few minutes after a release, while a host still
    /// serves the old one of the two files.
    BadSignature,
    /// No answer, or not an index.
    Failed(String),
}

/// Parse `index.json` and check who signed it. `pinned` is the key the repository is known by; `sig` fetches
/// `index.json.sig` (hex), asked for only when the index names a key.
pub fn parse_index(bytes: &[u8], pinned: Option<&str>, sig: impl FnOnce() -> Result<Vec<u8>, String>) -> Result<Index, Refused> {
    let index: Index = serde_json::from_slice(bytes).map_err(|e| Refused::Failed(format!("not a repository index: {e}")))?;
    if pinned.is_some() && index.key.as_deref() != pinned {
        return Err(Refused::OtherKey);
    }
    if let Some(key) = &index.key {
        let sig = sig().map_err(Refused::Failed)?;
        verify(key, bytes, &sig).ok_or(Refused::BadSignature)?;
    }
    Ok(index)
}

fn verify(key: &str, bytes: &[u8], sig: &[u8]) -> Option<()> {
    let key = VerifyingKey::from_bytes(&unhex(key)?.try_into().ok()?).ok()?;
    let sig = Signature::from_slice(&unhex(std::str::from_utf8(sig).ok()?.trim())?).ok()?;
    key.verify_strict(bytes, &sig).ok()
}

/// Hex Ed25519 signature of `bytes` with the 32-byte `seed` (booktale-cli, when publishing the index).
pub fn sign(seed: &[u8; 32], bytes: &[u8]) -> String {
    hex(&SigningKey::from_bytes(seed).sign(bytes).to_bytes())
}

/// Hex public key for `seed`.
pub fn public_key(seed: &[u8; 32]) -> String {
    hex(SigningKey::from_bytes(seed).verifying_key().as_bytes())
}

pub fn unhex(s: &str) -> Option<Vec<u8>> {
    (s.len() % 2 == 0).then_some(())?;
    (0..s.len()).step_by(2).map(|i| u8::from_str_radix(s.get(i..i + 2)?, 16).ok()).collect()
}

/// The index URL for what the user pasted (5.57): a link to `index.json`, a folder, `github.com/owner/repo`, or a
/// GitHub folder or file page (`github.com/owner/repo/tree/main/plugins`, `.../blob/main/plugins/index.json`).
pub fn index_url(input: &str) -> Option<String> {
    let s = input.trim().trim_end_matches('/');
    let s = if s.starts_with("http://") || s.starts_with("https://") { s.to_owned() } else { format!("https://{s}") };
    let u = Url::parse(&s).ok()?;
    let host = u.host_str()?;
    if !host.contains('.') {
        return None;
    }
    let path: Vec<&str> = u.path_segments()?.filter(|p| !p.is_empty()).collect();
    if host == "github.com" {
        return match path.as_slice() {
            [owner, repo] => Some(format!("https://raw.githubusercontent.com/{owner}/{repo}/HEAD/index.json")),
            [owner, repo, "tree" | "blob", branch, rest @ ..] => {
                let rest = rest.join("/");
                let file = match rest.as_str() {
                    "" => "index.json".to_owned(),
                    r if r.ends_with(".json") => rest,
                    _ => format!("{rest}/index.json"),
                };
                Some(format!("https://raw.githubusercontent.com/{owner}/{repo}/{branch}/{file}"))
            }
            _ => None,
        };
    }
    Some(if s.ends_with(".json") { s } else { format!("{s}/index.json") })
}

/// `a` is a later version than `b` ("1.10.0" > "1.9.2"); numeric parts compared in order.
pub fn newer(a: &str, b: &str) -> bool {
    let parts = |v: &str| v.split('.').map(|p| p.parse::<u64>().unwrap_or(0)).collect::<Vec<_>>();
    parts(a) > parts(b)
}

/// The update needs a fresh review when it reaches a domain the installed version didn't (spec §9.1).
pub fn widens(old: &Entry, new: &Entry) -> bool {
    let had = hosts(old);
    hosts(new).iter().any(|h| !had.contains(h))
}

fn hosts(e: &Entry) -> Vec<String> {
    let base = Url::parse(&e.base_url).ok().and_then(|u| u.host_str().map(str::to_owned));
    e.allowed_domains.iter().cloned().chain(base).map(|h| h.trim_start_matches("www.").to_owned()).collect()
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn signed_index_round_trip() {
        let seed = [7u8; 32];
        let key = public_key(&seed);
        let body = |name: &str, key: &str| format!(r#"{{"name":"{name}","key":"{key}","plugins":[]}}"#);
        let check = |body: &str, pinned: Option<&str>, sig: Option<String>| {
            parse_index(body.as_bytes(), pinned, || sig.map(String::into_bytes).ok_or("404".into())).map(|i| i.name)
        };
        let good = body("R", &key);
        let sig = Some(sign(&seed, good.as_bytes()));
        assert_eq!(check(&good, None, sig.clone()), Ok("R".into()));
        assert_eq!(check(&good, Some(&key), sig.clone()), Ok("R".into()));
        // Changed after signing, no signature, a signature or key that is no such thing.
        assert_eq!(check(&body("Q", &key), Some(&key), sig.clone()), Err(Refused::BadSignature));
        assert_eq!(check(&good, None, None), Err(Refused::Failed("404".into())));
        assert_eq!(check(&good, None, Some("é".into())), Err(Refused::BadSignature));
        assert_eq!(check(&body("R", "zz"), None, sig.clone()), Err(Refused::BadSignature));
        // Someone else's key, however well signed, and an index that dropped its key.
        let other = body("R", &public_key(&[8; 32]));
        assert_eq!(check(&other, Some(&key), Some(sign(&[8; 32], other.as_bytes()))), Err(Refused::OtherKey));
        let unsigned = r#"{"name":"R","plugins":[]}"#;
        assert_eq!(check(unsigned, Some(&key), sig), Err(Refused::OtherKey));
        assert_eq!(check(unsigned, None, None), Ok("R".into()), "signing is the owner's choice");
    }

    #[test]
    fn repo_links() {
        assert_eq!(
            index_url("github.com/rin/novel-ext").as_deref(),
            Some("https://raw.githubusercontent.com/rin/novel-ext/HEAD/index.json")
        );
        assert_eq!(index_url("https://x.org/repo/").as_deref(), Some("https://x.org/repo/index.json"));
        assert_eq!(index_url("https://x.org/a/index.json").as_deref(), Some("https://x.org/a/index.json"));
        assert_eq!(index_url("github.com/rin"), None);
        let raw = Some("https://raw.githubusercontent.com/rin/shelf/main/plugins/index.json");
        assert_eq!(index_url("https://github.com/rin/shelf/tree/main/plugins").as_deref(), raw);
        assert_eq!(index_url("github.com/rin/shelf/blob/main/plugins/index.json").as_deref(), raw);
        assert_eq!(index_url(raw.unwrap()).as_deref(), raw);
        assert_eq!(index_url("https://raw.githubusercontent.com/rin/shelf/main/plugins").as_deref(), raw);
        assert_eq!(
            index_url("github.com/rin/novel-ext/tree/dev").as_deref(),
            Some("https://raw.githubusercontent.com/rin/novel-ext/dev/index.json")
        );
        assert_eq!(index_url("not a link"), None);
    }

    #[test]
    fn versions_and_domains() {
        assert!(newer("1.10.0", "1.9.2") && !newer("1.0.0", "1.0.0") && !newer("0.9", "1.0"));
        let e = |base: &str, extra: &[&str]| Entry {
            id: "x".into(),
            name: "X".into(),
            lang: "en".into(),
            version: "1".into(),
            url: "x.js".into(),
            sha256: String::new(),
            base_url: base.into(),
            allowed_domains: extra.iter().map(|s| s.to_string()).collect(),
            nsfw: false,
            api: 1,
            icon: None,
            changes: None,
        };
        assert!(!widens(&e("https://a.com", &["a.com"]), &e("https://a.com", &["a.com"])));
        assert!(widens(&e("https://a.com", &["a.com"]), &e("https://a.com", &["a.com", "evil.com"])));
        assert!(widens(&e("https://a.com", &[]), &e("https://b.com", &[])));
    }
}
