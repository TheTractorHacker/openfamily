import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';

import '../theme/app_theme.dart';
import '../utils/member_status.dart' show formatClock;
import 'ds/ds.dart';

/// The building blocks the safety, inbox, chat and delivery screens share, on top of the
/// design system: running text with bold words, the bigger notice, the section line, plain
/// chips, rows without a card and the pages with a centred message.

/// Splits `**bold**` words out of [text]. The plain text stays one string, so screen readers
/// and `find.text` see the whole sentence.
TextSpan boldSpan(String text, {TextStyle? style, TextStyle bold = const TextStyle(fontWeight: FontWeight.w700)}) {
  final List<String> parts = text.split('**');
  return TextSpan(
    style: style,
    children: <InlineSpan>[
      for (int i = 0; i < parts.length; i++)
        if (parts[i].isNotEmpty) TextSpan(text: parts[i], style: i.isOdd ? bold : null),
    ],
  );
}

/// Running text of a page: 14 / 1.5 in the secondary colour; `**bold**` works.
class BodyText extends StatelessWidget {
  const BodyText(this.text, {super.key, this.muted = false, this.size = 14, this.center = false, this.maxWidth, this.boldColor});

  /// 13 / 1.5, muted: the explanation under a card.
  const BodyText.note(this.text, {super.key})
      : muted = true,
        size = 13,
        center = false,
        maxWidth = null,
        boldColor = null;

  final String text;
  final bool muted;
  final double size;
  final bool center;
  final double? maxWidth;

  /// Of the `**bold**` words; the text's own colour when null.
  final Color? boldColor;

  @override
  Widget build(BuildContext context) {
    final DsColors c = DsColors.of(context);
    final Widget t = Text.rich(
      boldSpan(text, bold: TextStyle(fontWeight: FontWeight.w700, color: boldColor)),
      textAlign: center ? TextAlign.center : null,
      style: AppType.text.copyWith(fontSize: size, color: muted ? c.muted : c.textSecondary),
    );
    return maxWidth == null ? t : ConstrainedBox(constraints: BoxConstraints(maxWidth: maxWidth!), child: t);
  }
}

/// The roomier notice of the safety screens: 22 dp icon, 14 / 1.5 text, 14 x 16 dp padding.
/// [title] is a bold 15 dp first line; [text] may carry `**bold**` words.
class SafetyNotice extends StatelessWidget {
  const SafetyNotice({
    super.key,
    this.title,
    this.text,
    this.paragraphs = const <String>[],
    this.tone = DsNoticeTone.warning,
    this.icon,
    this.live = false,
    this.textKey,
    this.boldSize,
  });

  final String? title;
  final String? text;

  /// Several sentences, 8 dp apart, instead of [text].
  final List<String> paragraphs;
  final DsNoticeTone tone;
  final IconData? icon;
  final bool live;
  final Key? textKey;

  /// Size of the bold words when they are bigger than the text.
  final double? boldSize;

