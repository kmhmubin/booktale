//! Book details from public, key-free providers (Open Library, Google Books) for local books. Requests carry
//! only the search text and a generic User-Agent.

use serde_json::Value;

use crate::formats::html_paragraphs;
use crate::net::{self, FetchError};

const UA: &str = concat!(
    "Booktale/",
    env!("CARGO_PKG_VERSION"),
    " (open-source reader)"
);

#[derive(Debug, Clone, PartialEq)]
pub struct Candidate {
    /// "openlibrary" | "googlebooks"
    pub provider: String,
    pub provider_id: String,
    pub title: String,
    pub author: Option<String>,
    pub description: Option<String>,
    pub tags: Vec<String>,
    pub cover_url: Option<String>,
    pub year: Option<i32>,
}

pub struct SearchResult {
    pub candidates: Vec<Candidate>,
    /// Display names of providers that errored.
    pub failed: Vec<String>,
}

fn fetch(url: &str) -> Result<String, FetchError> {
    // `net::get` already turns non-2xx into `FetchError::Http`.
    net::get(url, None, UA).map(|p| p.body)
}

pub fn search(title: &str, author: Option<&str>) -> SearchResult {
    search_with(title, author, fetch)
}

pub(crate) fn search_with(
    title: &str,
    author: Option<&str>,
    get: impl Fn(&str) -> Result<String, FetchError> + Sync,
) -> SearchResult {
    let ol_url = url(
        "https://openlibrary.org/search.json",
        [("title", title)]
            .into_iter()
            .chain(author.map(|a| ("author", a)))
            .chain([
                ("limit", "10"),
                (
                    "fields",
                    "key,title,author_name,first_publish_year,subject,cover_i",
                ),
            ]),
    );
    let q = match author {
        Some(a) => format!("intitle:{title} inauthor:{a}"),
        None => format!("intitle:{title}"),
    };
    let gb_url = url(
        "https://www.googleapis.com/books/v1/volumes",
        [("q", q.as_str()), ("maxResults", "10")],
    );
    let get = &get;
    let (ol, gb) = std::thread::scope(|s| {
        let ol = s.spawn(|| get(&ol_url).map(|b| parse_openlibrary(&b)));
        let gb = s.spawn(|| get(&gb_url).map(|b| parse_google(&b)));
        (
            ol.join()
                .unwrap_or(Err(FetchError::Network("worker panicked".into()))),
            gb.join()
                .unwrap_or(Err(FetchError::Network("worker panicked".into()))),
        )
    });
    let mut out = SearchResult {
        candidates: Vec::new(),
        failed: Vec::new(),
    };
    for (name, r) in [("Open Library", ol), ("Google Books", gb)] {
        match r {
            Ok(c) => out.candidates.extend(c),
            Err(_) => out.failed.push(name.to_owned()),
        }
    }
    out
}

fn url<'a>(base: &str, params: impl IntoIterator<Item = (&'a str, &'a str)>) -> String {
    net::Url::parse_with_params(base, params).map_or_else(|_| base.to_owned(), |u| u.into())
}

/// Fill in the description from the Open Library work record. Anything else, or any error, returns `c` as it is.
pub fn detail(c: Candidate) -> Candidate {
    if c.provider != "openlibrary" || c.description.is_some() {
        return c;
    }
    let Some(u) = ol_work_url(&c.provider_id) else { return c };
    match fetch(&u) {
        Ok(body) => Candidate {
            description: parse_ol_description(&body),
            ..c
        },
        Err(_) => c,
    }
}

/// Only `/works/...` keys are joined onto the host; anything else (e.g. `@host/x`) could redirect the request.
fn ol_work_url(key: &str) -> Option<String> {
    key.starts_with("/works/").then(|| format!("https://openlibrary.org{key}.json"))
}

