//! A source plugin: one JS file that defines `globalThis.__source` through [`BOOTSTRAP`]'s
//! `defineHtmlSource`. Each call runs in a fresh sandbox, so plugins keep no state between calls.

use std::cell::RefCell;
use std::collections::HashMap;
use std::hash::{DefaultHasher, Hash, Hasher};
use std::fmt;
use std::rc::Rc;
use std::time::{Duration, Instant};

use bt_core::net::{self, FetchError, Url};
use rquickjs::{CatchResultExt, Context, Ctx, Exception, Function, Runtime};
use scraper::{Html, Selector};
use serde::Deserialize;
use serde::de::DeserializeOwned;

use crate::MEMORY_LIMIT_BYTES;

const BOOTSTRAP: &str = include_str!("../js/bootstrap.js");
/// Per call (spec §9.1). A novel with thousands of chapters pages its list in one call, hence generous.
const DEADLINE: Duration = Duration::from_secs(60);

#[derive(Debug, Clone, PartialEq, Deserialize, serde::Serialize)]
pub struct NovelItem {
    pub title: String,
    pub url: String,
    pub cover: Option<String>,
    /// Chapter count and first genre, when the list shows them (Figma 5.40 list view).
    #[serde(default)]
    pub chapters: Option<u32>,
    #[serde(default)]
    pub genre: Option<String>,
    /// Author, when the list row shows one (Figma 1.47d Search Manually).
    #[serde(default)]
    pub author: Option<String>,
}

#[derive(Debug, Clone, PartialEq, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct NovelPage {
    pub novels: Vec<NovelItem>,
    pub has_next: bool,
}

/// One Sort & Filter group a plugin offers (Figma 5.41).
#[derive(Debug, Clone, PartialEq, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct Filter {
    pub id: String,
    pub label: String,
    /// `chips` (pick one), `segments` (pick one, segmented control) or `multi` (pick any).
    pub kind: String,
    /// A `chips` filter that may have nothing picked (default: the first option is picked).
    #[serde(default)]
    pub optional: bool,
    /// Ids of filters that, when set, make this one not apply (the sheet dims it).
    #[serde(default)]
    pub disabled_by: Vec<String>,
    pub options: Vec<FilterOption>,
}

#[derive(Debug, Clone, PartialEq, Deserialize)]
pub struct FilterOption {
    pub id: String,
    pub label: String,
}

#[derive(Debug, Clone, PartialEq, Deserialize)]
pub struct ChapterLink {
    pub title: String,
    pub url: String,
}

#[derive(Debug, Clone, PartialEq, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct NovelDetails {
    pub url: String,
    pub title: String,
    pub author: Option<String>,
    pub cover: Option<String>,
    pub summary: Option<String>,
    /// Normalised by the host: Ongoing, Completed, Hiatus, or the site's own word.
    pub status: Option<String>,
    pub genres: Vec<String>,
    /// Total chapters, when the page says so (before the whole list has loaded).
    #[serde(default)]
    pub chapter_count: Option<u32>,
    /// Average stars out of 5, and how many people rated (Figma 2.15).
    #[serde(default)]
    pub rating: Option<f32>,
    #[serde(default)]
    pub rating_count: Option<u32>,
    /// The site's related novels (Similar tab).
    #[serde(default)]
    pub similar: Vec<NovelItem>,
    /// First page of the chapter list when `more_chapters`; load the rest with [`Source::chapter_page`].
    pub chapters: Vec<ChapterLink>,
    #[serde(default)]
    pub more_chapters: bool,
}

#[derive(Debug, Clone, PartialEq, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct ChapterPage {
    pub chapters: Vec<ChapterLink>,
    pub has_next: bool,
}

#[derive(Debug, PartialEq)]
pub enum SourceError {
    /// A browser check is needed (challenge ladder step 2): open `url` in a WebView, then retry.
    ChallengeRequired { url: String },
    /// The page builds its text by script behind a check: the app renders `url` in its browser until `wait` (a CSS
    /// selector) shows text, hands the page over (`net::set_rendered`), then retries.
    RenderRequired { url: String, wait: String },
    /// Network or HTTP failure.
    Fetch(FetchError),
    /// The plugin asked for a host it did not declare.
    Forbidden { url: String },
    /// The plugin threw, timed out, ran out of memory, or returned the wrong shape.
    Plugin(String),
    /// The page needs the reader signed in to the site (`bt.needSignIn`): the site's own words, if any.
    SignInRequired(String),
}

impl fmt::Display for SourceError {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        match self {
            Self::ChallengeRequired { url } => write!(f, "browser check required for {url}"),
            Self::RenderRequired { url, wait } => write!(f, "page render required for {url} wait {wait}"),
            Self::Fetch(e) => write!(f, "{e}"),
            Self::Forbidden { url } => write!(f, "plugin may not fetch {url}"),
            Self::Plugin(e) => write!(f, "plugin error: {e}"),
            Self::SignInRequired(e) => write!(f, "sign in required: {e}"),
        }
    }
}

