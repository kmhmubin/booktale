//! EPUB 2/3 -> chapters. Reads container.xml -> OPF (metadata, manifest, spine) -> nav/NCX titles.

use std::collections::HashMap;
use std::fmt;
use std::io::{Cursor, Read, Seek};
use std::sync::LazyLock;

use regex::Regex;
use roxmltree::{Document, Node, ParsingOptions};
use scraper::{Html, Selector};
use zip::ZipArchive;

use super::{IMAGE, Keep, ParsedChapter, chapter, html_paragraphs};
use crate::text::decode;

/// Largest single entry we will inflate (zip-bomb guard). Real chapters are KBs, covers a few MB.
const MAX_ENTRY: u64 = 64 << 20;

#[derive(Debug, Clone, PartialEq)]
pub struct ParsedBook {
    pub title: Option<String>,
    pub author: Option<String>,
    pub language: Option<String>,
    /// Cover image bytes and file extension (`jpg`, `png`, ...).
    pub cover: Option<(Vec<u8>, String)>,
    /// Illustrations: name inside the book's content folder (`img/3.jpg`) and bytes. Image blocks point at the name.
    /// Empty when they went to a [Keep] instead.
    pub images: Vec<(String, Vec<u8>)>,
    pub chapters: Vec<ParsedChapter>,
}

#[derive(Debug, Clone, PartialEq)]
pub enum EpubError {
    /// Not a zip, or no `META-INF/container.xml`.
    NotEpub,
    /// Chapter files are encrypted (DRM). Font obfuscation alone is fine.
    Drm,
    /// Missing or unreadable OPF.
    Broken(String),
}

impl fmt::Display for EpubError {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        match self {
            EpubError::NotEpub => f.write_str("not an EPUB file"),
            EpubError::Drm => f.write_str("this EPUB is DRM-protected and can't be opened"),
            EpubError::Broken(why) => write!(f, "damaged EPUB: {why}"),
        }
    }
}

impl std::error::Error for EpubError {}

fn read<R: Read + Seek>(zip: &mut ZipArchive<R>, path: &str) -> Option<Vec<u8>> {
    let at = zip.index_for_name(path).or_else(|| {
        // Zipped on a computer that doesn't mind: other capitals, or `\\` between folders.
        let same = |n: &str| n.len() == path.len() && n.replace('\\', "/").eq_ignore_ascii_case(path);
        (0..zip.len()).find(|&i| zip.name_for_index(i).and_then(Result::ok).is_some_and(|n| same(&n)))
    })?;
    let entry = zip.by_index(at).ok()?;
    let mut out = Vec::new();
    entry.take(MAX_ENTRY).read_to_end(&mut out).ok()?;
    Some(out)
}

/// Names only HTML knows (`&nbsp;`) and a bare `&` stop an XML parser: written out, the rest of the file reads fine.
fn repaired(xml: String) -> String {
    static LOOSE: LazyLock<Regex> = LazyLock::new(|| Regex::new(r"&(#?\w{1,10};)?").unwrap());
    if self::xml(&xml).is_ok() {
        return xml;
    }
    LOOSE
        .replace_all(&xml, |c: &regex::Captures| match c.get(1).map(|m| m.as_str()) {
            Some(e) if e.starts_with('#') || matches!(e, "amp;" | "lt;" | "gt;" | "quot;" | "apos;") => c[0].to_owned(),
            Some("nbsp;") => " ".into(),
            Some(e) => format!("&amp;{e}"),
            None => "&amp;".into(),
        })
        .into_owned()
}

fn xml(text: &str) -> Result<Document<'_>, EpubError> {
    let opts = ParsingOptions { allow_dtd: true, ..Default::default() };
    Document::parse_with_options(text, opts).map_err(|e| EpubError::Broken(e.to_string()))
}

/// `href` (relative to the file in `base_dir`, maybe %-encoded, maybe with `#frag`) -> zip path.
/// The picture an SVG wraps: the first `<image>`'s `href` / `xlink:href`.
fn svg_image(svg: &str) -> Option<String> {
    let doc = Document::parse_with_options(svg, ParsingOptions { allow_dtd: true, ..Default::default() }).ok()?;
    let img = doc.descendants().find(|n| n.tag_name().name() == "image")?;
    img.attributes().find(|a| a.name() == "href").map(|a| a.value().to_string())
}

fn resolve(base_dir: &str, href: &str) -> String {
    let href = href.split(['#', '?']).next().unwrap_or("");
    let href = percent_decode(href);
    let joined = if let Some(abs) = href.strip_prefix('/') { abs.to_string() } else { format!("{base_dir}{href}") };
    let mut parts: Vec<&str> = Vec::new();
    for seg in joined.split('/') {
        match seg {
            "" | "." => {}
            ".." => {
                parts.pop();
            }
            s => parts.push(s),
        }
    }
    parts.join("/")
}

