import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:latlong2/latlong.dart' hide Path;
import 'package:share_plus/share_plus.dart';

import '../models/member.dart';
import '../services/location_service.dart';
import '../services/sharing_service.dart';
import '../theme/app_theme.dart';
import 'ds/ds.dart';
import 'member_avatar_bubble.dart';
import 'openfamily_map_layers.dart';

/// Opens the sharing sheet: the "share a link with anyone" flow first, then
/// check-in / pause / live share with one person.
Future<void> showSharingSheet(
  BuildContext context, {
  required List<Member> members,
  String? selfId,
  SharingService service = const SharingService(),
  Future<({double lat, double lon})?> Function()? locate,
  DateTime Function()? clock,
  Future<void> Function(String url)? shareUrl,
}) {
  return showDsSheet<void>(
    context,
    builder: (BuildContext _) => SharingSheet(
      members: members,
      selfId: selfId,
      service: service,
      locate: locate,
      clock: clock,
      shareUrl: shareUrl,
    ),
  );
}

/// Primary: a revocable, expiring link anyone can open in a browser to follow
/// your live location (no app needed). Secondary: an "I'm here" check-in to
/// chosen people, a temporary pause of location sharing, and time-limited live
/// sharing with one person. The server enforces every expiry; the countdowns
/// here only mirror it.
class SharingSheet extends StatefulWidget {
  const SharingSheet({
    super.key,
    required this.members,
    required this.service,
    this.selfId,
    this.locate,
    this.clock,
    this.shareUrl,
    this.showPreviewMap = true,
  });

  /// Hands the new link to the OS share sheet. Defaults to share_plus.
  final Future<void> Function(String url)? shareUrl;

  /// Tests turn the tile-backed preview map off.
  final bool showPreviewMap;

  final List<Member> members;
  final String? selfId;
  final SharingService service;
  final Future<({double lat, double lon})?> Function()? locate;
  final DateTime Function()? clock;

  @override
  State<SharingSheet> createState() => _SharingSheetState();
}

class _SharingSheetState extends State<SharingSheet> {
  final TextEditingController _note = TextEditingController();
  final Set<String> _recipients = <String>{};
  SharingPause _pause = const SharingPause(paused: false);
  LiveShares _shares = const LiveShares();
  String? _shareWith;
  int _shareMinutes = 60;
  List<ShareLink> _links = const <ShareLink>[];
  int _linkMinutes = 60;
  int _customMinutes = 6 * 60;
  String? _lastUrl;
  Timer? _tick;
  bool _busy = false;
  String? _message;
  String? _error;

  DateTime _now() => (widget.clock ?? DateTime.now)();

  List<Member> get _others => <Member>[
        for (final Member m in widget.members)
          if (m.id != widget.selfId) m,
      ];

  @override
  void initState() {
    super.initState();
    _refresh();
    // Keep the countdown chips honest; tests inject a clock and skip this.
    if (widget.clock == null) {
      _tick = Timer.periodic(const Duration(seconds: 30), (_) {
        if (mounted) setState(() {});
      });
    }
  }

  @override
  void dispose() {
    _tick?.cancel();
    _note.dispose();
    super.dispose();
  }

  Future<void> _refresh() async {
    try {
      final SharingPause p = await widget.service.pauseStatus();
      final LiveShares s = await widget.service.liveShares();
      final List<ShareLink> links = await widget.service.shareLinks();
      if (!mounted) return;
      setState(() {
        _pause = p;
        _shares = s;
        _links = links;
      });
    } catch (_) {
      // Leave the defaults; the actions below report their own errors.
    }
  }

  /// Replaces the success text when the action was only saved for later.
  String? _doneOverride;

