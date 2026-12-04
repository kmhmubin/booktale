//! Plain-text processing. Grows into BloatRemover, SentenceParser, TermReplacer, ...

/// Split plain text into paragraphs.
///
/// Blank lines separate paragraphs; single line breaks inside a paragraph become spaces
/// (hard-wrapped TXT). If the text has no blank lines at all, every line is a paragraph.
// ponytail: blank-line heuristic only; TxtChapterDetector / indentation rules come with TXT import in Phase 1.
pub fn paragraphs(text: &str) -> Vec<String> {
    let text = text.strip_prefix('\u{feff}').unwrap_or(text);
    let has_blank_line = text.lines().any(|l| l.trim().is_empty());
    let mut out = Vec::new();
    let mut cur: Vec<&str> = Vec::new();
    for line in text.lines() {
        let line = line.trim();
        if !line.is_empty() {
            cur.extend(line.split_whitespace());
        }
        if (line.is_empty() || !has_blank_line) && !cur.is_empty() {
            out.push(cur.join(" "));
            cur.clear();
        }
    }
    if !cur.is_empty() {
        out.push(cur.join(" "));
    }
    out
}

/// Split a paragraph into sentences for read-aloud.
///
/// Ends a sentence after `.`, `!`, `?`, `।` (Bengali dari), `؟` (Arabic) or `…`,
/// plus any closing quotes/brackets, when followed by whitespace.
// ponytail: no abbreviation list ("Mr. Smith" splits); add one if TTS pauses sound wrong.
pub fn sentences(paragraph: &str) -> Vec<&str> {
    const ENDS: &[char] = &['.', '!', '?', '।', '؟', '…'];
    const CLOSERS: &[char] = &['"', '\'', '”', '’', ')', ']', '»'];
    let mut out = Vec::new();
    let mut start = 0;
    let mut chars = paragraph.char_indices().peekable();
    while let Some((_, c)) = chars.next() {
        if !ENDS.contains(&c) {
            continue;
        }
        while let Some(&(_, n)) = chars.peek() {
            if ENDS.contains(&n) || CLOSERS.contains(&n) {
                chars.next();
            } else {
                break;
            }
        }
        if let Some(&(j, n)) = chars.peek() {
            if n.is_whitespace() {
                out.push(paragraph[start..j].trim());
                start = j;
            }
        }
    }
    let rest = paragraph[start..].trim();
    if !rest.is_empty() {
        out.push(rest);
    }
    out.retain(|s| !s.is_empty());
    out
}

#[cfg(test)]
mod tests {
    use super::paragraphs;

    #[test]
    fn splits_on_blank_lines_and_joins_wrapped_lines() {
        let t = "\u{feff}প্রথম লাইন\r\nএকই অনুচ্ছেদ\r\n\r\n\r\nদ্বিতীয়  অনুচ্ছেদ\n\n  \n";
        assert_eq!(paragraphs(t), ["প্রথম লাইন একই অনুচ্ছেদ", "দ্বিতীয় অনুচ্ছেদ"]);
    }

    #[test]
    fn one_paragraph_per_line_when_no_blank_lines() {
        assert_eq!(paragraphs("a\nb\n c "), ["a", "b", "c"]);
    }

    #[test]
    fn whitespace_only_line_separates_paragraphs() {
        assert_eq!(paragraphs("a\n  \t\nb"), ["a", "b"]);
    }

    #[test]
    fn sentences_in_three_scripts() {
        use super::sentences;
        assert_eq!(sentences("Hi there. \"Wait!\" she said... Ok?"), ["Hi there.", "\"Wait!\"", "she said...", "Ok?"]);
        assert_eq!(sentences("আমি যাব। তুমি কি আসবে?"), ["আমি যাব।", "তুমি কি আসবে?"]);
        assert_eq!(sentences("ما اسمك؟ اسمي علي."), ["ما اسمك؟", "اسمي علي."]);
        assert_eq!(sentences("3.14 is pi"), ["3.14 is pi"]);
        assert!(sentences("  ").is_empty());
    }

    #[test]
    fn empty_input() {
        assert!(paragraphs("").is_empty());
        assert!(paragraphs("\u{feff}\n\n").is_empty());
    }
}
