//! Extensions and repositories (Figma 5.27–5.36, 5.55–5.59; spec §9.1).
//!
//! Booktale provides no sources and has no repository of its own: every build starts with none and carries no
//! plugin code; readers add repositories by link. Plugins from repositories the user hasn't trusted, and updates
//! that reach new domains, stay off until reviewed.

use bt_core::extensions::{Entry, Index, Installed, PLUGIN_API, Repo, State, index_url, newer, parse_index, sha256_hex, widens};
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

fn save(s: &State) -> Result<(), String> {
    with(|st| st.set_extensions(s))
}

fn fetch(url: &str) -> Result<Vec<u8>, String> {
    get_bytes(url, DEFAULT_USER_AGENT).map_err(|e| e.to_string())
}

fn resolve(index: &str, href: &str) -> Result<String, String> {
    Url::parse(index).and_then(|u| u.join(href)).map(String::from).map_err(|e| e.to_string())
}

/// Fetch a repository's index. Plugins that need a newer app (`api` above [PLUGIN_API]) are left out, so they
/// neither list nor update.
fn load_index(url: &str) -> Result<Index, String> {
    let mut index = parse_index(&fetch(url)?, None, None)?;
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

/// The newest listing of `id` in a trusted repository, or in the repository it was installed from (so an
/// extension from an untrusted repository still gets its updates, off until reviewed), with that repository's URL.
fn latest<'a>(s: &'a State, id: &str) -> Option<(&'a str, &'a Entry)> {
    let from = s.installed.get(id).map(|i| i.repo.as_str());
    s.repos
        .iter()
        .filter(|r| r.trusted || Some(r.url.as_str()) == from)
        .flat_map(|r| r.index.iter().flat_map(|i| i.plugins.iter()).map(move |e| (r.url.as_str(), e)))
        .filter(|(_, e)| e.id == id)
        .max_by(|a, b| if newer(&a.1.version, &b.1.version) { std::cmp::Ordering::Greater } else { std::cmp::Ordering::Less })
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
    };
    let (mut updates, mut installed) = (Vec::new(), Vec::new());
    for i in s.installed.values() {
        let mut r = row(&i.entry, &i.repo, !i.trusted);
        match latest(&s, &i.entry.id).filter(|(_, e)| newer(&e.version, &i.entry.version)) {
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
        .flat_map(|r| r.index.iter().flat_map(|i| i.plugins.iter()).map(move |e| (r, e)))
        .filter(|(_, e)| !s.installed.contains_key(&e.id) && seen.insert(e.id.clone()))
        .map(|(r, e)| row(e, &r.url, !r.trusted))
        .collect();
    for v in [&mut updates, &mut installed, &mut available] {
        v.sort_by(|a, b| a.name.to_lowercase().cmp(&b.name.to_lowercase()));
    }
    Ok(ExtensionsView { updates, installed, available })
}

/// Fetch every repository's index; a repository that fails keeps its last copy. Returns how many failed.
pub fn extensions_refresh() -> Result<u32, String> {
    let mut s = state()?;
    let mut failed = 0;
    for r in &mut s.repos {
        match load_index(&r.url) {
            Ok(i) => r.index = Some(i),
            Err(_) => failed += 1,
        }
    }
    save(&s)?;
    Ok(failed)
}

/// Install `id` from the first repository listing it (Figma 5.27 Install → 5.28). Off until reviewed when the
/// repository isn't trusted.
pub fn extension_install(id: String) -> Result<(), String> {
    let mut s = state()?;
    let (repo, entry, trusted) = match latest(&s, &id) {
        Some((u, e)) => (u.to_owned(), e.clone(), s.repos.iter().any(|r| r.url == u && r.trusted)),
        None => s
            .repos
            .iter()
            .find_map(|r| r.index.as_ref()?.plugins.iter().find(|e| e.id == id).map(|e| (r.url.clone(), e.clone(), false)))
            .ok_or("no repository lists this extension")?,
    };
    let code = plugin_code(&repo, &entry)?;
    s.installed.insert(id, Installed { entry, repo, code, trusted });
    save(&s)
}

/// Update every extension with a newer version (Figma 5.34 → 5.35); returns how many were updated. An update
/// that reaches a new domain turns the extension off until reviewed.
pub fn extensions_update_all() -> Result<u32, String> {
    let mut s = state()?;
    let mut n = 0;
    let mut updated = Vec::new();
    let ids: Vec<String> = s.installed.keys().cloned().collect();
    for id in ids {
        let Some((repo, e)) = latest(&s, &id).map(|(u, e)| (u.to_owned(), e.clone())) else { continue };
        let old = &s.installed[&id];
        if !newer(&e.version, &old.entry.version) {
            continue;
        }
        // New code from an untrusted repository, or reaching new domains, waits for a review.
        let repo_trusted = s.repos.iter().any(|r| r.url == repo && r.trusted);
        let trusted = old.trusted && repo_trusted && !widens(&old.entry, &e);
        let code = plugin_code(&repo, &e)?;
        updated.push(id.clone());
        s.installed.insert(id, Installed { entry: e, repo, code, trusted });
        n += 1;
    }
    save(&s)?;
    // Their logos may have changed too; the old ones show until then.
    std::thread::spawn(move || updated.iter().for_each(|id| drop(fetch_logo(&s, id))));
    Ok(n)
}

/// Trust and Turn On (Figma 5.36).
pub fn extension_trust(id: String) -> Result<(), String> {
    let mut s = state()?;
    s.installed.get_mut(&id).ok_or("not installed")?.trusted = true;
    save(&s)
}

/// Uninstall / Remove Extension (Figma 5.33, 5.36). Library novels stay.
pub fn extension_uninstall(id: String) -> Result<(), String> {
    let mut s = state()?;
    s.installed.remove(&id);
    save(&s)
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
        repo_trusted: s.repos.iter().any(|r| r.url == repo && r.trusted),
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
    pub trusted: bool,
}

fn repo_row(r: &Repo) -> RepoRow {
    RepoRow {
        name: r.index.as_ref().map_or_else(|| short(&r.url), |i| i.name.clone()),
        count: r.index.as_ref().map_or(0, |i| i.plugins.len() as u32),
        url: r.url.clone(),
        trusted: r.trusted,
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
    Ok(state()?.repos.iter().map(repo_row).collect())
}

/// Short link shown for a repository (5.56 "Link").
pub fn repo_link(url: String) -> String {
    short(&url)
}

/// Add Repository (Figma 5.57): fetch the pasted link's index; it joins as Not Trusted. Err = "That link isn't a
/// repository" (5.58).
pub fn repo_add(link: String) -> Result<RepoRow, String> {
    let url = index_url(&link).ok_or("not a link")?;
    let mut s = state()?;
    if let Some(r) = s.repos.iter().find(|r| r.url == url) {
        return Ok(repo_row(r));
    }
    let r = Repo { index: Some(load_index(&url)?), url, trusted: false, official: false };
    let row = repo_row(&r);
    s.repos.push(r);
    save(&s)?;
    Ok(row)
}

/// Trust Repository (Figma 5.59): its extensions install and update without a review.
pub fn repo_trust(url: String) -> Result<(), String> {
    let mut s = state()?;
    s.repos.iter_mut().find(|r| r.url == url).ok_or("unknown repository")?.trusted = true;
    save(&s)
}

/// Remove Repository (Figma 5.56, 5.59). Installed extensions stay, without updates from it.
pub fn repo_remove(url: String) -> Result<(), String> {
    let mut s = state()?;
    s.repos.retain(|r| r.url != url);
    save(&s)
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
        })
        .collect())
}

