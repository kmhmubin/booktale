//! Find & Replace: a novel's own rules, applied when its text is shown, searched or read aloud. The saved text and
//! every saved offset stay the source's, so changing or removing a rule never moves a highlight, and devices with
//! different rules still agree. Offsets are UTF-16 code units (Flutter's unit).

use std::collections::HashMap;

use regex::Regex;
use rusqlite::OptionalExtension;
use serde::{Deserialize, Serialize};

use crate::marks::Mark;
use crate::model::ReaderBlock;
use crate::storage::{Error, Result, Store};

#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
pub struct Rule {
    pub find: String,
    pub replace: String,
}

/// One replacement: where it was in the saved text and where it is in the shown text.
#[derive(Debug, Clone, PartialEq)]
struct Span {
    saved: (u32, u32),
    shown: (u32, u32),
}

/// A novel's rules, ready to use.
#[derive(Default)]
pub struct Rules(Option<(Regex, HashMap<String, String>)>);

fn utf16(s: &str) -> u32 {
    s.encode_utf16().count() as u32
}

impl Rules {
    /// Exact, case-sensitive text. One pass with the longest rule first, so a replacement is never replaced again
    /// (swapping two names works).
    // ponytail: a phrase split over two chunks of one very long paragraph isn't found.
    pub fn new(rules: &[Rule]) -> Result<Rules> {
        let mut finds: Vec<&str> = rules.iter().map(|r| r.find.as_str()).filter(|f| !f.is_empty()).collect();
        if finds.is_empty() {
            return Ok(Rules(None));
        }
        finds.sort_by_key(|f| std::cmp::Reverse(f.len()));
        let any = finds.iter().map(|f| regex::escape(f)).collect::<Vec<_>>().join("|");
        let re = Regex::new(&any).map_err(|e| Error::Invalid(e.to_string()))?;
        Ok(Rules(Some((re, rules.iter().map(|r| (r.find.clone(), r.replace.clone())).collect()))))
    }

    fn run(&self, text: &str) -> Option<(String, Vec<Span>)> {
        let (re, to) = self.0.as_ref()?;
        let (mut out, mut spans) = (String::new(), Vec::new());
        let (mut done, mut saved, mut shown) = (0, 0, 0);
        for m in re.find_iter(text) {
            if m.start() < done {
                continue;
            }
            let between = &text[done..m.start()];
            let new = &to[m.as_str()];
            // Removed words take one of the two spaces around them along.
            let gap = new.is_empty()
                && (m.start() == 0 || text[..m.start()].ends_with(' '))
                && text[m.end()..].starts_with(' ');
            let end = m.end() + gap as usize;
            let (a, b) = (saved + utf16(between), shown + utf16(between));
            (saved, shown) = (a + utf16(&text[m.start()..end]), b + utf16(new));
            spans.push(Span { saved: (a, saved), shown: (b, shown) });
            out.push_str(between);
            out.push_str(new);
            done = end;
        }
        if spans.is_empty() {
            return None;
        }
        out.push_str(&text[done..]);
        Some((out, spans))
    }

    /// Replace in every heading and paragraph. Their `original_start..end` keep pointing into the saved text.
    pub fn apply(&self, blocks: &mut [ReaderBlock]) {
        if self.0.is_none() {
            return;
        }
        for b in blocks {
            if let ReaderBlock::Heading { text } | ReaderBlock::Paragraph { text, .. } = b
                && let Some((new, _)) = self.run(text)
            {
                *text = new;
            }
        }
    }
}

/// Move a range from one side of the replacements to the other. An end inside a replaced word takes the whole word.
fn moved(range: (u32, u32), spans: &[Span], from: fn(&Span) -> (u32, u32), to: fn(&Span) -> (u32, u32)) -> (u32, u32) {
    let at = |pos: u32, end: bool| {
        let mut last = (0, 0);
        for s in spans {
            let (a, b) = (from(s), to(s));
            if pos <= a.0 {
                break;
            }
            if pos < a.1 {
                return if end { b.1 } else { b.0 };
            }
            last = (a.1, b.1);
        }
        pos - last.0 + last.1
    };
    (at(range.0, false), at(range.1, true))
}

fn block_text(blocks: &[ReaderBlock], i: u32) -> &str {
    match blocks.get(i as usize) {
        Some(ReaderBlock::Heading { text } | ReaderBlock::Paragraph { text, .. }) => text,
        _ => "",
    }
}

impl Store {
    pub fn novel_rules(&self, book_id: i64) -> Result<Vec<Rule>> {
        self.group(&format!("rules.{book_id}"))
    }

    /// Save a novel's rules. The last rule for the same text wins. An empty list is kept, so clearing syncs too.
    pub fn set_novel_rules(&self, book_id: i64, rules: &[Rule]) -> Result<()> {
        let mut out: Vec<Rule> = Vec::new();
        for r in rules.iter().filter(|r| !r.find.is_empty()) {
            out.retain(|o| o.find != r.find);
            out.push(r.clone());
        }
        Rules::new(&out)?;
        self.set_group(&format!("rules.{book_id}"), &out)
    }

    pub fn rules(&self, book_id: i64) -> Result<Rules> {
        Rules::new(&self.novel_rules(book_id)?)
    }

