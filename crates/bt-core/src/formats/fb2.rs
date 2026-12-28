//! FictionBook 2 (.fb2, .fb2.zip): one XML file with the text as nested `<section>`s and pictures as base64.
//!
//! Read tag by tag rather than as an XML tree: many FB2 files in the wild aren't well-formed (stray `&`, unclosed
//! tags), and pictures make them large. A titled section starts a chapter; the notes come last.

use std::collections::HashMap;
use std::io::{Read, Seek};
use std::sync::LazyLock;

use base64::Engine;
use base64::alphabet;
use base64::engine::{DecodePaddingMode, GeneralPurpose, GeneralPurposeConfig};
use regex::Regex;

use super::{BadBook, IMAGE, Keep, ParsedBook, picture_ext, split_untitled, tidy};
use crate::text::decode_as;

/// Sections nested deeper than this don't start chapters: their titles are headings inside one.
const DEPTH: usize = 3;

/// Largest FB2 taken out of a zip.
const MAX_XML: u64 = 256 << 20;

enum Token<'a> {
    Open(&'a str, &'a str, bool),
    Close(&'a str),
    Text(&'a str),
}

/// Tags and the text between them. `<` that starts no tag counts as text.
fn tokens(xml: &str) -> impl Iterator<Item = Token<'_>> {
    let mut rest = xml;
    std::iter::from_fn(move || {
        loop {
            if rest.is_empty() {
                return None;
            }
            for (start, end) in [("<!--", "-->"), ("<?", "?>"), ("<![CDATA[", "]]>"), ("<!", ">")] {
                if let Some(r) = rest.strip_prefix(start) {
                    let at = r.find(end).unwrap_or(r.len());
                    rest = r.get(at + end.len()..).unwrap_or("");
                    if start == "<![CDATA[" {
                        return Some(Token::Text(&r[..at]));
                    }
                    break;
                }
            }
            if !rest.starts_with('<') {
                let at = rest.find('<').unwrap_or(rest.len());
                let (text, after) = rest.split_at(at);
                rest = after;
                if text.is_empty() {
                    continue;
                }
                return Some(Token::Text(text));
            }
            if rest.starts_with("<!") || rest.starts_with("<?") {
                continue;
            }
            let inner = &rest[1..];
            let close = inner.starts_with('/');
            let name_at = usize::from(close);
            let end = inner.find('>');
            if !inner[name_at..].starts_with(|c: char| c.is_alphabetic()) || end.is_none() {
                rest = inner;
                return Some(Token::Text("<"));
            }
            let end = end.unwrap();
            rest = &inner[end + 1..];
            let body = &inner[name_at..end];
            let alone = body.ends_with('/');
            let body = body.trim_end_matches('/');
            let (name, attrs) = body.split_once(|c: char| c.is_whitespace()).unwrap_or((body, ""));
            let name = name.rsplit(':').next().unwrap_or(name);
            return Some(if close { Token::Close(name) } else { Token::Open(name, attrs, alone) });
        }
    })
}

/// The value of attribute `name`, whatever namespace prefix it has (`l:href`, `xlink:href`).
fn attr<'a>(attrs: &'a str, name: &str) -> Option<&'a str> {
    let mut rest = attrs;
    while let Some((key, after)) = rest.split_once('=') {
        let after = after.trim_start();
        let quote = after.chars().next().filter(|c| matches!(c, '"' | '\''))?;
        let (value, next) = after[1..].split_once(quote)?;
        if key.trim().rsplit(':').next() == Some(name) {
            return Some(value);
        }
        rest = next;
    }
    None
}

static ENTITY: LazyLock<Regex> = LazyLock::new(|| Regex::new(r"&(#[xX]?[0-9a-fA-F]{1,6}|[a-zA-Z]{2,8});").unwrap());

fn unescape(s: &str) -> std::borrow::Cow<'_, str> {
    if !s.contains('&') {
        return s.into();
    }
    ENTITY.replace_all(s, |c: &regex::Captures| {
        let e = &c[1];
        let ch = match e.strip_prefix('#') {
            Some(n) => match n.strip_prefix(['x', 'X']) {
                Some(h) => u32::from_str_radix(h, 16).ok(),
                None => n.parse().ok(),
            }
            .and_then(char::from_u32),
            None => match e {
                "amp" => Some('&'),
                "lt" => Some('<'),
                "gt" => Some('>'),
                "quot" => Some('"'),
                "apos" => Some('\''),
                "nbsp" => Some('\u{A0}'),
                "mdash" => Some('—'),
                "ndash" => Some('–'),
                "hellip" => Some('…'),
                "laquo" => Some('«'),
                "raquo" => Some('»'),
                _ => None,
            },
        };
        ch.map_or_else(|| c[0].to_owned(), String::from)
    })
}

