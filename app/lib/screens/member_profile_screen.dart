import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:latlong2/latlong.dart';

import '../widgets/openfamily_map_layers.dart';
import '../models/member.dart';
import '../services/alert_service.dart' show AlertEvents;
import '../services/api_client.dart';
import '../services/driving_presence.dart';
import '../services/location_refresh_service.dart';
import '../services/member_edit_service.dart';
import '../theme/app_theme.dart';
import '../widgets/drive_kit.dart';
import '../widgets/ds/ds.dart';
import '../widgets/member_admin_section.dart';
import '../widgets/member_avatar_bubble.dart';
import '../widgets/live_speed.dart';
import '../services/speed_units.dart';
import '../utils/member_status.dart';
import 'bubble_create_screen.dart';
import 'daily_history_screen.dart';
import 'day_detail_screen.dart';
import 'notification_prefs_screen.dart';
import '../widgets/trips_entry_button.dart';

/// A full-screen member profile: battery, location, and driving data, with a
/// purple location-pin "Day Detail" entry point at the bottom that opens the
/// location-history timeline.
///
/// Tapping a member bubble on the map opens this screen (not a modal bottom
/// sheet). Tapping a name in the member list still recenters the map.
class MemberProfileScreen extends StatelessWidget {
  const MemberProfileScreen({
    super.key,
    required this.member,
    this.selfUserId,
    this.adminService = const ApiMemberEditService(),
    this.tileProvider,
    this.now,
  });

  /// Replace the admin lookup, the base-map tiles and the clock (tests and pictures).
  final MemberEditService adminService;
  final TileProvider? tileProvider;
  final DateTime? now;

  final Member member;

  /// The signed-in user's id; defaults to the one learned from the WebSocket
  /// welcome frame. Rows that are only about *other* people (Bubble,
  /// per-member notifications) are hidden on your own profile, where the
  /// server would answer 400.
  final String? selfUserId;

  bool get _isSelf {
    final String? me = selfUserId ?? AlertEvents.selfUserId;
    return me != null && me == member.id;
  }

