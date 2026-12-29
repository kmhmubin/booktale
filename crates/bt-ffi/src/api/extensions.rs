//! Extensions and repositories (Figma 5.27–5.36, 5.55–5.59; spec §9.1).
//!
//! Booktale provides no sources and has no repository of its own: every build starts with none and carries no
//! plugin code; readers add repositories by link. Plugins from repositories the user hasn't trusted, and updates
//! that reach new domains, stay off until reviewed.

use bt_core::extensions::{Entry, Index, Installed, PLUGIN_API, Refused, Repo, State, index_url, newer, parse_index, sha256_hex, widens};
use bt_core::net::{DEFAULT_USER_AGENT, Url, get_bytes};

use super::library::with;

/// Saved state, without the repository early versions came with. What was installed from it stays.
pub(crate) fn state() -> Result<State, String> {
    let mut s = with(|s| s.extensions())?;
    s.repos.retain(|r| !r.official);
    Ok(s)
}

/// A source's logo (PNG bytes), kept on the device once it has loaded. None when it can't be had right now; the app
/// shows the name's first letter then.
pub fn source_icon(id: String) -> Option<Vec<u8>> {
    std::fs::read(logo_path(&id).ok()?).ok().or_else(|| fetch_logo(&state().ok()?, &id))
}

/// Named by the id's hash: ids come from repositories, so they can't be trusted as file names.
fn logo_path(id: &str) -> Result<std::path::PathBuf, String> {
    with(|s| Ok(s.path(&format!("logos/{}.png", sha256_hex(id.as_bytes())))))
}

fn fetch_logo(s: &State, id: &str) -> Option<Vec<u8>> {
    let png = logo_urls(s, id).iter().find_map(|u| bt_core::picture::logo(&fetch(u).ok()?))?;
    let path = logo_path(id).ok()?;
    let _ = std::fs::create_dir_all(path.parent()?).and_then(|_| std::fs::write(&path, &png));
    Some(png)
}

/// Where `id`'s logo may be: the repository it was installed from (which may be gone), any other that lists it, then,
/// for an installed source, the website's own icon.
fn logo_urls(s: &State, id: &str) -> Vec<String> {
    let own = s.installed.get(id);
    let listings = s.repos.iter().flat_map(|r| r.index.iter().flat_map(|i| i.plugins.iter()).map(move |e| (r.url.as_str(), e)));
    let mut urls: Vec<String> = Vec::new();
    for (repo, e) in own.map(|i| (i.repo.as_str(), &i.entry)).into_iter().chain(listings.filter(|(_, e)| e.id == id)) {
        urls.extend(e.icon.as_deref().and_then(|icon| resolve(repo, icon).ok()).filter(|u| !urls.contains(u)));
    }
    if let Some(i) = own {
        urls.extend(["/apple-touch-icon.png", "/favicon.ico"].iter().filter_map(|p| resolve(&i.entry.base_url, p).ok()));
    }
    urls
}

/// Change the saved state in one step. Whatever needs the network is fetched before, never between reading the state
/// and saving it: a slow answer would put back what the reader changed meanwhile.
fn change<T>(f: impl FnOnce(&mut State) -> T) -> Result<T, String> {
    with(|st| {
        let mut s = st.extensions()?;
        s.repos.retain(|r| !r.official);
        let out = f(&mut s);
        st.set_extensions(&s)?;
        Ok(out)
    })
}

fn fetch(url: &str) -> Result<Vec<u8>, String> {
    get_bytes(url, DEFAULT_USER_AGENT).map_err(|e| e.to_string())
}

fn resolve(index: &str, href: &str) -> Result<String, String> {
    Url::parse(index).and_then(|u| u.join(href)).map(String::from).map_err(|e| e.to_string())
}

/// Fetch a repository's index. Plugins that need a newer app (`api` above [PLUGIN_API]) are left out, so they
/// neither list nor update. `pinned`: the key the repository must be signed with.
fn load_index(url: &str, pinned: Option<&str>) -> Result<Index, Refused> {
    let mut index = parse_index(&fetch(url).map_err(Refused::Failed)?, pinned, || fetch(&format!("{url}.sig")))?;
    index.plugins.retain(|e| e.api <= PLUGIN_API);
    Ok(index)
}

/// The plugin's code, checked against its hash.
fn plugin_code(repo: &str, e: &Entry) -> Result<String, String> {
    let code = fetch(&resolve(repo, &e.url)?)?;
    if sha256_hex(&code) != e.sha256 {
        return Err(format!("{} doesn't match its repository listing", e.name));
    }
    String::from_utf8(code).map_err(|e| e.to_string())
}