  Future<void> _run(String action, Future<void> Function() body,
      {String? done}) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = null;
      _message = null;
    });
    try {
      _doneOverride = null;
      await body();
      if (!mounted) return;
      setState(() => _message = _doneOverride ?? done);
    } catch (e) {
      if (!mounted) return;
      setState(() => _error = sharingErrorMessage(e, action: action));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _sendCheckIn() => _run('send your check-in', () async {
        final ({double lat, double lon})? pos =
            widget.locate != null ? await widget.locate!() : await _locate();
        try {
          await widget.service.checkIn(
            recipientIds: _recipients.toList(),
            note: _note.text.trim(),
            lat: pos?.lat,
            lon: pos?.lon,
          );
        } on CheckInQueued catch (q) {
          // Saved on the phone, not delivered yet: say so, and do not ask them to press again.
          _doneOverride = q.message;
        }
        if (mounted) {
          _note.clear();
          _recipients.clear();
        }
      }, done: 'Check-in sent.');

  Future<({double lat, double lon})?> _locate() async {
    final p = await LocationService.currentPosition();
    return p == null ? null : (lat: p.latitude, lon: p.longitude);
  }

  Future<void> _setPause({int? minutes, DateTime? until}) =>
      _run('pause sharing', () async {
        final SharingPause p =
            await widget.service.pause(minutes: minutes, until: until);
        if (mounted) setState(() => _pause = p);
      }, done: 'Location sharing paused. SOS still shares your location.');

  Future<void> _customPause() async {
    final DateTime now = _now();
    final DateTime? date = await showDatePicker(
      context: context,
      initialDate: now,
      firstDate: now,
      lastDate: now.add(const Duration(days: 30)),
    );
    if (date == null || !mounted) return;
    final TimeOfDay? time = await showTimePicker(
      context: context,
      initialTime: TimeOfDay.fromDateTime(now.add(const Duration(hours: 2))),
    );
    if (time == null) return;
    final DateTime until =
        DateTime(date.year, date.month, date.day, time.hour, time.minute);
    if (!until.isAfter(now.add(const Duration(minutes: 1)))) {
      setState(() => _error = 'Pick a time at least a minute from now.');
      return;
    }
    await _setPause(until: until);
  }

  Future<void> _resume() => _run('resume sharing', () async {
        await widget.service.resume();
        if (mounted) setState(() => _pause = const SharingPause(paused: false));
      }, done: 'Location sharing resumed.');

  Future<void> _shareLink(String url) async {
    final Future<void> Function(String)? custom = widget.shareUrl;
    if (custom != null) return custom(url);
    await Share.share(url, subject: 'My live location');
  }

  Future<void> _startLink() => _run('create the link', () async {
        final ShareLink link =
            await widget.service.createShareLink(minutes: _linkMinutes);
        final List<ShareLink> links = await widget.service.shareLinks();
        if (mounted) {
          setState(() {
            _links = links;
            _lastUrl = link.url;
          });
        }
        if (link.url != null) await _shareLink(link.url!);
      }, done: 'Link created. Anyone who opens it can follow you until it ends.');

  Future<void> _stopLink(ShareLink l) => _run('stop sharing', () async {
        await widget.service.stopShareLink(l.id);
        final List<ShareLink> links = await widget.service.shareLinks();
        if (mounted) setState(() => _links = links);
      }, done: 'Stopped sharing. That link no longer works.');

  Future<void> _copyLast() async {
    final String? url = _lastUrl;
    if (url == null) return;
    await Clipboard.setData(ClipboardData(text: url));
    if (mounted) setState(() => _message = 'Link copied.');
  }

  Future<void> _pickCustomDuration() async {
    final int? hours = await showDsDialog<int>(
      context,
      builder: (BuildContext _) =>
          _CustomHoursDialog(initialHours: _customMinutes ~/ 60),
    );
    if (hours != null && mounted) {
      setState(() {
        _customMinutes = hours * 60;
        _linkMinutes = _customMinutes;
      });
    }
  }

  static const List<(int, String)> _linkDurations = <(int, String)>[
    (60, '1 hour'),
    (120, '2 hours'),
    (240, '4 hours'),
    (480, '8 hours'),
    (1440, '24 hours'),
  ];

  /// Opens the list of durations; the custom entry asks for the hours.
  Future<void> _pickDuration() async {
    final int? v = await showDsPicker<int>(
      context,
      title: 'Duration',
      options: <int, String>{
        for (final (int, String) o in _linkDurations) o.$1: o.$2,
        _customValue: _durationValue == _customValue ? _customLabel() : 'Custom (up to 72 h)',
      },
      selected: _durationValue,
    );
    if (v == null || !mounted) return;
    if (v == _customValue) {
      await _pickCustomDuration();
    } else {
      setState(() => _linkMinutes = v);
    }
  }

  String get _durationLabel {
    for (final (int, String) o in _linkDurations) {
      if (o.$1 == _linkMinutes) return o.$2;
    }
    return _customLabel();
  }

  Future<void> _pickPerson() async {
    final String? v = await showDsPicker<String>(
      context,
      title: 'Person',
      options: <String, String>{for (final Member m in _others) m.id: m.name},
      selected: _shareWith,
    );
    if (v != null && mounted) setState(() => _shareWith = v);
  }

  /// Which of the other ways are unfolded.
  final Set<String> _open = <String>{};

  /// Picker value: a preset, or [_customValue] for the custom entry.
  static const int _customValue = -1;
  int get _durationValue =>
      _linkDurations.any(((int, String) o) => o.$1 == _linkMinutes)
          ? _linkMinutes
          : _customValue;

  String _customLabel() => 'Custom (${_customMinutes ~/ 60} h)';

  Future<void> _startShare() => _run('share your location', () async {
        await widget.service
            .shareLive(viewerId: _shareWith!, minutes: _shareMinutes);
        final LiveShares s = await widget.service.liveShares();
        if (mounted) setState(() => _shares = s);
      }, done: 'Live location shared.');

  Future<void> _endShare(LiveShare s) => _run('stop sharing', () async {
        await widget.service.endLiveShare(s.id);
        final LiveShares next = await widget.service.liveShares();
        if (mounted) setState(() => _shares = next);
      }, done: 'Stopped sharing with ${s.name}.');

  Member? get _self {
    for (final Member m in widget.members) {
      if (m.id == widget.selfId) return m;
    }
    return null;
  }

  Member? _memberOf(String id) {
    for (final Member m in widget.members) {
      if (m.id == id) return m;
    }
    return null;
  }

  @override
  Widget build(BuildContext context) {
    final DsColors c = DsColors.of(context);
    final DateTime now = _now();
    final List<ShareLink> links = <ShareLink>[
      for (final ShareLink l in _links)
        if (!l.expiredAt(now)) l,
    ];
    final TextStyle note = AppType.secondary.copyWith(color: c.textSecondary);
    // Scale-friendly: everything is full width, wraps, and scrolls; nothing
    // relies on a fixed height or a single row of controls.
    // As tall as the screen allows, so unfolding a section never moves the sheet.
    final MediaQueryData mq = MediaQuery.of(context);
    return Container(
      height: mq.size.height - math.max(52, mq.viewPadding.top + AppSpace.sm),
      padding: EdgeInsets.only(bottom: mq.viewInsets.bottom),
      child: DsSheetScaffold(
        child: SingleChildScrollView(
          padding: EdgeInsets.fromLTRB(AppSpace.lg, AppSpace.sm, AppSpace.lg, DsSheetScaffold.bottomPadding(context)),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              Semantics(
                header: true,
                child: Text(
                  'Share your live location with anyone, no app needed',
                  style: AppType.title.copyWith(color: c.text),
                ),
              ),
              const SizedBox(height: AppSpace.md),
              _SharePreview(member: _self, showMap: widget.showPreviewMap),
              const SizedBox(height: AppSpace.md),
              Text(
                'Anyone with the link can see your live location, name, photo, '
                'and battery status. You can stop sharing at any time.',
                style: note.copyWith(height: 1.45),
              ),
              const SizedBox(height: AppSpace.md),
              _ValueButton(
                key: const ValueKey<String>('link-duration'),
                label: 'Duration',
                value: _durationLabel,
                onTap: _busy ? null : _pickDuration,
              ),
              const SizedBox(height: AppSpace.md),
              DsPillButton(
                key: const ValueKey<String>('start-link'),
                label: 'Start sharing',
                height: 52,
                onPressed: _busy ? null : _startLink,
              ),
              if (_error != null) ...<Widget>[
                const SizedBox(height: AppSpace.md),
                Semantics(
                  liveRegion: true,
                  child: Text(_error!, style: note.copyWith(color: c.dangerLink)),
                ),
              ],
              if (_message != null) ...<Widget>[
                const SizedBox(height: AppSpace.md),
                Semantics(liveRegion: true, child: Text(_message!, style: note)),
              ],
              if (_lastUrl != null) ...<Widget>[
                const SizedBox(height: AppSpace.md),
                _evenRow(<Widget>[
                  _SheetButton(
                    key: const ValueKey<String>('link-share-again'),
                    label: 'Share again',
                    onPressed: () => _run('share the link', () => _shareLink(_lastUrl!)),
                  ),
                  _SheetButton(
                    key: const ValueKey<String>('link-copy'),
                    label: 'Copy link',
                    icon: OrbIcons.copyBack,
                    onPressed: _copyLast,
                  ),
                ]),
              ],
              for (int i = 0; i < links.length; i++) ...<Widget>[
                SizedBox(height: i == 0 ? AppSpace.md : AppSpace.sm),
                _LinkRow(
                  key: ValueKey<String>('link-${links[i].id}'),
                  index: i + 1,
                  link: links[i],
                  left: links[i].expiresAt.difference(now),
                  onStop: _busy ? null : () => _stopLink(links[i]),
                ),
              ],
              const SizedBox(height: AppSpace.md),
              Divider(height: 1, color: c.border),
              const SizedBox(height: AppSpace.sm),
              Semantics(
                header: true,
                child: Text(
                  'Other ways to share',
                  style: AppType.label.copyWith(height: AppType.normalLine, color: c.muted),
                ),
              ),
              _checkInSection(),
              _pauseSection(now),
              _personSection(now),
            ],
          ),
        ),
      ),
    );
  }

  /// Equal widths side by side, or one per line at large text.
  Widget _evenRow(List<Widget> children) {
    if (MediaQuery.textScalerOf(context).scale(16) > 16 * 1.3) {
      return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: dsSpaced(children, AppSpace.sm));
    }
    return Row(
      children: <Widget>[
        for (int i = 0; i < children.length; i++) ...<Widget>[
          if (i > 0) const SizedBox(width: AppSpace.sm),
          Expanded(child: children[i]),
        ],
      ],
    );
  }

  Widget _checkInSection() => _section(
        key: 'more-checkin',
        icon: OrbIcons.pin,
        title: "I'm here",
        children: <Widget>[
          _hint('Send your current location once to the people you choose.'),
          if (_others.isEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: AppSpace.sm),
              child: _hint('No one else is in this circle yet.'),
            ),
          for (final Member m in _others)
            _PickRow(
              key: ValueKey<String>('checkin-${m.id}'),
              member: m,
              value: _recipients.contains(m.id),
              onChanged: _busy
                  ? null
                  : (bool v) => setState(() => v ? _recipients.add(m.id) : _recipients.remove(m.id)),
            ),
          _NoteField(controller: _note),
          const SizedBox(height: AppSpace.sm),
          DsPillButton(
            key: const ValueKey<String>('send-checkin'),
            label: 'Send check-in',
            height: 48,
            onPressed: _busy || _recipients.isEmpty ? null : _sendCheckIn,
          ),
        ],
      );

  Widget _pauseSection(DateTime now) {
    final bool paused = _pause.activeAt(now);
    return _section(
      key: 'more-pause',
      icon: OrbIcons.pauseCircle,
      title: 'Pause sharing',
      subtitle: paused ? 'Paused' : null,
      children: <Widget>[
        if (paused) ...<Widget>[
          _hint(
            'Paused. ${formatTimeLeft(_pause.until!.difference(now))}. '
            'Your circles and link viewers cannot see your location. '
            'SOS still shares it.',
          ),
          const SizedBox(height: AppSpace.sm),
          _SheetButton(label: 'Resume sharing', height: 48, onPressed: _busy ? null : _resume),
        ] else ...<Widget>[
          _hint('Your circles and link viewers cannot see your location while paused. SOS still shares it.'),
          const SizedBox(height: AppSpace.sm),
          _evenRow(<Widget>[
            _PillChoice(label: '1 hour', onTap: _busy ? null : () => _setPause(minutes: 60)),
            _PillChoice(
              label: 'Until tomorrow',
              onTap: _busy ? null : () => _setPause(until: pauseUntilTomorrow(now)),
            ),
            _PillChoice(label: 'Custom…', onTap: _busy ? null : _customPause),
          ]),
        ],
      ],
    );
  }

  Widget _personSection(DateTime now) {
    final DsColors c = DsColors.of(context);
    final List<LiveShare> outgoing = _shares.withoutExpired(now).outgoing;
    final Member? chosen = _shareWith == null ? null : _memberOf(_shareWith!);
    return _section(
      key: 'more-person',
      icon: OrbIcons.personLarge,
      title: 'Share live with one person',
      subtitle: outgoing.isEmpty ? null : '${outgoing.length} active',
      last: true,
      children: <Widget>[
        const SizedBox(height: AppSpace.sm),
        _hint('Stops by itself when the time is up.'),
        const SizedBox(height: AppSpace.sm),
        _ValueButton(
          key: const ValueKey<String>('share-person'),
          label: 'Person',
          value: chosen?.name ?? 'Choose',
          onTap: _busy || _others.isEmpty ? null : _pickPerson,
        ),
        const SizedBox(height: AppSpace.sm),
        _evenRow(<Widget>[
          for (final (int, String) o in const <(int, String)>[
            (60, '1 hour'),
            (240, '4 hours'),
            (1440, '24 hours'),
          ])
            _PillChoice(
              label: o.$2,
              selected: _shareMinutes == o.$1,
              onTap: _busy ? null : () => setState(() => _shareMinutes = o.$1),
            ),
        ]),
        const SizedBox(height: AppSpace.sm),
        _SheetButton(
          key: const ValueKey<String>('start-person-share'),
          label: 'Share with this person',
          height: 48,
          onPressed: _busy || _shareWith == null ? null : _startShare,
        ),
        for (final LiveShare s in outgoing) ...<Widget>[
          const SizedBox(height: AppSpace.sm),
          Divider(height: 1, color: c.divider),
          ConstrainedBox(
            key: ValueKey<String>('share-${s.id}'),
            constraints: const BoxConstraints(minHeight: 56),
            child: Row(
              children: <Widget>[
                _avatar(s),
                const SizedBox(width: AppSpace.md),
                Expanded(
                  child: _TwoLines(
                    title: 'Sharing with ${s.name}',
                    detail: formatTimeLeft(s.expiresAt.difference(now)),
                  ),
                ),
                const SizedBox(width: AppSpace.md),
                _SheetButton(
                  label: 'Stop',
                  semanticLabel: 'Stop sharing with ${s.name}',
                  onPressed: _busy ? null : () => _endShare(s),
                ),
              ],
            ),
          ),
        ],
      ],
    );
  }

  Widget _avatar(LiveShare s) {
    final Member? m = _memberOf(s.userId);
    return m == null
        ? DsAvatar(name: s.name, id: s.userId, fontSize: 13)
        : StatusAvatar(member: m, size: 36, plain: true, fontSize: 13);
  }

  Widget _hint(String text) => Text(
        text,
        style: AppType.secondary.copyWith(height: 1.45, color: DsColors.of(context).muted),
      );

  /// One of the other ways: a row that unfolds in place.
  Widget _section({
    required String key,
    required IconData icon,
    required String title,
    String? subtitle,
    bool last = false,
    required List<Widget> children,
  }) {
    final DsColors c = DsColors.of(context);
    final bool open = _open.contains(key);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        Semantics(
          key: ValueKey<String>(key),
          container: true,
          button: true,
          expanded: open,
          child: InkWell(
            onTap: () => setState(() => open ? _open.remove(key) : _open.add(key)),
            child: ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 56),
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: AppSpace.sm),
                child: Row(
                  children: <Widget>[
                    Icon(icon, size: 20, color: c.accentInk),
                    const SizedBox(width: AppSpace.md),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisSize: MainAxisSize.min,
                        children: <Widget>[
                          Text(title, style: AppType.body.copyWith(height: AppType.normalLine, color: c.text)),
                          if (subtitle != null)
                            Text(
                              subtitle,
                              style: AppType.helper.copyWith(height: AppType.normalLine, color: c.accentInk),
                            ),
                        ],
                      ),
                    ),
                    const SizedBox(width: AppSpace.md),
                    Icon(open ? OrbIcons.chevronUpW18 : OrbIcons.chevronDown, size: 18, color: c.faint),
                  ],
                ),
              ),
            ),
          ),
        ),
        if (open) ...<Widget>[
          ...children,
          if (!last) const SizedBox(height: AppSpace.md),
        ],
        if (!last) Divider(height: 1, color: open ? c.border : c.divider),
      ],
    );
  }
}

