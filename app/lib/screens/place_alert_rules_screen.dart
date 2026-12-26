import 'package:flutter/material.dart';

import '../models/place.dart';
import '../services/place_alert_rules_service.dart';
import '../theme/app_theme.dart';
import '../widgets/drive_kit.dart';
import '../widgets/ds/ds.dart';
import '../widgets/settings_parts.dart';
import 'security_widgets.dart';

/// Per-place choice of which of one member's place alerts you get.
class PlaceAlertRulesScreen extends StatefulWidget {
  const PlaceAlertRulesScreen({
    super.key,
    required this.memberId,
    required this.memberName,
    this.service = const ApiPlaceAlertRulesService(),
  });

  final String memberId;
  final String memberName;
  final PlaceAlertRulesService service;

  @override
  State<PlaceAlertRulesScreen> createState() => _PlaceAlertRulesScreenState();
}

class _PlaceAlertRulesScreenState extends State<PlaceAlertRulesScreen> {
  List<Place>? _places;
  Map<String, PlaceAlertMode> _rules = <String, PlaceAlertMode>{};
  String? _loadError;
  String? _saveError;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() => _loadError = null);
    try {
      final List<Place> places = await widget.service.places();
      final Map<String, PlaceAlertMode> rules =
          await widget.service.rules(widget.memberId);
      if (mounted) {
        setState(() {
          _places = places;
          _rules = rules;
        });
      }
    } catch (e) {
      if (mounted) setState(() => _loadError = errorText(e));
    }
  }

  Future<void> _set(Place p, PlaceAlertMode mode) async {
    final PlaceAlertMode before = _rules[p.id] ?? PlaceAlertMode.both;
    setState(() {
      _rules = <String, PlaceAlertMode>{..._rules, p.id: mode};
      _saveError = null;
    });
    try {
      await widget.service.setRule(widget.memberId, p.id, mode);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _rules = <String, PlaceAlertMode>{..._rules, p.id: before};
        _saveError = errorText(e);
      });
    }
  }

  Future<void> _choose(Place p) async {
    final PlaceAlertMode now = _rules[p.id] ?? PlaceAlertMode.both;
    final PlaceAlertMode? m = await showDsPicker<PlaceAlertMode>(
      context,
      title: 'Alerts for ${p.name}',
      options: <PlaceAlertMode, String>{for (final PlaceAlertMode m in PlaceAlertMode.values) m: m.label},
      selected: now,
    );
    if (m != null && m != now && mounted) _set(p, m);
  }

  @override
  Widget build(BuildContext context) {
    final DsColors c = DsColors.of(context);
    final List<Place>? places = _places;
    return DsScreen(
      title: 'Place alerts',
      backSize: 46,
      topGap: AppSpace.xl,
      children: <Widget>[
        Semantics(
          header: true,
          child: Text(
            'Places for ${widget.memberName}',
            style: inter(18, weight: FontWeight.w700, color: c.text),
          ),
        ),
        Para(
          'Choose which alerts you get for each place. Places you do '
          'not change keep sending both.',
          style: inter(14, line: 1.5, color: c.muted),
        ),
        if (places == null)
          LoadStateView(error: _loadError, onRetry: _load)
        else if (places.isEmpty)
          const DsNotice(icon: OrbIcons.pin, message: 'There are no places yet.')
        else ...<Widget>[
          PlainRows(children: <Widget>[
            for (final Place p in places)
              _RuleRow(
                place: p,
                mode: _rules[p.id] ?? PlaceAlertMode.both,
                onTap: () => _choose(p),
              ),
          ]),
          Text(
            'Options: Both, Arrivals only, Departures only, Off. Saved as soon as you pick.',
            style: inter(12, color: c.muted),
          ),
        ],
        if (_saveError != null) DsMessage(_saveError!, topGap: 0),
      ],
    );
  }
}

/// One place and the button that picks its alerts; the button goes under the name at large text.
class _RuleRow extends StatelessWidget {
  const _RuleRow({required this.place, required this.mode, required this.onTap});

