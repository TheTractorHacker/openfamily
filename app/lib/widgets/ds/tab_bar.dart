import 'package:flutter/material.dart';

import '../../theme/app_theme.dart';

/// One tab of a [DsTabBar].
class DsTab {
  const DsTab({required this.icon, required this.label, this.badge});

  final IconData icon;
  final String label;

  /// Unread count on the icon; hidden at 0. Listened to, so only the badge rebuilds.
  final ValueNotifier<int>? badge;

  /// The icon with its count, for the bar and for a navigation rail.
  Widget iconWidget(BuildContext context, {Color? color}) {
    final Widget glyph = Icon(icon, size: 22, color: color);
    final ValueNotifier<int>? n = badge;
    if (n == null) return glyph;
    return ValueListenableBuilder<int>(
      valueListenable: n,
      builder: (BuildContext context, int v, Widget? child) => Badge(
        isLabelVisible: v > 0,
        label: Text(v > 99 ? '99+' : '$v'),
        child: child,
      ),
      child: glyph,
    );
  }
}

/// The bottom bar of the four root tabs (Map, Driving, Safety, Circle): 72 dp over the home
/// indicator, 22 dp icons, 11 dp labels, the current one in the accent and bold.
class DsTabBar extends StatelessWidget {
  const DsTabBar({super.key, required this.tabs, required this.selectedIndex, required this.onSelected});

  final List<DsTab> tabs;
  final int selectedIndex;
  final ValueChanged<int> onSelected;

  @override
  Widget build(BuildContext context) {
    final DsColors c = DsColors.of(context);
    final MaterialLocalizations l = MaterialLocalizations.of(context);
    return Material(
      color: c.nav,
      shape: Border(top: BorderSide(color: c.border)),
      child: SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.only(top: 1), // the outline
          // Like Material's own bar: labels grow, but not so far that four of them collide.
          child: MediaQuery.withClampedTextScaling(
            maxScaleFactor: 1.4,
            child: Row(
              children: <Widget>[
                for (int i = 0; i < tabs.length; i++)
                  Expanded(
                    child: Semantics(
                      container: true,
                      button: true,
                      selected: i == selectedIndex,
                      hint: l.tabLabel(tabIndex: i + 1, tabCount: tabs.length),
                      onTap: () => onSelected(i),
                      child: InkResponse(
                        excludeFromSemantics: true,
                        onTap: () => onSelected(i),
                        highlightShape: BoxShape.rectangle,
                        containedInkWell: true,
                        child: ConstrainedBox(
                          constraints: const BoxConstraints(minHeight: 72),
                          child: Padding(
                            // Chrome rounds the 11 dp line the other way: one pixel up.
                            padding: const EdgeInsets.only(bottom: 2),
                            child: Column(
                              mainAxisAlignment: MainAxisAlignment.center,
                              mainAxisSize: MainAxisSize.min,
                              children: <Widget>[
                                tabs[i].iconWidget(context, color: i == selectedIndex ? c.accentInk : c.muted),
                                const SizedBox(height: AppSpace.xs),
                                Text(
                                  tabs[i].label,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: AppType.caption.copyWith(
                                    height: AppType.normalLine,
                                    fontWeight: i == selectedIndex ? FontWeight.w600 : FontWeight.w400,
                                    color: i == selectedIndex ? c.accentInk : c.muted,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
