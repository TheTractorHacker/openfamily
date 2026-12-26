import 'package:flutter/material.dart';

import '../../theme/app_theme.dart';
import 'list_row.dart';
import 'surface.dart';

/// Opens a bottom sheet the one way: transparent route, mockup dim, sized by its content (it
/// may grow to nearly the whole screen). Build a [DsSheet] or a [DsSheetScaffold] in it.
Future<T?> showDsSheet<T>(
  BuildContext context, {
  required WidgetBuilder builder,
  bool isDismissible = true,
  bool enableDrag = true,
  bool useRootNavigator = false,
  RouteSettings? routeSettings,
}) =>
    showModalBottomSheet<T>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      isDismissible: isDismissible,
      enableDrag: enableDrag,
      useRootNavigator: useRootNavigator,
      backgroundColor: Colors.transparent,
      barrierColor: DsColors.scrim,
      elevation: 0,
      routeSettings: routeSettings,
      builder: builder,
    );

/// The grab handle shown at the top of every bottom sheet: 36 x 4.
class DsDragHandle extends StatelessWidget {
  const DsDragHandle({super.key});

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Container(
        margin: const EdgeInsets.only(top: AppSpace.sm + 1, bottom: AppSpace.md),
        width: 36,
        height: 4,
        decoration: BoxDecoration(
          color: DsColors.of(context).handle,
          borderRadius: BorderRadius.circular(AppRadius.pill),
        ),
      ),
    );
  }
}

/// Rounded bottom-sheet surface with a drag handle, optional title and a
/// body. Use it when the body needs its own scroll view (wrap a scrolling body with the
/// controller from a `DraggableScrollableSheet`); for a plain sheet use [DsSheet].
class DsSheetScaffold extends StatelessWidget {
  const DsSheetScaffold({
    super.key,
    required this.child,
    this.title,
    this.subtitle,
    this.titleTrailing,
    this.header,
    this.gutter = AppSpace.lg,
  });

  /// Left and right space of the title.
  final double gutter;

  final String? title;

  /// 13 dp muted line under the title.
  final String? subtitle;

  /// At the end of the title line (a close or settings button).
  final Widget? titleTrailing;

  /// Extra pinned content under the title (tabs, search).
  final Widget? header;
  final Widget child;

  /// Space to leave under the last line of a sheet: 28, or more over a home indicator.
  static double bottomPadding(BuildContext context) {
    final double safe = MediaQuery.paddingOf(context).bottom + AppSpace.md;
    return safe > AppSpace.pageBottom ? safe : AppSpace.pageBottom;
  }

  @override
  Widget build(BuildContext context) {
    final DsColors c = DsColors.of(context);
    return Material(
      color: c.card,
      shape: const RoundedRectangleBorder(borderRadius: AppRadius.sheet),
      clipBehavior: Clip.antiAlias,
      child: CustomPaint(
        foregroundPainter: _SheetEdge(c.border),
        child: DsSurface(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            // Everything under the handle starts on the left edge (a header never centres itself).
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              Semantics(label: 'Drag handle', child: const DsDragHandle()),
              if (title != null)
                Padding(
                  padding: EdgeInsets.fromLTRB(gutter, 0, gutter, AppSpace.md),
                  child: Row(
                    children: <Widget>[
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: <Widget>[
                            Semantics(
                              header: true,
                              child: Text(title!, style: AppType.title.copyWith(color: c.text)),
                            ),
                            if (subtitle != null) ...<Widget>[
                              const SizedBox(height: AppSpace.xs),
                              Text(subtitle!, style: AppType.secondary.copyWith(height: 1.5, color: c.muted)),
                            ],
                          ],
                        ),
                      ),
                      if (titleTrailing != null) ...<Widget>[
                        const SizedBox(width: AppSpace.md),
                        titleTrailing!,
                      ],
                    ],
                  ),
                ),
              if (header != null) header!,
              Flexible(child: child),
            ],
          ),
        ),
      ),
    );
  }
}

/// The 1 px line along the rounded top of a sheet (CSS `border-top`).
class _SheetEdge extends CustomPainter {
  const _SheetEdge(this.color);

  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    const double r = AppRadius.xl;
    final Path outer = Path()
      ..addRRect(RRect.fromLTRBAndCorners(0, 0, size.width, size.height + r,
          topLeft: const Radius.circular(r), topRight: const Radius.circular(r)));
    final Path inner = Path()
      ..addRRect(RRect.fromLTRBAndCorners(0, 1, size.width, size.height + r,
          topLeft: const Radius.elliptical(r, r - 1), topRight: const Radius.elliptical(r, r - 1)));
    canvas.drawPath(Path.combine(PathOperation.difference, outer, inner), Paint()..color = color);
  }

  @override
  bool shouldRepaint(_SheetEdge old) => old.color != color;
}

/// A complete mockup sheet: handle, title, [children] 12 dp apart on the 16 dp gutter, and
/// [actions] 10 dp apart at the end. It scrolls when it is taller than the screen and moves
/// up with the keyboard. List cards inside it are `DsRowGroup(nested: true)`.
///
/// `showDsSheet(context, builder: (_) => DsSheet(title: 'Add', children: [...]))`
class DsSheet extends StatelessWidget {
  const DsSheet({
    super.key,
    this.title,
    this.subtitle,
    this.titleTrailing,
    this.children = const <Widget>[],
    this.actions = const <Widget>[],
    this.gap = AppSpace.md,
    this.actionsGap = AppSpace.s10,
    this.bodyKey,
  });

  final String? title;
  final String? subtitle;
  final Widget? titleTrailing;
  final List<Widget> children;
  final List<Widget> actions;
  final double gap;
  final double actionsGap;

  /// Key of the scroll view.
  final Key? bodyKey;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
      child: DsSheetScaffold(
        title: title,
        subtitle: subtitle,
        titleTrailing: titleTrailing,
        child: SingleChildScrollView(
          key: bodyKey,
          padding: EdgeInsets.fromLTRB(AppSpace.lg, 0, AppSpace.lg, DsSheetScaffold.bottomPadding(context)),
          child: DsRowScope(
            inset: DsRowScope.insetFor(context),
            gapped: true,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                ...dsSpaced(children, gap),
                if (children.isNotEmpty && actions.isNotEmpty) SizedBox(height: gap),
                ...dsSpaced(actions, actionsGap),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// An exact gap that replaces the automatic one between two children of a [DsScreen],
/// [DsSheet] or [dsSpaced] list (the mockups' `margin-top`: gap 12 + margin 8 = `DsGap(20)`).
class DsGap extends StatelessWidget {
  const DsGap(this.size, {super.key});

  final double size;

  @override
  Widget build(BuildContext context) => SizedBox(height: size);
}

/// [items] with [gap] between them; a [DsGap] in the list replaces the gap at that place.
List<Widget> dsSpaced(List<Widget> items, double gap) {
  final List<Widget> out = <Widget>[];
  for (int i = 0; i < items.length; i++) {
    if (i > 0 && items[i] is! DsGap && items[i - 1] is! DsGap) out.add(SizedBox(height: gap));
    out.add(items[i]);
  }
  return out;
}
