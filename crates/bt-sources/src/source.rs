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
    /// Network or HTTP failure.
    Fetch(FetchError),
    /// The plugin asked for a host it did not declare.
    Forbidden { url: String },
    /// The plugin threw, timed out, ran out of memory, or returned the wrong shape.
    Plugin(String),
}

impl fmt::Display for SourceError {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        match self {
            Self::ChallengeRequired { url } => write!(f, "browser check required for {url}"),
            Self::Fetch(e) => write!(f, "{e}"),
            Self::Forbidden { url } => write!(f, "plugin may not fetch {url}"),
            Self::Plugin(e) => write!(f, "plugin error: {e}"),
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
        };
        let m: Meta = s.call(
            "({ id: __source.id, name: __source.name, baseUrl: __source.baseUrl, rate: __source.rate, lang: __source.lang, \
             version: __source.version, allowedDomains: __source.allowedDomains, signInUrl: __source.signInUrl })",
        )?;
        (s.id, s.name, s.base_url, s.rate, s.allowed_domains) = (m.id, m.name, m.base_url, m.rate, m.allowed_domains);
        s.sign_in_url = m.sign_in_url;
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
            *allowed.borrow_mut() = serde_json::from_str::<Vec<String>>(&hosts)
                .unwrap_or_default()
                .iter()
                .filter_map(|h| Url::parse(h).ok()?.host_str().map(str::to_owned).or_else(|| Some(h.clone())))
                .collect();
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

/// The Rust half of `bt`: `__http_get`, `__select`, `__resolve`.
fn install<'js>(
    ctx: &Ctx<'js>,
    failed: Rc<RefCell<Option<SourceError>>>,
    allowed: Rc<RefCell<Vec<String>>>,
    offline: HashMap<String, String>,
) -> rquickjs::Result<()> {
    let g = ctx.globals();
    g.set(
        "__http_get",
        Function::new(ctx.clone(), move |ctx: Ctx<'js>, url: String| -> rquickjs::Result<String> {
            let err = match Url::parse(&url) {
                Ok(u) if host_allowed(u.host_str().unwrap_or(""), &allowed.borrow()) => {
                    if !offline.is_empty() {
                        return offline.get(&url).cloned().ok_or_else(|| {
                            Exception::throw_message(&ctx, &format!("no fixture for {url}"))
                        });
                    }
                    match net::get(u.as_str(), None, net::DEFAULT_USER_AGENT) {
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
fn host_allowed(host: &str, allowed: &[String]) -> bool {
    allowed.iter().any(|a| host == a || host.ends_with(&format!(".{a}")))
}

#[cfg(test)]
mod tests {
    use super::*;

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

    /// NovelBin against pages saved on 2026-12-12 (chapter archive trimmed to 40 chapters).
    #[test]
    fn novelbin_fixtures() {
        let page = |f: &str| std::fs::read_to_string(format!("{}/tests/fixtures/novelbin/{f}", env!("CARGO_MANIFEST_DIR"))).unwrap();
        let novel = "https://novelbin.me/novel-book/shadow-slave";
        let chapter = format!("{novel}/chapter-1-nightmare-begins");
        let mut s = Source::load(include_str!("../../../plugins/novelbin.js")).unwrap();
        s.offline = HashMap::from([
            ("https://novelbin.me/sort/novelbin-popular".into(), page("list.html")),
            ("https://novelbin.me/search?keyword=slave".into(), page("search.html")),
            ("https://novelbin.me/novelbin-genres/martial-arts?page=2".into(), page("genre.html")),
            (novel.into(), page("novel.html")),
            ("https://novelbin.me/ajax/chapter-archive?novelId=shadow-slave".into(), page("chapters.html")),
            (chapter.clone(), page("chapter.html")),
        ]);

        let list = s.popular(1).unwrap();
        assert_eq!(list.novels.len(), 20);
        let first = &list.novels[0];
        assert_eq!((first.title.as_str(), first.url.as_str()), ("Shadow Slave", novel));
        assert_eq!(first.cover.as_deref(), Some("https://images.novelbin.me/novel/shadow-slave.jpg"));
        assert!(list.has_next);
        assert_eq!(s.browse(1, &HashMap::new()).unwrap(), list, "no picks = Popular");
        let picks = HashMap::from([("genre".to_owned(), vec!["martial-arts".to_owned()])]);
        let genre = s.browse(2, &picks).unwrap();
        assert!(genre.novels.len() == 20 && genre.has_next);
        let found = s.search("slave", 1).unwrap();
        assert!(found.novels.len() >= 10 && found.novels.iter().any(|n| n.title == "Shadow Slave"));
        assert_eq!(found.novels.iter().find(|n| n.title == "Shadow Slave").unwrap().author.as_deref(), Some("Guiltythree"));

        let d = s.novel(novel).unwrap();
        assert_eq!((d.title.as_str(), d.author.as_deref(), d.status.as_deref()), ("Shadow Slave", Some("Guiltythree"), Some("Ongoing")));
        assert!(d.summary.unwrap().starts_with("Growing up in poverty"));
        assert_eq!(d.genres, ["Action", "Adventure", "Fantasy", "Romance", "Supernatural"]);
        assert_eq!((d.rating, d.rating_count), (Some(4.4), Some(152476)), "8.8 out of 10");
        assert_eq!(d.cover.as_deref(), Some("https://images.novelbin.me/novel/shadow-slave.jpg"));
        assert_eq!((d.chapters.len(), d.more_chapters), (40, false));
        assert_eq!((d.chapters[0].title.as_str(), d.chapters[0].url.as_str()), ("Chapter 1 Nightmare Begins", chapter.as_str()));
        assert!(d.similar.len() >= 5 && d.similar.iter().all(|n| n.url != novel && n.cover.is_some()));

        assert!(s.chapter(&chapter).unwrap().iter().any(|(_, t)| t.contains("A frail-looking young man")));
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
