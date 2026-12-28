# Booktale motion system

24 Dec 2026. Built from Apple HIG *Motion* (rev. 9 Sep 2025) and Hui Wang, *iOS 26 Motion Design Guide* (Medium,
Jun 2025). Code: `ui/lib/theme/paper.dart` (`Motion`, `fadeIn`, `fadeScale`, `_Calm`).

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
| `Motion.drop` | 260 ms | the raised piece under a tab or segment sliding to the next (`SlidingDrop`) |
| `Motion.page` | 300 ms | full-screen fades, viewers, scroll jumps, page turn (slide/fade), toolbars rising (`RiseIn`) |
| `Motion.slide` / `slideBack` | 500 / 380 ms | what crosses the screen: pages, sheets, Now Playing (28 Dec 2026: 300 was over in four frames and read as a jump) |
| `Motion.curve` | `easeOutCubic` | every entrance and every move |
| `Motion.exitCurve` | `easeInCubic` | leaving (reverse of fades) |
| `Motion.glide` / `glideBack` | cubic(0.32, 0.72, 0, 1) | sheets, Now Playing, the page behind them (`sheetStyle`), `SlidingDrop` |

Exceptions, on purpose: page **curl** 560 ms (paper physics, `pages.dart`); Golpo's own timing (`golpo.dart`);
page-turn shaping curves that follow the finger (`pages.dart`). E-ink: every token is 0. Reduce Motion
(phone or app): pages, menus and sheets cross-fade; loops hold still.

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