  @override
  Widget build(BuildContext context) {
    final DsColors c = DsColors.of(context);
    final TextStyle bold = TextStyle(fontWeight: FontWeight.w700, fontSize: boldSize);
    final List<String> all = <String>[if (text != null) text!, ...paragraphs];
    return DsNotice(
      tone: tone,
      showIcon: false,
      messageSize: 14,
      padding: const EdgeInsets.symmetric(horizontal: AppSpace.lg, vertical: AppSpace.s14),
      live: live,
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Icon(
            icon ?? (tone == DsNoticeTone.warning ? OrbIcons.infoDotShort : OrbIcons.warning),
            size: 22,
            color: switch (tone) {
              DsNoticeTone.warning => c.warningAccent,
              DsNoticeTone.danger => c.dangerLink,
              _ => c.accentInk,
            },
          ),
          const SizedBox(width: AppSpace.md),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                if (title != null) Text(title!, style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700)),
                for (int i = 0; i < all.length; i++)
                  Padding(
                    padding: EdgeInsets.only(top: i == 0 ? 0 : AppSpace.sm),
                    child: Text.rich(boldSpan(all[i], bold: bold), key: i == 0 ? textKey : null),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// A short problem line ("Not sent. ..."): the red [SafetyNotice], announced when it appears.
class ErrorNotice extends StatelessWidget {
  const ErrorNotice(this.message, {super.key});

  final String message;

  @override
  Widget build(BuildContext context) => Semantics(
        container: true,
        label: 'Error',
        child: SafetyNotice(tone: DsNoticeTone.danger, text: message, live: true),
      );
}

/// Section label 20 dp under the block before it (the page gap plus 8), with an optional fact
/// at the end of the line that drops under the label when the text is large.
class SectionLine extends StatelessWidget {
  const SectionLine(this.title, {super.key, this.trailing, this.trailingKey, this.live = false});

  final String title;
  final String? trailing;
  final Key? trailingKey;
  final bool live;

  @override
  Widget build(BuildContext context) {
    final DsColors c = DsColors.of(context);
    return Padding(
      padding: const EdgeInsets.only(top: AppSpace.sm),
      child: Wrap(
        alignment: WrapAlignment.spaceBetween,
        crossAxisAlignment: WrapCrossAlignment.center,
        spacing: AppSpace.md,
        runSpacing: AppSpace.xs,
        children: <Widget>[
          Semantics(header: true, child: Text(title, style: AppType.label.copyWith(color: c.muted))),
          if (trailing != null)
            Semantics(
              liveRegion: live,
              child: Text(
                trailing!,
                key: trailingKey,
                style: AppType.helper.copyWith(height: AppType.normalLine, color: c.muted),
              ),
            ),
        ],
      ),
    );
  }
}

/// The 12 / 600 pill of a row ("Active", "Possible crash", "OK").
class ToneChip extends StatelessWidget {
  const ToneChip(this.label, {super.key, this.tone = DsNoticeTone.neutral});

  final String label;
  final DsNoticeTone tone;

  @override
  Widget build(BuildContext context) {
    final DsColors c = DsColors.of(context);
    final (Color bg, Color fg) = switch (tone) {
      DsNoticeTone.success => (c.accentSoft, c.accentInk),
      DsNoticeTone.warning => (c.warningSoft, c.warningAccent),
      DsNoticeTone.danger => (c.dangerSoft, c.dangerLink),
      DsNoticeTone.info => (c.infoSoft, c.infoAccent),
      DsNoticeTone.neutral => (c.raised, c.muted),
    };
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: AppSpace.s10, vertical: AppSpace.xs),
      decoration: BoxDecoration(color: bg, borderRadius: BorderRadius.circular(AppRadius.pill)),
      child: Text(
        label,
        style: AppType.helper.copyWith(height: AppType.normalLine, fontWeight: FontWeight.w600, color: fg),
      ),
    );
  }
}

/// The dark red 56 dp button with bold words: "Call emergency services" next to a solid red
/// SOS button. (The shared soft-danger button has 600 words.)
class SoftDangerButton extends StatelessWidget {
  const SoftDangerButton({super.key, required this.label, required this.onPressed});

  final String label;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final DsColors c = DsColors.of(context);
    final BorderRadius corners = BorderRadius.circular(AppRadius.button);
    return Semantics(
      container: true,
      button: true,
      child: Material(
        color: c.dangerSoft,
        shape: RoundedRectangleBorder(borderRadius: corners, side: BorderSide(color: c.dangerBorder)),
        child: InkWell(
          borderRadius: corners,
          onTap: onPressed,
          child: Container(
            constraints: const BoxConstraints(minHeight: 56),
            alignment: Alignment.center,
            padding: const EdgeInsets.symmetric(horizontal: AppSpace.lg, vertical: AppSpace.sm),
            child: Text(
              label,
              textAlign: TextAlign.center,
              style: AppType.body.copyWith(fontWeight: FontWeight.w700, color: c.dangerText),
            ),
          ),
        ),
      ),
    );
  }
}

/// `subtitleWidget` of a [SheetRows] row that has only a title: the mockups draw such a
/// title 2 dp above the middle of the row.
const Widget kTitleOnly = SizedBox(height: AppSpace.xxs);

/// Rows straight on a sheet, without a card: 64 dp, hairlines between them.
class SheetRows extends StatelessWidget {
  const SheetRows({super.key, required this.children});

  final List<Widget> children;

