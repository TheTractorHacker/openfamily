import 'package:flutter/material.dart';

import '../services/driving/crash_switch.dart';
import '../services/driving/driving_events_service.dart';
import '../services/platform_features.dart';
import '../services/driving/driving_settings.dart';
import '../theme/app_theme.dart';
import '../widgets/drive_kit.dart';
import '../widgets/ds/ds.dart';

/// Settings > Driving detection: opt-in for on-device hard-braking /
/// rapid-acceleration detection with the phone's motion sensors, and for the
/// "screen activity while moving" estimate. Motion detection is ON by default
/// (turn it off here at any time); the screen-activity estimate is OFF by
/// default.
class DrivingDetectionScreen extends StatefulWidget {
  const DrivingDetectionScreen({super.key, this.api, this.tellServerCrash});

  /// Transport override for tests; defaults to the account session.
  final SensorEventsApi? api;

  /// Saves the server's side of the crash switch; replaced in tests.
  final TellServerCrash? tellServerCrash;

  @override
  State<DrivingDetectionScreen> createState() => _DrivingDetectionScreenState();
}

class _DrivingDetectionScreenState extends State<DrivingDetectionScreen> {
  late final DrivingEventsService _service =
      DrivingEventsService(widget.api ?? const SessionSensorEventsApi());

