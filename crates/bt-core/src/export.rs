//! Export as EPUB (Figma 2.48, 2.49): chapters on the device become one EPUB 3 file any reader opens.

use std::collections::HashMap;
use std::fmt::Write as _;
use std::io::{Cursor, Write};
use std::path::Path;

use zip::ZipWriter;
use zip::write::SimpleFileOptions;

use crate::model::ReaderBlock;
use crate::storage::{Error, Result, Store};

fn esc(s: &str) -> String {
    s.replace('&', "&amp;").replace('<', "&lt;").replace('>', "&gt;").replace('"', "&quot;")
}

/// Marks in one block: `(start, end, note)`.
type Marks = Vec<(u32, u32, String)>;

fn zip_err(e: zip::result::ZipError) -> Error {
    Error::Io(std::io::Error::other(e))
}

fn mime(ext: &str) -> &'static str {
    match ext {
        "png" => "image/png",
        "gif" => "image/gif",
        "webp" => "image/webp",
        "svg" => "image/svg+xml",
        _ => "image/jpeg",
    }
}

/// `text` with marks `[(start, end, note)]` (char offsets) wrapped in `<mark>`, notes after the paragraph.
fn marked(text: &str, marks: &[(u32, u32, String)]) -> String {
    let chars: Vec<char> = text.chars().collect();
    let mut out = String::new();
    let mut at = 0usize;
    let mut notes = String::new();
    for (s, e, note) in marks {
        let (s, e) = ((*s as usize).clamp(at, chars.len()), (*e as usize).min(chars.len()));
        if s >= e {
            continue;
        }
        out += &esc(&chars[at..s].iter().collect::<String>());
        out += "<mark>";
        out += &esc(&chars[s..e].iter().collect::<String>());
        out += "</mark>";
        at = e;
        if !note.trim().is_empty() {
            let _ = write!(notes, "<aside class=\"note\">{}</aside>", esc(note.trim()));
        }
    }
    out += &esc(&chars[at.min(chars.len())..].iter().collect::<String>());
    format!("<p>{out}</p>{notes}")
}

