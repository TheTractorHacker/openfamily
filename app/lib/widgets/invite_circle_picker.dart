import 'package:flutter/widgets.dart';

import '../models/circle.dart';
import '../services/circle_service.dart';
import 'ds/ds.dart';

/// The circle an invite without a named circle is for. Null when the person closed the question.
///
/// The only circle is used as it is; with several the person chooses, because a guess could let someone into the
/// wrong one. With [primary] the caller already shows the primary circle by name, so that one is meant.
/// Throws a [CircleException] with the reason when there is nothing to invite to.
Future<Circle?> chooseInviteCircle(BuildContext context, {CircleService? service, bool primary = false}) async {
  final DateTime now = DateTime.now();
  final List<Circle> circles = <Circle>[
    for (final Circle c in await (service ?? CircleService.instance).listCircles())
      if (!c.isExpiredAt(now)) c,
  ];
  if (circles.isEmpty) {
    throw const CircleException('You are not in a circle yet. Create or join one first, then invite people to it.');
  }
  if (primary) {
    for (final Circle c in circles) {
      if (c.isPrimary) return c;
    }
    // The screen names that circle: never make a code for a different one.
    throw const CircleException('That circle is no longer available. Go back and choose a circle again.');
  }
  final List<Circle> mine = circles.where((Circle c) => c.isAdmin).toList();
  if (mine.isEmpty) {
    throw const CircleException('Only a circle admin can create invite codes. Ask an admin for one.');
  }
  if (circles.length == 1) return mine.single;
  if (!context.mounted) return null;
  final String? id = await showDsPicker<String>(
    context,
    title: 'Invite to which circle?',
    options: <String, String>{for (final Circle c in mine) c.id: c.name},
    selected: null,
  );
  for (final Circle c in mine) {
    if (c.id == id) return c;
  }
  return null;
}