  @override
  Widget build(BuildContext context) {
    final DsColors c = DsColors.of(context);
    return DsScreen(
      title: member.name,
      backSize: 46,
      children: <Widget>[
        // Header: avatar + name + status in words.
        Row(
          children: <Widget>[
            StatusAvatar(member: member, size: 56, plain: true, fontSize: 21),
            const SizedBox(width: AppSpace.s14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Text(member.name, style: inter(18, weight: FontWeight.w700, color: c.text)),
                  Text(_statusWords, style: inter(13, color: c.muted)),
                ],
              ),
            ),
          ],
        ),
        // A live map pinning the member, with the blue circle showing the range (GPS accuracy)
        // around their fix.
        if (member.position != null) _AccuracyMapPreview(member: member, tileProvider: tileProvider),
        _statCards(context),
        PlainRows(
          children: <Widget>[
            if (member.placePresence != null)
              PlainRow(
                minHeight: 60,
                icon: _placeIcon(member.placePresence!),
                title: placePresenceLabel(member.placePresence!, now: now),
                subtitle: 'Place',
                semanticLabel: 'Place: ${placePresenceLabel(member.placePresence!, now: now)}',
              ),
            PlainRow(
              minHeight: 60,
              icon: OrbIcons.pin,
              title: member.address.isEmpty ? '—' : member.address,
              subtitle: 'Address',
              semanticLabel: 'Address: ${member.address.isEmpty ? 'unknown' : member.address}',
            ),
          ],
        ),
        // Draws nothing (and takes no gap) unless the caller is an admin.
        const DsGap(0),
        MemberAdminSection(
          memberId: member.id,
          memberName: member.name,
          service: adminService,
          topGap: AppSpace.md,
        ),
        _LocationRefreshButton(memberId: member.id),
        PlainRows(
          children: <Widget>[
            // Day Detail (location history) entry point.
            PlainRow(
              minHeight: 60,
              icon: OrbIcons.pin,
              title: 'Day Detail',
              subtitle: 'Location history',
              chevron: true,
              onTap: () => Navigator.of(context).push(
                MaterialPageRoute<void>(builder: (_) => DayDetailScreen(member: member)),
              ),
            ),
            // The map-based Daily History scrubber.
            PlainRow(
              minHeight: 60,
              icon: OrbIcons.clock,
              title: 'Daily history',
              subtitle: 'Replay the day on the map',
              chevron: true,
              onTap: () => openDailyHistory(context, member),
            ),
            TripsEntryButton(member: member),
            if (member.position != null && !_isSelf) BubbleEntryButton(member: member),
            if (!_isSelf)
              PlainRow(
                minHeight: 60,
                icon: OrbIcons.bell,
                title: 'Notifications',
                subtitle: 'Choose which alerts you get about ${member.name}',
                chevron: true,
                semanticLabel: 'Notification settings for ${member.name}',
                onTap: () => Navigator.of(context).push(
                  MaterialPageRoute<void>(
                    builder: (_) => NotificationPrefsScreen(memberId: member.id, memberName: member.name),
                  ),
                ),
              ),
          ],
        ),
      ],
    );
  }

  String get _statusWords => switch (member.status) {
        MemberStatus.normal => 'Live, real-time and accurate',
        MemberStatus.gpsIssue => 'GPS accuracy issue, approximate location',
        _ => member.status.description,
      };

  /// Battery, accuracy, status and ETA, two by two; one under the other at large text.
  Widget _statCards(BuildContext context) {
    final DsColors c = DsColors.of(context);
    Widget status([double? mps, UnitSystem units = UnitSystem.imperial]) => _StatCard(
          icon: (member.showsMovementBadge ? movementGlyph(member.movement) : null) ?? OrbIcons.pauseCircle,
          color: c.accentInk,
          label: 'Status',
          value: _drivingStatus(mps, units),
        );
    final List<Widget> cards = <Widget>[
      _StatCard(
        icon: _batteryIcon(),
        color: _batteryColor(c),
        label: 'Battery',
        value: member.batteryPercent > 0
            ? member.showsCharging
                ? '${member.batteryPercent}% · Charging'
                : '${member.batteryPercent}%'
            : 'Offline',
      ),
      _StatCard(icon: OrbIcons.locate, color: c.infoAccent, label: 'Accuracy', value: _accuracyLabel),
      member.movement == MovementType.car
          ? LiveSpeedBuilder(
              member: member,
              builder: (BuildContext _, double? mps, UnitSystem units) => status(mps, units),
            )
          : status(),
      _StatCard(icon: OrbIcons.clock, color: c.accentInk, label: 'ETA', value: member.eta ?? '—'),
    ];
    if (largeText(context, 1.4)) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: dsSpaced(cards, AppSpace.sm),
      );
    }
    Widget pair(int i) => IntrinsicHeight(
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              Expanded(child: cards[i]),
              const SizedBox(width: AppSpace.sm),
              Expanded(child: cards[i + 1]),
            ],
          ),
        );
    return Column(children: <Widget>[pair(0), const SizedBox(height: AppSpace.sm), pair(2)]);
  }

  IconData _placeIcon(PlacePresence p) => switch (p.placeName.trim().toLowerCase()) {
        'home' => OrbIcons.home,
        'work' || 'office' => OrbIcons.briefcase,
        'school' => OrbIcons.school,
        'gym' => OrbIcons.gym,
        _ => p.isAt ? (movementGlyph(member.movement) ?? OrbIcons.homeDoor) : OrbIcons.homeDoor,
      };

  IconData _batteryIcon() {
    if (member.showsCharging) return OrbIcons.batteryCharging;
    if (member.batteryPercent <= 20) return OrbIcons.batteryLow;
    if (member.batteryPercent > 80) return OrbIcons.batteryFull;
    return OrbIcons.battery;
  }

  Color _batteryColor(DsColors c) {
    if (member.batteryPercent <= 0) return c.muted;
    if (member.showsCharging) return c.success;
    if (member.batteryPercent <= 20) return c.dangerAccent;
    if (member.batteryPercent <= 50) return c.warningAccent;
    return c.success;
  }

  String _drivingStatus([double? mps, UnitSystem units = UnitSystem.imperial]) {
    final DrivingView d = member.drivingView(liveSpeedMps: mps);
    final double? v = d.speedMps;
    if (d.isDriving) {
      if (v == null) return d.word;
      final String speed = units.formatSpeed(v);
      return isSpeedingMps(v) ? 'Speeding · $speed' : 'Driving · $speed';
    }
    if (member.movement == MovementType.none ||
        member.movement == MovementType.car) {
      return 'Not moving';
    }
    return member.movement.label;
  }

  /// Human-readable GPS accuracy label (e.g. "± 45 m"), or "—" when the member
  /// has never reported a location.
  String get _accuracyLabel {
    if (member.position == null) return '—';
    final double? acc = member.accuracyMeters;
    if (acc == null || acc <= 0) return 'Unknown';
    return '± ${UnitPreferenceService.units.value.formatRadius(acc < 1 ? 1 : acc)}';
  }
}

class _LocationRefreshButton extends StatefulWidget {
  const _LocationRefreshButton({required this.memberId});

  final String memberId;

  @override
  State<_LocationRefreshButton> createState() => _LocationRefreshButtonState();
}

class _LocationRefreshButtonState extends State<_LocationRefreshButton> {
  bool _sending = false;
  String? _status;

