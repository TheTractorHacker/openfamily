import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show ScrollCacheExtent;

import '../../theme/app_theme.dart';
import 'text.dart';
import '../onboarding_step_indicator.dart';
import 'body.dart';
import 'list_row.dart';
import 'page.dart' show DsMessage;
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
/// between them, and [actions] pinned at the bottom, above the keyboard. They scroll with the
/// page at large text and when the window, less the keyboard, is short (see [pinsActions]).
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
class DsScreen extends StatefulWidget {
  const DsScreen({
    super.key,
    required this.title,
    this.children = const <Widget>[],
    this.body,
    this.actions = const <Widget>[],
    this.notice,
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

  /// What came of pressing one of the [actions], usually an error. It stands right above them
  /// and is brought into view when it appears, so it is never missed under the fold.
  final Widget? notice;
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

  /// Whether a page has the room to keep its actions in view: no very large text, and enough
  /// height left over the keyboard to still see the field being typed in and a [notice].
  static bool pinsActions(BuildContext context, {bool notice = false}) {
    final double keyboard = MediaQuery.viewInsetsOf(context).bottom;
    final double room = MediaQuery.sizeOf(context).height - keyboard;
    return !largeText(context, 1.4) && room >= (keyboard > 0 || notice ? _kKeyboardRoom : 420);
  }

  static const double _kKeyboardRoom = 480;

  @override
  State<DsScreen> createState() => _DsScreenState();
}

class _DsScreenState extends State<DsScreen> {
  /// Keeps the notice one widget while it moves between the pinned area and the list.
  final GlobalKey _notice = GlobalKey();

  static String? _words(Widget? notice) => notice is DsMessage ? notice.text : null;

  @override
  void didUpdateWidget(DsScreen old) {
    super.didUpdateWidget(old);
    // Only when it appears or says something else: later the page belongs to whoever is typing or
    // scrolling.
    if (widget.notice != null && (old.notice == null || _words(old.notice) != _words(widget.notice))) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        final BuildContext? c = _notice.currentContext;
        if (c == null || !c.mounted) return;
        Scrollable.ensureVisible(c, alignmentPolicy: ScrollPositionAlignmentPolicy.keepVisibleAtEnd);
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final DsScreen(
      :String title,
      :List<Widget> children,
      :Widget? body,
      :List<Widget> actions,
      :Widget? notice,
      :double actionsGap,
      :int? step,
      :int? totalSteps,
      :bool root,
      :bool? showBack,
      :VoidCallback? onBack,
      :bool? close,
      :List<Widget> trailing,
      :double backSize,
      :String? subtitle,
      :Widget? header,
      :double gap,
      :double topGap,
      :double gutter,
      :double bottomPadding,
      :double maxWidth,
      :Key? listKey,
      :ScrollController? controller,
      :ScrollPhysics? physics,
      :Future<void> Function()? onRefresh,
      :bool? pinActions,
      :Widget? bottomBar,
      :Widget? floating,
      :Color? backgroundColor,
      :Key? scaffoldKey,
      :bool? resizeToAvoidBottomInset,
    ) = widget;
    final bool pinned =
        actions.isNotEmpty && (pinActions ?? true) && DsScreen.pinsActions(context, notice: notice != null);
    // Read here: the Scaffold takes the keyboard out of its body's MediaQuery.
    final double keyboard = MediaQuery.viewInsetsOf(context).bottom;
    final bool squeezed = keyboard > 0 && MediaQuery.sizeOf(context).height - keyboard < DsScreen._kKeyboardRoom;
    final Widget actionColumn = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: <Widget>[
        if (notice != null) ...<Widget>[
          KeyedSubtree(key: _notice, child: notice),
          const SizedBox(height: AppSpace.md),
        ],
        ...dsSpaced(actions, actionsGap),
      ],
    );
    final bool tail = !pinned && (actions.isNotEmpty || notice != null);
    return Scaffold(
      key: scaffoldKey,
      backgroundColor: backgroundColor,
      resizeToAvoidBottomInset: resizeToAvoidBottomInset,
      floatingActionButton: floating,
      bottomNavigationBar: bottomBar,
      body: Builder(builder: (BuildContext context) {
        final double bottom = dsPageBottom(context, bottomPadding);
        Widget? content = body;
        if (content != null && tail) {
          // The body gives way: as high as it needs, with the actions after it.
          content = SingleChildScrollView(
            padding: EdgeInsets.only(bottom: bottom),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: <Widget>[
                content,
                Padding(padding: EdgeInsets.fromLTRB(gutter, AppSpace.md, gutter, 0), child: actionColumn),
              ],
            ),
          );
        } else if (content == null) {
          content = ListView(
            key: listKey,
            controller: controller,
            physics: physics ?? (onRefresh == null ? null : const AlwaysScrollableScrollPhysics()),
            padding: EdgeInsets.fromLTRB(gutter, topGap, gutter, pinned ? gap : bottom),
            // A notice at the end must be built to be scrolled to and read out.
            scrollCacheExtent: tail && notice != null ? const ScrollCacheExtent.pixels(100000) : null,
            children: <Widget>[
              ...dsSpaced(children, gap),
              if (tail) ...<Widget>[
                SizedBox(height: gap > AppSpace.md ? gap : AppSpace.md),
                actionColumn,
              ],
            ],
          );
          if (onRefresh != null) content = RefreshIndicator(onRefresh: onRefresh, child: content);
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
                    padding: EdgeInsets.fromLTRB(
                      gutter,
                      // The typing needs the room more than the top of the page does.
                      squeezed ? MediaQuery.paddingOf(context).top + AppSpace.md : dsPageTop(context),
                      gutter,
                      0,
                    ),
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
                      child: OnboardingStepIndicator(currentStep: step, totalSteps: totalSteps, inset: 0),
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
