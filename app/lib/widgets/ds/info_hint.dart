import 'package:flutter/material.dart';

import '../../theme/app_theme.dart';
import 'pill_button.dart';
import 'sheet_scaffold.dart';

/// Opens a bottom sheet with the longer explanation of a setting.
Future<void> showInfoSheet(BuildContext context, {required String title, required String body}) {
  return showDsSheet<void>(
    context,
    builder: (BuildContext ctx) => DsSheetScaffold(
      title: title,
      child: SingleChildScrollView(
        key: const Key('info-sheet-body'),
        padding: EdgeInsets.fromLTRB(AppSpace.lg, 0, AppSpace.lg, DsSheetScaffold.bottomPadding(ctx)),
        child: Text(body, style: AppType.text.copyWith(color: DsColors.of(ctx).textSecondary)),
      ),
    ),
  );
}

/// The small (i) button of a setting: tap to read more. 48 dp target, labelled for screen readers.
/// Every setting row keeps its own text to one short line and puts the rest here
/// (`DsListRow(info: ...)`, `DsToggleRow(info: ...)`).
class InfoHint extends StatelessWidget {
  const InfoHint({super.key, required this.title, required this.body, this.size = kMinTarget});
  final String title, body;

  /// Width and height of the target; the icon is 19 dp.
  final double size;

  @override
  Widget build(BuildContext context) => DsIconButton(
        key: const Key('info-hint'),
        plain: true,
        size: size,
        iconSize: 19,
        tooltip: 'More about $title',
        icon: OrbIcons.info,
        onPressed: () => showInfoSheet(context, title: title, body: body),
      );
}