pub struct ExtensionRow {
    pub id: String,
    pub name: String,
    pub lang: String,
    pub version: String,
    /// Set when an update is waiting: the new version and its one-line change note.
    pub update_to: Option<String>,
    pub changes: Option<String>,
    /// Installed but off until reviewed (Figma 5.36).
    pub needs_review: bool,
    /// Mostly adult fiction: the 18+ label.
    pub nsfw: bool,
    /// Repository name.
    pub repo: String,
    /// Novels from it in the library; 0 when it isn't installed.
    pub in_library: u32,
}

pub struct ExtensionsView {
    pub updates: Vec<ExtensionRow>,
    pub installed: Vec<ExtensionRow>,
    pub available: Vec<ExtensionRow>,
}

/// Installed and on (Figma 5.27).
pub(crate) fn installed_on(id: &str) -> Result<bool, String> {
    Ok(state()?.installed.get(id).is_some_and(|i| i.trusted))
}

/// A source's name, also when it isn't installed but a repository lists it; else its id.
pub(crate) fn name_of(s: &State, id: &str) -> String {
    let listed = || s.repos.iter().filter_map(|r| r.index.as_ref()).flat_map(|i| &i.plugins).find(|e| e.id == id);
    s.installed.get(id).map(|i| &i.entry).or_else(listed).map_or_else(|| id.to_owned(), |e| e.name.clone())
}

fn repo_name(s: &State, url: &str) -> String {
    s.repos.iter().find(|r| r.url == url).and_then(|r| r.index.as_ref()).map_or_else(|| url.to_owned(), |i| i.name.clone())
}

/// The listings of `id` in trusted repositories, and in the repository it was installed from (so an extension from an
/// untrusted repository still gets its updates, off until reviewed), newest first. An extension from a signed
/// repository is only updated by one signed with the same key.
fn listings<'a>(s: &'a State, id: &str) -> Vec<(&'a Repo, &'a Entry)> {
    let from = s.installed.get(id).map(|i| i.repo.as_str());
    let key = s.repos.iter().find(|r| Some(r.url.as_str()) == from).and_then(|r| r.key.as_deref());
    let mut all: Vec<_> = s
        .repos
        .iter()
        .filter(|r| r.in_use() && (r.trusted || Some(r.url.as_str()) == from))
        .filter(|r| key.is_none() || r.key.as_deref() == key)
        .flat_map(|r| r.index.iter().flat_map(|i| i.plugins.iter()).map(move |e| (r, e)))
        .filter(|(_, e)| e.id == id)
        .collect();
    all.sort_by(|a, b| newer(&b.1.version, &a.1.version).cmp(&newer(&a.1.version, &b.1.version)));
    all
}

/// Those with a later version than the installed one.
fn newer_listings<'a>(s: &'a State, id: &str) -> Vec<(&'a Repo, &'a Entry)> {
    let Some(own) = s.installed.get(id) else { return Vec::new() };
    listings(s, id).into_iter().filter(|(_, e)| newer(&e.version, &own.entry.version)).collect()
}

/// Extensions (Figma 5.27): Updates, Installed, Available, from the saved indexes (no network).
pub fn extensions_view() -> Result<ExtensionsView, String> {
    let s = state()?;
    let row = |e: &Entry, repo: &str, needs_review: bool| ExtensionRow {
        id: e.id.clone(),
        name: e.name.clone(),
        lang: e.lang.clone(),
        version: e.version.clone(),
        update_to: None,
        changes: None,
        needs_review,
        nsfw: e.nsfw,
        repo: repo_name(&s, repo),
        in_library: 0,
    };
    let (mut updates, mut installed) = (Vec::new(), Vec::new());
    for i in s.installed.values() {
        let mut r = row(&i.entry, &i.repo, !i.trusted);
        r.in_library = with(|st| st.source_library_count(&i.entry.id))?;
        match newer_listings(&s, &i.entry.id).first() {
            Some((_, e)) => {
                r.update_to = Some(e.version.clone());
                r.changes = e.changes.clone();
                updates.push(r);
            }
            None => installed.push(r),
        }
    }
    let mut seen = std::collections::HashSet::new();
    let mut available: Vec<ExtensionRow> = s
        .repos
        .iter()
        .filter(|r| r.in_use())
        .flat_map(|r| r.index.iter().flat_map(|i| i.plugins.iter()).map(move |e| (r, e)))
        .filter(|(_, e)| !s.installed.contains_key(&e.id) && seen.insert(e.id.clone()))
        .map(|(r, e)| row(e, &r.url, !r.trusted))
        .collect();
    for v in [&mut updates, &mut installed, &mut available] {
        v.sort_by(|a, b| a.name.to_lowercase().cmp(&b.name.to_lowercase()));
    }
    Ok(ExtensionsView { updates, installed, available })
}

