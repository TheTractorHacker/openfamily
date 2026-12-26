import 'package:flutter/material.dart';

import '../models/circle.dart';
import '../services/circle_service.dart';
import '../theme/app_theme.dart';
import '../widgets/circle_ds.dart';
import '../widgets/circle_widgets.dart';
import '../widgets/ds/ds.dart';
import 'circle_create_screen.dart';
import 'circle_detail_screen.dart';

/// Lists every circle the user belongs to (`GET /circles`) with role badges
/// and each circle's sharing status. Entry point for creating, joining and
/// managing circles.
class CirclesScreen extends StatefulWidget {
  const CirclesScreen({super.key, this.service});

  final CircleService? service;

  @override
  State<CirclesScreen> createState() => _CirclesScreenState();
}

class _CirclesScreenState extends State<CirclesScreen> {
  List<Circle>? _circles;
  CircleException? _error;
  bool _loading = true;

  CircleService get _service => widget.service ?? CircleService.instance;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final List<Circle> circles = await _service.listCircles();
      if (!mounted) return;
      setState(() {
        _circles = circles;
        _loading = false;
      });
    } on SessionExpiredException {
      rethrow;
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = describeCircleError(e);
        _loading = false;
      });
    }
  }

  Future<void> _create() async {
    final Circle? c = await Navigator.of(context).push<Circle>(
      MaterialPageRoute<Circle>(
          builder: (_) => CircleCreateScreen(service: widget.service)),
    );
    if (c != null) _load();
  }

  Future<void> _join() async {
    String draft = '';
    final String? code = await showDsDialog<String>(
      context,
      builder: (BuildContext ctx) => DsDialog(
        title: 'Join a circle',
        titleStyle: AppType.heading,
        actionsInRow: true,
        actions: <Widget>[
          DsButton.secondary(label: 'Cancel', height: 48, onPressed: () => Navigator.of(ctx).pop()),
          DsButton(label: 'Join', height: 48, onPressed: () => Navigator.of(ctx).pop(draft.trim())),
        ],
        children: <Widget>[
          DsTextField(
            label: 'Invite code',
            autofocus: true,
            textCapitalization: TextCapitalization.characters,
            onChanged: (String v) => draft = v,
            onSubmitted: (String v) => Navigator.of(ctx).pop(v.trim()),
          ),
        ],
      ),
    );
    if (code == null || code.isEmpty || !mounted) return;
    try {
      await _service.joinCircle(code);
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('You joined the circle')));
      _load();
    } on SessionExpiredException {
      rethrow;
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(describeCircleError(e).message)));
    }
  }

  Future<void> _open(Circle c) async {
    await Navigator.of(context).push<void>(MaterialPageRoute<void>(
        builder: (_) => CircleDetailScreen(circle: c, service: widget.service)));
    if (mounted) _load();
  }

  @override
  Widget build(BuildContext context) {
    final Widget? state = _state();
    return DsScreen(
      title: 'Circles',
      onRefresh: _load,
      body: state,
      actions: <Widget>[
        DsButton(label: 'New circle', icon: OrbIcons.plus, height: 52, onPressed: _create),
        DsButton.secondary(label: 'Join with a code', icon: OrbIcons.key, onPressed: _join),
      ],
      children: <Widget>[
        const CircleNote('Each circle sees you only while you share your location with it.'),
        for (final Circle c in _circles ?? const <Circle>[]) _CircleCard(circle: c, onTap: () => _open(c)),
      ],
    );
  }

  /// What fills the page instead of the list: loading, a failure, or nothing yet.
  Widget? _state() {
    if (_loading && _circles == null) return const SingleChildScrollView(child: DsSkeletonList(rows: 4));
    final CircleException? err = _error;
    if (err != null && _circles == null) {
      return DsErrorState(
        icon: err.offline ? OrbIcons.cloudOff : OrbIcons.errorCircle,
        title: err.offline ? (err.title ?? 'No connection') : 'Couldn\'t load circles',
        message: err.message,
        onRetry: _load,
      );
    }
    if ((_circles ?? const <Circle>[]).isEmpty) {
      return const DsEmptyState(
        icon: OrbIcons.people,
        title: 'No circles yet',
        message: 'Create a circle for your family or friends, or join one with an invite code.',
      );
    }
    return null;
  }
}

class _CircleCard extends StatelessWidget {
  const _CircleCard({required this.circle, required this.onTap});

  final Circle circle;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final DsColors c = DsColors.of(context);
    final bool sharing = circle.sharingEnabled;
    final String people = circlePeople(circle.memberCount);
    return DsCard(
      onTap: onTap,
      semanticLabel: '${circle.name}, ${circle.isAdmin ? 'admin' : 'member'}, '
          '$people, location ${sharing ? 'shared' : 'not shared'}'
          '${circle.expiresAt != null ? ', ${circleTimeLeftLabel(circle.expiresAt!, DateTime.now().toUtc()).toLowerCase()}' : ''}',
      child: Row(
        children: <Widget>[
          CircleTile(circle: circle),
          const SizedBox(width: AppSpace.md),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Text(
                  circle.name,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: AppType.headline.copyWith(fontSize: 17, height: 22 / 17, color: c.text),
                ),
                Text(
                  dsMeta(<String>[people, circle.isAdmin ? 'You are an admin' : 'Member']),
                  style: AppType.secondary.copyWith(height: 18 / 13, color: c.muted),
                ),
                const SizedBox(height: AppSpace.sm),
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: <Widget>[
                    DsBadge(sharing ? 'Sharing' : 'Paused', tone: sharing ? DsBadgeTone.accent : DsBadgeTone.neutral),
                    if (circle.expiresAt != null) CircleCountdownChip(expiresAt: circle.expiresAt!),
                  ],
                ),
              ],
            ),
          ),
          const SizedBox(width: AppSpace.md),
          Icon(OrbIcons.chevronRight, size: 16, color: c.faint),
        ],
      ),
    );
  }
}
