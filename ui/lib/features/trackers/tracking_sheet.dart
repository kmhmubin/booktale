import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../src/rust/api/library.dart' show appPref;
import '../../src/rust/api/trackers.dart';
import '../../theme/components.dart';
import '../../theme/loading_cat.dart';
import '../../theme/paper.dart';
import '../more/settings_pages.dart' show SwitchRow;
import '../browse/browse.dart' show openInBrowser;
import 'trackers.dart';

const _months = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];
const _statuses = [
  ('reading', 'Reading'),
  ('planning', 'Plan to Read'),
  ('completed', 'Completed'),
  ('on_hold', 'On Hold'),
  ('dropped', 'Dropped'),
  ('rereading', 'Rereading'),
];

/// Services that keep a list entry private (Track Privately).
const _canHide = {'anilist', 'mangabaka', 'novilist', 'hardcover'};

String _statusName(String s) => _statuses.firstWhere((e) => e.$1 == s, orElse: () => (s, 'Reading')).$2;

String _date(String ymd) {
  final d = DateTime.tryParse(ymd);
  return d == null ? 'Not yet' : '${d.day} ${_months[d.month - 1]} ${d.year}';
}

String _ymd(DateTime d) => d.toIso8601String().substring(0, 10);

String _count(num n) {
  final s = n.toInt().toString();
  return s.replaceAllMapped(RegExp(r'\B(?=(\d{3})+$)'), (_) => ',');
}

String _chapter(double c) => c == c.roundToDouble() ? _count(c) : c.toString();

/// Scores on a service's own scale: (label, 0–100). [scale] from the account (bt-core `Me.scale`).
List<(String, double)> _scores(String scale) {
  String n(num v) => v == v.roundToDouble() ? '${v.toInt()}' : '$v';
  switch (scale) {
    case 'none':
      return const [];
    case '10.5':
      return [for (var i = 2; i <= 20; i++) (n(i / 2), i * 5.0)];
    case '100':
      return [for (var i = 5; i <= 100; i += 5) ('$i', i.toDouble())];
    case '5':
      return [for (var i = 1; i <= 5; i++) ('$i', i * 20.0)];
    case '3':
      return const [('😞', 100 / 3), ('😐', 200 / 3), ('🙂', 100)];
    case 'stars':
      return [for (var i = 1; i <= 10; i++) ('★${n(i / 2)}', i * 10.0)];
    default:
      if (scale.startsWith('step:')) {
        final step = (int.tryParse(scale.substring(5)) ?? 10).clamp(5, 50);
        return [for (var i = step; i <= 100; i += step) ('$i', i.toDouble())];
      }
      return [for (var i = 1; i <= 10; i++) ('$i', i * 10.0)];
  }
}

String _scaleNote(Tracker t, String scale) => switch (scale) {
  '10.5' => '${t.name} uses a 10-point scale with halves.',
  '100' => '${t.name} uses a 100-point scale.',
  '5' => '${t.name} uses a 5-point scale.',
  '3' => '${t.name} uses three faces.',
  'stars' => '${t.name} uses five stars with halves.',
  _ when scale.startsWith('step:') => '${t.name} scores out of 100.',
  _ => '${t.name} uses a 10-point scale.',
};

/// A word for a 0–100 score, so a number means something at a glance (MyAnimeList's words).
String _scoreWord(double v) => switch (v) {
  >= 95 => 'Masterpiece',
  >= 85 => 'Great',
  >= 75 => 'Very Good',
  >= 65 => 'Good',
  >= 55 => 'Fine',
  >= 45 => 'Average',
  >= 35 => 'Bad',
  >= 25 => 'Very Bad',
  >= 15 => 'Horrible',
  _ => 'Appalling',
};

String _scoreLabel(String scale, double score) {
  if (score <= 0) return 'Add score';
  final all = _scores(scale);
  if (all.isEmpty) return '—';
  return all.reduce((a, b) => (a.$2 - score).abs() <= (b.$2 - score).abs() ? a : b).$1;
}

TrackerEntry _with(
  TrackerEntry e, {
  String? status,
  double? chapter,
  double? score,
  String? started,
  String? finished,
  bool? private,
}) => TrackerEntry(
  service: e.service,
  remoteId: e.remoteId,
  title: e.title,
  url: e.url,
  status: status ?? e.status,
  chapter: chapter ?? e.chapter,
  total: e.total,
  score: score ?? e.score,
  started: started ?? e.started,
  finished: finished ?? e.finished,
  private: private ?? e.private,
  pending: e.pending,
  problem: e.problem,
);