impl std::error::Error for SourceError {}

pub struct Source {
    code: String,
    /// Saved pages by URL, served instead of the network (fixture tests).
    offline: HashMap<String, String>,
    pub id: String,
    pub name: String,
    pub base_url: String,
    /// Least ms between requests to the site, when the plugin sets one (else the host default).
    pub rate: Option<u64>,
    /// ISO 639-1 code (Extensions language chips); "en" when the plugin doesn't say.
    pub lang: String,
    /// Plugin version ("1.0.0" when unset); the repository index carries it too.
    pub version: String,
    pub allowed_domains: Vec<String>,
    /// The site's own sign-in page, when some of its chapters need an account (Figma 5.62).
    pub sign_in_url: Option<String>,
    /// The site is mostly adult (18+) fiction; listed in the repository index.
    pub nsfw: bool,
    /// The site lists an author's novels (`authorUrl` or `author`).
    pub by_author: bool,
    /// The plugin API version it needs (`bt_core::extensions::PLUGIN_API`); 1 when unset.
    pub api: u32,
}

impl Source {
    /// Check the plugin defines a source; reads its id, name and base URL.
    pub fn load(code: &str) -> Result<Self, SourceError> {
        #[derive(Deserialize)]
        #[serde(rename_all = "camelCase")]
        struct Meta {
            id: String,
            name: String,
            base_url: String,
            rate: Option<u64>,
            lang: Option<String>,
            version: Option<String>,
            allowed_domains: Vec<String>,
            sign_in_url: Option<String>,
            nsfw: Option<bool>,
            by_author: bool,
            api: Option<u32>,
        }
        let mut s = Self {
            code: code.to_owned(),
            offline: HashMap::new(),
            id: String::new(),
            name: String::new(),
            base_url: String::new(),
            rate: None,
            lang: String::new(),
            version: String::new(),
            allowed_domains: Vec::new(),
            sign_in_url: None,
            nsfw: false,
            by_author: false,
            api: 1,
        };
        let m: Meta = s.call(
            "({ id: __source.id, name: __source.name, baseUrl: __source.baseUrl, rate: __source.rate, lang: __source.lang, \
             version: __source.version, allowedDomains: __source.allowedDomains, signInUrl: __source.signInUrl, nsfw: __source.nsfw, \
             byAuthor: typeof __source.byAuthor === 'function', \
             api: __source.api })",
        )?;
        (s.id, s.name, s.base_url, s.rate, s.allowed_domains) = (m.id, m.name, m.base_url, m.rate, m.allowed_domains);
        s.sign_in_url = m.sign_in_url;
        s.nsfw = m.nsfw.unwrap_or(false);
        s.by_author = m.by_author;
        s.api = m.api.unwrap_or(1);
        s.lang = m.lang.unwrap_or_else(|| "en".into());
        s.version = m.version.unwrap_or_else(|| "1.0.0".into());
        Ok(s)
    }

    pub fn popular(&self, page: u32) -> Result<NovelPage, SourceError> {
        self.call(&format!("__source.popular({page})"))
    }

    pub fn filters(&self) -> Result<Vec<Filter>, SourceError> {
        self.call("__source.filters")
    }

    /// A page of novels for `picked` filter options (`filter id → option ids`).
    pub fn browse(&self, page: u32, picked: &HashMap<String, Vec<String>>) -> Result<NovelPage, SourceError> {
        let picked = serde_json::to_string(picked).expect("maps serialise");
        self.call(&format!("__source.browse({page}, {picked})"))
    }

    pub fn search(&self, query: &str, page: u32) -> Result<NovelPage, SourceError> {
        self.call(&format!("__source.search({}, {page})", js_str(query)))
    }

    /// A page of `author`'s novels, when [`Self::by_author`].
    pub fn by_author(&self, author: &str, page: u32) -> Result<NovelPage, SourceError> {
        self.call(&format!("__source.byAuthor({}, {page})", js_str(author)))
    }

    pub fn novel(&self, url: &str) -> Result<NovelDetails, SourceError> {
        let mut d: NovelDetails = self.call(&format!("__source.novel({})", js_str(url)))?;
        d.status = d.status.as_deref().and_then(status);
        d.similar.retain(|n| n.url != d.url);
        Ok(d)
    }

    /// Page `page` (2, 3, …) of a novel's chapter list.
    pub fn chapter_page(&self, url: &str, page: u32) -> Result<ChapterPage, SourceError> {
        self.call(&format!("__source.chapterPage({}, {page})", js_str(url)))
    }

    /// The chapter's text as `(is_heading, text)` paragraphs; an image paragraph carries its absolute address.
    pub fn chapter(&self, url: &str) -> Result<Vec<(bool, String)>, SourceError> {
        let html: String = self.call(&format!("__source.chapter({})", js_str(url)))?;
        let base = Url::parse(url).ok();
        let image = bt_core::formats::IMAGE;
        Ok(bt_core::formats::html_paragraphs(&html)
            .into_iter()
            .filter_map(|(h, p)| match p.strip_prefix(image) {
                None => Some((h, p)),
                Some(src) => {
                    let abs = base.as_ref().and_then(|b| b.join(src).ok()).filter(|u| u.scheme().starts_with("http"))?;
                    Some((false, format!("{image}{abs}")))
                }
            })
            .collect())
    }