    /// The rules of the novel a chapter belongs to.
    pub fn chapter_rules(&self, chapter_id: i64) -> Result<Rules> {
        let book: Option<i64> =
            self.conn.query_row("SELECT book_id FROM chapters WHERE id = ?1", [chapter_id], |r| r.get(0)).optional()?;
        book.map_or(Ok(Rules::default()), |b| self.rules(b))
    }

    /// A book's marks with offsets into the shown text.
    pub fn shown_marks(&self, book_id: i64) -> Result<Vec<Mark>> {
        let mut marks = self.marks(book_id)?;
        let rules = self.rules(book_id)?;
        if rules.0.is_none() {
            return Ok(marks);
        }
        let mut open: (i64, Vec<ReaderBlock>) = (0, Vec::new()); // marks come in reading order
        for m in &mut marks {
            if open.0 != m.chapter_id {
                // Text not on the device: nothing is shown there either.
                open = (m.chapter_id, self.chapter_blocks(m.chapter_id).unwrap_or_default());
            }
            if let Some((_, spans)) = rules.run(block_text(&open.1, m.paragraph_index)) {
                (m.start_offset, m.end_offset) = moved((m.start_offset, m.end_offset), &spans, |s| s.saved, |s| s.shown);
            }
        }
        Ok(marks)
    }

    /// Where a selection in the shown text is in the saved text.
    pub fn saved_range(&self, chapter_id: i64, paragraph: u32, start: u32, end: u32) -> Result<(u32, u32)> {
        let range = (start.min(end), start.max(end));
        let rules = self.chapter_rules(chapter_id)?;
        if rules.0.is_none() {
            return Ok(range);
        }
        let blocks = self.chapter_blocks(chapter_id)?;
        Ok(match rules.run(block_text(&blocks, paragraph)) {
            Some((_, spans)) => moved(range, &spans, |s| s.shown, |s| s.saved),
            None => range,
        })
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn rules(r: &[(&str, &str)]) -> Vec<Rule> {
        r.iter().map(|(f, t)| Rule { find: (*f).into(), replace: (*t).into() }).collect()
    }

    fn shown(r: &[(&str, &str)], text: &str) -> String {
        Rules::new(&rules(r)).unwrap().run(text).map_or(text.into(), |x| x.0)
    }

    #[test]
    fn exact_text_longest_first_and_never_twice() {
        assert_eq!(shown(&[("Lin", "Rin"), ("Lin Feng", "Leo")], "Lin Feng met Lin. lin"), "Leo met Rin. lin");
        assert_eq!(shown(&[("A", "B"), ("B", "A")], "A and B"), "B and A", "a swap");
        assert_eq!(shown(&[("a.c", "$0")], "abc a.c"), "abc $0", "no patterns");
        assert_eq!(shown(&[(" [ad]", "")], "Hi [ad] you"), "Hi you");
        assert_eq!(shown(&[("[ad]", "")], "[ad] Hi [ad] [ad] you [ad]."), "Hi you .");
        assert_eq!(shown(&[], "Hi"), "Hi");
    }

    #[test]
    fn highlights_keep_their_words_when_rules_change() {
        let dir = tempfile::tempdir().unwrap();
        let mut s = Store::open(dir.path()).unwrap();
        let book = s.import_bytes("t.txt", "Chapter 1\n\n😀 Li said hello to Li Mei today.".as_bytes()).unwrap();
        let ch = s.chapters(book).unwrap()[0].id;
        let text = |s: &Store| {
            let mut b = s.chapter_blocks(ch).unwrap();
            s.chapter_rules(ch).unwrap().apply(&mut b);
            block_text(&b, 1).to_owned()
        };
        let part = |t: &str, m: &Mark| {
            let u: Vec<u16> = t.encode_utf16().collect();
            String::from_utf16(&u[m.start_offset as usize..m.end_offset as usize]).unwrap()
        };
        let find = |t: &str, w: &str| {
            let a = utf16(&t[..t.find(w).unwrap()]);
            (a, a + utf16(w))
        };
        let add = |s: &Store, w: &str| {
            let (a, b) = find(&text(s), w);
            let (a, b) = s.saved_range(ch, 1, a, b).unwrap();
            s.add_mark(book, ch, 1, a, b, 0, "", w, "").unwrap();
        };
        add(&s, "hello");
        s.set_novel_rules(book, &rules(&[("Li", "Alexander"), (" Mei", "")])).unwrap();
        assert_eq!(text(&s), "😀 Alexander said hello to Alexander today.");
        add(&s, "today");
        add(&s, "exander said"); // from inside a replaced word: the whole word
        let words = |s: &Store| s.shown_marks(book).unwrap().iter().map(|m| part(&text(s), m)).collect::<Vec<_>>();
        assert_eq!(words(&s), ["Alexander said", "hello", "today"]);
        s.set_novel_rules(book, &[]).unwrap();
        assert_eq!(words(&s), ["Li said", "hello", "today"]);
        s.set_novel_rules(book, &rules(&[("hello", "hi")])).unwrap();
        assert_eq!(words(&s), ["Li said", "hi", "today"]);
        // Search finds what's on the page.
        assert_eq!(s.search_book(book, "HI to", None, 9).unwrap().len(), 1);
        assert!(s.search_book(book, "hello", None, 9).unwrap().is_empty());
    }
}
