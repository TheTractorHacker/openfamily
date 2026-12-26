import 'package:flutter/material.dart';

import '../../theme/app_theme.dart';
import 'notice.dart';
import 'pill_button.dart';

/// The big rounded or round tile at the top of an empty, success or permission page.
class DsHeroIcon extends StatelessWidget {
  const DsHeroIcon(this.icon, {super.key, this.size = 88, this.iconSize, this.color, this.fill, this.round = true});

  final IconData icon;

  /// 88 (round, empty states), 96 (radius 24, permission pages), 72 (radius 20).
  final double size;
  final double? iconSize;
  final Color? color;
  final Color? fill;
  final bool round;

  @override
  Widget build(BuildContext context) {
    final DsColors c = DsColors.of(context);
    return ExcludeSemantics(
      child: Container(
        width: size,
        height: size,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: fill ?? c.card,
          shape: round ? BoxShape.circle : BoxShape.rectangle,
          borderRadius: round ? null : BorderRadius.circular(size >= 88 ? AppRadius.xl : AppRadius.card),
          border: Border.all(color: c.border),
        ),
        child: Icon(icon, size: iconSize ?? size * 0.45, color: color ?? c.accentInk),
      ),
    );
  }
}

class _StateBody extends StatelessWidget {
  const _StateBody({
    required this.icon,
    required this.title,
    required this.message,
    this.iconColor,
    this.titleKey,
    this.actionLabel,
    this.onAction,
    this.secondLabel,
    this.secondIcon,
    this.onSecond,
  });

  final Key? titleKey;

  /// A quieter button under the first one.
  final String? secondLabel;
  final IconData? secondIcon;
  final VoidCallback? onSecond;
  final IconData icon;
  final Color? iconColor;
  final String title;
  final String? message;
  final String? actionLabel;
  final VoidCallback? onAction;

  @override
  Widget build(BuildContext context) {
    final DsColors c = DsColors.of(context);
    return Semantics(
      container: true,
      child: Center(
        // Scrolls only when the space is shorter than the words.
        child: SingleChildScrollView(
          primary: false,
          padding: const EdgeInsets.all(AppSpace.xxl),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              DsHeroIcon(icon, size: 72, iconSize: 32, color: iconColor ?? c.muted),
              const SizedBox(height: AppSpace.lg),
              Semantics(
                header: true,
                child: Text(
                  title,
                  key: titleKey,
                  textAlign: TextAlign.center,
                  style: AppType.title.copyWith(color: c.text),
                ),
              ),
              if (message != null) ...<Widget>[
                const SizedBox(height: AppSpace.sm),
                Text(message!, textAlign: TextAlign.center, style: AppType.text.copyWith(color: c.textSecondary)),
              ],
              if (actionLabel != null && onAction != null) ...<Widget>[
                const SizedBox(height: AppSpace.xl),
                DsPillButton(label: actionLabel!, onPressed: onAction),
              ],
              if (secondLabel != null && onSecond != null) ...<Widget>[
                const SizedBox(height: AppSpace.s10),
                DsPillButton.secondary(label: secondLabel!, icon: secondIcon, onPressed: onSecond),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

/// "Nothing here yet", centred.
class DsEmptyState extends StatelessWidget {
  const DsEmptyState({
    super.key,
    required this.title,
    this.message,
    this.icon = OrbIcons.mail,
    this.titleKey,
    this.actionLabel,
    this.onAction,
  });

  final Key? titleKey;

  final String title;
  final String? message;
  final IconData icon;
  final String? actionLabel;
  final VoidCallback? onAction;

  @override
  Widget build(BuildContext context) => _StateBody(
    icon: icon,
    title: title,
    titleKey: titleKey,
    message: message,
    actionLabel: actionLabel,
    onAction: onAction,
  );
}

class DsErrorState extends StatelessWidget {
  const DsErrorState({
    super.key,
    required this.message,
    this.title = 'Something went wrong',
    this.icon = OrbIcons.errorCircle,
    this.titleKey,
    this.onRetry,
    this.secondLabel,
    this.secondIcon,
    this.onSecond,
  });

  final Key? titleKey;

  /// Another way out, under "Try again" (for example "Encryption keys").
  final String? secondLabel;
  final IconData? secondIcon;
  final VoidCallback? onSecond;

  final IconData icon;
  final String title;
  final String message;
  final VoidCallback? onRetry;

  @override
  Widget build(BuildContext context) => _StateBody(
    icon: icon,
    iconColor: DsColors.of(context).warningAccent,
    title: title,
    titleKey: titleKey,
    message: message,
    actionLabel: onRetry == null ? null : 'Try again',
    onAction: onRetry,
    secondLabel: secondLabel,
    secondIcon: secondIcon,
    onSecond: onSecond,
  );
}

/// Amber strip shown when the device cannot reach the server.
class DsOfflineBanner extends StatelessWidget {
  const DsOfflineBanner({
    super.key,
    this.message = 'You are offline',
    this.onRetry,
  });

  final String message;
  final VoidCallback? onRetry;

  @override
  Widget build(BuildContext context) => DsStrip(
        message: message,
        actionLabel: onRetry == null ? null : 'Retry',
        onAction: onRetry,
      );
}
