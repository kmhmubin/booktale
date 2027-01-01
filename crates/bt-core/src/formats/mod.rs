//! Book files -> chapters of `ReaderBlock`s: TXT, EPUB, FB2, Kindle (MOBI, AZW3), and PDF and DjVu (their text, read
//! page by page in the app).

mod epub;
mod fb2;
mod html;
mod mobi;
mod pdf;

pub use epub::{EpubError, ParsedBook, epub_cover, epub_genres, parse_epub, read_epub};
pub use fb2::{is_fb2, read_fb2, zipped_fb2};
pub use mobi::{is_mobi, read_mobi};
pub use html::html_paragraphs;
pub use pdf::{PdfLine, PdfMark, PdfPage, PdfPart, PdfText, page_starts, parse_pdf, pdf_lines, pdf_parts};

#[cfg(test)]
pub(crate) use epub::tests as epub_tests;

use std::sync::LazyLock;

use regex::Regex;

use crate::model::ReaderBlock;
use crate::text::{chunk_ranges, decode_as, paragraphs};

/// Starts a paragraph that is an image, not text: the rest is its address (U+FFFC, Unicode's object replacement
/// character). Lets images ride the `(is_heading, text)` paragraphs of every format and source.
pub const IMAGE: char = '\u{FFFC}';

/// Max characters per `Paragraph` block; longer paragraphs stall Flutter layout (spec §9.2).
pub const MAX_BLOCK_CHARS: usize = 800;
/// Files without chapter headings are cut into parts of about this many characters.
const PART_CHARS: usize = 20_000;

/// Takes each picture as it is read (its name in the book's content folder, its bytes), so a book's pictures are
/// never all in memory at once.
pub type Keep<'a> = dyn FnMut(String, Vec<u8>) + 'a;

/// Why an FB2 or Kindle file can't be read.
#[derive(Debug, Clone, PartialEq)]
pub enum BadBook {
    NotBook,
    /// Kindle DRM.
    Locked,
    /// Amazon's newest format, only for its own apps.
    Kfx,
    Damaged(&'static str),
}

impl std::fmt::Display for BadBook {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        match self {
            BadBook::NotBook => f.write_str("this isn't a book file Booktale can read"),
            BadBook::Locked => f.write_str("this Kindle book is DRM-protected and can't be opened"),
            BadBook::Kfx => f.write_str("this is a Kindle KFX file, which only Amazon's apps can open"),
            BadBook::Damaged(why) => write!(f, "damaged book file: {why}"),
        }
    }
}

/// Chapters read side by side at a time; between batches their pictures are handed on.
const BATCH: usize = 64;

/// `f` of each item, in order, over all cores: reading HTML is most of the work of adding a long book.
fn side_by_side<T: Sync, R: Send>(items: &[T], f: impl Fn(&T) -> R + Sync) -> Vec<R> {
    let next = std::sync::atomic::AtomicUsize::new(0);
    let work = || {
        let mut done = Vec::new();
        while let Some((i, item)) = Some(next.fetch_add(1, std::sync::atomic::Ordering::Relaxed)).and_then(|i| Some((i, items.get(i)?))) {
            done.push((i, f(item)));
        }
        done
    };
    let threads = std::thread::available_parallelism().map_or(4, |n| n.get()).min(8).min(items.len());
    let mut all: Vec<(usize, R)> = std::thread::scope(|s| {
        let others: Vec<_> = (1..threads).map(|_| s.spawn(work)).collect();
        let mut all = work();
        others.into_iter().for_each(|t| all.extend(t.join().unwrap_or_else(|e| std::panic::resume_unwind(e))));
        all
    });
    all.sort_by_key(|(i, _)| *i);
    all.into_iter().map(|(_, r)| r).collect()
}

/// A picture's extension by its bytes; `None` when it isn't one.
fn picture_ext(bytes: &[u8]) -> Option<&'static str> {
    image::guess_format(bytes).ok()?.extensions_str().first().copied()
}

/// Whitespace collapsed, invisible marks gone.
fn tidy(s: &str) -> String {
    s.replace(['\u{FEFF}', '\u{200B}', '\u{2060}', '\u{AD}'], "").split_whitespace().collect::<Vec<_>>().join(" ")
}

