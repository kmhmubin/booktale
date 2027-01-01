part of 'reader_page.dart';

/// The page that reads [book]: Original Pages for a PDF, unless Read as Text was its last view.
Widget readerFor(BookItem book, {int? startChapter}) => book.pdf && !book.pdfAsText
    ? PdfReaderPage(book: book, startChapter: startChapter)
    : ReaderPage(book: book, startChapter: startChapter);

/// Swap the two views of a PDF, keeping the place.
Future<void> _switchPdfView(BuildContext context, BookItem book, {required bool asText}) async {
  await pdfSetAsText(bookId: book.id, on_: asText);
  if (!context.mounted) return;
  await Navigator.of(context).pushReplacement(
    PageRouteBuilder<void>(
      transitionDuration: Motion.quick,
      pageBuilder: (_, _, _) => asText ? ReaderPage(book: book) : PdfReaderPage(book: book),
      transitionsBuilder: (_, a, _, child) => fadeIn(a, child),
    ),
  );
}

/// How the pages are coloured.
enum _PdfLook {
  original('Original'),
  paper('Paper'),
  dark('Dark');

  const _PdfLook(this.label);
  final String label;
}

/// A PDF's Original Pages: scroll or swipe through them as printed, zoom, search, copy, contents and bookmarks.
/// Same controls and habits as [ReaderPage] (tap for the controls, volume keys, tap edges, 10 s before a place counts).
class PdfReaderPage extends StatefulWidget {
  const PdfReaderPage({super.key, required this.book, this.startChapter});

  final BookItem book;
  final int? startChapter;

  @override
  State<PdfReaderPage> createState() => _PdfReaderPageState();
}

class _PdfReaderPageState extends State<PdfReaderPage> {
  static const _screen = MethodChannel('booktale/screen');
  static const _keys = MethodChannel('booktale/keys');

  PdfView? _view;
  List<ChapterItem> _chapters = const [];
  ReaderSettings? _settings;
  var _pdf = PdfViewerController();

  // An open PDF keeps the pictures of every page it has shown: a long sitting with a big scan would fill the memory.
  // So big files are only read where you are, and opened anew (same page) after [_enough] of them.
  static const _big = 40 << 20, _enough = 64 << 20;
  int _bytes = 0, _opening = 0;
  final _seen = <int>{};
  PdfTextSearcher? _searcher;
  final _find = TextEditingController();
  Timer? _findWait;
  bool _finding = false;
  bool _chrome = false, _gone = false, _wantText = false, _switching = false;
  bool _opened = false; // the pages are on screen
  Object? _error;
  late int _page; // from 0
  late int _openedPage;
  final _openedTime = DateTime.now();
  bool _readHere = false;
  Map<int, int> _marks = const {}; // page → bookmark id
  bool _paged = appPref(key: 'pdf.paged') == '1';
  _PdfLook _look = _PdfLook.values.asNameMap()[appPref(key: 'pdf.look')] ?? _PdfLook.original;

  Timer? _clock, _saveSoon;
  int _active = 0;
  DateTime _touched = DateTime.now();

  int get _pages => _view!.pages;
  int get _chapter => max(0, _view!.chapterPages.lastIndexWhere((p) => p <= _page));

  @override
  void initState() {
    super.initState();
    pdfrxFlutterInitialize();
    PdfText.finished.addListener(_textFinished);
    _keys.setMethodCallHandler((c) async {
      if (c.method == 'turn' && ModalRoute.of(context)?.isCurrent == true) _turn(c.arguments as int);
    });
    _clock = Timer.periodic(const Duration(seconds: 1), (_) {
      final life = WidgetsBinding.instance.lifecycleState;
      final front = life == null || life == AppLifecycleState.resumed;
      // A voice reading another book counts its own time.
      if (front && !listening.playing && DateTime.now().difference(_touched) < const Duration(minutes: 3)) _active++;
      if (_active >= 30) _flushTime();
    });
    _init();
  }