  @override
  Widget build(BuildContext context) => DsRowScope(
        inset: 0,
        metrics: DsRowMetrics.event,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            for (int i = 0; i < children.length; i++) ...<Widget>[
              if (i > 0) Divider(height: 1, color: DsColors.of(context).divider),
              children[i],
            ],
          ],
        ),
      );
}

/// A card of blocks with 14 dp above and below each and a hairline between them.
class BlockCard extends StatelessWidget {
  const BlockCard({super.key, required this.children});

  final List<Widget> children;

  @override
  Widget build(BuildContext context) => DsCard(
        padding: const EdgeInsets.symmetric(horizontal: AppSpace.lg),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            for (int i = 0; i < children.length; i++) ...<Widget>[
              if (i > 0) Divider(height: 1, color: DsColors.of(context).divider),
              Padding(padding: const EdgeInsets.symmetric(vertical: AppSpace.s14), child: children[i]),
            ],
          ],
        ),
      );
}

/// A page whose [center] stands in the middle of the free space, with [actions] at the bottom.
/// Large text or a short window makes everything scroll together, so nothing is squeezed.
/// With [keepActions] that happens only when the actions leave less than [minCenter] for the words.
class CenteredScreen extends StatelessWidget {
  const CenteredScreen({
    super.key,
    required this.title,
    required this.center,
    this.actions = const <Widget>[],
    this.header,
    this.trailing = const <Widget>[],
    this.showBack,
    this.lift = 0,
    this.keepActions = false,
    this.minCenter = 160,
    this.backSize = 44,
  });

  /// See [DsPageHeader.backSize].
  final double backSize;

  final String title;
  final Widget center;
  final List<Widget> actions;

  /// Replaces the page header ([SizedBox.shrink] for none).
  final Widget? header;
  final List<Widget> trailing;
  final bool? showBack;

  /// Extra free space under [center], which moves it up by half of it; when negative, over it
  /// (only where there is room to spare).
  final double lift;

  /// [actions] stay in view at any text size, for the buttons that cannot wait for scrolling.
  final bool keepActions;

  /// The least height the words get while [keepActions] holds, at normal text size; larger text
  /// asks for more. With less the whole page scrolls as one, so the title is always seen first.
  final double minCenter;

  @override
  Widget build(BuildContext context) {
    final bool pinned = DsScreen.pinsActions(context);
    final double min = minCenter * (MediaQuery.textScalerOf(context).scale(16) / 16).clamp(1.0, 1.4);
    return DsScreen(
      title: title,
      header: header,
      trailing: trailing,
      showBack: showBack,
      backSize: backSize,
      // Otherwise they are part of the body.
      actions: pinned && !keepActions ? actions : const <Widget>[],
      body: !keepActions || actions.isEmpty
          ? _scroll(pinned)
          : LayoutBuilder(
              builder: (BuildContext context, BoxConstraints box) => SingleChildScrollView(
                child: _WordsOverActions(
                  height: box.maxHeight,
                  minWords: min,
                  children: <Widget>[
                    _scroll(true),
                    Padding(
                      padding: EdgeInsets.fromLTRB(
                        AppSpace.gutter,
                        pinned ? AppSpace.sm : AppSpace.s10,
                        AppSpace.gutter,
                        dsPageBottom(context),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: dsSpaced(actions, AppSpace.s10),
                      ),
                    ),
                  ],
                ),
              ),
            ),
    );
  }

  Widget _scroll(bool pinned) => LayoutBuilder(builder: (BuildContext context, BoxConstraints box) {
        final double bottom = pinned && actions.isNotEmpty ? 0 : dsPageBottom(context);
        return SingleChildScrollView(
          padding: EdgeInsets.fromLTRB(AppSpace.gutter, 0, AppSpace.gutter, bottom),
          child: ConstrainedBox(
            constraints: BoxConstraints(
              minHeight: box.hasBoundedHeight ? (box.maxHeight - bottom).clamp(0, double.infinity) : 0,
              minWidth: double.infinity,
            ),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: <Widget>[
                const SizedBox.shrink(),
                Padding(
                  padding: EdgeInsets.only(
                    bottom: lift > 0 ? lift : 0,
                    top: lift < 0 && box.hasBoundedHeight && box.maxHeight > 540 && pinned ? -lift : 0,
                  ),
                  child: center,
                ),
                if (pinned || actions.isEmpty)
                  const SizedBox.shrink()
                else
                  Padding(
                    padding: const EdgeInsets.only(top: AppSpace.lg),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: dsSpaced(actions, AppSpace.s10),
                    ),
                  ),
              ],
            ),
          ),
        );
      });
}