impl Store {
    /// Write `chapter_ids` of `book_id` that are on the device to `out` as EPUB 3; returns how many went in.
    /// Chapters not downloaded are skipped. `notes` keeps highlights (`<mark>`) and notes (after the paragraph).
    pub fn export_epub(&self, book_id: i64, chapter_ids: &[i64], cover: bool, notes: bool, out: &Path) -> Result<u32> {
        let book = self.book(book_id)?.ok_or(Error::NotFound)?;
        let wanted: std::collections::HashSet<i64> = chapter_ids.iter().copied().collect();
        let chapters: Vec<_> = self.chapters(book_id)?.into_iter().filter(|c| c.downloaded && wanted.contains(&c.id)).collect();
        if chapters.is_empty() {
            return Err(Error::Empty);
        }
        // (chapter_id, block) → marks in that block
        let mut by_block: HashMap<(i64, u32), Marks> = HashMap::new();
        if notes {
            for m in self.marks(book_id)? {
                by_block.entry((m.chapter_id, m.paragraph_index)).or_default().push((m.start_offset, m.end_offset, m.note));
            }
        }

        let mut zip = ZipWriter::new(Cursor::new(Vec::new()));
        let stored = SimpleFileOptions::default().compression_method(zip::CompressionMethod::Stored);
        let deflate = SimpleFileOptions::default();
        // The mimetype must come first, uncompressed (OCF spec).
        zip.start_file("mimetype", stored).map_err(zip_err)?;
        zip.write_all(b"application/epub+zip")?;
        zip.start_file("META-INF/container.xml", deflate).map_err(zip_err)?;
        zip.write_all(
            br#"<?xml version="1.0" encoding="UTF-8"?>
<container version="1.0" xmlns="urn:oasis:names:tc:opendocument:xmlns:container">
<rootfiles><rootfile full-path="OEBPS/content.opf" media-type="application/oebps-package+xml"/></rootfiles>
</container>"#,
        )?;

        let mut manifest = String::new();
        let mut spine = String::new();
        let mut nav = String::new();
        let mut images: HashMap<String, String> = HashMap::new(); // absolute path → name in the book

        let cover_file = book.cover_rel_path.as_deref().filter(|_| cover).map(|rel| self.path(rel)).filter(|p| p.is_file());
        if let Some(p) = &cover_file {
            let ext = p.extension().and_then(|e| e.to_str()).unwrap_or("jpg").to_lowercase();
            zip.start_file(format!("OEBPS/cover.{ext}"), deflate).map_err(zip_err)?;
            zip.write_all(&std::fs::read(p)?)?;
            let _ = writeln!(manifest, r#"<item id="cover-img" href="cover.{ext}" media-type="{}" properties="cover-image"/>"#, mime(&ext));
            zip.start_file("OEBPS/cover.xhtml", deflate).map_err(zip_err)?;
            zip.write_all(page("Cover", &format!(r#"<div class="cover"><img src="cover.{ext}" alt="Cover"/></div>"#)).as_bytes())?;
            manifest += "<item id=\"cover\" href=\"cover.xhtml\" media-type=\"application/xhtml+xml\"/>\n";
            spine += "<itemref idref=\"cover\"/>\n";
        }

        for (n, c) in chapters.iter().enumerate() {
            let mut body = format!("<h2>{}</h2>\n", esc(&c.title));
            let blocks = self.chapter_blocks(c.id)?;
            // Long paragraphs are stored in chunks; a chunk that starts where the last ended continues it.
            let mut para: Option<(String, u32)> = None; // (html so far, end offset)
            let flush = |body: &mut String, para: &mut Option<(String, u32)>| {
                if let Some((p, _)) = para.take() {
                    *body += &p;
                    body.push('\n');
                }
            };
            for (i, b) in blocks.iter().enumerate() {
                match b {
                    ReaderBlock::Heading { text } => {
                        flush(&mut body, &mut para);
                        // The chapter title is already the page heading.
                        if i > 0 || text.trim() != c.title.trim() {
                            let _ = writeln!(body, "<h3>{}</h3>", esc(text));
                        }
                    }
                    ReaderBlock::Paragraph { text, original_start, original_end } => {
                        let html = match by_block.get(&(c.id, i as u32)) {
                            Some(m) => marked(text, m),
                            None => format!("<p>{}</p>", esc(text)),
                        };
                        match &mut para {
                            Some((p, end)) if *end == *original_start && !p.contains("<aside") => {
                                // ponytail: joins as `</p><p>` → one paragraph only when neither chunk has a note.
                                p.truncate(p.len() - "</p>".len());
                                p.push_str(html.strip_prefix("<p>").unwrap_or(&html));
                                *end = *original_end;
                            }
                            _ => {
                                flush(&mut body, &mut para);
                                para = Some((html, *original_end));
                            }
                        }
                    }
                    ReaderBlock::Image { path } => {
                        flush(&mut body, &mut para);
                        let next = images.len();
                        let name = images
                            .entry(path.clone())
                            .or_insert_with(|| {
                                let ext = Path::new(path).extension().and_then(|e| e.to_str()).unwrap_or("jpg").to_lowercase();
                                format!("img/{next}.{ext}")
                            })
                            .clone();
                        let _ = writeln!(body, r#"<div class="img"><img src="{name}" alt=""/></div>"#);
                    }
                }
            }
            flush(&mut body, &mut para);
            let file = format!("ch{:04}.xhtml", n + 1);
            zip.start_file(format!("OEBPS/{file}"), deflate).map_err(zip_err)?;
            zip.write_all(page(&c.title, &body).as_bytes())?;
            let _ = writeln!(manifest, r#"<item id="c{n}" href="{file}" media-type="application/xhtml+xml"/>"#);
            let _ = writeln!(spine, r#"<itemref idref="c{n}"/>"#);
            let _ = writeln!(nav, r#"<li><a href="{file}">{}</a></li>"#, esc(&c.title));
        }

        let mut imgs: Vec<_> = images.into_iter().collect();
        imgs.sort_by(|a, b| a.1.cmp(&b.1));
        for (i, (src, name)) in imgs.iter().enumerate() {
            let Ok(bytes) = std::fs::read(src) else { continue };
            zip.start_file(format!("OEBPS/{name}"), deflate).map_err(zip_err)?;
            zip.write_all(&bytes)?;
            let ext = name.rsplit('.').next().unwrap_or("jpg");
            let _ = writeln!(manifest, r#"<item id="i{i}" href="{name}" media-type="{}"/>"#, mime(ext));
        }

        zip.start_file("OEBPS/nav.xhtml", deflate).map_err(zip_err)?;
        zip.write_all(
            format!(
                r#"<?xml version="1.0" encoding="UTF-8"?>
<html xmlns="http://www.w3.org/1999/xhtml" xmlns:epub="http://www.idpf.org/2007/ops"><head><title>Contents</title></head>
<body><nav epub:type="toc"><h1>Contents</h1><ol>
{nav}</ol></nav></body></html>"#
            )
            .as_bytes(),
        )?;
        zip.start_file("OEBPS/style.css", deflate).map_err(zip_err)?;
        zip.write_all(b"p{text-indent:1.2em;margin:0 0 .5em}mark{background:#f3e2a9}aside.note{font-size:.9em;margin:0 0 .8em 1.2em;font-style:italic}.cover,.img{text-align:center}.cover img{max-width:100%;max-height:100%}.img img{max-width:100%}")?;

        let id = format!("booktale:{}", book.book_key);
        let author = book.author.as_deref().map(|a| format!("<dc:creator>{}</dc:creator>", esc(a))).unwrap_or_default();
        let modified = {
            let (y, mo, d) = crate::stats::civil(crate::storage::now() / 86_400);
            format!("{y:04}-{mo:02}-{d:02}T00:00:00Z")
        };
        zip.start_file("OEBPS/content.opf", deflate).map_err(zip_err)?;
        zip.write_all(
            format!(
                r#"<?xml version="1.0" encoding="UTF-8"?>
<package xmlns="http://www.idpf.org/2007/opf" version="3.0" unique-identifier="id">
<metadata xmlns:dc="http://purl.org/dc/elements/1.1/">
<dc:identifier id="id">{}</dc:identifier><dc:title>{}</dc:title>{author}<dc:language>en</dc:language>
<meta property="dcterms:modified">{modified}</meta>{}
</metadata>
<manifest>
<item id="nav" href="nav.xhtml" media-type="application/xhtml+xml" properties="nav"/>
<item id="css" href="style.css" media-type="text/css"/>
{manifest}</manifest>
<spine>
{spine}</spine>
</package>"#,
                esc(&id),
                esc(&book.title),
                if cover_file.is_some() { r#"<meta name="cover" content="cover-img"/>"# } else { "" },
            )
            .as_bytes(),
        )?;
        let bytes = zip.finish().map_err(zip_err)?.into_inner();
        std::fs::write(out, bytes)?;
        Ok(chapters.len() as u32)
    }
}

fn page(title: &str, body: &str) -> String {
    format!(
        r#"<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE html>
<html xmlns="http://www.w3.org/1999/xhtml"><head><title>{}</title><link rel="stylesheet" href="style.css"/></head>
<body>
{body}</body></html>"#,
        esc(title)
    )
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::formats::parse_epub;

    #[test]
    fn exported_epub_reads_back() {
        let dir = tempfile::tempdir().unwrap();
        let mut store = Store::open(dir.path()).unwrap();
        let id = store.import_bytes("Walk.txt", b"Chapter 1\n\nA & B.\n\nChapter 2\n\nSecond.\n\nChapter 3\n\nThird.").unwrap();
        let ch = store.chapters(id).unwrap();
        let at = store.chapter_blocks(ch[1].id).unwrap().iter().position(|b| matches!(b, ReaderBlock::Paragraph { .. })).unwrap();
        store.add_mark(id, ch[1].id, at as u32, 0, 6, 0, "my note", "Second", "").unwrap();
        let out = dir.path().join("w.epub");
        let n = store.export_epub(id, &[ch[0].id, ch[1].id], true, true, &out).unwrap();
        assert_eq!(n, 2, "chapter 3 not asked for");
        let bytes = std::fs::read(&out).unwrap();
        assert_eq!(&bytes[30..58], b"mimetypeapplication/epub+zip", "mimetype first, stored");
        let back = parse_epub(&bytes).unwrap();
        assert_eq!(back.title.as_deref(), Some("Walk"));
        let titles: Vec<_> = back.chapters.iter().map(|c| c.title.as_str()).collect();
        assert_eq!(titles, ["Chapter 1", "Chapter 2"]);
        let text = |c: &crate::formats::ParsedChapter| {
            c.blocks.iter().filter_map(|b| if let ReaderBlock::Paragraph { text, .. } = b { Some(text.clone()) } else { None }).collect::<Vec<_>>()
        };
        assert!(text(&back.chapters[0]).contains(&"A & B.".to_owned()));
        assert!(text(&back.chapters[1]).iter().any(|t| t.contains("my note")), "note kept");
        assert_eq!(store.export_epub(id, &[], true, true, &out).unwrap_err().to_string(), Error::Empty.to_string());
    }

    #[test]
    fn marks_wrap_text() {
        assert_eq!(marked("a<b c", &[(2, 3, "n".into())]), "<p>a&lt;<mark>b</mark> c</p><aside class=\"note\">n</aside>");
    }
}
