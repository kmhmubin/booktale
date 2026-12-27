//! PDF text -> chapters. PDFium (in Dart, `ui/lib/features/reader/pdf_import.dart`) hands over each page's lines with
//! their boxes; a PDF has no paragraphs, so they are rebuilt here from the geometry: page numbers and running headers
//! go, wrapped lines are joined, chapters come from the PDF's contents list or from "Chapter 1"-style lines.

use std::collections::{HashMap, HashSet};

use super::{HEADING, MAX_BLOCK_CHARS, ParsedChapter, chapter, is_heading_by};
use crate::text::chunk_ranges;

/// One printed line. PDF points, y grows upwards (`top > bottom`).
#[derive(Debug, Clone, PartialEq)]
pub struct PdfLine {
    pub text: String,
    pub left: f32,
    pub right: f32,
    pub top: f32,
    pub bottom: f32,
    /// Letter size: about the font size.
    pub em: f32,
}

#[derive(Debug, Clone, Default, PartialEq)]
pub struct PdfPage {
    pub width: f32,
    pub height: f32,
    pub lines: Vec<PdfLine>,
}

/// An entry of the PDF's contents list. `page` counts from 0; `top` is where on the page it points, when it says.
#[derive(Debug, Clone, PartialEq)]
pub struct PdfMark {
    pub title: String,
    pub page: u32,
    pub top: Option<f32>,
    /// 0 for the outermost entries.
    pub depth: u32,
}

/// A chapter before its text is read: title and first page.
#[derive(Debug, Clone, PartialEq)]
pub struct PdfPart {
    pub title: String,
    pub page: u32,
    pub top: Option<f32>,
}

#[derive(Debug, Clone, PartialEq)]
pub struct PdfText {
    pub chapters: Vec<ParsedChapter>,
    /// First page of each chapter.
    pub chapter_pages: Vec<u32>,
    /// Where each page starts: (chapter, block).
    pub starts: Vec<(u32, u32)>,
}

/// Pages per chapter when the PDF says nothing about chapters.
const RANGE: u32 = 20;
/// A contents level whose entries are longer than this on average is opened one level further ("Part One" → chapters).
const LONG: usize = 40;

fn clean(s: &str) -> String {
    let s: String = s.chars().map(|c| if c.is_control() { ' ' } else { c }).collect();
    s.split_whitespace().collect::<Vec<_>>().join(" ")
}

/// Chapters from the contents list, else ranges of [RANGE] pages. The first always starts on page 0.
pub fn pdf_parts(marks: &[PdfMark], pages: u32) -> Vec<PdfPart> {
    let marks: Vec<PdfMark> =
        marks.iter().filter(|m| m.page < pages).map(|m| PdfMark { title: clean(&m.title), ..m.clone() }).filter(|m| !m.title.is_empty()).collect();
    let deepest = marks.iter().map(|m| m.depth).max().unwrap_or(0);
    let upto = |d: u32| marks.iter().filter(move |m| m.depth <= d);
    let mut depth = 0;
    while depth < deepest {
        let (now, next) = (upto(depth).count(), upto(depth + 1).count());
        // One lone root is the book's own title. Never split into scraps of a page or two.
        if now > 1 && (pages as usize / now <= LONG || pages as usize / next < 4) {
            break;
        }
        depth += 1;
    }
    let mut parts: Vec<PdfPart> = upto(depth).map(|m| PdfPart { title: m.title.clone(), page: m.page, top: m.top }).collect();
    parts.sort_by(|a, b| a.page.cmp(&b.page).then(b.top.unwrap_or(f32::MAX).total_cmp(&a.top.unwrap_or(f32::MAX))));
    parts.dedup_by(|b, a| a.page == b.page && a.title == b.title);
    if parts.is_empty() {
        return (0..pages.max(1).div_ceil(RANGE))
            .map(|i| {
                let (a, z) = (i * RANGE + 1, ((i + 1) * RANGE).min(pages.max(1)));
                PdfPart { title: if a == z { format!("Page {a}") } else { format!("Pages {a}–{z}") }, page: a - 1, top: None }
            })
            .collect();
    }
    if parts[0].page > 0 {
        parts.insert(0, PdfPart { title: "Start".into(), page: 0, top: None });
    }
    parts
}

/// Where each page starts while there is no text: the block is the page's place in its chapter.
pub fn page_starts(chapter_pages: &[u32], pages: u32) -> Vec<(u32, u32)> {
    (0..pages)
        .map(|p| {
            if let Some(c) = chapter_pages.iter().position(|&s| s == p) {
                return (c as u32, 0);
            }
            let c = chapter_pages.iter().rposition(|&s| s < p).unwrap_or(0);
            (c as u32, p - chapter_pages.get(c).copied().unwrap_or(0))
        })
        .collect()
}