/// Fetch the index of every repository that is on, all at once; one that fails keeps its last copy. Returns those
/// that failed. One that now signs with another key is marked.
fn refresh() -> Result<Vec<String>, String> {
    let repos: Vec<Repo> = state()?.repos.into_iter().filter(|r| !r.off).collect();
    let got: Vec<_> = std::thread::scope(|t| {
        let asked: Vec<_> = repos.iter().map(|r| t.spawn(|| load_index(&r.url, r.key.as_deref()))).collect();
        asked.into_iter().map(|a| a.join().unwrap_or_else(|_| Err(Refused::Failed("stopped".into())))).collect()
    });
    let mut failed = Vec::new();
    change(|s| {
        for (asked, index) in repos.into_iter().zip(got) {
            // Unless it was removed, or its new key trusted, meanwhile.
            let repo = s.repos.iter_mut().find(|r| r.url == asked.url && r.key == asked.key);
            match (index, repo) {
                (Ok(i), Some(r)) => {
                    r.key = i.key.clone();
                    r.index = Some(i);
                    r.key_changed = false;
                }
                (Ok(_), None) => {}
                (Err(e), repo) => {
                    if let (Refused::OtherKey, Some(r)) = (e, repo) {
                        r.key_changed = true;
                    }
                    failed.push(asked.url);
                }
            }
        }
    })?;
    Ok(failed)
}

/// Fetch every repository's index. Returns how many failed.
pub fn extensions_refresh() -> Result<u32, String> {
    Ok(refresh()?.len() as u32)
}

/// Install `id` from the first repository listing it (Figma 5.27 Install → 5.28). Off until reviewed when the
/// repository isn't trusted.
pub fn extension_install(id: String) -> Result<(), String> {
    let s = state()?;
    let (repo, entry, trusted) = match listings(&s, &id).first() {
        Some((r, e)) => (r.url.clone(), (*e).clone(), r.trusted),
        // An installed one takes new code only from the repositories [listings] allows.
        None if s.installed.contains_key(&id) => return Err("no repository lists this extension".into()),
        None => s
            .repos
            .iter()
            .filter(|r| r.in_use())
            .find_map(|r| r.index.as_ref()?.plugins.iter().find(|e| e.id == id).map(|e| (r.url.clone(), e.clone(), false)))
            .ok_or("no repository lists this extension")?,
    };
    let code = plugin_code(&repo, &entry)?;
    change(|s| drop(s.installed.insert(id, Installed { entry, repo, code, trusted })))
}

/// What [extensions_update_all] did.
pub struct UpdateResult {
    pub updated: u32,
    /// Sources with a newer version that couldn't be fetched.
    pub failed: u32,
    /// Repositories that didn't answer.
    pub unreachable: u32,
    /// Repositories stopped because their signing key changed.
    pub key_changed: u32,
}

/// Update every extension with a newer version (Figma 5.34 → 5.35). Listings are fetched first: a saved one may be
/// older than the code it points to, which then wouldn't match its hash. One that fails doesn't stop the others, and
/// is tried from each repository that lists it. An update that reaches a new domain turns the extension off until
/// reviewed. `only`: just that extension. `unasked`: nobody is there to review, so an update that would turn an
/// extension off is left waiting.
pub fn extensions_update_all(only: Option<String>, unasked: bool) -> Result<UpdateResult, String> {
    let gone = refresh()?;
    let s = state()?;
    let (mut updated, mut failed) = (Vec::new(), 0);
    for (id, old) in s.installed.iter().filter(|(id, _)| only.as_ref().is_none_or(|o| o == *id)) {
        // New code from an untrusted repository, or reaching new domains, waits for a review.
        let stays_on = |r: &Repo, e: &Entry| old.trusted && r.trusted && !widens(&old.entry, e);
        let mut listed = newer_listings(&s, id);
        listed.retain(|(r, e)| !unasked || !old.trusted || stays_on(r, e));
        if listed.is_empty() {
            continue;
        }
        let new = listed.into_iter().filter(|(r, _)| !gone.contains(&r.url)).find_map(|(r, e)| {
            Some(Installed { code: plugin_code(&r.url, e).ok()?, entry: e.clone(), repo: r.url.clone(), trusted: stays_on(r, e) })
        });
        // Saved one by one: closing the app halfway keeps those that are done.
        match new {
            Some(new) => {
                // Only if it is still installed.
                change(|s| s.installed.get_mut(id).map(|i| *i = new))?;
                updated.push(id.clone());
            }
            None => failed += 1,
        }
    }
    let n = updated.len() as u32;
    let key_changed = s.repos.iter().filter(|r| !r.off && r.key_changed).count() as u32;
    // Their logos may have changed too; the old ones show until then.
    let s = state()?;
    std::thread::spawn(move || updated.iter().for_each(|id| drop(fetch_logo(&s, id))));
    Ok(UpdateResult { updated: n, failed, unreachable: gone.len() as u32 - key_changed, key_changed })
}