fn percent_decode(s: &str) -> String {
    let b = s.as_bytes();
    let mut out = Vec::with_capacity(b.len());
    let mut i = 0;
    while i < b.len() {
        if b[i] == b'%'
            && let Some(v) = s.get(i + 1..i + 3).and_then(|h| u8::from_str_radix(h, 16).ok())
        {
            out.push(v);
            i += 3;
            continue;
        }
        out.push(b[i]);
        i += 1;
    }
    String::from_utf8_lossy(&out).into_owned()
}

fn dir_of(path: &str) -> &str {
    path.rfind('/').map_or("", |i| &path[..=i])
}

fn clean(s: &str) -> String {
    s.split_whitespace().collect::<Vec<_>>().join(" ")
}

fn child_text(parent: Node, name: &str) -> Option<String> {
    parent
        .descendants()
        .find(|n| n.tag_name().name() == name)
        .map(|n| clean(&n.descendants().filter(|d| d.is_text()).filter_map(|d| d.text()).collect::<String>()))
        .filter(|s| !s.is_empty())
}

/// Every author, without the translators and illustrators listed beside them (EPUB 2 `opf:role`, EPUB 3 `refines`).
fn authors(metadata: Node) -> Option<String> {
    let role = |n: &Node| {
        let refined = || {
            let id = format!("#{}", n.attribute("id")?);
            let meta = metadata.descendants().find(|m| m.attribute("refines") == Some(&id) && m.attribute("property") == Some("role"))?;
            meta.text().map(|t| t.trim().to_owned())
        };
        n.attributes().find(|a| a.name() == "role").map(|a| a.value().to_owned()).or_else(refined)
    };
    let all: Vec<Node> = metadata.descendants().filter(|n| n.tag_name().name() == "creator").collect();
    let names = |only: bool| {
        let mut out: Vec<String> = Vec::new();
        for n in all.iter().filter(|n| !only || role(n).is_none_or(|r| r == "aut")) {
            let name = clean(&n.descendants().filter(|d| d.is_text()).filter_map(|d| d.text()).collect::<String>());
            if !name.is_empty() && !out.contains(&name) {
                out.push(name);
            }
        }
        Some(out.join(", ")).filter(|n| !n.is_empty())
    };
    names(true).or_else(|| names(false))
}

struct Item {
    href: String,
    media_type: String,
    properties: String,
}

/// [read_epub] from memory, with the pictures.
pub fn parse_epub(bytes: &[u8]) -> Result<ParsedBook, EpubError> {
    let mut images = Vec::new();
    let book = read_epub(Cursor::new(bytes), &mut |name, bytes| images.push((name, bytes)))?;
    Ok(ParsedBook { images, ..book })
}

/// The package file: its path and text.
fn package<R: Read + Seek>(zip: &mut ZipArchive<R>) -> Result<(String, String), EpubError> {
    let container = read(zip, "META-INF/container.xml").map(|c| repaired(decode(&c)));
    let named = container.as_deref().and_then(|c| {
        let doc = xml(c).ok()?;
        doc.descendants().find(|n| n.tag_name().name() == "rootfile").and_then(|n| n.attribute("full-path")).map(percent_decode)
    });
    // Without a container that says where, the package file is still in there.
    let any = || (0..zip.len()).filter_map(|i| zip.name_for_index(i)?.ok()).map(|n| n.into_owned()).find(|n| n.to_lowercase().ends_with(".opf"));
    let opf_path = named.filter(|p| zip.index_for_name(p).is_some()).or_else(any).ok_or(EpubError::NotEpub)?;
    let text = repaired(decode(&read(zip, &opf_path).ok_or_else(|| EpubError::Broken(format!("missing {opf_path}")))?));
    Ok((opf_path, text))
}

/// The genres an EPUB names (`dc:subject`). Shops write a shelf path in one ("Fiction / Fantasy / Epic"), and words
/// that fit any novel say nothing.
pub fn epub_genres<R: Read + Seek>(file: R) -> Vec<String> {
    let Ok(mut zip) = ZipArchive::new(file) else { return Vec::new() };
    let Ok((_, text)) = package(&mut zip) else { return Vec::new() };
    let Ok(opf) = xml(&text) else { return Vec::new() };
    let subjects = opf.descendants().filter(|n| n.tag_name().name() == "subject").filter_map(|n| n.text());
    let parts = subjects.flat_map(|s| s.split(['/', ',', ';']).flat_map(|p| p.split("--")).map(clean).collect::<Vec<_>>());
    crate::metadata::clean_tags(parts.filter(|g| {
        !["fiction", "general", "novel", "novels", "book", "books", "ebook", "ebooks"].contains(&g.to_lowercase().as_str())
    }))
}

/// The cover alone, without reading the book: for a list of files not in the library yet. Pictures only, no SVG.
pub fn epub_cover<R: Read + Seek>(file: R) -> Option<Vec<u8>> {
    let mut zip = ZipArchive::new(file).ok()?;
    let (opf_path, text) = package(&mut zip).ok()?;
    let opf = xml(&text).ok()?;
    let items = items(&opf, dir_of(&opf_path));
    let (bytes, ext) = cover_picture(&mut zip, cover(&opf, &items)?)?;
    (ext != "svg").then_some(bytes)
}