/// A page's lines from PDFium's characters. `boxes`: left, top, right, bottom of each, in the order of `text`.
/// PDFium ends each printed line with a line break; the boxes fit the ink, so size and baseline are worked out.
pub fn pdf_lines(text: &str, boxes: &[f32]) -> Vec<PdfLine> {
    // Dart counts UTF-16 units; a character outside the BMP may have one box or two.
    let wide = boxes.len() / 4 >= text.encode_utf16().count();
    let mut out = Vec::new();
    let mut line = String::new();
    let mut ink: Vec<(char, [f32; 4])> = Vec::new();
    let mut end = |line: &mut String, ink: &mut Vec<(char, [f32; 4])>| {
        if !ink.is_empty() {
            let side = |f: fn(f32, f32) -> f32, k: usize, from: f32| ink.iter().map(|c| c.1[k]).fold(from, f);
            // Height of a glyph in ems, for Latin letters; other scripts by their tallest glyph.
            let share = |c: char| match c {
                'a' | 'c' | 'e' | 'm' | 'n' | 'o' | 'r' | 's' | 'u' | 'v' | 'w' | 'x' | 'z' => Some(0.48),
                'b' | 'd' | 'f' | 'h' | 'k' | 'l' | 'p' | 'q' | 'g' | 'y' => Some(0.7),
                c if c.is_ascii_uppercase() || c.is_ascii_digit() => Some(0.7),
                _ => None,
            };
            let latin: Vec<f32> = ink.iter().filter_map(|(c, b)| share(*c).map(|s| (b[1] - b[3]) / s)).collect();
            let em = if latin.len() * 2 >= ink.len() { median(latin) } else { side(f32::max, 1, f32::MIN) - side(f32::min, 3, f32::MAX) };
            let base = median(ink.iter().filter(|(c, _)| c.is_alphanumeric() && !matches!(c, 'g' | 'j' | 'p' | 'q' | 'y')).map(|c| c.1[3]).collect());
            let base = if ink.iter().any(|(c, _)| c.is_alphanumeric() && !matches!(c, 'g' | 'j' | 'p' | 'q' | 'y')) { base } else { side(f32::min, 3, f32::MAX) };
            out.push(PdfLine {
                text: std::mem::take(line),
                left: side(f32::min, 0, f32::MAX),
                right: side(f32::max, 2, f32::MIN),
                top: side(f32::max, 1, f32::MIN),
                bottom: base,
                em: em.max(1.0),
            });
        }
        line.clear();
        ink.clear();
    };
    let mut at = 0;
    let chars = text.chars().map(|c| {
        let b = boxes.get(at * 4..at * 4 + 4);
        at += if wide { c.len_utf16() } else { 1 };
        (c, b)
    });
    let letters = text.chars().filter(|c| c.is_alphabetic()).count();
    if letters > 0 && text.chars().filter(|&c| rtl_letter(c)).count() * 2 > letters {
        let placed = chars.filter_map(|(c, b)| b.map(|b| (c, [b[0], b[1], b[2], b[3]]))).collect();
        for (mut line, mut ink) in rtl_rows(placed) {
            end(&mut line, &mut ink);
        }
        return out;
    }
    for (c, b) in chars {
        if matches!(c, '\r' | '\n') {
            end(&mut line, &mut ink);
            continue;
        }
        line.push(c);
        if let Some(b) = b
            && !c.is_whitespace()
            && b[2] > b[0]
            && b[1] > b[3]
        {
            ink.push((c, [b[0], b[1], b[2], b[3]]));
        }
    }
    end(&mut line, &mut ink);
    out
}

fn rtl_letter(c: char) -> bool {
    matches!(c, '\u{590}'..='\u{65F}' | '\u{66E}'..='\u{6EF}' | '\u{6FA}'..='\u{8FF}' | '\u{FB1D}'..='\u{FDFF}' | '\u{FE70}'..='\u{FEFC}')
}

type Placed = (char, [f32; 4]);

/// A right-to-left page's lines in reading order, from where the characters stand: PDFium's own order mixes them up.
// ponytail: two columns come out as one; split the page at the gap between them if such books turn up.
fn rtl_rows(all: Vec<Placed>) -> Vec<(String, Vec<Placed>)> {
    let height = |b: &[f32; 4]| b[1] - b[3];
    let (spaces, mut ink): (Vec<Placed>, Vec<Placed>) = all.into_iter().partition(|(c, _)| c.is_whitespace());
    ink.retain(|(_, b)| b[2] > b[0] && b[1] > b[3]);
    // Tall letters make the rows; dots and marks go to the nearest.
    ink.sort_by(|a, b| height(&b.1).total_cmp(&height(&a.1)));
    let mut rows: Vec<([f32; 2], Vec<Placed>)> = Vec::new();
    for g in ink {
        let b = g.1;
        let apart = |r: &[f32; 2]| r[1].max(b[3]) - r[0].min(b[1]); // below 0: they overlap
        let near = rows.iter_mut().min_by(|x, y| apart(&x.0).total_cmp(&apart(&y.0)));
        match near {
            Some(r) if apart(&r.0) < (r.0[0] - r.0[1]) * 0.4 - height(&b) * 0.8 => r.1.push(g),
            _ => rows.push(([b[1], b[3]], vec![g])),
        }
    }
    rows.sort_by(|a, b| b.0[0].total_cmp(&a.0[0]));
    // Spaces are really in the file, so the gaps needn't be judged.
    let typed = spaces.iter().filter(|(_, b)| b[2] - b[0] > 1.0).count() > rows.len() * 4;
    rows.into_iter()
        .map(|([top, bottom], mut row)| {
            let mid = |b: &[f32; 4]| b[0] + b[2];
            row.sort_by(|a, b| mid(&b.1).total_cmp(&mid(&a.1)));
            // Some fonts draw a letter and its dots apart, and PDFium reports the letter for each.
            row.dedup_by(|b, a| a.0 == b.0 && a.1 != b.1 && a.1[2].min(b.1[2]) - a.1[0].max(b.1[0]) > 0.8 * (a.1[2] - a.1[0]).min(b.1[2] - b.1[0]));
            let em = top - bottom;
            let here: Vec<&[f32; 4]> = spaces.iter().map(|s| &s.1).filter(|b| b[3] < top && b[3] > bottom - em).collect();
            let mut line: Vec<char> = Vec::new();
            for (i, (c, b)) in row.iter().enumerate() {
                if i > 0 {
                    let (l, r) = (b[2], row[i - 1].1[0]);
                    let within = |s: &&&[f32; 4]| mid(s) / 2.0 > l - 0.5 && mid(s) / 2.0 < r + 0.5;
                    let real = here.iter().filter(within).any(|s| s[2] - s[0] > 1.0);
                    let marked = here.iter().any(|s| within(&s));
                    // Only Arabic script joins its letters: elsewhere thin ones leave gaps as wide as a space.
                    let arabic = |c: char| rtl_letter(c) && !matches!(c, '\u{590}'..='\u{5FF}' | '\u{FB1D}'..='\u{FB4F}');
                    let gap = (r - l) / em;
                    let guess = gap > 0.8 || gap > 0.2 && (rtl_letter(*c) != rtl_letter(row[i - 1].0) || !typed && (marked || arabic(*c)));
                    if real || guess && !matches!(c, '.' | ',' | '،' | '؛' | ':' | '؟' | '!') {
                        line.push(' ');
                    }
                }
                line.push(*c);
            }
            // Numbers and Latin words inside read left to right.
            let ltr = |c: char| c.is_alphanumeric() && !rtl_letter(c);
            let mut i = 0;
            while i < line.len() {
                if ltr(line[i]) {
                    let stop = line[i..].iter().position(|&c| rtl_letter(c)).map_or(line.len(), |n| i + n);
                    let last = line[i..stop].iter().rposition(|&c| ltr(c)).map_or(i, |n| i + n);
                    line[i..=last].reverse();
                    i = last;
                }
                i += 1;
            }
            // Brackets may be reported by their mirrored shape.
            let first = |c: char| line.iter().position(|&x| x == c);
            if let (Some(open), Some(close)) = (first('('), first(')'))
                && close < open
            {
                for c in &mut line {
                    *c = match *c {
                        '(' => ')',
                        ')' => '(',
                        c => c,
                    };
                }
            }
            (line.into_iter().collect(), row)
        })
        .collect()
}