  bool _loading = true;
  bool _busy = false;
  bool _sensor = false;
  bool _phone = false;
  bool _crash = false;
  bool _crashBusy = false;
  String? _error;
  String? _crashError;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final bool s = await DrivingSettings.sensorEnabled(reload: false);
    final bool p = await DrivingSettings.phoneUseEnabled(reload: false);
    final bool cr = await DrivingSettings.crashEnabled(reload: false);
    if (!mounted) return;
    setState(() {
      _sensor = s;
      _phone = p && s;
      _crash = cr && s;
      _loading = false;
    });
  }

  Future<void> _setSensor(bool value) async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      if (value) {
        // Tell the server first so a failure leaves the feature off.
        await _service.setServerOptIn(true);
        await DrivingSettings.setSensorEnabled(true);
        await DrivingSettings.markSynced(true);
      } else {
        // Stop sampling immediately; the server note follows. If it fails the
        // state stays unsynced and is retried by the app and the background
        // service.
        await DrivingSettings.setSensorEnabled(false);
        await _service.setServerOptIn(false);
        await DrivingSettings.markSynced(false);
      }
      if (!mounted) return;
      setState(() {
        _sensor = value;
        if (!value) {
          _phone = false;
          _crash = false;
        }
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _sensor = false;
        if (!value) {
          _phone = false;
          _crash = false;
        }
        _error = value
            ? "Couldn't reach the server, so driving detection stays off. "
                'Try again when you are online.'
            : 'Detection is off on this phone. The server could not be '
                'told right now; the app will tell it as soon as it can, '
                'and no more events are sent meanwhile.';
      });
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _setCrash(bool value) async {
    setState(() {
      _crashBusy = true;
      _crashError = null;
    });
    String? error;
    try {
      await setCrashDetection(value, tellServer: widget.tellServerCrash);
    } catch (_) {
      error = value
          ? "Couldn't reach the server, so crash detection stays off on this phone. Try again when you are online."
          : 'Crash detection is off on this phone, but the server could not be told and still checks the hard stops '
              'it receives. When you are online, turn it off in Safety > Crash reports.';
    }
    final bool on = await DrivingSettings.crashEnabled(reload: false);
    if (!mounted) return;
    setState(() {
      _crash = on && _sensor;
      _crashError = error;
      _crashBusy = false;
    });
  }

  Future<void> _setPhone(bool value) async {
    setState(() => _error = null);
    try {
      if (value) {
        // Tell the server first: it rejects phone-use events until it knows.
        await _service.setServerPhoneUse(true);
        await DrivingSettings.setPhoneUseEnabled(true);
      } else {
        await DrivingSettings.setPhoneUseEnabled(false);
        await _service.setServerPhoneUse(false);
      }
      await DrivingSettings.markSynced(true, phoneUse: value);
      if (mounted) setState(() => _phone = value);
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _phone = false;
        _error = value
            ? "Couldn't reach the server, so phone use stays off. "
                'Try again when you are online.'
            : 'Phone use is off on this phone. The server could not be told '
                'right now; the app will tell it as soon as it can.';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final DsColors c = DsColors.of(context);
    if (!PlatformFeatures.drivingSensors) {
      return DsScreen(
        title: 'Driving detection',
        backSize: 46,
        children: <Widget>[
          const Align(
            alignment: Alignment.centerLeft,
            child: DsBadge(
              PlatformFeatures.notOnIphone,
              key: Key('driving-unavailable'),
              icon: OrbIcons.infoDot,
              large: true,
            ),
          ),
          Para(
            'Hard-braking and acceleration detection, the phone-use '
            'estimate and crash detection need sensor access that only the '
            'Android app has today. Nothing is recorded or sent from this '
            'iPhone. Trips and driving reports still work from your '
            'location.',
            style: inter(14, line: 1.55, color: c.textSecondary),
          ),
        ],
      );
    }
    return DsScreen(
      title: 'Driving detection',
      backSize: 46,
      gap: AppSpace.sm,
      topGap: AppSpace.sm,
      children: <Widget>[
        if (_loading)
          const Padding(
            padding: EdgeInsets.all(AppSpace.xl),
            child: Center(child: CircularProgressIndicator()),
          )
        else ...<Widget>[
          Align(
            alignment: Alignment.centerLeft,
            child: largeText(context)
                ? TintPill(
                    _sensor ? 'On: checking only while you drive' : 'Off: nothing is recorded',
                    icon: _sensor ? OrbIcons.checkCircle : OrbIcons.pauseCircle,
                    fill: _sensor ? const Color(0xFF22C55E).withValues(alpha: 0.14) : DsColors.of(context).raised,
                    ink: _sensor ? DsColors.of(context).success : DsColors.of(context).textSecondary,
                  )
                : DsBadge(
                    _sensor ? 'On: checking only while you drive' : 'Off: nothing is recorded',
                    icon: _sensor ? OrbIcons.checkCircle : OrbIcons.pauseCircle,
                    tone: _sensor ? DsBadgeTone.success : DsBadgeTone.neutral,
                    large: true,
                  ),
          ),
          _SwitchCard(
            icon: OrbIcons.gaugeW18,
            title: 'Detect hard braking and acceleration',
            subtitle: 'Uses the motion sensor, only while you are driving.',
            value: _sensor,
            onChanged: _busy ? null : _setSensor,
            children: <Widget>[
              const _Small(
                'Phone GPS misses some sudden stops and hard launches, so your phone also uses its motion '
                'sensor. On by default. Turn it off at any time.',
              ),
              if (_error != null) _ErrorLine(_error!),
            ],
          ),
          const DsSectionHeader('What is collected'),
          const DsCard(
            padding: _SwitchCard.pad,
            child: _Small(
              'The sensor runs only while you are clearly in a moving vehicle, never while parked or walking, and '
              'stops a couple of minutes after you do. Only the event leaves your phone: type, time, strength and '
              'rough place. Raw readings are thrown away, never stored or uploaded.',
            ),
          ),
          const DsSectionHeader('Screen activity while moving'),
          _SwitchCard(
            icon: OrbIcons.phone,
            title: 'Detect phone use while driving',
            subtitle: _sensor
                ? 'Estimate only. Android only. Hands-free is not counted.'
                : 'Turn on driving detection first.',
            value: _phone,
            onChanged: _sensor ? _setPhone : null,
            children: const <Widget>[
              _Small(
                ' screen unlocks, how the phone moves (in a hand or a mount), at your ear on a call, and GPS speed. '
                'Not at red lights, parked, or in the first and last seconds of a drive.',
                lead: 'Used:',
              ),
              _Small(
                ' a lit navigation screen in a mount, a phone in a pocket or bag, Bluetooth, Android Auto or '
                'car-kit calls. Speaker calls count only while handled. If the call audio route is unknown, no '
                'calls count.',
                lead: 'Not counted:',
              ),
              _Small(
                ' messages, call numbers or contacts, web pages, which app is open, screenshots, or accessibility '
                'access. Sent: time, seconds of use, top speed, confidence.',
                lead: 'Never collected:',
              ),
              _Small(
                ' for example for a passenger. On any drive, mark "I was a passenger" or dismiss a false alarm to '
                'remove it from your report and score.',
                lead: 'It can be wrong,',
              ),
            ],
          ),
          const DsSectionHeader('Crash detection'),
          _SwitchCard(
            icon: OrbIcons.warning,
            title: 'Detect possible crashes',
            subtitle: _sensor
                ? 'Off by default. Alerts your circle if you do not answer.'
                : 'Turn on driving detection first.',
            value: _crash,
            onChanged: _sensor && !_crashBusy ? _setCrash : null,
            children: <Widget>[
              if (_crashError != null) _ErrorLine(_crashError!),
              const _Small(
                'A very hard impact followed by a quick stop from driving speed shows a full-screen "Are you OK?" '
                'with a 30 second countdown, loud alert and vibration. "I\'m OK" cancels and nothing is sent. '
                '"I need help" alerts your circle at once. No answer sends your circle a notification with your '
                'location.',
              ),
              Container(
                padding: const EdgeInsets.all(AppSpace.md),
                decoration: BoxDecoration(
                  color: c.warningSoft,
                  borderRadius: BorderRadius.circular(AppRadius.md),
                  border: Border.all(color: c.warningBorder),
                ),
                child: Para(
                  'It can be wrong. Mark false alarms on the alert screen or in Safety > Crash reports. Not '
                  'certified crash detection; it never contacts emergency services. A phone destroyed or switched '
                  'off in a crash sends no alert.',
                  style: inter(12, line: 1.4, color: c.warningText),
                ),
              ),
              const _Small(
                'Allow notifications and "display over lock screen" so the prompt shows on a locked phone.',
              ),
            ],
          ),
          const DsSectionHeader('Battery and how it works'),
          const _Small(
            'Sensors and fast GPS run only during trips, so extra battery use is small. Background location '
            'sharing must be on.',
          ),
          const _Small(
            '1. Location updates notice you are driving.\n'
            '2. The phone watches motion sensor and GPS speed.\n'
            '3. Matching sudden changes count; bumps, potholes and picking the phone up do not.\n'
            '4. Only the event goes to your server. Switching off discards anything not yet sent.',
          ),
        ],
      ],
    );
  }
}

