import 'more/sync.dart';
import 'trackers/trackers.dart' show Trackers;
import 'more/downloads_page.dart';
import 'more/more_page.dart';
import 'more/streak_page.dart' show showRestDayNotice;
import 'search/search_page.dart';

import 'package:flutter/services.dart' show MethodChannel;
import 'package:material_ui/material_ui.dart';

import '../src/rust/api/library.dart' show BookItem;
import '../theme/components.dart';
import '../theme/paper.dart';
import 'browse/browse.dart';
import 'browse/links.dart' show openLink;
import 'library/hidden_shelf.dart';
import 'library/library_page.dart';
import 'more/booktale_folder.dart' show bringLocalBooks;
import 'listen/listen.dart';
import 'listen/now_playing.dart';
import 'reader/reader_page.dart' show NowPlayingBar;
import 'recent/recent_page.dart';

/// App shell (Figma 1.1 "Tab bar"): floating glass tab pill (Library · Recent · Browse · More)
/// plus a separate Search circle. Touch and hold Library to show the Hidden Shelf (Figma 1.37).
class HomeShell extends StatefulWidget {
  const HomeShell({super.key});

  @override
  State<HomeShell> createState() => _HomeShellState();
}

class _HomeShellState extends State<HomeShell> with WidgetsBindingObserver {
  int _tab = 0;

  /// Browse and More build on first visit: at launch they loaded every source and the week's stats while
  /// the Library was still drawing. Library and Recent (its badge) start at once.
  final _seen = {0, 1};
  final _hiddenShelf = ValueNotifier(false);

  /// Library select mode (Figma 1.26): its toolbar takes the tab bar's place.
  final _selecting = ValueNotifier(false);

  /// Tab bar shrunk by scrolling down (Figma 1.2).
  final _mini = ValueNotifier(false);

  static const _tabs = [('Library', 'library'), ('Recent', 'clock'), ('Browse', 'browse'), ('More', 'more-tab')];
  static const _screen = MethodChannel('booktale/screen');

