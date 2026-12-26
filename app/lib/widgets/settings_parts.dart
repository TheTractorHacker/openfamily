import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';

import '../theme/app_theme.dart';
import 'ds/ds.dart';

// Building blocks of the Settings family of pages (Settings, Security, Notifications, Diagnostics, Watch...)
// that the mockups repeat and the design system does not have.

/// True when the text is so large that things drawn side by side go under each other.
bool settingsLargeText(BuildContext context) => MediaQuery.textScalerOf(context).scale(16) > 16 * 1.3;

double _inset(BuildContext context) => DsRowScope.maybeOf(context)?.inset ?? AppSpace.lg;

/// A setting of two or three choices inside a [DsRowGroup]: its name over a segmented control. At large
/// text the choices become full-width rows, the chosen one with a check mark.
class SettingsChoiceBlock<T> extends StatelessWidget {
  const SettingsChoiceBlock({
    super.key,
    required this.title,
    required this.options,
    required this.selected,
    required this.onChanged,
  });

  final String title;
  final Map<T, String> options;
  final T selected;
  final ValueChanged<T> onChanged;

  @override
  Widget build(BuildContext context) {
    final DsColors c = DsColors.of(context);
    final double side = _inset(context);
    final Widget name = Semantics(header: true, child: Text(title, style: AppType.body.copyWith(color: c.text)));
    if (settingsLargeText(context)) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          Padding(padding: EdgeInsets.fromLTRB(side, AppSpace.s10, side, 0), child: name),
          for (final MapEntry<T, String> o in options.entries)
            DsListRow(
              title: o.value,
              plainTitle: true,
              checked: o.key == selected,
              trailing: o.key == selected ? Icon(OrbIcons.check, size: 20, color: c.accentInk) : null,
              onTap: () => onChanged(o.key),
            ),
        ],
      );
    }
    return Padding(
      padding: EdgeInsets.fromLTRB(side, AppSpace.s10, side, AppSpace.md),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          name,
          const SizedBox(height: AppSpace.sm),
          DsSegmented<T>(height: 44, options: options, selected: selected, onChanged: onChanged),
        ],
      ),
    );
  }
}

/// A row that ends in a small "1 minute v" button opening a picker. [info] puts the (i) before the button.
/// At large text the button goes under the words.
class SettingsSelectRow extends StatelessWidget {
  const SettingsSelectRow({
    super.key,
    required this.title,
    required this.value,
    required this.onTap,
    this.subtitle,
    this.info,
    this.semanticLabel,
    this.minHeight = 56,
  });

  final String title;
  final String? subtitle;
  final String value;

  /// Null disables the button.
  final VoidCallback? onTap;
  final String? info;

  /// What is chosen, read before the value; [subtitle] when null.
  final String? semanticLabel;
  final double minHeight;

  @override
  Widget build(BuildContext context) {
    final DsColors c = DsColors.of(context);
    final Widget words = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: <Widget>[
        Text(title, style: AppType.body.copyWith(color: c.text)),
        if (subtitle != null) Text(subtitle!, style: AppType.helper.copyWith(color: c.muted)),
      ],
    );
    final Widget button = DsPillButton.small(
      label: value,
      semanticLabel: '${semanticLabel ?? subtitle ?? title}, $value',
      padding: 13,
      onPressed: onTap,
      trailing: const Icon(OrbIcons.chevronDown, size: 16),
    );
    final Widget? hint = info == null ? null : InfoHint(title: title, body: info!);
    final bool large = settingsLargeText(context);
    return ConstrainedBox(
      constraints: BoxConstraints(minHeight: minHeight),
      child: Padding(
        padding: EdgeInsets.symmetric(horizontal: _inset(context), vertical: large ? AppSpace.sm : 0),
        child: large
            ? Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: <Widget>[
                  Row(children: <Widget>[Expanded(child: words), if (hint != null) hint]),
                  const SizedBox(height: AppSpace.sm),
                  button,
                ],
              )
            : Row(
                children: <Widget>[
                  Expanded(child: Padding(padding: const EdgeInsets.symmetric(vertical: AppSpace.sm), child: words)),
                  if (hint != null) ...<Widget>[const SizedBox(width: AppSpace.s10), hint],
                  SizedBox(width: hint == null ? AppSpace.md : AppSpace.s10),
                  button,
                ],
              ),
      ),
    );
  }
}

/// The From and Until buttons of quiet hours, side by side under their switch.
class QuietTimesRow extends StatelessWidget {
  const QuietTimesRow({super.key, required this.from, required this.until, required this.onFrom, required this.onUntil});

  final String from;
  final String until;

  /// Null disables the button.
  final VoidCallback? onFrom;
  final VoidCallback? onUntil;

  @override
  Widget build(BuildContext context) {
    final List<Widget> buttons = <Widget>[
      _TimeButton(label: 'From', time: from, semanticLabel: 'Quiet hours start, $from', onTap: onFrom),
      _TimeButton(label: 'Until', time: until, semanticLabel: 'Quiet hours end, $until', onTap: onUntil),
    ];
    return Padding(
      padding: EdgeInsets.fromLTRB(_inset(context), AppSpace.sm, _inset(context), AppSpace.md),
      child: settingsLargeText(context)
          ? Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: <Widget>[buttons[0], const SizedBox(height: AppSpace.sm), buttons[1]],
            )
          : Row(
              children: <Widget>[
                Expanded(child: buttons[0]),
                const SizedBox(width: AppSpace.sm),
                Expanded(child: buttons[1]),
              ],
            ),
    );
  }
}

class _TimeButton extends StatelessWidget {
  const _TimeButton({required this.label, required this.time, required this.semanticLabel, required this.onTap});

