import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';

import '../../theme/app_theme.dart';

/// Marks what a widget sits on, so controls pick the mockup's fill by themselves:
/// secondary buttons and choice chips are #171717 on the page and #222224 inside a card,
/// sheet or dialog; segmented tracks are #171717 on the page and #0a0a0a on a card.
/// [DsCard], [DsRowGroup], [DsNotice], sheets and dialogs set it for their children.
class DsSurface extends InheritedWidget {
  const DsSurface({super.key, this.raised = true, required super.child});

  /// True inside a card, sheet or dialog.
  final bool raised;

  static bool isRaised(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<DsSurface>()?.raised ?? false;

  /// Fill of a secondary control here.
  static Color controlFill(BuildContext context) {
    final DsColors c = DsColors.of(context);
    return isRaised(context) ? c.raised : c.card;
  }

  @override
  bool updateShouldNotify(DsSurface old) => raised != old.raised;
}

/// Keeps a small control at its drawn size in the layout while its touch area and its
/// semantics rectangle are at least [min] square, centred on it. The mockups draw 44 dp
/// squares and 28 dp toggles; Android asks for 48 dp targets.
///
/// It must be the OUTERMOST widget of the control (outside its [Tooltip] and [Semantics]),
/// and the parent needs a little room around it: Flutter never offers a parent's child a touch
/// that is outside the parent itself.
class DsTapTarget extends SingleChildRenderObjectWidget {
  const DsTapTarget({super.key, this.min = kMinTarget, required Widget super.child});

  final double min;

  @override
  RenderObject createRenderObject(BuildContext context) => _RenderTapTarget(min);

  @override
  void updateRenderObject(BuildContext context, covariant RenderObject renderObject) {
    (renderObject as _RenderTapTarget).min = min;
  }
}

class _RenderTapTarget extends RenderProxyBox {
  _RenderTapTarget(this._min);

  double _min;
  set min(double v) {
    if (v == _min) return;
    _min = v;
    markNeedsSemanticsUpdate();
  }

  Rect get _area => Rect.fromCenter(
        center: size.center(Offset.zero),
        width: size.width < _min ? _min : size.width,
        height: size.height < _min ? _min : size.height,
      );

  @override
  Rect get semanticBounds => _area;

  /// One node of its own, so the bigger area is what screen readers and scanners see.
  @override
  void describeSemanticsConfiguration(SemanticsConfiguration config) {
    super.describeSemanticsConfiguration(config);
    config
      ..isSemanticBoundary = true
      ..isMergingSemanticsOfDescendants = true;
  }

  @override
  bool hitTest(BoxHitTestResult result, {required Offset position}) {
    if (size.contains(position)) return super.hitTest(result, position: position);
    if (!_area.contains(position)) return false;
    // In the margin: act on the nearest point of the control itself.
    final Offset inside = Offset(
      position.dx.clamp(0.0, size.width - 0.01),
      position.dy.clamp(0.0, size.height - 0.01),
    );
    return result.addWithRawTransform(
      transform: Matrix4.translationValues(inside.dx - position.dx, inside.dy - position.dy, 0),
      position: position,
      hitTest: (BoxHitTestResult r, Offset _) => super.hitTest(r, position: inside),
    );
  }
}