/// Chapters from titled and untitled groups of paragraphs. Without any title, a book in several pieces gets "Section
/// 1"…, and one in a single piece is cut at its headings, else by length.
fn split_untitled(mut groups: Vec<(Option<String>, Vec<(bool, String)>)>) -> Vec<ParsedChapter> {
    // Pictures before the first words are the cover and title page; a book of pictures alone keeps them all.
    let words = |(_, ps): &(Option<String>, Vec<(bool, String)>)| ps.iter().any(|(_, p)| !p.starts_with(IMAGE));
    let first = groups.iter().position(words).unwrap_or(0);
    groups.drain(..first);
    let titled = groups.iter().any(|(t, _)| t.is_some());
    let groups = match <[_; 1]>::try_from(groups) {
        Ok([(None, paras)]) => return cut(paras),
        Ok(one) => one.into(),
        Err(many) => many,
    };
    groups
        .into_iter()
        .enumerate()
        .map(|(i, (title, paras))| {
            let head = || paras.iter().find(|(h, _)| *h).map(|(_, t)| t.clone());
            let title = title.or_else(head).unwrap_or_else(|| if titled && i == 0 { "Start".into() } else { format!("Section {}", i + 1) });
            chapter(title, paras)
        })
        .collect()
}

fn cut(paras: Vec<(bool, String)>) -> Vec<ParsedChapter> {
    let starts = |(h, p): &(bool, String)| *h || is_heading_by(p, &HEADING);
    let heads = paras.iter().filter(|p| starts(p)).count();
    let mut groups: Vec<(Option<String>, Vec<(bool, String)>)> = Vec::new();
    let mut size = 0;
    for p in paras {
        let new = if heads > 1 { starts(&p) && groups.last().is_none_or(|(_, ps)| ps.iter().any(|q| !starts(q))) } else { size >= PART_CHARS };
        if new || groups.is_empty() {
            groups.push(((heads > 1 && starts(&p)).then(|| p.1.clone()), Vec::new()));
            size = 0;
        }
        size += p.1.chars().count();
        groups.last_mut().unwrap().1.push(p);
    }
    let n = groups.len();
    groups
        .into_iter()
        .enumerate()
        .map(|(i, (title, ps))| {
            let title = title.unwrap_or_else(|| if heads > 1 { "Start".into() } else if n == 1 { "Whole Book".into() } else { format!("Part {}", i + 1) });
            chapter(title, ps)
        })
        .collect()
}

#[derive(Debug, Clone, PartialEq)]
pub struct ParsedChapter {
    pub title: String,
    pub blocks: Vec<ReaderBlock>,
    pub word_count: u32,
}

/// Lines that start a chapter: "Chapter 12", "CHAPTER XII", "Ch. 5: Title", "Chapter One",
/// "Prologue", "第12章", "অধ্যায় ১২", "প্রথম পরিচ্ছেদ", "২".
static HEADING: LazyLock<Regex> = LazyLock::new(|| {
    Regex::new(concat!(
        r"(?i)^(?:",
        r"(?:chapter|chap\.?|ch\.?|episode|ep\.?|part|book|volume|vol\.?)\s*\d+\b",
        r"|(?:chapter|part|book|volume)\s+(?:(?-i:[IVXLCDM]+)|one|two|three|four|five|six|seven|eight|nine|ten|eleven|twelve|thirteen|fourteen|fifteen|sixteen|seventeen|eighteen|nineteen|twenty|thirty|forty|fifty|sixty|seventy|eighty|ninety|hundred)\b",
        r"|(?:prologue|epilogue|interlude|afterword|foreword|side story)\b",
        r"|第\s*[0-9零〇一二三四五六七八九十百千两]+\s*[章回节話话]",
        r"|(?:অধ্যায়|পর্ব|পরিচ্ছেদ)\s*[০-৯0-9]+",
        r"|\S+\s+(?:অধ্যায়|পর্ব|পরিচ্ছেদ)$",
        // A line that is only a number ("২", "12."): Tagore-era Bengali and many web novels.
        // Page numbers in PDF-to-TXT dumps match too; Find Chapters (Figma 1.52) can split another way.
        r"|[০-৯0-9]{1,4}\.?$",
        r")"
    ))
    .unwrap()
});

