import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart' show RenderRepaintBoundary;
import 'package:path_provider/path_provider.dart';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../src/rust/api/library.dart' show appPref, setAppPref;
import '../../src/rust/api/stats.dart';
import '../../theme/components.dart';
import '../../theme/golpo.dart';
import '../../theme/look.dart';
import '../../theme/paper.dart';
import '../library/library_page.dart' show BookCover;
import 'stats_page.dart' show StatsPrefsCopy, hoursMinutes, tzOffset;

const _screen = MethodChannel('booktale/screen');

const monthNames = [
  'January', 'February', 'March', 'April', 'May', 'June', //
  'July', 'August', 'September', 'October', 'November', 'December',
];

/// Daily Goal (Figma 7.9). 0 is No Goal: any reading keeps the streak.
Future<bool> showDailyGoalSheet(BuildContext context, int current) async {
  var pick = current;
  final saved = await showBtSheet<bool>(
    context,
    title: 'Daily Goal',
    confirmKey: const Key('goal-save'),
    onConfirm: (context) async {
      await setStatsPrefs(prefs: (await statsPrefs()).copy(goalMinutes: pick));
      if (context.mounted) Navigator.of(context).pop(true);
    },
    builder: (context, setState) => Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text('How long do you want to read each day?', style: Txt.subhead.copyWith(color: Paper.fg2)),
        const SizedBox(height: 16),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final (m, label) in const [
              (10, '10 min'),
              (15, '15 min'),
              (30, '30 min'),
              (45, '45 min'),
              (60, '1 hour'),
              (0, 'No Goal'),
            ])
              OptionChip(key: Key('goal-$m'), label: label, on: pick == m, onTap: () => setState(() => pick = m)),
          ],
        ),
        const SizedBox(height: 16),
        Text(
          'With No Goal, any reading counts.',
          style: Txt.footnote,
        ),
      ],
    ),
  );
  return saved == true;
}

const awardIcons = {
  'first-week': 'flame',
  'bookworm': 'book',
  'night-owl': 'moon',
  'finisher': 'check-circle',
  'early-bird': 'sun',
  'marathon': 'clock',
  'month': 'star',
  'library': 'library',
};

// What each award asks for, as the stats count it (bt-core stats.rs awards()).
const _awardText = {
  'first-week': ('You read 7 days in a row.', 'Read 7 days in a row. Rest days count.'),
  'bookworm': ('You read 100 chapters.', 'Read 100 chapters, from any novels.'),
  'night-owl': (
    'You read after 11 pm on 20 different nights. The quiet hours suit you.',
    'Read after 11 pm on 20 different nights.',
  ),
  'finisher': ('You finished 10 novels.', 'Finish 10 novels. Any length counts, even short ones.'),
  'early-bird': ('You read before 7 am on 20 different mornings.', 'Read before 7 am on 20 different mornings.'),
  'marathon': ('You read for 3 hours in one day.', 'Read for 3 hours in one day.'),
  'month': ('You read 30 days in a row.', 'Read 30 days in a row. Rest days count.'),
  'library': ('You read 1,000 chapters.', 'Read 1,000 chapters, from any novels.'),
};

/// Day each award was first seen earned, `{id: unix day}`. Saved the first time the stats load after it is earned.
Map<String, int> awardsEarned(List<AwardItem> awards, int today) {
  final saved = (jsonDecode(appPref(key: 'awards.earned') ?? '{}') as Map).cast<String, int>();
  var changed = false;
  for (final a in awards) {
    if (a.progress >= a.target && !saved.containsKey(a.id)) {
      saved[a.id] = today;
      changed = true;
    }
  }
  if (changed) setAppPref(key: 'awards.earned', value: jsonEncode(saved));
  return saved;
}