/// Trust and Turn On (Figma 5.36).
pub fn extension_trust(id: String) -> Result<(), String> {
    change(|s| s.installed.get_mut(&id).map(|i| i.trusted = true))?.ok_or_else(|| "not installed".into())
}

/// Uninstall / Remove Extension (Figma 5.33, 5.36). Library novels stay.
pub fn extension_uninstall(id: String) -> Result<(), String> {
    change(|s| drop(s.installed.remove(&id)))
}

pub struct ExtensionDetail {
    pub id: String,
    pub name: String,
    pub lang: String,
    pub version: String,
    pub base_url: String,
    pub domains: Vec<String>,
    pub repo: String,
    pub repo_url: String,
    pub repo_trusted: bool,
    pub installed: bool,
    pub needs_review: bool,
    /// Mostly adult fiction: the 18+ label.
    pub nsfw: bool,
    pub in_library: u32,
}

/// Extension Detail (Figma 5.29) and Review Extension (5.36).
pub fn extension_detail(id: String) -> Result<ExtensionDetail, String> {
    let s = state()?;
    let (entry, repo, installed, needs_review) = match s.installed.get(&id) {
        Some(i) => (i.entry.clone(), i.repo.clone(), true, !i.trusted),
        None => s
            .repos
            .iter()
            .find_map(|r| r.index.as_ref()?.plugins.iter().find(|e| e.id == id).map(|e| (e.clone(), r.url.clone(), false, false)))
            .ok_or("unknown extension")?,
    };
    let host = |u: &str| Url::parse(u).ok().and_then(|u| u.host_str().map(|h| h.trim_start_matches("www.").to_owned()));
    let mut domains: Vec<String> = host(&entry.base_url).into_iter().collect();
    for d in &entry.allowed_domains {
        let d = d.trim_start_matches("www.").to_owned();
        if !domains.contains(&d) {
            domains.push(d);
        }
    }
    Ok(ExtensionDetail {
        in_library: with(|st| st.source_library_count(&id))?,
        repo_trusted: s.repos.iter().any(|r| r.url == repo && r.trusted && !r.key_changed),
        repo: repo_name(&s, &repo),
        repo_url: repo,
        id: entry.id,
        name: entry.name,
        lang: entry.lang,
        version: entry.version,
        base_url: entry.base_url,
        domains,
        installed,
        needs_review,
        nsfw: entry.nsfw,
    })
}

/// Clear Cookies (Figma 5.31): forget the saved site checks for the source's hosts.
pub fn source_clear_cookies(id: String) -> Result<(), String> {
    let d = extension_detail(id)?;
    for h in d.domains {
        bt_core::net::remove_clearance(&h);
        with(|s| s.remove_clearance(&h))?;
    }
    Ok(())
}

/// Clear Saved Pages (Figma 5.32): returns bytes freed.
pub fn source_clear_saved(id: String) -> Result<u64, String> {
    super::sources::forget_lists(&id);
    with(|s| s.clear_source_pages(&id))
}

pub struct RepoRow {
    pub url: String,
    pub name: String,
    pub count: u32,
    /// How many of them are installed.
    pub installed: u32,
    pub trusted: bool,
    /// Its list is signed: only its owner can send updates.
    pub signed: bool,
    /// Stopped until trusted again: it no longer signs with the key it had.
    pub key_changed: bool,
    pub off: bool,
}

