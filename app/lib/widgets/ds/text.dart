import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';

import '../../theme/app_theme.dart';

/// True when the text is so large ([from] times the normal size) that things drawn side by side
/// go under each other.
bool largeText(BuildContext context, [double from = 1.3]) => MediaQuery.textScalerOf(context).scale(16) > 16 * from;

/// A paragraph as tall as its lines are in the mockups. [style] needs a font size and a height.
class Para extends StatelessWidget {
  const Para(String this.text, {super.key, required this.style, this.textAlign}) : span = null;
  const Para.rich(InlineSpan this.span, {super.key, required this.style, this.textAlign}) : text = null;

  final String? text;
  final InlineSpan? span;
  final TextStyle style;
  final TextAlign? textAlign;

  @override
  Widget build(BuildContext context) => ExactLines(
        lineHeight: MediaQuery.textScalerOf(context).scale(style.fontSize!) * style.height!,
        child: span == null
            ? Text(text!, style: style, textAlign: textAlign)
            : Text.rich(span!, style: style, textAlign: textAlign),
      );
}

/// Makes a paragraph as tall as its lines are in the mockups. Flutter rounds every line of text to whole
/// pixels (19.5 becomes 20), so what follows a long paragraph would sit a few pixels off. The space is taken
/// from (or added to) the end of [child], which must be nothing but one paragraph.
class ExactLines extends SingleChildRenderObjectWidget {
  const ExactLines({super.key, required this.lineHeight, required Widget super.child});

  /// Height of one line, text size included.
  final double lineHeight;

  @override
  RenderObject createRenderObject(BuildContext context) => _RenderExactLines(lineHeight);

  @override
  void updateRenderObject(BuildContext context, RenderObject renderObject) =>
      (renderObject as _RenderExactLines).lineHeight = lineHeight;
}

class _RenderExactLines extends RenderProxyBox {
  _RenderExactLines(this._lineHeight);

  double _lineHeight;
  set lineHeight(double v) {
    if (v == _lineHeight) return;
    _lineHeight = v;
    markNeedsLayout();
  }

  /// Whole pixels, so that the edges of the next box stay sharp.
  double _exact(double h) => ((h / _lineHeight).round() * _lineHeight).roundToDouble();

  @override
  double computeMinIntrinsicHeight(double width) => _exact(super.computeMinIntrinsicHeight(width));

  @override
  double computeMaxIntrinsicHeight(double width) => _exact(super.computeMaxIntrinsicHeight(width));

  @override
  Size computeDryLayout(BoxConstraints constraints) {
    final Size s = child!.getDryLayout(constraints.copyWith(minHeight: 0));
    return constraints.constrain(Size(s.width, _exact(s.height)));
  }

  @override
  void performLayout() {
    child!.layout(constraints.copyWith(minHeight: 0), parentUsesSize: true);
    size = constraints.constrain(Size(child!.size.width, _exact(child!.size.height)));
  }
}

/// A 15 / 600 title over a muted 12 dp line, for tiles and small buttons ([size] is the title's).
class DsTwoLines extends StatelessWidget {
  const DsTwoLines(this.title, this.detail, {super.key, this.size = 15});

  final String title;
  final String detail;
  final double size;

  @override
  Widget build(BuildContext context) {
    final DsColors c = DsColors.of(context);
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Text(title, style: AppType.body.copyWith(fontSize: size, height: AppType.normalLine, color: c.text)),
        Text(detail, style: AppType.helper.copyWith(height: AppType.normalLine, color: c.muted)),
      ],
    );
  }
}