/// Award (Figma 7.7 earned, 7.8 in progress).
Future<void> showAwardSheet(BuildContext context, AwardItem a, int? earnedDay) {
  final earned = a.progress >= a.target;
  final text = _awardText[a.id] ?? (a.goal, a.goal);
  final date = earnedDay == null ? null : DateTime.utc(1970).add(Duration(days: earnedDay));
  final progress = a.id == 'marathon'
      ? '${hoursMinutes(a.progress * 60)} of 3 hours'
      : '${a.progress} of ${a.goal.replaceFirst(RegExp(r'^[\d,]+ '), '${_n(a.target)} ')}';
  return showBtSheet<void>(
    context,
    title: 'Award',
    builder: (context, _) => Column(
      key: Key('award-sheet-${a.id}'),
      mainAxisSize: MainAxisSize.min,
      children: [
        const SizedBox(height: 6),
        Container(
          width: 120,
          height: 120,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            color: earned ? Paper.accentTint : Paper.selected,
            border: earned ? Border.all(color: Paper.accent, width: 2) : null,
            boxShadow: earned
                ? [BoxShadow(color: Paper.accent.withValues(alpha: 0.25), blurRadius: 24, offset: const Offset(0, 8))]
                : null,
          ),
          child: Center(child: BtIcon(awardIcons[a.id] ?? 'star', size: 48, color: earned ? Paper.accent : Paper.fg2)),
        ),
        const SizedBox(height: 10),
        Text(a.title, style: Txt.largeTitle.copyWith(fontSize: 24, height: 1.2)),
        const SizedBox(height: 10),
        Text(
          earned ? text.$1 : text.$2,
          textAlign: TextAlign.center,
          style: Txt.body.copyWith(fontSize: 15, color: Paper.fg2),
        ),
        const SizedBox(height: 10),
        if (earned && date != null)
          Text(
            'Earned ${date.day} ${monthNames[date.month - 1]} ${date.year}',
            style: Txt.footnote.copyWith(color: Paper.accent, fontWeight: FontWeight.w500, fontVariations: const [FontVariation.weight(500)]),
          )
        else if (!earned) ...[
          ClipRRect(
            borderRadius: BorderRadius.circular(4),
            child: SizedBox(
              width: 240,
              height: 8,
              child: LinearProgressIndicator(
                value: a.progress / a.target,
                backgroundColor: Paper.selected,
                color: Paper.accent,
              ),
            ),
          ),
          const SizedBox(height: 10),
          Text('$progress · no rush', style: Txt.footnote.copyWith(fontWeight: FontWeight.w500, fontVariations: const [FontVariation.weight(500)])),
        ],
        const SizedBox(height: 18),
        SizedBox(
          width: double.infinity,
          child: earned
              ? PillButton(
                  key: const Key('award-share'),
                  label: 'Share',
                  height: 52,
                  onTap: () => _screen
                      .invokeMethod<void>('share', 'I earned the ${a.title} award on Booktale. ${text.$1}')
                      .catchError((_) {}),
                )
              : SoftButton(label: 'Done', onTap: () => Navigator.of(context).pop()),
        ),
      ],
    ),
  );
}

String _n(int n) => n >= 1000 ? '${n ~/ 1000},${(n % 1000).toString().padLeft(3, '0')}' : '$n';

/// Top Genres (Figma 7.6): the four biggest and Other, as shares of reading time.
class TopGenresCard extends StatelessWidget {
  const TopGenresCard({super.key, required this.genres});

  final List<GenreShare> genres;

  @override
  Widget build(BuildContext context) {
    final total = genres.fold(0, (s, g) => s + g.seconds);
    if (total == 0) return const SizedBox.shrink();
    final top = genres.take(4).toList();
    final other = total - top.fold(0, (s, g) => s + g.seconds);
    final chips = [for (final g in top) (g.name, g.seconds), if (other * 100 ~/ total > 0) ('Other', other)];
    return Container(
      key: const Key('stats-genres'),
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(color: Paper.panel, borderRadius: BorderRadius.circular(20)),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('Top Genres', style: Txt.headline),
          const SizedBox(height: 12),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final (i, (name, secs)) in chips.indexed)
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                  decoration: BoxDecoration(
                    color: i == 0 ? Paper.accentTint : Paper.selected,
                    borderRadius: BorderRadius.circular(14),
                  ),
                  child: Text.rich(
                    TextSpan(
                      children: [
                        TextSpan(
                          text: name,
                          style: TextStyle(color: i == 0 ? Paper.accent : Paper.fg),
                        ),
                        const TextSpan(text: '  '),
                        TextSpan(
                          text: '${(secs * 100 / total).round()}%',
                          style: TextStyle(color: Paper.fg2),
                        ),
                      ],
                    ),
                    style: Txt.subhead,
                  ),
                ),
            ],
          ),
        ],
      ),
    );
  }
}