fn repo_row(s: &State, r: &Repo) -> RepoRow {
    RepoRow {
        name: r.index.as_ref().map_or_else(|| short(&r.url), |i| i.name.clone()),
        count: r.index.as_ref().map_or(0, |i| i.plugins.len() as u32),
        installed: r.index.iter().flat_map(|i| &i.plugins).filter(|e| s.installed.contains_key(&e.id)).count() as u32,
        url: r.url.clone(),
        trusted: r.trusted,
        signed: r.key.is_some(),
        key_changed: r.key_changed,
        off: r.off,
    }
}

/// "github.com/rin/novel-ext" for a raw GitHub index URL, else host + path without `index.json`.
fn short(url: &str) -> String {
    let s = url.trim_start_matches("https://").trim_start_matches("http://");
    if let Some(rest) = s.strip_prefix("raw.githubusercontent.com/") {
        let p: Vec<&str> = rest.split('/').collect();
        if p.len() >= 2 {
            return format!("github.com/{}/{}", p[0], p[1]);
        }
    }
    s.trim_end_matches("/index.json").to_owned()
}

/// Repositories (Figma 5.55).
pub fn repos_list() -> Result<Vec<RepoRow>, String> {
    let s = state()?;
    Ok(s.repos.iter().map(|r| repo_row(&s, r)).collect())
}

/// Short link shown for a repository (5.56 "Link").
pub fn repo_link(url: String) -> String {
    short(&url)
}

/// Add Repository (Figma 5.57): fetch the pasted link's index; it joins as Not Trusted. Err = "That link isn't a
/// repository" (5.58), or "signature" when it is one but its signature doesn't fit.
pub fn repo_add(link: String) -> Result<RepoRow, String> {
    let url = index_url(&link).ok_or("not a link")?;
    let s = state()?;
    if let Some(r) = s.repos.iter().find(|r| r.url == url) {
        return Ok(repo_row(&s, r));
    }
    let index = load_index(&url, None).map_err(|e| match e {
        Refused::BadSignature => "signature".to_owned(),
        e => format!("{e:?}"),
    })?;
    let r = Repo { key: index.key.clone(), index: Some(index), url, ..Default::default() };
    let row = repo_row(&s, &r);
    change(|s| {
        if s.repos.iter().all(|o| o.url != r.url) {
            s.repos.push(r);
        }
    })?;
    Ok(row)
}

/// Trust Repository (Figma 5.59): its extensions install and update without a review. When its signing key changed,
/// this takes the new one.
pub fn repo_trust(url: String) -> Result<(), String> {
    let changed = state()?.repos.iter().any(|r| r.url == url && r.key_changed);
    let new = if changed { Some(load_index(&url, None).map_err(|e| format!("{e:?}"))?) } else { None };
    change(|s| {
        let r = s.repos.iter_mut().find(|r| r.url == url)?;
        r.trusted = true;
        if let Some(i) = new {
            r.key = i.key.clone();
            r.index = Some(i);
            r.key_changed = false;
        }
        Some(())
    })?
    .ok_or_else(|| "unknown repository".into())
}

/// Turn a repository on or off. Off, it isn't asked for anything and its sources aren't offered; installed ones keep
/// working, without updates from it.
pub fn repo_set_off(url: String, off: bool) -> Result<(), String> {
    change(|s| s.repos.iter_mut().filter(|r| r.url == url).for_each(|r| r.off = off))
}

/// Remove Repository (Figma 5.56, 5.59). Installed extensions stay, without updates from it.
pub fn repo_remove(url: String) -> Result<(), String> {
    change(|s| s.repos.retain(|r| r.url != url))
}

/// The extensions a repository lists, for Repository Detail (Figma 5.56).
pub fn repo_extensions(url: String) -> Result<Vec<ExtensionRow>, String> {
    let s = state()?;
    let r = s.repos.iter().find(|r| r.url == url).ok_or("unknown repository")?;
    Ok(r.index
        .iter()
        .flat_map(|i| i.plugins.iter())
        .map(|e| ExtensionRow {
            id: e.id.clone(),
            name: e.name.clone(),
            lang: e.lang.clone(),
            version: e.version.clone(),
            update_to: None,
            changes: None,
            needs_review: false,
            nsfw: e.nsfw,
            repo: repo_name(&s, &url),
            in_library: 0,
        })
        .collect())
}

/// Installed ids, for marking rows "Installed" (5.56).
pub fn installed_ids() -> Result<Vec<String>, String> {
    Ok(state()?.installed.into_keys().collect())
}

#[cfg(test)]
pub(crate) mod tests {
    use super::*;