/// Two children, the words over the actions, in a page of [height]. The actions take what they
/// need; the words get the rest and scroll in it. When that is less than [minWords], the words
/// take their full height instead and the page around both has to scroll.
class _WordsOverActions extends MultiChildRenderObjectWidget {
  const _WordsOverActions({required this.height, required this.minWords, required super.children});

  final double height;
  final double minWords;

  @override
  RenderObject createRenderObject(BuildContext context) => _RenderWordsOverActions(height, minWords);

  @override
  void updateRenderObject(BuildContext context, covariant RenderObject renderObject) {
    (renderObject as _RenderWordsOverActions).update(height, minWords);
  }
}

class _WordsParentData extends ContainerBoxParentData<RenderBox> {}

class _RenderWordsOverActions extends RenderBox
    with
        ContainerRenderObjectMixin<RenderBox, _WordsParentData>,
        RenderBoxContainerDefaultsMixin<RenderBox, _WordsParentData> {
  _RenderWordsOverActions(this._height, this._minWords);

  double _height;
  double _minWords;

  void update(double height, double minWords) {
    if (height == _height && minWords == _minWords) return;
    _height = height;
    _minWords = minWords;
    markNeedsLayout();
  }

  @override
  void setupParentData(RenderObject child) {
    if (child.parentData is! _WordsParentData) child.parentData = _WordsParentData();
  }

  @override
  void performLayout() {
    final double width = constraints.maxWidth;
    final RenderBox words = firstChild!;
    final RenderBox actions = lastChild!;
    actions.layout(BoxConstraints.tightFor(width: width), parentUsesSize: true);
    final double rest = _height - actions.size.height;
    words.layout(
      rest >= _minWords ? BoxConstraints.tightFor(width: width, height: rest) : BoxConstraints.tightFor(width: width),
      parentUsesSize: true,
    );
    (actions.parentData! as _WordsParentData).offset = Offset(0, words.size.height);
    size = constraints.constrain(Size(width, words.size.height + actions.size.height));
  }

  @override
  bool hitTestChildren(BoxHitTestResult result, {required Offset position}) =>
      defaultHitTestChildren(result, position: position);

  @override
  void paint(PaintingContext context, Offset offset) => defaultPaint(context, offset);
}

/// Icon in a tinted circle, a big title and a sentence: the middle of a [CenteredScreen].
class CenterMessage extends StatelessWidget {
  const CenterMessage({
    super.key,
    required this.icon,
    required this.title,
    this.message,
    this.children = const <Widget>[],
    this.color,
    this.fill,
    this.iconBox = 96,
    this.iconSize = 48,
    this.titleSize = 28,
    this.messageWidth = 300,
    this.titleTop = AppSpace.sm,
    this.gap = AppSpace.lg,
    this.live = false,
  });

  final IconData icon;
  final String title;

  /// `**bold**` works.
  final String? message;

  /// Under the message.
  final List<Widget> children;
  final Color? color;
  final Color? fill;
  final double iconBox;
  final double iconSize;
  final double titleSize;
  final double messageWidth;
  final double titleTop;
  final double gap;
  final bool live;

  @override
  Widget build(BuildContext context) {
    final DsColors c = DsColors.of(context);
    return Semantics(
      container: true,
      liveRegion: live,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          Container(
            width: iconBox,
            height: iconBox,
            alignment: Alignment.center,
            decoration: BoxDecoration(shape: BoxShape.circle, color: fill ?? c.accentSoft),
            child: Icon(icon, size: iconSize, color: color ?? c.accentInk),
          ),
          SizedBox(height: gap + titleTop),
          Semantics(
            header: true,
            child: Text(
              title,
              textAlign: TextAlign.center,
              style: AppType.rootTitle.copyWith(fontSize: titleSize, height: AppType.normalLine, color: c.text),
            ),
          ),
          if (message != null) ...<Widget>[
            SizedBox(height: gap),
            BodyText(message!, size: 15, center: true, maxWidth: messageWidth),
          ],
          for (final Widget w in children) ...<Widget>[SizedBox(height: gap), w],
        ],
      ),
    );
  }
}