    /// Run the plugin in a fresh sandbox, then `expr`; its result crosses as JSON.
    fn call<T: DeserializeOwned>(&self, expr: &str) -> Result<T, SourceError> {
        let rt = Runtime::new().map_err(plugin)?;
        rt.set_memory_limit(MEMORY_LIMIT_BYTES);
        let deadline = Instant::now() + DEADLINE;
        rt.set_interrupt_handler(Some(Box::new(move || Instant::now() > deadline)));
        let ctx = Context::full(&rt).map_err(plugin)?;
        // Host errors are kept here and rethrown as JS errors, so the typed error survives the trip.
        let failed: Rc<RefCell<Option<SourceError>>> = Rc::default();
        let allowed: Rc<RefCell<Vec<String>>> = Rc::default();

        let json = ctx.with(|ctx| -> Result<String, SourceError> {
            install(&ctx, failed.clone(), allowed.clone(), self.offline.clone()).map_err(plugin)?;
            let run = |code: &str| ctx.eval::<rquickjs::Value, _>(code).catch(&ctx).map_err(|e| e.to_string());
            run(BOOTSTRAP).map_err(SourceError::Plugin)?;
            run(&self.code).map_err(SourceError::Plugin)?;
            let hosts: String = ctx
                .eval("JSON.stringify([__source.baseUrl, ...(__source.allowedDomains || [])])")
                .catch(&ctx)
                .map_err(|e| SourceError::Plugin(format!("no source defined: {e}")))?;
            *allowed.borrow_mut() = allowed_hosts(&serde_json::from_str::<Vec<String>>(&hosts).unwrap_or_default());
            ctx.eval::<String, _>(format!("JSON.stringify({expr})"))
                .catch(&ctx)
                .map_err(|e| failed.borrow_mut().take().unwrap_or(SourceError::Plugin(e.to_string())))
        })?;
        serde_json::from_str(&json).map_err(|e| SourceError::Plugin(format!("bad result: {e}")))
    }
}

fn plugin(e: impl fmt::Display) -> SourceError {
    SourceError::Plugin(e.to_string())
}

fn js_str(s: &str) -> String {
    serde_json::to_string(s).expect("strings serialise")
}

/// Which rows `bt.http.jsonPage` returns: rows `start..start+count` of those left after `skip` (`[field, value]`:
/// drop rows whose string field equals it) and `search` (`[field, query]`: keep rows whose field contains the query,
/// any case).
#[derive(Deserialize)]
struct PageOpts {
    #[serde(default)]
    start: usize,
    #[serde(default = "page_count")]
    count: usize,
    search: Option<(String, String)>,
    skip: Option<(String, String)>,
}

fn page_count() -> usize {
    24
}

/// One page of a JSON array too big for the sandbox (Cyrisia's whole catalogue, 13 MB): `{"total", "items"}`.
/// Rows are read one at a time, so only the page reaches the plugin.
fn json_page(body: &str, o: &PageOpts) -> Result<String, String> {
    let rows: Vec<&serde_json::value::RawValue> = serde_json::from_str(body).map_err(|e| format!("not a JSON list: {e}"))?;
    let query = o.search.as_ref().map(|(f, q)| (f, q.to_lowercase()));
    let (mut total, mut items) = (0, Vec::new());
    for row in rows {
        if query.is_some() || o.skip.is_some() {
            let m: serde_json::Map<String, serde_json::Value> = serde_json::from_str(row.get()).unwrap_or_default();
            let field = |f: &str| m.get(f).and_then(|v| v.as_str()).unwrap_or_default().to_owned();
            if o.skip.as_ref().is_some_and(|(f, v)| field(f) == *v) {
                continue;
            }
            if query.as_ref().is_some_and(|(f, q)| !field(f).to_lowercase().contains(q.as_str())) {
                continue;
            }
        }
        if total >= o.start && items.len() < o.count {
            items.push(row.get());
        }
        total += 1;
    }
    Ok(format!("{{\"total\":{total},\"items\":[{}]}}", items.join(",")))
}

/// The last big list fetched for `jsonPage`, kept 15 minutes: paging and searching it must not refetch 13 MB.
static JSON_CACHE: std::sync::LazyLock<std::sync::Mutex<Option<(String, Instant, std::sync::Arc<String>)>>> =
    std::sync::LazyLock::new(Default::default);