/// The manifest: what the package's files are, by id.
fn items<'a>(opf: &'a Document, base: &str) -> HashMap<&'a str, Item> {
    let mut items = HashMap::new();
    for n in opf.descendants().filter(|n| n.tag_name().name() == "item") {
        if let (Some(id), Some(href)) = (n.attribute("id"), n.attribute("href")) {
            items.insert(
                id,
                Item {
                    href: resolve(base, href),
                    media_type: n.attribute("media-type").unwrap_or("").to_string(),
                    properties: n.attribute("properties").unwrap_or("").to_string(),
                },
            );
        }
    }
    items
}

/// The cover's bytes and the ending to keep them under.
fn cover_picture<R: Read + Seek>(zip: &mut ZipArchive<R>, it: &Item) -> Option<(Vec<u8>, String)> {
    let bytes = read(zip, &it.href)?;
    let ext = match it.media_type.as_str() {
        "image/png" => "png",
        "image/gif" => "gif",
        "image/webp" => "webp",
        // An SVG cover usually wraps a picture (<image href="cover.jpg">): use the picture. A drawn one is
        // kept as SVG (the shelf draws it).
        "image/svg+xml" => {
            let dir = it.href.rfind('/').map_or("", |i| &it.href[..=i]);
            let inner = svg_image(&decode(&bytes)).map(|h| resolve(dir, &h));
            if let Some(raster) = inner.as_deref().and_then(|p| read(zip, p)) {
                let ext = inner.unwrap().rsplit_once('.').map_or("jpg".into(), |(_, e)| e.to_ascii_lowercase());
                return Some((raster, if ext == "jpeg" { "jpg".into() } else { ext }));
            }
            "svg"
        }
        _ => "jpg",
    };
    Some((bytes, ext.to_string()))
}

pub fn read_epub<R: Read + Seek>(file: R, keep: &mut Keep) -> Result<ParsedBook, EpubError> {
    let mut zip = ZipArchive::new(file).map_err(|_| EpubError::NotEpub)?;
    let (opf_path, opf_text) = package(&mut zip)?;
    let opf = xml(&opf_text)?;
    let base = dir_of(&opf_path);

    let metadata = opf.descendants().find(|n| n.tag_name().name() == "metadata");
    let title = metadata.and_then(|m| child_text(m, "title"));
    let author = metadata.and_then(authors);
    let language = metadata.and_then(|m| child_text(m, "language"));

    let items = items(&opf, base);
    let spine_node = opf.descendants().find(|n| n.tag_name().name() == "spine");
    let spine: Vec<&Item> = spine_node
        .map(|s| {
            s.children()
                .filter(|n| n.tag_name().name() == "itemref" && n.attribute("linear") != Some("no"))
                .filter_map(|n| items.get(n.attribute("idref")?))
                .collect()
        })
        .unwrap_or_default();

    // DRM: Adobe/Readium encrypt chapter files; IDPF/Adobe font obfuscation only touches fonts.
    if let Some(enc) = read(&mut zip, "META-INF/encryption.xml") {
        let enc = decode(&enc);
        if let Ok(doc) = xml(&enc) {
            let encrypted: Vec<String> = doc
                .descendants()
                .filter(|n| n.tag_name().name() == "CipherReference")
                .filter_map(|n| n.attribute("URI").map(|u| resolve("", u)))
                .collect();
            if spine.iter().any(|it| encrypted.contains(&it.href)) {
                return Err(EpubError::Drm);
            }
        }
    }

    let mut cover_href = cover(&opf, &items).map(|it| it.href.clone());
    let mut cover = cover(&opf, &items).and_then(|it| cover_picture(&mut zip, it));

    let (toc, frags) = toc(&mut zip, &items, spine_node.and_then(|s| s.attribute("toc")));

    // (title, paragraphs). A file with no TOC entry continues the previous chapter
    // (Calibre-style splits) when the book has a TOC at all.
    let mut groups: Vec<(String, Vec<(bool, String)>)> = Vec::new();
    let mut named: HashMap<String, String> = HashMap::new(); // zip path -> name
    // Comics and picture books: pages without a word. They are dropped before the first chapter of any other book.
    let mut wordless: Vec<(bool, String)> = Vec::new();
    for batch in spine.chunks(super::BATCH) {
        let raw: Vec<(&Item, Vec<u8>)> = batch.iter().filter_map(|it| Some((*it, read(&mut zip, &it.href)?))).collect();
        let read_pages = super::side_by_side(&raw, |(it, raw)| {
            // A page can be a picture itself, with no HTML around it.
            let html = if it.media_type.starts_with("image/") && svg_image(&decode(raw)).is_none() {
                format!("<img src=\"/{}\"/>", it.href.replace('%', "%25").replace('#', "%23").replace('?', "%3F").replace('"', "%22"))
            } else {
                decode(raw)
            };
            pieces(&html, frags.get(it.href.as_str())).into_iter().map(|(part, piece)| (part, html_paragraphs(piece))).collect::<Vec<_>>()
        });
        let parts = raw.iter().zip(read_pages).flat_map(|((it, _), parts)| parts.into_iter().map(move |(part, paras)| (*it, part, paras)));
        for (it, part, read_paras) in parts {
            let dir = it.href.rfind('/').map_or("", |i| &it.href[..=i]);
            let mut paras = Vec::new();
            // No cover named: a first page that is only a picture is one.
            if cover.is_none()
                && groups.is_empty()
                && wordless.is_empty()
                && let [(_, only)] = read_paras.as_slice()
                && let Some(path) = only.strip_prefix(IMAGE).map(|s| resolve(dir, s))
                && let Some(bytes) = read(&mut zip, &path)
                && let Some(ext) = super::picture_ext(&bytes)
            {
                cover = Some((bytes, ext.to_owned()));
                cover_href = Some(path);
            }
            for (heading, p) in read_paras {
                let Some(src) = p.strip_prefix(IMAGE) else {
                    paras.push((heading, p));
                    continue;
                };
                let path = resolve(dir, src);
                if Some(&path) == cover_href.as_ref() {
                    continue; // the cover is shown on the shelf, not as a page
                }
                let name = match named.get(&path) {
                    Some(n) => n.clone(),
                    None => {
                        let Some(bytes) = read(&mut zip, &path) else { continue };
                        let ext = path.rsplit_once('.').map_or("jpg", |(_, e)| e).to_ascii_lowercase();
                        let ext = if ext.len() <= 4 && ext.chars().all(|c| c.is_ascii_alphanumeric()) { ext } else { "jpg".into() };
                        let n = format!("img/{}.{ext}", named.len());
                        keep(n.clone(), bytes);
                        named.insert(path, n.clone());
                        n
                    }
                };
                paras.push((false, format!("{IMAGE}{name}")));
            }
            let has_text = paras.iter().any(|(_, p)| !p.starts_with(IMAGE));
            if !has_text && groups.is_empty() {
                wordless.extend(paras); // empty page, or pictures before the first chapter (title page, cover)
                continue;
            }
            if paras.is_empty() {
                continue;
            }
            match (part.as_ref().or(toc.get(it.href.as_str())), groups.last_mut()) {
                (None, Some((_, prev))) if !toc.is_empty() => prev.extend(paras),
                (title, _) => {
                    let title = title
                        .cloned()
                        .or_else(|| paras.iter().find(|(h, _)| *h).map(|(_, t)| t.clone()))
                        .unwrap_or_else(|| format!("Section {}", groups.len() + 1));
                    groups.push((title, paras));
                }
            }
        }
    }
    if groups.is_empty() && !wordless.is_empty() {
        groups.push(("Pages".into(), wordless));
    }
    let chapters = groups.into_iter().map(|(title, paras)| chapter(title, paras)).collect();
    Ok(ParsedBook { title, author, language, cover, images: Vec::new(), chapters })
}