/// Small non-interactive map with the sharer's avatar, so the person sees what
/// the link will show before they send it. Without a position a drawn street pattern stands in.
class _SharePreview extends StatelessWidget {
  const _SharePreview({required this.member, required this.showMap});

  final Member? member;
  final bool showMap;

  @override
  Widget build(BuildContext context) {
    final Member? m = member;
    final LatLng? pos = m?.position;
    Widget avatar(Member m) => StatusAvatar(member: m, size: 47, plain: true, ring: 3, fontSize: 17);
    return Semantics(
      label: 'Preview of what the link shows: your avatar on a map',
      excludeSemantics: true,
      child: ClipRRect(
        borderRadius: BorderRadius.circular(AppRadius.button),
        child: SizedBox(
          height: 104,
          child: showMap && pos != null
              ? FlutterMap(
                  options: MapOptions(
                    initialCenter: pos,
                    initialZoom: 15,
                    backgroundColor: DsColors.of(context).inset,
                    interactionOptions:
                        const InteractionOptions(flags: InteractiveFlag.none),
                  ),
                  children: <Widget>[
                    const OpenFamilyTileLayer(reducedData: true),
                    MarkerLayer(markers: <Marker>[
                      Marker(point: pos, width: 47, height: 47, child: avatar(m!)),
                    ]),
                  ],
                )
              : CustomPaint(
                  painter: _StreetPainter(dark: Theme.of(context).brightness == Brightness.dark),
                  child: m == null ? null : Center(child: avatar(m)),
                ),
        ),
      ),
    );
  }
}