fn cached_body(url: &str) -> Result<std::sync::Arc<String>, FetchError> {
    let mut cache = JSON_CACHE.lock().unwrap_or_else(|e| e.into_inner());
    if let Some((u, at, body)) = cache.as_ref()
        && u == url
        && at.elapsed() < Duration::from_secs(15 * 60)
    {
        return Ok(body.clone());
    }
    let body = std::sync::Arc::new(net::get(url, None, net::DEFAULT_USER_AGENT)?.body);
    *cache = Some((url.to_owned(), Instant::now(), body.clone()));
    Ok(body)
}

#[derive(serde::Deserialize)]
struct SendOpts {
    #[serde(default = "post")]
    method: String,
    #[serde(default)]
    headers: HashMap<String, String>,
    /// Text, or with `binary` the bytes as a list of numbers.
    #[serde(default)]
    body: serde_json::Value,
    /// Body and reply are byte lists (gRPC-web), not text.
    #[serde(default)]
    binary: bool,
}

fn post() -> String {
    "POST".into()
}

fn send(url: &str, o: &SendOpts, offline: &HashMap<String, String>) -> Result<String, SourceError> {
    if !offline.is_empty() {
        return offline.get(url).cloned().ok_or_else(|| SourceError::Plugin(format!("no fixture for {url}")));
    }
    let data: Vec<u8> = match &o.body {
        serde_json::Value::Null => Vec::new(),
        serde_json::Value::String(t) => t.clone().into_bytes(),
        v if o.binary => serde_json::from_value(v.clone()).map_err(|e| SourceError::Plugin(format!("binary body: {e}")))?,
        v => v.to_string().into_bytes(),
    };
    let headers: Vec<(String, String)> = o.headers.iter().map(|(k, v)| (k.clone(), v.clone())).collect();
    match net::request(url, &o.method, &headers, &data, net::DEFAULT_USER_AGENT) {
        Ok((bytes, _)) if o.binary => Ok(serde_json::to_string(&bytes).unwrap_or_default()),
        Ok((bytes, charset)) => Ok(net::decode_text(&bytes, charset.as_deref())),
        Err(FetchError::ChallengeRequired { url }) => Err(SourceError::ChallengeRequired { url }),
        Err(e) => Err(SourceError::Fetch(e)),
    }
}

