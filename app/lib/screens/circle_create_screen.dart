import 'package:flutter/material.dart';

import '../models/circle.dart';
import '../services/e2ee/new_circle_setup.dart';
import '../services/e2ee/processing_controller.dart';
import '../services/circle_service.dart';
import '../theme/app_theme.dart';
import '../widgets/circle_mode_picker.dart';
import '../widgets/circle_widgets.dart';
import '../widgets/ds/ds.dart';
import '../widgets/onboarding_ui.dart';

/// Lifetimes offered for a temporary circle, in hours.
const Map<String, int> kTempCircleDurations = <String, int>{
  '24 hours': 24,
  '3 days': 72,
  '1 week': 168,
};

/// Creates an additional circle via `POST /circles` (name + icon). Pops with
/// the created [Circle].
class CircleCreateScreen extends StatefulWidget {
  const CircleCreateScreen({super.key, this.service, this.setup, this.makePrivate});

  final CircleService? service;

  /// Server checks and the server switch-on (tests inject one over a fake controller). Without it, and with an
  /// injected [service] (tests), no Private setup runs at all.
  final NewCircleSetup? setup;

  /// Makes the new circle Private (default: this phone's E2EE service).
  final Future<void> Function(String circleId)? makePrivate;

  @override
  State<CircleCreateScreen> createState() => _CircleCreateScreenState();
}

class _CircleCreateScreenState extends State<CircleCreateScreen> {
  final TextEditingController _name = TextEditingController();
  String? _icon = kCircleIcons.first;
  String? _error;
  bool _busy = false;
  bool _temporary = false;

  /// Section 24: "Private, with your server" is the default when the server can take part; otherwise Normal.
  NewCircleMode _mode = NewCircleMode.normal;
  bool _modeTouched = false;
  bool _serverAvailable = false;
  bool _requireServer = true; // default ON for a new Private circle with the server; the owner can switch it off here or later

  /// Lifetime of a temporary circle in hours (24h / 3 days / 1 week / custom).
  int _hours = 24;
  bool _custom = false;

  CircleService get _service => widget.service ?? CircleService.instance;

  /// Null in widget tests that inject only a fake circle service: no E2EE setup runs there.
  NewCircleSetup? get _setup =>
      widget.setup ?? (widget.service == null ? NewCircleSetup(LanesProcessingController.instance) : null);

  @override
  void initState() {
    super.initState();
    _probeServer();
  }

  Future<void> _probeServer() async {
    bool ok = false;
    try {
      final NewCircleSetup? setup = _setup;
      if (setup == null) return;
      ok = await setup.serverAvailable();
    } catch (_) {
      // no E2EE runtime here (or offline): Normal stays the default
    }
    if (!mounted) return;
    setState(() {
      _serverAvailable = ok;
      if (ok && !_modeTouched) _mode = NewCircleMode.privateServer;
      if (!ok && _mode == NewCircleMode.privateServer) _mode = NewCircleMode.normal;
    });
  }

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  Future<void> _create() async {
    final String name = _name.text.trim();
    if (name.isEmpty) {
      setState(() => _error = 'Give your circle a name');
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final Circle c = await _service.createCircle(name, _icon,
          durationHours: _temporary ? _hours : null);
      Circle result = c;
      final NewCircleSetup? setup = _setup;
      if (!mounted) return;
      if (_mode != NewCircleMode.normal && setup != null) {
        final NewCircleResult r = await finishNewCircle(context,
            circle: c,
            mode: _mode,
            requireServer: _requireServer,
            makePrivate: widget.makePrivate ?? makeCirclePrivate,
            setup: setup);
        if (r.isPrivate) result = c.copyWith(e2eeMode: 'private', serverAssist: r.serverOn, myLaneServer: r.serverOn);
      }
      if (mounted) Navigator.of(context).pop(result);
    } on SessionExpiredException {
      rethrow;
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _error = describeCircleError(e).message;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return DsScreen(
      title: 'New circle',
      backSize: 46,
      topGap: 16,
      actions: <Widget>[
        DsBusyButton(label: 'Create circle', busy: _busy, onPressed: _create),
      ],
      children: <Widget>[
        const DsTitle('Name your circle'),
        const DsParagraph(
          'A circle is a group you choose to share your location with. You can make as many as you like.',
          small: true,
        ),
        DsTextField(
          controller: _name,
          autofocus: true,
          maxLength: 100,
          textCapitalization: TextCapitalization.words,
          label: 'Circle name',
          hint: 'Friends, Soccer team, Grandparents',
          errorText: _error,
          onSubmitted: (_) => _create(),
        ),
        const DsSectionHeader('Icon'),
        _IconGrid(selected: _icon, onSelected: _busy ? null : (String icon) => setState(() => _icon = icon)),
        const DsGap(20),
        CircleModePicker(
          mode: _mode,
          serverAvailable: _serverAvailable,
          requireServer: _requireServer,
          enabled: !_busy,
          onMode: (NewCircleMode m) => setState(() {
            _mode = m;
            _modeTouched = true;
          }),
          onRequireServer: (bool v) => setState(() => _requireServer = v),
        ),
        _temporaryCard(context),
      ],
    );
  }

  Widget _temporaryCard(BuildContext context) {
    final DsColors c = DsColors.of(context);
    final int days = _hours ~/ 24;
    final List<Widget> choices = <Widget>[
      for (final MapEntry<String, int> p in kTempCircleDurations.entries)
        _length(
          p.key,
          !_custom && _hours == p.value,
          () => setState(() {
            _custom = false;
            _hours = p.value;
          }),
        ),
      _length(
        'Custom',
        _custom,
        () => setState(() {
          _custom = true;
          if (_hours % 24 != 0) _hours = 24;
        }),
      ),
    ];
    return DsCard(
      padding: EdgeInsets.fromLTRB(AppSpace.lg, AppSpace.s14, AppSpace.lg, _temporary ? AppSpace.lg : AppSpace.s14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          ToggleHead(
            title: 'Temporary',
            subtitle: _temporary
                ? 'Members see each other only until it ends.'
                : 'For a road trip or event. Sharing stops on its own.',
            value: _temporary,
            onChanged: _busy ? null : (bool v) => setState(() => _temporary = v),
          ),
          if (_temporary) ...<Widget>[
            const SizedBox(height: AppSpace.s14),
            Text('Lasts for', style: AppType.label.copyWith(color: c.muted)),
            const SizedBox(height: AppSpace.sm),
            // Four across while the words fit on one line.
            if (_wrapLengths(context))
              DsChipRow(children: choices)
            else
              Row(children: <Widget>[
                for (int i = 0; i < choices.length; i++) ...<Widget>[
                  if (i > 0) const SizedBox(width: AppSpace.sm),
                  Expanded(child: choices[i]),
                ],
              ]),
            if (_custom) ...<Widget>[
              const SizedBox(height: AppSpace.md),
              Semantics(
                label: 'Custom length in days',
                child: Slider(
                  min: 1,
                  max: 30,
                  divisions: 29,
                  value: (_hours / 24).clamp(1, 30).toDouble(),
                  label: '$days days',
                  onChanged: _busy ? null : (double v) => setState(() => _hours = v.round() * 24),
                ),
              ),
              Text('$days ${days == 1 ? 'day' : 'days'} (up to 30)', style: AppType.secondary.copyWith(color: c.muted)),
            ],
          ],
        ],
      ),
    );
  }