fn cover<'a>(opf: &Document, items: &'a HashMap<&str, Item>) -> Option<&'a Item> {
    let is_image = |it: &&Item| it.media_type.starts_with("image/");
    items
        .values()
        .find(|it| it.properties.split_whitespace().any(|p| p == "cover-image"))
        .or_else(|| {
            let id = opf
                .descendants()
                .find(|n| n.tag_name().name() == "meta" && n.attribute("name") == Some("cover"))?
                .attribute("content")?;
            items.get(id).filter(is_image)
        })
        .or_else(|| items.iter().find(|(id, it)| id.to_lowercase().contains("cover") && is_image(it)).map(|(_, it)| it))
}

/// Zip path -> first TOC title pointing into it. EPUB 3 nav first, then EPUB 2 NCX.
/// The TOC: file → its first entry's title, and file → every `#fragment` entry in it (fragment, title), in order.
type Toc = (HashMap<String, String>, HashMap<String, Vec<(String, String)>>);

fn toc<R: Read + Seek>(zip: &mut ZipArchive<R>, items: &HashMap<&str, Item>, ncx_id: Option<&str>) -> Toc {
    let mut map = HashMap::new();
    let mut frags: HashMap<String, Vec<(String, String)>> = HashMap::new();
    let mut add = |map: &mut HashMap<String, String>, base: &str, href: &str, title: String| {
        let path = resolve(base, href);
        if let Some((_, frag)) = href.split_once('#')
            && !frag.is_empty()
        {
            frags.entry(path.clone()).or_default().push((percent_decode(frag), title.clone()));
        }
        map.entry(path).or_insert(title);
    };
    if let Some(nav) = items.values().find(|it| it.properties.split_whitespace().any(|p| p == "nav"))
        && let Some(raw) = read(zip, &nav.href)
    {
        let doc = Html::parse_document(&decode(&raw));
        let navs = Selector::parse("nav").unwrap();
        let links = Selector::parse("a[href]").unwrap();
        let toc_nav = doc
            .select(&navs)
            .find(|n| n.value().attrs().any(|(_, v)| v.split_whitespace().any(|t| t == "toc")))
            .or_else(|| doc.select(&navs).next());
        if let Some(toc_nav) = toc_nav {
            for a in toc_nav.select(&links) {
                let title = clean(&a.text().collect::<String>());
                if !title.is_empty() {
                    add(&mut map, dir_of(&nav.href), a.value().attr("href").unwrap_or(""), title);
                }
            }
        }
    }
    if !map.is_empty() {
        return (map, frags);
    }
    let ncx = ncx_id
        .and_then(|id| items.get(id))
        .or_else(|| items.values().find(|it| it.media_type == "application/x-dtbncx+xml"));
    if let Some(ncx) = ncx
        && let Some(raw) = read(zip, &ncx.href)
    {
        let text = repaired(decode(&raw));
        if let Ok(doc) = xml(&text) {
            for point in doc.descendants().filter(|n| n.tag_name().name() == "navPoint") {
                let label = point
                    .children()
                    .find(|n| n.tag_name().name() == "navLabel")
                    .and_then(|l| child_text(l, "text"));
                let src = point.children().find(|n| n.tag_name().name() == "content").and_then(|c| c.attribute("src"));
                if let (Some(label), Some(src)) = (label, src) {
                    add(&mut map, dir_of(&ncx.href), src, label);
                }
            }
        }
    }
    (map, frags)
}