  final Place place;
  final PlaceAlertMode mode;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final DsColors c = DsColors.of(context);
    final BorderRadius r = BorderRadius.circular(AppRadius.md);
    final Widget button = DsTapTarget(
      key: ValueKey<String>('rule-${place.id}'),
      child: Semantics(
        container: true,
        button: true,
        label: 'Alerts for ${place.name}: ${mode.label}',
        excludeSemantics: true,
        onTap: onTap,
        child: Material(
          color: c.raised,
          shape: RoundedRectangleBorder(borderRadius: r, side: BorderSide(color: c.borderStrong)),
          child: InkWell(
            borderRadius: r,
            onTap: onTap,
            child: ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 44, minWidth: 150),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 13, vertical: AppSpace.xs),
                child: IntrinsicWidth(
                  child: Row(
                    children: <Widget>[
                      Expanded(
                        child: Text(mode.label, style: inter(13, weight: FontWeight.w600, color: c.text)),
                      ),
                      const SizedBox(width: AppSpace.sm),
                      Icon(OrbIcons.chevronDown, size: 16, color: c.text),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    final Widget name = Row(
      children: <Widget>[
        Icon(placeGlyph(place.type), size: 20, color: c.accentInk),
        const SizedBox(width: AppSpace.md),
        Expanded(child: Text(place.name, style: inter(15, weight: FontWeight.w600, color: c.text))),
      ],
    );
    return ConstrainedBox(
      constraints: const BoxConstraints(minHeight: 68),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: AppSpace.sm),
        child: largeText(context)
            ? Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: <Widget>[name, const SizedBox(height: AppSpace.sm), button],
              )
            : Row(children: <Widget>[Expanded(child: name), const SizedBox(width: AppSpace.md), button]),
      ),
    );
  }
}

/// Quiet hours for place alerts: a toggle plus start and end times.
class QuietHoursSection extends StatefulWidget {
  const QuietHoursSection({
    super.key,
    this.service = const ApiPlaceAlertRulesService(),
  });

  final PlaceAlertRulesService service;

  @override
  State<QuietHoursSection> createState() => _QuietHoursSectionState();
}

class _QuietHoursSectionState extends State<QuietHoursSection> {
  QuietHours? _q;
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  /// Loads the saved quiet hours. The row is on screen from the first frame
  /// (see [build]), so its height never changes when the answer arrives.
  void _load() {
    if (_error != null) setState(() => _error = null);
    widget.service.quietHours().then((QuietHours q) {
      if (mounted) setState(() => _q = q);
    }).catchError((Object e) {
      if (mounted) setState(() => _error = errorText(e));
    });
  }

  Future<void> _save(QuietHours next) async {
    final QuietHours? before = _q;
    setState(() {
      _q = next;
      _error = null;
    });
    try {
      final QuietHours saved = await widget.service.saveQuietHours(next);
      if (mounted) setState(() => _q = saved);
    } catch (e) {
      if (mounted) {
        setState(() {
          _q = before;
          _error = errorText(e);
        });
      }
    }
  }

  Future<void> _pick(bool start) async {
    final QuietHours q = _q!;
    final String? cur = start ? q.start : q.end;
    final List<String> parts = (cur ?? (start ? '22:00' : '07:00')).split(':');
    final TimeOfDay? t = await showTimePicker(
      context: context,
      initialTime:
          TimeOfDay(hour: int.parse(parts[0]), minute: int.parse(parts[1])),
    );
    if (t == null) return;
    final String v =
        '${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}';
    final String other = (start ? q.end : q.start)!;
    if (v == other) {
      setState(() => _error = 'Quiet hours need different start and end times.');
      return;
    }
    await _save(QuietHours(start: start ? v : other, end: start ? other : v));
  }

  @override
  Widget build(BuildContext context) {
    final QuietHours? q = _q;
    // One layout for "loading", "failed" and "loaded": the row is on screen
    // from the first frame and keeps its height when the answer arrives.
    return Column(children: <Widget>[
      DsToggleRow(
        key: q == null ? const Key('quiet-hours-placeholder') : null,
        title: 'Quiet hours',
        subtitle: q == null
            // While loading it reads like the loaded "off" row (same words, so
            // the same height in any font), with the switch disabled.
            ? (_error == null ? 'Pause place alerts at night' : 'Could not load')
            : q.enabled
                ? 'Silent ${q.start} to ${q.end}'
                : 'Pause place alerts at night',
        value: q?.enabled ?? false,
        onChanged: q == null
            ? null
            : (bool v) => _save(v ? const QuietHours(start: '22:00', end: '07:00') : const QuietHours()),
      ),
      AnimatedSize(
        duration: const Duration(milliseconds: 150),
        alignment: Alignment.topCenter,
        child: Column(children: <Widget>[
          if (q != null && q.enabled) ...<Widget>[
            Divider(
              height: 1,
              indent: DsRowScope.maybeOf(context)?.inset ?? AppSpace.lg,
              endIndent: DsRowScope.maybeOf(context)?.inset ?? AppSpace.lg,
              color: DsColors.of(context).divider,
            ),
            QuietTimesRow(
              from: q.start!,
              until: q.end!,
              onFrom: () => _pick(true),
              onUntil: () => _pick(false),
            ),
          ],
        ]),
      ),
      if (_error != null)
        Padding(
          padding: EdgeInsets.fromLTRB(DsRowScope.maybeOf(context)?.inset ?? AppSpace.lg, 0,
              DsRowScope.maybeOf(context)?.inset ?? AppSpace.lg, AppSpace.md),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              DsMessage(_error!, topGap: 0),
              if (q == null) ...<Widget>[
                const SizedBox(height: AppSpace.sm),
                DsPillButton.small(label: 'Try again', onPressed: _load),
              ],
            ],
          ),
        ),
    ]);
  }
}