  Future<void> _init() async {
    try {
      final (view, chapters, settings) = await (
        pdfView(bookId: widget.book.id),
        bookChapters(bookId: widget.book.id),
        readerSettings(bookId: widget.book.id),
      ).wait;
      if (!mounted) return;
      final start = widget.startChapter;
      _page = start != null && start < view!.chapterPages.length ? view.chapterPages[start] : view!.page;
      _openedPage = _page;
      final path = view.path;
      if (path != null) _bytes = File(path).lengthSync();
      setState(() {
        _view = view;
        _chapters = chapters;
        _settings = settings;
      });
      if (settings.keepScreenOn) _screen.invokeMethod<void>('keepOn', true).ignore();
      if (settings.volumeKeys) _screen.invokeMethod<void>('volumeKeys', true).ignore();
      if (settings.orientation != 'auto') {
        SystemChrome.setPreferredOrientations(
          settings.orientation == 'portrait'
              ? const [DeviceOrientation.portraitUp, DeviceOrientation.portraitDown]
              : const [DeviceOrientation.landscapeLeft, DeviceOrientation.landscapeRight],
        );
      }
      _loadMarks();
      if (view.path != null) _setBars();
    } catch (e) {
      if (mounted) setState(() => _error = e);
    }
  }

  @override
  void dispose() {
    _gone = true;
    Future<void>.delayed(const Duration(seconds: 1), () => Sync.auto('close'));
    PdfText.finished.removeListener(_textFinished);
    _saveSoon?.cancel();
    if (!_switching) _save();
    _clock?.cancel();
    _flushTime();
    _findWait?.cancel();
    _searcher?.dispose();
    _find.dispose();
    _keys.setMethodCallHandler(null);
    if (_settings?.volumeKeys ?? false) _screen.invokeMethod<void>('volumeKeys', false).ignore();
    if (_settings?.keepScreenOn ?? false) _screen.invokeMethod<void>('keepOn', false).ignore();
    if ((_settings?.orientation ?? 'auto') != 'auto') SystemChrome.setPreferredOrientations(const []);
    final mine = navFadeColor.value;
    WidgetsBinding.instance
      ..addPostFrameCallback((_) {
        if (navFadeColor.value == mine) navFadeColor.value = null;
      })
      ..ensureVisualUpdate();
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
    super.dispose();
  }

  void _flushTime() {
    if (_active == 0) return;
    final seconds = _active;
    _active = 0;
    _recordTime(this, widget.book.id, seconds);
  }

  // --- place ---

  Future<void> _save() async {
    if (_view == null || !_opened) return;
    if (!_readHere) {
      if (_page == _openedPage && DateTime.now().difference(_openedTime) < const Duration(seconds: 10)) return;
      _readHere = true;
    }
    await pdfSavePage(bookId: widget.book.id, page: _page).catchError((_) {});
  }

  void _onPage(int? number) {
    if (number == null || _gone || !_opened || number - 1 == _page) return;
    _touched = DateTime.now();
    final was = _chapter;
    setState(() => _page = number - 1);
    // Reading on into the next chapter, or to the last page. A jump further away reads nothing.
    if (_chapter == was + 1) _chapterRead(was);
    if (_page == _pages - 1) _chapterRead(_chapter);
    _saveSoon?.cancel(); // flicking through hundreds of pages saves once
    _saveSoon = Timer(const Duration(milliseconds: 400), () {
      _save();
      if (_seen.length * (_bytes / _pages) > _enough) _freshen();
    });
    _seen.add(_page);
  }

  Offset? _spot; // the middle of the screen, from the page's corner

  /// Once the page has stood still for a moment.
  Future<void> _freshen() async {
    final controller = _pdf, opening = _opening;
    var last = Rect.zero;
    while (true) {
      if (_gone || !_opened || opening != _opening || !controller.isReady) return;
      if (!_finding && controller.currentZoom <= controller.coverScale * 1.05 && controller.visibleRect == last) break;
      last = controller.visibleRect;
      await Future<void>.delayed(const Duration(seconds: 1));
    }
    _seen.clear();
    _searcher?.dispose();
    _searcher = null;
    _spot = last.center - controller.layout.pageLayouts[_page].topLeft;
    setState(() {
      _opened = false;
      _opening++;
      _pdf = PdfViewerController();
    });
  }

  bool _jumping = false;

  void _chapterRead(int c) {
    if (_jumping || c >= _chapters.length) return;
    final id = _chapters[c].id;
    statsChapterRead(chapterId: id, offsetMinutes: DateTime.now().timeZoneOffset.inMinutes).then((_) {
      if (mounted) setState(() => _chapters = withRead(_chapters, id));
    }).ignore();
  }

  Future<void> _go(int page) async {
    if (!_opened) return;
    _jumping = true;
    await _pdf.goToPage(
      pageNumber: page.clamp(0, _pages - 1) + 1,
      anchor: _paged ? PdfPageAnchor.all : PdfPageAnchor.top,
      duration: Duration.zero,
    );
    _jumping = false;
  }