/// The Rust half of `bt`: `__http_get`, `__http_send`, `__select`, `__resolve`.
fn install<'js>(
    ctx: &Ctx<'js>,
    failed: Rc<RefCell<Option<SourceError>>>,
    allowed: Rc<RefCell<Vec<String>>>,
    offline: HashMap<String, String>,
) -> rquickjs::Result<()> {
    let g = ctx.globals();
    let (render_failed, render_allowed, render_offline) = (failed.clone(), allowed.clone(), offline.clone());
    // `bt.http.cookie(url, name)`: a cookie kept for one of the plugin's own hosts, or null.
    let cookie_allowed = allowed.clone();
    g.set(
        "__cookie",
        Function::new(ctx.clone(), move |url: String, name: String| -> Option<String> {
            let u = Url::parse(&url).ok()?;
            if !host_allowed(u.host_str()?, &cookie_allowed.borrow()) {
                return None;
            }
            net::cookie(u.as_str(), &name)
        })?,
    )?;
    // `bt.needSignIn(message)`: this page needs an account on the site.
    let sign_failed = failed.clone();
    g.set(
        "__sign_in",
        Function::new(ctx.clone(), move |ctx: Ctx<'js>, message: String| -> rquickjs::Result<()> {
            let err = SourceError::SignInRequired(message);
            let msg = err.to_string();
            *sign_failed.borrow_mut() = Some(err);
            Err(Exception::throw_message(&ctx, &msg))
        })?,
    )?;
    // `bt.http.send(url, opts)`: an API request (JSON POST, gRPC-web). Offline fixtures are keyed by URL.
    let (send_failed, send_allowed, send_offline) = (failed.clone(), allowed.clone(), offline.clone());
    g.set(
        "__http_send",
        Function::new(ctx.clone(), move |ctx: Ctx<'js>, url: String, opts: String| -> rquickjs::Result<String> {
            let res: Result<String, SourceError> = match Url::parse(&url) {
                Ok(u) if host_allowed(u.host_str().unwrap_or(""), &send_allowed.borrow()) => {
                    serde_json::from_str::<SendOpts>(&opts)
                        .map_err(|e| SourceError::Plugin(format!("send options: {e}")))
                        .and_then(|o| send(u.as_str(), &o, &send_offline))
                }
                _ => Err(SourceError::Forbidden { url }),
            };
            res.map_err(|err| {
                let msg = err.to_string();
                if !matches!(err, SourceError::Plugin(_)) {
                    *send_failed.borrow_mut() = Some(err);
                }
                Exception::throw_message(&ctx, &msg)
            })
        })?,
    )?;
    // `bt.http.jsonPage(url, opts)`: a list too big for the sandbox, paged here.
    let (page_failed, page_allowed) = (failed.clone(), allowed.clone());
    g.set(
        "__json_page",
        Function::new(ctx.clone(), move |ctx: Ctx<'js>, url: String, opts: String| -> rquickjs::Result<String> {
            let (failed, allowed) = (&page_failed, &page_allowed);
            let res: Result<String, SourceError> = match Url::parse(&url) {
                Ok(u) if host_allowed(u.host_str().unwrap_or(""), &allowed.borrow()) => serde_json::from_str::<PageOpts>(&opts)
                    .map_err(|e| SourceError::Plugin(format!("jsonPage options: {e}")))
                    .and_then(|o| {
                        let body = cached_body(u.as_str()).map_err(SourceError::Fetch)?;
                        json_page(&body, &o).map_err(SourceError::Plugin)
                    }),
                _ => Err(SourceError::Forbidden { url }),
            };
            res.map_err(|err| {
                let msg = err.to_string();
                if matches!(err, SourceError::Fetch(_) | SourceError::Forbidden { .. }) {
                    *failed.borrow_mut() = Some(err);
                }
                Exception::throw_message(&ctx, &msg)
            })
        })?,
    )?;
    g.set(
        "__render",
        // `bt.http.render(url, wait)`: the page as the app's browser rendered it, else ask the app to render it.
        Function::new(ctx.clone(), move |ctx: Ctx<'js>, url: String, wait: String| -> rquickjs::Result<String> {
            let allowed = Url::parse(&url).is_ok_and(|u| host_allowed(u.host_str().unwrap_or(""), &render_allowed.borrow()));
            if !allowed {
                let err = SourceError::Forbidden { url };
                let msg = err.to_string();
                *render_failed.borrow_mut() = Some(err);
                return Err(Exception::throw_message(&ctx, &msg));
            }
            if let Some(page) = render_offline.get(&url).cloned().or_else(|| net::rendered(&url)) {
                return Ok(page);
            }
            let err = SourceError::RenderRequired { url, wait };
            let msg = err.to_string();
            *render_failed.borrow_mut() = Some(err);
            Err(Exception::throw_message(&ctx, &msg))
        })?,
    )?;
    g.set(
        "__http_get",
        // `form` is "" for a GET, else the JSON form to POST.
        Function::new(ctx.clone(), move |ctx: Ctx<'js>, url: String, form: String| -> rquickjs::Result<String> {
            let err = match Url::parse(&url) {
                Ok(u) if host_allowed(u.host_str().unwrap_or(""), &allowed.borrow()) => {
                    if !offline.is_empty() {
                        return offline.get(&url).cloned().ok_or_else(|| {
                            Exception::throw_message(&ctx, &format!("no fixture for {url}"))
                        });
                    }
                    let res = if form.is_empty() {
                        net::get(u.as_str(), None, net::DEFAULT_USER_AGENT)
                    } else {
                        let form: Vec<(String, String)> =
                            serde_json::from_str::<HashMap<String, String>>(&form).unwrap_or_default().into_iter().collect();
                        net::post_form(u.as_str(), &form, net::DEFAULT_USER_AGENT)
                    };
                    match res {
                        Ok(page) => return Ok(page.body),
                        Err(FetchError::ChallengeRequired { url }) => SourceError::ChallengeRequired { url },
                        Err(e) => SourceError::Fetch(e),
                    }
                }
                _ => SourceError::Forbidden { url },
            };
            let msg = err.to_string();
            *failed.borrow_mut() = Some(err);
            Err(Exception::throw_message(&ctx, &msg))
        })?,
    )?;
    // Plugins select from the same page many times (title, author, cover, …): parse each page once per call.
    let docs: RefCell<HashMap<u64, Rc<Html>>> = RefCell::default();
    g.set(
        "__select",
        Function::new(ctx.clone(), move |ctx: Ctx<'js>, html: String, css: String, first: bool| -> rquickjs::Result<String> {
            let sel = Selector::parse(&css).map_err(|e| Exception::throw_message(&ctx, &format!("bad selector {css}: {e}")))?;
            let doc = if html.len() < 4096 {
                Rc::new(Html::parse_fragment(&html)) // list rows: cheaper to parse than to keep
            } else {
                let key = {
                    let mut h = DefaultHasher::new();
                    html.hash(&mut h);
                    h.finish()
                };
                docs.borrow_mut().entry(key).or_insert_with(|| Rc::new(Html::parse_fragment(&html))).clone()
            };
            let out: Vec<_> = doc
                .select(&sel)
                .take(if first { 1 } else { usize::MAX })
                .map(|el| {
                    serde_json::json!({
                        "text": el.text().collect::<String>().split_whitespace().collect::<Vec<_>>().join(" "),
                        "html": el.inner_html(),
                        "outer": el.html(),
                        "attrs": el.value().attrs().collect::<std::collections::HashMap<_, _>>(),
                    })
                })
                .collect();
            Ok(serde_json::Value::Array(out).to_string())
        })?,
    )?;
    g.set(
        "__resolve",
        Function::new(ctx.clone(), |base: String, href: String| -> String {
            Url::parse(&base).and_then(|b| b.join(&href)).map(String::from).unwrap_or(href)
        })?,
    )?;
    Ok(())
}

