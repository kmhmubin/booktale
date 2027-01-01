//! Book catalogues on a server the reader runs or uses: OPDS 1.x, the Atom feeds that Calibre, Kavita, Komga and
//! others publish. Signs in with HTTP Basic or Digest; a name and password only ever go to the server they were
//! given for.
// ponytail: OPDS 2 (JSON) isn't read; every server named above still serves 1.x.

use std::collections::{HashMap, HashSet};
use std::io::{Read, Write};
use std::path::Path;
use std::sync::{LazyLock, Mutex};
use std::time::Duration;

use base64::Engine;
use md5::{Digest, Md5};
use reqwest::blocking::Response;
use roxmltree::{Document, Node};

use crate::net::Url;

#[derive(Debug, Clone, PartialEq)]
pub enum CatalogError {
    /// It wants a name and password, or turned down the ones it has.
    SignIn,
    /// Nothing answered.
    NoAnswer,
    /// Something answered, but not with a catalogue.
    NotCatalogue,
    Http(u16),
}

type Result<T> = std::result::Result<T, CatalogError>;

/// A file Booktale can open.
#[derive(Debug, Clone, PartialEq)]
pub struct BookFile {
    /// A name from [crate::import::format_of].
    pub format: String,
    pub url: String,
    pub size: Option<u64>,
}

/// A book ([files](Entry::files) has some) or a way deeper ([href](Entry::href)).
#[derive(Debug, Clone, Default, PartialEq)]
pub struct Entry {
    pub id: String,
    pub title: String,
    pub author: Option<String>,
    pub about: String,
    pub cover: Option<String>,
    pub href: Option<String>,
    /// How many books a group says it holds.
    pub count: Option<u32>,
    pub files: Vec<BookFile>,
    pub series: Option<String>,
    /// Its place in the series: "3", "2.5".
    pub number: Option<String>,
    pub tags: Vec<String>,
    newest: bool,
}

#[derive(Debug, Clone, Default)]
pub struct Feed {
    pub title: String,
    pub entries: Vec<Entry>,
    pub next: Option<String>,
    pub total: Option<u32>,
    search: Option<String>,
    last: Option<String>,
}

/// Authors, Series or Tags.
#[derive(Debug, Clone)]
pub struct Facet {
    pub label: String,
    pub href: String,
    pub count: Option<u32>,
}

/// A catalogue's front page.
#[derive(Debug, Clone, Default)]
pub struct Home {
    pub title: String,
    pub total: Option<u32>,
    pub facets: Vec<Facet>,
    /// First page of the newest books or series.
    pub fresh: Feed,
    /// First page of every book; none when the server only offers ways in ([rows](Home::rows)).
    pub all: Feed,
    pub rows: Vec<Entry>,
    /// For [search].
    pub search: Option<String>,
}

// ---- Fetching

struct Login {
    user: String,
    pass: String,
    /// It asked for Basic before: send it straight away.
    basic: bool,
}

/// By origin (scheme, host and port).
// ponytail: one login per server; two accounts on one server would need the place's id in here.
static LOGINS: LazyLock<Mutex<HashMap<String, Login>>> = LazyLock::new(Mutex::default);
static CLIENT: LazyLock<reqwest::blocking::Client> = LazyLock::new(|| {
    reqwest::blocking::Client::builder()
        .connect_timeout(Duration::from_secs(8))
        .timeout(Duration::from_secs(30))
        .build()
        .expect("TLS backend available")
});

fn lock<T>(m: &Mutex<T>) -> std::sync::MutexGuard<'_, T> {
    m.lock().unwrap_or_else(|e| e.into_inner())
}

fn origin(url: &Url) -> String {
    url.origin().ascii_serialization()
}

/// Sign in to `address`'s server from now on; an empty name forgets it.
pub fn set_login(address: &str, user: &str, pass: &str) {
    let Ok(u) = Url::parse(address) else { return };
    let mut all = lock(&LOGINS);
    if user.is_empty() {
        all.remove(&origin(&u));
    } else {
        all.insert(origin(&u), Login { user: user.into(), pass: pass.into(), basic: false });
    }
}

/// Whether `url` is on a server Booktale signs in to (its covers need the sign-in too).
pub fn signed_in(url: &str) -> bool {
    Url::parse(url).is_ok_and(|u| lock(&LOGINS).contains_key(&origin(&u)))
}

fn basic(user: &str, pass: &str) -> String {
    format!("Basic {}", base64::engine::general_purpose::STANDARD.encode(format!("{user}:{pass}")))
}

fn ask(url: &Url, auth: Option<String>, wait: Duration) -> Result<Response> {
    let mut req = CLIENT.get(url.clone()).timeout(wait).header("User-Agent", "Booktale");
    if let Some(a) = auth {
        req = req.header("Authorization", a);
    }
    req.send().map_err(|_| CatalogError::NoAnswer)
}

fn open(url: &str, wait: Duration) -> Result<Response> {
    let url = Url::parse(url).map_err(|_| CatalogError::NoAnswer)?;
    let known = lock(&LOGINS).get(&origin(&url)).filter(|l| l.basic).map(|l| basic(&l.user, &l.pass));
    let mut res = ask(&url, known, wait)?;
    if res.status().as_u16() == 401 {
        // Where it ended up after redirects: only that server's own login may answer.
        let at = res.url().clone();
        let auth = {
            let mut all = lock(&LOGINS);
            let login = all.get_mut(&origin(&at)).ok_or(CatalogError::SignIn)?;
            answer(&res, &at, login).ok_or(CatalogError::SignIn)?
        };
        res = ask(&at, Some(auth), wait)?;
    }
    match res.status().as_u16() {
        200..=299 => Ok(res),
        401 | 403 => Err(CatalogError::SignIn),
        s => Err(CatalogError::Http(s)),
    }
}

/// The `Authorization` for a 401's challenge. Digest wins: it never sends the password itself.
fn answer(res: &Response, url: &Url, login: &mut Login) -> Option<String> {
    let asked: Vec<&str> = res.headers().get_all("www-authenticate").iter().filter_map(|v| v.to_str().ok()).collect();
    let is = |v: &&&str, scheme: &str| v.get(..scheme.len()).is_some_and(|s| s.eq_ignore_ascii_case(scheme));
    if let Some(c) = asked.iter().find(|v| is(v, "digest ")) {
        let path = url.query().map_or(url.path().to_owned(), |q| format!("{}?{q}", url.path()));
        let cnonce = md5(&format!("{:?}{:?}", std::time::Instant::now(), std::thread::current().id()));
        return digest(&c[7..], &path, &login.user, &login.pass, &cnonce[..16]);
    }
    asked.iter().find(|v| is(v, "basic"))?;
    login.basic = true;
    Some(basic(&login.user, &login.pass))
}

