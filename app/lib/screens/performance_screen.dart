import 'dart:async';
import 'dart:ui' show FontFeature;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../services/perf/perf_monitor.dart';
import '../services/session_diary.dart';
import '../theme/app_theme.dart';
import '../widgets/ds/ds.dart';
import '../widgets/settings_parts.dart';

/// Hidden developer screen (Settings > tap the version row 7 times).
///
/// Shows the numbers collected by [PerfMonitor] and copies a compact text
/// report for the owner to paste to the developer. Nothing here is stored on
/// disk or sent to a server.
class PerformanceScreen extends StatefulWidget {
  const PerformanceScreen({super.key, PerfMonitor? monitor})
      : _monitor = monitor;

  final PerfMonitor? _monitor;

  @override
  State<PerformanceScreen> createState() => _PerformanceScreenState();
}

class _PerformanceScreenState extends State<PerformanceScreen> {
  late final PerfMonitor _m = widget._monitor ?? PerfMonitor.instance;
  Timer? _refresh;

  @override
  void initState() {
    super.initState();
    // Refresh once a second, only while this screen exists.
    _refresh = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted) setState(() {});
    });
  }

  @override
  void dispose() {
    _refresh?.cancel();
    super.dispose();
  }

  Future<void> _copy() async {
    final String text =
        '${_m.buildReport()}\n${await SessionDiary.instance.render()}';
    await Clipboard.setData(ClipboardData(text: text));
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('Performance report copied')),
    );
  }

  String _f(double v) => v.toStringAsFixed(1);

  /// 5214 as "5,214".
  static String _count(int n) =>
      n.toString().replaceAllMapped(RegExp(r'(\d)(?=(\d{3})+$)'), (Match m) => '${m[1]},');

  @override
  Widget build(BuildContext context) {
    final pm = _m.wsPerMinute;
    final int? startup = _m.startupMs;
    final Widget copy = DsPillButton(label: 'Copy report', height: 52, fontSize: 16, onPressed: _copy);
    final Widget reset = DsPillButton.secondary(label: 'Reset', height: 52, onPressed: () => setState(_m.reset));

    return DsScreen(
      title: 'Performance',
      backSize: 46,
      gap: AppSpace.s10,
      topGap: AppSpace.s10,
      bottomPadding: AppSpace.xxl,
      children: <Widget>[
        const DsFootnote('Numbers stay in memory on this phone. Nothing is saved or sent.'),
        DsRowGroup(
          children: <Widget>[
            DsToggleRow(
              title: 'Record details',
              subtitle: 'Rebuilds, requests and WebSocket counts. Frame timing is always summarised.',
              minHeight: 86,
              value: _m.recording,
              onChanged: (bool v) => setState(() => _m.recording = v),
            ),
          ],
        ),
        if (settingsLargeText(context)) ...<Widget>[
          copy,
          reset,
        ] else
          Row(
            children: <Widget>[
              Expanded(flex: 2, child: copy),
              const SizedBox(width: AppSpace.s10),
              Expanded(child: reset),
            ],
          ),
        _Numbers('Startup', <String>[
          startup == null
              ? 'Process start to first frame: n/a'
              : 'Process start to first frame: $startup ms',
          for (final StartupStep s in _m.startupSteps) '  ${s.name}: ${s.ms} ms',
        ]),
        _Numbers('Frames', <String>[
          '${_count(_m.frames)} frames at ${_m.refreshHzSeen.toStringAsFixed(0)}'
              ' Hz (budget ${_f(_m.budgetMs)} ms)',
          'Build p50/p90/p99: ${_f(_m.buildPercentileMs(50))} / '
              '${_f(_m.buildPercentileMs(90))} / '
              '${_f(_m.buildPercentileMs(99))} ms',
          'Raster p50/p90/p99: ${_f(_m.rasterPercentileMs(50))} / '
              '${_f(_m.rasterPercentileMs(90))} / '
              '${_f(_m.rasterPercentileMs(99))} ms',
          'Janky: ${_count(_m.jankyFrames)} (${_f(_m.jankPercent)}%)',
        ]),
        _Numbers('Slowest frames (build / raster, screen)', <String>[
          if (_m.slowest.isEmpty) 'none yet',
          for (final SlowFrame s in _m.slowest)
            '${_f(s.buildMs)} / ${_f(s.rasterMs)} ms  ${s.route}',
        ]),
        _Numbers('Rebuilds', <String>[
          if (!_m.recording)
            'Turn on Record details.'
          else if (_m.rebuilds.isEmpty)
            'none yet',
          for (final MapEntry<String, int> e in (_m.rebuilds.entries.toList()
            ..sort((a, b) => b.value.compareTo(a.value))))
            '${e.key}: ${e.value}',
        ]),
        _Numbers('WebSocket', <String>[
          'Received ${_m.wsReceived}, applied ${_m.wsApplied}, '
              'UI updates ${_m.wsUiUpdates}',
          'Per minute: ${_f(pm.received)} received, '
              '${_f(pm.applied)} applied, ${_f(pm.ui)} UI',
        ]),
        _Numbers('HTTP requests', <String>[
          if (_m.endpointStats().isEmpty) 'none yet',
          for (final EndpointStats s in _m.endpointStats())
            // Nearly all are GETs: only another method is named.
            '${s.endpoint.startsWith('GET ') ? s.endpoint.substring(4) : s.endpoint}  n=${s.count} err=${s.errors} '
                'p50=${s.p50} p90=${s.p90} max=${s.max} ms',
        ]),
      ],
    );
  }
}

/// One card of numbers: a small title over plain lines.
class _Numbers extends StatelessWidget {
  const _Numbers(this.title, this.lines);

  final String title;
  final List<String> lines;

  @override
  Widget build(BuildContext context) {
    final DsColors c = DsColors.of(context);
    return DsCard(
      padding: const EdgeInsets.symmetric(horizontal: AppSpace.s14, vertical: AppSpace.md),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          Semantics(
            header: true,
            child: Text(title, style: AppType.label.copyWith(height: 18 / 13, color: c.text)),
          ),
          const SizedBox(height: 6),
          for (final String l in lines)
            Text(
              l,
              style: AppType.helper.copyWith(
                height: 19 / 12,
                color: c.textSecondary,
                fontFeatures: const <FontFeature>[FontFeature.tabularFigures()],
              ),
            ),
        ],
      ),
    );
  }
}