/// Connect sheet (7.56, 2.24i). True once signed in.
Future<bool> connectTracker(BuildContext context, Tracker t) async {
  final go = await showBtSheet<bool>(
    context,
    title: '',
    header: (_, _) => const SizedBox.shrink(),
    builder: (context, _) => Padding(
      padding: const EdgeInsets.fromLTRB(4, 14, 4, 0),
      child: Column(
        key: const Key('tracker-connect'),
        mainAxisSize: MainAxisSize.min,
        children: [
          TrackerLogo(t, size: 64, radius: 16),
          const SizedBox(height: 14),
          Text('Connect ${t.name}', style: Txt.section),
          const SizedBox(height: 14),
          Text(
            'Sign in on ${t.name}’s website. Booktale only updates your list.',
            textAlign: TextAlign.center,
            style: Txt.body.copyWith(color: Paper.fg2),
          ),
          const SizedBox(height: 20),
          SizedBox(
            width: double.infinity,
            child: PillButton(
              key: const Key('tracker-continue'),
              label: 'Continue',
              height: 52,
              onTap: () => Navigator.of(context).pop(true),
            ),
          ),
          const SizedBox(height: 14),
          GestureDetector(
            onTap: () => Navigator.of(context).pop(false),
            child: Text(
              'Cancel',
              style: Txt.button.copyWith(color: Paper.fg2, fontWeight: FontWeight.w500, fontVariations: const [FontVariation.weight(500)]),
            ),
          ),
        ],
      ),
    ),
  );
  if (go != true || !context.mounted) return false;
  if (!await Trackers.available(t)) {
    if (context.mounted) Toast.show(context, '${t.name} sign-in isn’t set up in this build', icon: 'alert');
    return false;
  }
  try {
    final name = await Trackers.signIn(t);
    if (name == null) return false;
    if (context.mounted) Toast.show(context, 'Connected as $name', icon: 'tick', done: true);
    return true;
  } catch (e) {
    // The service's own words help when it refuses for a reason other than a wrong password.
    final why = e is PlatformException ? e.message ?? '' : '$e';
    final detail = why.isEmpty || why.contains('signin') ? '' : ': $why';
    if (context.mounted) Toast.show(context, 'Couldn’t sign in to ${t.name}$detail', icon: 'alert');
    return false;
  }
}

/// Tracking (Figma 2.24): the novel's entry on each service. Returns when closed; [onChanged] after any change
/// so the header chips follow.
Future<void> showTrackingSheet(
  BuildContext context, {
  required int bookId,
  required String title,
  VoidCallback? onChanged,
}) => showBtSheet<void>(
  context,
  title: 'Tracking',
  maxHeight: 0.9,
  builder: (context, _) => _Tracking(bookId: bookId, title: title, onChanged: onChanged),
);

class _Tracking extends StatefulWidget {
  const _Tracking({required this.bookId, required this.title, this.onChanged});

  final int bookId;
  final String title;
  final VoidCallback? onChanged;

  @override
  State<_Tracking> createState() => _TrackingState();
}

class _TrackingState extends State<_Tracking> {
  List<TrackerEntry> _entries = const [];
  double _local = 0;
  String? _justLinked;

  @override
  void initState() {
    super.initState();
    _load().then((_) => _pull());
  }

  Future<void> _load() async {
    final e = await bookTrackers(bookId: widget.bookId);
    final local = await trackerLocalChapter(bookId: widget.bookId);
    if (mounted) {
      setState(() {
        _entries = e;
        _local = local;
      });
    }
  }

  /// Opening the sheet looks at each service (titles, totals). With "Get progress from trackers" on, a list
  /// that's ahead moves Booktale forward.
  Future<void> _pull() async {
    var ahead = 0.0;
    String? from;
    for (final e in _entries) {
      final a = await Trackers.auth(e.service);
      if (a == null) continue;
      try {
        final r = await trackerPull(bookId: widget.bookId, service: e.service, auth: a);
        if (r != null && r.chapter > ahead) (ahead, from) = (r.chapter, e.service);
      } catch (err) {
        await Trackers.failed(e.service, err);
      }
    }
    if (from != null && ahead.floor() > _local && (appPref(key: 'track.pull') ?? 'on') == 'on') {
      await trackerApplyProgress(bookId: widget.bookId, chapter: ahead.floor());
      if (mounted) {
        Toast.show(context, 'Read through chapter ${ahead.floor()} on ${trackerOf(from).name}', icon: 'tick');
      }
      widget.onChanged?.call();
    }
    await _load();
  }

