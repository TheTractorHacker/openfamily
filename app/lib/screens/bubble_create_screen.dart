import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:latlong2/latlong.dart';

import '../models/bubble.dart';
import '../models/member.dart';
import '../services/bubble_service.dart';
import '../theme/app_theme.dart';
import '../widgets/circle_ds.dart';
import '../widgets/ds/ds.dart';
import '../widgets/member_avatar_bubble.dart';
import '../widgets/openfamily_map_layers.dart';

/// "Create Bubble": a temporary, per-person geofence around where [member] is
/// right now. Step 1 sizes the circle with a slider on the map, step 2 (after
/// Continue) picks how long it lasts, then Confirm creates it. The creator is
/// alerted when the person leaves it; the person is told a Bubble exists.
///
/// Pops with the created [Bubble], or `null` when cancelled.
class BubbleCreateScreen extends StatefulWidget {
  const BubbleCreateScreen({
    super.key,
    required this.member,
    this.service = const ApiBubbleService(),
    this.now,
  });

  final Member member;
  final BubbleService service;

  /// Clock override for tests.
  final DateTime Function()? now;

  @override
  State<BubbleCreateScreen> createState() => _BubbleCreateScreenState();
}

class _BubbleCreateScreenState extends State<BubbleCreateScreen> {
  final MapController _map = MapController();
  double _slider = bubbleSliderFromRadius(200);
  bool _durationStep = false;
  bool _mapReady = false;
  bool _reenter = false;
  bool _busy = false;
  String? _error;
  int? _minutes;

  int get _radius => bubbleRadiusFromSlider(_slider);
  DateTime get _now => (widget.now ?? DateTime.now)();

  LatLng get _center => widget.member.position ?? const LatLng(0, 0);

  void _fit() {
    if (!_mapReady) return;
    final double w = MediaQuery.sizeOf(context).width;
    // The second step has a taller panel, so the circle is drawn a little smaller there. The offset keeps the person
    // in the middle of the part of the map that the panel leaves free.
    _map.move(
      _center,
      bubbleZoomFor(_radius.toDouble(), _center.latitude, w, fraction: _durationStep ? 0.5 : 0.61),
      offset: Offset(0, _durationStep ? -14 : -21),
    );
  }

  void _goTo({required bool duration}) {
    setState(() {
      _durationStep = duration;
      if (duration) _minutes ??= 60;
    });
    _fit();
  }