  final String label;
  final String time;
  final String semanticLabel;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final DsColors c = DsColors.of(context);
    final BorderRadius r = BorderRadius.circular(AppRadius.md);
    return DsTapTarget(
      child: Semantics(
        button: true,
        enabled: onTap != null,
        label: semanticLabel,
        excludeSemantics: true,
        onTap: onTap,
        child: Material(
          color: DsSurface.controlFill(context),
          shape: RoundedRectangleBorder(borderRadius: r, side: BorderSide(color: c.borderStrong)),
          child: InkWell(
            borderRadius: r,
            onTap: onTap,
            child: ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 44),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 15, vertical: AppSpace.xs),
                child: Row(
                  children: <Widget>[
                    Expanded(child: Text(label, style: AppType.secondary.copyWith(color: c.muted))),
                    Text(
                      time,
                      style: AppType.body.copyWith(
                        height: AppType.normalLine,
                        fontWeight: FontWeight.w700,
                        color: onTap == null ? c.faint : c.text,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// A row that folds [children] open under itself, inside a [DsRowGroup].
class SettingsExpandRow extends StatefulWidget {
  const SettingsExpandRow({
    super.key,
    required this.title,
    required this.children,
    this.subtitle,
    this.minHeight = 56,
    this.dividers = false,
  });

  final String title;
  final String? subtitle;
  final List<Widget> children;
  final double minHeight;

  /// Hairlines over the children (they are rows).
  final bool dividers;

  @override
  State<SettingsExpandRow> createState() => _SettingsExpandRowState();
}

class _SettingsExpandRowState extends State<SettingsExpandRow> {
  bool _open = false;

  @override
  Widget build(BuildContext context) {
    final DsColors c = DsColors.of(context);
    final double side = _inset(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        Semantics(
          expanded: _open,
          child: DsListRow(
            title: widget.title,
            subtitle: widget.subtitle,
            minHeight: widget.minHeight,
            trailing: Icon(_open ? OrbIcons.chevronUp : OrbIcons.chevronDownW20, size: 18, color: c.faint),
            onTap: () => setState(() => _open = !_open),
          ),
        ),
        if (_open)
          for (final Widget w in widget.children) ...<Widget>[
            if (widget.dividers) Divider(height: 1, indent: side, endIndent: side, color: c.divider),
            w,
          ],
      ],
    );
  }
}

/// The notice of the settings pages: 12 dp between icon and words, 13 / 19 text.
class SettingsNotice extends StatelessWidget {
  const SettingsNotice(this.message, {super.key, this.tone = DsNoticeTone.info, this.icon = OrbIcons.info, this.title});

  final String message;
  final String? title;
  final DsNoticeTone tone;
  final IconData icon;

  @override
  Widget build(BuildContext context) => DsNotice(
        tone: tone,
        icon: icon,
        iconGap: AppSpace.md,
        lineHeight: 19 / 13,
        titleGap: 2,
        title: title,
        // One line of text is still as tall as the icon's own line in the mockup.
        child: ConstrainedBox(constraints: const BoxConstraints(minHeight: 24), child: Text(message)),
      );
}

/// A section label with an (i) at its end. It brings its own space to the cards above and under it
/// (50 dp in all), so the (i) keeps a full touch target: put it between them without a gap.
class SettingsInfoHeader extends StatelessWidget {
  const SettingsInfoHeader(this.title, {super.key, required this.infoTitle, required this.info});

  final String title;
  final String infoTitle;
  final String info;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.only(top: 2),
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 48),
          child: Row(
            children: <Widget>[
              Expanded(
                child: Semantics(
                  header: true,
                  child: Text(title, style: AppType.label.copyWith(color: DsColors.of(context).muted)),
                ),
              ),
              InfoHint(title: infoTitle, body: info, size: 44),
            ],
          ),
        ),
      );
}

/// Field for a 6-digit authenticator code or a recovery code.
class SettingsCodeField extends StatelessWidget {
  const SettingsCodeField({super.key, required this.controller, this.enabled = true, this.onSubmitted});

  final TextEditingController controller;
  final bool enabled;
  final VoidCallback? onSubmitted;

  @override
  Widget build(BuildContext context) => DsTextField(
        controller: controller,
        label: 'Authenticator or recovery code',
        hint: '123456',
        helper: '6-digit code, or a recovery code like ABCDE-FGHJK',
        enabled: enabled,
        autocorrect: false,
        enableSuggestions: false,
        textCapitalization: TextCapitalization.characters,
        autofillHints: const <String>[AutofillHints.oneTimeCode],
        onSubmitted: onSubmitted == null ? null : (_) => onSubmitted!(),
      );
}

/// Running text of the settings pages: 13 / 1.5.
class SettingsText extends StatelessWidget {
  const SettingsText(this.text, {super.key});

  final String text;

  @override
  Widget build(BuildContext context) => ExactLines(
        lineHeight: MediaQuery.textScalerOf(context).scale(13) * 1.5,
        child: Text(text, style: AppType.secondary.copyWith(height: 1.5, color: DsColors.of(context).textSecondary)),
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

/// The calm 14 / 1.5 line under a page title.
class SettingsIntro extends StatelessWidget {
  const SettingsIntro(this.text, {super.key});

  final String text;

  @override
  Widget build(BuildContext context) =>
      Text(text, style: AppType.text.copyWith(color: DsColors.of(context).textSecondary));
}

/// "https://home.example.com" as people read it: "home.example.com" (the port stays when there is one).
String settingsHost(String baseUrl) => baseUrl.replaceFirst(RegExp(r'^https?://'), '').replaceFirst(RegExp(r'/+$'), '');