/// "Your November recap is ready" (Figma 7.3 top): the first week of a month, if last month had reading.
class RecapBanner extends StatefulWidget {
  const RecapBanner({super.key});

  @override
  State<RecapBanner> createState() => _RecapBannerState();
}

class _RecapBannerState extends State<RecapBanner> {
  RecapView? _r;

  @override
  void initState() {
    super.initState();
    if (DateTime.now().day <= 7) {
      statsRecap(previous: true, offsetMinutes: tzOffset).then((r) {
        if (mounted && r.chapters + r.seconds > 0) setState(() => _r = r);
      }, onError: (_) {});
    }
  }

  @override
  Widget build(BuildContext context) {
    final r = _r;
    if (r == null) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(bottom: 16),
      child: GestureDetector(
        key: const Key('recap-banner'),
        onTap: () =>
            Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const RecapPage(previous: true))),
        child: Container(
          height: 46,
          padding: const EdgeInsets.symmetric(horizontal: 16),
          decoration: BoxDecoration(color: Paper.accentTint, borderRadius: BorderRadius.circular(20)),
          child: Row(
            children: [
              BtIcon('sparkles', size: 18, color: Paper.accent),
              const SizedBox(width: 12),
              Expanded(child: Text('Your ${monthNames[r.month - 1]} recap is ready', style: Txt.headline)),
              BtIcon('chev-right', size: 14, color: Paper.fg2),
            ],
          ),
        ),
      ),
    );
  }
}

/// Reading Recap (Figma 7.10): a month in reading, made on the phone.
class RecapPage extends StatefulWidget {
  const RecapPage({super.key, this.previous = false});

  /// Last month (from the banner) or this month so far.
  final bool previous;

  @override
  State<RecapPage> createState() => _RecapPageState();
}

class _RecapPageState extends State<RecapPage> {
  RecapView? _r;
  final _card = GlobalKey(); // the recap, shared as a picture

  /// The recap as a PNG (header, tiles and weeks), with the text as a fallback when drawing fails.
  Future<void> _share(String text) async {
    final box = _card.currentContext?.findRenderObject() as RenderRepaintBoundary?;
    final image = await box?.toImage(pixelRatio: 3);
    final png = await image?.toByteData(format: ui.ImageByteFormat.png);
    image?.dispose();
    if (png == null) {
      await _screen.invokeMethod<void>('share', text).catchError((_) {});
      return;
    }
    final f = File('${(await getTemporaryDirectory()).path}/recap-${DateTime.now().millisecondsSinceEpoch}.png');
    await f.writeAsBytes(png.buffer.asUint8List());
    await _screen.invokeMethod<void>('shareImage', f.path).catchError((_) {});
  }

  @override
  void initState() {
    super.initState();
    statsRecap(previous: widget.previous, offsetMinutes: tzOffset).then((r) {
      if (mounted) setState(() => _r = r);
    });
  }

