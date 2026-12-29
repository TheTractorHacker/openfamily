import 'package:flutter/material.dart';

import '../services/e2ee/e2ee_app.dart';
import '../services/e2ee/e2ee_crypto.dart';
import '../services/e2ee/e2ee_models.dart';
import '../services/e2ee/e2ee_service.dart';
import '../services/e2ee/e2ee_trust.dart';
import '../theme/app_theme.dart';
import '../widgets/circle_ds.dart';
import '../widgets/ds/ds.dart';
import 'encryption_widgets.dart';
import 'security_widgets.dart';

/// The key transparency log: the pinned head, a fresh verification against the
/// server, and "compare log head" for catching a server that shows different
/// people different histories (split view).
class KeyLogScreen extends StatefulWidget {
  const KeyLogScreen({super.key, this.service});
  final E2eeService? service;

  @override
  State<KeyLogScreen> createState() => _KeyLogScreenState();
}

class _KeyLogScreenState extends State<KeyLogScreen> {
  E2eeService get _svc => widget.service ?? E2eeApp.service;
  LogHead? _head;
  String _digits = '';
  LogSync? _result;
  List<E2eeAlarm> _laneAlarms = <E2eeAlarm>[];
  bool _busy = false;
  String? _compareResult;

  /// Whether the other phone holds the same history; null when it could not be told.
  bool? _same;
  final TextEditingController _peer = TextEditingController();

  @override
  void initState() {
    super.initState();
    _refreshHead();
    _loadLaneAlarms();
  }

  @override
  void dispose() {
    _peer.dispose();
    super.dispose();
  }

  Future<void> _refreshHead() async {
    final LogHead? h = await _svc.trust.pinnedHead();
    final String d = h == null ? '' : await E2ee.digitGroups(h.hash);
    if (mounted) {
      setState(() {
        _head = h;
        _digits = d;
      });
    }
  }

  Future<void> _loadLaneAlarms() async {
    try {
      final List<E2eeAlarm> a = <E2eeAlarm>[
        ...await _svc.laneAlarmList(),
        ...(await _svc.trust.keptAlarms()).where((E2eeAlarm k) => k.severe && k.kind != AlarmKind.logProblem),
      ];
      if (mounted) setState(() => _laneAlarms = a);
    } catch (_) {}
  }

  Future<void> _verify() async {
    setState(() => _busy = true);
    try {
      final LogSync r = await _svc.syncLog();
      if (mounted) setState(() => _result = r);
      await _refreshHead();
      await _loadLaneAlarms();
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(errorText(e))));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _compare() async {
    final List<String> parts = _peer.text.trim().split(':');
    final int? seq = parts.length == 2 ? int.tryParse(parts[0].trim()) : null;
    if (seq == null || !RegExp(r'^[0-9a-fA-F]{64}$').hasMatch(parts[1].trim())) {
      setState(() {
        _same = null;
        _compareResult = 'Enter it as  number:hash  exactly as shown on their phone.';
      });
      return;
    }
    setState(() => _busy = true);
    try {
      final bool? same = await _svc.compareHead(seq, parts[1].trim());
      if (!mounted) return;
      setState(() {
        _same = same;
        _compareResult = same == null
            ? 'The server has no entry number $seq (yet).'
            : same
                ? 'SAME HISTORY - the server showed both of you the same log up to entry $seq.'
                : 'DIFFERENT - the server shows you another history than the one on their phone. Do not trust this server until you find out why.';
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _same = null;
        _compareResult = errorText(e);
      });
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final DsColors c = DsColors.of(context);
    final LogHead? h = _head;
    final LogCheck? check = _result?.check;
    return DsScreen(
      title: 'Key history',
      children: <Widget>[
        const CircleNote(
          'Every new key, revoked key and circle key change goes into a log. The phone that made the change signs it, '
          'and each entry is chained to the one before. This phone remembers the newest entry it saw and checks that '
          'the server only ever adds to the log.',
        ),
        for (final E2eeAlarm a in _laneAlarms) AlarmBanner(key: Key(a.kind == AlarmKind.serverKeyIsCircleKey ? 'lane-alarm-${a.circleId}' : 'alarm-${a.id}'), alarm: a, margin: 0),
        if (check != null) ...<Widget>[
          Semantics(
            liveRegion: true,
            container: true,
            child: check.ok
                ? DsRowGroup(key: const Key('log-verdict'), metrics: DsRowMetrics.roomy, children: <Widget>[
                    DsListRow(
                      leading: circleTile(context, OrbIcons.check, tone: DsTileTone.accent),
                      title: 'Everything checks out',
                      subtitle: 'The log only grew and every signature verifies.',
                    ),
                  ])
                : DsNotice(
                    key: const Key('log-verdict'),
                    tone: DsNoticeTone.danger,
                    strong: true,
                    icon: OrbIcons.warningPlain,
                    lineHeight: 19 / 13,
                    title: 'There is a problem with the log',
                    message: check.detail,
                  ),
          ),
          // What the new entries mean (owner approvals, resets, new keys).
          for (final E2eeAlarm a in _result!.alarms.where(
              (E2eeAlarm a) => a.kind != AlarmKind.logProblem && a.seq != null && !_laneAlarms.any((E2eeAlarm k) => k.id == a.id)))
            AlarmBanner(alarm: a, margin: 0),
        ],
        DsBusyButton(
          label: "Check the server's log now",
          icon: OrbIcons.shieldCheck,
          height: 52,
          busy: _busy,
          onPressed: _verify,
        ),
        if (h == null) ...<Widget>[
          const CircleNote('This phone has not remembered an entry yet. Check the log once and it will.'),
        ] else ...<Widget>[
          ...circleSection('Newest entry this phone saw: ${h.seq}'),
          DigitBlock(digits: _digits, label: 'Digits of entry ${h.seq}', copyLabel: 'Copy digits'),
        ],
        ...circleSection('Compare with another member'),
        const CircleNote(
          'A server could show you and a family member different histories. If both phones hold the same token, you were '
          'shown the same log.',
        ),
        if (h != null)
          DsCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: <Widget>[
                Text('Your token', style: AppType.label.copyWith(height: 18 / 13, color: c.text)),
                const SizedBox(height: 6),
                SelectableText(
                  '${h.seq}:${h.hex}',
                  key: const Key('head-token'),
                  style: AppType.mono.copyWith(fontSize: 12, height: 18 / 12, letterSpacing: 0, color: c.textSecondary),
                ),
                const SizedBox(height: 6),
                const CircleNote('Read this to the other member. They paste it below on their phone.'),
              ],
            ),
          ),
        CircleTextField(
          label: 'Their token (number:hash)',
          hint: '128:...',
          controller: _peer,
        ),
        DsButton.secondary(label: 'Compare', height: 48, onPressed: _busy ? null : _compare),
        if (_compareResult != null)
          Semantics(
            liveRegion: true,
            container: true,
            child: DsNotice(
              tone: switch (_same) {
                true => DsNoticeTone.success,
                false => DsNoticeTone.danger,
                null => DsNoticeTone.warning,
              },
              strong: _same == false,
              icon: _same == true ? OrbIcons.check : OrbIcons.warningPlain,
              lineHeight: 19 / 13,
              child: Text(_compareResult!, key: const Key('compare-result')),
            ),
          ),
      ],
    );
  }
}
