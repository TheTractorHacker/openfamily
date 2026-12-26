import '../utils/self_label.dart';
import 'package:flutter/material.dart';

import '../services/api_client.dart';
import '../services/driving/driving_settings.dart';
import '../services/speed_units.dart';
import '../theme/app_theme.dart';
import '../widgets/ds/ds.dart';
import '../widgets/safety_kit.dart';
import '../services/error_copy.dart';

/// Possible crashes detected from a sudden stop at driving speed, for you and
/// your circle. Detection is an estimate from phone sensors and GPS; it never
/// contacts emergency services.
class CrashReportsScreen extends StatefulWidget {
  const CrashReportsScreen({super.key, this.loader});

  /// Reads `/crashes`; replaced in tests.
  final Future<dynamic> Function()? loader;

  @override
  State<CrashReportsScreen> createState() => _CrashReportsScreenState();
}

class _Crash {
  _Crash(Map<String, dynamic> j)
    : id = '${j['id']}',
      name = '${j['name'] ?? ''}',
      userId = '${j['user_id'] ?? j['name'] ?? ''}',
      mine = j['mine'] == true,
      at = DateTime.tryParse('${j['occurred_at']}')?.toLocal(),
      before = (j['speed_before_mps'] as num?)?.toDouble(),
      after = (j['speed_after_mps'] as num?)?.toDouble(),
      status = '${j['status']}';

  final String id;
  final String name;
  final String userId;
  final bool mine;
  final DateTime? at;
  final double? before;
  final double? after;
  String status;
}