  Future<void> _confirm() async {
    final int? minutes = _minutes;
    if (minutes == null || _busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final Bubble b = await widget.service.create(
        subjectId: widget.member.id,
        radiusM: _radius,
        durationMinutes: minutes,
        notifyReenter: _reenter,
      );
      await BubbleStore.instance.refresh(widget.service);
      if (!mounted) return;
      Navigator.of(context).pop(b);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _error = bubbleErrorMessage(e, action: 'create the Bubble');
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final DsColors c = DsColors.of(context);
    final Size size = MediaQuery.sizeOf(context);
    final bool largeText = MediaQuery.textScalerOf(context).scale(16) > 21;
    final Widget step = Semantics(liveRegion: true, child: DsBadge('Step ${_durationStep ? 2 : 1} of 2'));
    return PopScope(
      // Back on the second step returns to the first, also with the system gesture.
      canPop: !_durationStep || _busy,
      onPopInvokedWithResult: (bool didPop, Object? _) {
        if (!didPop && _durationStep && !_busy) _goTo(duration: false);
      },
      child: Scaffold(
        backgroundColor: c.page,
        body: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            SafeArea(
              top: false,
              bottom: false,
              child: Padding(
                padding: EdgeInsets.fromLTRB(AppSpace.gutter, dsPageTop(context), AppSpace.gutter, AppSpace.s14),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    DsPageHeader(title: 'New Bubble', showBack: true, trailing: <Widget>[if (!largeText) step]),
                    // Next to the title it would leave too little room for the words at large text.
                    if (largeText) ...<Widget>[const SizedBox(height: AppSpace.sm), step],
                  ],
                ),
              ),
            ),
            Expanded(
              child: Stack(
                clipBehavior: Clip.none,
                children: <Widget>[
                  // Reaches under the panel's rounded corners.
                  Positioned(left: 0, right: 0, top: 0, bottom: -AppRadius.xl, child: _mapView()),
                ],
              ),
            ),
            ConstrainedBox(
              constraints: BoxConstraints(maxHeight: size.height * 0.62),
              child: _panel(c, _durationStep ? _durationPanel(c) : _sizePanel(c)),
            ),
          ],
        ),
      ),
    );
  }

  Widget _panel(DsColors c, List<Widget> children) => DecoratedBox(
        decoration: BoxDecoration(
          color: c.border,
          borderRadius: const BorderRadius.vertical(top: Radius.circular(AppRadius.xl)),
        ),
        child: Padding(
          padding: const EdgeInsets.only(top: 1),
          child: Material(
            color: c.card,
            borderRadius: const BorderRadius.vertical(top: Radius.circular(AppRadius.xl)),
            clipBehavior: Clip.antiAlias,
            child: DsSurface(
              child: SingleChildScrollView(
                padding: EdgeInsets.fromLTRB(
                  AppSpace.lg,
                  AppSpace.xl,
                  AppSpace.lg,
                  dsPageBottom(context, AppSpace.pageBottom),
                ),
                child: Center(
                  heightFactor: 1,
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 560),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: dsSpaced(children, AppSpace.s14),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      );

  Widget _mapView() {
    final DsColors c = DsColors.of(context);
    return FlutterMap(
      mapController: _map,
      options: MapOptions(
        initialCenter: _center,
        initialZoom: 15,
        backgroundColor: c.inset,
        minZoom: 3,
        maxZoom: 18,
        interactionOptions: const InteractionOptions(
          flags: InteractiveFlag.pinchZoom | InteractiveFlag.drag,
        ),
        onMapReady: () {
          _mapReady = true;
          _fit();
        },
      ),
      children: <Widget>[
        const OpenFamilyTileLayer(),
        CircleLayer(
          circles: <CircleMarker>[
            CircleMarker(
              point: _center,
              radius: _radius.toDouble(),
              useRadiusInMeter: true,
              color: c.accent.withValues(alpha: 0.18),
              borderColor: c.accent,
              borderStrokeWidth: 2,
            ),
          ],
        ),
        MarkerLayer(
          markers: <Marker>[
            Marker(
              point: _center,
              width: 52,
              height: 52,
              child: Center(child: StatusAvatar(member: widget.member, size: 52, plain: true, ring: 3, fontSize: 17)),
            ),
          ],
        ),
      ],
    );
  }

  Text _heading(String text, DsColors c) =>
      Text(text, style: AppType.heading.copyWith(height: AppType.normalLine, color: c.text));

  List<Widget> _sizePanel(DsColors c) {
    final TextStyle ends = AppType.helper.copyWith(height: AppType.normalLine, color: c.muted);
    return <Widget>[
      Row(
        crossAxisAlignment: CrossAxisAlignment.baseline,
        textBaseline: TextBaseline.alphabetic,
        children: <Widget>[
          Expanded(child: Semantics(header: true, child: _heading('How big?', c))),
          const SizedBox(width: AppSpace.md),
          Text(
            formatBubbleRadius(_radius),
            style: AppType.title.copyWith(fontSize: 22, height: AppType.normalLine, color: c.text),
          ),
        ],
      ),
      CircleNote('You get an alert when ${widget.member.name} leaves this circle.'),
      Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          SizedBox(
            height: 44,
            child: OverflowBox(
              minHeight: 48,
              maxHeight: 48,
              child: SliderTheme(
                data: SliderTheme.of(context).copyWith(
                  thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 13, elevation: 0, pressedElevation: 0),
                ),
                child: Slider(
                  value: _slider,
                  onChanged: (double v) {
                    setState(() => _slider = v);
                    _fit();
                  },
                  semanticFormatterCallback: (double v) =>
                      'Bubble radius ${formatBubbleRadius(bubbleRadiusFromSlider(v))}',
                ),
              ),
            ),
          ),
          ExcludeSemantics(
            child: Row(
              children: <Widget>[
                Expanded(child: Text('Smaller', style: ends)),
                Text('Larger', style: ends),
              ],
            ),
          ),
        ],
      ),
      DsButton(
        label: 'Continue',
        height: 52,
        onPressed: () => _goTo(duration: true),
      ),
    ];
  }

  List<Widget> _durationPanel(DsColors c) {
    final List<BubbleDuration> options = bubbleDurationOptions(_now);
    final DateTime? until = _minutes == null ? null : _now.add(Duration(minutes: _minutes!));
    final bool large = DsListRow.compactFor(context) && MediaQuery.textScalerOf(context).scale(16) > 21;
    final int perRow = large ? 1 : 2;
    Widget choice(BubbleDuration d) => _DurationChoice(
          label: d.label,
          selected: _minutes == d.minutes,
          onTap: _busy ? null : () => setState(() => _minutes = d.minutes),
        );
    return <Widget>[
      Semantics(header: true, child: _heading('How long?', c)),
      Column(
        children: <Widget>[
          for (int i = 0; i < options.length; i += perRow) ...<Widget>[
            if (i > 0) const SizedBox(height: AppSpace.s10),
            Row(
              children: <Widget>[
                for (int j = i; j < i + perRow; j++) ...<Widget>[
                  if (j > i) const SizedBox(width: AppSpace.s10),
                  Expanded(child: j < options.length ? choice(options[j]) : const SizedBox.shrink()),
                ],
              ],
            ),
          ],
        ],
      ),
      MergeSemantics(
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: _busy ? null : () => setState(() => _reenter = !_reenter),
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 44),
            child: Row(
              children: <Widget>[
                Expanded(
                  child: Text('Also alert me when they come back', style: AppType.body.copyWith(color: c.text)),
                ),
                const SizedBox(width: AppSpace.md),
                DsToggle(
                  key: const Key('bubble-reenter'),
                  value: _reenter,
                  onChanged: _busy ? null : (bool v) => setState(() => _reenter = v),
                ),
              ],
            ),
          ),
        ),
      ),
      CircleNote(
        '${widget.member.name} is told that you made a Bubble around them, never where it is.'
        '${until == null ? '' : ' It ends at ${_clock(until)}.'}',
      ),
      if (_error != null) DsMessage(_error!, topGap: 0),
      DsBusyButton(
        label: 'Create Bubble',
        busy: _busy,
        height: 52,
        onPressed: _minutes == null ? null : _confirm,
      ),
    ];
  }

  /// The end time; "tomorrow" when it is another day.
  String _clock(DateTime t) {
    final DateTime l = t.toLocal(), n = _now.toLocal();
    final String time = circleClock(context, l);
    return l.day == n.day ? time : '$time tomorrow';
  }
}

/// One of the "How long?" buttons: 48 dp, lime outline and wash when chosen.
class _DurationChoice extends StatelessWidget {
  const _DurationChoice({required this.label, required this.selected, required this.onTap});

  final String label;
  final bool selected;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final DsColors c = DsColors.of(context);
    final BorderRadius r = BorderRadius.circular(AppRadius.md);
    return Semantics(
      container: true,
      button: true,
      enabled: onTap != null,
      selected: selected,
      inMutuallyExclusiveGroup: true,
      label: label,
      excludeSemantics: true,
      onTap: onTap,
      child: Material(
        color: selected ? c.accentSoft : c.raised,
        shape: RoundedRectangleBorder(
          borderRadius: r,
          side: BorderSide(color: selected ? c.accentInk : c.borderStrong),
        ),
        child: InkWell(
          borderRadius: r,
          onTap: onTap,
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 48),
            child: Center(
              heightFactor: 1,
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: AppSpace.sm, vertical: AppSpace.xs),
                child: Text(
                  label,
                  textAlign: TextAlign.center,
                  style: AppType.text.copyWith(
                    fontWeight: FontWeight.w600,
                    color: selected ? c.accentSoftText : c.text,
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
