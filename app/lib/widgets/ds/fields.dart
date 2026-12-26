import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../theme/app_theme.dart';
import 'list_row.dart';
import 'pill_button.dart';
import 'sheet_scaffold.dart';
import 'surface.dart';

/// 13 / 600 label over a field or a control, 6 dp above it.
class DsFieldLabel extends StatelessWidget {
  const DsFieldLabel(this.text, {super.key, this.trailing});

  final String text;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    final Widget label = Text(text, style: AppType.label.copyWith(color: DsColors.of(context).text));
    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: trailing == null ? label : Row(children: <Widget>[Expanded(child: label), trailing!]),
    );
  }
}

/// The mockup text field: label above (13 / 600), a 52 dp box (radius 12) and 12 dp muted help
/// under it. Works with or without a [Form] ([validator]).
///
/// * [obscure] starts hidden and adds the eye button ("Show password").
/// * [suffix] is a 44 dp control at the right end of the box ([DsIconButton] with `plain`).
/// * Screen readers get [label] as the name of the field itself.
///
/// In tests: `find.widgetWithText(DsTextField, 'Email')`, or pass [fieldKey] to key the
/// inner [TextFormField].
class DsTextField extends StatefulWidget {
  const DsTextField({
    super.key,
    this.label,
    this.semanticLabel,
    this.controller,
    this.initialValue,
    this.focusNode,
    this.hint,
    this.helper,
    this.errorText,
    this.icon,
    this.iconSize = 18,
    this.suffix,
    this.labelTrailing,
    this.obscure = false,
    this.enabled = true,
    this.readOnly = false,
    this.autofocus = false,
    this.autocorrect = true,
    this.enableSuggestions = true,
    this.keyboardType,
    this.textInputAction,
    this.textCapitalization = TextCapitalization.none,
    this.autofillHints,
    this.inputFormatters,
    this.maxLength,
    this.showCounter = false,
    this.minLines,
    this.maxLines = 1,
    this.validator,
    this.autovalidateMode,
    this.onChanged,
    this.onSubmitted,
    this.onEditingComplete,
    this.onTap,
    this.style,
    this.textAlign = TextAlign.start,
    this.fieldKey,
    this.vertical = AppSpace.lg,
    this.inset = 2,
  });

  final String? label;

  /// Name for screen readers when there is no visible [label].
  final String? semanticLabel;
  final TextEditingController? controller;
  final String? initialValue;
  final FocusNode? focusNode;
  final String? hint;
  final String? helper;
  final String? errorText;

  /// Muted icon at the start of the box.
  final IconData? icon;
  final double iconSize;
  final Widget? suffix;
  final Widget? labelTrailing;
  final bool obscure;
  final bool enabled;
  final bool readOnly;
  final bool autofocus;
  final bool autocorrect;
  final bool enableSuggestions;
  final TextInputType? keyboardType;
  final TextInputAction? textInputAction;
  final TextCapitalization textCapitalization;
  final Iterable<String>? autofillHints;
  final List<TextInputFormatter>? inputFormatters;
  final int? maxLength;
  final bool showCounter;
  final int? minLines;
  final int? maxLines;
  final FormFieldValidator<String>? validator;
  final AutovalidateMode? autovalidateMode;
  final ValueChanged<String>? onChanged;
  final ValueChanged<String>? onSubmitted;
  final VoidCallback? onEditingComplete;
  final VoidCallback? onTap;

  /// Merged over 15 / 20 regular text (a code field uses mono, 24 dp, letter spacing).
  final TextStyle? style;
  final TextAlign textAlign;
  final Key? fieldKey;

  /// Space over and under the text; 16 gives the 52 dp box, 14 the 48 dp search box.
  final double vertical;

  /// Between the 14 dp side padding and the words. A browser puts 2 dp inside a real input; 0 is for
  /// the pages whose mockup draws the field as a plain box.
  final double inset;

  @override
  State<DsTextField> createState() => _DsTextFieldState();
}

