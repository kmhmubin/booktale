/// Split chapter text into paragraphs off the UI thread.
// ponytail: plain strings for the Phase 0.5 scroll spike; becomes ChapterSlice/ReaderBlock in Phase 1.
pub fn paragraphs(text: String) -> Vec<String> {
    bt_core::text::paragraphs(&text)
}
