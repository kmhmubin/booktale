import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../src/rust/api/library.dart' show appPref;
import '../../src/rust/api/trackers.dart';
import '../../theme/components.dart';
import '../../theme/paper.dart';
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
Future<bool> connectTracker(BuildContext context, Tracker t, {bool fromNovel = false}) async {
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
          Text(fromNovel ? 'Sign in to track here' : 'Connect ${t.name}', style: Txt.section),
          const SizedBox(height: 14),
          Text(
            'You’ll sign in on ${t.name}’s website. Booktale can then update your reading list, nothing else.',
            textAlign: TextAlign.center,
            style: Txt.body.copyWith(color: Paper.fg2),
          ),
          const SizedBox(height: 20),
          SizedBox(
            width: double.infinity,
            child: PillButton(
              key: const Key('tracker-continue'),
              label: 'Continue to ${t.name}',
              height: 52,
              onTap: () => Navigator.of(context).pop(true),
            ),
          ),
          const SizedBox(height: 14),
          GestureDetector(
            onTap: () => Navigator.of(context).pop(false),
            child: Text(
              'Cancel',
              style: Txt.button.copyWith(color: Paper.fg2, fontWeight: FontWeight.w500),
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
    if (context.mounted) Toast.show(context, 'Connected as $name', icon: 'tick');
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
      if (!await connectTracker(context, t, fromNovel: true) || !mounted) return;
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
      _justLinked = 'Linked just now · chapter ${_chapter(e.chapter)} sent';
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
      builder: (c) => BtAlert(
        title: 'Stop Tracking?',
        message: 'Your list on ${t.name} stays as it is. Booktale just stops updating it for this novel.',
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
      'Stopped tracking on ${t.name}',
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
        if (mounted) Toast.show(context, 'Copied Link', icon: 'tick');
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
              GlassButton(icon: 'chev-down', label: 'Fewer', onTap: () => setState(() => n = (n - 1).clamp(0, 99999))),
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
            SoftButton(label: 'Use my reading progress ($mine)', onTap: () => setState(() => n = mine)),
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

  Future<void> _scoreSheet(TrackerEntry e) async {
    final t = trackerOf(e.service);
    final scale = Trackers.login(e.service)?.scale ?? '10';
    final all = [('—', 0.0), ..._scores(scale)];
    final now = _scoreLabel(scale, e.score);
    final v = await showBtSheet<double>(
      context,
      title: 'Score',
      maxHeight: 0.8,
      builder: (context, _) => Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Flexible(
            child: SingleChildScrollView(
              child: Wrap(
                spacing: 8,
                runSpacing: 8,
                alignment: WrapAlignment.center,
                children: [
                  for (final (label, score) in all)
                    OptionChip(
                      label: label,
                      on: label == now || (score == 0 && e.score <= 0),
                      onTap: () => Navigator.of(context).pop(score),
                    ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 14),
          Text(
            '${_scaleNote(t, scale)} Scores follow each service’s own scale.',
            textAlign: TextAlign.center,
            style: Txt.footnote,
          ),
        ],
      ),
    );
    if (v != null && v != e.score) await _update(_with(e, score: v));
  }

  Future<void> _datesSheet(TrackerEntry e) async {
    var started = e.started, finished = e.finished;
    Future<String?> pick(BuildContext c, String now) async {
      final d = await showDatePicker(
        context: c,
        initialDate: DateTime.tryParse(now) ?? DateTime.now(),
        firstDate: DateTime(1990),
        lastDate: DateTime.now(),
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
            SoftButton(label: 'Set Finished to Today', onTap: () => setState(() => finished = Trackers.today())),
        ],
      ),
    );
    if (ok == true && (started != e.started || finished != e.finished)) {
      await _update(_with(e, started: started, finished: finished));
    }
  }

  Widget _cell(String label, String value, {Key? key, void Function(Rect)? onTap, bool hint = false, int flex = 1}) =>
      Expanded(
        flex: flex,
        child: Builder(
          builder: (b) => GestureDetector(
            key: key,
            behavior: HitTestBehavior.opaque,
            onTap: onTap == null ? null : () => onTap(rectOf(b)),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(14, 10, 10, 12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(label, style: Txt.caption.copyWith(color: Paper.fg2)),
                  const SizedBox(height: 2),
                  Text(
                    value,
                    style: Txt.body.copyWith(color: hint ? Paper.fg2 : Paper.fg),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ],
              ),
            ),
          ),
        ),
      );

  Widget _line() => Container(height: 1, color: Paper.sep);
  Widget _bar() => Container(width: 1, height: 58, color: Paper.sep);

  Widget _card(TrackerEntry e) {
    final t = trackerOf(e.service);
    final login = Trackers.login(e.service);
    final scale = login?.scale ?? '10';
    final note = e.problem == 'signin' || login == null || login.expired
        ? 'Sign in again to update ${t.name}'
        : e.pending
        ? 'Waiting to send'
        : null;
    return Container(
      key: Key('tracker-card-${e.service}'),
      decoration: BoxDecoration(color: Paper.selected, borderRadius: BorderRadius.circular(20)),
      child: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(14, 12, 4, 10),
            child: Row(
              children: [
                TrackerLogo(t, size: 32),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Text(t.name, style: Txt.headline),
                          if (e.private) ...[
                            const SizedBox(width: 8),
                            BtIcon('eye-off', size: 14, color: Paper.fg2),
                            const SizedBox(width: 3),
                            Text('Private', style: Txt.caption.copyWith(color: Paper.fg2)),
                          ],
                        ],
                      ),
                      Text(e.title, style: Txt.footnote, maxLines: 1, overflow: TextOverflow.ellipsis),
                    ],
                  ),
                ),
                Builder(
                  builder: (b) => GlassButton(
                    key: Key('tracker-more-${e.service}'),
                    icon: 'more',
                    label: 'More',
                    size: 36,
                    iconSize: 18,
                    onTap: () => _menu(e, rectOf(b)),
                  ),
                ),
              ],
            ),
          ),
          if (note != null || (_justLinked != null && _lastLinked == e.service))
            GestureDetector(
              onTap: note != null && note.startsWith('Sign') ? () => _add(t) : null,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(14, 0, 14, 10),
                child: Row(
                  children: [
                    BtIcon(note == null ? 'tick' : 'alert', size: 14, color: note == null ? Paper.accent : Paper.fg2),
                    const SizedBox(width: 6),
                    Expanded(
                      child: Text(
                        note ?? _justLinked!,
                        style: Txt.footnote.copyWith(color: note == null ? Paper.accent : Paper.fg2),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          _line(),
          Row(
            children: [
              _cell(
                flex: 4,
                'Status',
                _statusName(e.status),
                key: Key('tracker-status-${e.service}'),
                onTap: (r) => _status(e, r),
              ),
              _bar(),
              _cell(
                flex: 5,
                'Chapter',
                e.total > 0 ? '${_chapter(e.chapter)} / ${_count(e.total)}' : _chapter(e.chapter),
                key: Key('tracker-chapter-${e.service}'),
                onTap: (_) => _chapterSheet(e),
              ),
              if (scale != 'none') ...[
                _bar(),
                _cell(
                  'Score',
                  flex: 3,
                  _scoreLabel(scale, e.score),
                  hint: e.score <= 0,
                  key: Key('tracker-score-${e.service}'),
                  onTap: (_) => _scoreSheet(e),
                ),
              ],
            ],
          ),
          _line(),
          Row(
            children: [
              _cell('Started', _date(e.started), hint: e.started.isEmpty, onTap: (_) => _datesSheet(e)),
              _bar(),
              _cell('Finished', _date(e.finished), hint: e.finished.isEmpty, onTap: (_) => _datesSheet(e)),
            ],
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
          if (rest.isNotEmpty)
            Panel(
              indent: 16,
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
                          BtIcon('add', size: 15, color: Paper.accent),
                          const SizedBox(width: 4),
                          Text('Add Tracking', style: Txt.body.copyWith(color: Paper.accent)),
                        ],
                      ),
                    ),
                  ),
              ],
            ),
          const SizedBox(height: 14),
          Text('Booktale updates these when you finish a chapter. Tap any value to change it.', style: Txt.footnote),
        ],
      ),
    );
  }
}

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
          _error = '$e'.contains('signin') ? 'Sign in again to search' : 'Couldn’t reach ${widget.tracker.name}';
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
                  child: Center(child: LoadingDot()),
                )
              : hits.isEmpty
              ? Padding(
                  padding: const EdgeInsets.all(28),
                  child: Text(_error ?? 'Nothing found on ${t.name}', textAlign: TextAlign.center, style: Txt.footnote),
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
                                      style: Txt.caption.copyWith(color: Paper.accent, fontWeight: FontWeight.w600),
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
        PillButton(
          key: const Key('tracker-link-sync'),
          label: 'Link and Sync Progress',
          height: 52,
          onTap: hits == null || hits.isEmpty ? null : () => Navigator.of(context).pop((hits[_pick], false)),
        ),
        if (_canHide.contains(t.id)) ...[
          const SizedBox(height: 8),
          SoftButton(
            label: 'Track Privately',
            icon: 'eye-off',
            onTap: hits == null || hits.isEmpty ? null : () => Navigator.of(context).pop((hits[_pick], true)),
          ),
        ],
        const SizedBox(height: 10),
        Text(
          'Your chapter${chapter > 0 ? ' ($chapter)' : ''} and status will be sent to ${t.name}.',
          textAlign: TextAlign.center,
          style: Txt.footnote,
        ),
      ],
    );
  }
}