/// A TXT paragraph that is only a picture: `![alt](url)`, `<img src="url">`, `[img]url[/img]` or a bare image link.
static TXT_IMAGE: LazyLock<Regex> = LazyLock::new(|| {
    Regex::new(concat!(
        r#"(?i)^(?:!\[[^\]]*\]\(\s*<?([^)\s>]+)>?(?:\s+"[^"]*")?\s*\)"#,
        r#"|<img\b[^>]*?\bsrc\s*=\s*["']([^"']+)["'][^>]*>"#,
        r"|\[img\]\s*(\S+?)\s*\[/img\]",
        r"|(https?://\S+?\.(?:png|jpe?g|gif|webp)(?:\?\S*)?)",
        r")$"
    ))
    .unwrap()
});

/// TXT paragraphs, with picture lines turned into image paragraphs ([IMAGE] + address). The address is fetched at
/// import ([crate::storage]); one that can't be is left out.
fn txt_paragraphs(text: &str) -> Vec<String> {
    paragraphs(text)
        .into_iter()
        .map(|p| match TXT_IMAGE.captures(p.trim()).and_then(|c| (1..=4).find_map(|i| c.get(i))) {
            Some(url) => format!("{IMAGE}{}", url.as_str()),
            None => p,
        })
        .collect()
}

#[cfg(test)]
fn is_heading(p: &str) -> bool {
    is_heading_by(p, &HEADING)
}

fn is_heading_by(p: &str, re: &Regex) -> bool {
    p.chars().count() <= 80 && re.is_match(p)
}

/// Your own heading pattern (Find Chapters › Your Own Pattern): a regex matched at the start of a short line,
/// case ignored ("Kapitel \\d+", "Episode"); text that isn't a valid regex is matched as written.
pub fn heading_pattern(pattern: &str) -> Regex {
    Regex::new(&format!("(?i)^(?:{pattern})"))
        .unwrap_or_else(|_| Regex::new(&format!("(?i)^{}", regex::escape(pattern))).expect("escaped"))
}

/// How a TXT file is cut into chapters (Figma 1.52 Split chapters by).
#[derive(Debug, Clone)]
pub enum TxtSplit {
    /// "Chapter 1", "第12章"…; parts of about 20,000 characters when there are none.
    Headings,
    /// Two or more blank lines in a row end a chapter.
    BlankLines,
    /// Every N lines.
    Lines(u32),
    /// One long chapter.
    Whole,
    /// Lines matching your own pattern ([heading_pattern]) start chapters.
    Pattern(Regex),
}

/// A TXT file cut one way: its chapters, the encoding used, and the first heading's match ("Chapter 1").
pub struct ParsedTxt {
    pub chapters: Vec<ParsedChapter>,
    pub encoding: &'static str,
    pub heading: Option<String>,
}

/// Parse a TXT file into chapters. Never returns an empty list for non-empty text.
pub fn parse_txt(bytes: &[u8]) -> Vec<ParsedChapter> {
    parse_txt_with(bytes, TxtSplit::Headings, None).chapters
}

/// [parse_txt] with the Find Chapters choices: how to split, and an encoding label (None = detect).
pub fn parse_txt_with(bytes: &[u8], split: TxtSplit, encoding: Option<&str>) -> ParsedTxt {
    let (text, enc) = decode_as(bytes, encoding);
    let encoding = enc.name();
    let parts = |chunks: Vec<String>, titled: bool| -> Vec<ParsedChapter> {
        chunks
            .iter()
            .map(|c| txt_paragraphs(c))
            .filter(|p| !p.is_empty())
            .enumerate()
            .map(|(i, mut paras)| {
                // A short first line names the chapter (blank-line breaks); else "Part n".
                if titled && paras[0].chars().count() <= 80 && !paras[0].starts_with(IMAGE) {
                    let t = paras.remove(0);
                    chapter(t.clone(), std::iter::once((true, t)).chain(paras.into_iter().map(|p| (false, p))))
                } else {
                    chapter(format!("Part {}", i + 1), paras.into_iter().map(|p| (false, p)))
                }
            })
            .collect()
    };
    let chapters = match split {
        TxtSplit::Headings => {
            return ParsedTxt { heading: first_heading(&text, &HEADING), chapters: by_headings(&text, &HEADING), encoding };
        }
        TxtSplit::Pattern(re) => {
            return ParsedTxt { heading: first_heading(&text, &re), chapters: by_headings(&text, &re), encoding };
        }
        TxtSplit::BlankLines => {
            let mut chunks = vec![String::new()];
            let mut blanks = 0;
            for line in text.lines() {
                if line.trim().is_empty() {
                    blanks += 1;
                } else {
                    if blanks >= 2 && !chunks.last().unwrap().trim().is_empty() {
                        chunks.push(String::new());
                    }
                    blanks = 0;
                }
                let c = chunks.last_mut().unwrap();
                c.push_str(line);
                c.push('\n');
            }
            parts(chunks, true)
        }
        TxtSplit::Lines(n) => {
            let lines: Vec<&str> = text.lines().collect();
            parts(lines.chunks(n.max(1) as usize).map(|c| c.join("\n")).collect(), false)
        }
        TxtSplit::Whole => parts(vec![text], false),
    };
    ParsedTxt { chapters, encoding, heading: None }
}

