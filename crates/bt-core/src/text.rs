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

/// Break `sentence` into pieces of at most `max_chars` characters for speech engines
/// (Android TTS rejects ~4,000+ chars; long pieces also delay the first audio).
/// Prefers a clause break (`,` `;` `:` `،` `—`), then a space, then a hard cut.
pub fn split_long(sentence: &str, max_chars: usize) -> Vec<&str> {
    let mut out = Vec::new();
    let mut rest = sentence.trim();
    while rest.chars().count() > max_chars {
        let limit = rest.char_indices().nth(max_chars).map_or(rest.len(), |(i, _)| i);
        let head = &rest[..limit];
        let cut = head
            .rfind([',', ';', ':', '،', '—'])
            .map(|i| i + head[i..].chars().next().map_or(1, char::len_utf8))
            .or_else(|| head.rfind(char::is_whitespace))
            .filter(|&i| i > 0)
            .unwrap_or(limit);
        out.push(rest[..cut].trim());
        rest = rest[cut..].trim_start();
    }
    if !rest.is_empty() {
        out.push(rest);
    }
    out
}

/// Language of the dominant script in `text`, as a BCP 47 tag the speech engine can use.
/// Empty when the script does not pick a language (Latin etc.: use the book's language).
// ponytail: script-based only (Bengali, Arabic); a real language detector comes with multi-language books.
pub fn script_language(text: &str) -> &'static str {
    let (mut bn, mut ar, mut other) = (0usize, 0usize, 0usize);
    for c in text.chars().filter(|c| c.is_alphabetic()) {
        match c as u32 {
            0x0980..=0x09FF => bn += 1,
            0x0600..=0x06FF | 0x0750..=0x077F | 0x08A0..=0x08FF | 0xFB50..=0xFDFF | 0xFE70..=0xFEFF => ar += 1,
            _ => other += 1,
        }
    }
    if bn > ar && bn > other {
        "bn"
    } else if ar > bn && ar > other {
        "ar"
    } else {
        ""
    }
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
    fn split_long_prefers_clause_then_space_then_hard_cut() {
        use super::split_long;
        assert_eq!(split_long("short", 10), ["short"]);
        assert_eq!(split_long("aaa bbb, ccc ddd", 10), ["aaa bbb,", "ccc ddd"]);
        assert_eq!(split_long("aaaa bbbb cccc", 10), ["aaaa bbbb", "cccc"]);
        assert_eq!(split_long("abcdefghijkl", 5), ["abcde", "fghij", "kl"]);
        let long = "শব্দ ".repeat(500);
        let parts = split_long(&long, 300);
        assert!(parts.iter().all(|p| p.chars().count() <= 300));
        assert_eq!(parts.join(" ").split_whitespace().count(), 500);
    }

    #[test]
    fn script_language_picks_dominant_script() {
        use super::script_language;
        assert_eq!(script_language("আমি বাংলায় গান গাই"), "bn");
        assert_eq!(script_language("مرحبا بالعالم"), "ar");
        assert_eq!(script_language("Hello world"), "");
        assert_eq!(script_language("Hello বাংলা"), ""); // tie: no strong signal
        assert_eq!(script_language("12 34 !"), "");
    }

    #[test]
    fn empty_input() {
        assert!(paragraphs("").is_empty());
        assert!(paragraphs("\u{feff}\n\n").is_empty());
    }
}
