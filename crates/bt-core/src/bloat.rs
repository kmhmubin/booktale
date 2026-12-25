//! Hide Repeated Titles & Credits (Kothagolp's "Remove Bloat"): finds the chapter title repeated inside the text and
//! translator / editor credit lines. Whole paragraphs only, and only near a chapter's start or end, so a credit word
//! in the story is safe. Paragraphs are flagged, never deleted: positions, highlights and notes count paragraphs.

use std::sync::LazyLock;

use regex::Regex;

use crate::model::ReaderBlock;

/// The title is looked for in this many blocks from the start, credits in this many from either end.
const TITLE_BLOCKS: usize = 6;
const CREDIT_BLOCKS: usize = 8;
const MAX_TITLE: usize = 120;
/// "Chapter 12 …" without the source's own title: longer than this is prose.
const MAX_HEADING: usize = 80;
const MAX_CREDIT: usize = 160;

/// "Translator: X", "Translator/Editor: X", "[TL & ED: Z]". Translator's notes ("T/N: …") explain the story and stay,
/// and a bare "Ed:" or "PR:" may be someone speaking, so short forms only count after another role.
static CREDIT: LazyLock<Regex> = LazyLock::new(|| {
    let role = r"translators?|translated by|translation|editors?|edited by|proofreaders?|proofread by|proofer|quality checkers?|quality check|qc|tl|tlc|raw providers?|raws?|typesetters?|schedulers?|sponsors?|sponsored by";
    Regex::new(&format!(r#"(?i)^\s*[\[({{\-–—~*_•>«"']*\s*(?:{role})(?:\s*[/&+,]\s*(?:{role}|ed|pr))*\s*[:：]"#)).expect("credit pattern")
});

/// "Chapter 12", "Ch. 12 - Title", "Episode 3: Title".
static HEADING: LazyLock<Regex> =
    LazyLock::new(|| Regex::new(r"(?i)^\s*(?:chapter|ch\.?|episode|ep\.?)\s*\d+(?:\s*[:.\-–—~|,].*)?\s*$").expect("heading pattern"));

static PREFIX: LazyLock<Regex> =
    LazyLock::new(|| Regex::new(r"^(?:chapter|ch\.?|episode|ep\.?)\s*\d+\s*[:.\-–—~|,]?\s*").expect("prefix pattern"));

fn normal(s: &str) -> String {
    s.to_lowercase().split_whitespace().collect::<Vec<_>>().join(" ")
}

/// For each block, whether it is a repeated title or a credit line. The first block is kept when it is a heading: the
/// reader shows it as the chapter's title.
pub fn flags(blocks: &[ReaderBlock], title: &str) -> Vec<bool> {
    let title = normal(title);
    let core = PREFIX.replace(&title, "").into_owned();
    blocks
        .iter()
        .enumerate()
        .map(|(i, b)| {
            let (heading, text) = match b {
                ReaderBlock::Heading { text } => (true, text.trim()),
                ReaderBlock::Paragraph { text, .. } => (false, text.trim()),
                ReaderBlock::Image { .. } => return false,
            };
            if heading && i == 0 {
                return false;
            }
            let len = text.chars().count();
            if i < TITLE_BLOCKS && len <= MAX_TITLE {
                let t = normal(text);
                if t == title && !t.is_empty()
                    || !core.is_empty() && PREFIX.replace(&t, "") == core.as_str()
                    || (heading || len <= MAX_HEADING) && HEADING.is_match(text)
                {
                    return true;
                }
            }
            (i < CREDIT_BLOCKS || i + CREDIT_BLOCKS >= blocks.len()) && len <= MAX_CREDIT && CREDIT.is_match(text)
        })
        .collect()
}

#[cfg(test)]
mod tests {
    use super::*;

    fn p(text: &str) -> ReaderBlock {
        ReaderBlock::Paragraph { text: text.into(), original_start: 0, original_end: 0 }
    }

    fn hidden(texts: &[&str], title: &str) -> Vec<usize> {
        let blocks: Vec<_> = texts.iter().map(|t| p(t)).collect();
        flags(&blocks, title).iter().enumerate().filter_map(|(i, &f)| f.then_some(i)).collect()
    }

    #[test]
    fn repeated_titles_and_credits() {
        let t = ["Chapter 12 - The  Storm", "The Storm", "Translator: Ann", "[Translator/Editor: Ann, Bo]", "Rain fell.", "TL & ED: Cy"];
        assert_eq!(hidden(&t, "Chapter 12: The Storm"), [0, 1, 2, 3, 5]);
        assert_eq!(hidden(&["Episode 3", "Rain fell."], "Prologue"), [0], "any chapter heading");
    }

    #[test]
    fn prose_and_notes_stay() {
        let t = [
            "Chapter 12 of his life began that day.",
            "The translator: a small man, tired.",
            "Ed: we should go.",
            "T/N: a jin is half a kilo.",
            "\"Editors are cruel,\" she said.",
        ];
        assert_eq!(hidden(&t, "Chapter 12"), [] as [usize; 0]);
        let mut long = vec!["Rain fell."; 30];
        long[15] = "Translator: he pointed at the machine.";
        assert_eq!(hidden(&long, "A"), [] as [usize; 0], "mid-chapter");
    }

    #[test]
    fn opening_heading_is_the_title() {
        let h = |t: &str| ReaderBlock::Heading { text: t.into() };
        let blocks = [h("Chapter 1"), h("Chapter 1"), p("Rain fell."), ReaderBlock::Image { path: "a".into() }];
        assert_eq!(flags(&blocks, "Chapter 1"), [false, true, false, false]);
    }
}