  static bool _wrapLengths(BuildContext context) =>
      DsListRow.compactFor(context) || MediaQuery.textScalerOf(context).scale(13) > 13 * 1.1;

  // On the card in the card's own fill, as drawn.
  Widget _length(String label, bool selected, VoidCallback onTap) => DsSurface(
        raised: false,
        child: DsChoiceChip(
          label: label,
          selected: selected,
          squared: true,
          padding: _wrapLengths(context) ? AppSpace.md : AppSpace.xs,
          onTap: _busy ? null : onTap,
        ),
      );
}

/// The icon a circle can have (an emoji on the server) as line icons, six in a row.
class _IconGrid extends StatelessWidget {
  const _IconGrid({required this.selected, required this.onSelected});

  final String? selected;

  /// Null while the circle is being made.
  final ValueChanged<String>? onSelected;

  static const Map<String, (IconData, String)> _drawn = <String, (IconData, String)>{
    '\u{1F46A}': (OrbIcons.people, 'Family'),
    '\u{1F3E0}': (OrbIcons.homeRoof, 'Home'),
    '\u{1F46B}': (OrbIcons.friends, 'Friends'),
    '\u{1F393}': (OrbIcons.school, 'School'),
    '\u26BD': (OrbIcons.ball, 'Ball'),
    '\u{1F392}': (OrbIcons.backpack, 'Backpack'),
    '\u{1F436}': (OrbIcons.paw, 'Pet'),
    '\u{1F333}': (OrbIcons.tree, 'Outdoors'),
    '\u2708\uFE0F': (OrbIcons.plane, 'Travel'),
    '\u{1F4BC}': (OrbIcons.briefcase, 'Work'),
    '\u{1F389}': (OrbIcons.party, 'Party'),
    '\u2764\uFE0F': (OrbIcons.heart, 'Heart'),
  };

  @override
  Widget build(BuildContext context) {
    final DsColors c = DsColors.of(context);
    return LayoutBuilder(builder: (BuildContext context, BoxConstraints box) {
      // Six across, fewer where a button would get narrower than 48 dp.
      final int n = box.maxWidth >= 6 * 48 + 5 * AppSpace.sm ? 6 : 4;
      final double width = (box.maxWidth - (n - 1) * AppSpace.sm) / n;
      return Wrap(
        spacing: AppSpace.sm,
        runSpacing: AppSpace.sm,
        children: <Widget>[
          for (final String icon in kCircleIcons) SizedBox(width: width - 0.001, child: _button(context, c, icon)),
        ],
      );
    });
  }

  Widget _button(BuildContext context, DsColors c, String icon) {
    final bool on = icon == selected;
    final (IconData, String)? d = _drawn[icon];
    final VoidCallback? tap = onSelected == null ? null : () => onSelected!(icon);
    final Color color = on ? c.accentInk : c.textSecondary;
    return Semantics(
      container: true,
      button: true,
      selected: on,
      enabled: tap != null,
      label: 'Icon ${d?.$2 ?? icon}',
      excludeSemantics: true,
      onTap: tap,
      child: Material(
        color: on ? c.selected : DsSurface.controlFill(context),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(AppRadius.button),
          side: BorderSide(color: on ? c.accentInk : c.borderStrong, width: on ? 2 : 1),
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: tap,
          child: SizedBox(
            height: 52,
            child: Center(
              child: d == null ? Text(icon, style: const TextStyle(fontSize: 22)) : Icon(d.$1, size: 22, color: color),
            ),
          ),
        ),
      ),
    );
  }
}
