# Bookshelf layout

Library gets a fourth layout beside Grid, Compact and List: books stand on wooden shelves showing their spines, and one
book on each shelf is turned to show its cover. Approved by the user from a clickable prototype on 2026-12-27
("love this polished. please build it on our app"). Grid stays the default.

## What it does

- ••• › **Shelf** switches to it (`layout: "bookshelf"`). Sort By, Show, shelf chips, Hidden Shelf, Select and Cover
  Size (which scales the books) work as in the other layouts. Unread Badge: Off hides the unread count in the caption.
- Tap a spine: the book turns to its cover. Tap a turned book: it opens, as a cover in Grid does. The button under the
  shelf goes straight to the reader. Touch and hold: the cover menu. Slide along a shelf: books lift under the finger,
  the caption names them, and letting go turns the last one.
- The ribbon hangs down the spine by the share read: the reading position over the chapters, the full spine once
  nothing is unread. No ribbon on a book not started, and none on a turned book, where the caption gives the numbers.
- Reduce Motion and E-ink: books turn at once, with no movement. TalkBack reads each book with its progress.

## How it is drawn

- `spines.dart` draws each spine once from its own cover (colours down the cover's left edge, where a jacket folds) under
  a light-and-weave texture for its binding, and keeps it as an image. Binding, height, lettering and ornament come from
  the title, so a book always looks the same. Thickness follows the chapter count.
- The colours are saved in the cache folder, so covers aren't fetched again just to draw spines.
- Rust reads those colours (`cover_pixels`). Reading pixels back from a drawn `ui.Image` gave 72 of 154 spines another
  book's colour, or black, on the test phone. Covers it can't decode (SVG) get the book's plain tone.
- The book turned at first is the first, middle or last on its shelf, by turns, so wide shelves look balanced too.
- `bookshelf.dart` paints a whole shelf in one painter. A book is four flat pictures placed by one perspective matrix; no
  3D models. Shelves are packed once per list, so whichever book turns, its shelf still fits.
- Textures: `tools/shelf_textures.py` writes `ui/assets/shelf`.
- The turn swings about 3% past and settles. This is the one exception to "nothing bounces" in the motion system; the
  user approved it in the prototype.

## Not included

- Automatic shelves (Reading Now, New Chapters…) and a dense wall for very large libraries: discussed, not decided.
- Ornaments matched to a novel's genre: the library list doesn't carry genres.
