import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart' show RenderRepaintBoundary;
import 'package:path_provider/path_provider.dart';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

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

/// Any number of minutes a day, 5 to 720 (the core keeps the same limits); null if cancelled.
Future<int?> _askGoalMinutes(BuildContext context, int? current) {
  final field = TextEditingController(text: '${current ?? ''}');
  String? error;
  return showDialog<int>(
    context: context,
    animationStyle: einkStyle,
    barrierColor: Paper.dim,
    builder: (context) => StatefulBuilder(
      builder: (context, setState) {
        void submit() {
          final m = int.tryParse(field.text.trim());
          if (m == null || m < 5 || m > 720) return setState(() => error = 'Enter 5 to 720 minutes.');
          Navigator.of(context).pop(m);
        }

        return BtAlert(
          title: 'Custom Goal',
          message: 'How many minutes do you want to read each day?',
          field: AlertField(
            fieldKey: const Key('goal-minutes'),
            controller: field,
            hint: 'Minutes',
            number: true,
            error: error,
            onSubmitted: (_) => submit(),
          ),
          action: 'Set',
          actionKey: const Key('goal-minutes-set'),
          onAction: submit,
        );
      },
    ),
  );
}

/// Daily Goal (Figma 7.9). 0 is No Goal: any reading keeps the streak.
Future<bool> showDailyGoalSheet(BuildContext context, int current) async {
  var pick = current;
  bool custom() => !const [0, 10, 15, 30, 45, 60].contains(pick);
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
            ])
              OptionChip(key: Key('goal-$m'), label: label, on: pick == m, onTap: () => setState(() => pick = m)),
            OptionChip(
              key: const Key('goal-custom'),
              label: custom() ? 'Custom: $pick min' : 'Custom',
              on: custom(),
              onTap: () async {
                final m = await _askGoalMinutes(context, custom() ? pick : null);
                if (m != null && context.mounted) setState(() => pick = m);
              },
            ),
            OptionChip(
              key: const Key('goal-0'),
              label: 'No Goal',
              on: pick == 0,
              onTap: () => setState(() => pick = 0),
            ),
          ],
        ),
        const SizedBox(height: 16),
        Text('With No Goal, any reading counts.', style: Txt.footnote),
      ],
    ),
  );
  return saved == true;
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
    final hours = r.seconds / 3600;
    return Padding(
      padding: const EdgeInsets.only(bottom: 16),
      child: GestureDetector(
        key: const Key('recap-banner'),
        onTap: () =>
            SplitDetail.navigator(context)
                .push(MaterialPageRoute<void>(builder: (_) => const RecapPage(previous: true))),
        child: Container(
          padding: const EdgeInsets.fromLTRB(16, 14, 14, 14),
          decoration: BoxDecoration(color: Paper.accentTint, borderRadius: BorderRadius.circular(20)),
          child: Row(
            children: [
              BtIcon('sparkles', size: 18, color: Paper.accent),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('Your ${monthNames[r.month - 1]} Recap', style: Txt.headline.copyWith(height: 1.2)),
                    const SizedBox(height: 2),
                    Text(
                      [
                        if (r.chapters > 0) '${r.chapters} chapter${r.chapters == 1 ? '' : 's'}',
                        hours >= 1 ? '${hours.round()} hour${hours.round() == 1 ? '' : 's'}' : hoursMinutes(r.seconds),
                      ].join(' · '),
                      style: Txt.footnote.copyWith(height: 1.2),
                    ),
                  ],
                ),
              ),
              if (r.covers.isNotEmpty) ...[
                const SizedBox(width: 12),
                // Overlapping covers, each ringed in bg-raised (Figma 7.3).
                SizedBox(
                  width: 30 + 18.0 * (r.covers.length - 1),
                  height: 45,
                  child: Stack(
                    children: [
                      for (final (i, b) in r.covers.indexed)
                        Positioned(
                          left: 18.0 * i,
                          child: Container(
                            width: 30,
                            height: 45,
                            padding: const EdgeInsets.all(2),
                            decoration: BoxDecoration(color: Paper.panel, borderRadius: BorderRadius.circular(4)),
                            child: BookCover(title: b.title, path: b.coverPath, url: b.coverUrl, radius: 3),
                          ),
                        ),
                    ],
                  ),
                ),
              ],
              const SizedBox(width: 12),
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
                              style: Txt.body.copyWith(
                                fontSize: 15,
                                fontWeight: FontWeight.w500,
                                fontVariations: const [FontVariation.weight(500)],
                                color: Paper.fg2,
                              ),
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