/// Cover bytes and file extension (from the URL, `jpg` when unknown), as `source_keep_cover` does.
pub fn fetch_cover(url: &str) -> Result<(Vec<u8>, String), FetchError> {
    let bytes = net::get_bytes(url, UA)?;
    let ext = match url
        .rsplit('.')
        .next()
        .map(|e| e.split(['?', '#']).next().unwrap_or(e).to_ascii_lowercase())
    {
        Some(e) if ["png", "webp", "gif", "jpeg"].contains(&e.as_str()) => e,
        _ => "jpg".to_owned(),
    };
    Ok((bytes, ext))
}

fn strings(v: &Value) -> Vec<String> {
    v.as_array()
        .into_iter()
        .flatten()
        .filter_map(|s| s.as_str().map(str::to_owned))
        .collect()
}

fn parse_openlibrary(json: &str) -> Vec<Candidate> {
    let Ok(v) = serde_json::from_str::<Value>(json) else {
        return Vec::new();
    };
    v["docs"]
        .as_array()
        .into_iter()
        .flatten()
        .filter_map(|d| {
            let authors = strings(&d["author_name"]);
            Some(Candidate {
                provider: "openlibrary".into(),
                provider_id: d["key"].as_str()?.to_owned(),
                title: d["title"].as_str()?.to_owned(),
                author: (!authors.is_empty()).then(|| authors.join(", ")),
                description: None,
                tags: clean_tags(strings(&d["subject"])),
                cover_url: d["cover_i"]
                    .as_i64()
                    .map(|i| format!("https://covers.openlibrary.org/b/id/{i}-L.jpg")),
                year: d["first_publish_year"]
                    .as_i64()
                    .and_then(|y| i32::try_from(y).ok()),
            })
        })
        .collect()
}

fn parse_ol_description(json: &str) -> Option<String> {
    let v = serde_json::from_str::<Value>(json).ok()?;
    let d = &v["description"];
    let text = d.as_str().or_else(|| d["value"].as_str())?.trim();
    (!text.is_empty()).then(|| text.to_owned())
}

fn parse_google(json: &str) -> Vec<Candidate> {
    let Ok(v) = serde_json::from_str::<Value>(json) else {
        return Vec::new();
    };
    v["items"]
        .as_array()
        .into_iter()
        .flatten()
        .filter_map(|it| {
            let i = &it["volumeInfo"];
            let authors = strings(&i["authors"]);
            let description = i["description"].as_str().map(|h| {
                html_paragraphs(h)
                    .into_iter()
                    .map(|(_, t)| t)
                    .collect::<Vec<_>>()
                    .join("\n\n")
            });
            Some(Candidate {
                provider: "googlebooks".into(),
                provider_id: it["id"].as_str()?.to_owned(),
                title: i["title"].as_str()?.to_owned(),
                author: (!authors.is_empty()).then(|| authors.join(", ")),
                description: description.filter(|d| !d.is_empty()),
                tags: clean_tags(strings(&i["categories"])),
                cover_url: i["imageLinks"]["thumbnail"]
                    .as_str()
                    .map(|u| u.replacen("http://", "https://", 1)),
                year: i["publishedDate"]
                    .as_str()
                    .and_then(|d| d.get(..4)?.parse().ok()),
            })
        })
        .collect()
}