// --- cleaning ---

fn is_hyphen(c: char) -> bool {
    // U+0002 and U+FFFE are how PDFium reports a hyphen at a line break.
    matches!(c, '-' | '\u{2010}' | '\u{AD}' | '\u{2}' | '\u{FFFE}')
}

fn soft_hyphen(c: char) -> bool {
    matches!(c, '\u{AD}' | '\u{2}' | '\u{FFFE}')
}

/// Ligature glyphs as letters; line text without control characters, a break hyphen kept as U+00AD at the end.
fn tidy(s: &str) -> String {
    let mut out = String::with_capacity(s.len());
    let end = s.trim_end().chars().next_back().is_some_and(soft_hyphen);
    for c in s.chars() {
        match c {
            'ﬀ' => out.push_str("ff"),
            'ﬁ' => out.push_str("fi"),
            'ﬂ' => out.push_str("fl"),
            'ﬃ' => out.push_str("ffi"),
            'ﬄ' => out.push_str("ffl"),
            'ﬅ' | 'ﬆ' => out.push_str("st"),
            c if soft_hyphen(c) => {}
            c if c.is_control() => out.push(' '),
            c => out.push(c),
        }
    }
    let mut out = out.split_whitespace().collect::<Vec<_>>().join(" ");
    if end && !out.is_empty() {
        out.push('\u{AD}');
    }
    out
}

fn rtl(s: &str) -> bool {
    let (mut r, mut l) = (0, 0);
    for c in s.chars().filter(|c| c.is_alphabetic()) {
        if matches!(c, '\u{590}'..='\u{8FF}' | '\u{FB1D}'..='\u{FDFF}' | '\u{FE70}'..='\u{FEFF}') { r += 1 } else { l += 1 }
    }
    r > l
}

/// Written without spaces between words.
fn unspaced(c: char) -> bool {
    matches!(c, '\u{3000}'..='\u{30FF}' | '\u{3400}'..='\u{4DBF}' | '\u{4E00}'..='\u{9FFF}' | '\u{F900}'..='\u{FAFF}' | '\u{FF00}'..='\u{FFEF}')
}

/// Pieces of one printed line that PDFium handed over apart (font changes, justified gaps), and a drop cap with its word.
fn join_pieces(lines: Vec<PdfLine>) -> Vec<PdfLine> {
    let mut out: Vec<PdfLine> = Vec::with_capacity(lines.len());
    for l in lines {
        if let Some(p) = out.last_mut() {
            let shared = p.top.min(l.top) - p.bottom.max(l.bottom);
            let small = (p.top - p.bottom).min(l.top - l.bottom);
            let em = p.em.max(l.em);
            let gap = l.left - p.right;
            let level = small > 0.0 && shared > small * 0.6;
            let cap = p.text.chars().count() <= 2 && p.em > l.em * 1.6 && p.text.chars().all(char::is_alphabetic);
            if level && gap > -em * 0.5 && gap < em * if cap { 1.0 } else { 3.0 } {
                if !cap && gap > em * 0.15 {
                    p.text.push(' ');
                }
                p.text.push_str(&l.text);
                p.right = p.right.max(l.right);
                p.left = p.left.min(l.left);
                if cap {
                    (p.top, p.bottom, p.em) = (l.top, l.bottom, l.em);
                } else {
                    p.top = p.top.max(l.top);
                    p.bottom = p.bottom.min(l.bottom);
                }
                continue;
            }
        }
        out.push(l);
    }
    out
}

/// "12", "- 12 -", "Page 12 of 300", "১২", "xii" -> 12.
fn page_number(s: &str) -> Option<i64> {
    let s = s.trim_matches(|c: char| !c.is_alphanumeric()).to_lowercase();
    let s = s.strip_prefix("page").map_or(s.as_str(), str::trim);
    let s = s.split_once(" of ").or_else(|| s.split_once('/')).map_or(s, |(a, _)| a.trim());
    if let Some(n) = number(s) {
        return Some(n);
    }
    let (mut n, mut last) = (0i64, 0);
    if s.is_empty() || s.len() > 8 {
        return None;
    }
    for c in s.chars().rev() {
        let v = match c {
            'i' => 1,
            'v' => 5,
            'x' => 10,
            'l' => 50,
            'c' => 100,
            _ => return None,
        };
        if v < last { n -= v } else { n += v }
        last = last.max(v);
    }
    Some(n)
}

/// A whole number in Latin, Bengali, Devanagari or Arabic digits.
fn number(s: &str) -> Option<i64> {
    if s.is_empty() || s.chars().count() > 6 {
        return None;
    }
    s.chars().try_fold(0i64, |n, c| {
        let d = match c {
            '0'..='9' => c as u32 - '0' as u32,
            '০'..='৯' => c as u32 - '০' as u32,
            '०'..='९' => c as u32 - '०' as u32,
            '٠'..='٩' => c as u32 - '٠' as u32,
            _ => return None,
        };
        Some(n * 10 + i64::from(d))
    })
}