/// A few quiet streets, stretched to the width.
class _StreetPainter extends CustomPainter {
  const _StreetPainter({required this.dark});

  final bool dark;

  @override
  void paint(Canvas canvas, Size size) {
    canvas
      ..drawRect(Offset.zero & size, Paint()..color = dark ? const Color(0xFF131316) : const Color(0xFFE8E8EA))
      ..save()
      ..scale(size.width / 358, size.height / 104);
    Paint line(double width, Color color) => Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = width
      ..color = color;
    canvas
      ..drawPath(
        Path()
          ..moveTo(-10, 23)
          ..lineTo(368, 23)
          ..moveTo(-10, 83)
          ..lineTo(368, 69)
          ..moveTo(64, -10)
          ..lineTo(64, 114)
          ..moveTo(172, -10)
          ..lineTo(197, 114)
          ..moveTo(297, -10)
          ..lineTo(276, 114),
        line(7, dark ? const Color(0xFF222227) : const Color(0xFFF7F7F8)),
      )
      ..drawPath(
        Path()
          ..moveTo(-10, 60)
          ..cubicTo(107, 64, 233, 47, 368, 15),
        line(13, dark ? const Color(0xFF2E2E35) : const Color(0xFFFFFFFF)),
      )
      ..restore();
  }

  @override
  bool shouldRepaint(_StreetPainter old) => old.dark != dark;
}