class _DsTextFieldState extends State<DsTextField> {
  /// With the 4 dp Material adds, 15 from the edge of the box: the mockups' 14 and the outline.
  double get _side => 11 + widget.inset;

  late bool _hidden;

  @override
  void initState() {
    super.initState();
    _hidden = widget.obscure;
  }

  /// A list that gains or loses a child can hand this state to another field: a password that
  /// lands here must start hidden, whatever the field before it showed.
  @override
  void didUpdateWidget(DsTextField old) {
    super.didUpdateWidget(old);
    if (old.obscure != widget.obscure || old.controller != widget.controller) _hidden = widget.obscure;
  }

  /// Help and errors start at the edge of the box, 6 dp under it; Material would indent them
  /// like the text inside.
  static Widget _under(String text, Color color, double side) => Transform.translate(
        offset: Offset(-(side + 4), 0),
        child: Padding(
          padding: const EdgeInsets.only(top: 2),
          child: Text(text, style: AppType.helper.copyWith(height: AppType.normalLine, color: color)),
        ),
      );

  static Widget _error(BuildContext context, String text, double side) => Semantics(
        container: true,
        liveRegion: true,
        child: _under(text, DsColors.of(context).dangerLink, side),
      );

  @override
  Widget build(BuildContext context) {
    final DsColors c = DsColors.of(context);
    final TextStyle style = AppType.body
        .copyWith(
          fontWeight: FontWeight.w400,
          color: widget.enabled ? c.text : c.muted,
          // Sets the words a pixel lower, where a browser puts them in an input.
          leadingDistribution: TextLeadingDistribution.proportional,
        )
        .merge(widget.style);
    // Half of the letter spacing goes in front of the first letter.
    final double side = math.max(0, _side - (style.letterSpacing ?? 0) / 2);
    final double line = MediaQuery.textScalerOf(context).scale(style.fontSize!) * style.height!;
    final double box = line + widget.vertical * 2;
    final Widget? suffix = widget.suffix ??
        (widget.obscure
            ? DsIconButton(
                plain: true,
                icon: _hidden ? OrbIcons.eye : OrbIcons.eyeOff,
                tooltip: _hidden ? 'Show password' : 'Hide password',
                onPressed: () => setState(() => _hidden = !_hidden),
              )
            : null);
    final Widget field = TextFormField(
      key: widget.fieldKey,
      controller: widget.controller,
      initialValue: widget.initialValue,
      focusNode: widget.focusNode,
      enabled: widget.enabled,
      readOnly: widget.readOnly,
      autofocus: widget.autofocus,
      autocorrect: widget.autocorrect && !widget.obscure,
      enableSuggestions: widget.enableSuggestions && !widget.obscure,
      obscureText: widget.obscure && _hidden,
      keyboardType: widget.keyboardType,
      textInputAction: widget.textInputAction,
      textCapitalization: widget.textCapitalization,
      autofillHints: widget.autofillHints,
      inputFormatters: widget.inputFormatters,
      maxLength: widget.maxLength,
      minLines: widget.minLines,
      maxLines: widget.obscure ? 1 : widget.maxLines,
      validator: widget.validator,
      errorBuilder: (BuildContext context, String text) => _error(context, text, side),
      autovalidateMode: widget.autovalidateMode,
      onChanged: widget.onChanged,
      onFieldSubmitted: widget.onSubmitted,
      onEditingComplete: widget.onEditingComplete,
      onTap: widget.onTap,
      textAlign: widget.textAlign,
      style: style,
      decoration: InputDecoration(
        hintText: widget.hint,
        hintStyle: style.copyWith(color: c.faint),
        helper: widget.helper == null ? null : _under(widget.helper!, c.muted, side),
        error: widget.errorText == null ? null : _error(context, widget.errorText!, side),
        counterText: widget.showCounter ? null : '',
        contentPadding: EdgeInsets.fromLTRB(
          // Material adds 4 dp of its own at each side.
          widget.icon == null ? side : 0,
          widget.vertical,
          suffix == null ? _side : 48,
          widget.vertical,
        ),
        prefixIcon: widget.icon == null
            ? null
            : Padding(
                padding: const EdgeInsets.only(left: 15, right: 6),
                child: Icon(widget.icon, size: widget.iconSize, color: c.muted),
              ),
        prefixIconConstraints: const BoxConstraints(),
      ),
    );
    final String? name = widget.semanticLabel ?? widget.label;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: <Widget>[
        if (widget.label != null)
          widget.labelTrailing == null
              ? ExcludeSemantics(child: DsFieldLabel(widget.label!))
              : DsFieldLabel(widget.label!, trailing: widget.labelTrailing),
        Stack(
          children: <Widget>[
            if (name == null) field else MergeSemantics(child: Semantics(label: name, child: field)),
            if (suffix != null)
              Positioned(
                right: AppSpace.xs,
                top: 0,
                height: box,
                child: Center(child: suffix),
              ),
          ],
        ),
      ],
    );
  }
}

