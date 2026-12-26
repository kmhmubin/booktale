//! Read-aloud queue. The platform player pulls segments; the UI reads progress.

use crate::text::{paragraphs, script_language, sentences, split_long};

/// Longest piece handed to a speech engine (keeps first audio fast; under Android's input limit).
pub const MAX_SEGMENT_CHARS: usize = 300;

/// One unit of speech: a sentence, or a piece of a long one.
#[derive(Debug, PartialEq)]
pub struct Segment {
    pub text: String,
    /// BCP 47 language for the voice; empty = book default.
    pub lang: &'static str,
    /// Chapter id and reader block (paragraph) the text comes from; 0 for plain text.
    pub chapter: i64,
    pub block: u32,
    /// Where the text starts in its block, in UTF-16 units (Dart string offsets).
    pub at: u32,
}

/// Sentences of the loaded text, handed out in order to the audio engine.
#[derive(Default)]
pub struct Queue {
    segments: Vec<Segment>,
    next: usize,
    playing: Option<usize>,
}

impl Queue {
    /// Replace the queue with the sentences of `text`. Returns the segment count.
    pub fn load(&mut self, text: &str) -> usize {
        self.segments = paragraphs(text)
            .iter()
            .flat_map(|p| {
                sentences(p)
                    .into_iter()
                    .flat_map(|s| split_long(s, MAX_SEGMENT_CHARS))
                    .map(|s| Segment { text: s.to_owned(), lang: script_language(s), chapter: 0, block: 0, at: 0 })
                    .collect::<Vec<_>>()
            })
            .collect();
        self.next = 0;
        self.playing = None;
        self.segments.len()
    }

    /// Replace the queue with the sentences of reader blocks (one paragraph each). Returns, per block,
    /// the index of its first segment, so the reader can highlight the block being spoken.
    pub fn load_blocks<S: AsRef<str>>(&mut self, blocks: &[S]) -> Vec<usize> {
        self.clear();
        blocks.iter().enumerate().map(|(i, b)| self.append(0, i as u32, b.as_ref())).collect()
    }

    pub fn clear(&mut self) {
        self.segments.clear();
        self.next = 0;
        self.playing = None;
    }

    /// Add one reader block's sentences to the end. Returns the index of its first segment.
    // ponytail: listened chapters stay in memory (~50 KB each); drop old ones if hours-long sessions matter.
    pub fn append(&mut self, chapter: i64, block: u32, text: &str) -> usize {
        let first = self.segments.len();
        let (mut at, mut from) = (0, 0);
        for s in sentences(text) {
            for piece in split_long(s, MAX_SEGMENT_CHARS) {
                // Pieces are slices of `text`, in order.
                let start = piece.as_ptr() as usize - text.as_ptr() as usize;
                at += text[from..start].encode_utf16().count() as u32;
                from = start;
                self.segments.push(Segment { text: piece.to_owned(), lang: script_language(piece), chapter, block, at });
            }
        }
        first
    }

    /// Start handing out from segment `index` (listening begins mid-chapter, ±15 s). It counts as the one playing
    /// until the player reports, so the place shown moves at once and quick skips add up.
    pub fn skip_to(&mut self, index: usize) {
        self.next = index.min(self.segments.len());
        self.set_playing(index);
    }

    /// The segment about `chars` characters before (negative) or after the one playing, for ±15 s.
    pub fn seek_index(&self, chars: i64) -> usize {
        let mut i = self.playing.unwrap_or(0);
        let mut left = chars.unsigned_abs() as usize;
        while left > 0 {
            if chars < 0 {
                if i == 0 {
                    break;
                }
                i -= 1;
            } else if i + 1 >= self.segments.len() {
                break;
            } else {
                i += 1;
            }
            left = left.saturating_sub(self.segments[i].text.chars().count());
        }
        i
    }

    /// Paragraphs of `chapter` in the queue, and the place of `block` among them (1-based).
    pub fn paragraph_of(&self, chapter: i64, block: u32) -> (usize, usize) {
        let mut blocks: Vec<u32> = self.segments.iter().filter(|s| s.chapter == chapter).map(|s| s.block).collect();
        blocks.dedup();
        (blocks.iter().position(|&b| b == block).map_or(0, |p| p + 1), blocks.len())
    }

    /// Segments not yet handed to the player.
    pub fn remaining(&self) -> usize {
        self.segments.len() - self.next
    }