/// The first heading's matched words ("Chapter 1" of "Chapter 1: The Road"), for "by their “Chapter 1” headings".
fn first_heading(text: &str, re: &Regex) -> Option<String> {
    paragraphs(text).into_iter().find(|p| is_heading_by(p, re)).and_then(|p| re.find(&p).map(|m| m.as_str().trim().to_owned()))
}

fn by_headings(text: &str, re: &Regex) -> Vec<ParsedChapter> {
    let paras = txt_paragraphs(text);
    // (title, body paragraphs); a heading with no body before the next heading is a
    // table-of-contents line and is dropped.
    let mut groups: Vec<(Option<String>, Vec<String>)> = Vec::new();
    for p in paras {
        if is_heading_by(&p, re) {
            if groups.last().is_some_and(|(t, body)| t.is_some() && body.is_empty()) {
                groups.pop();
            }
            groups.push((Some(p), Vec::new()));
        } else if let Some((_, body)) = groups.last_mut() {
            body.push(p);
        } else {
            groups.push((None, vec![p]));
        }
    }
    if groups.last().is_some_and(|(_, body)| body.is_empty()) {
        groups.pop();
    }
    let has_headings = groups.iter().any(|(t, _)| t.is_some());
    if !has_headings {
        groups = split_parts(groups.into_iter().flat_map(|(_, b)| b).collect());
    }
    groups
        .into_iter()
        .enumerate()
        .map(|(i, (title, body))| match title {
            Some(t) => chapter(t.clone(), std::iter::once((true, t)).chain(body.into_iter().map(|p| (false, p)))),
            None if has_headings => chapter("Start".into(), body.into_iter().map(|p| (false, p))),
            None => chapter(format!("Part {}", i + 1), body.into_iter().map(|p| (false, p))),
        })
        .collect()
}

fn split_parts(paras: Vec<String>) -> Vec<(Option<String>, Vec<String>)> {
    let mut parts: Vec<(Option<String>, Vec<String>)> = Vec::new();
    let mut size = PART_CHARS; // forces a new part on the first paragraph
    for p in paras {
        if size >= PART_CHARS {
            parts.push((None, Vec::new()));
            size = 0;
        }
        size += p.chars().count();
        parts.last_mut().unwrap().1.push(p);
    }
    parts
}