/// The 48 dp search box: magnifier, hint, and a cross that clears it.
class DsSearchField extends StatefulWidget {
  const DsSearchField({
    super.key,
    required this.hint,
    this.controller,
    this.focusNode,
    this.onChanged,
    this.onSubmitted,
    this.autofocus = false,
    this.fieldKey,
  });

  /// Shown when empty, and the name for screen readers.
  final String hint;
  final TextEditingController? controller;
  final FocusNode? focusNode;
  final ValueChanged<String>? onChanged;
  final ValueChanged<String>? onSubmitted;
  final bool autofocus;
  final Key? fieldKey;

  @override
  State<DsSearchField> createState() => _DsSearchFieldState();
}

class _DsSearchFieldState extends State<DsSearchField> {
  TextEditingController? _own;
  TextEditingController get _c => widget.controller ?? (_own ??= TextEditingController());

  @override
  void dispose() {
    _own?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: _c,
        builder: (BuildContext context, Widget? _) => DsTextField(
          fieldKey: widget.fieldKey,
          controller: _c,
          focusNode: widget.focusNode,
          hint: widget.hint,
          semanticLabel: widget.hint,
          icon: OrbIcons.searchSmall,
          iconSize: 20,
          vertical: AppSpace.s14,
          autofocus: widget.autofocus,
          textInputAction: TextInputAction.search,
          onChanged: widget.onChanged,
          onSubmitted: widget.onSubmitted,
          suffix: _c.text.isEmpty
              ? null
              : DsIconButton(
                  plain: true,
                  icon: OrbIcons.close,
                  iconSize: 18,
                  tooltip: 'Clear',
                  onPressed: () {
                    _c.clear();
                    widget.onChanged?.call('');
                  },
                ),
        ),
      );
}

/// A field that opens something instead of typing (a picker, a date): same 52 dp box, value
/// and a chevron. Pair it with [showDsPicker].
class DsSelectField extends StatelessWidget {
  const DsSelectField({
    super.key,
    this.label,
    required this.value,
    required this.onTap,
    this.placeholder = false,
    this.helper,
    this.icon,
    this.trailingIcon = OrbIcons.chevronDown,
    this.semanticLabel,
  });

  final String? label;

  /// The chosen value, or the hint when [placeholder].
  final String value;

  /// Null disables it.
  final VoidCallback? onTap;
  final bool placeholder;
  final String? helper;
  final IconData? icon;
  final IconData trailingIcon;

  /// Name for screen readers when there is no visible [label].
  final String? semanticLabel;

