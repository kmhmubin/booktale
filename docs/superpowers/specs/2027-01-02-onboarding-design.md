# First launch for a reader of your own books

Asked for on 2027-01-02. Pictures: `mockups/v15-onboarding-final.html` (and `.png`), next to the repository, not in it.

## Why
Booktale is now presented as a personal reader for books people already have. Repositories and web catalogues come
second. The first launch still asks about sources, genres, other apps and backup before anyone sees a book. It should
get a person's own books onto the shelf and ask for little else.

**Goals:** own books in the library within three steps; Android is asked for something only after the page has said what
it is for; every step can be passed.

**Not part of this:** reading books in place without copying, watching several folders, finding an old backup in the
chosen folder by itself, new screens for importing from other apps, iOS folder access.

**Would make it a failure:** taking in files nobody wanted, bringing back a book that was removed, or scanning the
folder of someone who already uses Booktale without them asking.

## Approaches
1. **One page, then the library.** Shortest, but the folder and notifications would have to be asked for elsewhere.
2. **Three steps: folder, found books, notifications.** Picked on 2027-01-02, with the "everything in one place"
   notification page (three switches) over a window sill scene and a time wheel.
3. **A guide book in the library.** Teaches by reading, but a guide has to be written and kept up to date.

For finding books, a folder picked with Android's picker was taken over access to all files: Google Play restricts the
latter, and a person can see exactly what is shared.

## The flow
| | Page | Main button | Otherwise |
| --- | --- | --- | --- |
| 1 | Welcome: "A home for the books you own" | Get Started → 2 | Restore a Backup → the restore pages there are now |
| 2 | Where are your books? | Choose Folder → picker → 3 | Choose Files Instead → picker → 4. Not Now → library |
| 2b | No books in *folder* | Choose Another Folder | Continue → 4. Not Now → library |
| 3 | Found *n* books | Add *n* Books → 4 | None ticked: the button reads Continue → 4, and nothing is added |
| 4 | What should we tell you? | Turn On Notifications → Android asks → library | Not Now → library |
| 5 | Library | | |

- Closing a picker without choosing stays on page 2. Picking the folder already in use goes on as if it were new (today
  it is an error), since Back and a restart lead there.
- Back works on 2, 3 and 4. Going back from 4 does not take out books already being added.
- If the app is closed part way, it starts at Welcome again until the library has a book or the flow was finished.
  `needsOnboarding()` already works this way, and keeps people who have books from ever seeing this.
- A restore skips 2 to 4. If the restored library has own books whose files are not on this phone, it goes to page 1b
  first; otherwise straight to the library.

### 1b. Bring your books back
A Booktale backup holds the library, places and notes, but not the book files. Today a person's own books come back on a
new phone as covers that won't open, and adding the same file again does nothing, because it counts as already there.
- After a restore: "Bring your books back. Your shelf and your place in each book are here. The book files are not part of
  a backup, so choose the folder they're in." Choose Folder, Choose Files Instead, Not Now.
- Files are matched by content, and a match fills in the book already in the library, keeping its progress, notes and
  shelves. This works from any way of adding a file, also later.
- Matches are added without page 3. The library opens at once, and "Brought back 30 of 32 books" follows when they are in. Other books in the folder
  are left alone and the switch below stays off; turning it on in Settings › Storage shows them on page 3.
- There is no Back here: the library has already been replaced.

### Removed from the first launch
| Page | Where it is instead |
| --- | --- |
| Booktale folder | Page 2, and Settings › Storage as now |
| Bring From Another App | More › Backup & Sync, already there |
| Add sources, pick sources, installing | Browse and More › Sources, already there |
| Genres | For You › Your Taste, already there |
| Keep It Safe | The daily backup is on by default. Drive stays in More › Backup & Sync |

Their code goes too, except what `backup_page.dart` uses (`showBringHow`) and the restore pages.

## Page 2 and 3: the folder
One folder serves for books and for Booktale's own files. As today, a `Booktale` folder (Downloads, Backups, Local,
Logs) is made inside the one picked, and backups go there. New: the picked folder itself is looked through for books.

**What is found**
- EPUB, MOBI, AZW, AZW3, PRC, FB2, FB2.ZIP, PDF, DjVu and TXT, in the folder and up to 8 folders deep. Hidden folders
  and Booktale's own folder are left out.
- Files with the same name in the same folder but different kinds are one book, as in a Calibre library. The kind kept
  follows the order catalogues already use: EPUB, AZW3, FB2, MOBI, PDF, DjVu, TXT
  (`format_rank`).
- Everything starts ticked except TXT, which is often notes and readmes.
- While looking, the page shows Golpo searching and a count that goes up. Choosing a very large folder must not freeze it.

**What the page shows**
- Title from the file name, and the real cover once it has been read, for EPUB only. Others keep a plain coloured cover.
  Covers are read as they scroll into view; the list never waits for them.
- "3 folders · 410 MB" below the title, and Deselect All / Select All.
- Adding copies books into the app, so they take up space twice. If the ticked books do not fit in the free space, the
  button is off and a line says how much is needed.