  @override
  void initState() {
    super.initState();
    // A New Chapters notification (Figma 4.35) opens Recent, from a cold start or while running.
    _screen.setMethodCallHandler((call) async {
      if (call.method == 'openTab') _openTab(call.arguments as String?);
      if (call.method == 'openLink' && mounted) openLink(context, call.arguments as String);
    });
    _screen.invokeMethod<String>('launchTab').then(_openTab).catchError((_) {});
    // Opened from a novel link (Figma 5.60).
    _screen
        .invokeMethod<String>('launchLink')
        .then((url) {
          if (url != null && mounted) openLink(context, url);
        })
        .catchError((_) {});
    // ponytail: checked at start only; a check on resume would catch phones left open overnight.
    WidgetsBinding.instance.addObserver(this);
    Sync.auto('start');
    Trackers.flush(); // tracker updates left waiting (offline, or closed within the Undo window)
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) showRestDayNotice(context);
    });
  }

  // Back to the app on a new day: "Yesterday was a rest day" (7.15) shows then too, not only at start.
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // Sync (7.32): back in the app, and on leaving it so the other device has this one's last page.
    if (state == AppLifecycleState.resumed) Sync.auto('resume');
    if (state == AppLifecycleState.resumed) Trackers.flush();
    if (state == AppLifecycleState.paused) Sync.auto('leave');
    if (state != AppLifecycleState.resumed || !mounted) return;
    showRestDayNotice(context);
    bringLocalBooks(); // files dropped in Booktale/Local while away
  }

  final _recent = GlobalKey<RecentPageState>();

  void _openTab(String? name) {
    if (name == 'problems') {
      // "didn't update" notification > Review (Figma 4.35 → 4.31).
      _openTab('recent');
      WidgetsBinding.instance.addPostFrameCallback((_) => _recent.currentState?.openProblems());
      return;
    }
    if (name == 'downloads') {
      // Finished downloads notification (Figma 7.16).
      _openTab('more');
      WidgetsBinding.instance.addPostFrameCallback(
        (_) => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const DownloadsPage())),
      );
      return;
    }
    final i = _tabs.indexWhere((t) => t.$1.toLowerCase() == name);
    if (i >= 0 && mounted) {
      Navigator.of(context).popUntil((r) => r.isFirst);
      _goTab(i);
    }
  }

  /// Hidden novels hide again when you leave Library (Figma 1.42).
  void _goTab(int i) {
    if (i != 0) _hiddenShelf.value = false;
    _mini.value = false;
    setState(() => _seen.add(_tab = i));
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _hiddenShelf.dispose();
    _selecting.dispose();
    _mini.dispose();
    super.dispose();
  }

  Future<void> _libraryHold(BuildContext tabContext) async {
    if (!hiddenShelfOn()) return; // Settings › Hidden Shelf › Use Hidden Shelf off
    final show = await showPopover<bool>(
      context,
      anchor: rectOf(tabContext),
      width: 216,
      above: true,
      items: (context) => [
        MenuRow(
          key: const Key('toggle-hidden-shelf'),
          label: _hiddenShelf.value ? 'Hide Hidden Shelf' : 'Show Hidden Shelf',
          icon: _hiddenShelf.value ? 'eye' : 'eye-off',
          onTap: () => Navigator.of(context).pop(!_hiddenShelf.value),
        ),
      ],
    );
    if (show == null) return;
    if (show && !await unlockHiddenShelf()) return; // Figma 1.38
    setState(() => _tab = 0);
    _hiddenShelf.value = show;
  }

  /// Touch and hold the mini player: Stop Reading Aloud.
  Future<void> _miniHold(Rect anchor) async {
    final stop = await showPopover<bool>(
      context,
      anchor: anchor,
      width: 230,
      above: true,
      items: (context) => [
        MenuRow(
          key: const Key('mini-stop'),
          label: 'Stop Reading Aloud',
          icon: 'stop',
          onTap: () => Navigator.of(context).pop(true),
        ),
      ],
    );
    if (stop == true) await listening.stop();
  }

  @override
  Widget build(BuildContext context) {
    final bottom = MediaQuery.paddingOf(context).bottom;
    // Read-aloud with the reader closed: the mini player sits on the tab bar, and the pages end above it so their
    // last rows and floating bits stay clear (they're laid out for the tab bar alone).
    return ListenableBuilder(
      listenable: Listenable.merge([listening, _selecting]),
      builder: (context, _) {
        final book = listening.book, mini = book != null && !_selecting.value;
        return _body(context, bottom, mini ? book : null);
      },
    );
  }

  static const _miniSpace = 56.0 + 10;

  Widget _body(BuildContext context, double bottom, BookItem? mini) {
    return Scaffold(
      body: Stack(
        children: [
          Padding(
            padding: EdgeInsets.only(bottom: mini == null ? 0 : _miniSpace),
            child: NotificationListener<ScrollUpdateNotification>(
              onNotification: _watchBar,
              child: IndexedStack(
              index: _tab,
              children: [
                LibraryPage(hiddenShelf: _hiddenShelf, selecting: _selecting),
                RecentPage(key: _recent, visible: _tab == 1, onBrowse: () => _goTab(2), selecting: _selecting),
                if (_seen.contains(2)) const BrowsePage() else const SizedBox.shrink(),
                if (_seen.contains(3)) MorePage(visible: _tab == 3) else const SizedBox.shrink(),
              ],
            ),
            ),
          ),
          // Content fades out under the tab bar. Select mode draws its own under its toolbar.
          Positioned(
            left: 0,
            right: 0,
            bottom: 0,
            height: 150 + bottom + (mini == null ? 0 : _miniSpace),
            child: ValueListenableBuilder(
              valueListenable: _selecting,
              builder: (context, selecting, _) => selecting ? const SizedBox.shrink() : const BottomFade(),
            ),
          ),
          if (mini != null)
            Positioned(
              left: 0,
              right: 0,
              bottom: barBottom(context) + barHeight + 10,
              child: Center(
                child: NowPlayingBar(
                  key: const Key('mini-player'),
                  book: mini,
                  chapter: listening.state?.chapterIndex ?? 0,
                  title: listening.state?.chapterTitle ?? mini.title,
                  speaking: listening.playing,
                  onPlayPause: listening.playPause,
                  onOpen: () => NowPlayingPage.open(context),
                  onHold: _miniHold,
                ),
              ),
            ),
          Positioned(
            left: 10 + MediaQuery.paddingOf(context).left,
            right: 10 + MediaQuery.paddingOf(context).right,
            bottom: barBottom(context),
            // Phone width; on tablets and in landscape the bar stays a pill in the middle.
            child: Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 480),
                child: ValueListenableBuilder(
                  valueListenable: _selecting,
                  builder: (context, selecting, bar) => selecting ? const SizedBox.shrink() : bar!,
                  child: ValueListenableBuilder(valueListenable: _mini, builder: (context, mini, _) => _bar(mini)),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  /// Figma 1.1 tab bar; scrolled down it shrinks to the open tab's icon and a smaller Search (1.2).
  Widget _bar(bool mini) {
    final d = Motion.quick, h = mini ? 52.0 : barHeight;
    return LayoutBuilder(
      builder: (context, c) {
        final full = c.maxWidth - 10 - barHeight;
        final tabs = Padding(
          padding: const EdgeInsets.symmetric(horizontal: 4),
          child: Row(
            children: [
              for (var i = 0; i < _tabs.length; i++)
                Expanded(
                  child: Builder(
                    builder: (tabContext) => ValueListenableBuilder(
                      valueListenable: recentBadge,
                      builder: (_, badge, _) => _TabCell(
                        key: Key('tab-${_tabs[i].$1.toLowerCase()}'),
                        label: _tabs[i].$1,
                        icon: _tabs[i].$2,
                        selected: _tab == i,
                        badge: i == 1 ? badge : 0,
                        onTap: () => _goTab(i),
                        onLongPress: i == 0 ? () => _libraryHold(tabContext) : null,
                      ),
                    ),
                  ),
                ),
            ],
          ),
        );
        return AnimatedPadding(
          duration: d,
          curve: Motion.curve,
          padding: EdgeInsets.symmetric(horizontal: mini ? 10 : 0),
          child: SizedBox(
            height: barHeight,
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                AnimatedContainer(
                  duration: d,
                  curve: Motion.curve,
                  width: mini ? 72 : full,
                  height: h,
                  child: Glass(
                    radius: 32,
                    child: AnimatedSwitcher(
                      duration: Motion.quick,
                      child: mini
                          ? Semantics(
                              key: const Key('tab-mini'),
                              button: true,
                              label: 'Show Tabs, ${_tabs[_tab].$1}',
                              child: Pressable(
                                onTap: () => _mini.value = false,
                                child: Center(child: BtIcon(_tabs[_tab].$2, size: 22, color: Paper.accent)),
                              ),
                            )
                          // Laid out at full width while the pill shrinks, so the cells never squeeze.
                          : OverflowBox(
                              minWidth: full,
                              maxWidth: full,
                              minHeight: barHeight,
                              maxHeight: barHeight,
                              child: tabs,
                            ),
                    ),
                  ),
                ),
                const Spacer(),
                TweenAnimationBuilder<double>(
                  tween: Tween(end: h),
                  duration: d,
                  curve: Motion.curve,
                  builder: (context, size, _) => GlassButton(
                    key: const Key('tab-search'),
                    icon: 'search',
                    label: 'Search',
                    size: size,
                    onTap: () => Navigator.of(context).push(
                      PageRouteBuilder<void>(
                        transitionDuration: Motion.page,
                        reverseTransitionDuration: Motion.page,
                        pageBuilder: (_, _, _) => const SearchPage(),
                        transitionsBuilder: (_, a, _, child) => fadeIn(a, child),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  /// Scrolling a tab's page down shrinks the tab bar; scrolling back up or reaching the top restores it.
  bool _watchBar(ScrollUpdateNotification n) {
    if (n.depth != 0 || n.metrics.axis != Axis.vertical) return false;
    final delta = n.scrollDelta ?? 0;
    if (n.metrics.pixels <= 0 || (delta < -4 && n.dragDetails != null)) {
      _mini.value = false;
    } else if (delta > 4 && n.dragDetails != null && n.metrics.pixels > 80) {
      _mini.value = true;
    }
    return false;
  }
}

class _TabCell extends StatelessWidget {
  const _TabCell({
    super.key,
    required this.label,
    required this.icon,
    required this.selected,
    required this.onTap,
    this.onLongPress,
    this.badge = 0,
  });

  final String label, icon;
  final bool selected;

  /// Count on the icon (Recent: unread new chapters, Figma 1.1).
  final int badge;
  final VoidCallback onTap;
  final VoidCallback? onLongPress;

  @override
  Widget build(BuildContext context) {
    final color = selected ? Paper.accent : Paper.fg;
    return Semantics(
      selected: selected,
      button: true,
      child: Pressable(
        onTap: onTap,
        onLongPress: onLongPress,
        child: Container(
          height: 56,
          decoration: BoxDecoration(color: selected ? Paper.selected : null, borderRadius: BorderRadius.circular(28)),
          child: Stack(
            clipBehavior: Clip.none,
            alignment: Alignment.center,
            children: [
              Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  BtIcon(icon, size: 22, color: color),
                  const SizedBox(height: 2),
                  Text(label, style: Txt.label.copyWith(color: color), maxLines: 1),
                ],
              ),
              if (badge > 0)
                Positioned(
                  top: 4,
                  left: 0,
                  right: 0,
                  child: Align(
                    alignment: const Alignment(0.55, 0),
                    child: Container(
                      key: Key('tab-badge-$label'),
                      height: 18,
                      constraints: const BoxConstraints(minWidth: 18),
                      padding: const EdgeInsets.symmetric(horizontal: 5),
                      decoration: BoxDecoration(color: Paper.accent, borderRadius: BorderRadius.circular(9)),
                      child: Center(
                        widthFactor: 1,
                        child: Text(badge > 99 ? '99+' : '$badge', style: Txt.label.copyWith(color: Paper.onInverse)),
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}