/// A switch with its explanation under it, in one card. The whole first line toggles.
class _SwitchCard extends StatelessWidget {
  const _SwitchCard({
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.value,
    required this.onChanged,
    required this.children,
  });

  static const EdgeInsets pad = EdgeInsets.symmetric(horizontal: 16, vertical: 14);

  final IconData icon;
  final String title;
  final String subtitle;
  final bool value;
  final ValueChanged<bool>? onChanged;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final DsColors c = DsColors.of(context);
    final ValueChanged<bool>? cb = onChanged;
    return DsCard(
      padding: EdgeInsets.zero,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          MergeSemantics(
            child: Semantics(
              toggled: value,
              enabled: cb != null,
              child: Material(
                type: MaterialType.transparency,
                child: InkWell(
                  borderRadius: const BorderRadius.vertical(top: Radius.circular(AppRadius.lg)),
                  onTap: cb == null ? null : () => cb(!value),
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(16, 14, 16, 0),
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(minHeight: 44),
                      child: Row(
                        children: <Widget>[
                          Icon(icon, size: 22, color: cb == null ? c.faint : c.accentInk),
                          const SizedBox(width: AppSpace.md),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: <Widget>[
                                Text(title, style: inter(15, weight: FontWeight.w600, color: cb == null ? c.muted : c.text)),
                                Para(subtitle, style: inter(12, line: 1.4, color: c.muted)),
                              ],
                            ),
                          ),
                          const SizedBox(width: AppSpace.md),
                          ExcludeSemantics(child: DsToggle(value: value, onChanged: cb)),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 10, 16, 14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: dsSpaced(children, AppSpace.s10),
            ),
          ),
        ],
      ),
    );
  }
}

/// What went wrong with the switch above it; read out when it appears.
class _ErrorLine extends StatelessWidget {
  const _ErrorLine(this.text);

  final String text;

  @override
  Widget build(BuildContext context) {
    final DsColors c = DsColors.of(context);
    return Semantics(
      liveRegion: true,
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Icon(OrbIcons.errorCircle, size: 16, color: c.dangerLink),
          const SizedBox(width: AppSpace.sm),
          Expanded(child: Para(text, style: inter(12, line: 1.4, color: c.dangerLink))),
        ],
      ),
    );
  }
}

/// 12 / 1.4 muted text, with an optional bold lead-in.
class _Small extends StatelessWidget {
  const _Small(this.text, {this.lead});

  final String text;
  final String? lead;

  @override
  Widget build(BuildContext context) {
    final DsColors c = DsColors.of(context);
    return Para.rich(
      TextSpan(
        children: <InlineSpan>[
          if (lead != null) TextSpan(text: lead, style: TextStyle(fontWeight: FontWeight.w700, color: c.textSecondary)),
          TextSpan(text: text),
        ],
      ),
      style: inter(12, line: 1.4, color: c.muted),
    );
  }
}