/// A running header without the page number beside it: "12  THE ROAD" / "THE ROAD  13" -> "the road".
/// Chapter lines keep their number: "Chapter 5" must not look like "Chapter 6".
fn header_key(s: &str) -> String {
    let words: Vec<&str> = s.split_whitespace().filter(|w| w.chars().any(char::is_alphanumeric)).collect();
    let mut w = &words[..];
    if !is_heading_by(s, &HEADING) {
        if w.len() > 1 && page_number(w[0]).is_some() {
            w = &w[1..];
        }
        if w.len() > 1 && page_number(w[w.len() - 1]).is_some() {
            w = &w[..w.len() - 1];
        }
    }
    w.join(" ").to_lowercase()
}

/// Lines in the top and bottom margins that repeat from page to page, and page numbers.
fn drop_running(pages: &mut [PdfPage]) {
    // The outermost two lines at each end, if they sit in the outer 13% of the page.
    let edges = |p: &PdfPage| -> Vec<usize> {
        let mut by_y: Vec<usize> = (0..p.lines.len()).collect();
        by_y.sort_by(|&a, &b| p.lines[b].top.total_cmp(&p.lines[a].top));
        let n = by_y.len();
        by_y.iter()
            .enumerate()
            .filter(|(k, i)| {
                let l = &p.lines[**i];
                (*k < 2 && l.bottom > p.height * 0.87) || (*k + 2 >= n && l.top < p.height * 0.13)
            })
            .map(|(_, i)| *i)
            .collect()
    };
    let mut seen: HashMap<String, u32> = HashMap::new();
    let mut offsets: HashMap<i64, u32> = HashMap::new();
    let marked: Vec<Vec<usize>> = pages.iter().map(edges).collect();
    for (n, (p, e)) in pages.iter().zip(&marked).enumerate() {
        let mut here = HashSet::new();
        for &i in e {
            let t = &p.lines[i].text;
            match page_number(t) {
                Some(v) => *offsets.entry(v - n as i64).or_default() += 1,
                None => {
                    here.insert(header_key(t));
                }
            }
        }
        for k in here {
            *seen.entry(k).or_default() += 1;
        }
    }
    // Three pages in step are page numbers; in a shorter PDF, every page.
    let enough = (pages.len() as u32).clamp(2, 3);
    let mut kept_heading: HashSet<String> = HashSet::new();
    for (n, (p, e)) in pages.iter_mut().zip(&marked).enumerate() {
        let gone: HashSet<usize> = e
            .iter()
            .copied()
            .filter(|&i| {
                let t = &p.lines[i].text;
                if let Some(v) = page_number(t) {
                    return offsets.get(&(v - n as i64)).is_some_and(|&c| c >= enough);
                }
                let k = header_key(t);
                if seen.get(&k).is_none_or(|&c| c < 3) {
                    return false;
                }
                // The first "Chapter 5" is the chapter itself; the rest are its running header.
                !(is_heading_by(t, &HEADING) && kept_heading.insert(k))
            })
            .collect();
        if !gone.is_empty() {
            let mut i = 0;
            p.lines.retain(|_| {
                i += 1;
                !gone.contains(&(i - 1))
            });
        }
    }
}

// --- paragraphs ---

struct Para {
    page: u32,
    /// Top of its first line.
    top: f32,
    text: String,
    lines: u32,
    em: f32,
}

fn median(mut v: Vec<f32>) -> f32 {
    if v.is_empty() {
        return 0.0;
    }
    let mid = v.len() / 2;
    *v.select_nth_unstable_by(mid, f32::total_cmp).1
}

fn ends_sentence(s: &str) -> bool {
    let s = s.trim_end_matches(['"', '\'', '”', '’', '»', ')', ']', '」', '』']);
    s.ends_with(['.', '!', '?', '…', ':', '。', '！', '？', '।', '؟', '۔', ';', '—']) || s.is_empty()
}

/// Add a wrapped line to its paragraph.
fn append(to: &mut String, next: &str, words: &HashSet<String>) {
    let Some(last) = to.chars().next_back() else {
        to.push_str(next);
        return;
    };
    let first = next.chars().next().unwrap_or(' ');
    if is_hyphen(last) && to.chars().rev().nth(1).is_some_and(char::is_alphabetic) && first.is_alphabetic() {
        let tail = |s: &str| s.rsplit(|c: char| !c.is_alphabetic()).next().unwrap_or("").to_lowercase();
        let head = next.split(|c: char| !c.is_alphabetic()).next().unwrap_or("").to_lowercase();
        let stem = &to[..to.len() - last.len_utf8()];
        // "well-" + "known": keep the hyphen when the book writes it so elsewhere and never writes "wellknown".
        let (a, joined) = (tail(stem), tail(stem) + &head);
        let keep = !soft_hyphen(last) && (first.is_uppercase() || (!words.contains(&joined) && words.contains(&format!("{a}-{head}"))));
        to.truncate(stem.len());
        if keep {
            to.push('-');
        }
    } else if !(unspaced(last) && unspaced(first)) {
        to.push(' ');
    }
    to.push_str(next);
}

/// Words of the book, and its hyphenated pairs, for [append].
fn vocabulary(pages: &[PdfPage]) -> HashSet<String> {
    let mut out = HashSet::new();
    for l in pages.iter().flat_map(|p| &p.lines) {
        for w in l.text.split_whitespace() {
            let w = w.trim_matches(|c: char| !c.is_alphanumeric()).to_lowercase();
            if w.len() > 3 && !out.contains(&w) {
                out.insert(w);
            }
        }
    }
    out
}

