import 'package:flutter/material.dart';

import '../../theme/app_theme.dart';
import '../onboarding_step_indicator.dart';
import 'body.dart';
import 'list_row.dart';
import 'pill_button.dart';
import 'sheet_scaffold.dart';

/// Where the header of a page starts, from the top of the screen: 52 dp as in the mockups, or
/// 8 dp under a taller status bar (Dynamic Island). Short windows (landscape, split screen)
/// only keep clear of the system bars.
double dsPageTop(BuildContext context) {
  final double safe = MediaQuery.paddingOf(context).top;
  if (MediaQuery.sizeOf(context).height < 560) return safe + AppSpace.md;
  final double under = safe + AppSpace.sm;
  return under > AppSpace.pageTop ? under : AppSpace.pageTop;
}

/// Free space under the last thing of a page: 28 dp, or 8 dp over a taller home indicator.
double dsPageBottom(BuildContext context, [double min = AppSpace.pageBottom]) {
  final double safe = MediaQuery.paddingOf(context).bottom;
  if (safe <= 0) return min;
  final double over = safe + AppSpace.sm;
  return over > min ? over : min;
}

/// The page header of every mockup: the square back button, then the title (24 / 700), then
/// optional square buttons at the end. A root tab ([root]) has no back button and a 28 / 700
/// title. [DsScreen] builds it for you; use it directly only in a hand-built page.
class DsPageHeader extends StatelessWidget {
  const DsPageHeader({
    super.key,
    required this.title,
    this.root = false,
    this.showBack,
    this.onBack,
    this.trailing = const <Widget>[],
    this.backSize = 44,
    this.subtitle,
    this.leading,
    this.titleStyle,
    this.titleWidget,
    this.close,
  });

  final String title;
  final bool root;

  /// Null shows it whenever there is a page to go back to.
  final bool? showBack;

  /// Instead of popping the route.
  final VoidCallback? onBack;

  /// Usually [DsIconButton]s (44 dp), 8 dp apart.
  final List<Widget> trailing;

  /// 44, or 46 where the mockup's button measures 46 (`width:44px` without `box-sizing`).
  final double backSize;

  /// Small muted line under the title ("Family · Admin").
  final String? subtitle;

  /// Between the back button and the title, e.g. an avatar.
  final Widget? leading;
  final TextStyle? titleStyle;

  /// Drawn instead of the title text; [title] still names the page for screen readers.
  final Widget? titleWidget;

  /// A cross instead of the arrow. Null: only on full-screen dialogs.
  final bool? close;

  @override
  Widget build(BuildContext context) {
    final DsColors c = DsColors.of(context);
    final ModalRoute<Object?>? route = ModalRoute.of(context);
    final bool back = showBack ?? (!root && (onBack != null || (route?.impliesAppBarDismissal ?? false)));
    final bool cross = close ?? (route is PageRoute<Object?> && route.fullscreenDialog);
    final MaterialLocalizations l = MaterialLocalizations.of(context);
    return ConstrainedBox(
      constraints: BoxConstraints(minHeight: back ? backSize : 44),
      child: Row(
        children: <Widget>[
          if (back) ...<Widget>[
            DsIconButton(
              icon: cross ? OrbIcons.close : OrbIcons.back,
              tooltip: cross ? l.closeButtonTooltip : l.backButtonTooltip,
              size: backSize,
              onPressed: onBack ?? () => Navigator.maybePop(context),
            ),
            const SizedBox(width: AppSpace.md),
          ],
          if (leading != null) ...<Widget>[leading!, const SizedBox(width: AppSpace.md)],
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                Semantics(
                  header: true,
                  namesRoute: route?.isCurrent ?? false,
                  label: titleWidget == null ? null : title,
                  excludeSemantics: titleWidget != null,
                  child: titleWidget ??
                      Text(
                        title,
                        style: (titleStyle ?? (root ? AppType.rootTitle : AppType.pageTitle)).copyWith(color: c.text),
                      ),
                ),
                if (subtitle != null) ...<Widget>[
                  const SizedBox(height: AppSpace.xxs),
                  Text(subtitle!, style: AppType.secondary.copyWith(color: c.muted)),
                ],
              ],
            ),
          ),
          for (int i = 0; i < trailing.length; i++) ...<Widget>[
            SizedBox(width: i == 0 ? AppSpace.md : AppSpace.sm),
            trailing[i],
          ],
        ],
      ),
    );
  }
}

