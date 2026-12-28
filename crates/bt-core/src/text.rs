//! Plain-text processing. Grows into BloatRemover, SentenceParser, TermReplacer, ...

use std::ops::Range;

/// Decode a text file's bytes to a `String` with `\n` line endings.
///
/// BOM (UTF-8/16) wins, then UTF-16 told by its zero bytes, then valid UTF-8, then a guess (chardetng: legacy
/// code pages such as Windows-1252, GBK, Shift_JIS).
pub fn decode(bytes: &[u8]) -> String {
    decode_as(bytes, None).0
}

/// The encoding [decode] would use, by its WHATWG name ("UTF-8", "GBK", "EUC-KR", "windows-1251"…).
pub fn detect_encoding(bytes: &[u8]) -> &'static encoding_rs::Encoding {
    if let Some((enc, _)) = encoding_rs::Encoding::for_bom(bytes) {
        enc
    } else if let Some(enc) = utf16_without_bom(bytes) {
        enc
    } else if std::str::from_utf8(bytes).is_ok() {
        encoding_rs::UTF_8
    } else {
        let mut det = chardetng::EncodingDetector::new(chardetng::Iso2022JpDetection::Deny);
        det.feed(bytes, true);
        det.guess(None, chardetng::Utf8Detection::Allow)
    }
}

/// UTF-16 saved without a BOM: text has no zero bytes, but UTF-16 puts one beside every Latin letter, space and
/// line break. Mostly zeros at odd places is little-endian, at even places big-endian.
fn utf16_without_bom(bytes: &[u8]) -> Option<&'static encoding_rs::Encoding> {
    let sample = &bytes[..bytes.len().min(4096) & !1];
    let pairs = sample.len() / 2;
    if pairs < 2 {
        return None;
    }
    let (even, odd) = sample.chunks_exact(2).fold((0, 0), |(e, o), p| (e + (p[0] == 0) as usize, o + (p[1] == 0) as usize));
    match (even * 3 > pairs, odd * 3 > pairs) {
        (false, true) if even * 20 < pairs => Some(encoding_rs::UTF_16LE),
        (true, false) if odd * 20 < pairs => Some(encoding_rs::UTF_16BE),
        _ => None,
    }
}

/// Decode with the named encoding (Figma 1.52 Text encoding), or the detected one when `label` is None or
/// unknown. Returns the text and the encoding used.
pub fn decode_as(bytes: &[u8], label: Option<&str>) -> (String, &'static encoding_rs::Encoding) {
    let (bytes, bom_enc) = match encoding_rs::Encoding::for_bom(bytes) {
        Some((enc, len)) => (&bytes[len..], Some(enc)),
        None => (bytes, None),
    };
    let enc = label
        .and_then(|l| encoding_rs::Encoding::for_label(l.as_bytes()))
        .or(bom_enc)
        .unwrap_or_else(|| detect_encoding(bytes));
    let text = enc.decode_without_bom_handling(bytes).0.into_owned();
    // Copied only when it must be: a file can be tens of MB.
    (if text.contains('\r') { text.replace("\r\n", "\n").replace('\r', "\n") } else { text }, enc)
}

/// Lines at most this long, three or more in a block, are kept as separate paragraphs
/// (tables of contents, lists, verse) instead of being joined as hard-wrapped prose.
const SHORT_LINE: usize = 45;

/// Split plain text into paragraphs.
///
/// Blank lines separate paragraphs; single line breaks inside a paragraph become spaces
/// (hard-wrapped TXT), except in blocks of 3+ short lines (lists). If the text has no
/// blank lines at all, every line is a paragraph.
pub fn paragraphs(text: &str) -> Vec<String> {
    fn flush(block: &mut Vec<&str>, out: &mut Vec<String>) {
        let join = |lines: &[&str]| lines.iter().flat_map(|l| l.split_whitespace()).collect::<Vec<_>>().join(" ");
        if block.len() >= 3 && block.iter().all(|l| l.chars().count() <= SHORT_LINE) {
            out.extend(block.iter().map(|l| join(&[l])));
        } else if !block.is_empty() {
            out.push(join(block));
        }
        block.clear();
    }
    let text = text.strip_prefix('\u{feff}').unwrap_or(text);
    let has_blank_line = text.lines().any(|l| l.trim().is_empty());
    let mut out = Vec::new();
    let mut block = Vec::new();
    for line in text.lines() {
        let line = line.trim();
        if !line.is_empty() {
            block.push(line);
        }
        if line.is_empty() || !has_blank_line {
            flush(&mut block, &mut out);
        }
    }
    flush(&mut block, &mut out);
    out
}

