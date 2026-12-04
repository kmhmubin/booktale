import 'dart:convert';
import 'dart:io';

import 'package:flutter_driver/flutter_driver.dart' as driver;
import 'package:integration_test/integration_test_driver.dart';

/// Turns each scenario's trace into `build/<scenario>.timeline_summary.json` and
/// prints one table row per scenario (also saved to build/stress_report.json).
Future<void> main() => integrationDriver(
      responseDataCallback: (data) async {
        if (data == null) return;
        final rows = <Map<String, dynamic>>[];
        for (final name in data.keys.where((k) => !k.endsWith('_meta'))) {
          final summary = driver.TimelineSummary.summarize(
            driver.Timeline.fromJson(data[name] as Map<String, dynamic>),
          );
          await summary.writeTimelineToFile(name, pretty: true, includeSummary: true);
          final s = summary.summaryJson;
          rows.add({
            'scenario': name,
            'frames': s['frame_count'],
            'build_avg': s['average_frame_build_time_millis'],
            'build_p99': s['99th_percentile_frame_build_time_millis'],
            'build_worst': s['worst_frame_build_time_millis'],
            'raster_p99': s['99th_percentile_frame_rasterizer_time_millis'],
            'raster_worst': s['worst_frame_rasterizer_time_millis'],
            'missed_build': s['missed_frame_build_budget_count'],
            'missed_raster': s['missed_frame_rasterizer_budget_count'],
            ...?data['${name}_meta'] as Map<String, dynamic>?,
          });
        }
        await File('build/stress_report.json')
            .writeAsString(const JsonEncoder.withIndent('  ').convert(rows));
        for (final r in rows) {
          stdout.writeln(r.entries.map((e) => '${e.key}=${e.value is double ? (e.value as double).toStringAsFixed(1) : e.value}').join('  '));
        }
      },
    );