/// `first[page]`: the paragraph that starts, or is still going, at the top of each page.
fn paragraphs(pages: &[PdfPage]) -> (Vec<Para>, Vec<usize>, f32) {
    let words = vocabulary(pages);
    let body = {
        // By characters, so headings and footnotes don't count much.
        let mut by: HashMap<i32, usize> = HashMap::new();
        for l in pages.iter().flat_map(|p| &p.lines) {
            *by.entry((l.em * 2.0).round() as i32).or_default() += l.text.chars().count();
        }
        by.into_iter().max_by_key(|&(k, n)| (n, k)).map_or(10.0, |(k, _)| k as f32 / 2.0).max(1.0)
    };
    let mut paras: Vec<Para> = Vec::new();
    let mut first = Vec::with_capacity(pages.len());
    let mut before: Option<(PdfLine, bool)> = None; // the last line, and whether it reached the margin
    for (n, p) in pages.iter().enumerate() {
        let had = paras.len();
        let mut carried = false;
        let lines = &p.lines;
        let pitch = {
            let steps = lines.windows(2).map(|w| w[0].bottom - w[1].bottom).filter(|s| *s > body * 0.5 && *s < body * 4.0);
            let m = median(steps.collect());
            if m > 0.0 { m } else { body * 1.4 }
        };
        // Mirrored for right-to-left text, so "left" is always where a line begins.
        let sides = |l: &PdfLine| if rtl(&l.text) { (p.width - l.right, p.width - l.left) } else { (l.left, l.right) };
        for (i, l) in lines.iter().enumerate() {
            let (left, right) = sides(l);
            // The column this line is in: lines near it that begin about where it does.
            let near = &lines[i.saturating_sub(12)..(i + 13).min(lines.len())];
            let column: Vec<(f32, f32)> =
                near.iter().map(sides).filter(|s| (s.0 - left).abs() < body * 6.0 && s.1 > left).collect();
            let edge = column.iter().map(|s| s.1).fold(right, f32::max);
            let margin = median(column.iter().map(|s| s.0).collect());
            let start = left - margin;
            let word = l.text.split_whitespace().next().unwrap_or("").chars().count() as f32 * l.em * 0.5;
            let full = right > edge - body * 2.0;
            let joins = before.as_ref().is_some_and(|(b, b_full)| {
                let same_size = (b.em - l.em).abs() < b.em.max(l.em) * 0.25;
                // A new page or column starts higher up than the line before it ended.
                let broke = i == 0 || l.bottom >= b.bottom;
                if !same_size || is_heading_by(&l.text, &HEADING) || is_heading_by(&b.text, &HEADING) {
                    return false;
                }
                if broke {
                    let open = !ends_sentence(&b.text) || (*b_full && start.abs() < body * 0.5);
                    return open && start < body * 0.9 && (!ends_sentence(&b.text) || l.text.chars().next().is_some_and(char::is_lowercase) || *b_full);
                }
                let (b_left, b_right) = sides(b);
                let gap = b.bottom - l.bottom;
                // Indented further than the line above: a new paragraph (a hanging indent goes on being one).
                let indented = left - b_left > body * 0.8 && start > body * 0.8;
                // The line above stopped although this line's first word had room.
                let stopped = b_right + word + body * 0.6 < edge;
                gap < pitch * 1.35 && !indented && !stopped
            });
            if joins && let Some(q) = paras.last_mut() {
                append(&mut q.text, &l.text, &words);
                q.lines += 1;
                carried |= i == 0;
            } else {
                paras.push(Para { page: n as u32, top: l.top, text: l.text.clone(), lines: 1, em: l.em });
            }
            before = Some((l.clone(), full));
        }
        // The first paragraph that begins on this page; one that only runs on counts when nothing else does.
        first.push(if carried && paras.len() == had { had - 1 } else { had });
    }
    for q in &mut paras {
        if q.text.ends_with('\u{AD}') {
            q.text.pop();
            q.text.push('-');
        }
    }
    let last = paras.len().saturating_sub(1);
    first.iter_mut().for_each(|f| *f = (*f).min(last));
    (paras, first, body)
}

// --- chapters ---

fn norm(s: &str) -> String {
    s.chars().filter(|c| c.is_alphanumeric()).flat_map(char::to_lowercase).collect()
}

/// "Chapter 1 ........ 12": a line of the printed contents page.
fn contents_line(s: &str) -> bool {
    let dots = s.chars().filter(|c| matches!(c, '.' | '…' | '·' | '_')).count();
    dots >= 4 && s.chars().next_back().is_some_and(char::is_numeric)
}

/// Whether the text is worth reading: scans have none, and some fonts give symbols instead of letters.
fn readable(pages: &[PdfPage]) -> bool {
    let (mut letters, mut bad, mut all) = (0usize, 0usize, 0usize);
    let mut filled = 0usize;
    for p in pages {
        let mut n = 0;
        for c in p.lines.iter().flat_map(|l| l.text.chars()).filter(|c| !c.is_whitespace()) {
            all += 1;
            n += 1;
            letters += usize::from(c.is_alphanumeric() || matches!(c, '\u{980}'..='\u{9FF}' | '\u{900}'..='\u{97F}'));
            bad += usize::from(matches!(c, '\u{FFFD}' | '\u{E000}'..='\u{F8FF}'));
        }
        filled += usize::from(n > 40);
    }
    all > 0 && letters * 2 > all && bad * 10 < all && filled * 5 >= pages.len()
}