/// The dark 48 dp box "Duration   1 hour v" that opens a list.
class _ValueButton extends StatelessWidget {
  const _ValueButton({super.key, required this.label, required this.value, required this.onTap});

  final String label;
  final String value;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final DsColors c = DsColors.of(context);
    final BorderRadius corners = BorderRadius.circular(AppRadius.md);
    return Semantics(
      button: true,
      enabled: onTap != null,
      label: '$label: $value',
      excludeSemantics: true,
      onTap: onTap,
      child: Material(
        color: c.isDark ? c.nav : c.inset,
        shape: RoundedRectangleBorder(borderRadius: corners, side: BorderSide(color: c.borderStrong)),
        child: InkWell(
          borderRadius: corners,
          onTap: onTap,
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 48),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 15, vertical: AppSpace.xs),
              child: Row(
                children: <Widget>[
                  Text(label, style: AppType.secondary.copyWith(color: c.muted)),
                  const SizedBox(width: AppSpace.md),
                  Expanded(
                    child: Text(
                      value,
                      textAlign: TextAlign.end,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: AppType.body.copyWith(color: onTap == null ? c.faint : c.text),
                    ),
                  ),
                  const SizedBox(width: AppSpace.sm),
                  Icon(OrbIcons.chevronDown, size: 16, color: onTap == null ? c.faint : c.text),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// The grey button of the sheet: 14 dp words, radius 12.
class _SheetButton extends StatelessWidget {
  const _SheetButton({
    super.key,
    required this.label,
    required this.onPressed,
    this.icon,
    this.height = 44,
    this.semanticLabel,
  });

  final String label;
  final VoidCallback? onPressed;
  final IconData? icon;
  final double height;
  final String? semanticLabel;

  @override
  Widget build(BuildContext context) => DsPillButton.secondary(
        label: label,
        onPressed: onPressed,
        height: height,
        fontSize: 14,
        radius: AppRadius.md,
        padding: 17,
        semanticLabel: semanticLabel,
        iconWidget: icon == null
            ? null
            : Padding(padding: const EdgeInsets.only(right: 2), child: Icon(icon, size: 18)),
      );
}

/// One of the equal pills (1 hour, 4 hours...).
class _PillChoice extends StatelessWidget {
  const _PillChoice({required this.label, required this.onTap, this.selected});

  final String label;

  /// Null for a pill that acts at once instead of choosing.
  final bool? selected;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final DsColors c = DsColors.of(context);
    final bool on = selected ?? false;
    return DsTapTarget(
      child: Semantics(
        button: true,
        enabled: onTap != null,
        selected: selected,
        inMutuallyExclusiveGroup: selected == null ? null : true,
        label: label,
        excludeSemantics: true,
        onTap: onTap,
        child: Material(
          color: on ? c.accentSoft : c.raised,
          shape: StadiumBorder(side: BorderSide(color: on ? c.accentInk : c.borderStrong)),
          child: InkWell(
            customBorder: const StadiumBorder(),
            onTap: onTap,
            child: ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 44),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: AppSpace.xs),
                child: Center(
                  child: Text(
                    label,
                    textAlign: TextAlign.center,
                    style: AppType.label.copyWith(color: onTap == null ? c.faint : c.text),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// A person with a check box: the whole line toggles.
class _PickRow extends StatelessWidget {
  const _PickRow({super.key, required this.member, required this.value, required this.onChanged});

  final Member member;
  final bool value;
  final ValueChanged<bool>? onChanged;

  @override
  Widget build(BuildContext context) {
    final DsColors c = DsColors.of(context);
    final ValueChanged<bool>? cb = onChanged;
    return MergeSemantics(
      child: Semantics(
        checked: value,
        enabled: cb != null,
        child: InkWell(
          borderRadius: BorderRadius.circular(AppRadius.sm),
          onTap: cb == null ? null : () => cb(!value),
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 48),
            child: Row(
              children: <Widget>[
                StatusAvatar(member: member, size: 32, plain: true, fontSize: 13),
                const SizedBox(width: AppSpace.md),
                Expanded(
                  child: Text(
                    member.name,
                    style: AppType.body.copyWith(fontWeight: FontWeight.w400, color: c.text),
                  ),
                ),
                const SizedBox(width: AppSpace.md),
                DsCheckMark(checked: value),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// The note, with the count of letters inside the box.
class _NoteField extends StatelessWidget {
  const _NoteField({required this.controller});

  static const int _max = 280;

  final TextEditingController controller;

  @override
  Widget build(BuildContext context) {
    final DsColors c = DsColors.of(context);
    OutlineInputBorder line(Color color) => OutlineInputBorder(
          borderRadius: BorderRadius.circular(AppRadius.md),
          borderSide: BorderSide(color: color),
        );
    return Semantics(
      label: 'Note, optional',
      child: TextField(
        controller: controller,
        maxLength: _max,
        buildCounter: (BuildContext _, {required int currentLength, required bool isFocused, required int? maxLength}) =>
            null,
        style: AppType.text.copyWith(height: 20 / 14, color: c.text),
        decoration: InputDecoration(
          hintText: 'Note (optional)',
          hintStyle: AppType.text.copyWith(height: 20 / 14, color: c.faint),
          filled: true,
          fillColor: c.isDark ? c.nav : c.inset,
          isDense: true,
          contentPadding: const EdgeInsets.fromLTRB(11, 15, AppSpace.sm, 15),
          suffixIconConstraints: const BoxConstraints(),
          suffixIcon: Padding(
            padding: const EdgeInsets.only(right: 15),
            child: ValueListenableBuilder<TextEditingValue>(
              valueListenable: controller,
              builder: (BuildContext _, TextEditingValue v, __) => Text(
                '${v.text.characters.length}/$_max',
                semanticsLabel: '${v.text.characters.length} of $_max characters',
                style: AppType.caption.copyWith(color: c.faint),
              ),
            ),
          ),
          enabledBorder: line(c.borderStrong),
          focusedBorder: line(c.accentInk),
        ),
      ),
    );
  }
}

/// 14 / 600 over 12, muted.
class _TwoLines extends StatelessWidget {
  const _TwoLines({required this.title, required this.detail});

  final String title;
  final String detail;

  @override
  Widget build(BuildContext context) {
    final DsColors c = DsColors.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: <Widget>[
        Text(title, style: AppType.body.copyWith(fontSize: 14, height: AppType.normalLine, color: c.text)),
        Text(detail, style: AppType.helper.copyWith(height: AppType.normalLine, color: c.muted)),
      ],
    );
  }
}

/// A link that still works: its name, the time left and the way to end it.
class _LinkRow extends StatelessWidget {
  const _LinkRow({
    super.key,
    required this.index,
    required this.link,
    required this.left,
    required this.onStop,
  });

  final int index;
  final ShareLink link;
  final Duration left;
  final VoidCallback? onStop;

  @override
  Widget build(BuildContext context) {
    final DsColors c = DsColors.of(context);
    final String name = link.label.isEmpty ? 'Link $index' : link.label;
    final bool large = MediaQuery.textScalerOf(context).scale(16) > 16 * 1.3;
    final Widget words = Row(
      children: <Widget>[
        Icon(OrbIcons.link, size: 18, color: c.text),
        const SizedBox(width: AppSpace.s10),
        Expanded(child: _TwoLines(title: name, detail: formatTimeLeft(left))),
      ],
    );
    final Widget stop = DsPillButton.small(
      label: 'Stop sharing',
      semanticLabel: 'Stop sharing $name',
      style: DsPillStyle.softDanger,
      radius: AppRadius.tile,
      padding: 13,
      onPressed: onStop,
    );
    return DecoratedBox(
      decoration: BoxDecoration(color: c.raised, borderRadius: BorderRadius.circular(AppRadius.md)),
      child: Padding(
        padding: EdgeInsets.fromLTRB(AppSpace.s14, large ? AppSpace.s10 : AppSpace.xs, AppSpace.xs, AppSpace.xs),
        child: large
            ? Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: <Widget>[words, const SizedBox(height: AppSpace.sm), stop],
              )
            : Row(children: <Widget>[Expanded(child: words), const SizedBox(width: AppSpace.s10), stop]),
      ),
    );
  }
}

/// Asks for a whole number of hours (1 to 72). Owns its controller so it is
/// disposed only after the dialog's exit animation.
class _CustomHoursDialog extends StatefulWidget {
  const _CustomHoursDialog({required this.initialHours});

  final int initialHours;

  @override
  State<_CustomHoursDialog> createState() => _CustomHoursDialogState();
}

class _CustomHoursDialogState extends State<_CustomHoursDialog> {
  late final TextEditingController _c =
      TextEditingController(text: '${widget.initialHours}');

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return DsDialog(
      title: 'Custom duration',
      titleStyle: AppType.heading,
      actionsInRow: true,
      actions: <Widget>[
        DsPillButton.secondary(label: 'Cancel', height: 48, onPressed: () => Navigator.pop(context)),
        DsPillButton(
          label: 'Set',
          height: 48,
          onPressed: () {
            final int? h = int.tryParse(_c.text);
            if (h != null && h >= 1 && h <= kMaxShareLinkMinutes ~/ 60) {
              Navigator.pop(context, h);
            }
          },
        ),
      ],
      children: <Widget>[
        DsTextField(
          fieldKey: const ValueKey<String>('custom-hours'),
          label: 'Hours (1 to 72)',
          helper: 'Up to 72 hours (3 days)',
          controller: _c,
          autofocus: true,
          keyboardType: TextInputType.number,
          inputFormatters: <TextInputFormatter>[
            FilteringTextInputFormatter.digitsOnly,
          ],
        ),
      ],
    );
  }
}
