import 'package:flutter/material.dart';

import '../services/api_client.dart';
import '../services/notification_prefs_service.dart';
import '../services/place_alert_rules_service.dart';
import 'place_alert_rules_screen.dart';
import '../theme/app_theme.dart' show OrbIcons;
import '../widgets/ds/ds.dart';
import '../widgets/settings_parts.dart';
import 'security_widgets.dart' show LoadStateView, errorText;

/// Which alerts the signed-in user receives about one member. SOS alerts are
/// always delivered and cannot be switched off here.
class NotificationPrefsScreen extends StatefulWidget {
  const NotificationPrefsScreen({
    super.key,
    required this.memberId,
    required this.memberName,
    this.service = const ApiNotificationPrefsService(),
    this.rulesService = const ApiPlaceAlertRulesService(),
  });

  final String memberId;
  final String memberName;
  final NotificationPrefsService service;
  final PlaceAlertRulesService rulesService;

  @override
  State<NotificationPrefsScreen> createState() =>
      _NotificationPrefsScreenState();
}

class _NotificationPrefsScreenState extends State<NotificationPrefsScreen> {
  NotificationPrefs? _prefs;
  String? _loadError;
  String? _saveError;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() => _loadError = null);
    try {
      final NotificationPrefs p = await widget.service.load(widget.memberId);
      if (mounted) setState(() => _prefs = p);
    } catch (e) {
      if (mounted) setState(() => _loadError = errorText(e));
    }
  }

  /// Applies [next] optimistically, saves it, and rolls back on failure.
  Future<void> _apply(NotificationPrefs next) async {
    final NotificationPrefs? before = _prefs;
    setState(() {
      _prefs = next;
      _saving = true;
      _saveError = null;
    });
    try {
      final NotificationPrefs saved =
          await widget.service.save(widget.memberId, next);
      if (mounted) setState(() => _prefs = saved);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _prefs = before;
        _saveError = e is ApiException &&
                e.status != 0 &&
                e.status < 500 &&
                e.status != 429
            ? e.message
            : errorText(e);
      });
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _pickTime(bool start) async {
    final NotificationPrefs p = _prefs!;
    final String? cur = start ? p.quietStart : p.quietEnd;
    final TimeOfDay? t = await showTimePicker(
      context: context,
      initialTime: _parse(cur) ?? TimeOfDay(hour: start ? 22 : 7, minute: 0),
    );
    if (t == null) return;
    final String v = _fmt(t);
    final String other = (start ? p.quietEnd : p.quietStart) ?? (start ? '07:00' : '22:00');
    if (v == other) {
      setState(() => _saveError = 'Quiet hours need different start and end times.');
      return;
    }
    await _apply(p.copyWith(
      quietStart: start ? v : other,
      quietEnd: start ? other : v,
    ));
  }

  static TimeOfDay? _parse(String? s) {
    if (s == null) return null;
    final List<String> p = s.split(':');
    if (p.length != 2) return null;
    return TimeOfDay(hour: int.parse(p[0]), minute: int.parse(p[1]));
  }

  static String _fmt(TimeOfDay t) =>
      '${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}';

  @override
  Widget build(BuildContext context) {
    final NotificationPrefs? p = _prefs;
    final String name = widget.memberName;
    return DsScreen(
      title: 'Alerts about $name',
      backSize: 46,
      children: <Widget>[
        SettingsIntro('Choose what you are told about $name. This only affects your own phone.'),
        const SettingsNotice('SOS alerts are always delivered, whatever you choose here.'),
        if (p == null)
          LoadStateView(error: _loadError, onRetry: _load)
        else ...<Widget>[
          DsRowGroup(children: <Widget>[
            DsToggleRow(
              title: 'Mute all except SOS',
              subtitle: 'Silence everything below for $name',
              value: p.muted,
              onChanged: _saving ? null : (v) => _apply(p.copyWith(muted: v)),
            ),
          ]),
          DsRowGroup(children: <Widget>[
            DsToggleRow(
              title: 'Arrivals',
              subtitle: 'When $name arrives at a place',
              value: p.arrivals,
              onChanged: _saving || p.muted
                  ? null
                  : (v) => _apply(p.copyWith(arrivals: v)),
            ),
            DsToggleRow(
              title: 'Departures',
              subtitle: 'When $name leaves a place',
              value: p.departures,
              onChanged: _saving || p.muted
                  ? null
                  : (v) => _apply(p.copyWith(departures: v)),
            ),
            DsToggleRow(
              title: 'Low battery',
              subtitle: "When $name's phone battery is low",
              value: p.lowBattery,
              onChanged: _saving || p.muted
                  ? null
                  : (v) => _apply(p.copyWith(lowBattery: v)),
            ),
            DsToggleRow(
              title: 'Driving and speeding',
              subtitle: 'Fast driving or hard events while $name drives',
              minHeight: 70,
              value: p.driving,
              onChanged: _saving || p.muted
                  ? null
                  : (v) => _apply(p.copyWith(driving: v)),
            ),
            DsListRow(
              title: 'Choose by place',
              subtitle: 'Arrivals only, departures only or off for a place',
              minHeight: 70,
              chevron: true,
              semanticLabel: 'Per-place alerts for $name',
              onTap: () => Navigator.of(context).push(
                MaterialPageRoute<void>(
                  builder: (_) => PlaceAlertRulesScreen(
                    memberId: widget.memberId,
                    memberName: name,
                    service: widget.rulesService,
                  ),
                ),
              ),
            ),
          ]),
          DsRowGroup(children: <Widget>[
            DsToggleRow(
              title: 'Quiet hours',
              subtitle: p.hasQuietHours
                  ? '${p.quietStart} to ${p.quietEnd}, no alerts except SOS'
                  : 'Pause these alerts during set hours',
              value: p.hasQuietHours,
              onChanged: _saving || p.muted
                  ? null
                  : (v) => _apply(v
                      ? p.copyWith(quietStart: '22:00', quietEnd: '07:00')
                      : p.copyWith(clearQuiet: true)),
            ),
            if (p.hasQuietHours)
              QuietTimesRow(
                from: p.quietStart!,
                until: p.quietEnd!,
                onFrom: _saving ? null : () => _pickTime(true),
                onUntil: _saving ? null : () => _pickTime(false),
              ),
          ]),
          if (_saveError != null) DsMessage(_saveError!, topGap: 0),
        ],
      ],
    );
  }
}

/// Row on a member profile that opens [NotificationPrefsScreen].
class NotificationPrefsEntryButton extends StatelessWidget {
  const NotificationPrefsEntryButton({
    super.key,
    required this.memberId,
    required this.memberName,
  });

  final String memberId;
  final String memberName;

  @override
  Widget build(BuildContext context) {
    return DsListRow(
      leading: DsListRow.iconTile(context, OrbIcons.bell),
      title: 'Notifications',
      subtitle: 'Choose which alerts you get about $memberName',
      chevron: true,
      semanticLabel: 'Notification settings for $memberName',
      onTap: () => Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (_) => NotificationPrefsScreen(
            memberId: memberId,
            memberName: memberName,
          ),
        ),
      ),
    );
  }
}