  /// A page on or back; in Scroll, a screen less a couple of lines.
  void _turn(int dir) {
    if (!_opened) return;
    _touched = DateTime.now();
    if (_paged) {
      final to = _page + dir;
      if (to < 0 || to >= _pages) return;
      _pdf.goToPage(pageNumber: to + 1, anchor: PdfPageAnchor.all, duration: Paper.eink ? Duration.zero : Motion.quick);
      return;
    }
    final r = _pdf.visibleRect;
    _pdf.goTo(
      _pdf.calcMatrixFor(r.center + Offset(0, dir * r.height * 0.88), zoom: _pdf.currentZoom),
      duration: Paper.eink ? Duration.zero : Motion.quick,
    );
  }

  // --- controls ---

  void _setBars() => _chrome || !(_settings?.hideStatusBar ?? true)
      ? SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge)
      : SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);

  void _setChrome(bool on) {
    if (on == _chrome) return;
    setState(() => _chrome = on);
    _setBars();
  }

  bool _tapped(BuildContext context, PdfViewerController _, PdfViewerGeneralTapHandlerDetails d) {
    _touched = DateTime.now();
    if (d.type != PdfViewerGeneralTapType.tap) return false; // double tap zooms, long press selects
    Toast.hide();
    if (_pdf.textSelectionDelegate.hasSelectedText) return false; // clears it
    final x = d.localPosition.dx / MediaQuery.sizeOf(context).width;
    // Only at the page's own size: zoomed in, a tap near the edge is just a tap.
    final edges = (_paged && _pdf.currentZoom <= _pdf.coverScale * 1.05) || (_settings?.tapEdges ?? false);
    if (!_chrome && edges && x < (_paged ? 0.28 : 0.15)) {
      _turn(-1);
    } else if (!_chrome && edges && x > (_paged ? 0.72 : 0.85)) {
      _turn(1);
    } else {
      _setChrome(!_chrome);
    }
    return true;
  }

  Future<void> _loadMarks() async {
    final marks = await pdfMarkPages(bookId: widget.book.id);
    if (mounted) setState(() => _marks = {for (final m in marks) m.page: m.id.toInt()});
  }

  Future<void> _toggleMark() async {
    final had = _marks[_page];
    if (had != null) {
      await deleteBookmark(id: had);
    } else {
      final at = await pdfMarkPlace(bookId: widget.book.id, page: _page);
      await addBookmark(
        bookId: widget.book.id,
        chapterId: at.chapterId,
        paragraphIndex: at.block,
        charOffset: 0,
        text: 'Page ${_page + 1}',
      );
    }
    await _loadMarks();
    if (mounted) Toast.show(context, had == null ? l10n.pageBookmarked : l10n.bookmarkRemoved, icon: 'bookmark');
  }

  // --- Read as Text ---

  bool get _canText => _view!.state != 2;

  /// Search goes through every page, all of which then stay in memory; past this size Read as Text has its own search.
  bool get _canFind => _canText && _bytes < 300 << 20;

  Future<void> _readAsText() async {
    if (_view!.state == 1) {
      _switching = true;
      _saveSoon?.cancel();
      await _save();
      if (mounted) await _switchPdfView(context, widget.book, asText: true);
      return;
    }
    setState(() => _wantText = true);
    PdfText.start(first: widget.book.id);
  }

  Future<void> _textFinished() async {
    if (PdfText.finished.value != widget.book.id) return;
    final (view, chapters) = await (pdfView(bookId: widget.book.id), bookChapters(bookId: widget.book.id)).wait;
    if (!mounted || view == null) return;
    setState(() {
      _view = view;
      _chapters = chapters; // found in the text, when the PDF had no contents list
    });
    _loadMarks();
    if (!_wantText) return;
    setState(() => _wantText = false);
    if (view.state == 1) return _readAsText();
    Toast.show(context, 'This book has no text to read. Its pages are pictures.', icon: 'alert');
  }

  // --- search ---

  void _openSearch() {
    if (_bytes > _big) _pdf.document.loadPagesProgressively().ignore(); // unmeasured pages have no text to search
    _searcher ??= PdfTextSearcher(_pdf)
      ..addListener(() {
        if (mounted) setState(() {});
      });
    setState(() {
      _finding = true;
      _chrome = false;
    });
  }

  void _typed(String q) {
    _findWait?.cancel();
    _findWait = Timer(const Duration(milliseconds: 350), () {
      q.trim().isEmpty
          ? _searcher?.resetTextSearch()
          : _searcher?.startTextSearch(q.trim(), caseInsensitive: true, goToFirstMatch: true);
    });
  }

  void _closeSearch() {
    _findWait?.cancel();
    _searcher?.resetTextSearch();
    _find.clear();
    setState(() => _finding = false);
  }

  // --- sheets ---

  void _showContents(BuildContext context) {
    final p = Palette.of(context);
    var tab = 0;
    final marks = _marks.keys.toList()..sort();
    showBtSheet<void>(
      context,
      title: l10n.contents,
      sidePanel: true,
      builder: (context, setSheet) {
        return SizedBox(
          height: MediaQuery.sizeOf(context).height * 0.7,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Segments(labels: [l10n.chapters, l10n.bookmarks], index: tab, onChanged: (i) => setSheet(() => tab = i)),
              const SizedBox(height: 14),
              Expanded(
                child: SwipeTabs(
                  index: tab,
                  onChanged: (i) => setSheet(() => tab = i),
                  stillFor: () => 0,
                  bleed: 20,
                  builder: (tab, _, _) {
                    final pages = tab == 0 ? _view!.chapterPages : marks;
                    return pages.isEmpty
                    ? Text(
                        l10n.chooseBookmarkPageInTheMore,
                        textAlign: TextAlign.center,
                        style: Txt.footnote.copyWith(color: p.fg2),
                      )
                    : ListView.builder(
                        key: ValueKey(tab),
                        controller: ScrollController(initialScrollOffset: tab == 0 ? max(0, (_chapter - 3) * 51.0) : 0),
                        itemExtent: 51,
                        itemCount: tab == 0 ? min(pages.length, _chapters.length) : pages.length,
                        itemBuilder: (context, i) {
                          final on = tab == 0 && i == _chapter;
                          final done = tab == 0 && !on && _chapters[i].isRead ? Paper.doneOf(p.fg, p.fg2) : null;
                          return GestureDetector(
                            behavior: HitTestBehavior.opaque,
                            onTap: () {
                              Navigator.of(context).pop();
                              _go(pages[i]);
                            },
                            child: Container(
                              padding: const EdgeInsets.symmetric(horizontal: 10),
                              decoration: on
                                  ? BoxDecoration(
                                      color: p.accent.withValues(alpha: 0.12),
                                      borderRadius: BorderRadius.circular(14),
                                    )
                                  : null,
                              child: Row(
                                children: [
                                  Expanded(
                                    child: Text(
                                      tab == 0 ? _chapters[i].title : 'Page ${pages[i] + 1}',
                                      semanticsLabel: done == null ? null : '${_chapters[i].title}, read',
                                      style: Txt.body.copyWith(color: done ?? p.fg),
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                    ),
                                  ),
                                  const SizedBox(width: 12),
                                  if (tab == 0)
                                    Text('${pages[i] + 1}', style: Txt.footnote.copyWith(color: on ? p.accent : done ?? p.fg2)),
                                ],
                              ),
                            ),
                          );
                        },
                      );
                  },
                ),
              ),
            ],
          ),
        );
      },
    );
  }

  Future<void> _goToPage(BuildContext context) async {
    final field = TextEditingController();
    int? page() => switch (int.tryParse(field.text.trim())) {
      final n? when n >= 1 && n <= _pages => n - 1,
      _ => null,
    };
    final to = await showBtDialog<int>(
      context: context,
      barrierColor: Paper.dim,
      builder: (context) => BtAlert(
        title: 'Go to Page',
        message: '1 to $_pages',
        field: AlertField(
          fieldKey: const Key('pdf-goto'),
          controller: field,
          hint: '${_page + 1}',
          number: true,
          onSubmitted: (_) => Navigator.of(context).pop(page()),
        ),
        action: 'Go',
        actionKey: const Key('pdf-goto-go'),
        onAction: () => Navigator.of(context).pop(page()),
      ),
    );
    if (to != null) _go(to);
  }

  Future<void> _more(BuildContext anchor) async {
    final marked = _marks.containsKey(_page);
    Widget row(String id, String label, {String? icon, Widget? leading}) => Builder(
      builder: (context) => MenuRow(
        key: Key('pdf-$id'),
        label: label,
        icon: icon,
        leading: leading,
        onTap: () => Navigator.of(context).pop(id),
      ),
    );
    final pick = await showPopover<String>(
      anchor,
      anchor: rectOf(anchor),
      width: 218,
      above: true,
      items: (context) => [
        if (_canText) ...[row('text', 'Read as Text', icon: 'text-font'), const MenuGap()],
        row(
          'bookmark',
          marked ? l10n.removeBookmark : l10n.bookmarkPage,
          leading: BtIcon('bookmark', color: marked ? Palette.of(context).accent : null),
        ),
        if (_canFind) row('search', 'Search', icon: 'search'),
        row('goto', 'Go to Page', icon: 'book-open'),
        const MenuGap(),
        row('turn', _paged ? 'Scroll' : 'Turn Pages', icon: _paged ? 'list' : 'layers'),
        const MenuGap(),
        for (final l in _PdfLook.values)
          row('look-${l.name}', l.label, leading: l == _look ? const BtIcon('tick') : const SizedBox()),
      ],
    );
    if (pick == null || !mounted) return;
    switch (pick) {
      case 'text':
        await _readAsText();
      case 'bookmark':
        await _toggleMark();
      case 'search':
        _openSearch();
      case 'goto':
        if (anchor.mounted) await _goToPage(anchor);
      case 'turn':
        final at = _page;
        setState(() => _paged = !_paged);
        setAppPref(key: 'pdf.paged', value: _paged ? '1' : '0').ignore();
        WidgetsBinding.instance.addPostFrameCallback((_) => _go(at)); // the new layout keeps the page
      default:
        final look = _PdfLook.values.byName(pick.substring(5));
        setState(() => _look = look);
        setAppPref(key: 'pdf.look', value: look.name).ignore();
    }
  }

  // --- build ---

  Widget _problem(String title, String text) => Scaffold(
    backgroundColor: Paper.bg,
    body: Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(title, style: Txt.headline, textAlign: TextAlign.center),
            const SizedBox(height: 8),
            Text(
              text,
              style: Txt.subhead.copyWith(color: Paper.fg2),
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 20),
            if (_view?.state == 1) ...[
              PillButton(label: 'Read as Text', onTap: () => _switchPdfView(context, widget.book, asText: true)),
              const SizedBox(height: 8),
            ],
            LinkButton(label: l10n.close, onTap: () => Navigator.of(context).pop()),
          ],
        ),
      ),
    ),
  );

  Color get _ground => switch (_look) {
    _PdfLook.original => Paper.t.dark ? const Color(0xFF1B1917) : const Color(0xFFE6E2DA),
    _PdfLook.paper => const Color(0xFFE9E1D0),
    _PdfLook.dark => const Color(0xFF0E0D0C),
  };

  PdfViewerParams _params(BuildContext context, Palette p) => PdfViewerParams(
    backgroundColor: _ground,
    layoutStrategy: SequentialPagesLayout(
      scrollDirection: _paged ? Axis.horizontal : Axis.vertical,
      spacing: 8,
      margin: _paged ? 0 : 4,
      fitMode: _paged ? PdfFitMode.fit : PdfFitMode.fill,
    ),
    paging: _paged ? const PdfPaging() : null,
    pageDropShadow: null,
    darkMode: _look == _PdfLook.dark ? const PdfDarkModeSettings() : null,
    pageImageColorFilter: _look == _PdfLook.paper
        ? const ColorFilter.mode(Color(0xFFF6F1E7), BlendMode.multiply)
        : null,
    // Page pictures kept in memory: enough for the pages around, little enough for a 3–4 GB phone.
    maxImageBytesCachedOnMemory: 48 << 20,
    matchTextColor: p.accent.withValues(alpha: 0.25),
    activeMatchTextColor: p.accent.withValues(alpha: 0.5),
    scrollPhysics: PdfViewerParams.getScrollPhysics(context),
    textSelectionParams: PdfTextSelectionParams(enabled: _canText), // nothing to select in a scan: don't look
    behaviorControlParams: PdfViewerBehaviorControlParams(loadPageDimensionsOnDemand: _bytes > _big),
    onViewerReady: (_, controller) {
      final spot = _spot;
      _spot = null;
      if (spot != null) {
        controller.goTo(
          controller.calcMatrixFor(controller.layout.pageLayouts[_page].topLeft + spot),
          duration: Duration.zero,
        );
      }
      _opened = true;
      if (!_gone) setState(() {});
    },
    onPageChanged: _onPage,
    onInteractionStart: (_) {
      _touched = DateTime.now();
      if (_chrome) _setChrome(false);
    },
    onGeneralTap: _tapped,
    pagePaintCallbacks: [if (_finding && _searcher != null) _searcher!.pageTextMatchPaintCallback],
    linkHandlerParams: PdfLinkHandlerParams(
      linkColor: Colors.transparent,
      onLinkTap: (link) {
        final url = link.url;
        if (link.dest != null) {
          _jumping = true;
          _pdf.goToDest(link.dest).whenComplete(() => _jumping = false);
        } else if (url != null && const ['http', 'https', 'mailto'].contains(url.scheme)) {
          openInBrowser('$url');
        }
      },
    ),
    loadingBannerBuilder: (_, _, _) =>
        _opening > 0 ? const SizedBox.shrink() : const Center(child: LoadingCat(width: 132)),
    errorBannerBuilder: (_, _, _, _) =>
        _problem('Couldn’t Open This Book', 'The file is damaged. Remove it and add it again.'),
    viewerOverlayBuilder: (context, size, handleLinkTap) => [
      if (!_paged && _pages > 3)
        PdfViewerScrollThumb(
          controller: _pdf,
          thumbSize: const Size(64, 34),
          margin: 0,
          thumbBuilder: (context, size, page, _) => AnimatedOpacity(
            opacity: _chrome ? 1 : 0,
            duration: Motion.quick,
            child: IgnorePointer(
              ignoring: !_chrome,
              child: Container(
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: p.raised,
                  borderRadius: const BorderRadius.horizontal(left: Radius.circular(17)),
                ),
                child: Text('${page ?? _page + 1}', style: Txt.caption.copyWith(color: p.fg)),
              ),
            ),
          ),
        ),
    ],
  );

  @override
  Widget build(BuildContext context) {
    final view = _view;
    if (_error != null) return _problem('Couldn’t Open This Book', '$_error');
    if (view == null) return Scaffold(backgroundColor: Paper.bg, body: const SizedBox.expand());
    final path = view.path;
    if (path == null) {
      return _problem(
        'This Book Isn’t on This Device',
        'Add the file again from Library to keep reading where you were.',
      );
    }
    final ground = _ground;
    if (!ZoomRoute.lifting(context, ground) && navFadeColor.value != ground) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) navFadeColor.value = ground;
      });
    }
    final p = _look == _PdfLook.dark || (_look == _PdfLook.original && Paper.t.dark) ? Palette.dark : Palette.light;
    final icons = p == Palette.dark ? Brightness.light : Brightness.dark;
    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: SystemUiOverlayStyle(
        statusBarColor: const Color(0x00000000),
        statusBarIconBrightness: icons,
        systemNavigationBarColor: const Color(0x00000000),
        systemNavigationBarIconBrightness: icons,
        systemNavigationBarContrastEnforced: false,
      ),
      child: PaletteScope(
        palette: p,
        child: Scaffold(
          backgroundColor: ground,
          resizeToAvoidBottomInset: false,
          body: Builder(
            builder: (context) => Stack(
              children: [
                Positioned.fill(
                  key: const Key('pdf-viewer'),
                  child: PdfViewer(
                    PagesRef(path, _opening),
                    key: ValueKey(_opening),
                    controller: _pdf,
                    initialPageNumber: _page + 1,
                    params: _params(context, p),
                  ),
                ),
                // The status bar and controls stay readable over the page.
                _Edge(top: true, look: ReaderLook('pdf', '', ground, p.fg), visible: _chrome),
                _Edge(top: false, look: ReaderLook('pdf', '', ground, p.fg), visible: _chrome),
                _Chrome(visible: _chrome, top: true, child: _topBar(p)),
                _Chrome(visible: _chrome && !_finding, top: false, child: _pill(p)),
                if (_finding)
                  Positioned(
                    left: 12,
                    right: 12,
                    bottom: max(barBottom(context), MediaQuery.viewInsetsOf(context).bottom + 8),
                    child: _findBar(p),
                  ),
                if (_wantText) Positioned(left: 0, right: 0, bottom: barBottom(context) + 64, child: _preparing(p)),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _topBar(Palette p) => Padding(
    padding: const EdgeInsets.fromLTRB(16, 14, 16, 0),
    child: Row(
      children: [
        GlassButton(
          key: const Key('pdf-close'),
          icon: 'close',
          iconSize: 22,
          label: l10n.close,
          onTap: () => Navigator.of(context).maybePop(),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: Center(
            child: Glass(
              radius: 18,
              color: p.raised,
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (_chapter < _chapters.length)
                      Text(
                        _chapters[_chapter].title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: Txt.subhead.copyWith(color: p.fg),
                      ),
                    Text(
                      '${_page + 1} of $_pages',
                      key: const Key('pdf-page'),
                      style: Txt.caption.copyWith(color: p.fg2),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
        const SizedBox(width: 54), // as wide as the close button, so the title is centred
      ],
    ),
  );

  Widget _pill(Palette p) => Glass(
    radius: 26,
    color: p.raised,
    child: Padding(
      padding: const EdgeInsets.all(4),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          _PillButton(
            icon: 'back',
            size: 18,
            label: l10n.previousChapter,
            onTap: _chapter > 0 ? () => _go(_view!.chapterPages[_chapter - 1]) : null,
          ),
          const _Divider(),
          Builder(
            builder: (context) => _PillButton(
              key: const Key('pdf-contents'),
              icon: 'list',
              label: l10n.contents,
              onTap: () => _showContents(context),
            ),
          ),
          if (_canText)
            _PillButton(key: const Key('pdf-as-text'), icon: 'text-font', label: 'Read as Text', onTap: _readAsText),
          if (_canFind) _PillButton(key: const Key('pdf-find'), icon: 'search', label: 'Search', onTap: _openSearch),
          Builder(
            builder: (context) =>
                _PillButton(key: const Key('pdf-more'), icon: 'more', label: l10n.more, onTap: () => _more(context)),
          ),
          const _Divider(),
          _PillButton(
            icon: 'chev-right',
            size: 18,
            label: l10n.nextChapter,
            onTap: _chapter < _view!.chapterPages.length - 1 ? () => _go(_view!.chapterPages[_chapter + 1]) : null,
          ),
        ],
      ),
    ),
  );

  Widget _findBar(Palette p) {
    final s = _searcher!;
    final n = s.matches.length;
    final status = _find.text.trim().isEmpty
        ? ''
        : n > 0
        ? '${(s.currentIndex ?? 0) + 1} of $n${s.isSearching ? '…' : ''}'
        : s.isSearching
        ? 'Searching…'
        : 'No matches';
    return Glass(
      radius: 26,
      color: p.raised,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 4, 4, 4),
        child: Row(
          children: [
            Expanded(
              child: Material(
                type: MaterialType.transparency,
                child: TextField(
                  key: const Key('pdf-find-field'),
                  controller: _find,
                  autofocus: true,
                  onChanged: _typed,
                  textInputAction: TextInputAction.search,
                  onSubmitted: (_) => s.goToNextMatch(),
                  cursorColor: p.accent,
                  style: Txt.body.copyWith(color: p.fg),
                  decoration: InputDecoration.collapsed(
                    hintText: 'Search this book',
                    hintStyle: Txt.body.copyWith(color: p.fg2),
                  ),
                ),
              ),
            ),
            const SizedBox(width: 8),
            Text(
              status,
              key: const Key('pdf-find-count'),
              style: Txt.caption.copyWith(color: p.fg2),
            ),
            _PillButton(icon: 'chev-up', size: 18, label: 'Previous match', onTap: n > 0 ? s.goToPrevMatch : null),
            _PillButton(
              key: const Key('pdf-find-next'),
              icon: 'chev-down',
              size: 18,
              label: 'Next match',
              onTap: n > 0 ? s.goToNextMatch : null,
            ),
            _PillButton(key: const Key('pdf-find-close'), icon: 'close', label: l10n.close, onTap: _closeSearch),
          ],
        ),
      ),
    );
  }

  Widget _preparing(Palette p) => Center(
    child: Glass(
      radius: 22,
      color: p.raised,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(18, 0, 2, 0),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            ValueListenableBuilder(
              valueListenable: PdfText.progress,
              builder: (_, at, _) => Text(
                at != null && at.$1 == widget.book.id ? 'Preparing text… ${(at.$2 * 100).round()}%' : 'Preparing text…',
                style: Txt.subhead.copyWith(color: p.fg),
              ),
            ),
            _PillButton(icon: 'close', size: 16, label: l10n.close, onTap: () => setState(() => _wantText = false)),
          ],
        ),
      ),
    ),
  );
}