/// Read a whole PDF. `parts` are the chapters it was imported with; `outlined` when they come from its contents list
/// (then they stay as they are), else chapters are looked for in the text. `None`: no usable text.
pub fn parse_pdf(mut pages: Vec<PdfPage>, parts: &[PdfPart], outlined: bool) -> Option<PdfText> {
    if !readable(&pages) {
        return None;
    }
    for p in &mut pages {
        for l in &mut p.lines {
            l.text = tidy(&l.text);
        }
        p.lines.retain(|l| !l.text.is_empty());
        p.lines = join_pieces(std::mem::take(&mut p.lines));
    }
    drop_running(&mut pages);
    let (paras, first, body) = paragraphs(&pages);
    if paras.is_empty() {
        return None;
    }
    // (title, first paragraph, paragraphs that are the title itself, page)
    let mut cuts: Vec<(String, usize, usize, u32)> = Vec::new();
    if outlined {
        for part in parts {
            let from = cuts.last().map_or(0, |c| c.1 + c.2);
            let on_page = paras.iter().position(|q| q.page >= part.page).unwrap_or(paras.len());
            let want = norm(&part.title);
            // The title printed on the page, maybe over two lines ("Chapter 1" / "The Road").
            let printed = |i: &usize| {
                let t = norm(&paras[*i].text);
                !t.is_empty() && paras[*i].lines <= 3 && (want.starts_with(&t) || want.ends_with(&t) && t.len() * 2 > want.len())
            };
            let end = paras[on_page..].iter().take_while(|q| q.page == part.page).count() + on_page;
            let at = (on_page.max(from)..end).find(printed);
            let start = at.unwrap_or_else(|| match part.top {
                // A destination points just above the line it means.
                Some(y) if part.page > 0 || !cuts.is_empty() => (on_page..end).find(|&i| paras[i].top <= y + body * 0.5).unwrap_or(end),
                _ => on_page,
            });
            let start = start.max(from).min(paras.len());
            let mut skip = 0;
            if at.is_some() {
                let mut left = want.as_str();
                while skip < 3 && start + skip < end {
                    let t = norm(&paras[start + skip].text);
                    let rest = if t.is_empty() { None } else { left.strip_prefix(t.as_str()).or_else(|| (skip == 0 && left.ends_with(&t)).then_some("")) };
                    let Some(rest) = rest else { break };
                    left = rest;
                    skip += 1;
                }
            }
            cuts.push((part.title.clone(), start, skip, part.page));
        }
    } else {
        cuts = find_headings(&paras, body);
        if cuts.is_empty() {
            for part in parts {
                let at = paras.iter().position(|q| q.page >= part.page).unwrap_or(paras.len());
                cuts.push((part.title.clone(), at, 0, part.page));
            }
        }
    }
    if cuts.first().is_none_or(|c| c.1 > 0) {
        if outlined && !cuts.is_empty() {
            cuts[0].1 = 0; // text before the first entry's title stays in it: the chapter list must not shift
            cuts[0].2 = 0;
        } else {
            cuts.insert(0, ("Start".into(), 0, 0, 0));
        }
    }
    let ranges = !outlined && cuts.iter().zip(parts).all(|(c, p)| c.0 == p.title);
    let mut chapters = Vec::with_capacity(cuts.len());
    let mut place: Vec<(u32, u32)> = vec![(0, 0); paras.len()]; // of each paragraph
    for (c, (title, from, skip, _)) in cuts.iter().enumerate() {
        let to = cuts.get(c + 1).map_or(paras.len(), |n| n.1);
        let headed = !ranges && title != "Start";
        let mut block = u32::from(headed);
        for (i, q) in paras.iter().enumerate().take(to).skip(*from) {
            if i < from + skip {
                place[i] = (c as u32, 0);
                continue;
            }
            place[i] = (c as u32, block);
            block += chunk_ranges(&q.text, MAX_BLOCK_CHARS).len() as u32;
        }
        let texts = paras[(from + skip).min(to)..to].iter().map(|q| (false, q.text.clone()));
        chapters.push(chapter(title.clone(), headed.then(|| (true, title.clone())).into_iter().chain(texts)));
    }
    let chapter_pages: Vec<u32> = cuts.iter().map(|c| c.3).collect();
    let mut starts: Vec<(u32, u32)> = Vec::with_capacity(pages.len());
    for (n, f) in first.iter().enumerate() {
        let at = match chapter_pages.iter().position(|&p| p == n as u32) {
            Some(c) => (c as u32, 0),
            None => place[*f],
        };
        // Never backwards, or a saved place could point at two pages far apart.
        starts.push(starts.last().map_or(at, |&b: &(u32, u32)| at.max(b)));
    }
    Some(PdfText { chapters, chapter_pages, starts })
}