  @override
  Widget build(BuildContext context) {
    final DsColors c = DsColors.of(context);
    final BorderRadius r = BorderRadius.circular(AppRadius.md);
    final String? name = label ?? semanticLabel;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: <Widget>[
        if (label != null) ExcludeSemantics(child: DsFieldLabel(label!)),
        Semantics(
          container: true,
          button: true,
          enabled: onTap != null,
          label: name == null ? value : '$name, $value',
          excludeSemantics: true,
          onTap: onTap,
          child: Material(
            color: c.card,
            shape: RoundedRectangleBorder(borderRadius: r, side: BorderSide(color: c.borderStrong)),
            child: InkWell(
              borderRadius: r,
              onTap: onTap,
              child: ConstrainedBox(
                constraints: const BoxConstraints(minHeight: 52),
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 15, vertical: AppSpace.sm),
                  child: Row(
                    children: <Widget>[
                      if (icon != null) ...<Widget>[
                        Icon(icon, size: 18, color: c.muted),
                        const SizedBox(width: AppSpace.s10),
                      ],
                      Expanded(
                        child: Text(
                          value,
                          style: AppType.body.copyWith(
                            fontWeight: FontWeight.w400,
                            color: onTap == null || placeholder ? c.faint : c.text,
                          ),
                        ),
                      ),
                      const SizedBox(width: AppSpace.s10),
                      Icon(trailingIcon, size: 16, color: c.text),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
        if (helper != null)
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: Text(helper!, style: AppType.helper.copyWith(height: 1.4, color: c.muted)),
          ),
      ],
    );
  }
}

/// The small "Everyone v" button at the end of a row: 44 dp, 13 / 600, chevron.
class DsSelectButton extends StatelessWidget {
  const DsSelectButton({super.key, required this.value, required this.onTap, this.semanticLabel, this.icon});

  final String value;
  final VoidCallback? onTap;

  /// What is being chosen ("Alerts for Sam"); read before the value.
  final String? semanticLabel;
  final IconData? icon;

  @override
  Widget build(BuildContext context) => DsPillButton.small(
        label: value,
        semanticLabel: semanticLabel == null ? value : '$semanticLabel, $value',
        icon: icon,
        onPressed: onTap,
        trailing: const Icon(OrbIcons.chevronDown, size: 14),
      );
}

/// Pick one of a few values from a bottom sheet of radio rows. Resolves to the chosen value,
/// or null when the sheet is closed.
Future<T?> showDsPicker<T>(
  BuildContext context, {
  required String title,
  required Map<T, String> options,
  required T? selected,
  String? subtitle,
  Map<T, String>? descriptions,
}) =>
    showDsSheet<T>(
      context,
      builder: (BuildContext ctx) => DsSheet(
        title: title,
        subtitle: subtitle,
        children: <Widget>[
          DsRowGroup(
            nested: true,
            children: <Widget>[
              for (final MapEntry<T, String> o in options.entries)
                DsRadioRow(
                  title: o.value,
                  subtitle: descriptions?[o.key],
                  selected: o.key == selected,
                  onTap: () => Navigator.of(ctx).pop(o.key),
                ),
            ],
          ),
        ],
      ),
    );

/// The slider of the mockups with its label and value on one line above ("Radius   500 ft").
class DsSliderField extends StatelessWidget {
  const DsSliderField({
    super.key,
    required this.label,
    required this.valueLabel,
    required this.value,
    required this.onChanged,
    this.onChangeEnd,
    this.min = 0,
    this.max = 1,
    this.divisions,
  });

  final String label;
  final String valueLabel;
  final double value;
  final ValueChanged<double>? onChanged;
  final ValueChanged<double>? onChangeEnd;
  final double min;
  final double max;
  final int? divisions;

  @override
  Widget build(BuildContext context) {
    final DsColors c = DsColors.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: <Widget>[
        ExcludeSemantics(
          child: Row(
            children: <Widget>[
              Expanded(child: Text(label, style: AppType.label.copyWith(color: c.text))),
              const SizedBox(width: AppSpace.md),
              Text(valueLabel, style: AppType.label.copyWith(color: c.accentInk)),
            ],
          ),
        ),
        DsTapTarget(
            child: MergeSemantics(
          child: Semantics(
            label: label,
            child: Slider(
              value: value.clamp(min, max),
              min: min,
              max: max,
              divisions: divisions,
              onChanged: onChanged,
              onChangeEnd: onChangeEnd,
              semanticFormatterCallback: (double _) => valueLabel,
            ),
          ),
        )),
      ],
    );
  }
}
