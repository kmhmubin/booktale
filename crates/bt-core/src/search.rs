//! Search in a book (Figma 3.19–3.21): case-insensitive, over the same blocks the reader shows, so a hit's
//! block index and offsets point straight into the reader. Offsets are UTF-16 code units (Flutter's unit).

use regex::RegexBuilder;

use crate::model::ReaderBlock;
use crate::storage::{Result, Store};

#[derive(Debug, Clone, PartialEq)]
pub struct SearchHit {
    pub chapter_id: i64,
    pub chapter_index: u32,
    /// Index into the chapter's reader blocks.
    pub block: u32,
    pub heading: bool,
    /// The whole block's text; `start..end` is the match in it.
    pub text: String,
    pub start: u32,
    pub end: u32,
}

fn utf16(s: &str) -> u32 {
    s.encode_utf16().count() as u32
}

impl Store {
    /// Matches of `query` in one chapter, or in every downloaded chapter of the book when `chapter_id` is
    /// `None`, in reading order. At most `limit` hits.
    pub fn search_book(&self, book_id: i64, query: &str, chapter_id: Option<i64>, limit: usize) -> Result<Vec<SearchHit>> {
        let query = query.trim();
        if query.is_empty() {
            return Ok(Vec::new());
        }
        let re = RegexBuilder::new(&regex::escape(query)).case_insensitive(true).build().expect("escaped pattern");
        let chapters: Vec<(i64, u32)> = {
            let mut st = self.conn.prepare(
                "SELECT id, chapter_index FROM chapters WHERE book_id = ?1 AND content_rel_path IS NOT NULL
                   AND (?2 IS NULL OR id = ?2) ORDER BY chapter_index",
            )?;
            st.query_map(rusqlite::params![book_id, chapter_id], |r| Ok((r.get(0)?, r.get(1)?)))?
                .collect::<rusqlite::Result<_>>()?
        };
        let hide = self.reader_settings()?.hide_bloat;
        let rules = self.rules(book_id)?;
        let mut hits = Vec::new();
        for (id, index) in chapters {
            let mut blocks = self.chapter_blocks(id)?;
            // What the reader hides can't be jumped to.
            let hidden = if hide { crate::bloat::flags(&blocks, &self.chapter_title(id)?) } else { Vec::new() };
            rules.apply(&mut blocks);
            for (b, block) in blocks.into_iter().enumerate() {
                if hidden.get(b) == Some(&true) {
                    continue;
                }
                let (heading, text) = match block {
                    ReaderBlock::Heading { text } => (true, text),
                    ReaderBlock::Paragraph { text, .. } => (false, text),
                    ReaderBlock::Image { .. } => continue,
                };
                for m in re.find_iter(&text) {
                    let start = utf16(&text[..m.start()]);
                    let end = start + utf16(m.as_str());
                    hits.push(SearchHit { chapter_id: id, chapter_index: index, block: b as u32, heading, text: text.clone(), start, end });
                    if hits.len() >= limit {
                        return Ok(hits);
                    }
                }
            }
        }
        Ok(hits)
    }
}

#[cfg(test)]
mod tests {
    use crate::storage::Store;

    #[test]
    fn finds_matches_case_insensitive_with_utf16_offsets() {
        let dir = tempfile::tempdir().unwrap();
        let mut store = Store::open(dir.path()).unwrap();
        let txt = "Chapter 1\n\n“Father,” he said. His father’s hands.\n\nChapter 2\n\nNo one here.\n\nFATHER again.\n";
        let id = store.import_bytes("t.txt", txt.as_bytes()).unwrap();
        let ch = store.chapters(id).unwrap();

        let all = store.search_book(id, "father", None, 100).unwrap();
        assert_eq!(all.len(), 3);
        let first = &all[0];
        let units: Vec<u16> = first.text.encode_utf16().collect();
        assert_eq!(String::from_utf16(&units[first.start as usize..first.end as usize]).unwrap(), "Father");
        assert_eq!(all[2].chapter_index, 1);

        assert_eq!(store.search_book(id, "father", Some(ch[0].id), 100).unwrap().len(), 2);
        assert_eq!(store.search_book(id, "father", None, 1).unwrap().len(), 1);
        assert!(store.search_book(id, "  ", None, 100).unwrap().is_empty());

        // Credits hidden in the reader aren't found; the highlight offsets of the rest don't move.
        let id = store.import_bytes("c.txt", "Chapter 1\n\nTranslator: Ann\n\nAnn slept.\n".as_bytes()).unwrap();
        let blocks = |s: &Store| s.search_book(id, "ann", None, 9).unwrap().iter().map(|h| h.block).collect::<Vec<_>>();
        assert_eq!(blocks(&store), [1, 2]);
        let r = crate::settings::ReaderSettings { hide_bloat: true, ..Default::default() };
        store.set_reader_settings(r).unwrap();
        assert_eq!(blocks(&store), [2]);
    }
}
