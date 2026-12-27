# PDF support

Approved by the user in chat on 2026-12-27: original pages first, Read as Text second, both in this change.

## What
- A PDF joins the library like an EPUB (picker, Booktale/Local). Page one is its cover.
- It opens as **Original Pages**: zoom, contents, search, selecting and copying text, links, page or scroll mode,
  page colours (Original by default, Paper, Dark). The page is remembered.
- **Read as Text** opens the same book in the normal reader, so fonts, voice, notes and AI work. Page numbers and
  repeated headers go, broken lines are joined. Hidden when the file has no usable text (scans).
- A locked PDF asks for its password once, at import; an unlocked copy is kept in the app's private storage.

## Not included
OCR, PDF editing, highlights on original pages, pictures in Read as Text.

## Approaches
- **pdfrx (PDFium), pages plus text** — chosen: native drawing in Flutter, MIT, works on iOS later.
- pdf.js in a WebView (what Readest does): a browser inside the reader, just for PDF.
- Text only: would lose scans, tables and layout.

## How
- PDFium lives in Dart. At import, Dart reads outline and text lines with their boxes, page by page, off the UI thread.
  Rust (`bt-core/src/formats/pdf.rs`) turns them into the usual chapters of `ReaderBlock`s. Everything after import
  (progress, stats, search, voice, sync) is the same as for other books.
- `pdf_books` holds page count, whether there is text, which view was last used, the exact page, and for each page
  the (chapter, paragraph) it starts at. Progress stays in `reading_progress`, so both views share one place.
- Chapters: the PDF's outline; else "Chapter 1"-style headings in the text; else ranges of 20 pages.
- The file is hashed and copied as a stream: a 500 MB PDF must not be loaded into memory.

## Must hold
- Damaged, empty, locked, scanned, huge (2,000+ pages), and mixed-size files: a clear message or a working book, never a crash.
- Entry-level phone (RMX3501): no dropped-frame scrolling, bounded page-image memory.

## Big files (user, 2026-12-27: importing, opening and reading must be very fast)
Two phases. **Import** moves and hashes the file, reads the contents list and draws the cover: the book can be opened at
once. **Text** is read in the background afterwards (`pdf_books.state`: 0 waiting, 1 text ready, 2 no usable text) and
picks up again if the app was closed. Read as Text shows progress if tapped before it is ready.

## Measured (RMX3501, 4 GB, profile build, 2026-12-27)

- Import: 437 MB / 400 pages 1.2 s; 5,000 pages 0.2 s; a locked 77 MB file 4.8 s (it is saved unlocked).
- Open: first pages drawn in 0.2–0.4 s at any size; 1.8–3.4 s when each page is a 35-megapixel scan.
- Flings: no late frames, also while another PDF's text is being read.
- Memory: an open PDF keeps every picture it has shown. Text reading samples 24 pages and skips scans, and reopens the
  file every 64 MB; the viewer reopens on the same spot after 64 MB, once the page is still. Going through all 400
  pages peaks at 586 MB instead of 892.
- PDFium adds 6.6 MB per ABI.

## Known limits

- No pictures in Read as Text, no OCR, no highlights on the original pages.
- Search on original pages is off above 300 MB (it would go through the whole file).
- Right-to-left text is rebuilt from where the letters stand; a two-column right-to-left page comes out as one column,
  and a font that draws dots apart from their letters can lose or gain a space.
- Bengali in legacy (Bijoy) fonts reads as gibberish.
- Before a public release: PDFium's bundled third-party licence texts are named in NOTICE but not included in full.
