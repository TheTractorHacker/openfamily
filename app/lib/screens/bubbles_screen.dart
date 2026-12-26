import 'package:flutter/material.dart';

import '../models/bubble.dart';
import '../services/bubble_service.dart';
import '../services/sharing_service.dart' show formatTimeLeft;
import '../theme/app_theme.dart';
import '../widgets/circle_ds.dart';
import '../widgets/ds/ds.dart';

/// The caller's active Bubbles, each with a cancel action, plus the Bubbles
/// other people drew around the caller (who and until when, no location).
class BubblesScreen extends StatefulWidget {
  const BubblesScreen({
    super.key,
    this.service = const ApiBubbleService(),
    this.now,
  });

  final BubbleService service;
  final DateTime Function()? now;

  @override
  State<BubblesScreen> createState() => _BubblesScreenState();
}

class _BubblesScreenState extends State<BubblesScreen> {
  BubbleList? _list;
  String? _error;
  String? _cancelling;

  DateTime get _now => (widget.now ?? DateTime.now)();

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final BubbleList l = (await widget.service.list()).withoutExpired(_now);
      BubbleStore.instance.set(l.mine);
      if (!mounted) return;
      setState(() {
        _list = l;
        _error = null;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() => _error = bubbleErrorMessage(e, action: 'load your Bubbles'));
    }
  }

  Future<void> _cancel(Bubble b) async {
    setState(() => _cancelling = b.id);
    try {
      await widget.service.cancel(b.id);
      await _load();
    } catch (e) {
      if (!mounted) return;
      setState(() => _error = bubbleErrorMessage(e, action: 'cancel the Bubble'));
    } finally {
      if (mounted) setState(() => _cancelling = null);
    }
  }

  @override
  Widget build(BuildContext context) {
    final BubbleList? l = _list;
    return DsScreen(
      title: 'Bubbles',
      children: <Widget>[
        const CircleNote('A Bubble alerts you when someone leaves the spot they are at now.'),
        if (_error != null) DsMessage(_error!, topGap: 0),
        if (l == null) ...<Widget>[
          if (_error == null)
            const DsSkeletonList(rows: 2)
          else
            DsButton.secondary(label: 'Try again', icon: OrbIcons.refresh, height: 48, onPressed: _load),
        ] else ...<Widget>[
          if (l.mine.isEmpty && l.aboutMe.isEmpty) ...<Widget>[
            const DsGap(20),
            const DsEmptyState(icon: OrbIcons.bubbles, title: 'No active Bubbles'),
          ],
          if (l.mine.isNotEmpty) ...<Widget>[
            ...circleSection('Your Bubbles'),
            DsRowGroup(metrics: DsRowMetrics.roomy, children: <Widget>[
              for (final Bubble b in l.mine) _mineRow(b),
            ]),
          ],
          if (l.aboutMe.isNotEmpty) ...<Widget>[
            ...circleSection('Around you'),
            DsRowGroup(metrics: DsRowMetrics.roomy, children: <Widget>[
              for (final BubbleAboutMe a in l.aboutMe)
                DsListRow(
                  leading: circleTile(context, OrbIcons.eyeRound),
                  title: '${a.creatorName} has a Bubble around you',
                  subtitle: formatTimeLeft(a.expiresAt.difference(_now)),
                ),
            ]),
          ],
          const CircleNote('You are told who made a Bubble around you and how long it lasts, never where it is.'),
          const DsNotice(
            icon: OrbIcons.info,
            lineHeight: 19 / 13,
            title: 'Make a new Bubble',
            message: 'Open a person and tap Create Bubble.',
          ),
        ],
      ],
    );
  }

  Widget _mineRow(Bubble b) {
    return DsListRow(
      leading: CirclePersonAvatar(id: b.subjectId, name: b.subjectName),
      title: b.subjectName,
      subtitle: '${formatBubbleRadius(b.radiusM)} around them \u00B7 ${formatTimeLeft(b.expiresAt.difference(_now))}',
      semanticLabel: 'Bubble around ${b.subjectName}',
      trailing: _cancelling == b.id
          ? const SizedBox(width: 24, height: 24, child: CircularProgressIndicator(strokeWidth: 2))
          : DsButton.small(
              padding: kCircleSmallPadding,
              label: 'Cancel',
              semanticLabel: 'Cancel the Bubble around ${b.subjectName}',
              onPressed: _cancelling == null ? () => _cancel(b) : null,
            ),
    );
  }
}
