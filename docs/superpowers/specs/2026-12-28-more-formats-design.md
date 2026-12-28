# FB2, MOBI, AZW3 and DjVu

Asked for on 2026-12-27: the formats most used after EPUB and PDF, "without any problem at all", big files included.
PDF has its own document (2026-12-27-pdf-support-design.md).

## What
- FB2 (also zipped), MOBI, AZW (shown as AZW3) and AZW3 become ordinary books: chapters, pictures, cover, notes,
  themes, search, read aloud. DjVu is shown page by page in the PDF reader, with its words, contents and links.
- Every way in takes them: the file picker, Booktale/Local, catalogues (OPDS), Drive and WebDAV places, backup folders.
- The picker shows every file, since Android has no type for FB2 or AZW3. The kind is told by the file's bytes, not
  its name; anything else is refused with one plain sentence.
- Books with Amazon's copy protection are refused with a message. Booktale does not remove protection.

## How
- `bt-core/src/import.rs`: a file is read piece by piece into a temporary folder without holding the library, pictures
  made smaller on three threads, HTML read and chapters packed on all cores. Adding it is then renames and rows.
- The Rust log is set to warnings: the HTML parser's own log lines, sent to logcat, had made reading a book in the app
  some 15 times slower on a phone.
- Files are synced once per book (`sync`), not one by one: an fsync per chapter was over half the time of a long book on a computer.
- `formats/fb2.rs` and `formats/mobi.rs` are our own (roxmltree, and the public MOBI notes). No GPL or AGPL code.
- DjVu: `djvu-rs` (MIT, no C code), pinned to one version. `reader/djvu.dart` gives its pages to pdfrx's viewer as a
  `PdfDocument`.
- When a catalogue offers a book in several formats: EPUB, AZW3, MOBI, FB2, PDF, DjVu, TXT.

## EPUB versions
EPUB 2.0 to 3.3: NCX and nav contents, WebP, AVIF and SVG pictures, MathML (its words), picture-only books, author roles.
Also files other programs accept though they are wrong: no container.xml, wrong case or backslashes in paths, `&nbsp;`.

## Known limits
- Fixed-layout EPUB shows its pictures and words, not the page's exact layout. No scripts, audio or video.
- MathML without alttext is shown as its characters, not as a set formula.
- HUFF/CDIC MOBI is covered by unit tests and samples, not by a big file.
- Dark mode leaves DjVu pages that are only a picture as they are.
- AVIF pictures are drawn by Android. 4:2:0 is right; raw RGB ones came out with wrong colours on the test phone, and
  4:4:4 was not looked at.
- Booktale/Local with the new kinds is tested in Rust only: the test phone has no folder picked.
- CBZ, HTML and Markdown are not done.

## Measured (RMX3501, 4 GB, profile build, 2026-12-28)
| File | Added in |
| --- | --- |
| EPUB, 422 MB, 1,000 pictures | 7.5 s |
| EPUB, 5,000 chapters | 3.8 s (was 35 s) |
| MOBI, 185 MB, 3,000 chapters | 4.2 s (was 14 s) |
| FB2, 124 MB | 2.7 s |
| TXT, 32 MB | 2.8 s |
| DjVu, 356 MB, 3,000 pages | 0.9 s |

They open in 0.05 to 0.12 s, DjVu in 0.7 s. The library answers meanwhile; its longest wait was 1.3 s, once, as the
5,000 chapters go in.

## Checks
`tools/make_test_books.py` makes the files, `ui/integration_test/formats_test.dart` runs them on a phone.