/// A file holding several TOC chapters (`ch.xhtml#c2`, `#c3`…), cut where each one's element starts. The text
/// before the second goes with the first. One piece, untitled, when the file has fewer than two.
fn pieces<'a>(html: &'a str, frags: Option<&Vec<(String, String)>>) -> Vec<(Option<String>, &'a str)> {
    let mut cuts: Vec<(usize, String)> = Vec::new();
    for (frag, title) in frags.into_iter().flatten() {
        let at = [format!("id=\"{frag}\""), format!("id='{frag}'")].iter().find_map(|a| html.find(a.as_str()));
        if let Some(tag) = at.and_then(|i| html[..i].rfind('<'))
            && !cuts.iter().any(|(c, _)| *c == tag)
        {
            cuts.push((tag, title.clone()));
        }
    }
    if cuts.len() < 2 {
        return vec![(None, html)];
    }
    cuts.sort_by_key(|(c, _)| *c);
    cuts[0].0 = 0;
    let ends: Vec<usize> = cuts.iter().skip(1).map(|(c, _)| *c).chain([html.len()]).collect();
    cuts.into_iter().zip(ends).map(|((start, title), end)| (Some(title), &html[start..end])).collect()
}

#[cfg(test)]
pub(crate) mod tests {
    use std::io::Write;

    use zip::write::SimpleFileOptions;

    use super::*;
    use crate::model::ReaderBlock;

    /// Build an EPUB in memory from (path, content) pairs; `mimetype` is added first.
    pub(crate) fn epub(files: &[(&str, &[u8])]) -> Vec<u8> {
        let mut w = zip::ZipWriter::new(Cursor::new(Vec::new()));
        let opts = SimpleFileOptions::default();
        w.start_file("mimetype", opts.compression_method(zip::CompressionMethod::Stored)).unwrap();
        w.write_all(b"application/epub+zip").unwrap();
        for (path, content) in files {
            w.start_file(*path, opts).unwrap();
            w.write_all(content).unwrap();
        }
        w.finish().unwrap().into_inner()
    }

    const CONTAINER: &[u8] = br#"<?xml version="1.0"?><container version="1.0" xmlns="urn:oasis:names:tc:opendocument:xmlns:container"><rootfiles><rootfile full-path="OEBPS/content.opf" media-type="application/oebps-package+xml"/></rootfiles></container>"#;

