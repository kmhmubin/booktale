# Booktale motion system

24 Dec 2026. Built from Apple HIG *Motion* (rev. 9 Sep 2025) and Hui Wang, *iOS 26 Motion Design Guide* (Medium,
Jun 2025). Code: `ui/lib/theme/paper.dart` (`Motion`, `fadeIn`, `fadeScale`, `_Calm`).

**1 Jan 2027: iOS 27 behaviour.** The user dropped the custom tab transitions (fade-through, cross-fade, soft
travel) and the phone Motion Tuner for what iOS itself does (Apple HIG *Motion*: motion with purpose, none on what
people do all day, brief and precise, cancellable, optional):
- **Main tabs switch at once**; only the glass lens under the tab glides to it on a spring with a touch of bounce
  (`SlidingDrop`, `Motion.pop`, 400 ms), as the iOS 26/27 tab bar does. The tablet sidebar and rail switch at once.
- **Tablet detail side changes at once**, as an iPad split view does (More, Recent's picked novel).
- **Pages**: iOS's own push (Cupertino: from the right, old page 1/3 behind with a shadow, edge swipe back). Unchanged.
- **Sheets, Now Playing**: iOS sheet curve, page behind recedes. Now Playing grows out of the mini player (below).
- **Menus** grow out of their button from 90% on the `pop` spring (360 ms in, 180 out, easing in), as iOS menus
  emerge from their glass button.
- **Curves are springs** (`Spring` in `paper.dart`): `Motion.curve` is SwiftUI's `.smooth` (no bounce),
  `Motion.pop` bounce 0.22 (about 2% over). Both settled at the animation's end.
- Reduce Motion: pages fade through (iOS cross-dissolves); everything else stays as below.
Checked on the test phone 1 Jan: tab content in one frame, lens over about 12 frames; pushes 28 frames, none over 10%.

**1 Jan 2027, later the same day: the user's three choices on top of iOS.**
- **Main tabs dissolve in 200 ms** (`FadeStack`, `Motion.tabFade`): the old tab is gone by half way, the new one fades
  in from a quarter on. Both at full at once doubled the titles into a jumble. Glass in a fading tab is drawn solid.
- **Opening a novel: fade + scale** (`ZoomRoute` + `zoomIn`, 500 ms open / 380 back): paper covers the page under it in
  the first quarter, then the novel page fades in and grows from 94%. Closing: the novel page fades first, then the
  paper lifts. The page under holds still (`canTransitionFrom` false): the push's 1/3 slide left showed a dark gap.
  Edge swipe back still works and shrinks it with the finger. All 8 places that open a novel use `ZoomRoute`.
- **Opening a book grows out of its cover** (`CoverZoom`, later on 1 Jan, from a reference the user sent; replaces the
  fade + scale wherever the tapped cover is on screen): the page is a card that starts as the cover and grows
  on (`lift` 900 ms, `liftBack` 750). It starts as a held cover lifts over its menu (the user's wish): same size, shadow
  (`heldShadow`) and dimmed screen. Lifting and growing are tuned as a pair to one swell of speed (gentle start, one
  peak, long landing): on two springs the cover leapt off, stalled and sped up again. Each fade eases in and out.
  Meanwhile the page under is a picture (`Recede._still`): drawn live, every third frame was dropped on the test phone.
  From the held menu it goes on from the cover lifted there. The cover fills the card, fades to blank paper, and the
  page comes in on that, for the reader. A book page would be cut off at the
  card's edge, and blank between two covers: it is a picture in the card that grows from 84% as one with
  the cover over it (the user: "scale up behind the scene", connected), and the cover
  goes out of focus (a copy blurred once: a live blur dropped frames) and dissolves into it. Details that load after the
  opening fade in over 400 ms (a first version flew the cover to its place on the book page; the
  user found it off beside the reader's). Closing plays it back,
  into the cover's place now. `BookCover` registers itself and `ZoomRoute(book:)` finds the one tapped; with none in
  sight the fade + scale stays. Same on desktop. Reduce Motion: fade.
- **Now Playing cover morph** (Hero `now-playing-cover`, mini player ↔ big cover): the cover grows out of the mini
  player and shrinks back into it, also when dragged down. Both covers fly at their own laid-out size, scaled
  (`nowPlayingShuttle`): a cover decodes at its width, so one resized every frame flew as a blank square. Its path is
  timed to the sheet's glide (`nowPlayingRect`), not Hero's own curve, which left it lying over the chapter title.
  Reduce Motion: no flight (`HeroMode`).
- **Alerts** (`showBtDialog`, every dialog in the app): centred, fade in and grow from `zoomFrom` on the `pop`
  spring over `menu`, leave in `quick`. Flutter's `showDialog` only faded, flat. Reduce Motion: fade.
- **Loading cat**: the full-size one waits 200 ms, then fades in (`quick`), so a quick load never flashes it. The
  small one beside text answers a tap and shows at once.
- **Now Playing opens out of the mini player** (Apple Music, `growFrom` in liquid.dart): the page is a card that
  starts as the bar (`NowPlayingPage.from`, set by the bar's tap), widens to the edges in the first 35% and rises
  with the glide, rounded until it fills the screen. The page shows in it from 10% to 45%, laid out at full size and
  pinned to the card's top. Closing and dragging down run it backwards; the card is gone by 6%, so no pale card
  hangs over the bar in the glide's slow end. Opened without a bar rect, it slides up as before. Reduce Motion: fade.
Checked frame by frame on the test phone, Reduce Motion on and off.

**Principle: less motion.** Too much transition makes the app tiring and slow to use. Motion only answers "where
did this come from / where did it go". Everything picks from **3 transitions, 1 curve, 2 lengths**. Nothing
bounces, nothing flies, nothing loops except loading.

## The 3 transitions (from the Medium guide)

| # | Transition | Medium § | Used for | Code |
|---|---|---|---|---|
| 1 | **Fade** (opacity 0→1) | §1 Opacity | Things that appear over the screen with no place they came from: Search, Cover Viewer, image viewers, Day Complete / Milestone, toasts, reader chrome, content swaps, alerts (Flutter's fade). | `fadeIn(a, child)` |
| 2 | **Fade + scale** (95%→100%) | §2 Scale | Things that come from a spot or take focus: menus and popovers grow from their button, the note editor, the chapter overview (zooms out from 110%). | `fadeScale(a, child, alignment:, from:)` |
| 3 | **Directional slide** | §3 Direction | Pages slide in from the right — **same on Android and iOS** — with the edge swipe back. Sheets and Now Playing slide up from the bottom and close downward. | `_Calm` → `CupertinoPageTransitionsBuilder`; Flutter's sheet |

Direction rule: right = deeper, bottom = modal (closes down), in place = fade. Nothing enters from the left or top.

### Slide up + scaling large elements (Medium §2, "Scaling Large Elements")

Every bottom sheet and Now Playing slide up, and the page under them **shrinks to 94%, rounds its corners (28)
and shows a dark edge**, so the overlay reads as a layer above the page and the page is clearly still there. The
page follows the overlay's own animation, so dragging a sheet down grows the page back with the finger. Status and
navigation bar icons turn light over the dark edge.

- Code: `Recede` + `_Receding` in `paper.dart`; started by `NavFadeObserver.didPush` (`components.dart`), so every
  `showModalBottomSheet` / `showBtSheet` gets it with no call-site change. Now Playing opts in with
  `RouteSettings(name: Recede.name)` and doesn't push the reader sideways (`_UpRoute.canTransitionFrom` false).
- Now Playing closes by swiping down anywhere (HIG: closes the way it opened). The finger drives the route's own
  animation 1:1 (`_UpRoute` in `now_playing.dart`), so the reader grows back with it; a flick down or a drag past 30%
  closes, anything less springs back up.
- Not for: popovers, menus, alerts (they scale themselves, transition 2); a sheet over a sheet (the first page stays
  as it is); reader Appearance and Search (`Recede.live`: the text behind previews each change, so it holds still);
  onboarding (its own Navigator).
- Reduce Motion and E-ink: the page stays full size.

## Style

| Token | Value | Use |
|---|---|---|
| `Motion.tap` | 120 ms | press-down on a control (`Pressable` only) |
| `Motion.quick` | 180 ms | in-place changes, menus, toasts, switches, segments, small fades, page-turn snap-back |
| `Motion.drop` | 400 ms | the glass lens under a tab or segment gliding to the next (`SlidingDrop`, `Motion.pop`) |
| `Motion.menu` | 360 ms | a menu growing out of its button |
| `Motion.page` | 300 ms | full-screen fades, viewers, scroll jumps, page turn (slide/fade), toolbars rising (`RiseIn`) |
| `Motion.slide` / `slideBack` | 500 / 380 ms | what crosses the screen: pages, sheets, Now Playing (28 Dec 2026: 300 was over in four frames and read as a jump) |
| `Motion.curve` | `Spring()` (`.smooth`) | every entrance and every move |
| `Motion.pop` | `Spring(bounce: 0.22)` | glass that moves: menus' scale, the tab lens |
| `Motion.exitCurve` | `easeInCubic` | leaving (reverse of fades) |
| `Motion.glide` / `glideBack` | cubic(0.32, 0.72, 0, 1) | sheets, Now Playing, the page behind them (`sheetStyle`) |

Exceptions, on purpose: page **curl** 560 ms (paper physics, `pages.dart`); Golpo's own timing (`golpo.dart`);
page-turn shaping curves that follow the finger (`pages.dart`). E-ink: every token is 0. Reduce Motion
(phone or app): pages, menus and sheets cross-fade; loops hold still.

## Motion tuner canvas (31 Dec 2026)

Every value above can be tried on the **Booktale motion tuner** canvas (claude.ai artifact
`699ceef1-bb35-4387-840b-2a9df8ea8f19`): its Tweaks panel holds one knob per `Motion` token, and its phone, tablet
and micro demos replay with them. "Apply the motion tuner" = read the canvas's values and set the matching `Motion`
tokens. Only knobs the app honours are there: the page push keeps Flutter's iOS curve and 1/3 parallax (they live
inside `CupertinoPageTransitionsBuilder`, with the edge swipe back).

Superseded 1 Jan 2027 (see the top): tab and tablet-detail transitions (`FadeStack`, `Arrive`) and their tokens
are gone; the canvas's tab knobs no longer apply.

| Token | Value | Use |
|---|---|---|
| `Motion.pressScale`, `menuFrom` | 0.97, 0.9 | press shrink; menus and popovers grow from |
| `Motion.recedeScale`, `recedeRadius` | 0.94, 28 | the page under a sheet or Now Playing |

Page pushes under Reduce Motion fade through (`arriveIn`: paper over the old page, then the new one) (first 60% of
the slide time); the old cross-fade showed both pages at once and flashed the glass. Stagger (§5) is not built.

Checked on the test phone 31 Dec, both Reduce Motion on and off: page pushes and sheets under 10% per frame.

Select mode, leaving as it came: the select bar sinks back down (`Leaving` in `liquid.dart`, Library, Recent, Novel
page), the title fades through (`fadeSwap` in `components.dart`, keyed by mode so the count changes in place) and
Library's Select All row grows and shrinks (`animatedSize`) so the grid slides. A bar slot after a conditional
sibling needs a key, or Flutter reuses the sibling's element and the bar vanishes. Not done: Update Problems and
Downloads bars still vanish (other layouts). Exit measured 18 frames, biggest 16% (was 71%).

## Smooth on slow phones (28 Dec 2026)

- **A late frame waits, it never jumps**: `SettleObserver` drives every pushed or popped route with `EvenSteps`; page
  turns use it too. Building a page takes 60 to 200 ms on the test phone, and the slide used to be half over by then.
- **The page behind a sheet moves as a picture** (`_Receding`): redrawn at every size, glass and all, it held sheets to
  about 40 frames a second. The sheet itself sits in a `RepaintBoundary`.
- **What a finger moves follows it 1:1**, then eases (or springs, Now Playing) from where it was let go.
- **Glass never fades.** Under an opacity it has no page behind it and turns grey: bars that fade are solid
  (`LiquidScope(on: false)`), glass bars rise in (`RiseIn`).
- **Nothing moves because the system bars did**: reader controls and toasts keep their place.
- A quick tap shows its press for at least `Motion.tap`; covers that load late fade in.

## Removed

- **Hero flights** (novel cover, cover viewer, chapter images). The fixed `'novel-cover'` tag also flew the wrong
  cover when a novel was opened from another novel's Similar tab.
- **Material page motion on Android** (Flutter 3.50 default `PredictiveBackPageTransitionsBuilder`): Android now
  slides like iOS.
- The note editor's drop from the top (now fade + scale), the restore checkmark's overshoot (`easeOutBack`),
  Golpo's expressive curve on onboarding chips, the 1.25× overview zoom (now 1.1×).
- 13 different durations (120…700) and 9 hard-coded animation lengths → the tokens above.

## Haptics

Only what the finger feels happen; ordinary taps stay silent (HIG). Phone and tablet share the code (tablet sidebar,
rail and split views use the same `Pressable` / `Swipe` / `Toast`). **Settings › Appearance › Haptics** (on by
default, `appLook.haptics`, app pref `haptics`) turns every one off: all calls go through `Haptic` in
`components.dart` (`Haptic.tick/done/error/warning`, `holdTap()`), never `HapticFeedback` directly. The device's own
vibration setting still applies on top; tablets without a motor stay silent.

| Feel | Flutter call | Where |
|---|---|---|
| **Tick** | `Haptic.tick()` | switches, option and shelf chips; reader rail and chapter overview; mark range select; swipe row passes its commit point (and back); reorder drop (shelves, Move options); tracking stepper held down; pull to check (Recent) |
| **Hold** | `holdTap()` | long press, held menu, reorder lift |
| **Done** | `Haptic.done()` | Toast `done: true`: Add to Library, extension ready, signed in / connected, moved, exported, backed up, imported, file added, AI provider added, icon changed; any `tick-double` toast (marked read); Day Complete / Milestone |
| **Error** | `Haptic.error()` | any `alert` toast (couldn't install, sign in, move, load a chapter…) |
| **Warning** | `Haptic.warning()` | any `wifi-off` toast (offline) |

Silent on purpose: Copied, Removed, Disconnected, Cleared and other small confirmations; automatic notices (tracker
sync, startup notice); buttons, tabs, page turns, scrolling, continuous sliders (brightness).

## Rules for new screens

1. Ask whether it needs to move at all. Default: no.
2. If it does, pick transition 1, 2 or 3 from the table. No new transition types.
3. Use `Motion.quick` or `Motion.page` with `Motion.curve`; never a literal duration.
4. Wrap custom route transitions in `calm()` so Reduce Motion gets a fade.
5. A view closes the way it opened (HIG).
6. A result toast for something the person asked for gets `done: true`; a failure uses the `alert` icon.
7. Haptics only through `Haptic` / `holdTap()`, so the Settings switch covers them.

## Not done (later, only if wanted)