/// One word for a novel's status, whatever the site calls it ("OnGoing", "Completed Novels", "on hiatus").
fn status(raw: &str) -> Option<String> {
    let t = raw.trim().to_lowercase();
    let word = if t.contains("ongoing") || t.contains("on going") || t.contains("serial") || t.contains("updating") {
        "Ongoing"
    } else if t.contains("complete") || t.contains("finished") || t.contains("ended") {
        "Completed"
    } else if t.contains("hiatus") || t.contains("pause") {
        "Hiatus"
    } else if t.is_empty() {
        return None;
    } else {
        let mut c = raw.trim().chars();
        return c.next().map(|f| f.to_uppercase().chain(c.flat_map(char::to_lowercase)).collect());
    };
    Some(word.to_owned())
}

/// `host` is one of `allowed` or a subdomain of one.
/// `baseUrl` and `allowedDomains` as hosts: a URL gives its host, a bare domain stays as it is. (A `?` on the URL
/// parse here once dropped every bare domain, so only `baseUrl`'s host was allowed.)
fn allowed_hosts(entries: &[String]) -> Vec<String> {
    entries
        .iter()
        .map(|h| Url::parse(h).ok().and_then(|u| u.host_str().map(str::to_owned)).unwrap_or_else(|| h.clone()))
        .collect()
}