#[derive(Default)]
struct Author {
    first: String,
    middle: String,
    last: String,
    nick: String,
}

impl Author {
    fn name(&self) -> String {
        let full = tidy(&format!("{} {} {}", self.first, self.middle, self.last));
        if full.is_empty() { tidy(&self.nick) } else { full }
    }
}

type Paras = Vec<(bool, String)>;

/// The encoding an XML declaration names; readers must believe it (windows-1251 files are common).
fn declared(bytes: &[u8]) -> Option<String> {
    let head = String::from_utf8_lossy(&bytes[..bytes.len().min(200)]).into_owned();
    let head = &head[..head.find("?>")?];
    let label = attr(head.get(head.find("encoding")?..)?, "encoding")?.to_owned();
    // A file saved again as UTF-8 often keeps its old declaration.
    (!label.eq_ignore_ascii_case("utf-8") && std::str::from_utf8(bytes).is_err()).then_some(label)
}

pub fn is_fb2(head: &[u8]) -> bool {
    decode_as(&head[..head.len().min(4096)], None).0.contains("<FictionBook")
}

/// The FB2 inside a zip (`book.fb2.zip`, how libraries hand them out).
pub fn zipped_fb2<R: Read + Seek>(file: R) -> Option<Vec<u8>> {
    let mut zip = zip::ZipArchive::new(file).ok()?;
    let name = zip.file_names().flatten().find(|n| n.to_lowercase().ends_with(".fb2"))?.into_owned();
    let mut out = Vec::new();
    zip.by_name(&name).ok()?.take(MAX_XML).read_to_end(&mut out).ok()?;
    Some(out)
}