    fn page(body: &str) -> Vec<u8> {
        format!(r#"<?xml version="1.0" encoding="UTF-8"?><html xmlns="http://www.w3.org/1999/xhtml"><head><title>x</title></head><body>{body}</body></html>"#).into_bytes()
    }

    /// EPUB 3: nav TOC, cover-image, a cover page, a Calibre-style split file, %-encoded href.
    pub(crate) fn sample_epub3() -> Vec<u8> {
        let opf = br#"<?xml version="1.0" encoding="UTF-8"?>
<package xmlns="http://www.idpf.org/2007/opf" version="3.0" unique-identifier="id">
  <metadata xmlns:dc="http://purl.org/dc/elements/1.1/">
    <dc:title>The   Test Novel</dc:title><dc:creator>Ann Writer</dc:creator><dc:language>en</dc:language>
  </metadata>
  <manifest>
    <item id="nav" href="nav.xhtml" media-type="application/xhtml+xml" properties="nav"/>
    <item id="cov" href="images/cover.jpg" media-type="image/jpeg" properties="cover-image"/>
    <item id="cp" href="Text/cover.xhtml" media-type="application/xhtml+xml"/>
    <item id="c1" href="Text/ch%201.xhtml" media-type="application/xhtml+xml"/>
    <item id="c1b" href="Text/ch1_split.xhtml" media-type="application/xhtml+xml"/>
    <item id="c2" href="Text/ch2.xhtml" media-type="application/xhtml+xml"/>
    <item id="notes" href="Text/notes.xhtml" media-type="application/xhtml+xml"/>
  </manifest>
  <spine><itemref idref="cp"/><itemref idref="c1"/><itemref idref="c1b"/><itemref idref="c2"/><itemref idref="notes" linear="no"/></spine>
</package>"#;
        let nav = page(
            r#"<nav epub:type="landmarks"><a href="Text/cover.xhtml">Cover</a></nav>
               <nav epub:type="toc"><ol><li><a href="Text/ch%201.xhtml#top">One: The Start</a></li><li><a href="Text/ch2.xhtml">Two</a></li></ol></nav>"#,
        );
        epub(&[
            ("META-INF/container.xml", CONTAINER),
            ("OEBPS/content.opf", opf),
            ("OEBPS/nav.xhtml", &nav),
            ("OEBPS/images/cover.jpg", b"\xff\xd8fakejpeg"),
            ("OEBPS/Text/cover.xhtml", &page(r#"<img src="../images/cover.jpg"/>"#)),
            ("OEBPS/Text/ch 1.xhtml", &page("<h1>Chapter One</h1><p>It began.</p>")),
            ("OEBPS/Text/ch1_split.xhtml", &page("<p>Still chapter one.</p>")),
            ("OEBPS/Text/ch2.xhtml", &page(r#"<h2>Chapter Two</h2><p>আমি বাংলায় গান গাই।</p><img src="../images/fig%201.png"/>"#)),
            ("OEBPS/images/fig 1.png", b"\x89PNGfig"),
            ("OEBPS/Text/notes.xhtml", &page("<p>Notes</p>")),
        ])
    }

    #[test]
    fn svg_cover_uses_the_picture_inside() {
        let opf = |href: &str| {
            format!(
                r#"<?xml version="1.0"?><package xmlns="http://www.idpf.org/2007/opf" version="3.0"><metadata xmlns:dc="http://purl.org/dc/elements/1.1/"><dc:title>S</dc:title></metadata>
<manifest><item id="cov" href="{href}" media-type="image/svg+xml" properties="cover-image"/><item id="c" href="c.xhtml" media-type="application/xhtml+xml"/></manifest><spine><itemref idref="c"/></spine></package>"#
            )
        };
        let wrap = br#"<svg xmlns="http://www.w3.org/2000/svg" xmlns:xlink="http://www.w3.org/1999/xlink"><image xlink:href="../img/c.jpeg"/></svg>"#;
        let book = parse_epub(&epub(&[
            ("META-INF/container.xml", CONTAINER),
            ("OEBPS/content.opf", opf("svg/cover.svg").as_bytes()),
            ("OEBPS/svg/cover.svg", wrap),
            ("OEBPS/img/c.jpeg", b"jpegbytes"),
            ("OEBPS/c.xhtml", &page("<p>a</p>")),
        ]))
        .unwrap();
        assert_eq!(book.cover, Some((b"jpegbytes".to_vec(), "jpg".into())));
        let drawn = br#"<svg xmlns="http://www.w3.org/2000/svg"><rect width="10" height="10"/></svg>"#;
        let book = parse_epub(&epub(&[
            ("META-INF/container.xml", CONTAINER),
            ("OEBPS/content.opf", opf("cover.svg").as_bytes()),
            ("OEBPS/cover.svg", drawn),
            ("OEBPS/c.xhtml", &page("<p>a</p>")),
        ]))
        .unwrap();
        assert_eq!(book.cover, Some((drawn.to_vec(), "svg".into())));
    }

    #[test]
    fn one_file_with_several_toc_chapters_is_cut_at_each() {
        let opf = br#"<?xml version="1.0" encoding="UTF-8"?>
<package xmlns="http://www.idpf.org/2007/opf" version="3.0" unique-identifier="id">
  <metadata xmlns:dc="http://purl.org/dc/elements/1.1/"><dc:title>Joined</dc:title></metadata>
  <manifest>
    <item id="nav" href="nav.xhtml" media-type="application/xhtml+xml" properties="nav"/>
    <item id="all" href="all.xhtml" media-type="application/xhtml+xml"/>
  </manifest>
  <spine><itemref idref="all"/></spine>
</package>"#;
        let nav = page(
            r#"<nav epub:type="toc"><ol><li><a href="all.xhtml#c1">One</a></li><li><a href="all.xhtml#c2">Two</a></li><li><a href="all.xhtml#c%203">Three</a></li></ol></nav>"#,
        );
        let book = parse_epub(&epub(&[
            ("META-INF/container.xml", CONTAINER),
            ("OEBPS/content.opf", opf),
            ("OEBPS/nav.xhtml", &nav),
            (
                "OEBPS/all.xhtml",
                &page(r#"<p>Preface line.</p><h2 id="c1">One</h2><p>a</p><h2 id='c2'>Two</h2><p>b</p><div id="c 3"><h2>Three</h2><p>c</p></div>"#),
            ),
        ]))
        .unwrap();
        let titles: Vec<_> = book.chapters.iter().map(|c| c.title.as_str()).collect();
        assert_eq!(titles, ["One", "Two", "Three"]);
        assert_eq!(book.chapters[0].blocks.len(), 3, "the text before the first chapter goes with it");
        assert_eq!(book.chapters[2].blocks.len(), 2);
    }

    #[test]
    fn epub3_metadata_cover_toc_and_merging() {
        let book = parse_epub(&sample_epub3()).unwrap();
        assert_eq!(book.title.as_deref(), Some("The Test Novel"));
        assert_eq!(book.author.as_deref(), Some("Ann Writer"));
        assert_eq!(book.language.as_deref(), Some("en"));
        assert_eq!(book.cover, Some((b"\xff\xd8fakejpeg".to_vec(), "jpg".into())));
        assert_eq!(epub_cover(std::io::Cursor::new(sample_epub3())), Some(b"\xff\xd8fakejpeg".to_vec()));
        assert_eq!(epub_cover(std::io::Cursor::new(b"junk")), None);
        let titles: Vec<_> = book.chapters.iter().map(|c| c.title.as_str()).collect();
        assert_eq!(titles, ["One: The Start", "Two"], "cover page skipped, split file merged, linear=no dropped");
        assert_eq!(book.images, [("img/0.png".to_string(), b"\x89PNGfig".to_vec())], "illustration kept, cover not");
        assert_eq!(book.chapters[1].blocks[2], ReaderBlock::Image { path: "img/0.png".into() });
        assert_eq!(
            book.chapters[0].blocks,
            [
                ReaderBlock::Heading { text: "Chapter One".into() },
                ReaderBlock::Paragraph { text: "It began.".into(), original_start: 12, original_end: 21 },
                ReaderBlock::Paragraph { text: "Still chapter one.".into(), original_start: 22, original_end: 40 },
            ]
        );
    }

    #[test]
    fn epub2_ncx_and_meta_cover() {
        let opf = br#"<?xml version="1.0"?><!DOCTYPE package><package xmlns="http://www.idpf.org/2007/opf" version="2.0">
  <metadata xmlns:dc="http://purl.org/dc/elements/1.1/" xmlns:opf="http://www.idpf.org/2007/opf"><dc:title>Old Book</dc:title><meta name="cover" content="img1"/></metadata>
  <manifest><item id="ncx" href="toc.ncx" media-type="application/x-dtbncx+xml"/><item id="img1" href="c.png" media-type="image/png"/>
    <item id="a" href="a.html" media-type="application/xhtml+xml"/><item id="b" href="b.html" media-type="application/xhtml+xml"/></manifest>
  <spine toc="ncx"><itemref idref="a"/><itemref idref="b"/></spine></package>"#;
        let ncx = br#"<?xml version="1.0"?><!DOCTYPE ncx PUBLIC "-//NISO//DTD ncx 2005-1//EN" "http://www.daisy.org/z3986/2005/ncx-2005-1.dtd"><ncx xmlns="http://www.daisy.org/z3986/2005/ncx/" version="2005-1"><navMap>
  <navPoint id="n1"><navLabel><text>Prologue</text></navLabel><content src="a.html"/></navPoint>
  <navPoint id="n2"><navLabel><text>Chapter 1</text></navLabel><content src="b.html#x"/></navPoint></navMap></ncx>"#;
        let bytes = epub(&[
            ("META-INF/container.xml", CONTAINER),
            ("OEBPS/content.opf", opf),
            ("OEBPS/toc.ncx", ncx),
            ("OEBPS/c.png", b"png"),
            ("OEBPS/a.html", &page("<p>Before.</p>")),
            ("OEBPS/b.html", &page("<p>After.</p>")),
        ]);
        let book = parse_epub(&bytes).unwrap();
        assert_eq!(book.title.as_deref(), Some("Old Book"));
        assert_eq!(book.cover, Some((b"png".to_vec(), "png".into())));
        assert_eq!(book.chapters.iter().map(|c| c.title.as_str()).collect::<Vec<_>>(), ["Prologue", "Chapter 1"]);
    }

    fn book(manifest: &str, spine: &str, meta: &str, files: &[(&str, &[u8])]) -> ParsedBook {
        let opf = format!(
            r#"<?xml version="1.0"?><package xmlns="http://www.idpf.org/2007/opf" xmlns:opf="http://www.idpf.org/2007/opf" version="3.0"><metadata xmlns:dc="http://purl.org/dc/elements/1.1/">{meta}</metadata><manifest>{manifest}</manifest><spine>{spine}</spine></package>"#
        );
        let mut all: Vec<(&str, &[u8])> = vec![("OEBPS/content.opf", opf.as_bytes())];
        all.extend(files);
        parse_epub(&epub(&all)).unwrap()
    }

    const PNG: &[u8] = b"\x89PNG\r\n\x1a\nrest";

    /// No container, a bare `&` and `&nbsp;` in the metadata, two authors and a translator, a file with other capitals.
    #[test]
    fn untidy_packages_still_open() {
        let b = book(
            r#"<item id="a" href="Text/A.xhtml" media-type="application/xhtml+xml"/>"#,
            r#"<itemref idref="a"/>"#,
            r##"<dc:title>Salt &nbsp;& Smoke</dc:title><dc:creator id="t">Tia Trans</dc:creator><meta refines="#t" property="role" scheme="marc:relators">trl</meta>
               <dc:creator opf:role="aut">Ann</dc:creator><dc:creator>Bob</dc:creator><dc:creator opf:role="ill">Cy</dc:creator>"##,
            &[("OEBPS/text/a.xhtml", &page("<p>Hi.</p>"))],
        );
        assert_eq!((b.title.as_deref(), b.author.as_deref()), (Some("Salt & Smoke"), Some("Ann, Bob")));
        assert_eq!(b.chapters.len(), 1);
    }

    #[test]
    fn svg_pages_math_and_an_undeclared_cover() {
        let svg = |f: &str| page(&format!(r#"<div><svg xmlns="http://www.w3.org/2000/svg" xmlns:xlink="http://www.w3.org/1999/xlink" viewBox="0 0 9 9"><image width="9" xlink:href="{f}"/></svg></div>"#));
        let x = "application/xhtml+xml";
        let b = book(
            &format!(r#"<item id="a" href="a.xhtml" media-type="{x}"/><item id="b" href="b.xhtml" media-type="{x}"/><item id="c" href="c.xhtml" media-type="{x}"/>"#),
            r#"<itemref idref="a"/><itemref idref="b"/><itemref idref="c"/>"#,
            "",
            &[
                ("OEBPS/a.xhtml", &svg("1.png")),
                ("OEBPS/b.xhtml", &page(r#"<p>Sum <math xmlns="http://www.w3.org/1998/Math/MathML" alttext="x+y"><mi>x</mi></math> or <math><mi>z</mi></math>.</p>"#)),
                ("OEBPS/c.xhtml", &svg("2.png")),
                ("OEBPS/1.png", PNG),
                ("OEBPS/2.png", PNG),
            ],
        );
        assert_eq!(b.cover, Some((PNG.to_vec(), "png".into())));
        assert_eq!(b.images.len(), 1, "the cover isn't a page too");
        let blocks: Vec<_> = b.chapters.iter().flat_map(|c| &c.blocks).collect();
        assert!(matches!(blocks[0], ReaderBlock::Paragraph { text, .. } if text == "Sum x+y or z."), "{blocks:?}");
        assert!(matches!(blocks[1], ReaderBlock::Image { .. }));
    }

    #[test]
    fn books_of_pictures_keep_their_pages() {
        let b = book(
            r#"<item id="c" href="1.png" media-type="image/png" properties="cover-image"/><item id="a" href="a.xhtml" media-type="application/xhtml+xml"/><item id="b" href="2 b.png" media-type="image/png"/>"#,
            r#"<itemref idref="a"/><itemref idref="b"/>"#,
            "<dc:title>Comic</dc:title>",
            &[("OEBPS/a.xhtml", &page(r#"<img src="3.png"/>"#)), ("OEBPS/1.png", PNG), ("OEBPS/2 b.png", PNG), ("OEBPS/3.png", PNG)],
        );
        assert_eq!((b.chapters.len(), b.chapters[0].blocks.len(), b.images.len()), (1, 2, 2));
    }

    #[test]
    fn rejects_non_epub_and_drm() {
        assert_eq!(parse_epub(b"plain text"), Err(EpubError::NotEpub));
        assert_eq!(parse_epub(&epub(&[("a.txt", b"x")])), Err(EpubError::NotEpub));
        let opf = br#"<package xmlns="http://www.idpf.org/2007/opf"><manifest><item id="a" href="a.html" media-type="application/xhtml+xml"/></manifest><spine><itemref idref="a"/></spine></package>"#;
        let enc = br#"<encryption xmlns="urn:oasis:names:tc:opendocument:xmlns:container" xmlns:enc="http://www.w3.org/2001/04/xmlenc#"><enc:EncryptedData><enc:CipherData><enc:CipherReference URI="OEBPS/a.html"/></enc:CipherData></enc:EncryptedData></encryption>"#;
        let drm = epub(&[
            ("META-INF/container.xml", CONTAINER),
            ("META-INF/encryption.xml", enc),
            ("OEBPS/content.opf", opf),
            ("OEBPS/a.html", b"\x00\x01garbage"),
        ]);
        assert_eq!(parse_epub(&drm), Err(EpubError::Drm));
    }

    #[test]
    fn resolve_paths() {
        assert_eq!(resolve("OEBPS/Text/", "../images/a%20b.jpg#x"), "OEBPS/images/a b.jpg");
        assert_eq!(resolve("OEBPS/", "/root.html"), "root.html");
        assert_eq!(resolve("", "./a/./b.html"), "a/b.html");
        assert_eq!(percent_decode("100%"), "100%");
    }
}