/// Chapter lines in the text itself; none when there are fewer than two.
fn find_headings(paras: &[Para], body: f32) -> Vec<(String, usize, usize, u32)> {
    let short = |q: &Para| q.lines <= 2 && q.text.chars().count() <= 80 && !contents_line(&q.text);
    // A line that is only a number ("২", "12.") counts when they run 1, 2, 3…: anything else is a stray figure.
    let lone = |s: &str| number(s.trim_end_matches(['.', '।']));
    let mut next = 1;
    let mut numbered = Vec::new();
    for (i, q) in paras.iter().enumerate() {
        if lone(&q.text) == Some(next) {
            numbered.push(i);
            next += 1;
        }
    }
    let mut at: Vec<usize> =
        (0..paras.len()).filter(|&i| short(&paras[i]) && lone(&paras[i].text).is_none() && is_heading_by(&paras[i].text, &HEADING)).collect();
    if at.len() < 2 && numbered.len() >= 3 {
        at = numbered;
    }
    if at.len() < 2 {
        // No chapter words: lines set clearly larger than the text, one every few pages.
        at = (0..paras.len())
            .filter(|&i| {
                let q = &paras[i];
                short(q) && q.em > body * 1.3 && q.text.chars().any(char::is_alphabetic) && (i == 0 || paras[i - 1].em < body * 1.3)
            })
            .collect();
        let pages = paras.last().map_or(0, |q| q.page as usize + 1);
        if at.len() < 3 || pages / at.len() < 2 {
            return Vec::new();
        }
    }
    let mut cuts: Vec<(String, usize, usize, u32)> = Vec::new();
    for i in at {
        // A heading straight after another is a contents page's list: the later one is the real chapter.
        if cuts.last().is_some_and(|c| c.1 + c.2 == i) {
            cuts.pop();
        }
        let q = &paras[i];
        let mut title = q.text.clone();
        let mut lines = 1;
        // "Chapter 5" with its name on the next line, set as large.
        if let Some(n) = paras.get(i + 1)
            && n.page == q.page
            && short(n)
            && title.chars().count() <= 16
            && !is_heading_by(&n.text, &HEADING)
            && !ends_sentence(&n.text)
            && n.em > body * 1.15
        {
            title = format!("{title}: {}", n.text);
            lines = 2;
        }
        cuts.push((title, i, lines, q.page));
    }
    if cuts.len() < 2 { Vec::new() } else { cuts }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::model::ReaderBlock;

    fn line(text: &str, left: f32, width: f32, y: f32) -> PdfLine {
        PdfLine { text: text.into(), left, right: left + width, top: y + 8.0, bottom: y, em: 10.0 }
    }

    fn page(lines: Vec<PdfLine>) -> PdfPage {
        PdfPage { width: 400.0, height: 600.0, lines }
    }

    /// Three printed lines (two full, one short) under a header and over a page number.
    fn novel_page(n: usize, header: &str, lines: &[&str]) -> PdfPage {
        let mut v = vec![line(header, 150.0, 100.0, 575.0)];
        for (i, t) in lines.iter().enumerate() {
            let last = i + 1 == lines.len();
            v.push(line(t, 50.0, if last { 120.0 } else { 300.0 }, 500.0 - i as f32 * 14.0));
        }
        v.push(line(&format!("{}", n + 1), 195.0, 10.0, 20.0));
        page(v)
    }

    fn texts(c: &ParsedChapter) -> Vec<String> {
        c.blocks
            .iter()
            .map(|b| match b {
                ReaderBlock::Heading { text } => format!("# {text}"),
                ReaderBlock::Paragraph { text, .. } => text.clone(),
                ReaderBlock::Image { path } => path.clone(),
            })
            .collect()
    }

    fn mark(title: &str, page: u32, depth: u32) -> PdfMark {
        PdfMark { title: title.into(), page, top: None, depth }
    }

    #[test]
    fn joins_lines_and_drops_headers_and_numbers() {
        let body = ["The rain had not stopped for three whole days and the river was ris-", "ing over the lower fields while they waited there in the mill for", "the news to come."];
        let pages: Vec<_> = (0..6).map(|n| novel_page(n, "The Long Road", &body)).collect();
        let parts = pdf_parts(&[], 6);
        let t = parse_pdf(pages, &parts, false).unwrap();
        assert_eq!(t.chapters.len(), 1);
        let all = texts(&t.chapters[0]);
        assert_eq!(all.len(), 6);
        assert_eq!(all[0], "The rain had not stopped for three whole days and the river was rising over the lower fields while they waited there in the mill for the news to come.");
        assert_eq!(t.starts, [(0, 0), (0, 1), (0, 2), (0, 3), (0, 4), (0, 5)]);
    }

    #[test]
    fn a_paragraph_runs_over_the_page() {
        let mut a = novel_page(0, "", &["He walked on through the long wet grass until he could see the old", "stone bridge and the small house that stood right beside the water,"]);
        a.lines[2].right = 350.0;
        a.lines.remove(0);
        let b = novel_page(1, "", &["and then he stopped."]);
        let t = parse_pdf(vec![a, b], &pdf_parts(&[], 2), false).unwrap();
        assert!(texts(&t.chapters[0]).iter().any(|p| p.ends_with("beside the water, and then he stopped.")), "{:?}", texts(&t.chapters[0]));
    }

    #[test]
    fn chapters_from_headings_not_from_the_contents_page() {
        let mut pages = vec![page((1..=3).map(|n| line(&format!("Chapter {n} ............ {}", n * 2), 50.0, 300.0, 520.0 - n as f32 * 20.0)).collect())];
        for n in 1..=3 {
            let mut p = novel_page(n, "", &["It was a quiet morning in the village and nobody had come to the shop", "before noon."]);
            p.lines[0] = line(&format!("Chapter {n}"), 160.0, 80.0, 540.0);
            pages.push(p);
        }
        let t = parse_pdf(pages, &pdf_parts(&[], 4), false).unwrap();
        let titles: Vec<_> = t.chapters.iter().map(|c| c.title.as_str()).collect();
        assert_eq!(titles, ["Start", "Chapter 1", "Chapter 2", "Chapter 3"]);
        assert_eq!(t.chapter_pages, [0, 1, 2, 3]);
        assert_eq!(texts(&t.chapters[1]), ["# Chapter 1", "It was a quiet morning in the village and nobody had come to the shop before noon."]);
        assert_eq!(t.starts, [(0, 0), (1, 0), (2, 0), (3, 0)]);
    }

    #[test]
    fn a_running_chapter_header_stays_once() {
        let mut pages: Vec<_> = (0..8)
            .map(|n| novel_page(n, &format!("Chapter {}", n / 4 + 1), &["They had been walking since the first light and nobody wanted to talk", "about it."]))
            .collect();
        pages[0].lines[0].em = 14.0;
        let t = parse_pdf(pages, &pdf_parts(&[], 8), false).unwrap();
        assert_eq!(t.chapters.iter().map(|c| c.title.as_str()).collect::<Vec<_>>(), ["Chapter 1", "Chapter 2"]);
        assert_eq!(t.chapters[0].blocks.len(), 5, "heading and four paragraphs");
    }

    #[test]
    fn outline_keeps_its_chapters_and_uses_the_printed_title() {
        let mut p1 = novel_page(0, "", &["End of the first part, which went on for a while longer than planned,", "sadly."]);
        p1.lines[0] = line("One: Dawn", 160.0, 80.0, 540.0);
        p1.lines.pop();
        p1.lines.push(line("Two", 160.0, 30.0, 300.0));
        p1.lines.push(line("Dusk", 160.0, 30.0, 270.0));
        p1.lines.push(line("The second part begins in the middle of the page and runs to its margin", 50.0, 300.0, 240.0));
        p1.lines.push(line("here.", 50.0, 30.0, 226.0));
        let marks = [mark("One: Dawn", 0, 0), mark("Two: Dusk", 0, 0), mark("Pictures", 1, 0)];
        let parts = pdf_parts(&marks, 2);
        let t = parse_pdf(vec![p1, page(vec![])], &parts, true).unwrap();
        assert_eq!(t.chapters.len(), 3, "an entry without text keeps its place");
        assert_eq!(texts(&t.chapters[1]), ["# Two: Dusk", "The second part begins in the middle of the page and runs to its margin here."]);
        assert_eq!(texts(&t.chapters[2]), ["# Pictures"]);
        assert_eq!(t.starts, [(0, 0), (2, 0)]);
    }

    #[test]
    fn parts_open_the_right_level() {
        // The book's title at the root: go in.
        let nested = [mark("My Book", 0, 0), mark("Chapter 1", 2, 1), mark("Chapter 2", 30, 1)];
        assert_eq!(pdf_parts(&nested, 60).len(), 3);
        // Chapters of a sensible length: their sections stay closed.
        let mut m = Vec::new();
        for c in 0..10 {
            m.push(mark(&format!("Chapter {c}"), c * 20, 0));
            m.push(mark("Section", c * 20 + 5, 1));
        }
        assert_eq!(pdf_parts(&m, 200).len(), 10);
        // Front matter before the first entry; entries past the end are ignored.
        let p = pdf_parts(&[mark("One", 4, 0), mark("Two", 9, 0), mark("Lost", 99, 0)], 20);
        assert_eq!(p.iter().map(|x| (x.title.as_str(), x.page)).collect::<Vec<_>>(), [("Start", 0), ("One", 4), ("Two", 9)]);
        let p = pdf_parts(&[], 41);
        assert_eq!(p.iter().map(|x| x.title.as_str()).collect::<Vec<_>>(), ["Pages 1–20", "Pages 21–40", "Page 41"]);
        assert_eq!(page_starts(&[0, 20, 40], 41)[19..=21], [(0, 19), (1, 0), (1, 1)]);
    }

    #[test]
    fn lines_from_characters() {
        let text = "Ago\r\n𝐀b";
        let b = |l: f32, bottom: f32, top: f32| [l, top, l + 5.0, bottom];
        let none = [0.0; 4];
        let boxes = [b(10.0, 100.0, 107.0), b(16.0, 98.0, 104.8), b(22.0, 100.0, 104.8), none, none, b(10.0, 80.0, 87.0), b(10.0, 80.0, 87.0), b(16.0, 80.0, 87.0)];
        for boxes in [boxes.concat(), [&boxes[..5], &boxes[6..]].concat().concat()] {
            let l = pdf_lines(text, &boxes);
            assert_eq!(l.iter().map(|l| (l.text.as_str(), l.left, l.right, l.bottom)).collect::<Vec<_>>(), [("Ago", 10.0, 27.0, 100.0), ("𝐀b", 10.0, 21.0, 80.0)]);
            assert!((l[0].em - 10.0).abs() < 0.3, "{}", l[0].em);
        }
        assert!(pdf_lines("no boxes", &[]).is_empty());
    }

    #[test]
    fn right_to_left_lines_follow_the_page() {
        // "אב 12 גד" as PDFium may give it: pieces out of order, a space without width, a letter's dot apart.
        let g = [('1', 30.0, 5.0, 10.0), ('2', 36.0, 5.0, 10.0), (' ', 45.0, 0.0, 0.0), ('ד', 10.0, 5.0, 10.0), ('ג', 16.0, 5.0, 10.0), (' ', 23.0, 3.0, 0.0), ('ב', 50.0, 5.0, 10.0), ('א', 56.0, 5.0, 10.0), ('א', 57.0, 2.0, 1.0)];
        let text: String = g.iter().map(|x| x.0).collect();
        let boxes: Vec<f32> = g.iter().flat_map(|x| [x.1, 100.0 + x.3, x.1 + x.2, 100.0]).collect();
        assert_eq!(pdf_lines(&text, &boxes).iter().map(|l| l.text.as_str()).collect::<Vec<_>>(), ["אב 12 גד"]);
    }

    #[test]
    #[ignore = "prints the lines of a dumped page: PDF_DUMP=<file>"]
    fn dump() {
        let s = std::fs::read_to_string(std::env::var("PDF_DUMP").unwrap()).unwrap();
        let l: Vec<&str> = s.lines().collect();
        for p in l.chunks(3) {
            let text: String = p[1].split(' ').filter_map(|c| char::from_u32(c.parse().unwrap())).collect();
            for x in pdf_lines(&text, &p[2].split(' ').map(|x| x.parse().unwrap()).collect::<Vec<_>>()) {
                println!("{}", x.text);
            }
        }
    }

    #[test]
    fn scans_and_symbol_fonts_have_no_text() {
        assert!(parse_pdf(vec![page(vec![]); 5], &pdf_parts(&[], 5), false).is_none());
        let junk = "\u{E001}\u{E002}\u{E003} \u{E004}".repeat(20);
        assert!(parse_pdf(vec![page(vec![line(&junk, 50.0, 300.0, 400.0)])], &pdf_parts(&[], 1), false).is_none());
        assert!(parse_pdf(Vec::new(), &pdf_parts(&[], 0), false).is_none());
    }

    #[test]
    fn bengali_number_headings() {
        let mut pages = Vec::new();
        for (n, d) in ["১", "২", "৩"].iter().enumerate() {
            let mut p = novel_page(n, "", &["সেদিন সকালে গ্রামের সবাই নদীর ধারে জড়ো হয়েছিল এবং কেউ কোনো কথা বলছিল না", "তখনও।"]);
            p.lines[0] = line(d, 195.0, 8.0, 540.0);
            p.lines.pop(); // no printed page numbers in this one
            pages.push(p);
        }
        // Printed at the top of every page 1, 2, 3 they would be page numbers; here they sit in the text.
        pages.iter_mut().for_each(|p| (p.lines[0].top, p.lines[0].bottom) = (518.0, 511.0));
        let t = parse_pdf(pages, &pdf_parts(&[], 3), false).unwrap();
        assert_eq!(t.chapters.iter().map(|c| c.title.as_str()).collect::<Vec<_>>(), ["১", "২", "৩"]);
    }

    #[test]
    fn hyphens_drop_caps_and_cjk() {
        let words: HashSet<String> = ["well-known".to_string()].into();
        let j = |a: &str, b: &str| {
            let mut s = a.to_string();
            append(&mut s, b, &words);
            s
        };
        assert_eq!(j("a well-", "known man"), "a well-known man");
        assert_eq!(j("the ri\u{AD}", "ver"), "the river");
        assert_eq!(j("Anglo-", "Saxon"), "Anglo-Saxon");
        assert_eq!(j("他走了", "很远"), "他走了很远");
        let cap = PdfLine { text: "O".into(), left: 50.0, right: 70.0, top: 510.0, bottom: 480.0, em: 30.0 };
        let l = join_pieces(vec![cap, line("nce upon a time", 72.0, 200.0, 500.0)]);
        assert_eq!(l[0].text, "Once upon a time");
    }
}