fn md5(s: &str) -> String {
    Md5::digest(s.as_bytes()).iter().map(|b| format!("{b:02x}")).collect()
}

/// RFC 2617/7616 Digest with MD5 (Calibre's), for a GET.
fn digest(challenge: &str, path: &str, user: &str, pass: &str, cnonce: &str) -> Option<String> {
    static PART: LazyLock<regex::Regex> =
        LazyLock::new(|| regex::Regex::new(r#"([A-Za-z]+)\s*=\s*(?:"((?:[^"\\]|\\.)*)"|([^\s,]+))"#).unwrap());
    let parts: HashMap<String, &str> = PART
        .captures_iter(challenge)
        .filter_map(|c| Some((c[1].to_lowercase(), c.get(2).or(c.get(3))?.as_str())))
        .collect();
    let (realm, nonce) = (parts.get("realm")?, parts.get("nonce")?);
    if parts.get("algorithm").is_some_and(|a| !a.eq_ignore_ascii_case("md5")) {
        return None;
    }
    let quoted = |s: &str| s.replace('\\', "\\\\").replace('"', "\\\"");
    let ha1 = md5(&format!("{user}:{realm}:{pass}"));
    let ha2 = md5(&format!("GET:{path}"));
    let mut out = format!(r#"Digest username="{}", realm="{realm}", nonce="{nonce}", uri="{path}", algorithm=MD5"#, quoted(user));
    let response = if parts.get("qop").is_some_and(|q| q.split(',').any(|q| q.trim() == "auth")) {
        out += &format!(r#", qop=auth, nc=00000001, cnonce="{cnonce}""#);
        md5(&format!("{ha1}:{nonce}:00000001:{cnonce}:auth:{ha2}"))
    } else {
        md5(&format!("{ha1}:{nonce}:{ha2}"))
    };
    out += &format!(r#", response="{response}""#);
    if let Some(o) = parts.get("opaque") {
        out += &format!(r#", opaque="{o}""#);
    }
    Some(out)
}

/// A cover, with the server's sign-in.
pub fn bytes(url: &str) -> Result<Vec<u8>> {
    let res = open(url, Duration::from_secs(30))?;
    Ok(res.bytes().map_err(|_| CatalogError::NoAnswer)?.to_vec())
}

fn text(url: &str) -> Result<(String, Url)> {
    let res = open(url, Duration::from_secs(30))?;
    let at = res.url().clone();
    let body = res.bytes().map_err(|_| CatalogError::NoAnswer)?;
    Ok((crate::net::decode_text(&body, Some("utf-8")), at))
}

// ---- Reading a feed

fn named<'a, 'i>(n: Node<'a, 'i>, name: &'static str) -> impl Iterator<Item = Node<'a, 'i>> {
    n.children().filter(move |c| c.tag_name().name() == name)
}

fn child(n: Node, name: &'static str) -> Option<String> {
    let t = named(n, name).next()?.text()?.trim().to_owned();
    (!t.is_empty()).then_some(t)
}

/// Calibre puts "TAGS: …", "SERIES: …" and "RATING: …" above the description, Kavita "File Type: …" and "Summary:".
const FACTS: [&str; 4] = ["TAGS:", "SERIES:", "RATING:", "File Type:"];

/// The lines of a description that may be escaped HTML or XHTML.
fn lines(n: Node) -> Vec<String> {
    let mut raw = String::new();
    for d in n.descendants() {
        if matches!(d.tag_name().name(), "br" | "p" | "div") {
            raw.push('\n');
        }
        if d.is_text() {
            raw += d.text().unwrap_or_default();
        }
    }
    if raw.contains('<') && raw.contains('>') {
        let marked = raw.replace("<br", "\n<br").replace("</p>", "</p>\n");
        raw = scraper::Html::parse_fragment(&marked).root_element().text().collect();
    }
    raw.lines().map(|l| l.split_whitespace().collect::<Vec<_>>().join(" ")).filter(|l| !l.is_empty() && l != "Summary:").collect()
}

/// Plain paragraphs, without the [FACTS].
fn plain(n: Node) -> String {
    lines(n).into_iter().filter(|l| !FACTS.iter().any(|k| l.starts_with(k))).collect::<Vec<_>>().join("\n")
}

/// Calibre's "The Stormlight Archive [2.50]" → the name and "2.5".
fn in_series(s: &str) -> Option<(String, Option<String>)> {
    let (name, number) = match s.strip_suffix(']').and_then(|s| s.rsplit_once('[')) {
        Some((name, n)) => (name, n.trim().parse::<f64>().ok().map(|n| n.to_string())),
        None => (s, None),
    };
    Some((name.trim().to_owned(), number)).filter(|(n, _)| !n.is_empty() && n != "None")
}

/// "412 books" → 412; "one book" → 1.
fn count(s: &str) -> Option<u32> {
    let first = s.split_whitespace().next()?;
    let digits: String = first.chars().filter(|c| c.is_ascii_digit()).collect();
    if first.eq_ignore_ascii_case("one") { Some(1) } else { digits.parse().ok() }
}

fn format_of(kind: &str, url: &Url) -> Option<&'static str> {
    let kind = kind.split(';').next().unwrap_or_default().trim().to_lowercase();
    let path = url.path().to_lowercase();
    match kind.as_str() {
        "application/epub+zip" => Some("EPUB"),
        "application/pdf" => Some("PDF"),
        "text/plain" => Some("TXT"),
        "application/x-mobipocket-ebook" => Some("MOBI"),
        "application/x-mobi8-ebook" | "application/vnd.amazon.mobi8-ebook" | "application/vnd.amazon.ebook" => Some("AZW3"),
        "image/vnd.djvu" | "image/x-djvu" | "image/x.djvu" | "image/djvu" => Some("DJVU"),
        k if k.contains("fb2") || k.contains("fictionbook") => Some("FB2"),
        "" | "application/octet-stream" | "application/zip" => crate::import::format_of(&path).map(|f| f.1),
        _ => None,
    }
}

/// Kavita writes "application/epub+zip" where a description goes.
fn is_kind(s: &str) -> bool {
    s.starts_with("application/") && !s.contains(' ')
}

/// Kavita's "⭘ High School DxD - High School DxD, Vol. 3" in the list "High School DxD - Storyline": the circle is
/// how far it was read there, and the series is already the page's title.
fn untangle(title: &str, list: &str) -> Option<String> {
    let t = title.strip_prefix(['⭘', '◔', '◑', '◕', '⬤'])?.trim_start();
    let own = t.match_indices(" - ").filter(|(i, _)| list == &t[..*i] || list.starts_with(&t[..i + 3])).last();
    let rest = own.map_or(t, |(i, sep)| t[i + sep.len()..].trim());
    Some(if rest.is_empty() { t } else { rest }.to_owned())
}

/// None for a book with no file Booktale opens (comics, audiobooks).
fn entry(n: Node, base: &Url) -> Option<Entry> {
    let mut e = Entry { id: child(n, "id").unwrap_or_default(), title: child(n, "title")?, ..Entry::default() };
    let authors: Vec<String> = named(n, "author").filter_map(|a| child(a, "name")).collect();
    e.author = (!authors.is_empty()).then(|| authors.join(", "));
    e.about = named(n, "content").chain(named(n, "summary")).map(plain).find(|t| !t.is_empty() && !is_kind(t)).unwrap_or_default();
    // The facts stand above the description; a line inside it that looks like one isn't.
    for l in named(n, "content").flat_map(lines).take_while(|l| FACTS.iter().any(|k| l.starts_with(k))) {
        if let Some(tags) = l.strip_prefix("TAGS:") {
            e.tags = tags.split(',').map(|t| t.trim().to_owned()).filter(|t| !t.is_empty()).collect();
        } else if let Some((name, number)) = l.strip_prefix("SERIES:").and_then(in_series) {
            (e.series, e.number) = (Some(name), number);
        }
    }
    if e.tags.is_empty() {
        e.tags = named(n, "category").filter_map(|c| c.attribute("label").or(c.attribute("term"))).map(|t| t.trim().to_owned()).filter(|t| !t.is_empty()).collect();
    }
    let (mut large, mut offered) = (None, false);
    for l in named(n, "link") {
        let (rel, kind) = (l.attribute("rel").unwrap_or_default(), l.attribute("type").unwrap_or_default());
        let Some(url) = l.attribute("href").and_then(|h| base.join(h).ok()) else { continue };
        if !matches!(url.scheme(), "http" | "https") {
            continue;
        }
        if let Some(how) = rel.strip_prefix("http://opds-spec.org/acquisition") {
            offered = true;
            if !matches!(how, "" | "/" | "/open-access") {
                continue; // bought, borrowed or a sample: not a book to download
            }
            if let Some(f) = format_of(kind, &url).filter(|f| !e.files.iter().any(|x| x.format == *f)) {
                let size = l.attribute("length").and_then(|v| v.parse().ok());
                e.files.push(BookFile { format: f.into(), url: url.into(), size });
            }
        } else if rel.ends_with("/thumbnail") {
            e.cover = Some(url.into());
        } else if rel.ends_with("opds-spec.org/image") || rel.ends_with("opds-spec.org/cover") {
            large = Some(url.into());
        } else if kind.starts_with("application/atom+xml") && !matches!(rel, "self" | "alternate" | "related") && e.href.is_none() {
            e.newest = rel == "http://opds-spec.org/sort/new";
            e.href = Some(url.into());
        }
    }
    // The larger picture: a thumbnail is often smaller than a cover on a phone.
    // Kavita gives a library a picture's address even when it has none.
    e.cover = large.or(e.cover).filter(|c| !c.contains("/library-cover"));
    e.files.sort_by_key(|f| crate::import::format_rank(&f.format));
    if e.files.is_empty() && (offered || e.href.is_none()) {
        return None;
    }
    if e.files.is_empty() {
        e.count = count(&e.about).filter(|_| e.about.len() < 40);
    }
    Some(e)
}

fn parse(xml: &str, base: &Url) -> Result<Feed> {
    let doc = Document::parse(xml.trim_start()).map_err(|_| CatalogError::NotCatalogue)?;
    let root = doc.root_element();
    if root.tag_name().name() != "feed" {
        return Err(CatalogError::NotCatalogue);
    }
    let link = |rel: &str| {
        named(root, "link").filter(|l| l.attribute("rel") == Some(rel)).filter_map(|l| base.join(l.attribute("href")?).ok()).map(String::from).next()
    };
    let title = child(root, "title").unwrap_or_default();
    let mut entries: Vec<Entry> = named(root, "entry").filter_map(|n| entry(n, base)).collect();
    for e in &mut entries {
        if let Some(t) = untangle(&e.title, &title) {
            e.title = t;
        }
    }
    Ok(Feed {
        title,
        entries,
        next: link("next"),
        total: child(root, "totalResults").and_then(|t| t.parse().ok()),
        search: link("search"),
        last: link("last"),
    })
}

/// One page of a list.
pub fn page(url: &str) -> Result<Feed> {
    let (xml, at) = text(url)?;
    parse(&xml, &at)
}

// ---- Finding the catalogue

/// The addresses `typed` may mean. A server at home is plain http; a password for anywhere else never goes out
/// unencrypted unless the reader typed "http://" themself.
fn addresses(kind: &str, typed: &str) -> Vec<String> {
    let typed = typed.trim().trim_end_matches('/');
    let schemes: &[&str] = if typed.contains("://") {
        &[""]
    } else if at_home(typed) {
        &["http://", "https://"]
    } else {
        &["https://"]
    };
    let ends: &[&str] = match kind {
        _ if typed.to_lowercase().contains("/opds") => &[""],
        "calibre" => &["/opds"],
        "komga" => &["/opds/v1.2/catalog"],
        "bookorbit" => &["/api/v1/opds"],
        "kavita" => &[""],
        _ => &["", "/opds", "/opds/v1.2/catalog"],
    };
    // Copied from a browser, it ends in the page that was open ("/dashboard"): then the server itself is worth a try.
    // Second, because a server can also live under a path.
    let bare = typed.split(['?', '#']).next().unwrap_or_default().trim_end_matches('/');
    let host = bare.find("://").map_or(0, |i| i + 3);
    let root = bare[host..].find('/').map(|i| &bare[..host + i]).filter(|_| ends != [""]);
    let typed = if root.is_some() { bare } else { typed };
    [Some(typed), root]
        .into_iter()
        .flatten()
        .flat_map(|t| schemes.iter().flat_map(move |s| ends.iter().map(move |e| format!("{s}{t}{e}"))))
        .collect()
}

fn at_home(typed: &str) -> bool {
    let Ok(u) = Url::parse(&format!("http://{typed}")) else { return false };
    let host = u.host_str().unwrap_or_default().trim_matches(['[', ']']);
    match host.parse::<std::net::IpAddr>() {
        Ok(std::net::IpAddr::V4(ip)) => ip.is_private() || ip.is_loopback() || ip.is_link_local(),
        Ok(std::net::IpAddr::V6(ip)) => ip.is_loopback() || ip.is_unique_local() || ip.is_unicast_link_local(),
        Err(_) => !host.contains('.') || [".local", ".lan", ".home", ".internal", ".home.arpa"].iter().any(|e| host.ends_with(e)),
    }
}

/// Find and open the catalogue at what the reader typed. Returns its address and its own name.
pub fn connect(kind: &str, typed: &str, user: &str, pass: &str) -> Result<(String, String)> {
    let mut worst = CatalogError::NoAnswer;
    for url in addresses(kind, typed) {
        if !user.is_empty() {
            set_login(&url, user, pass);
        }
        match page(&url) {
            Ok(f) => return Ok((url, f.title)),
            Err(e) => {
                if !user.is_empty() {
                    set_login(&url, "", "");
                }
                if e == CatalogError::SignIn {
                    return Err(e);
                }
                if e != CatalogError::NoAnswer {
                    worst = e;
                }
            }
        }
    }
    // Something is there, only not a catalogue.
    Err(if matches!(worst, CatalogError::Http(400..=499)) { CatalogError::NotCatalogue } else { worst })
}

// ---- The front page

#[derive(Debug, Clone, Copy, PartialEq)]
enum Way {
    New,
    All,
    Facet(&'static str),
    Other,
}

/// Which way in an entry of the front page is.
fn way(e: &Entry) -> Way {
    // Calibre's addresses say so in any language: /opds/navcatalog/<hex of "Onewest", "Nauthors", …>.
    if let Some(name) = e.href.as_deref().and_then(|h| calibre_name(h, "navcatalog")) {
        return match name.as_str() {
            "Onewest" => Way::New,
            "Otitle" => Way::All,
            "Nauthors" => Way::Facet("Authors"),
            "Nseries" => Way::Facet("Series"),
            "Ntags" => Way::Facet("Tags"),
            _ => Way::Other,
        };
    }
    let t = e.title.to_lowercase();
    match t.strip_prefix("by ").unwrap_or(&t) {
        _ if e.newest => Way::New,
        "newest" | "recently added" | "latest books" | "new books" | "recent additions" | "recent" | "recent books" => Way::New,
        "all books" | "books" | "title" => Way::All,
        "authors" | "author" | "all authors" => Way::Facet("Authors"),
        "series" | "all series" => Way::Facet("Series"),
        "tags" | "genres" | "categories" => Way::Facet("Tags"),
        _ => Way::Other,
    }
}

fn calibre_name(href: &str, part: &str) -> Option<String> {
    let u = Url::parse(href).ok()?;
    let parts: Vec<&str> = u.path_segments()?.collect();
    let hex = parts.get(parts.iter().position(|p| *p == part)? + 1)?;
    let bytes: Option<Vec<u8>> = (0..hex.len() / 2).map(|i| u8::from_str_radix(hex.get(i * 2..i * 2 + 2)?, 16).ok()).collect();
    String::from_utf8(bytes?).ok()
}

/// How many entries `feed`'s whole list has: said outright, or worked out from its last page.
fn total(feed: &Feed) -> Option<u32> {
    if feed.total.is_some() {
        return feed.total;
    }
    if feed.next.is_none() {
        return Some(feed.entries.len() as u32);
    }
    let last = feed.last.as_deref()?;
    let url = Url::parse(last).ok()?;
    let ask = |name: &str| url.query_pairs().find(|(k, _)| k == name)?.1.parse::<u32>().ok();
    // Calibre says where the last page starts, BookOrbit which one it is.
    let offset = ask("offset").or_else(|| ask("page")?.checked_sub(1)?.checked_mul(ask("size")?))?;
    Some(offset + page(last).ok()?.entries.len() as u32)
}

/// Calibre cuts a long list of authors or tags into "A", "B", … each with its count.
fn lettered(feed: &Feed) -> bool {
    !feed.entries.is_empty() && feed.entries.iter().all(|e| e.href.as_deref().is_some_and(|h| h.contains("/opds/categorygroup/")))
}

pub fn home(address: &str) -> Result<Home> {
    let mut root = page(address)?;
    let mut out = Home { title: std::mem::take(&mut root.title), search: root.search.take(), ..Home::default() };
    if root.entries.iter().any(|e| !e.files.is_empty()) {
        out.total = total(&root);
        (out.rows, root.entries) = root.entries.into_iter().partition(|e| e.files.is_empty());
        out.all = root;
        return Ok(out);
    }
    let (mut fresh, mut all) = (None, None);
    for e in root.entries {
        let href = e.href.clone().unwrap_or_default();
        match way(&e) {
            Way::New if fresh.is_none() => fresh = Some(href),
            Way::All if all.is_none() => all = Some(href),
            Way::Facet(label) if !out.facets.iter().any(|f| f.label == label) => {
                out.facets.push(Facet { label: label.into(), href, count: None });
            }
            _ => out.rows.push(e),
        }
    }
    out.facets.sort_by_key(|f| ["Authors", "Series", "Tags"].iter().position(|l| *l == f.label));
    // Every list at once. One that fails leaves its part out; the front page itself did open.
    std::thread::scope(|s| {
        let new = s.spawn(|| fresh.and_then(|h| page(&h).ok()));
        let books = s.spawn(|| {
            let feed = page(&all?).ok()?;
            Some((total(&feed), feed))
        });
        for f in &mut out.facets {
            s.spawn(|| {
                let Ok(feed) = page(&f.href) else { return };
                f.count = if lettered(&feed) { Some(feed.entries.iter().filter_map(|e| e.count).sum()) } else { total(&feed) };
            });
        }
        out.fresh = new.join().ok().flatten().unwrap_or_default();
        if let Some((n, feed)) = books.join().ok().flatten() {
            (out.total, out.all) = (n, feed);
        }
    });
    Ok(out)
}

/// Every author, series or tag of a [Facet], however the server cuts the list up.
pub fn groups(href: &str) -> Result<Vec<Entry>> {
    fn whole(first: Feed) -> Result<Vec<Entry>> {
        let (mut out, mut next, mut seen) = (first.entries, first.next, HashSet::new());
        while let Some(url) = next.take().filter(|u| seen.insert(u.clone())) {
            let feed = page(&url)?;
            out.extend(feed.entries);
            next = feed.next;
        }
        Ok(out)
    }
    let first = page(href)?;
    if !lettered(&first) {
        return whole(first);
    }
    let letters = whole(first)?;
    let mut out = Vec::new();
    for some in letters.chunks(6) {
        let parts: Vec<Result<Vec<Entry>>> = std::thread::scope(|s| {
            let jobs: Vec<_> = some.iter().map(|e| s.spawn(|| whole(page(e.href.as_deref().unwrap_or_default())?))).collect();
            jobs.into_iter().map(|j| j.join().unwrap_or(Err(CatalogError::NoAnswer))).collect()
        });
        for p in parts {
            out.extend(p?);
        }
    }
    Ok(out)
}

/// `with` is [Home::search]: an address with a place for the words, or an OpenSearch description of one.
pub fn search(with: &str, words: &str) -> Result<Feed> {
    // Komga's catalogue only finds series by name; its own API finds books and authors.
    if let Some((root, _)) = with.split_once("/opds/v1.2/") {
        if let Some(found) = komga(root, words).filter(|f| !f.entries.is_empty()) {
            return Ok(found);
        }
    }
    // Kavita's finds series, and its own API the books in them.
    let inside = with.split_once("/api/opds/").map(|(root, key)| kavita(root, key.split('/').next().unwrap_or_default(), words));
    let mut feed = listed(with, words)?;
    if let Some(mut books) = inside.flatten() {
        // A series of one book, named after it, is that book.
        feed.entries.retain(|e| !books.iter().any(|b| b.title == e.title));
        books.append(&mut feed.entries);
        feed.entries = books;
    }
    Ok(feed)
}

/// What the catalogue's own search says.
fn listed(with: &str, words: &str) -> Result<Feed> {
    let place = |s: &str| s.contains("{searchTerms}") || s.contains("%7BsearchTerms%7D");
    let mut template = with.to_owned();
    if !place(&template) {
        let (xml, at) = text(with)?;
        let doc = Document::parse(xml.trim_start()).map_err(|_| CatalogError::NotCatalogue)?;
        template = named(doc.root_element(), "Url")
            .filter(|n| n.attribute("type").is_some_and(|t| t.starts_with("application/atom+xml")))
            .filter_map(|n| at.join(n.attribute("template")?).ok())
            .map(String::from)
            .find(|t| place(t))
            .ok_or(CatalogError::NotCatalogue)?;
    }
    page(&fill(&template, words))
}

/// Books on the Komga at `root` whose title or author has `words`.
// ponytail: the first 200; pages when someone needs the 201st match.
fn komga(root: &str, words: &str) -> Option<Feed> {
    // Its search has a syntax of its own; none of it is meant here.
    // The outer brackets matter: Komga adds "*:*" after it, which would make a bare OR match every book.
    let words = words.to_lowercase().replace(|c: char| r#"+-&|!(){}[]^"~*?:\/"#.contains(c), " ");
    let mut url = Url::parse(&format!("{root}/api/v1/books")).ok()?;
    let ask = format!("(({}) OR author:({}))", words.trim(), words.trim());
    url.query_pairs_mut().append_pair("search", &ask).append_pair("size", "200");
    let found: serde_json::Value = serde_json::from_str(&text(url.as_str()).ok()?.0).ok()?;
    let entries = found["content"].as_array()?.iter().filter_map(|b| {
        let (id, meta) = (b["id"].as_str()?, &b["metadata"]);
        let at = format!("{root}/api/v1/books/{id}");
        let format = format_of(b["media"]["mediaType"].as_str().filter(|k| !k.is_empty())?, &url)?;
        let mut authors: Vec<&str> = meta["authors"].as_array()?.iter().filter_map(|a| a["name"].as_str()).collect();
        authors.dedup();
        Some(Entry {
            id: id.into(),
            title: meta["title"].as_str().or(b["name"].as_str())?.into(),
            author: (!authors.is_empty()).then(|| authors.join(", ")),
            about: meta["summary"].as_str().unwrap_or_default().into(),
            cover: Some(format!("{at}/thumbnail")),
            files: vec![BookFile { format: format.into(), url: format!("{at}/file"), size: b["sizeBytes"].as_u64() }],
            series: b["seriesTitle"].as_str().filter(|s| !s.is_empty() && b["oneshot"] != true).map(Into::into),
            number: meta["number"].as_str().filter(|n| !n.is_empty()).map(Into::into),
            tags: meta["tags"].as_array().into_iter().flatten().filter_map(|t| t.as_str()).map(Into::into).collect(),
            ..Entry::default()
        })
    });
    Some(Feed { entries: entries.collect(), ..Feed::default() })
}

/// Books on the Kavita at `root` whose title has `words`, each read from its page in the catalogue. `key` is the one
/// in the catalogue's address.
// ponytail: the first 30, as each is two requests.
fn kavita(root: &str, key: &str, words: &str) -> Option<Vec<Entry>> {
    let ask = |path: &str, name: &str, value: &str| -> Option<serde_json::Value> {
        let url = Url::parse_with_params(&format!("{root}/api/Search/{path}"), [(name, value), ("apiKey", key)]).ok()?;
        serde_json::from_str(&text(url.as_str()).ok()?.0).ok()
    };
    let found = ask("search", "queryString", words)?;
    let chapters: Vec<(u64, u64)> =
        found["chapters"].as_array()?.iter().filter_map(|c| Some((c["id"].as_u64()?, c["volumeId"].as_u64()?))).take(30).collect();
    let one = |(chapter, volume): (u64, u64)| -> Option<Vec<Entry>> {
        let series = ask("series-for-chapter", "chapterId", &chapter.to_string())?["id"].as_u64()?;
        let feed = page(&format!("{root}/api/opds/{key}/series/{series}/volume/{volume}/chapter/{chapter}")).ok()?;
        Some(feed.entries.into_iter().filter(|e| !e.files.is_empty()).collect())
    };
    let mut out = Vec::new();
    for some in chapters.chunks(6) {
        out.extend(std::thread::scope(|s| {
            let jobs: Vec<_> = some.iter().map(|c| s.spawn(|| one(*c))).collect();
            jobs.into_iter().filter_map(|j| j.join().ok().flatten()).flatten().collect::<Vec<_>>()
        }));
    }
    Some(out)
}

fn fill(template: &str, words: &str) -> String {
    static OTHER: LazyLock<regex::Regex> = LazyLock::new(|| regex::Regex::new(r"(\{|%7B)[A-Za-z:]+\??(\}|%7D|%3F%7D)").unwrap());
    let words: String = words.trim().bytes().map(|b| if b.is_ascii_alphanumeric() { (b as char).to_string() } else { format!("%{b:02X}") }).collect();
    let filled = template.replace("{searchTerms}", &words).replace("%7BsearchTerms%7D", &words);
    OTHER.replace_all(&filled, "").into_owned()
}

// ---- Downloading

static PROGRESS: LazyLock<Mutex<HashMap<String, u32>>> = LazyLock::new(Mutex::default);

/// How far the download called `id` is, in percent.
pub fn progress(id: &str) -> Option<u32> {
    lock(&PROGRESS).get(id).copied()
}

/// Largest file taken: a wrong or hostile server can't fill the phone.
const LARGEST: u64 = 2 * 1024 * 1024 * 1024;

/// Write a download to `to`, counting its [progress]. `size` stands in when the server doesn't say.
pub(crate) fn save(id: &str, mut res: Response, size: Option<u64>, to: &Path) -> std::io::Result<()> {
    struct Done<'a>(&'a str);
    impl Drop for Done<'_> {
        fn drop(&mut self) {
            lock(&PROGRESS).remove(self.0);
        }
    }
    lock(&PROGRESS).insert(id.to_owned(), 0);
    let _done = Done(id);
    let all = res.content_length().or(size).filter(|n| *n > 0);
    let mut file = std::fs::File::create(to)?;
    let (mut buf, mut got) = (vec![0u8; 64 * 1024], 0u64);
    loop {
        let n = res.read(&mut buf)?;
        if n == 0 {
            break;
        }
        got += n as u64;
        if got > LARGEST {
            return Err(std::io::Error::other("too large"));
        }
        file.write_all(&buf[..n])?;
        if let Some(all) = all {
            lock(&PROGRESS).insert(id.to_owned(), (got * 100 / all).min(99) as u32);
        }
    }
    file.sync_all()
}

pub fn download(url: &str, size: Option<u64>, to: &Path) -> Result<()> {
    let res = open(url, Duration::from_secs(1800))?;
    save(url, res, size, to).map_err(|_| {
        let _ = std::fs::remove_file(to);
        CatalogError::NoAnswer
    })
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::net::TcpListener;

    /// A server answering each path with (status, extra headers, body); 401 with `challenge` until signed in.
    fn serve(pages: Vec<(&'static str, String)>, challenge: &'static str) -> String {
        let site = TcpListener::bind("127.0.0.1:0").unwrap();
        let root = format!("http://{}", site.local_addr().unwrap());
        std::thread::spawn(move || {
            for s in site.incoming() {
                let (mut s, mut buf) = (s.unwrap(), [0; 4096]);
                let n = s.read(&mut buf).unwrap_or(0);
                let req = String::from_utf8_lossy(&buf[..n]).into_owned();
                let path = req.split(' ').nth(1).unwrap_or_default().to_owned();
                let signed = req.lines().find(|l| l.to_lowercase().starts_with("authorization:")).unwrap_or_default().to_owned();
                let ok = challenge.is_empty()
                    || signed.contains("Basic YW5uOnBhc3M=") && challenge.starts_with("Basic")
                    || signed.contains(r#"username="ann""#) && signed.contains(&format!(r#"uri="{path}""#));
                let (line, body) = match pages.iter().find(|p| p.0 == path) {
                    _ if !ok => (format!("401 No\r\nWWW-Authenticate: {challenge}"), String::new()),
                    Some(p) => ("200 OK".into(), p.1.clone()),
                    None => ("404 Not Found".into(), String::new()),
                };
                let _ = write!(s, "HTTP/1.1 {line}\r\nConnection: close\r\nContent-Length: {}\r\n\r\n{body}", body.len());
            }
        });
        root
    }

    fn feed(inside: &str) -> String {
        format!(r#"<?xml version="1.0"?><feed xmlns="http://www.w3.org/2005/Atom" xmlns:opensearch="http://a9.com/-/spec/opensearch/1.1/"><title>calibre Library</title>{inside}</feed>"#)
    }

    fn nav(title: &str, href: &str, about: &str) -> String {
        format!(r#"<entry><title>{title}</title><id>{href}</id><content type="text">{about}</content><link type="application/atom+xml;type=feed;profile=opds-catalog" href="{href}"/></entry>"#)
    }

    fn book(title: &str) -> String {
        format!(
            r#"<entry><title>{title}</title><author><name>Jane Austen</name></author><id>urn:uuid:{title}</id>
            <content type="xhtml"><div xmlns="http://www.w3.org/1999/xhtml">RATING: ★★★★<br/>TAGS: Classics, Love Stories<br/>SERIES: The Novels [2.50]<br/><p>A story.</p><p>Of sense.</p></div></content>
            <link type="application/x-mobipocket-ebook" href="/get/mobi/1" rel="http://opds-spec.org/acquisition"/>
            <link type="application/pdf" href="/get/pdf/1" rel="http://opds-spec.org/acquisition"/>
            <link type="application/epub+zip" href="/get/epub/1/lib" rel="http://opds-spec.org/acquisition" length="1200"/>
            <link type="image/jpeg" href="/get/thumb/1" rel="http://opds-spec.org/thumbnail"/>
            <link type="image/jpeg" href="/get/cover/1" rel="http://opds-spec.org/cover"/></entry>"#
        )
    }

    fn hex(s: &str) -> String {
        s.bytes().map(|b| format!("{b:02x}")).collect()
    }

    #[test]
    fn digest_matches_the_rfc_example() {
        let a = digest(
            r#"realm="testrealm@host.com", qop="auth,auth-int", nonce="dcd98b7102dd2f0e8b11d0f600bfb0c093", opaque="5ccc069c403ebaf9f0171e9517f40e41""#,
            "/dir/index.html",
            "Mufasa",
            "Circle Of Life",
            "0a4f113b",
        )
        .unwrap();
        assert!(a.contains(r#"response="6629fae49393a05397450978507c4ef1""#), "{a}");
    }

    #[test]
    fn a_calibre_front_page_in_any_language() {
        let at = |n: &str| format!("/opds/navcatalog/{}?library_id=l", hex(n));
        let leak = |s: String| -> &'static str { s.leak() };
        let root = serve(
            vec![
                ("/opds", feed(&format!(
                    r#"<link rel="search" type="application/atom+xml" href="/opds/search/{{searchTerms}}"/>{}{}{}{}{}"#,
                    nav("Nach Neueste", &at("Onewest"), "x"), nav("Nach Titel", &at("Otitle"), "x"), nav("Nach Schlagwort", &at("Ntags"), "x"),
                    nav("Nach Autoren", &at("Nauthors"), "x"), nav("Nach Verlag", &at("Npublisher"), "x"),
                ))),
                (leak(at("Onewest")), feed(&book("Emma"))),
                (leak(at("Otitle")), feed(&format!(r#"<link rel="next" href="/opds/t?offset=30"/><link rel="last" href="/opds/t?offset=60"/>{}"#, book("Emma")))),
                ("/opds/t?offset=60", feed(&(book("Persuasion") + &book("Sanditon")))),
                (leak(at("Nauthors")), feed(&(nav("A", "/opds/categorygroup/61/A", "2 items") + &nav("B", "/opds/categorygroup/61/B", "one item")))),
                ("/opds/categorygroup/61/A", feed(&(nav("Austen", "/opds/category/1", "6 books") + &nav("Atwood", "/opds/category/2", "one book")))),
                ("/opds/categorygroup/61/B", feed(&nav("Brontë", "/opds/category/3", "3 books"))),
                (leak(at("Ntags")), feed(&nav("Classics", "/opds/category/4", "9 books"))),
                ("/opds/search/jane%20austen", feed(&book("Emma"))),
            ],
            r#"Digest realm="calibre", nonce="abc", algorithm="MD5", qop="auth""#,
        );
        let typed = root.trim_start_matches("http://");
        assert_eq!(connect("calibre", typed, "", ""), Err(CatalogError::SignIn));
        let (address, title) = connect("calibre", typed, "ann", "pass").unwrap();
        assert_eq!((address.as_str(), title.as_str()), (format!("{root}/opds").as_str(), "calibre Library"));

        let h = home(&address).unwrap();
        assert_eq!(h.total, Some(62));
        assert_eq!(h.facets.iter().map(|f| (f.label.as_str(), f.count)).collect::<Vec<_>>(), [("Authors", Some(3)), ("Tags", Some(1))]);
        assert_eq!(h.rows.len(), 1, "the publishers stay a row");
        let b = &h.fresh.entries[0];
        assert_eq!((b.author.as_deref(), b.about.as_str()), (Some("Jane Austen"), "A story.\nOf sense."));
        assert_eq!((b.series.as_deref(), b.number.as_deref()), (Some("The Novels"), Some("2.5")));
        assert_eq!(b.tags, ["Classics", "Love Stories"]);
        assert_eq!(in_series("Loose Ends"), Some(("Loose Ends".into(), None)));
        assert_eq!(b.files.iter().map(|f| f.format.as_str()).collect::<Vec<_>>(), ["EPUB", "MOBI", "PDF"]);
        assert_eq!(b.cover.as_deref(), Some(format!("{root}/get/cover/1").as_str()));

        let people = groups(&h.facets[0].href).unwrap();
        assert_eq!(people.iter().map(|e| (e.title.as_str(), e.count)).collect::<Vec<_>>(), [("Austen", Some(6)), ("Atwood", Some(1)), ("Brontë", Some(3))]);
        assert_eq!(search(h.search.as_deref().unwrap(), "jane austen").unwrap().entries.len(), 1);
        assert!(signed_in(&format!("{root}/get/cover/1")) && !signed_in("http://127.0.0.1:1/get/cover/1"), "one server's login stays there");
    }

    #[test]
    fn a_catalogue_of_libraries_and_series() {
        let series = r#"<entry><title>Dune</title><id>5</id><summary>Format: Epub</summary>
            <link rel="subsection" type="application/atom+xml;profile=opds-catalog;kind=navigation" href="/api/opds/k/series/5"/>
            <link rel="http://opds-spec.org/image" type="image/jpeg" href="/api/image/5"/></entry>"#;
        let root = serve(
            vec![
                ("/api/opds/k", feed(&(nav("Recently Added", "/api/opds/k/recent", "") + &nav("All Libraries", "/api/opds/k/libraries", "")))),
                ("/api/opds/k/recent", feed(series)),
            ],
            "",
        );
        let (address, _) = connect("kavita", &format!("{root}/api/opds/k"), "", "").unwrap();
        let h = home(&address).unwrap();
        assert_eq!((h.fresh.entries[0].title.as_str(), h.fresh.entries[0].files.len()), ("Dune", 0));
        assert!(h.fresh.entries[0].cover.is_some() && h.fresh.entries[0].href.is_some());
        assert_eq!(h.rows[0].title, "All Libraries");
        assert_eq!(connect("calibre", &root, "", ""), Err(CatalogError::NotCatalogue));
    }

    #[test]
    fn passwords_go_out_unencrypted_only_at_home() {
        assert_eq!(addresses("calibre", "192.168.1.20:8080/"), ["http://192.168.1.20:8080/opds", "https://192.168.1.20:8080/opds"]);
        assert_eq!(addresses("komga", "attic-pc:25600")[0], "http://attic-pc:25600/opds/v1.2/catalog");
        assert_eq!(addresses("calibre", "books.example.org"), ["https://books.example.org/opds"]);
        assert_eq!(addresses("kavita", "http://a.b/api/opds/k"), ["http://a.b/api/opds/k"]);
        assert_eq!(
            addresses("komga", "http://192.168.1.20:25600/libraries/all?page=1"),
            ["http://192.168.1.20:25600/libraries/all/opds/v1.2/catalog", "http://192.168.1.20:25600/opds/v1.2/catalog"]
        );
        assert_eq!(addresses("bookorbit", "http://192.168.1.20:3000/"), ["http://192.168.1.20:3000/api/v1/opds"]);
    }

    #[test]
    fn a_download_lands_whole_and_basic_sign_in_works() {
        let root = serve(vec![("/get", "hello".repeat(1000))], r#"Basic realm="Realm""#);
        let dir = tempfile::tempdir().unwrap();
        let to = dir.path().join("a.epub");
        assert_eq!(download(&format!("{root}/get"), None, &to), Err(CatalogError::SignIn));
        set_login(&root, "ann", "pass");
        download(&format!("{root}/get"), None, &to).unwrap();
        assert_eq!(std::fs::read(&to).unwrap().len(), 5000);
        assert_eq!(progress(&format!("{root}/get")), None);
        assert_eq!(download(&format!("{root}/nothing"), None, &to), Err(CatalogError::Http(404)));
    }

    #[test]
    fn search_words_fill_any_template() {
        assert_eq!(fill("http://a/s?q={searchTerms}&p={startPage?}", "a&b é"), "http://a/s?q=a%26b%20%C3%A9&p=");
        assert_eq!(fill("http://a/s/%7BsearchTerms%7D", "x"), "http://a/s/x");
    }

    #[test]
    fn kavita_titles_lose_the_circle_and_the_series() {
        let t = |title, list| untangle(title, list);
        assert_eq!(t("⭘ The Brand Gap - The Brand Gap", "The Brand Gap - Storyline").unwrap(), "The Brand Gap");
        assert_eq!(t("◑ DxD - DxD, Vol. 3", "DxD").unwrap(), "DxD, Vol. 3");
        assert_eq!(t("⬤ Re - Zero - Book 1", "Re - Zero - Storyline").unwrap(), "Book 1");
        assert_eq!(t("⭘ Other - Book", "DxD").unwrap(), "Other - Book");
        assert_eq!(t("DxD - Volume 22", "DxD"), None);
    }

    #[test]
    fn komga_search_finds_books() {
        let book = r#"{"content":[
            {"id":"B1","name":"f","sizeBytes":7,"media":{"mediaType":"application/epub+zip"},
             "metadata":{"title":"Dawnshard","summary":"","authors":[{"name":"Ann","role":"writer"}]}},
            {"id":"B2","name":"c","sizeBytes":7,"media":{"mediaType":"application/zip"},"metadata":{"title":"Comic","authors":[]}}]}"#;
        let root = serve(vec![("/api/v1/books?search=%28%28dawn+x%29+OR+author%3A%28dawn+x%29%29&size=200", book.into())], "");
        let found = search(&format!("{root}/opds/v1.2/search"), "Dawn:x").unwrap();
        assert_eq!(found.entries.len(), 1);
        let e = &found.entries[0];
        assert_eq!((e.title.as_str(), e.author.as_deref(), e.id.as_str()), ("Dawnshard", Some("Ann"), "B1"));
        assert_eq!(e.files[0].url, format!("{root}/api/v1/books/B1/file"));
    }

    #[test]
    fn kavita_search_finds_books_inside_series() {
        let entry = |t: &str, link: &str| format!("<entry><id>{t}</id><title>{t}</title>{link}</entry>");
        let feed = |t: &str, e: String| format!("<feed><title>{t}</title>{e}</feed>");
        let folder = r#"<link rel="subsection" type="application/atom+xml" href="/s"/>"#;
        let file = r#"<content type="text">application/epub+zip</content><summary>File Type: epub+zip - 1 MB
            Summary: 
            Good.</summary><link rel="http://opds-spec.org/acquisition/open-access" type="application/epub+zip" href="/f.epub"/>"#;
        let root = serve(
            vec![
                ("/api/Search/search?queryString=dawn&apiKey=k", r#"{"chapters":[{"id":5,"volumeId":4}]}"#.into()),
                ("/api/Search/series-for-chapter?chapterId=5&apiKey=k", r#"{"id":3}"#.into()),
                ("/api/opds/k/series/3/volume/4/chapter/5", feed("Storm - Volume 1 - x", entry("⭘ Storm - Dawnshard", file))),
                ("/api/opds/k/series?query=dawn", feed("Search", entry("Dawnshard", folder) + &entry("Dawn Saga", folder))),
            ],
            "",
        );
        let found = search(&format!("{root}/api/opds/k/series?query={{searchTerms}}"), "dawn").unwrap();
        assert_eq!(found.entries.iter().map(|e| e.title.as_str()).collect::<Vec<_>>(), ["Dawnshard", "Dawn Saga"]);
        assert_eq!((found.entries[0].files.len(), found.entries[0].about.as_str()), (1, "Good."));
    }

    #[test]
    fn a_bookorbit_front_page() {
        const NAV: &str = "application/atom+xml;profile=opds-catalog;kind=navigation";
        let entry = |t: &str, about: &str, to: &str| {
            format!(r#"<entry><title>{t}</title><id>{t}</id><content type="text">{about}</content><link rel="subsection" href="/api/v1/opds{to}" type="{NAV}"/></entry>"#)
        };
        let feed = |head: &str, rest: String| format!("<feed><title>x</title>{head}{rest}</feed>");
        let book = r#"<opensearch:totalResults xmlns:opensearch="http://a9.com/-/spec/opensearch/1.1/">84</opensearch:totalResults>
            <entry><title>Emma</title><id>urn:bookorbit:book:3</id><author><name>Jane Austen</name></author><content type="text"/>
            <link rel="http://opds-spec.org/sort/series" href="/api/v1/opds/catalog?seriesId=1" title="S"/>
            <link rel="http://opds-spec.org/image" href="/api/v1/opds/3/cover?t=a" type="image/jpeg"/>
            <link rel="http://opds-spec.org/acquisition" href="/api/v1/opds/3/download?fileId=9" type="application/epub+zip" title="EPUB"/>
            <link rel="http://opds-spec.org/acquisition" href="/api/v1/opds/3/download?fileId=8" type="audio/mp4" title="M4B"/></entry>"#;
        let more = r#"<link rel="next" href="/api/v1/opds/authors?page=2&amp;size=50"/><link rel="last" href="/api/v1/opds/authors?page=2&amp;size=50"/>"#;
        let root = serve(
            vec![
                (
                    "/api/v1/opds",
                    feed(
                        r#"<link rel="search" href="/api/v1/opds/search.opds" type="application/opensearchdescription+xml"/>"#,
                        entry("All Books", "Browse the full catalog", "/catalog")
                            + &entry("Recent Books", "Recently added books", "/recent")
                            + &entry("Libraries", "Browse by library", "/libraries")
                            + &entry("Authors", "Browse by author", "/authors"),
                    ),
                ),
                ("/api/v1/opds/catalog", feed("", book.into())),
                ("/api/v1/opds/recent", feed("", book.into())),
                ("/api/v1/opds/authors", feed(more, entry("Jane Austen", "6 books", "/catalog?authorId=1"))),
                ("/api/v1/opds/authors?page=2&size=50", feed("", entry("Zadie", "1 books", "/catalog?authorId=2"))),
            ],
            "Basic realm=\"bookorbit OPDS\"",
        );
        assert_eq!(connect("bookorbit", &root, "", ""), Err(CatalogError::SignIn));
        let (address, _) = connect("bookorbit", &format!("{root}/"), "ann", "pass").unwrap();
        assert_eq!(address, format!("{root}/api/v1/opds"));
        let h = home(&address).unwrap();
        assert_eq!((h.total, h.fresh.entries.len(), h.all.entries[0].files.len()), (Some(84), 1, 1));
        assert_eq!((h.facets[0].label.as_str(), h.facets[0].count), ("Authors", Some(51)));
        assert_eq!(h.rows.iter().map(|r| r.title.as_str()).collect::<Vec<_>>(), ["Libraries"]);
    }
}