  Future<void> _request() async {
    if (_sending) return;
    setState(() {
      _sending = true;
      _status = 'Requesting a fresh location…';
    });
    try {
      final Map<String, dynamic> response =
          await LocationRefreshService.request(widget.memberId);
      if (!mounted) return;
      final String status = response['status'] as String? ?? 'queued';
      setState(() {
        _status = switch (status) {
          'cooldown' => 'A recent location request is still cooling down.',
          'coalesced' => 'A location request is already in progress.',
          _ => 'Request sent. The map will update when the phone responds.',
        };
      });
    } on ApiException catch (error) {
      if (!mounted) return;
      setState(() => _status = error.message);
    } catch (_) {
      if (!mounted) return;
      setState(() => _status = 'Could not request a location right now.');
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        FormButton(
          label: 'Update location',
          icon: OrbIcons.refresh,
          height: 52,
          busy: _sending,
          onPressed: _request,
        ),
        if (_status != null)
          DsMessage(
            _status!,
            tone: _sending ? DsTone.info : DsTone.success,
          ),
      ],
    );
  }
}

/// A compact map pinning a single member with a blue circle that shows the
/// range (GPS accuracy) around their current position.
class _AccuracyMapPreview extends StatelessWidget {
  const _AccuracyMapPreview({required this.member, this.tileProvider});

  final Member member;
  final TileProvider? tileProvider;

  @override
  Widget build(BuildContext context) {
    final LatLng center = member.position!;
    return Semantics(
      label: 'Map showing ${member.name} with the accuracy circle',
      child: DsCard(
        clip: true,
        padding: EdgeInsets.zero,
        child: SizedBox(
          height: 180,
          width: double.infinity,
          child: FlutterMap(
            options: MapOptions(
              backgroundColor: mapBackground(context),
              initialCenter: center,
              initialZoom: _zoom(center.latitude),
              interactionOptions: const InteractionOptions(
                flags: InteractiveFlag.all & ~InteractiveFlag.rotate,
              ),
            ),
            children: <Widget>[
              OpenFamilyTileLayer(tileProvider: tileProvider),
              CircleLayer(
                circles: <CircleMarker>[
                  CircleMarker(
                    point: center,
                    radius: _radiusFor(),
                    useRadiusInMeter: true,
                    color: const Color(0xFF38BDF8).withValues(alpha: 0.14),
                    borderColor: const Color(0xFF38BDF8).withValues(alpha: 0.6),
                    borderStrokeWidth: 2,
                  ),
                ],
              ),
              MarkerLayer(
                markers: <Marker>[
                  Marker(
                    point: center,
                    width: 43,
                    height: 43,
                    child: StatusAvatar(
                      member: member,
                      size: 43,
                      plain: true,
                      ring: 3,
                      ringColor: kMapPaper,
                      fontSize: 16,
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  /// Close enough to see the circle (52 dp when there is room), never past street level.
  double _zoom(double latitude) {
    final double lat = latitude.clamp(-80.0, 80.0) * math.pi / 180;
    return (math.log(156543.03392 * math.cos(lat) * 52 / _radiusFor()) / math.ln2).clamp(9.0, 19.0);
  }

  double _radiusFor() {
    final double? acc = member.accuracyMeters;
    if (acc == null || acc <= 0) {
      return member.status == MemberStatus.gpsIssue ? 300.0 : 50.0;
    }
    return acc;
  }
}

/// One figure of the profile: icon, value, label.
class _StatCard extends StatelessWidget {
  const _StatCard({required this.icon, required this.color, required this.label, required this.value});

  final IconData icon;
  final Color color;
  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    final DsColors c = DsColors.of(context);
    return DsCard(
      semanticLabel: '$label: $value',
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      child: Row(
        children: <Widget>[
          Icon(icon, size: 20, color: color),
          const SizedBox(width: AppSpace.s10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisAlignment: MainAxisAlignment.center,
              children: <Widget>[
                Text(value, style: inter(15, weight: FontWeight.w600, color: c.text)),
                Text(label, style: inter(12, color: c.muted)),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// "Create Bubble": a one-tap temporary geofence around this person's current
/// location (docs/bubbles.md). Hidden until the person has a location.
class BubbleEntryButton extends StatelessWidget {
  const BubbleEntryButton({super.key, required this.member});

  final Member member;

  @override
  Widget build(BuildContext context) {
    return PlainRow(
      minHeight: 60,
      icon: OrbIcons.bubbles,
      title: 'Create Bubble',
      subtitle: 'Get an alert when ${member.name} leaves this spot',
      chevron: true,
      semanticLabel: 'Create a Bubble around ${member.name}',
      onTap: () {
        Navigator.of(context).push(
          MaterialPageRoute<void>(
            builder: (_) => BubbleCreateScreen(member: member),
          ),
        );
      },
    );
  }
}