/// Trim; drop empty or over 30 chars; dedupe ignoring case (first wins); keep 8.
pub(crate) fn clean_tags(raw: impl IntoIterator<Item = String>) -> Vec<String> {
    let mut seen = std::collections::HashSet::new();
    raw.into_iter()
        .map(|t| t.trim().to_owned())
        .filter(|t| !t.is_empty() && t.chars().count() <= 30 && seen.insert(t.to_lowercase()))
        .take(8)
        .collect()
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn work_url_rejects_non_work_keys() {
        assert_eq!(ol_work_url("/works/OL1W").as_deref(), Some("https://openlibrary.org/works/OL1W.json"));
        assert_eq!(ol_work_url("@evil.example/x"), None);
    }
    use crate::net::FetchError;
    use std::sync::Mutex;

    const OL: &str = r#"{"docs":[{"key":"/works/OL1W","title":"Mushoku Tensei","author_name":["Rifujin na Magonote"],
        "first_publish_year":2014,"cover_i":123,"subject":["Fantasy","Reincarnation","xxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxx"]}]}"#;

    #[test]
    fn openlibrary_search_parses() {
        let c = &parse_openlibrary(OL)[0];
        assert_eq!(c.provider, "openlibrary");
        assert_eq!(c.provider_id, "/works/OL1W");
        assert_eq!(c.author.as_deref(), Some("Rifujin na Magonote"));
        assert_eq!(c.year, Some(2014));
        assert_eq!(
            c.cover_url.as_deref(),
            Some("https://covers.openlibrary.org/b/id/123-L.jpg")
        );
        assert_eq!(c.tags, ["Fantasy", "Reincarnation"]);
    }

    #[test]
    fn openlibrary_description_string_or_object() {
        assert_eq!(
            parse_ol_description(r#"{"description":"Plain"}"#).as_deref(),
            Some("Plain")
        );
        assert_eq!(
            parse_ol_description(r#"{"description":{"type":"/type/text","value":"Obj"}}"#)
                .as_deref(),
            Some("Obj")
        );
        assert_eq!(parse_ol_description("{}"), None);
    }

    #[test]
    fn google_parses_and_strips_html() {
        let json = r#"{"items":[{"id":"abc","volumeInfo":{"title":"T","authors":["A","B"],"publishedDate":"2019-05-01",
            "description":"<p>One &amp; two.</p><p>Three<br>four</p>","categories":["Fiction / Fantasy"],
            "imageLinks":{"thumbnail":"http://books.google.com/x?zoom=1"}}}]}"#;
        let c = &parse_google(json)[0];
        assert_eq!(c.provider, "googlebooks");
        assert_eq!(c.author.as_deref(), Some("A, B"));
        assert_eq!(c.year, Some(2019));
        // html_paragraphs splits on <br>, so "four" is its own paragraph.
        assert_eq!(
            c.description.as_deref(),
            Some("One & two.\n\nThree\n\nfour")
        );
        assert!(c.cover_url.as_deref().unwrap().starts_with("https://"));
        assert_eq!(c.tags, ["Fiction / Fantasy"]);
    }

    #[test]
    fn clean_tags_dedupes_and_caps() {
        let mut raw: Vec<String> = ["Fantasy", "fantasy", " Magic ", ""]
            .iter()
            .map(|s| s.to_string())
            .collect();
        raw.push("x".repeat(31));
        raw.extend((0..10).map(|i| format!("t{i}")));
        let t = clean_tags(raw);
        assert_eq!(t[0], "Fantasy");
        assert!(!t.iter().any(|s| s == "fantasy"));
        assert_eq!(t[1], "Magic");
        assert_eq!(t.len(), 8);
    }

    #[test]
    fn one_provider_failing_keeps_the_other() {
        let r = search_with("T", None, |url| {
            if url.contains("googleapis") {
                Err(FetchError::Http {
                    url: url.into(),
                    status: 429,
                })
            } else {
                Ok(OL.to_owned())
            }
        });
        assert_eq!(r.candidates.len(), 1);
        assert_eq!(r.candidates[0].provider, "openlibrary");
        assert_eq!(r.failed, ["Google Books"]);
    }

    #[test]
    fn search_urls_encode_query() {
        let urls = Mutex::new(Vec::new());
        search_with("Re:Zero Vol. 1", Some("Nagatsuki"), |url| {
            urls.lock().unwrap().push(url.to_owned());
            Ok("{}".to_owned())
        });
        let urls = urls.into_inner().unwrap();
        let ol = urls.iter().find(|u| u.contains("openlibrary")).unwrap();
        assert!(
            ol.starts_with("https://openlibrary.org/search.json?title=Re%3AZero"),
            "{ol}"
        );
        assert!(ol.contains("&author=Nagatsuki"), "{ol}");
        let g = urls.iter().find(|u| u.contains("googleapis")).unwrap();
        assert!(
            g.starts_with("https://www.googleapis.com/books/v1/volumes?q=intitle%3ARe%3AZero"),
            "{g}"
        );
    }
}