    pub fn segment(&self, index: usize) -> Option<&Segment> {
        self.segments.get(index)
    }

    /// Characters of `chapter` before the segment playing now, and in all (for time estimates).
    pub fn chapter_chars(&self, chapter: i64) -> (usize, usize) {
        let at = self.playing.unwrap_or(0);
        let (mut before, mut all) = (0, 0);
        for (i, s) in self.segments.iter().enumerate().filter(|(_, s)| s.chapter == chapter) {
            let n = s.text.chars().count();
            all += n;
            if i < at {
                before += n;
            }
        }
        (before, all)
    }

    /// Next segment to synthesize, with its index.
    pub fn next_segment(&mut self) -> Option<(usize, &Segment)> {
        let i = self.next;
        let s = self.segments.get(i)?;
        self.next += 1;
        Some((i, s))
    }

    /// The player reports which segment is audible now.
    pub fn set_playing(&mut self, index: usize) {
        if index < self.segments.len() {
            self.playing = Some(index);
        }
    }

    /// (segment playing now, total segments)
    pub fn progress(&self) -> (Option<usize>, usize) {
        (self.playing, self.segments.len())
    }
}

#[cfg(test)]
mod tests {
    use super::Queue;

    #[test]
    fn hands_out_sentences_in_order_and_tracks_progress() {
        let mut q = Queue::default();
        assert_eq!(q.load("One. Two!\n\nThree?"), 3);
        assert_eq!(q.next_segment().map(|(i, s)| (i, s.text.as_str())), Some((0, "One.")));
        assert_eq!(q.next_segment().map(|(i, s)| (i, s.text.as_str())), Some((1, "Two!")));
        q.set_playing(1);
        q.set_playing(99); // ignored
        assert_eq!(q.progress(), (Some(1), 3));
        assert_eq!(q.next_segment().map(|(i, s)| (i, s.text.as_str())), Some((2, "Three?")));
        assert_eq!(q.next_segment(), None);
        assert_eq!(q.load(""), 0);
        assert_eq!(q.progress(), (None, 0));
    }

    #[test]
    fn seek_moves_by_characters_and_paragraphs_count() {
        let mut q = Queue::default();
        for (i, t) in ["Aaaaaaaaaa. Bbbbbbbbbb.", "Cccccccccc.", "Dddddddddd."].iter().enumerate() {
            q.append(7, i as u32 * 2, t);
        }
        q.set_playing(2);
        assert_eq!(q.seek_index(-15), 0);
        assert_eq!(q.seek_index(-5), 1);
        assert_eq!(q.seek_index(100), 3);
        assert_eq!(q.paragraph_of(7, 2), (2, 3));
        q.skip_to(1);
        assert_eq!(q.progress().0, Some(1));
        assert_eq!(q.next_segment().map(|(i, _)| i), Some(1), "numbered by place in the queue, not since the skip");
    }

    #[test]
    fn load_blocks_maps_blocks_to_first_segments() {
        let mut q = Queue::default();
        assert_eq!(q.load_blocks(&["One. Two.", "Three.", "", "Four! Five?"]), [0, 2, 3, 3]);
        assert_eq!(q.progress(), (None, 5));
        assert_eq!(q.next_segment().map(|(i, s)| (i, s.text.as_str())), Some((0, "One.")));
    }

    #[test]
    fn segments_know_where_they_start_in_their_block() {
        let mut q = Queue::default();
        let text = format!(" “Hé 😀!”  আমি যাব। {}. End.", "word, ".repeat(200));
        q.append(1, 0, &text);
        let units: Vec<u16> = text.encode_utf16().collect();
        assert!(q.progress().1 > 5);
        while let Some((_, s)) = q.next_segment() {
            let want: Vec<u16> = s.text.encode_utf16().collect();
            assert_eq!(units[s.at as usize..][..want.len()], want);
        }
    }

    #[test]
    fn long_sentences_are_split_and_segments_tagged_with_language() {
        let mut q = Queue::default();
        let long = format!("{}.", "word ".repeat(1200));
        let n = q.load(&format!("Short. {long}\n\nআমি যাব।"));
        assert!(n > 20);
        let mut langs = Vec::new();
        while let Some((_, s)) = q.next_segment() {
            assert!(s.text.chars().count() <= super::MAX_SEGMENT_CHARS);
            langs.push(s.lang);
        }
        assert_eq!(langs.first(), Some(&""));
        assert_eq!(langs.last(), Some(&"bn"));
    }
}
