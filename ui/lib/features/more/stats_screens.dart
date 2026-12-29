import 'package:material_ui/material_ui.dart';

import '../../src/rust/api/stats.dart';
import '../../theme/components.dart';
import 'stats_page.dart';

/// Most Read (Figma 7.9): every novel read in the period, ranked by time.
class MostReadPage extends StatefulWidget {
  const MostReadPage({super.key, required this.range});

  final StatsRange range;

  @override
  State<MostReadPage> createState() => _MostReadPageState();
}

class _MostReadPageState extends State<MostReadPage> {
  late var range = widget.range;
  StatsView? v;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final asked = range;
    final r = await statsView(range: asked, offsetMinutes: tzOffset);
    if (mounted && asked == range) setState(() => v = r);
  }

  @override
  Widget build(BuildContext context) {
    final v = this.v;
    final list = v?.mostRead ?? const <MostRead>[];
    final secs = list.fold(0, (n, m) => n + m.seconds);
    return TitlePage(
      key: const Key('stats-most-read-page'),
      children: [
        pageTitle('Most Read'),
        PeriodSwitch(
          range: range,
          onChanged: (r) {
            setState(() => range = r);
            _load();
          },
        ),
        const SizedBox(height: 16),
        if (v != null)
          StatCard(
            padding: const EdgeInsets.only(bottom: 4),
            child: Column(
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(18, 16, 18, 6),
                  child: CardHead(
                    cap(rangeWords(range)),
                    note: list.isEmpty
                        ? null
                        : '${list.length} novel${list.length == 1 ? '' : 's'} · ${hoursMinutes(secs)}',
                  ),
                ),
                if (list.isEmpty)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(18, 6, 18, 14),
                    child: Text(
                      range == StatsRange.all ? 'No reading yet.' : 'No reading ${rangeWords(range)} yet.',
                      style: StatTxt.note,
                    ),
                  ),
                ...mostReadRows(list),
              ],
            ),
          ),
      ],
    );
  }
}
