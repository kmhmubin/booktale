import 'more/sync.dart';
import 'trackers/trackers.dart' show Trackers;
import 'more/downloads_page.dart';
import 'more/more_page.dart';
import 'more/stats_page.dart' show StatsPage;
import 'more/streak_page.dart' show showRestDayNotice;
import 'more/whats_new.dart' show showWhatsNewOnce;
import 'search/search_page.dart';

import 'package:flutter/foundation.dart' show TargetPlatform, defaultTargetPlatform;
import 'package:flutter/services.dart' show LogicalKeyboardKey, MethodChannel;
import 'package:material_ui/material_ui.dart';

import '../src/rust/api/library.dart' show BookItem, appPref, bookItem, setAppPref;
import '../theme/components.dart';
import '../theme/liquid.dart';
import '../theme/paper.dart';
import 'browse/browse.dart';
import 'browse/extensions.dart' show checkSources, sourceUpdates, warnChangedKeys;
import 'library/hidden_shelf.dart';
import 'library/folder_books.dart';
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

  /// Opens a tab by name ('library', 'recent'…) from a page pushed over the shell (Statistics › Go to Library).
  static void Function(String? name) openTab = (_) {};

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
    HomeShell.openTab = _openTab;
    // A New Chapters notification (Figma 4.35) opens Recent, from a cold start or while running.
    _screen.setMethodCallHandler((call) async {
      if (call.method == 'openTab') _openTab(call.arguments as String?);
    });
    _screen.invokeMethod<String>('launchTab').then(_openTab).catchError((_) {});
    // ponytail: checked at start only; a check on resume would catch phones left open overnight.
    WidgetsBinding.instance.addObserver(this);
    FolderBooks.result.addListener(_tellFolder);
    Sync.auto('start');
    Trackers.flush(); // tracker updates left waiting (offline, or closed within the Undo window)
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      // After an update, What's New (Figma 7.68) once; then the rest-day notice.
      showWhatsNewOnce(context, appVersion).then((_) {
        if (mounted) showRestDayNotice(context);
      });
      _checkSources();
    });
  }

  void _tellFolder() {
    if (mounted) FolderBooks.tell(context);
  }

  /// Source updates, for the count on Browse.
  Future<void> _checkSources() async {
    await checkSources();
    if (mounted) await warnChangedKeys(context);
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
    _checkSources();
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
    // Home-screen widgets: back to the page you were on, or Statistics.
    if (name != null && name.startsWith('read:')) {
      _openTab('library');
      bookItem(bookId: int.tryParse(name.substring(5)) ?? 0).then((b) {
        if (b != null && mounted) openBook(context, b, reader: true);
      }, onError: (_) {});
      return;
    }
    if (name == 'stats') {
      _openTab('more');
      WidgetsBinding.instance.addPostFrameCallback(
        (_) => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const StatsPage())),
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
    // Tablet: tapping More again goes back to its first page.
    if (i == 3 && _tab == 3) _moreNav.currentState?.popUntil((r) => r.isFirst);
    _tabNote.value = i;
    _mini.value = false;
    _searching = false;
    setState(() => _seen.add(_tab = i));
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    FolderBooks.result.removeListener(_tellFolder);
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
          label: _hiddenShelf.value ? 'Close Hidden Shelf' : 'Open Hidden Shelf',
          icon: _hiddenShelf.value ? 'close' : 'eye-off',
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

  /// Something has been selected: from now on the tab bar comes back rather than simply being there.
  var _selected = false;

  static const _miniSpace = 56.0 + 10;

  Widget _body(BuildContext context, double bottom, BookItem? mini) {
    if (isTablet(context)) return _tabletBody(context, mini);
    return Scaffold(
      body: Stack(
        children: [
          Padding(
            padding: EdgeInsets.only(bottom: mini == null ? 0 : _miniSpace),
            child: NotificationListener<ScrollUpdateNotification>(
              onNotification: _watchBar,
              child: FadeStack(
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
          // Content fades out under the tab bar; a glass one shows it, so then it fades below. Select mode draws its
          // own under its toolbar.
          Positioned(
            left: 0,
            right: 0,
            bottom: 0,
            height: LiquidScope.works(context)
                ? barBottom(context) + 8
                : 150 + bottom + (mini == null ? 0 : _miniSpace),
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
                child: RiseIn(child: NowPlayingBar(
                  key: const Key('mini-player'),
                  book: mini,
                  chapter: listening.state?.chapterIndex ?? 0,
                  title: listening.state?.chapterTitle ?? mini.title,
                  speaking: listening.playing,
                  onPlayPause: listening.playPause,
                  onOpen: () => NowPlayingPage.open(context),
                  onHold: _miniHold,
                )),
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
                  builder: (context, selecting, bar) {
                    if (selecting) _selected = true;
                    return selecting ? const SizedBox.shrink() : RiseIn(on: _selected, child: bar!);
                  },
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
          child: Stack(
            alignment: Alignment.center,
            children: [
              SizedBox(
                height: 56,
                child: Builder(
                  builder: (context) => SlidingDrop(
                    index: _tab,
                    count: _tabs.length,
                    decoration: BoxDecoration(
                      color: LiquidScope.isInside(context) // brighter, so the accent reads over any cover
                          ? Color.fromRGBO(255, 255, 255, Paper.t.dark ? 0.16 : 0.6)
                          : Paper.selected,
                      borderRadius: BorderRadius.circular(28),
                    ),
                  ),
                ),
              ),
              Row(
            children: [
              for (var i = 0; i < _tabs.length; i++)
                Expanded(
                  child: Builder(
                    builder: (tabContext) => ListenableBuilder(
                      listenable: _badges,
                      builder: (_, _) => _TabCell(
                        key: Key('tab-${_tabs[i].$1.toLowerCase()}'),
                        label: _tabs[i].$1,
                        icon: _tabs[i].$2,
                        selected: _tab == i,
                        badge: _badge(i),
                        onTap: () => _goTab(i),
                        onLongPress: i == 0 ? () => _libraryHold(tabContext) : null,
                      ),
                    ),
                  ),
                ),
            ],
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
                  key: ValueKey(full), // a turned screen takes its new width at once: easing to it overflows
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
                          // Laid out at full width while the pill shrinks, so the cells never squeeze, and held by
                          // the open tab, so the pill closes on it.
                          : OverflowBox(
                              alignment: Alignment(_tab / (_tabs.length - 1) * 2 - 1, 0),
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
                    onTap: _openSearch,
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  void _openSearch() => isTablet(context) ? setState(() => _searching = true) : Navigator.of(context).push(
    PageRouteBuilder<void>(
      transitionDuration: Motion.quick, // opened all day long
      reverseTransitionDuration: Motion.quick,
      pageBuilder: (_, _, _) => const LiquidPage(child: SearchPage()),
      transitionsBuilder: (_, a, _, child) => fadeIn(a, child),
    ),
  );

  /// Sidebar hidden with its button: the icon rail takes its place (Figma T9.2) until shown again, across runs.
  var _sidebarHidden = appPref(key: 'sidebar') == 'hidden';

  void _setSidebar(bool hidden) {
    setState(() => _sidebarHidden = hidden);
    setAppPref(key: 'sidebar', value: hidden ? 'hidden' : 'shown');
  }

  /// Tablet: Search shows in the page area with the sidebar still beside it (Figma T6.1).
  var _searching = false;

  /// Tablet: More's pages (Settings, Downloads, Notes…) open beside the sidebar in their own stack (Figma T7).
  final _moreNav = GlobalKey<NavigatorState>();
  final _tabNote = ValueNotifier(0);
  final _settle = SettleObserver();

  /// Tablet (Figma T9.1 / T9.2): a glass sidebar on the left (232, wide screens) or an icon rail (80, portrait or
  /// with the sidebar hidden) in place of the tab bar; pages fill the rest. Search is the top row, Ctrl+F / ⌘F too.
  Widget _tabletBody(BuildContext context, BookItem? mini) {
    final pad = MediaQuery.paddingOf(context);
    final sidebar = !_sidebarHidden && MediaQuery.sizeOf(context).width >= 1100; // Figma T9.1 sidebar; 1100 so an 11" tablet in landscape (Xiaomi Pad 7: 1164 dp) gets it
    final side = pad.left + 8 + (sidebar ? 232 : 80);
    final nav = ListenableBuilder(
      listenable: _badges,
      builder: (context, _) => sidebar
          ? _Sidebar(
              tab: _searching ? -1 : _tab,
              onTab: _goTab,
              onLibraryHold: _libraryHold,
              onSearch: _openSearch,
              onHide: () => _setSidebar(true),
            )
          : _Rail(
              tab: _tab,
              onTab: _goTab,
              onLibraryHold: _libraryHold,
              onSearch: _openSearch,
              // Too narrow for the sidebar (portrait): the button does nothing there, so it's left out.
              onShow: MediaQuery.sizeOf(context).width >= 1100 ? () => _setSidebar(false) : null,
            ),
    );
    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.keyF, control: true): _openSearch,
        const SingleActivator(LogicalKeyboardKey.keyF, meta: true): _openSearch,
      },
      child: Focus(
        autofocus: true,
        child: Scaffold(
          body: Stack(
            children: [
              Positioned.fill(
                left: side,
                // Read-aloud: pages end above the mini player, as on the phone.
                bottom: mini == null ? 0 : _miniSpace,
                child: MediaQuery.removePadding(
                  context: context,
                  removeLeft: true,
                  child: FadeStack(
                    index: _tab,
                    children: [
                      LibraryPage(hiddenShelf: _hiddenShelf, selecting: _selecting),
                      RecentPage(key: _recent, visible: _tab == 1, onBrowse: () => _goTab(2), selecting: _selecting),
                      if (_seen.contains(2)) const BrowsePage() else const SizedBox.shrink(),
                      if (_seen.contains(3))
                        NavigatorPopHandler(
                          onPopWithResult: (_) => _moreNav.currentState?.maybePop(),
                          child: Navigator(
                            key: _moreNav,
                            observers: [_settle],
                            onGenerateRoute: (_) => PageRouteBuilder<void>(
                              pageBuilder: (_, _, _) => ValueListenableBuilder(
                                valueListenable: _tabNote,
                                builder: (_, tab, _) => MorePage(visible: tab == 3),
                              ),
                            ),
                          ),
                        )
                      else
                        const SizedBox.shrink(),
                    ],
                  ),
                ),
              ),
              // Search fades in over the page, like the phone's search screen. It and the mini player are a LiquidPage
              // each: sharing the tab's copy of the page, their glass showed the tab under Search.
              Positioned.fill(
                left: side,
                child: MediaQuery.removePadding(
                  context: context,
                  removeLeft: true,
                  child: AnimatedSwitcher(
                    duration: Motion.page,
                    switchInCurve: Motion.curve,
                    switchOutCurve: Motion.exitCurve,
                    layoutBuilder: (current, previous) => Stack(children: [...previous, ?current]),
                    child: _searching
                        ? LiquidPage(
                            key: const Key('tablet-search'),
                            child: SearchPage(onClose: () => setState(() => _searching = false)),
                          )
                        : null,
                  ),
                ),
              ),
              Positioned(left: pad.left + 8, top: pad.top + 4, bottom: pad.bottom + 8, child: LiquidScope(on: false, child: nav)), // nothing passes under it
              if (mini != null)
                Positioned(
                  left: side,
                  right: pad.right,
                  bottom: barBottom(context),
                  child: Center(
                    child: LiquidPage(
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
                ),
            ],
          ),
        ),
      ),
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

final _badges = Listenable.merge([recentBadge, sourceUpdates]);

/// The count on a tab: unread new chapters on Recent, source updates on Browse.
int _badge(int tab) => switch (tab) {
  1 => recentBadge.value,
  2 => sourceUpdates.value,
  _ => 0,
};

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

  /// Count on the icon (Figma 1.1).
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
        child: SizedBox(
          height: 56,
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

const _navTabs = [('Library', 'library'), ('Recent', 'clock'), ('Browse', 'browse'), ('More', 'more-tab')];

/// Figma "Tablet/Sidebar · Minimal" (411:226): logo · hide button, Search with its shortcut, then the four tabs.
class _Sidebar extends StatelessWidget {
  const _Sidebar({
    required this.tab,
    required this.onTab,
    required this.onLibraryHold,
    required this.onSearch,
    required this.onHide,
  });

  final int tab;
  final ValueChanged<int> onTab;
  final void Function(BuildContext) onLibraryHold;
  final VoidCallback onSearch, onHide;

  @override
  Widget build(BuildContext context) {
    final shortcut = defaultTargetPlatform == TargetPlatform.iOS ? '⌘F' : 'Ctrl+F';
    return SizedBox(
      width: 232,
      child: Glass(
        radius: 28,
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(12, 12, 12, 16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: const EdgeInsets.only(left: 8, bottom: 2),
                child: Row(
                  children: [
                    BtIcon('logo-mark', size: 28, color: Paper.accent),
                    const SizedBox(width: 5),
                    Text(
                      'Booktale',
                      style: TextStyle(
                        fontFamily: Txt.book,
                        fontSize: 22,
                        fontWeight: FontWeight.w500,
                        color: Paper.fg,
                      ),
                    ),
                    const Spacer(),
                    Semantics(
                      button: true,
                      label: 'Hide Sidebar',
                      child: Pressable(
                        key: const Key('sidebar-hide'),
                        onTap: onHide,
                        child: const SizedBox.square(
                          dimension: 40,
                          child: Center(child: BtIcon('sidebar-left', size: 22)),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              _SideRow(
                key: const Key('tab-search'),
                label: 'Search',
                icon: 'search',
                selected: tab == -1,
                trailing: Text(shortcut, style: Txt.footnote),
                onTap: onSearch,
              ),
              const SizedBox(height: 12),
              for (var i = 0; i < _navTabs.length; i++) ...[
                if (i > 0) const SizedBox(height: 2),
                Builder(
                  builder: (rowContext) => _SideRow(
                    key: Key('tab-${_navTabs[i].$1.toLowerCase()}'),
                    label: _navTabs[i].$1,
                    icon: _navTabs[i].$2,
                    selected: tab == i,
                    trailing: _badge(i) > 0 ? _Badge(_badge(i), key: Key('tab-badge-${_navTabs[i].$1}')) : null,
                    onTap: () => onTab(i),
                    onLongPress: i == 0 ? () => onLibraryHold(rowContext) : null,
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class _SideRow extends StatelessWidget {
  const _SideRow({
    super.key,
    required this.label,
    required this.icon,
    required this.selected,
    required this.onTap,
    this.onLongPress,
    this.trailing,
  });

  final String label, icon;
  final bool selected;
  final VoidCallback onTap;
  final VoidCallback? onLongPress;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    final color = selected ? Paper.accent : Paper.fg;
    return Semantics(
      selected: selected,
      button: true,
      child: Pressable(
        onTap: onTap,
        onLongPress: onLongPress,
        highlight: Paper.selected,
        child: Container(
          height: 46,
          padding: const EdgeInsets.only(left: 12, right: 10),
          decoration: BoxDecoration(color: selected ? Paper.accentTint : null, borderRadius: BorderRadius.circular(14)),
          child: Row(
            children: [
              BtIcon(icon, size: 22, color: color),
              const SizedBox(width: 12),
              Expanded(
                child: Text(
                  label,
                  maxLines: 1,
                  style: Txt.body.copyWith(color: color, fontWeight: selected ? FontWeight.w600 : FontWeight.w500),
                ),
              ),
              ?trailing,
            ],
          ),
        ),
      ),
    );
  }
}

class _Badge extends StatelessWidget {
  const _Badge(this.count, {super.key});

  final int count;

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
    decoration: BoxDecoration(color: Paper.accent, borderRadius: BorderRadius.circular(10)),
    child: Text(
      count > 99 ? '99+' : '$count',
      style: Txt.caption.copyWith(color: Paper.onInverse, fontWeight: FontWeight.w600),
    ),
  );
}

/// Figma T9.2 icon rail: logo, show-sidebar and Search buttons at the top, the tabs centred (Material 3 rail).
class _Rail extends StatelessWidget {
  const _Rail({
    required this.tab,
    required this.onTab,
    required this.onLibraryHold,
    required this.onSearch,
    this.onShow,
  });

  final int tab;
  final ValueChanged<int> onTab;
  final void Function(BuildContext) onLibraryHold;
  final VoidCallback onSearch;
  final VoidCallback? onShow;

  Widget _circle(String key, String icon, String label, VoidCallback onTap, {Color? fill}) => Semantics(
    button: true,
    label: label,
    child: Pressable(
      key: Key(key),
      onTap: onTap,
      child: Container(
        width: 48,
        height: 48,
        decoration: BoxDecoration(color: fill, shape: BoxShape.circle),
        child: Center(child: BtIcon(icon, size: 22)),
      ),
    ),
  );

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: 80,
      child: Glass(
        radius: 28,
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 12),
          child: Column(
            children: [
              Padding(
                padding: const EdgeInsets.only(top: 6, bottom: 10),
                child: BtIcon('logo-mark', size: 36, color: Paper.accent),
              ),
              if (onShow != null) ...[
                _circle('sidebar-show', 'sidebar-left', 'Show Sidebar', onShow!),
                const SizedBox(height: 4),
              ],
              _circle('tab-search', 'search', 'Search', onSearch, fill: Paper.selected),
              const Spacer(),
              for (var i = 0; i < _navTabs.length; i++)
                Builder(
                  builder: (cell) => _RailCell(
                    key: Key('tab-${_navTabs[i].$1.toLowerCase()}'),
                    label: _navTabs[i].$1,
                    icon: _navTabs[i].$2,
                    selected: tab == i,
                    badge: _badge(i),
                    onTap: () => onTab(i),
                    onLongPress: i == 0 ? () => onLibraryHold(cell) : null,
                  ),
                ),
              const Spacer(),
              const SizedBox(height: 100), // balances the top buttons so the tabs sit in the middle
            ],
          ),
        ),
      ),
    );
  }
}

class _RailCell extends StatelessWidget {
  const _RailCell({
    super.key,
    required this.label,
    required this.icon,
    required this.selected,
    required this.badge,
    required this.onTap,
    this.onLongPress,
  });

  final String label, icon;
  final bool selected;
  final int badge;
  final VoidCallback onTap;
  final VoidCallback? onLongPress;

  @override
  Widget build(BuildContext context) {
    final color = selected ? Paper.accent : Paper.fg;
    return Semantics(
      selected: selected,
      button: true,
      label: label,
      excludeSemantics: true,
      child: Pressable(
        onTap: onTap,
        onLongPress: onLongPress,
        child: SizedBox(
          width: 72,
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 6),
            child: Column(
              children: [
                Container(
                  width: 56,
                  height: 32,
                  decoration: BoxDecoration(
                    color: selected ? Paper.selected : null,
                    borderRadius: BorderRadius.circular(16),
                  ),
                  child: Stack(
                    clipBehavior: Clip.none,
                    alignment: Alignment.center,
                    children: [
                      BtIcon(icon, size: 22, color: color),
                      if (badge > 0)
                        Positioned(
                          left: 34,
                          top: -2,
                          child: Container(
                            key: Key('tab-badge-$label'),
                            padding: const EdgeInsets.symmetric(horizontal: 5),
                            decoration: BoxDecoration(color: Paper.accent, borderRadius: BorderRadius.circular(8)),
                            child: Text(
                              badge > 99 ? '99+' : '$badge',
                              style: Txt.caption.copyWith(color: Paper.onInverse),
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
                const SizedBox(height: 4),
                Text(label, maxLines: 1, style: Txt.caption.copyWith(color: color)),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