  @override
  Widget build(BuildContext context) {
    final r = _r;
    if (r == null) return const TitlePage(children: []);
    final month = monthNames[r.month - 1];
    final before = monthNames[(r.month + 10) % 12];
    final diff = r.chapters - r.previousChapters;
    final hours = r.seconds ~/ 3600;
    final maxWeek = r.weeks.fold(1, (m, w) => w > m ? w : m);
    final best = r.weeks.indexOf(maxWeek);
    Widget tile(String value, String label) => Container(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
      decoration: BoxDecoration(color: Paper.panel, borderRadius: BorderRadius.circular(18)),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(value, style: Txt.section, maxLines: 1, overflow: TextOverflow.ellipsis),
          const SizedBox(height: 2),
          Text(label, style: Txt.footnote),
        ],
      ),
    );
    final share = [
      '$month in reading on Booktale: ${r.chapters} chapters',
      if (r.seconds >= 3600) '$hours h',
      if (r.finished > 0) '${r.finished} novel${r.finished == 1 ? '' : 's'} finished',
      if (r.longestStreak > 1) '${r.longestStreak} days in a row',
    ].join(' · ');
    return TitlePage(
      key: const Key('recap-page'),
      children: [
        pageTitle('$month in Reading'),
        // What Share Recap sends: everything from the header to the weeks, on the page colour.
        RepaintBoundary(
          key: _card,
          child: ColoredBox(
            color: Paper.bg,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 16),
                  decoration: BoxDecoration(color: Paper.panel, borderRadius: BorderRadius.circular(24)),
                  child: Row(
                    children: [
                      Golpo('Celebrate', size: 96),
                      const SizedBox(width: 14),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text('${r.chapters}', key: const Key('recap-chapters'), style: Txt.largeTitle),
                            Text(
                              'chapters ${widget.previous ? 'that month' : 'this month'}',
                              style: Txt.body.copyWith(fontSize: 15, fontWeight: FontWeight.w500, fontVariations: const [FontVariation.weight(500)], color: Paper.fg2),
                            ),
                            if (r.previousChapters > 0 && diff != 0)
                              Text(
                                '${diff > 0 ? 'Up' : 'Down'} ${diff.abs()} from $before',
                                style: Txt.footnote.copyWith(color: Paper.accent),
                              ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 16),
                // Rows, not a fixed-ratio grid: tiles grow with the phone's text size.
                for (final (i, pair) in [
                  [
                    tile(r.seconds >= 3600 ? '$hours h' : hoursMinutes(r.seconds), 'reading time'),
                    tile('${r.finished}', 'novel${r.finished == 1 ? '' : 's'} finished'),
                  ],
                  [
                    tile('${r.longestStreak} day${r.longestStreak == 1 ? '' : 's'}', 'longest streak'),
                    tile(r.topGenre ?? '—', 'top genre'),
                  ],
                ].indexed) ...[
                  if (i > 0) const SizedBox(height: 10),
                  IntrinsicHeight(
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Expanded(child: pair[0]),
                        const SizedBox(width: 10),
                        Expanded(child: pair[1]),
                      ],
                    ),
                  ),
                ],
                if (r.mostRead case final m?) ...[
                  const SizedBox(height: 16),
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                    decoration: BoxDecoration(color: Paper.panel, borderRadius: BorderRadius.circular(20)),
                    child: Row(
                      children: [
                        SizedBox(
                          width: 44,
                          height: 66,
                          child: BookCover(
                            title: m.book.title,
                            path: m.book.coverPath,
                            url: m.book.coverUrl,
                            radius: 3,
                          ),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text('Most read', style: Txt.footnote),
                              const SizedBox(height: 2),
                              Text(m.book.title, style: Txt.novelTitleS, maxLines: 1, overflow: TextOverflow.ellipsis),
                              const SizedBox(height: 2),
                              Text(
                                '${r.mostReadChapters} chapter${r.mostReadChapters == 1 ? '' : 's'} · ${hoursMinutes(m.seconds)}',
                                style: Txt.footnote,
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
                const SizedBox(height: 16),
                Container(
                  padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
                  decoration: BoxDecoration(color: Paper.panel, borderRadius: BorderRadius.circular(20)),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('Chapters by week', style: Txt.footnote),
                      const SizedBox(height: 8),
                      SizedBox(
                        height: 113,
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.end,
                          children: [
                            for (final (i, w) in r.weeks.indexed) ...[
                              if (i > 0) const SizedBox(width: 14),
                              Expanded(
                                child: Column(
                                  mainAxisAlignment: MainAxisAlignment.end,
                                  children: [
                                    Container(
                                      height: 4 + 87 * w / maxWeek,
                                      decoration: BoxDecoration(
                                        color: i == best && w > 0 ? Paper.accent : Paper.accentTint,
                                        borderRadius: BorderRadius.circular(8),
                                      ),
                                    ),
                                    const SizedBox(height: 6),
                                    Text('W${i + 1}', style: Txt.caption),
                                  ],
                                ),
                              ),
                            ],
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 16),
        GestureDetector(
          key: const Key('recap-share'),
          onTap: () => _share(share),
          child: Container(
            height: 50,
            decoration: BoxDecoration(color: Paper.inverse, borderRadius: BorderRadius.circular(26)),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                BtIcon('share', size: 16, color: Paper.onInverse),
                const SizedBox(width: 8),
                Text('Share Recap', style: Txt.button.copyWith(color: Paper.onInverse)),
              ],
            ),
          ),
        ),
        const SizedBox(height: 16),
        Text('Made on your device from your own reading. Nothing is uploaded.', style: Txt.footnote),
      ],
    );
  }
}

/// A small card in a theme's colours: "Aa" and a line of book text (Figma 7.14).
class _ThemePreview extends StatelessWidget {
  const _ThemePreview(this.t);

  final Tokens t;

  @override
  Widget build(BuildContext context) => Container(
    width: 240,
    padding: const EdgeInsets.fromLTRB(20, 16, 20, 18),
    decoration: BoxDecoration(color: t.bg, borderRadius: BorderRadius.circular(20)),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text('Aa', style: Txt.reading.copyWith(fontSize: 22, color: t.fg)),
        const SizedBox(height: 8),
        Text(
          'The ink was still wet when the story began.',
          style: Txt.reading.copyWith(fontSize: 14, height: 1.6, color: t.fg2),
        ),
      ],
    ),
  );
}

/// Streak milestones (Figma 7.11 list, 7.14 screen).
const milestones = [7, 30, 100];

/// Streak — Milestone (Figma 7.14): shown instead of Day Complete when the streak reaches 7, 30 or 100 days.
/// Days 7 and 30 unlock a theme (Night Ink, Golden Pages) with a preview and Try.
// Day 100 has no reward (the Lamp icon was dropped); it celebrates with Share.
class MilestonePage extends StatelessWidget {
  const MilestonePage({super.key, required this.days});

  final int days;

  @override
  Widget build(BuildContext context) {
    final pad = MediaQuery.paddingOf(context);
    final reward = Tokens.rewards.entries.where((e) => e.value == days).firstOrNull?.key;
    final name = switch (reward) {
      'nightink' => 'Night Ink',
      'golden' => 'Golden Pages',
      _ => null,
    };
    final line =
        switch (days) {
          7 => 'A whole week of reading.',
          30 => 'A whole month of reading.',
          _ => '$days days of reading. That’s a habit.',
        } +
        (name == null ? '' : ' You unlocked a new theme.');
    return Material(
      key: const Key('milestone'),
      color: Paper.bg,
      child: Padding(
        padding: EdgeInsets.fromLTRB(16, pad.top + 60, 16, pad.bottom + 20),
        child: Column(
          children: [
            const Spacer(),
            Golpo('Celebrate', size: 200),
            const SizedBox(height: 14),
            Text('$days-day streak', style: Txt.largeTitle),
            const SizedBox(height: 14),
            Text(
              line,
              textAlign: TextAlign.center,
              style: Txt.body.copyWith(color: Paper.fg2),
            ),
            if (reward != null) ...[
              const SizedBox(height: 18),
              _ThemePreview(Tokens.themes[reward]!.$1),
              const SizedBox(height: 10),
              Text(name!, style: Txt.headline),
            ],
            const Spacer(flex: 2),
            SizedBox(
              width: double.infinity,
              child: PillButton(
                key: Key(reward == null ? 'milestone-done' : 'milestone-try'),
                label: reward == null ? 'Keep Reading' : 'Try $name',
                height: 52,
                onTap: () {
                  if (reward != null) appLook.set(theme: reward);
                  Navigator.of(context).pop();
                },
              ),
            ),
            const SizedBox(height: 18),
            GestureDetector(
              key: reward == null ? null : const Key('milestone-done'),
              onTap: reward == null
                  ? () => _screen
                        .invokeMethod<void>('share', 'I’ve read $days days in a row on Booktale.')
                        .catchError((_) {})
                  : () => Navigator.of(context).pop(),
              child: Text(reward == null ? 'Share' : 'Not Now', style: Txt.button.copyWith(color: Paper.accent)),
            ),
          ],
        ),
      ),
    );
  }
}