/// Installed ids, for marking rows "Installed" (5.56).
pub fn installed_ids() -> Result<Vec<String>, String> {
    Ok(state()?.installed.into_keys().collect())
}

#[cfg(test)]
mod tests {
    use super::*;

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
            official: false,
            index: Some(Index { name: url.into(), plugins: vec![entry(v)] }),
        };
        let id = entry("1").id;
        let installed = |from: &str| -> std::collections::BTreeMap<String, Installed> {
            [(id.clone(), Installed { entry: entry("1.0.0"), repo: from.into(), code: String::new(), trusted: true })].into()
        };
        let s = State { installed: installed("own"), repos: vec![repo("own", false, "1.0.1"), repo("other", false, "9.0.0")] };
        assert_eq!(latest(&s, &id).map(|(u, e)| (u, e.version.as_str())), Some(("own", "1.0.1")));
        let s = State { installed: installed("own"), repos: vec![repo("own", false, "1.0.1"), repo("trusted", true, "2.0.0")] };
        assert_eq!(latest(&s, &id).map(|(u, _)| u), Some("trusted"));
        let s = State { installed: Default::default(), repos: vec![repo("other", false, "9.0.0")] };
        assert!(latest(&s, &id).is_none(), "not installed: an untrusted listing is no update source");
    }

    /// A source whose repository is gone still finds its logo.
    #[test]
    fn logos_are_looked_for_everywhere() {
        let with_icon = |icon: Option<&str>| Entry { icon: icon.map(str::to_owned), ..sample() };
        let repo = |url: &str| Repo {
            url: url.into(),
            trusted: true,
            official: false,
            index: Some(Index { name: String::new(), plugins: vec![with_icon(Some("icons/x.png"))] }),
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
        let dir = std::env::temp_dir().join(format!("bt-ext-{}", std::process::id()));
        super::super::library::library_open(dir.display().to_string()).unwrap();
        let s = state().unwrap();
        assert!(s.installed.is_empty() && s.repos.is_empty());
        let own = Repo { url: "https://own.test/index.json".into(), trusted: true, official: false, index: None };
        let old = Repo { url: "https://old.test/index.json".into(), official: true, ..own.clone() };
        let x = Installed { entry: sample(), repo: old.url.clone(), code: "code".into(), trusted: true };
        save(&State { installed: [("x".to_owned(), x.clone())].into(), repos: vec![old, own.clone()] }).unwrap();
        let s = state().unwrap();
        assert_eq!((s.repos, &s.installed["x"]), (vec![own], &x));
        let _ = std::fs::remove_dir_all(dir);
    }
}