fn host_allowed(host: &str, allowed: &[String]) -> bool {
    allowed.iter().any(|a| host == a || host.ends_with(&format!(".{a}")))
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn bare_allowed_domains_count() {
        let hosts = allowed_hosts(&["https://www.wuxiaworld.com".into(), "api2.wuxiaworld.com".into()]);
        assert_eq!(hosts, ["www.wuxiaworld.com", "api2.wuxiaworld.com"]);
        assert!(host_allowed("api2.wuxiaworld.com", &hosts));
        assert!(!host_allowed("evil.com", &hosts));
    }

    #[test]
    fn json_page_skips_searches_and_pages() {
        let body = r#"[{"name":"Shadow Slave","kind":"webnovel"},{"name":"Shadow Comic","kind":"comic"},
            {"name":"Overgeared","kind":"webnovel"},{"name":"Lord of Shadows","kind":"ln"}]"#;
        let opts = |start, search: Option<&str>| PageOpts {
            start,
            count: 1,
            search: search.map(|q| ("name".into(), q.into())),
            skip: Some(("kind".into(), "comic".into())),
        };
        assert_eq!(json_page(body, &opts(0, Some("SHADOW"))).unwrap(), r#"{"total":2,"items":[{"name":"Shadow Slave","kind":"webnovel"}]}"#);
        assert_eq!(json_page(body, &opts(1, Some("shadow"))).unwrap(), r#"{"total":2,"items":[{"name":"Lord of Shadows","kind":"ln"}]}"#);
        assert_eq!(json_page(body, &opts(2, None)).unwrap(), r#"{"total":3,"items":[{"name":"Lord of Shadows","kind":"ln"}]}"#);
    }

    const FAKE: &str = r#"
        defineHtmlSource({
          id: 'fake', name: 'Fake', baseUrl: 'https://fake.example',
          popularUrl: (p) => 'https://fake.example/p/' + p,
          searchUrl: (q) => 'https://evil.example/?q=' + q,
          list: { item: 'li', link: 'a' }, novelPage: {}, content: 'div',
        });
        globalThis.__source.parse = () => bt.html.select(
          '<ul><li><a href="/n/1" title="One">x</a></li><li> <b> Two </b> </li></ul>', 'li, a');
        globalThis.__source.abs = () => bt.url.resolve('https://fake.example/n/1', '../c/2');
    "#;

    #[test]
    fn loads_meta_and_runs_helpers_offline() {
        let s = Source::load(FAKE).unwrap();
        assert_eq!((s.id.as_str(), s.name.as_str()), ("fake", "Fake"));
        let rows: Vec<serde_json::Value> = s.call("__source.parse()").unwrap();
        assert_eq!(rows.len(), 3, "li, a, li in document order");
        assert_eq!(rows[1]["attrs"]["title"], "One");
        assert_eq!(rows[2]["text"], "Two", "whitespace collapsed");
        assert_eq!(s.call::<String>("__source.abs()").unwrap(), "https://fake.example/c/2");
    }

    #[test]
    fn refuses_undeclared_hosts() {
        let s = Source::load(FAKE).unwrap();
        assert_eq!(s.search("x", 1).unwrap_err(), SourceError::Forbidden { url: "https://evil.example/?q=x".into() });
        assert!(host_allowed("www.fake.example", &["fake.example".into()]));
        assert!(!host_allowed("notfake.example", &["fake.example".into()]));
    }

    /// FreeWebNovel against pages saved on 2026-12-11: the plugin contract, offline.
    #[test]
    fn freewebnovel_fixtures() {
        let page = |f: &str| std::fs::read_to_string(format!("{}/tests/fixtures/freewebnovel/{f}", env!("CARGO_MANIFEST_DIR"))).unwrap();
        let novel = "https://freewebnovel.com/novel/shadow-slave";
        let mut s = Source::load(include_str!("../../../plugins/freewebnovel.js")).unwrap();
        s.offline = HashMap::from([
            ("https://freewebnovel.com/sort/most-popular".into(), page("list.html")),
            ("https://freewebnovel.com/search?keyword=shadow".into(), page("search.html")),
            ("https://freewebnovel.com/genre/Fantasy".into(), page("genre.html")),
            (novel.into(), page("novel.html")),
            (format!("{novel}?ajax=chapters&page=1&pageSize=200"), page("page2.json")),
            (format!("{novel}?ajax=chapters&page=2&pageSize=200"), page("page2.json")),
            (format!("{novel}/chapter-1"), page("chapter.html")),
        ]);

        let list = s.popular(1).unwrap();
        assert_eq!(list.novels.len(), 20);
        let first = &list.novels[0];
        assert_eq!((first.title.as_str(), first.url.as_str()), ("Shadow Slave", novel));
        assert_eq!((first.chapters, first.genre.as_deref()), (Some(3266), Some("Action")));
        assert!(first.cover.as_deref().unwrap().ends_with("/1991s.jpg"));
        assert!(list.has_next);
        let filters = s.filters().unwrap();
        assert_eq!(filters.iter().map(|f| f.id.as_str()).collect::<Vec<_>>(), ["sort", "status", "genre"]);
        assert!(filters[2].optional && filters[2].options.iter().any(|o| o.id == "Martial+Arts" && o.label == "Martial Arts"));
        let fantasy = HashMap::from([("genre".to_owned(), vec!["Fantasy".to_owned()])]);
        let genre = s.browse(1, &fantasy).unwrap();
        assert!(genre.novels.len() == 20 && genre.has_next);
        assert_eq!(s.browse(1, &HashMap::new()).unwrap(), list, "no picks = Popular");
        let found = s.search("shadow", 1).unwrap();
        assert!(found.novels.len() == 20 && found.has_next);

        let t = Instant::now();
        let d = s.novel(novel).unwrap();
        eprintln!("novel() parsed in {:?}", t.elapsed());
        assert_eq!((d.title.as_str(), d.author.as_deref(), d.status.as_deref()), ("Shadow Slave", Some("Guiltythree"), Some("Ongoing")));
        assert!(d.summary.unwrap().starts_with("Growing up in poverty"));
        assert!(d.genres.contains(&"Fantasy".to_owned()));
        assert_eq!((d.chapter_count, d.chapters.len(), d.more_chapters), (Some(3266), 200, true));
        assert_eq!((d.rating, d.rating_count), (Some(4.6), Some(5977)));
        assert!(d.similar.len() >= 5, "related novels");
        assert!(d.similar.iter().all(|n| n.url != novel && n.cover.as_deref().is_some_and(|c| !c.ends_with("ss.jpg"))));

        assert_eq!(s.chapter_page(novel, 2).unwrap().chapters.len(), 200);
        assert!(s.chapter(&format!("{novel}/chapter-1")).unwrap().len() > 20);
    }

    /// Fenrir Realm hides decoy rows and zero-width marks in its chapter HTML.
    #[test]
    fn fenrir_drops_decoys() {
        let html = "<style>.x{clip:rect(0,0,0,0)}</style><div class=\\\"x\\\" aria-hidden=\\\"true\\\">JUNK</div><p>Real \\u200bo\\udb40\\udd01ne</p>\
            <div class=\\\"x\\\" aria-hidden=\\\"true\\\"><p>JUNK2</p></div><p>Real two</p>";
        let mut s = Source::load(include_str!("../../../plugins/fenrirrealm.js")).unwrap();
        s.offline = HashMap::from([(
            "https://fenrirealm.com/api/new/v2/series/x/chapters/1".into(),
            format!(r#"{{"content_format":"html","content":"{html}"}}"#),
        )]);
        let text: Vec<String> = s.chapter("https://fenrirealm.com/series/x/1").unwrap().into_iter().map(|(_, t)| t).collect();
        assert_eq!(text, ["Real one", "Real two"]);
    }

    /// NovelBin (novelbin.cc) against pages saved on 2026-12-24.
    #[test]
    fn novelbin_fixtures() {
        let page = |f: &str| std::fs::read_to_string(format!("{}/tests/fixtures/novelbin/{f}", env!("CARGO_MANIFEST_DIR"))).unwrap();
        let novel = "https://novelbin.cc/book/martial-ascent-to-divinity/";
        let chapter = "https://novelbin.cc/book/martial-ascent-to-divinity/chapter-1";
        let mut s = Source::load(include_str!("../../../plugins/novelbin.js")).unwrap();
        s.offline = HashMap::from([
            ("https://novelbin.cc/allvisit/".into(), page("list.html")),
            ("https://novelbin.cc/search?keyword=slave".into(), page("search.html")),
            (novel.into(), page("novel.html")),
            (chapter.into(), page("chapter.html")),
        ]);

        let list = s.popular(1).unwrap();
        assert_eq!(list.novels.len(), 20);
        assert!(list.has_next && list.novels.iter().all(|n| n.url.starts_with("https://novelbin.cc/book/")));
        assert_eq!(s.browse(1, &HashMap::new()).unwrap(), list, "no picks = Popular");
        let found = s.search("slave", 1).unwrap();
        assert!(found.novels.iter().any(|n| n.title.starts_with("Slave Harem in the Labyrinth")));

        let d = s.novel(novel).unwrap();
        assert_eq!((d.title.as_str(), d.author.as_deref()), ("Martial Ascent to Divinity", Some("Eternal Fire")));
        assert_eq!(d.cover.as_deref(), Some("https://novelbin.cc/files/image/martial-ascent-to-divinity.jpg"));
        assert_eq!(d.chapters.len(), 839, "30 listed, the rest numbered");
        assert_eq!(d.chapters[0].url, chapter);
        assert_eq!(d.chapters[838].url, "https://novelbin.cc/book/martial-ascent-to-divinity/chapter-839");

        assert!(s.chapter(chapter).unwrap().len() > 10);
    }

    #[test]
    fn royalroad_fixtures() {
        let page = |f: &str| std::fs::read_to_string(format!("{}/tests/fixtures/royalroad/{f}", env!("CARGO_MANIFEST_DIR"))).unwrap();
        let novel = "https://www.royalroad.com/fiction/21220/mother-of-learning";
        let chapter = format!("{novel}/chapter/301778/1-good-morning-brother");
        let mut s = Source::load(include_str!("../../../plugins/royalroad.js")).unwrap();
        s.offline = HashMap::from([
            ("https://www.royalroad.com/fictions/best-rated".into(), page("list.html")),
            ("https://www.royalroad.com/fictions/search?title=mother&globalFilters=true".into(), page("search.html")),
            (novel.into(), page("novel.html")),
            ("https://www.royalroad.com/fictions/similar?fictionId=21220".into(), page("similar.json")),
            (chapter.clone(), page("chapter.html")),
        ]);

        let list = s.popular(1).unwrap();
        assert_eq!(list.novels.len(), 6);
        let first = &list.novels[0];
        assert_eq!((first.title.as_str(), first.url.as_str(), first.chapters), ("Mother of Learning", novel, Some(109)));
        assert!(first.cover.as_deref().unwrap().contains("royalroadcdn.com/public/covers-full/21220"));
        assert!(list.has_next);
        assert!(s.search("mother", 1).unwrap().novels.iter().all(|n| n.title.contains("Mother")));

        let d = s.novel(novel).unwrap();
        assert_eq!((d.title.as_str(), d.author.as_deref(), d.status.as_deref()), ("Mother of Learning", Some("nobody103"), Some("Completed")));
        assert!(d.summary.unwrap().contains("Zorian is a teenage mage"));
        assert_eq!(d.genres, ["Time Loop", "Adventure", "Fantasy", "Mystery", "Magic"]);
        assert_eq!((d.rating, d.rating_count), (Some(4.8), None));
        assert!(d.cover.is_some());
        assert_eq!((d.chapters.len(), d.more_chapters), (8, false));
        assert_eq!((d.chapters[0].title.as_str(), d.chapters[0].url.as_str()), ("1. Good Morning Brother", chapter.as_str()));
        assert_eq!(d.similar.len(), 3);
        assert_eq!(d.similar[0].url, "https://www.royalroad.com/fiction/30737/the-humble-life-of-a-skill-trainer");

        let text = s.chapter(&chapter).unwrap();
        assert!(text.iter().any(|(_, t)| t.contains("Good Morning Brother")));
        assert!(!text.iter().any(|(_, t)| t.contains("copied without consent")), "hidden anti-copy line stripped");
    }

    #[test]
    fn a_summary_from_json_loses_its_html() {
        let s = Source::load(
            r#"defineHtmlSource({ id: 'x', name: 'X', baseUrl: 'https://x.test', allowedDomains: ['x.test'],
                chapters: () => [],
                novelPage: () => ({ title: 'T', summary: '<p>It&rsquo;s <b>here</b>.</p><p>A <System> & 1 < 2<br>end</p>' }) })"#,
        )
        .unwrap();
        assert_eq!(s.novel("https://x.test/n").unwrap().summary.as_deref(), Some("It’s here.\n\nA <System> & 1 < 2\nend"));
    }

    #[test]
    fn normalises_status() {
        for (raw, want) in [("OnGoing", "Ongoing"), ("Completed Novels", "Completed"), ("on hiatus", "Hiatus"), ("DROPPED", "Dropped")] {
            assert_eq!(status(raw).as_deref(), Some(want), "{raw}");
        }
        assert_eq!(status("  "), None);
    }

    #[test]
    fn reports_missing_source() {
        assert!(matches!(Source::load("1 + 1"), Err(SourceError::Plugin(_))));
    }
}
