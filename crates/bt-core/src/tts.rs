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
                    .map(|s| Segment { text: s.to_owned(), lang: script_language(s) })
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
        let mut starts = Vec::with_capacity(blocks.len());
        self.segments.clear();
        for b in blocks {
            starts.push(self.segments.len());
            for s in sentences(b.as_ref()) {
                for piece in split_long(s, MAX_SEGMENT_CHARS) {
                    self.segments.push(Segment { text: piece.to_owned(), lang: script_language(piece) });
                }
            }
        }
        self.next = 0;
        self.playing = None;
        starts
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
    fn load_blocks_maps_blocks_to_first_segments() {
        let mut q = Queue::default();
        assert_eq!(q.load_blocks(&["One. Two.", "Three.", "", "Four! Five?"]), [0, 2, 3, 3]);
        assert_eq!(q.progress(), (None, 5));
        assert_eq!(q.next_segment().map(|(i, s)| (i, s.text.as_str())), Some((0, "One.")));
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