/// Byte ranges of `paragraph` cut into pieces of at most `max_chars` characters,
/// at sentence ends where possible (else clause, space, hard cut). Ranges are trimmed,
/// in order, and cover every word. Long paragraphs stall Flutter layout (spec §9.2).
#[allow(clippy::single_range_in_vec_init)] // one whole-paragraph range, not a range of indices
pub fn chunk_ranges(paragraph: &str, max_chars: usize) -> Vec<Range<usize>> {
    if paragraph.chars().count() <= max_chars {
        return vec![0..paragraph.len()];
    }
    let base = paragraph.as_ptr() as usize;
    let mut out: Vec<Range<usize>> = Vec::new();
    let mut cur: Option<Range<usize>> = None;
    for sentence in sentences(paragraph) {
        for piece in split_long(sentence, max_chars) {
            let start = piece.as_ptr() as usize - base;
            let r = start..start + piece.len();
            cur = match cur {
                Some(c) if paragraph[c.start..r.end].chars().count() <= max_chars => Some(c.start..r.end),
                Some(c) => {
                    out.push(c);
                    Some(r)
                }
                None => Some(r),
            };
        }
    }
    out.extend(cur);
    out
}

/// Split a paragraph into sentences for read-aloud.
///
/// Ends a sentence after `.`, `!`, `?`, `।` (Bengali dari), `؟` (Arabic) or `…`,
/// plus any closing quotes/brackets, when followed by whitespace.
/// A full stop after a title ("Mr.", "Dr.") or an initial ("J.") doesn't end the sentence.
pub fn sentences(paragraph: &str) -> Vec<&str> {
    const TITLES: &[&str] = &["Mr", "Mrs", "Ms", "Dr", "St", "Jr", "Sr", "Prof", "Mt", "vs"];
    const ENDS: &[char] = &['.', '!', '?', '।', '؟', '…'];
    const CLOSERS: &[char] = &['"', '\'', '”', '’', ')', ']', '»'];
    let mut out = Vec::new();
    let mut start = 0;
    let mut chars = paragraph.char_indices().peekable();
    while let Some((i, c)) = chars.next() {
        if !ENDS.contains(&c) {
            continue;
        }
        if c == '.' {
            let word = paragraph[start..i].rsplit(|ch: char| ch.is_whitespace() || ch == '"' || ch == '“').next();
            let initial = word.is_some_and(|w| w.chars().count() == 1 && w.chars().all(char::is_uppercase));
            if initial || word.is_some_and(|w| TITLES.contains(&w)) {
                continue;
            }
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
        assert_eq!(sentences("Mr. Smith met Dr. J. Watson. Then he left."), ["Mr. Smith met Dr. J. Watson.", "Then he left."]);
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
    fn short_line_blocks_stay_separate() {
        let toc = "Contents\n\nChapter I. Down the Rabbit-Hole\nChapter II. The Pool of Tears\nChapter III. A Caucus-Race\n\nAlice was beginning to get very tired of sitting by her sister on the bank,\nand of having nothing to do.";
        assert_eq!(
            paragraphs(toc),
            [
                "Contents",
                "Chapter I. Down the Rabbit-Hole",
                "Chapter II. The Pool of Tears",
                "Chapter III. A Caucus-Race",
                "Alice was beginning to get very tired of sitting by her sister on the bank, and of having nothing to do."
            ]
        );
    }

    #[test]
    fn decode_handles_bom_utf8_and_legacy() {
        use super::decode;
        assert_eq!(decode(b"\xef\xbb\xbfhi\r\nthere\r"), "hi\nthere\n");
        assert_eq!(decode(&[0xff, 0xfe, b'h', 0, b'i', 0]), "hi");
        // UTF-16 without a BOM, both byte orders.
        let le: Vec<u8> = "Chapter 1\nIt began.".encode_utf16().flat_map(u16::to_le_bytes).collect();
        let be: Vec<u8> = "Chapter 1\nIt began.".encode_utf16().flat_map(u16::to_be_bytes).collect();
        assert_eq!(decode(&le), "Chapter 1\nIt began.");
        assert_eq!(decode(&be), "Chapter 1\nIt began.");
        assert_eq!(decode("আমি\r\n".as_bytes()), "আমি\n");
        // Windows-1252: "café" with é = 0xE9
        assert_eq!(decode(b"caf\xe9 au lait, tr\xe8s bien"), "café au lait, très bien");
    }

    #[test]
    fn chunks_cover_text_within_limit() {
        use super::chunk_ranges;
        assert_eq!(chunk_ranges("short one.", 800), vec![0..10]);
        let p = "এটি একটি বাক্য। ".repeat(200);
        let p = p.trim();
        let ranges = chunk_ranges(p, 100);
        assert!(ranges.len() > 1);
        assert!(ranges.iter().all(|r| p[r.clone()].chars().count() <= 100));
        assert!(ranges.iter().all(|r| p[r.clone()].ends_with('।'))); // cut at sentence ends
        let rejoined: Vec<&str> = ranges.iter().flat_map(|r| p[r.clone()].split_whitespace()).collect();
        assert_eq!(rejoined, p.split_whitespace().collect::<Vec<_>>());
        assert!(ranges.windows(2).all(|w| w[0].end <= w[1].start));
        let one_word = "x".repeat(250);
        assert_eq!(chunk_ranges(&one_word, 100), [0..100, 100..200, 200..250]);
    }

    #[test]
    fn empty_input() {
        assert!(paragraphs("").is_empty());
        assert!(paragraphs("\u{feff}\n\n").is_empty());
    }
}