    /// An empty library of the test's own. The app has one at a time, so these tests take turns.
    pub(crate) struct Library(std::path::PathBuf, #[allow(dead_code)] std::sync::MutexGuard<'static, ()>);

    impl Drop for Library {
        fn drop(&mut self) {
            let _ = std::fs::remove_dir_all(&self.0);
        }
    }

    pub(crate) fn open(name: &str) -> Library {
        static TURN: std::sync::Mutex<()> = std::sync::Mutex::new(());
        let turn = TURN.lock().unwrap_or_else(|p| p.into_inner());
        let dir = std::env::temp_dir().join(format!("bt-ext-{name}-{}", std::process::id()));
        super::super::library::library_open(dir.display().to_string()).unwrap();
        Library(dir, turn)
    }

    fn put(new: State) {
        change(|s| *s = new).unwrap();
    }

    fn sample() -> Entry {
        serde_json::from_str(r#"{"id":"x","name":"X","lang":"en","version":"1.0.0","base_url":"https://x.test","url":"x.js","sha256":""}"#).unwrap()
    }

    /// Updates come from trusted repositories and from the one an extension was installed from, never from
    /// another untrusted repository.
    #[test]
    fn updates_come_from_trusted_or_own_repository() {
        let entry = |v: &str| Entry { version: v.into(), ..sample() };
        let repo = |url: &str, trusted: bool, v: &str| Repo {
            url: url.into(),
            trusted,
            index: Some(Index { name: url.into(), key: None, plugins: vec![entry(v)] }),
            ..Default::default()
        };
        let id = entry("1").id;
        let installed = |from: &str| -> std::collections::BTreeMap<String, Installed> {
            [(id.clone(), Installed { entry: entry("1.0.0"), repo: from.into(), code: String::new(), trusted: true })].into()
        };
        let s = State { installed: installed("own"), repos: vec![repo("own", false, "1.0.1"), repo("other", false, "9.0.0")] };
        assert_eq!(listings(&s, &id).first().map(|(r, e)| (r.url.as_str(), e.version.as_str())), Some(("own", "1.0.1")));
        let s = State { installed: installed("own"), repos: vec![repo("own", false, "1.0.1"), repo("trusted", true, "2.0.0")] };
        assert_eq!(listings(&s, &id).first().map(|(r, _)| r.url.as_str()), Some("trusted"));
        let s = State { installed: Default::default(), repos: vec![repo("other", false, "9.0.0")] };
        assert!(listings(&s, &id).is_empty(), "not installed: an untrusted listing is no update source");
    }

    /// A source whose repository is gone still finds its logo.
    #[test]
    fn logos_are_looked_for_everywhere() {
        let with_icon = |icon: Option<&str>| Entry { icon: icon.map(str::to_owned), ..sample() };
        let repo = |url: &str| Repo {
            url: url.into(),
            trusted: true,
            index: Some(Index { name: String::new(), key: None, plugins: vec![with_icon(Some("icons/x.png"))] }),
            ..Default::default()
        };
        let own = Installed { entry: with_icon(None), repo: "http://gone.test/index.json".into(), code: String::new(), trusted: true };
        let s = State { installed: [("x".to_owned(), own)].into(), repos: vec![repo("https://a.test/r/index.json")] };
        assert_eq!(
            logo_urls(&s, "x"),
            ["https://a.test/r/icons/x.png", "https://x.test/apple-touch-icon.png", "https://x.test/favicon.ico"]
        );
        let s = State { installed: Default::default(), ..s };
        assert_eq!(logo_urls(&s, "x"), ["https://a.test/r/icons/x.png"], "a site is asked only once its source is installed");
    }

    /// A new library has no sources and no repository; one from an early version loses the repository it came
    /// with and keeps what it installed.
    #[test]
    fn no_sources_and_no_repository_of_our_own() {
        let _library = open("none");
        let s = state().unwrap();
        assert!(s.installed.is_empty() && s.repos.is_empty());
        let own = Repo { url: "https://own.test/index.json".into(), trusted: true, ..Default::default() };
        let old = Repo { url: "https://old.test/index.json".into(), official: true, ..own.clone() };
        let x = Installed { entry: sample(), repo: old.url.clone(), code: "code".into(), trusted: true };
        put(State { installed: [("x".to_owned(), x.clone())].into(), repos: vec![old, own.clone()] });
        let s = state().unwrap();
        assert_eq!((s.repos, &s.installed["x"]), (vec![own], &x));
    }

    /// A repository on this computer: `answer` gives each path's body, None is a 404.
    fn serve(answer: impl Fn(&str) -> Option<String> + Send + 'static) -> String {
        use std::io::{BufRead, BufReader, Write};
        let l = std::net::TcpListener::bind("127.0.0.1:0").unwrap();
        let url = format!("http://{}/index.json", l.local_addr().unwrap());
        std::thread::spawn(move || {
            for c in l.incoming().flatten() {
                let mut lines = BufReader::new(&c).lines().map_while(Result::ok);
                let path = lines.next().unwrap_or_default().split(' ').nth(1).unwrap_or_default().to_owned();
                lines.take_while(|l| !l.is_empty()).for_each(drop);
                let (status, body) = answer(&path).map_or(("404 Not Found", String::new()), |b| ("200 OK", b));
                let _ = write!(&c, "HTTP/1.1 {status}\r\nContent-Length: {}\r\nConnection: close\r\n\r\n{body}", body.len());
            }
        });
        url
    }

    fn listing(id: &str, version: &str, code: &str) -> Entry {
        Entry { id: id.into(), name: id.to_uppercase(), version: version.into(), url: format!("{id}.js"), sha256: sha256_hex(code.as_bytes()), ..sample() }
    }

    fn index(plugins: Vec<Entry>) -> Index {
        Index { name: "R".into(), key: None, plugins }
    }

    /// One source that can't be fetched doesn't hold back the others, and neither does a repository that is gone
    /// or a saved listing older than the code it points to.
    #[test]
    fn one_failed_update_does_not_stop_the_rest() {
        let _library = open("update");
        let live = serve(|path| match path {
            "/index.json" => Some(serde_json::to_string(&index(vec![listing("a", "2", "missing"), listing("b", "3", "new b"), listing("c", "2", "new c")])).unwrap()),
            "/b.js" => Some("new b".into()),
            "/c.js" => Some("new c".into()),
            _ => None,
        });
        let gone = "http://127.0.0.1:9/index.json".to_owned();
        let installed = |id: &str| Installed { entry: listing(id, "1", "old"), repo: gone.clone(), code: "old".into(), trusted: true };
        let repo = |url: &str, plugins| Repo { url: url.into(), trusted: true, index: Some(index(plugins)), ..Default::default() };
        put(State {
            installed: ["a", "b", "c", "d"].map(|id| (id.to_owned(), installed(id))).into(),
            // The saved listing of b is a version behind; c is listed by both; d only by the one that is gone.
            repos: vec![
                repo(&live, vec![listing("b", "2", "older b")]),
                repo(&gone, vec![listing("c", "2", "new c"), listing("d", "2", "new d")]),
            ],
        });
        let r = extensions_update_all(None, false).unwrap();
        let s = state().unwrap();
        let code = |id: &str| s.installed[id].code.as_str();
        assert_eq!([code("a"), code("b"), code("c"), code("d")], ["old", "new b", "new c", "old"]);
        assert_eq!(s.installed["b"].entry.version, "3");
        assert_eq!((r.updated, r.failed, r.unreachable), (2, 2, 1));
    }

    /// Updating by itself leaves out what would turn a source off; Update on one source leaves the rest alone.
    #[test]
    fn unasked_updates_never_turn_a_source_off() {
        let _library = open("unasked");
        let wider = |v: &str| Entry { allowed_domains: vec!["elsewhere.test".into()], ..listing("a", v, "a") };
        let url = serve(move |path| match path {
            "/index.json" => Some(serde_json::to_string(&index(vec![wider("2"), listing("b", "2", "b"), listing("c", "2", "c")])).unwrap()),
            p => Some(p[1..2].to_owned()),
        });
        let installed = |id: &str| Installed { entry: listing(id, "1", "old"), repo: url.clone(), code: "old".into(), trusted: true };
        put(State {
            installed: ["a", "b", "c"].map(|id| (id.to_owned(), installed(id))).into(),
            repos: vec![Repo { url: url.clone(), trusted: true, ..Default::default() }],
        });
        let versions = || state().unwrap().installed.into_values().map(|i| (i.entry.version, i.trusted)).collect::<Vec<_>>();
        let (old, new) = (("1".to_owned(), true), ("2".to_owned(), true));
        assert_eq!(extensions_update_all(Some("b".into()), false).unwrap().updated, 1);
        assert_eq!(versions(), [old.clone(), new.clone(), old.clone()]);
        assert_eq!(repos_list().unwrap()[0].installed, 3);
        let r = extensions_update_all(None, true).unwrap();
        assert_eq!((r.updated, r.failed), (1, 0));
        assert_eq!(versions(), [old, new.clone(), new.clone()]);
        assert_eq!(extensions_view().unwrap().updates.len(), 1, "still offered");
        assert_eq!(extensions_update_all(None, false).unwrap().updated, 1);
        assert_eq!(versions(), [("2".to_owned(), false), new.clone(), new]);
    }

    /// The network takes seconds; what the reader does meanwhile must not be undone when the answer is saved.
    #[test]
    fn a_slow_refresh_keeps_what_changed_meanwhile() {
        let _library = open("refresh");
        let (asked, was_asked) = std::sync::mpsc::channel();
        let (go, wait) = std::sync::mpsc::channel::<()>();
        let url = serve(move |_| {
            asked.send(()).unwrap();
            wait.recv().unwrap();
            Some(serde_json::to_string(&index(vec![listing("a", "2", "new")])).unwrap())
        });
        let old = Installed { entry: listing("a", "1", "old"), repo: url.clone(), code: "old".into(), trusted: true };
        let repos = vec![Repo { url, trusted: true, ..Default::default() }];
        put(State { installed: [("a".to_owned(), old)].into(), repos });
        let refresh = std::thread::spawn(extensions_refresh);
        was_asked.recv().unwrap();
        extension_uninstall("a".into()).unwrap();
        go.send(()).unwrap();
        assert_eq!(refresh.join().unwrap(), Ok(0));
        let s = state().unwrap();
        assert!(s.installed.is_empty(), "the refresh brought an uninstalled source back");
        assert_eq!(s.repos[0].index.as_ref().unwrap().plugins[0].version, "2");
    }

    /// A repository that signs is held to its key: a list from anyone else is not taken, whatever it offers, until
    /// the reader trusts the new key. Neither can another repository update what came from it.
    #[test]
    fn a_signed_repository_is_held_to_its_key() {
        use bt_core::extensions::{public_key, sign};
        let _library = open("signed");
        let served = std::sync::Arc::new(std::sync::Mutex::new((String::new(), String::new())));
        let now = served.clone();
        let url = serve(move |path| match path {
            "/index.json" => Some(now.lock().unwrap().0.clone()),
            "/index.json.sig" => Some(now.lock().unwrap().1.clone()),
            "/a.js" => Some("evil".into()),
            _ => None,
        });
        let publish = |seed: Option<u8>, version: &str| {
            let key = seed.map(|s| public_key(&[s; 32]));
            let body = serde_json::to_string(&Index { key, ..index(vec![listing("a", version, "evil")]) }).unwrap();
            let sig = sign(&[seed.unwrap_or(0); 32], body.as_bytes());
            *served.lock().unwrap() = (body, sig);
        };
        let row = || repos_list().unwrap().remove(0);
        let code = || state().unwrap().installed["a"].code.clone();

        publish(Some(1), "1");
        assert!(repo_add(url.clone()).unwrap().signed);
        repo_trust(url.clone()).unwrap();
        let old = Installed { entry: listing("a", "1", "old"), repo: url.clone(), code: "old".into(), trusted: true };
        change(|s| drop(s.installed.insert("a".into(), old))).unwrap();

        // Another key, then none at all.
        for seed in [Some(2), None] {
            publish(seed, "2");
            let r = extensions_update_all(None, false).unwrap();
            assert_eq!((r.updated, r.failed, r.unreachable, r.key_changed), (0, 0, 0, 1));
            assert!(row().key_changed && code() == "old");
            assert!(extension_install("a".into()).is_err());
        }
        // An unsigned repository, trusted too, offers a newer one.
        let other = Repo { url: "https://other.test/index.json".into(), trusted: true, index: Some(index(vec![listing("a", "9", "x")])), ..Default::default() };
        change(|s| s.repos.push(other)).unwrap();
        assert!(newer_listings(&state().unwrap(), "a").is_empty());

        // Its own key again: all is well, and off means off.
        publish(Some(1), "2");
        repo_set_off(url.clone(), true).unwrap();
        assert_eq!(extensions_update_all(None, false).unwrap().updated, 0);
        repo_set_off(url.clone(), false).unwrap();
        assert_eq!(extensions_update_all(None, false).unwrap().updated, 1);
        assert!(!row().key_changed);

        // The reader takes the new key.
        publish(Some(2), "3");
        extensions_refresh().unwrap();
        assert!(row().key_changed);
        repo_trust(url).unwrap();
        assert_eq!((extensions_update_all(None, false).unwrap().updated, row().key_changed), (1, false));
    }
}
