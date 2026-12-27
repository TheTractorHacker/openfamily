import '../models/circle.dart';
import 'circle_selection.dart';

/// Who a new place can be shared with, from the person's circles.
class PlaceAudience {
  PlaceAudience(List<Circle> all, {DateTime? now})
      : hasFamily = all.any((Circle c) => c.isPrimary),
        circles = <Circle>[
          for (final Circle c in all)
            if (!c.isPrimary && !c.isExpiredAt(now ?? DateTime.now())) c,
        ];

  /// "Whole family" exists only for someone with a primary circle. Without one the server cannot tell who is meant.
  final bool hasFamily;

  /// The other circles (the primary circle is the family).
  final List<Circle> circles;

  /// What to start with: the only circle, or the one the app is showing. Null is the whole family, or, without a
  /// family, "not chosen yet": never a guess among several.
  Circle? get preselected {
    if (hasFamily) return null;
    if (circles.length == 1) return circles.single;
    for (final Circle c in circles) {
      if (c.id == CircleSelection.activeScope) return c;
    }
    return null;
  }
}