/// A whole mockup page: header 52 dp from the top, [children] on the 16 dp gutter with [gap]
/// between them, and [actions] pinned at the bottom (they scroll with the page at large text,
/// and stay above the keyboard).
///
/// ```dart
/// DsScreen(
///   title: 'Permissions',
///   step: 2, totalSteps: 6,
///   children: [DsNotice(...), DsSectionHeader('Members'), DsRowGroup(children: [...])],
///   actions: [DsButton(label: 'Continue', onPressed: next)],
/// )
/// ```
/// Use [body] instead of [children] when the page needs its own scroll view or a map; the
/// body is not given a gutter. Widen or narrow single gaps with a [DsGap] child. For a root
/// tab set [root] (28 dp title, no back button).
class DsScreen extends StatelessWidget {
  const DsScreen({
    super.key,
    required this.title,
    this.children = const <Widget>[],
    this.body,
    this.actions = const <Widget>[],
    this.actionsGap = AppSpace.s10,
    this.step,
    this.totalSteps,
    this.root = false,
    this.showBack,
    this.onBack,
    this.close,
    this.trailing = const <Widget>[],
    this.backSize = 44,
    this.subtitle,
    this.header,
    this.gap = AppSpace.md,
    this.topGap = AppSpace.md,
    this.gutter = AppSpace.gutter,
    this.bottomPadding = AppSpace.pageBottom,
    this.maxWidth = kContentMaxWidth,
    this.listKey,
    this.controller,
    this.physics,
    this.onRefresh,
    this.pinActions,
    this.bottomBar,
    this.floating,
    this.backgroundColor,
    this.scaffoldKey,
    this.resizeToAvoidBottomInset,
  });

  final String title;
  final List<Widget> children;
  final Widget? body;

  /// Pinned under the content, primary first.
  final List<Widget> actions;
  final double actionsGap;

  /// Onboarding step number; null outside onboarding.
  final int? step;
  final int? totalSteps;
  final bool root;
  final bool? showBack;
  final VoidCallback? onBack;
  final bool? close;

  /// Header buttons.
  final List<Widget> trailing;
  final double backSize;
  final String? subtitle;

  /// Replaces the whole [DsPageHeader].
  final Widget? header;
  final double gap;

  /// Between the header (or steps) and the first child.
  final double topGap;
  final double gutter;
  final double bottomPadding;
  final double maxWidth;
  final Key? listKey;
  final ScrollController? controller;
  final ScrollPhysics? physics;

  /// Pull to refresh.
  final Future<void> Function()? onRefresh;

  /// Null pins the actions unless the text is very large; false keeps them at the end of the
  /// scrolling content.
  final bool? pinActions;
  final Widget? bottomBar;
  final Widget? floating;
  final Color? backgroundColor;
  final Key? scaffoldKey;
  final bool? resizeToAvoidBottomInset;

  @override
  Widget build(BuildContext context) {
    final bool large = MediaQuery.textScalerOf(context).scale(16) > 16 * 1.4;
    final bool short = MediaQuery.sizeOf(context).height < 420;
    final bool pinned = actions.isNotEmpty && !large && !short && (pinActions ?? true);
    final Widget actionColumn = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: dsSpaced(actions, actionsGap),
    );
    return Scaffold(
      key: scaffoldKey,
      backgroundColor: backgroundColor,
      resizeToAvoidBottomInset: resizeToAvoidBottomInset,
      floatingActionButton: floating,
      bottomNavigationBar: bottomBar,
      body: Builder(builder: (BuildContext context) {
        final double bottom = dsPageBottom(context, bottomPadding);
        Widget? content = body;
        if (content == null) {
          content = ListView(
            key: listKey,
            controller: controller,
            physics: physics ?? (onRefresh == null ? null : const AlwaysScrollableScrollPhysics()),
            padding: EdgeInsets.fromLTRB(gutter, topGap, gutter, pinned ? gap : bottom),
            children: <Widget>[
              ...dsSpaced(children, gap),
              if (actions.isNotEmpty && !pinned) ...<Widget>[
                SizedBox(height: gap > AppSpace.md ? gap : AppSpace.md),
                actionColumn,
              ],
            ],
          );
          if (onRefresh != null) content = RefreshIndicator(onRefresh: onRefresh!, child: content);
        }
        return SafeArea(
          top: false,
          bottom: false,
          child: Center(
            child: ConstrainedBox(
              constraints: BoxConstraints(maxWidth: maxWidth),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: <Widget>[
                  Padding(
                    padding: EdgeInsets.fromLTRB(gutter, dsPageTop(context), gutter, 0),
                    child: header ??
                        DsPageHeader(
                          title: title,
                          root: root,
                          showBack: showBack,
                          onBack: onBack,
                          close: close,
                          trailing: trailing,
                          backSize: backSize,
                          subtitle: subtitle,
                        ),
                  ),
                  if (step != null)
                    Padding(
                      padding: EdgeInsets.fromLTRB(gutter, AppSpace.md, gutter, 0),
                      child: OnboardingStepIndicator(currentStep: step!, totalSteps: totalSteps, inset: 0),
                    ),
                  Expanded(
                    child: MediaQuery.removePadding(
                      context: context,
                      removeTop: true,
                      child: DsRowScope(
                        inset: DsRowScope.insetFor(context),
                        gapped: body == null,
                        child: content,
                      ),
                    ),
                  ),
                  if (pinned)
                    Padding(
                      padding: EdgeInsets.fromLTRB(gutter, AppSpace.sm, gutter, bottom),
                      child: actionColumn,
                    ),
                ],
              ),
            ),
          ),
        );
      }),
    );
  }
}