/// Title of a bottom sheet with the mockups' extra 4 dp over it: the first child of a [DsSheet]
/// without a title of its own.
class SheetTitle extends StatelessWidget {
  const SheetTitle(this.title, {super.key});

  final String title;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.only(top: AppSpace.xs),
        child: Semantics(
          header: true,
          child: Text(title, style: AppType.title.copyWith(color: DsColors.of(context).text)),
        ),
      );
}

/// The red countdown disc with its two halos: the seconds, or a spinner without [seconds].
class CountdownDisc extends StatelessWidget {
  const CountdownDisc({super.key, required this.seconds, this.size = 200});

  final int? seconds;

  /// Smaller where a short window or large text needs the room for words.
  final double size;

  @override
  Widget build(BuildContext context) {
    final DsColors c = DsColors.of(context);
    final double k = size / 200;
    return SizedBox.square(
      dimension: size,
      child: DecoratedBox(
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          color: c.danger,
          border: Border.all(color: const Color(0xFFFAFAFA), width: 4),
          boxShadow: <BoxShadow>[
            BoxShadow(color: c.danger.withValues(alpha: 0.2), spreadRadius: 14 * k),
            BoxShadow(color: c.danger.withValues(alpha: 0.09), spreadRadius: 28 * k),
          ],
        ),
        child: Center(
          child: seconds == null
              ? const SizedBox(width: 48, height: 48, child: CircularProgressIndicator(color: Colors.white))
              // The disc does not grow with the text, so neither do its numbers.
              : MediaQuery.withNoTextScaling(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: <Widget>[
                      Text(
                        '$seconds',
                        style: AppType.rootTitle.copyWith(fontSize: 88 * k, height: 1, color: Colors.white),
                      ),
                      Text(
                        'seconds',
                        style: AppType.text.copyWith(
                          height: AppType.normalLine,
                          fontWeight: FontWeight.w600,
                          color: Colors.white,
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

/// A question before something happens: message, then the confirm and the cancel button.
/// [confirmKey] keys the confirm button. True only when the person confirms.
Future<bool> confirmDialog(
  BuildContext context, {
  required String title,
  required String message,
  required String confirmLabel,
  String cancelLabel = 'Cancel',
  bool destructive = false,
  Key? confirmKey,
}) async {
  final bool? ok = await showDsDialog<bool>(
    context,
    builder: (BuildContext ctx) => DsDialog(
      title: title,
      message: message,
      actions: <Widget>[
        DsPillButton(
          key: confirmKey,
          label: confirmLabel,
          style: destructive ? DsPillStyle.danger : DsPillStyle.filled,
          onPressed: () => Navigator.of(ctx).pop(true),
        ),
        DsPillButton.secondary(label: cancelLabel, onPressed: () => Navigator.of(ctx).pop(false)),
      ],
    ),
  );
  return ok == true;
}

const List<String> _months = <String>[
  'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun',
  'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec', //
];

int _daysAgo(DateTime t, DateTime now) =>
    DateTime.utc(now.year, now.month, now.day).difference(DateTime.utc(t.year, t.month, t.day)).inDays;

/// "Today", "Yesterday", "Dec 23" (with the year when it is another one).
String dayLabel(DateTime t, {DateTime? now}) {
  final DateTime n = now ?? DateTime.now();
  final int days = _daysAgo(t, n);
  if (days == 0) return 'Today';
  if (days == 1) return 'Yesterday';
  final String d = '${_months[t.month - 1]} ${t.day}';
  return t.year == n.year ? d : '$d, ${t.year}';
}

/// "just now", "3 min ago", "Today 9:04 am", "Yesterday 5:40 pm", "Dec 23, 7:30 pm".
String formatAlertTime(DateTime t, {DateTime? now}) {
  final DateTime n = now ?? DateTime.now();
  final Duration ago = n.difference(t);
  if (ago.inSeconds < 60) return 'just now';
  if (ago.inMinutes < 60) return '${ago.inMinutes} min ago';
  final int days = _daysAgo(t, n);
  return '${dayLabel(t, now: n)}${days <= 1 ? '' : ','} ${formatClock(t)}';
}