class _CrashReportsScreenState extends State<CrashReportsScreen> {
  final List<_Crash> _items = <_Crash>[];
  bool _loading = true;
  /// On only when the server shares crashes and this phone looks for them. The phone's own switch
  /// starts off, so the server's answer alone would promise something that does not happen.
  bool _enabled = false;
  bool _savingToggle = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    UnitPreferenceService.ensureLoaded();
    _load();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final dynamic r = await (widget.loader ?? () => ApiClient.get('/crashes'))();
      final Map<String, dynamic> m = r is Map<String, dynamic>
          ? r
          : <String, dynamic>{};
      final List<dynamic> list = (m['crashes'] as List<dynamic>?) ?? <dynamic>[];
      final bool phoneOn = await DrivingSettings.crashEnabled() && await DrivingSettings.sensorEnabled();
      if (!mounted) return;
      setState(() {
        _items
          ..clear()
          ..addAll(
            list.whereType<Map<String, dynamic>>().map((j) => _Crash(j)),
          );
        _enabled = m['detection_enabled'] != false && phoneOn;
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = actionFailedMessage(e, 'load crash reports');
      });
    }
  }

  Future<void> _toggle(bool v) async {
    if (v && !await DrivingSettings.sensorEnabled()) {
      _snack('Turn on Driving detection in Settings first.');
      return;
    }
    if (!mounted) return;
    setState(() {
      _enabled = v;
      _savingToggle = true;
    });
    try {
      await ApiClient.putJson(
        '/crashes/settings',
        body: <String, dynamic>{'enabled': v},
      );
      await DrivingSettings.setCrashEnabled(v);
    } catch (_) {
      if (!mounted) return;
      setState(() => _enabled = !v);
      _snack('Could not save that setting.');
    }
    if (mounted) setState(() => _savingToggle = false);
  }

  Future<void> _mark(_Crash c, String status) async {
    try {
      await ApiClient.post(
        '/crashes/${Uri.encodeComponent(c.id)}/status',
        body: <String, dynamic>{'status': status},
      );
      if (mounted) setState(() => c.status = status);
    } catch (_) {
      _snack('Could not update that report.');
    }
  }

  void _snack(String m) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(m)));
  }

  static String _when(DateTime? t) {
    if (t == null) return '';
    const List<String> mo = <String>[
      'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun',
      'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec',
    ];
    final int h12 = t.hour % 12 == 0 ? 12 : t.hour % 12;
    final String mm = t.minute.toString().padLeft(2, '0');
    return '${mo[t.month - 1]} ${t.day}, $h12:$mm ${t.hour < 12 ? 'am' : 'pm'}';
  }

  @override
  Widget build(BuildContext context) {
    final DsColors c = DsColors.of(context);
    final UnitSystem u = UnitPreferenceService.units.value;
    // My own open question comes first, with its two answers.
    final List<_Crash> open = _items.where((_Crash x) => x.mine && x.status == 'possible').toList();
    final List<_Crash> rest = _items.where((_Crash x) => !open.contains(x)).toList();
    return DsScreen(
      title: 'Crash reports',
      onRefresh: _load,
      children: <Widget>[
        DsRowGroup(
          metrics: DsRowMetrics.event,
          children: <Widget>[
            DsToggleRow(
              title: 'Crash detection',
              subtitle: _enabled
                  ? 'Your circle is told if your phone detects a sudden stop at driving speed'
                  : 'Off: crashes are not detected or shared',
              leading: DsIconTile(OrbIcons.car, size: 40, color: c.accentInk),
              value: _enabled,
              onChanged: _savingToggle || _loading ? null : _toggle,
            ),
          ],
        ),
        const SafetyNotice(
          text: '**It never contacts emergency services.** This is an estimate from motion and GPS, so it can '
              'miss a crash or raise a false alarm. Needs driving detection on.',
        ),
        const SectionLine('Last 90 days'),
        if (_loading)
          const Padding(
            padding: EdgeInsets.all(AppSpace.xxl),
            child: Center(child: CircularProgressIndicator()),
          )
        else if (_error != null)
          DsErrorState(message: _error!, onRetry: _load)
        else if (_items.isEmpty)
          const DsEmptyState(
            title: 'No crashes detected',
            message: 'Possible crashes from the last 90 days show up here.',
            icon: OrbIcons.shieldCheck,
          )
        else ...<Widget>[
          for (final _Crash x in open) _openCard(c, x, u),
          if (rest.isNotEmpty)
            DsRowGroup(
              metrics: DsRowMetrics.event,
              children: <Widget>[
                for (final _Crash x in rest)
                  DsListRow(
                    title: _name(x),
                    subtitle: <String>[_when(x.at), _speed(x, u)].where((String s) => s.isNotEmpty).join('\n'),
                    leading: _avatar(x),
                    trailing: _chip(x),
                    minHeight: 75,
                  ),
              ],
            ),
        ],
      ],
    );
  }

  static String _name(_Crash x) => x.mine ? selfLabel(x.name) : (x.name.isEmpty ? 'Circle member' : x.name);

  static Widget _avatar(_Crash x) => DsAvatar(name: x.name, id: x.userId, you: x.mine, size: 40);

  static Widget _chip(_Crash x) => switch (x.status) {
        'ok' => const ToneChip('Okay', tone: DsNoticeTone.success),
        'false_alarm' => const ToneChip('False alarm'),
        _ => const ToneChip('Possible crash', tone: DsNoticeTone.danger),
      };

  static String _speed(_Crash x, UnitSystem u) => x.before == null
      ? ''
      : 'From ${u.formatSpeed(x.before!)} to ${x.after == null || x.after! < 0.2 ? 'a stop' : u.formatSpeed(x.after!)}';

  Widget _openCard(DsColors c, _Crash x, UnitSystem u) {
    final TextStyle line = AppType.helper.copyWith(height: AppType.normalLine, color: c.muted);
    final String speed = _speed(x, u);
    return DsCard(
      tone: DsCardTone.danger,
      padding: const EdgeInsets.symmetric(horizontal: AppSpace.lg, vertical: AppSpace.s14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          Row(
            children: <Widget>[
              _avatar(x),
              const SizedBox(width: AppSpace.md),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Text(_name(x), style: AppType.body.copyWith(height: AppType.normalLine, color: c.text)),
                    const SizedBox(height: AppSpace.xxs),
                    if (x.at != null) Text(_when(x.at), style: line),
                    if (speed.isNotEmpty) Text(speed, style: line),
                  ],
                ),
              ),
              const SizedBox(width: AppSpace.md),
              Flexible(flex: 0, child: _chip(x)),
            ],
          ),
          const SizedBox(height: AppSpace.s14),
          Row(
            children: <Widget>[
              Expanded(
                child: DsPillButton(label: 'I\'m okay', height: 48, onPressed: () => _mark(x, 'ok')),
              ),
              const SizedBox(width: AppSpace.s10),
              Expanded(
                child: DsPillButton.secondary(
                  label: 'False alarm',
                  height: 48,
                  fontSize: 14,
                  onPressed: () => _mark(x, 'false_alarm'),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