pub fn read_fb2(bytes: Vec<u8>, keep: &mut Keep) -> Result<ParsedBook, BadBook> {
    // ponytail: the file is held whole, once; read it in pieces if FB2 files over ~200 MB ever turn up.
    let xml = String::from_utf8(bytes).unwrap_or_else(|e| {
        let bytes = e.into_bytes();
        decode_as(&bytes, declared(&bytes).as_deref()).0
    });
    if !xml.contains("<FictionBook") {
        return Err(BadBook::NotBook);
    }

    // Pictures: where each one's base64 is, by id.
    let mut stack: Vec<&str> = Vec::new();
    let mut title = String::new();
    let mut lang = String::new();
    let mut authors: Vec<Author> = Vec::new();
    let mut cover_id: Option<&str> = None;
    let mut binaries: HashMap<&str, &str> = HashMap::new();
    let mut binary: Option<&str> = None;
    // Chapters: title (None: text outside any titled section) and paragraphs.
    let mut groups: Vec<(Option<String>, Paras)> = Vec::new();
    let mut notes: Vec<(Option<String>, Paras)> = Vec::new();
    let mut in_notes = false;
    let mut buf = String::new();
    let mut heading: Vec<String> = Vec::new();

    fn put(groups: &mut Vec<(Option<String>, Paras)>, p: (bool, String)) {
        match groups.last_mut() {
            Some((_, ps)) => ps.push(p),
            None => groups.push((None, vec![p])),
        }
    }

    /// Words gathered so far become a paragraph (`heading`: a subtitle), or a line of the title being read.
    fn flush(buf: &mut String, in_title: bool, lines: &mut Vec<String>, heading: bool, out: &mut Vec<(Option<String>, Paras)>) {
        let text = tidy(&unescape(buf));
        buf.clear();
        if text.is_empty() {
        } else if in_title {
            lines.push(text);
        } else {
            put(out, (heading, text));
        }
    }

    for t in tokens(&xml) {
        match t {
            Token::Open(name, attrs, alone) => {
                let info = stack.contains(&"title-info");
                match name {
                    "body" => in_notes = attr(attrs, "name").is_some_and(|n| matches!(n, "notes" | "comments" | "footnotes")),
                    "author" if info => authors.push(Author::default()),
                    "binary" => binary = attr(attrs, "id"),
                    "image" => {
                        let id = attr(attrs, "href").map(|h| h.trim_start_matches('#'));
                        if stack.contains(&"coverpage") {
                            cover_id = cover_id.or(if info { id } else { None });
                        } else if stack.contains(&"body")
                            && let Some(id) = id
                        {
                            // Inside a paragraph: the words before it come first.
                            let out = if in_notes { &mut notes } else { &mut groups };
                            flush(&mut buf, false, &mut heading, false, out);
                            put(out, (false, format!("{IMAGE}{id}")));
                        }
                    }
                    // Words still waiting belong to a tag that was never closed.
                    "p" | "v" | "subtitle" | "text-author" | "td" | "th" | "date" | "title" | "section" if stack.contains(&"body") => {
                        let out = if in_notes { &mut notes } else { &mut groups };
                        flush(&mut buf, stack.contains(&"title"), &mut heading, false, out);
                        if name == "title" {
                            heading.clear();
                        }
                        // Untitled sections at the top are chapters of their own in a book without titles.
                        if name == "section" && !in_notes && stack.last() == Some(&"body") {
                            groups.push((None, Vec::new()));
                        }
                    }
                    _ => {}
                }
                if !alone {
                    stack.push(name);
                }
            }
            Token::Text(text) => match stack.last() {
                Some(&"binary") => {
                    if let Some(id) = binary {
                        binaries.insert(id, text);
                    }
                }
                Some(&parent) if stack.contains(&"title-info") => {
                    let words = unescape(text);
                    let author = if stack.contains(&"author") { authors.last_mut() } else { None };
                    match (parent, author) {
                        ("book-title", _) => title.push_str(&words),
                        ("lang", _) => lang.push_str(&words),
                        ("first-name", Some(a)) => a.first.push_str(&words),
                        ("middle-name", Some(a)) => a.middle.push_str(&words),
                        ("last-name", Some(a)) => a.last.push_str(&words),
                        ("nickname", Some(a)) => a.nick.push_str(&words),
                        _ => {}
                    }
                }
                Some(_) if stack.contains(&"body") => buf.push_str(text),
                _ => {}
            },
            Token::Close(name) => {
                // Close up to the matching tag: an unclosed one inside ends with its parent.
                let Some(at) = stack.iter().rposition(|n| *n == name) else { continue };
                stack.truncate(at);
                if !stack.contains(&"body") {
                    continue;
                }
                let out = if in_notes { &mut notes } else { &mut groups };
                match name {
                    "p" | "v" | "subtitle" | "text-author" | "td" | "th" | "date" | "section" => {
                        flush(&mut buf, stack.contains(&"title"), &mut heading, name == "subtitle", out);
                    }
                    "title" => {
                        flush(&mut buf, true, &mut heading, false, out); // no <p> inside
                        let lines = std::mem::take(&mut heading);
                        let depth = stack.iter().filter(|n| **n == "section").count();
                        if lines.is_empty() || (depth == 0 && !in_notes) {
                            // The body's own title is the book's, already known.
                            continue;
                        }
                        let name = lines.join(". ").replace(".. ", ". ");
                        let paras: Paras = lines.into_iter().map(|l| (true, l)).collect();
                        if depth > DEPTH || in_notes {
                            paras.into_iter().for_each(|p| put(out, p));
                            continue;
                        }
                        // "Part One" with no text of its own opens the first chapter in it.
                        let only_headings = out.last().is_some_and(|(_, ps)| ps.iter().all(|(h, _)| *h));
                        if only_headings {
                            let (_, ps) = out.last_mut().unwrap();
                            let mut before = std::mem::take(ps);
                            before.extend(paras);
                            *out.last_mut().unwrap() = (Some(name), before);
                        } else {
                            out.push((Some(name), paras));
                        }
                    }
                    _ => {}
                }
            }
        }
    }

    let mut kept: HashMap<&str, String> = HashMap::new();
    let base64 = GeneralPurpose::new(&alphabet::STANDARD, GeneralPurposeConfig::new().with_decode_padding_mode(DecodePaddingMode::Indifferent).with_decode_allow_trailing_bits(true));
    let load = |id: &str| {
        let text: String = binaries.get(id)?.chars().filter(|c| !c.is_whitespace()).collect();
        base64.decode(text).ok()
    };
    let cover = cover_id.and_then(load).and_then(|b| Some((picture_ext(&b)?.to_owned(), b))).map(|(ext, b)| (b, ext));
    let mut picture = |id: &str| -> Option<String> {
        if let Some((k, _)) = binaries.get_key_value(id) {
            if let Some(name) = kept.get(k) {
                return Some(name.clone());
            }
            let bytes = load(id)?;
            let name = format!("img/{}.{}", kept.len(), picture_ext(&bytes)?);
            keep(name.clone(), bytes);
            kept.insert(k, name.clone());
            return Some(name);
        }
        None
    };
    let titled = groups.iter().any(|(t, _)| t.is_some());
    let mut chapters: Vec<(Option<String>, Paras)> = Vec::new();
    for (name, paras) in groups {
        let paras: Paras = paras
            .into_iter()
            .filter_map(|(h, p)| match p.strip_prefix(IMAGE) {
                Some(id) => picture(id).map(|n| (false, format!("{IMAGE}{n}"))),
                None => Some((h, p)),
            })
            .collect();
        if paras.is_empty() {
            continue;
        }
        match (&name, chapters.last_mut()) {
            // Untitled text after a chapter belongs to it.
            (None, Some((_, prev))) if titled => prev.extend(paras),
            _ => chapters.push((name, paras)),
        }
    }
    let mut chapters = split_untitled(chapters);
    let notes: Paras = notes.into_iter().flat_map(|(_, p)| p).filter(|(_, p)| !p.starts_with(IMAGE)).collect();
    if !notes.is_empty() {
        chapters.push(super::chapter("Notes".into(), notes));
    }
    let some = |s: String| Some(s).filter(|s| !s.is_empty());
    Ok(ParsedBook {
        title: some(tidy(&title)),
        author: some(authors.iter().map(Author::name).filter(|n| !n.is_empty()).collect::<Vec<_>>().join(", ")),
        language: some(tidy(&lang)),
        cover,
        images: Vec::new(),
        chapters,
    })
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::model::ReaderBlock;

    fn read(s: &[u8]) -> (ParsedBook, Vec<String>) {
        let mut kept = Vec::new();
        let b = read_fb2(s.to_vec(), &mut |n, _| kept.push(n)).unwrap();
        (b, kept)
    }

    fn titles(b: &ParsedBook) -> Vec<&str> {
        b.chapters.iter().map(|c| c.title.as_str()).collect()
    }

    const PNG: &str = "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8BQDwAEhQGAhKmMIQAAAABJRU5ErkJggg==";

    #[test]
    fn sections_notes_pictures_and_metadata() {
        let xml = format!(
            r##"<?xml version="1.0" encoding="utf-8"?><FictionBook xmlns:l="http://www.w3.org/1999/xlink"><description><title-info>
<author><first-name>Ann</first-name><last-name>Writer</last-name></author><author><nickname>bob</nickname></author>
<book-title>Salt &amp; Smoke</book-title><annotation><p>About.</p></annotation><lang>en</lang><coverpage><image l:href="#c.png"/></coverpage></title-info>
<document-info><author><nickname>scanner</nickname></author></document-info></description>
<body><title><p>Salt</p></title><epigraph><p>Before it all.</p></epigraph>
<section><title><p>Part One</p></title><section><title><p>Chapter 1</p><p>The Road</p></title><p>It <emphasis>be</emphasis>gan<a l:href="#n1" type="note">[1]</a>.</p>
<image l:href="#c.png"/><p>AT&T — 1 < 2.<section><p>Unclosed above.</p></section></section>
<section><title><p>Chapter 2</p></title><poem><stanza><v>Line a</v><v>Line b</v></stanza></poem></section></section></body>
<body name="notes"><section id="n1"><title><p>1</p></title><p>A note.</p></section></body>
<binary id="c.png" content-type="image/png">{}
{}</binary></FictionBook>"##,
            &PNG[..40],
            &PNG[40..]
        );
        let (b, kept) = read(xml.as_bytes());
        assert_eq!((b.title.as_deref(), b.author.as_deref(), b.language.as_deref()), (Some("Salt & Smoke"), Some("Ann Writer, bob"), Some("en")));
        assert!(b.cover.as_ref().is_some_and(|(_, e)| e == "png"));
        assert_eq!(titles(&b), ["Start", "Chapter 1. The Road", "Chapter 2", "Notes"]);
        assert_eq!(kept, ["img/0.png"]);
        let text: Vec<String> = b.chapters[1]
            .blocks
            .iter()
            .map(|b| match b {
                ReaderBlock::Heading { text } => format!("# {text}"),
                ReaderBlock::Paragraph { text, .. } => text.clone(),
                ReaderBlock::Image { path } => format!("[{path}]"),
            })
            .collect();
        assert_eq!(text, ["# Part One", "# Chapter 1", "# The Road", "It began[1].", "[img/0.png]", "AT&T — 1 < 2.", "Unclosed above."]);
        assert_eq!(b.chapters[2].blocks.len(), 3);
    }

    #[test]
    fn windows_1251_and_books_without_titles() {
        let xml = r#"<?xml version="1.0" encoding="windows-1251"?><FictionBook><description><title-info><book-title>Война</book-title></title-info></description><body><section><p>Раз.</p></section><section><p>Два.</p></section></body></FictionBook>"#;
        let (bytes, _, _) = encoding_rs::WINDOWS_1251.encode(xml);
        let (b, _) = read(&bytes);
        assert_eq!(b.title.as_deref(), Some("Война"));
        assert_eq!(titles(&b), ["Section 1", "Section 2"]);
        assert_eq!(read_fb2(b"<html/>".to_vec(), &mut |_, _| {}).unwrap_err(), BadBook::NotBook);
    }
}