  Future<void> _update(TrackerEntry changed) async {
    setState(() => _entries = [for (final e in _entries) e.service == changed.service ? changed : e]);
    final a = await Trackers.auth(changed.service);
    try {
      final saved = await trackerUpdate(bookId: widget.bookId, changed: changed, auth: a);
      if (saved.problem == 'signin') await Trackers.failed(saved.service, 'signin');
    } catch (_) {}
    await _load();
  }

  Future<void> _add(Tracker t) async {
    if (Trackers.login(t.id) == null || Trackers.login(t.id)!.expired) {
      if (!await connectTracker(context, t) || !mounted) return;
    }
    await _link(t);
  }

  Future<void> _link(Tracker t, {bool again = false}) async {
    _lastLinked = t.id;
    final a = await Trackers.auth(t.id);
    if (a == null || !mounted) return;
    final picked = await showBtSheet<(TrackerHit, bool)>(
      context,
      title: 'Link to ${t.name}',
      maxHeight: 0.9,
      builder: (context, _) => _LinkSheet(tracker: t, auth: a, query: widget.title, chapter: _local),
    );
    if (picked == null || !mounted) return;
    final (hit, private) = picked;
    try {
      if (again) await trackerUnlink(bookId: widget.bookId, service: t.id, remote: false);
      final e = await trackerLink(
        bookId: widget.bookId,
        service: t.id,
        auth: a,
        remoteId: hit.remoteId,
        title: hit.title,
        private: private,
        today: Trackers.today(),
      );
      _justLinked = 'Linked · chapter ${_chapter(e.chapter)} sent';
      await Trackers.sync(widget.bookId, force: true); // a list further ahead marks chapters read here
      await _load();
      widget.onChanged?.call();
    } catch (err) {
      await Trackers.failed(t.id, err);
      if (mounted) Toast.show(context, 'Couldn’t link to ${t.name}', icon: 'alert');
    }
  }

  Future<void> _stop(TrackerEntry e) async {
    final t = trackerOf(e.service);
    final go = await showDialog<bool>(
      context: context,
      animationStyle: einkStyle,
      builder: (c) => BtAlert(
        title: 'Stop Tracking?',
        message: 'Your ${t.name} list stays as it is.',
        action: 'Stop Tracking',
        actionKey: const Key('tracker-stop'),
        destructive: true,
        onAction: () => Navigator.of(c).pop(true),
      ),
    );
    if (go != true || !mounted) return;
    await trackerUnlink(bookId: widget.bookId, service: e.service, remote: false);
    await _load();
    widget.onChanged?.call();
    if (!mounted) return;
    Toast.show(
      context,
      'Stopped Tracking',
      icon: 'tick',
      undo: () async {
        await trackerRestore(bookId: widget.bookId, entry: e, remoteId: e.remoteId);
        await _load();
        widget.onChanged?.call();
      },
    );
  }

  Future<void> _menu(TrackerEntry e, Rect anchor) async {
    final t = trackerOf(e.service);
    final v = await showPopover<String>(
      context,
      anchor: anchor,
      width: 240,
      items: (context) => [
        if (e.url.isNotEmpty) ...[
          MenuRow(label: 'Open on ${t.name}', icon: 'external', onTap: () => Navigator.of(context).pop('open')),
          MenuRow(label: 'Copy Link', icon: 'share', onTap: () => Navigator.of(context).pop('copy')),
        ],
        if (_canHide.contains(e.service))
          MenuRow(
            label: e.private ? 'Track Publicly' : 'Track Privately',
            icon: e.private ? 'eye' : 'eye-off',
            onTap: () => Navigator.of(context).pop('private'),
          ),
        MenuRow(label: 'Search Again', icon: 'search', onTap: () => Navigator.of(context).pop('search')),
        const MenuGap(),
        MenuRow(
          key: const Key('tracker-menu-stop'),
          label: 'Stop Tracking',
          icon: 'close',
          color: Paper.danger,
          onTap: () => Navigator.of(context).pop('stop'),
        ),
      ],
    );
    if (!mounted) return;
    switch (v) {
      case 'open':
        openInBrowser(e.url);
      case 'copy':
        await Clipboard.setData(ClipboardData(text: e.url));
        if (mounted) Toast.show(context, 'Link copied', icon: 'tick');
      case 'private':
        await _update(_with(e, private: !e.private));
      case 'search':
        await _link(t, again: true);
      case 'stop':
        await _stop(e);
    }
  }

