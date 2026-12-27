//! Book files -> chapters of `ReaderBlock`s: TXT, EPUB and PDF (its text, read by PDFium in the app).

mod epub;
mod html;
mod pdf;

pub use epub::{EpubError, ParsedBook, parse_epub};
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