**Adding**
- Starts at Add *n* Books and goes on behind page 4 and in the library, one book at a time, appearing as they come in.
- The ticked list is saved first, so if the app is closed the rest are added at the next start.
- Nothing stops for a question. A PDF with a password, a damaged file or a book with copy protection is passed over,
  and one message at the end says so: "Added 31 books. 1 couldn't be added." with the reasons in the log.
- Books are added Z to A, so the shelf, newest first, starts with A.
- TXT is split the automatic way, as in Booktale/Local.

**New books later**
- The folder is looked through again at start and when the app comes back, like Booktale/Local. New files are added
  without asking, except TXT.
- Nothing is added or looked for later until page 3 is confirmed, or Continue is pressed on 2b.
- A book is remembered by its folder and its name without the ending, whether it was added or left unticked, and never
  comes back by itself, also after it is removed from the library. So a file changed in Calibre, or an EPUB put beside a
  PDF already added, is not a second book. Files that were added are also remembered by content, so moving or renaming
  one does not bring it back. Moving an unticked file does; that is accepted.
- A text file that was split into chapters by hand can come out differently, so a restored one is not filled in when its
  chapters no longer match; the message says to remove it and add it again.
- This record, the list still to be added and the switch below stay on the device and are not part of backups: an older
  backup would otherwise forget recent choices.
- A switch in Settings › Storage, under Booktale Folder, **Add New Books From This Folder**, turns this on and off. It is on for a folder
  chosen on page 2, 2b or the empty library, and **off for everyone who already has a Booktale folder**. Turning it on
  there opens page 3 first. Someone who picks their first folder in Settings gets page 3 too, and the switch on.
- Changing the folder in Settings keeps the switch as it is; if on, page 3 opens for the new folder.

Checked on the test phone (Android 13 style picker, 2027-01-02): Android refuses the whole storage and the Downloads folder
itself ("Can't use this folder"); folders inside them are fine. Choose Files covers people with books loose in Downloads.

Measured there: 2,000 files are found in about 3 s and added in 60 s, behind whatever is on screen.

## Page 4: notifications
| Switch | Starts | Setting it changes |
| --- | --- | --- |
| Reading Reminder, "Every day at 9 PM" (the app's own way of writing times) | on | `NotifyPrefs.reminder`; tapping the time opens the times from Settings |
| New Chapters, "From web novels you follow" | on | `UpdateSettings.notify` |
| Backup Problems, "Only if a backup fails" | on | `NotifyPrefs.backup` |

- Nothing is saved until the main button. It saves the three and asks Android once. The library opens after the
  answer, whichever it is; the app does not wait for the answer today.
- All three off: the button reads Continue, there is no Not Now, and Android is not asked.
- Not Now leaves the settings as they are in a new install: the reminder off, the other two on but silent until Android
  allows them.
- Android 12 and older has no such question: the button goes straight on.
- The two sample notifications use the app's real wording. The reminder names the first book being added, or "Time to
  read" when there is none. The real one names only a book that has been opened, so it changes too: with nothing opened
  yet it names the newest book and says "Ready when you are.". They do not move when a switch is turned.

**When the first web novel is added** (`askAfterFirstAdd`): the alerts question is left out if notifications are allowed
and New Chapters is on, or if the person switched New Chapters off on page 4. After Not Now it is asked as today. The
question about running in the background follows as today whenever alerts are on. If Android no longer shows its
question after a refusal, the button opens Booktale's notification settings.

## Other pages
- **Empty library:** "Your shelf is ready", with Add Books and Choose Folder (→ page 3, then back to the library). Choose
  Folder is not shown when a folder is already being looked through.
- **Browse, with no sources or places:** the For You and Sources tabs are left out and the page is "More places to get
  books": Add a Catalogue, Google Drive, Add a Repository,
  each opening what More › Sources opens now.

## Phone, tablet and PC
- **Tablet:** the same pages in the centred column used now; Found Books uses the library's own number of columns.
- **PC:** the same pages with the system's folder window. There is no system question, so page 4 goes straight on. Built
  on `main`, then merged into `desktop`, where the folder is an ordinary path.
- **iOS:** no folder access is built. Page 2 offers only Choose Files.

## Left to the builder
How the scan crosses from Kotlin to Rust (reading the picked folder through the same `Folder` interface is the likely
short way), file layout, tests' structure, and motion, which follows the app's existing page and list motion.

## Checks
- Rust tests: a restored book without its file is filled in by the same file, keeping its progress; what counts as a book, one book from several kinds, the depth limit, left-out and removed files not coming
  back, and an existing folder not being looked through until asked.
- `ui/integration_test/onboarding_test.dart` rewritten for every path in the table above.
- By hand on the test phone and tablet: a real folder with subfolders, a large folder, a locked PDF, closing the app while
  adding, both answers to the notification question. On the PC: the folder path, once merged.

## Built on 2027-01-02 (branch `onboarding`), and what changed on the way
- Going over the folder again shows what is not in the library; books left out or removed before start unticked.
- Adding stops while the folder is changed, the library erased or a backup restored.
- Storage counts "Your Books". Backup & Sync speaks of books, not novels.
- Golpo rests after three rounds (21 s) until tapped or seen again, and hidden tabs stand still and are not read by
  screen readers: after Recent had been opened once, the app used over half a processor core on every tab.
- The tablet layout was checked on the phone at tablet size; HyperOS itself was not. The PC merge is still to do.