/// Build a chapter from `(is_heading, text)` paragraphs: long paragraphs are chunked and every
/// block gets its offsets in the canonical text (paragraphs joined by `\n`).
pub(crate) fn chapter(title: String, paras: impl IntoIterator<Item = (bool, String)>) -> ParsedChapter {
    let mut blocks = Vec::new();
    let mut cursor = 0u32;
    let mut words = 0;
    for (heading, p) in paras {
        if let Some(path) = p.strip_prefix(IMAGE) {
            blocks.push(ReaderBlock::Image { path: path.to_owned() });
            continue;
        }
        let len = p.chars().count() as u32;
        if heading {
            blocks.push(ReaderBlock::Heading { text: p });
            cursor += len + 1;
            continue;
        }
        words += p.split_whitespace().count() as u32;
        for r in chunk_ranges(&p, MAX_BLOCK_CHARS) {
            let start = cursor + p[..r.start].chars().count() as u32;
            let text = &p[r];
            blocks.push(ReaderBlock::Paragraph {
                text: text.to_owned(),
                original_start: start,
                original_end: start + text.chars().count() as u32,
            });
        }
        cursor += len + 1;
    }
    ParsedChapter { title, blocks, word_count: words }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn titles(ch: &[ParsedChapter]) -> Vec<&str> {
        ch.iter().map(|c| c.title.as_str()).collect()
    }

    #[test]
    fn splits_at_headings_and_drops_toc_lines() {
        let txt = "My Novel\n\nContents\n\nChapter 1\nChapter 2\nChapter 3\n\nChapter 1\n\nOnce upon a time.\n\nChapter 2: The Road\n\nThey walked.\n\nCHAPTER 3\n\nThe end.";
        let ch = parse_txt(txt.as_bytes());
        assert_eq!(titles(&ch), ["Start", "Chapter 1", "Chapter 2: The Road", "CHAPTER 3"]);
        assert_eq!(ch[1].blocks[0], ReaderBlock::Heading { text: "Chapter 1".into() });
        assert_eq!(ch[2].word_count, 2);
    }

    #[test]
    fn recognises_heading_styles() {
        for h in ["Chapter XII", "Ch. 5 - Dawn", "chapter one", "Prologue", "第12章 回家", "অধ্যায় ১২", "প্রথম পরিচ্ছেদ", "Episode 300", "২", "12."] {
            assert!(is_heading(h), "{h}");
        }
        for p in ["Chapter after chapter, he read on.", "Part of me wanted to stay.", "The book was old.", "Chapter did end.", "Chi nodded.", "1999 was a good year."] {
            assert!(!is_heading(p), "{p}");
        }
    }

    #[test]
    fn no_headings_makes_parts() {
        let txt = "Some words here. ".repeat(100).trim().to_owned() + "\n\n";
        let txt = txt.repeat(30); // ~51k chars, 30 paragraphs
        let ch = parse_txt(txt.as_bytes());
        assert_eq!(titles(&ch), ["Part 1", "Part 2", "Part 3"]);
        assert!(parse_txt(b"").is_empty());
        assert_eq!(titles(&parse_txt(b"Just a note.")), ["Part 1"]);
    }

    #[test]
    fn find_chapters_choices() {
        let txt = "Chapter 1: The Road\n\nThey walked.\n\n\nInterlude Two\n\nRain.\n\nMore rain.\n";
        let p = parse_txt_with(txt.as_bytes(), TxtSplit::Headings, None);
        assert_eq!((p.encoding, p.heading.as_deref()), ("UTF-8", Some("Chapter 1")));
        assert_eq!(titles(&parse_txt_with(txt.as_bytes(), TxtSplit::BlankLines, None).chapters), ["Chapter 1: The Road", "Interlude Two"]);
        assert_eq!(parse_txt_with(txt.as_bytes(), TxtSplit::Lines(4), None).chapters.len(), 3);
        assert_eq!(titles(&parse_txt_with(txt.as_bytes(), TxtSplit::Whole, None).chapters), ["Part 1"]);
        let own = "Kapitel Eins\n\nA.\n\nKapitel Zwei\n\nB.\n";
        let p = parse_txt_with(own.as_bytes(), TxtSplit::Pattern(heading_pattern("kapitel")), None);
        assert_eq!((titles(&p.chapters), p.heading.as_deref()), (vec!["Kapitel Eins", "Kapitel Zwei"], Some("Kapitel")));
        let p = parse_txt_with(own.as_bytes(), TxtSplit::Pattern(heading_pattern("kapitel (")), None);
        assert_eq!(p.chapters.len(), 1, "a broken regex is matched as text, so nothing matches here");
        // A forced encoding wins over detection.
        let gbk = b"\xb5\xda1\xd5\xc2\n\n\xc4\xe3\xba\xc3";
        let p = parse_txt_with(gbk, TxtSplit::Headings, Some("gbk"));
        assert_eq!((p.encoding, p.chapters[0].title.as_str()), ("GBK", "第1章"));
    }

    #[test]
    fn offsets_index_the_canonical_text() {
        let long = "One sentence here. ".repeat(100);
        let txt = format!("Chapter 1\n\nShort.\n\n{long}");
        let ch = &parse_txt(txt.as_bytes())[0];
        let canonical = ["Chapter 1", "Short.", long.trim()].join("\n");
        let chars: Vec<char> = canonical.chars().collect();
        let paras: Vec<_> = ch.blocks.iter().skip(1).collect();
        assert!(paras.len() > 2, "long paragraph was chunked");
        for b in paras {
            let ReaderBlock::Paragraph { text, original_start, original_end } = b else { panic!() };
            assert!(text.chars().count() <= MAX_BLOCK_CHARS);
            let slice: String = chars[*original_start as usize..*original_end as usize].iter().collect();
            assert_eq!(&slice, text);
        }
    }
}