  Future<void> _status(TrackerEntry e, Rect anchor) async {
    final v = await showPopover<String>(
      context,
      anchor: anchor,
      width: 220,
      items: (context) => [
        for (final (id, name) in _statuses)
          MenuRow(
            key: Key('tracker-status-$id'),
            label: name,
            trailing: id == e.status ? BtIcon('tick', size: 16, color: Paper.accent) : null,
            onTap: () => Navigator.of(context).pop(id),
          ),
      ],
    );
    if (v == null || v == e.status) return;
    final today = Trackers.today();
    await _update(
      _with(
        e,
        status: v,
        started: v == 'reading' && e.started.isEmpty ? today : null,
        finished: v == 'completed' && e.finished.isEmpty ? today : null,
        chapter: v == 'completed' && e.total > 0 ? e.total.toDouble() : null,
      ),
    );
  }

  Future<void> _chapterSheet(TrackerEntry e) async {
    var n = e.chapter.floor();
    final mine = _local.floor();
    final v = await showBtSheet<int>(
      context,
      title: 'Chapter',
      confirmKey: const Key('tracker-chapter-done'),
      onConfirm: (c) async => Navigator.of(c).pop(n),
      builder: (context, setState) => Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              GlassButton(icon: 'minus', label: 'Fewer', onTap: () => setState(() => n = (n - 1).clamp(0, 99999))),
              SizedBox(
                width: 140,
                child: Column(
                  children: [
                    Text(_count(n), key: const Key('tracker-chapter-value'), style: Txt.largeTitle),
                    if (e.total > 0) Text('of ${_count(e.total)}', style: Txt.footnote),
                  ],
                ),
              ),
              GlassButton(
                icon: 'add',
                label: 'More',
                onTap: () => setState(() => n = e.total > 0 ? (n + 1).clamp(0, e.total) : n + 1),
              ),
            ],
          ),
          const SizedBox(height: 18),
          if (mine > 0 && mine != n)
            SoftButton(label: 'Use Chapter $mine', onTap: () => setState(() => n = mine)),
        ],
      ),
    );
    if (v == null || v == e.chapter.floor()) return;
    final done = e.total > 0 && v >= e.total && (appPref(key: 'track.complete') ?? 'on') == 'on';
    await _update(
      _with(
        e,
        chapter: v.toDouble(),
        status: done ? 'completed' : (e.status == 'planning' && v > 0 ? 'reading' : null),
        finished: done && e.finished.isEmpty ? Trackers.today() : null,
        started: v > 0 && e.started.isEmpty ? Trackers.today() : null,
      ),
    );
  }

  /// Score (2.24e): one big value on the service's own scale, a word for it, and a slider. Not a grid of numbers.
  Future<void> _scoreSheet(TrackerEntry e) async {
    final t = trackerOf(e.service);
    final scale = Trackers.login(e.service)?.scale ?? '10';
    final all = _scores(scale);
    if (all.isEmpty) return;
    int nearest(double v) {
      var best = 0;
      for (var i = 1; i < all.length; i++) {
        if ((all[i].$2 - v).abs() < (all[best].$2 - v).abs()) best = i;
      }
      return best;
    }

    int? i = e.score > 0 ? nearest(e.score) : null; // null: not scored yet
    final suffix = scaleSuffix(scale)?.trim();
    final v = await showBtSheet<double>(
      context,
      title: 'Score',
      confirmKey: const Key('tracker-score-done'),
      onConfirm: (c) async => Navigator.of(c).pop(i == null ? null : all[i!].$2),
      builder: (context, setState) {
        final at = i ?? nearest(70);
        void go(int n) => setState(() => i = n.clamp(0, all.length - 1));
        return Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            // Same as the Chapter sheet: − · big number · +. A new score starts mid-scale.
            Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                _Repeat(
                  onStep: () => go(i == null ? at : at - 1),
                  child: GlassButton(
                    key: const Key('tracker-score-fewer'),
                    icon: 'minus',
                    label: 'Lower',
                    onTap: () => go(i == null ? at : at - 1),
                  ),
                ),
                SizedBox(
                  width: 160,
                  child: Column(
                    children: [
                      Text.rich(
                        TextSpan(
                          text: i == null ? '—' : all[i!].$1,
                          children: [
                            if (i != null && suffix != null)
                              TextSpan(
                                text: ' $suffix',
                                style: Txt.body.copyWith(color: Paper.fg2),
                              ),
                          ],
                        ),
                        key: const Key('tracker-score-value'),
                        style: Txt.largeTitle,
                      ),
                      Text(
                        i == null
                            ? 'Not scored'
                            : scale == '3'
                            ? const ['Didn’t like it', 'It was OK', 'Liked it'][i!]
                            : _scoreWord(all[i!].$2),
                        key: const Key('tracker-score-word'),
                        style: Txt.footnote,
                      ),
                    ],
                  ),
                ),
                _Repeat(
                  onStep: () => go(i == null ? at : at + 1),
                  child: GlassButton(
                    key: const Key('tracker-score-more'),
                    icon: 'add',
                    label: 'Higher',
                    onTap: () => go(i == null ? at : at + 1),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 16),
            if (e.score > 0)
              GestureDetector(
                key: const Key('tracker-score-remove'),
                behavior: HitTestBehavior.opaque,
                onTap: () => Navigator.of(context).pop(0.0),
                child: Padding(
                  padding: const EdgeInsets.only(bottom: 12),
                  child: Text('Remove Score', style: Txt.button.copyWith(color: Paper.danger)),
                ),
              ),
            Text(_scaleNote(t, scale), textAlign: TextAlign.center, style: Txt.footnote),
          ],
        );
      },
    );
    if (v != null && v != e.score) await _update(_with(e, score: v));
  }

  Future<void> _datesSheet(TrackerEntry e) async {
    var started = e.started, finished = e.finished;
    Future<String?> pick(BuildContext c, String now) async {
      // showDatePicker's own dialog, opened here so E-ink can drop its transition.
      final d = await showDialog<DateTime>(
        context: c,
        animationStyle: einkStyle,
        builder: (_) => DatePickerDialog(
          initialDate: DateTime.tryParse(now) ?? DateTime.now(),
          firstDate: DateTime(1990),
          lastDate: DateTime.now(),
        ),
      );
      return d == null ? null : _ymd(d);
    }

    final ok = await showBtSheet<bool>(
      context,
      title: 'Dates',
      onConfirm: (c) async => Navigator.of(c).pop(true),
      builder: (context, setState) => Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Panel(
            indent: 16,
            color: Paper.selected,
            children: [
              for (final (label, value, set) in [
                ('Started', started, (String v) => started = v),
                ('Finished', finished, (String v) => finished = v),
              ])
                MenuRow(
                  label: label,
                  detail: _date(value),
                  trailing: value.isEmpty
                      ? null
                      : GestureDetector(onTap: () => setState(() => set('')), child: const BtIcon('close', size: 16)),
                  onTap: () async {
                    final v = await pick(context, value);
                    if (v != null) setState(() => set(v));
                  },
                ),
            ],
          ),
          const SizedBox(height: 14),
          if (finished != Trackers.today())
            SoftButton(label: 'Finished Today', onTap: () => setState(() => finished = Trackers.today())),
        ],
      ),
    );
    if (ok == true && (started != e.started || finished != e.finished)) {
      await _update(_with(e, started: started, finished: finished));
    }
  }

  /// A stat, value only (Komikku-style); [hint] dims a placeholder such as "Score" when nothing is set.
  Widget _cell(Widget value, {Key? key, void Function(Rect)? onTap, int flex = 1}) => Expanded(
    flex: flex,
    child: Builder(
      builder: (b) => GestureDetector(
        key: key,
        behavior: HitTestBehavior.opaque,
        onTap: onTap == null ? null : () => onTap(rectOf(b)),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 12),
          child: Center(child: value),
        ),
      ),
    ),
  );

  Widget _value(String text, {bool hint = false, String? suffix}) => Text.rich(
    TextSpan(
      text: text,
      children: [
        if (suffix != null)
          TextSpan(
            text: suffix,
            style: Txt.footnote.copyWith(color: Paper.fg2),
          ),
      ],
    ),
    style: Txt.body.copyWith(color: hint ? Paper.fg2 : Paper.fg),
    maxLines: 1,
    overflow: TextOverflow.ellipsis,
  );

  Widget _bar() => Container(width: 1, height: 24, color: Paper.sep);

  /// "Started 3 Jan 2026 · Finished 9 Feb 2026"; Finished only once set.
  String _dates(TrackerEntry e) {
    if (e.started.isEmpty && e.finished.isEmpty) return 'Add Dates';
    return [
      if (e.started.isNotEmpty) 'Started ${_date(e.started)}',
      if (e.finished.isNotEmpty) 'Finished ${_date(e.finished)}',
    ].join(' · ');
  }

  Widget _card(TrackerEntry e) {
    final t = trackerOf(e.service);
    final login = Trackers.login(e.service);
    final scale = login?.scale ?? '10';
    final signIn = e.problem == 'signin' || login == null || login.expired;
    final linked = _justLinked != null && _lastLinked == e.service;
    // The title only when the service matched a different name: a wrong match shows itself.
    final sub = linked
        ? _justLinked!
        : e.pending
        ? 'Waiting to send'
        : e.title.trim().toLowerCase() != widget.title.trim().toLowerCase()
        ? e.title
        : null;
    final suffix = scaleSuffix(scale);
    return Container(
      key: Key('tracker-card-${e.service}'),
      decoration: BoxDecoration(color: Paper.selected, borderRadius: BorderRadius.circular(20)),
      child: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 10, 6, 4),
            child: Row(
              children: [
                // Tap: open on the service; hold: copy the link (as in Komikku).
                GestureDetector(
                  key: Key('tracker-logo-${e.service}'),
                  onTap: e.url.isEmpty ? null : () => openInBrowser(e.url),
                  onLongPress: e.url.isEmpty
                      ? null
                      : () async {
                          await Clipboard.setData(ClipboardData(text: e.url));
                          if (mounted) Toast.show(context, 'Link copied', icon: 'tick');
                        },
                  child: Stack(
                    clipBehavior: Clip.none,
                    children: [
                      TrackerLogo(t, size: 32),
                      if (e.private)
                        Positioned(
                          right: -5,
                          bottom: -5,
                          child: Container(
                            key: Key('tracker-private-${e.service}'),
                            width: 18,
                            height: 18,
                            alignment: Alignment.center,
                            decoration: BoxDecoration(
                              color: Paper.inverse,
                              shape: BoxShape.circle,
                              border: Border.all(color: Paper.selected, width: 2),
                            ),
                            child: BtIcon('eye-off', size: 10, color: Paper.onInverse),
                          ),
                        ),
                    ],
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  // Tap the name to search again (link a different match).
                  child: GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: () => _link(t, again: true),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(t.name, style: Txt.headline),
                        if (sub != null)
                          Text(
                            sub,
                            style: Txt.footnote.copyWith(color: linked ? Paper.accent : Paper.fg2),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                      ],
                    ),
                  ),
                ),
                if (signIn)
                  Padding(
                    padding: const EdgeInsets.only(right: 6),
                    child: TintButton(
                      key: Key('tracker-signin-${e.service}'),
                      label: 'Reconnect',
                      onTap: () => _add(t),
                    ),
                  ),
                Builder(
                  builder: (b) => GlassButton(
                    key: Key('tracker-more-${e.service}'),
                    icon: 'more',
                    label: 'More',
                    size: 34,
                    iconSize: 18,
                    onTap: () => _menu(e, rectOf(b)),
                  ),
                ),
              ],
            ),
          ),
          Opacity(
            // Out of date while signed out: still editable, sent once signed in.
            opacity: signIn ? 0.55 : 1,
            child: Column(
              children: [
                Row(
                  children: [
                    _cell(
                      flex: 4,
                      _value(_statusName(e.status)),
                      key: Key('tracker-status-${e.service}'),
                      onTap: (r) => _status(e, r),
                    ),
                    _bar(),
                    _cell(
                      flex: 5,
                      _value(_chapter(e.chapter), suffix: e.total > 0 ? ' / ${_count(e.total)}' : null),
                      key: Key('tracker-chapter-${e.service}'),
                      onTap: (_) => _chapterSheet(e),
                    ),
                    if (scale != 'none') ...[
                      _bar(),
                      _cell(
                        flex: 3,
                        e.score <= 0
                            ? _value('Add Score', hint: true)
                            : _value(_scoreLabel(scale, e.score), suffix: suffix),
                        key: Key('tracker-score-${e.service}'),
                        onTap: (_) => _scoreSheet(e),
                      ),
                    ],
                  ],
                ),
                GestureDetector(
                  key: Key('tracker-dates-${e.service}'),
                  behavior: HitTestBehavior.opaque,
                  onTap: () => _datesSheet(e),
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(14, 0, 14, 12),
                    child: Row(
                      children: [
                        BtIcon('clock', size: 13, color: Paper.fg2),
                        const SizedBox(width: 6),
                        Expanded(
                          child: Text(
                            _dates(e),
                            style: Txt.footnote.copyWith(color: Paper.fg2),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  String? _lastLinked;

  @override
  Widget build(BuildContext context) {
    final linked = {for (final e in _entries) e.service};
    final rest = [
      for (final t in trackers)
        if (!linked.contains(t.id)) t,
    ];
    return SingleChildScrollView(
      key: const Key('tracking-sheet'),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (final e in _entries) ...[_card(e), const SizedBox(height: 12)],
          if (rest.isNotEmpty) ...[
            if (_entries.isNotEmpty) ...[
              const SizedBox(height: 6),
              Padding(
                padding: const EdgeInsets.only(left: 14, bottom: 6),
                child: Text('Add', style: Txt.caption.copyWith(color: Paper.fg2)),
              ),
            ],
            Panel(
              indent: 54,
              radius: 20,
              color: Paper.selected,
              children: [
                for (final t in rest)
                  GestureDetector(
                    key: Key('tracker-add-${t.id}'),
                    behavior: HitTestBehavior.opaque,
                    onTap: () => _add(t),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                      child: Row(
                        children: [
                          TrackerLogo(t, size: 28, radius: 7),
                          const SizedBox(width: 12),
                          Expanded(child: Text(t.name, style: Txt.body)),
                          Container(
                            width: 28,
                            height: 28,
                            alignment: Alignment.center,
                            decoration: BoxDecoration(color: Paper.accentTint, shape: BoxShape.circle),
                            child: Semantics(
                              label: 'Add ${t.name}',
                              child: BtIcon('add', size: 15, color: Paper.accent),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
              ],
            ),
          ],
          const SizedBox(height: 14),
          Text('Updates as you read. Tap a value to change it.', style: Txt.footnote),
        ],
      ),
    );
  }
}

/// " /10" after a score, so 8 and 80 on two services don't look like they disagree.
String? scaleSuffix(String scale) => switch (scale) {
  '10' || '10.5' => ' /10',
  '100' => ' /100',
  '5' => ' /5',
  _ when scale.startsWith('step:') => ' /100',
  _ => null, // faces and stars carry their own scale
};

/// Link to… (Figma 2.25): search the service, pick the novel. Pops (hit, private).
class _LinkSheet extends StatefulWidget {
  const _LinkSheet({required this.tracker, required this.auth, required this.query, required this.chapter});

  final Tracker tracker;
  final TrackerAuth auth;
  final String query;
  final double chapter;

  @override
  State<_LinkSheet> createState() => _LinkSheetState();
}

class _LinkSheetState extends State<_LinkSheet> {
  late final _field = TextEditingController(text: widget.query);
  List<TrackerHit>? _hits;
  String? _error;
  var _pick = 0;
  var _private = false;

  @override
  void initState() {
    super.initState();
    _search();
  }

  @override
  void dispose() {
    _field.dispose();
    super.dispose();
  }

  Future<void> _search() async {
    setState(() {
      _hits = null;
      _error = null;
    });
    try {
      final h = await trackerSearch(service: widget.tracker.id, auth: widget.auth, query: _field.text.trim());
      if (mounted) {
        setState(() {
          _hits = h;
          _pick = 0;
        });
      }
    } catch (e) {
      await Trackers.failed(widget.tracker.id, e);
      if (mounted) {
        setState(() {
          _hits = const [];
          _error = '$e'.contains('signin')
              ? 'Reconnect ${widget.tracker.name} to search'
              : 'Couldn’t reach ${widget.tracker.name}';
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = widget.tracker;
    final hits = _hits;
    final chapter = widget.chapter.floor();
    return Column(
      key: const Key('tracker-link'),
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Container(
          height: 44,
          padding: const EdgeInsets.symmetric(horizontal: 14),
          decoration: BoxDecoration(color: Paper.selected, borderRadius: BorderRadius.circular(22)),
          child: Row(
            children: [
              BtIcon('search', size: 16, color: Paper.fg2),
              const SizedBox(width: 8),
              Expanded(
                child: TextField(
                  key: const Key('tracker-search'),
                  controller: _field,
                  style: Txt.body,
                  textInputAction: TextInputAction.search,
                  decoration: const InputDecoration.collapsed(hintText: 'Search'),
                  onSubmitted: (_) => _search(),
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),
        Flexible(
          child: hits == null
              ? const Padding(
                  padding: EdgeInsets.all(32),
                  child: Center(child: LoadingCat()),
                )
              : hits.isEmpty
              ? Padding(
                  padding: const EdgeInsets.all(28),
                  child: Text(_error ?? 'No Results', textAlign: TextAlign.center, style: Txt.footnote),
                )
              : ListView.builder(
                  shrinkWrap: true,
                  itemCount: hits.length,
                  itemBuilder: (context, i) {
                    final h = hits[i];
                    return GestureDetector(
                      key: Key('tracker-hit-$i'),
                      behavior: HitTestBehavior.opaque,
                      onTap: () => setState(() => _pick = i),
                      child: Container(
                        margin: const EdgeInsets.only(bottom: 8),
                        padding: const EdgeInsets.all(10),
                        decoration: BoxDecoration(
                          color: i == _pick ? Paper.accentTint : Paper.selected,
                          borderRadius: BorderRadius.circular(16),
                        ),
                        child: Row(
                          children: [
                            ClipRRect(
                              borderRadius: BorderRadius.circular(6),
                              child: SizedBox(
                                width: 40,
                                height: 58,
                                child: h.cover.isEmpty
                                    ? ColoredBox(color: Paper.sep)
                                    : Image.network(
                                        h.cover,
                                        fit: BoxFit.cover,
                                        errorBuilder: (_, _, _) => ColoredBox(color: Paper.sep),
                                      ),
                              ),
                            ),
                            const SizedBox(width: 12),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  if (i == 0)
                                    Text(
                                      'Best match',
                                      style: Txt.caption.copyWith(color: Paper.accent, fontWeight: FontWeight.w600, fontVariations: const [FontVariation.weight(600)]),
                                    ),
                                  Text(h.title, style: Txt.body, maxLines: 2, overflow: TextOverflow.ellipsis),
                                  if (h.detail.isNotEmpty)
                                    Text(h.detail, style: Txt.footnote, maxLines: 1, overflow: TextOverflow.ellipsis),
                                ],
                              ),
                            ),
                            const SizedBox(width: 8),
                            Container(
                              width: 20,
                              height: 20,
                              decoration: BoxDecoration(
                                shape: BoxShape.circle,
                                color: i == _pick ? Paper.accent : null,
                                border: Border.all(color: i == _pick ? Paper.accent : Paper.fg2, width: 1.5),
                              ),
                              child: i == _pick ? BtIcon('tick', size: 12, color: Paper.onInverse) : null,
                            ),
                          ],
                        ),
                      ),
                    );
                  },
                ),
        ),
        const SizedBox(height: 12),
        // One action; private is a choice about it, not a second button.
        if (_canHide.contains(t.id)) ...[
          Panel(
            radius: 20,
            color: Paper.selected,
            children: [
              SwitchRow(
                key: const Key('tracker-link-private'),
                label: 'Track Privately',
                detail: 'Only you can see it',
                on: _private,
                onTap: () => setState(() => _private = !_private),
              ),
            ],
          ),
          const SizedBox(height: 12),
        ],
        PillButton(
          key: const Key('tracker-link-sync'),
          label: 'Link to ${t.name}',
          height: 52,
          onTap: hits == null || hits.isEmpty ? null : () => Navigator.of(context).pop((hits[_pick], _private)),
        ),
        const SizedBox(height: 10),
        Text(
          chapter > 0 ? 'Sends chapter $chapter and your status.' : 'Sends your status.',
          textAlign: TextAlign.center,
          style: Txt.footnote,
        ),
      ],
    );
  }
}

/// Holding − or + keeps stepping, like a volume button.
class _Repeat extends StatefulWidget {
  const _Repeat({required this.onStep, required this.child});

  final VoidCallback onStep;
  final Widget child;

  @override
  State<_Repeat> createState() => _RepeatState();
}

class _RepeatState extends State<_Repeat> {
  Timer? _timer;

  void _stop() => _timer?.cancel();

  @override
  void dispose() {
    _stop();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => GestureDetector(
    onLongPressStart: (_) => _timer = Timer.periodic(const Duration(milliseconds: 140), (_) {
      Haptic.tick(); // a tick per step while held
      widget.onStep();
    }),
    onLongPressEnd: (_) => _stop(),
    onLongPressCancel: _stop,
    child: widget.child,
  );
}
