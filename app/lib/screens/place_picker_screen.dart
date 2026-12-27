import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:latlong2/latlong.dart' hide Circle, Path;

import '../widgets/openfamily_map_layers.dart';
import '../models/circle.dart';
import '../models/place.dart';
import '../services/address_suggester.dart';
import '../services/circle_service.dart';
import '../services/place_audience.dart';
import '../services/geocoding_service.dart';
import '../services/location_service.dart';
import '../services/speed_units.dart';
import '../theme/app_theme.dart';
import '../widgets/address_suggestions.dart';
import '../widgets/drive_kit.dart';
import '../widgets/ds/ds.dart';

/// A map-first place picker: a full-bleed map with a drop-pin fixed at the
/// center (drag the map to move the pin), an optional address label, and a
/// radius control (250 ft – 2 mi).
///
/// The map defaults to the user's CURRENT location (via [LocationService]),
/// falling back to a neutral world view when location is unavailable. Address
/// search is optional: when the server advertises a geocoder
/// ([GeocodingService.isEnabled]), typing shows autocomplete suggestions (pick
/// one to move the pin and fill the address) and dropping the pin detects the
/// address. A manually typed address is never overwritten without asking.
/// Without a geocoder the pin itself is the source of truth — save works with
/// just a name and the dropped coordinate.
///
/// Pops with the resulting [Place] (lat/lon + radius + address), or `null`
/// when cancelled.
class PlacePickerScreen extends StatefulWidget {
  const PlacePickerScreen({
    super.key,
    required this.placeName,
    required this.icon,
    this.type = 'custom',
    this.initial,
    this.circleLoader,
    this.tileProvider,
  });

  /// Overrides the base-map tiles (tests and pictures).
  final TileProvider? tileProvider;

  final String placeName;
  final IconData icon;

  /// Backend place type ("home"/"work"/"school"/"custom") carried through to
  /// the returned [Place].
  final String type;

  /// When editing an existing place, its current values seed the picker.
  final Place? initial;

  /// Replaces the circle list fetch behind the "Share with" selector (tests).
  final Future<List<Circle>> Function()? circleLoader;

  @override
  State<PlacePickerScreen> createState() => _PlacePickerScreenState();
}

class _PlacePickerScreenState extends State<PlacePickerScreen> {
  final MapController _mapController = MapController();
  late LatLng _position;
  late final TextEditingController _name;
  late final TextEditingController _address;
  late double _radiusMeters;

  /// "Share with" selection: null = whole family, or not chosen yet for someone without a family.
  String? _circleId;
  String? _circleName;

  /// Circles offered besides "Whole family" (the primary circle is the family).
  List<Circle> _circles = const <Circle>[];

  /// The circles are known and none of them is a family.
  bool _noFamily = false;

  /// Neutral fallback (0,0) shown at world zoom when the user's location can't
  /// be obtained — never a hardcoded city.
  static const LatLng _fallbackPosition = LatLng(0, 0);

  bool _locating = false;
  Timer? _reverseTimer;
  late final AddressSuggester _suggester;
  final FocusNode _addressFocus = FocusNode();

  /// True once the user typed in the address field (so pin moves must ask
  /// before replacing it).
  bool _userEdited = false;
  bool _detecting = false;
  bool _detectFailed = false;
  int _reverseGen = 0;

  /// A detected address for a moved pin, offered when the field holds a
  /// manually typed address.
  String? _offeredAddress;

  /// Radius presets in meters: 250 ft, 500 ft, 1000 ft, 1 mi, 2 mi, or in
  /// metric 100 m, 200 m, 300 m, 1 km, 2 km.
  static const List<double> _imperialPresets = <double>[
    76.2,
    152.4,
    304.8,
    1609.344,
    3218.69,
  ];
  static const List<double> _metricPresets = <double>[
    100,
    200,
    300,
    1000,
    2000,
  ];

  List<double> get _radiusPresets =>
      UnitPreferenceService.units.value == UnitSystem.imperial
          ? _imperialPresets
          : _metricPresets;

  @override
  void initState() {
    super.initState();
    _position = widget.initial?.position ?? _fallbackPosition;
    _name = TextEditingController(text: widget.placeName);
    final String initialAddress = widget.initial?.address ?? '';
    _address = TextEditingController(
      text: initialAddress == 'Pinned location' ? '' : initialAddress,
    );
    // An address already stored on an existing place counts as manual.
    _userEdited = _address.text.trim().isNotEmpty;
    _suggester = AddressSuggester(
      nearProvider: () => _position == _fallbackPosition ? null : _position,
    );
    _radiusMeters = widget.initial?.radiusMeters ?? 152.4; // ~500 ft
    _circleId = widget.initial?.circleId;
    _circleName = widget.initial?.circleName;
    _loadCircles();
    // Only auto-locate for a brand-new place; editing keeps the saved pin.
    if (widget.initial == null) {
      _locateUser();
    }
  }

  Future<void> _loadCircles() async {
    try {
      final List<Circle> all = await (widget.circleLoader ??
          CircleService.instance.listCircles)();
      if (!mounted) return;
      final PlaceAudience audience = PlaceAudience(all);
      setState(() {
        _circles = audience.circles;
        _noFamily = !audience.hasFamily && _circles.isNotEmpty;
        if (_circleId == null) {
          _circleId = audience.preselected?.id;
          _circleName = audience.preselected?.name;
        }
      });
    } catch (_) {
      // No choice is offered when circles can't be loaded; the server decides.
    }
  }

  @override
  void dispose() {
    _reverseTimer?.cancel();
    _reverseGen++;
    _suggester.dispose();
    _addressFocus.dispose();
    _name.dispose();
    _address.dispose();
    super.dispose();
  }

  /// Centers the map on the user's current location, falling back to a neutral
  /// world view when location is unavailable.
  Future<void> _locateUser() async {
    setState(() => _locating = true);
    final LatLng? position = await LocationService.currentPosition();
    if (!mounted) return;
    setState(() {
      _locating = false;
      if (position != null) {
        _position = position;
        _mapController.move(position, 15);
      } else {
        _position = _fallbackPosition;
        _mapController.move(_fallbackPosition, 2);
      }
    });
  }

  /// Explicit search (keyboard "search" key or the search button).
  void _submitAddress(String query) {
    if (!GeocodingService.isEnabled) return;
    _suggester.submit(query);
  }

  /// The user picked a suggestion: move the pin, fill the address.
  void _selectSuggestion(GeocodeSuggestion s) {
    _reverseTimer?.cancel();
    _reverseGen++; // drop any in-flight pin-drop lookup
    _suggester.clear();
    _addressFocus.unfocus();
    // An approximate hit only knows the street or town: keep what the user
    // typed (it has their house number) and ask them to place the pin.
    setState(() {
      _position = s.position;
      _userEdited = s.approximate;
      _detecting = false;
      _detectFailed = false;
      _offeredAddress = null;
      if (!s.approximate) {
        _address.text = s.label;
        _address.selection = TextSelection.collapsed(offset: s.label.length);
      }
    });
    _mapController.move(s.position, s.approximate ? 16 : 17);
    if (s.approximate) {
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(
        SnackBar(
          content: Text(
            s.matched == 'locality'
                ? 'Pin placed on the town. Drag it to the exact spot.'
                : 'Pin placed on the street. Drag it to the exact spot.',
          ),
        ),
      );
    }
  }

  void _onAddressEdited(String text) {
    _userEdited = text.trim().isNotEmpty;
    _offeredAddress = null;
    _detectFailed = false;
    _suggester.onTextChanged(text);
    setState(() {});
  }

  /// Called as the map moves; debounces reverse geocoding so we only hit the
  /// service once the user has stopped dragging (i.e. "dropped" the pin).
  /// Programmatic moves (locate/search) update the pin but skip reverse
  /// geocoding. When geocoding is off, the pin is the source of truth and we
  /// skip the lookup entirely.
  void _onMapMoved(LatLng center, bool hasGesture) {
    setState(() => _position = center);
    if (!hasGesture || !GeocodingService.isEnabled) return;
    _reverseTimer?.cancel();
    _reverseTimer = Timer(const Duration(milliseconds: 600), () {
      _reverseGeocode(center);
    });
  }

  Future<void> _reverseGeocode(LatLng center) async {
    final int gen = ++_reverseGen;
    final bool manual = _userEdited && _address.text.trim().isNotEmpty;
    if (!manual) setState(() => _detecting = true);
    final String? address = await GeocodingService.reverse(center);
    if (!mounted || gen != _reverseGen) return; // stale: pin moved again
    setState(() {
      _detecting = false;
      if (manual) {
        // Never overwrite a typed address silently: offer it instead.
        _offeredAddress = address;
        return;
      }
      if (address == null) {
        // The old auto-filled text no longer describes this pin.
        _address.clear();
        _detectFailed = true;
        return;
      }
      _detectFailed = false;
      _address.text = address;
      _address.selection = TextSelection.collapsed(offset: address.length);
    });
  }

  void _useOfferedAddress() {
    final String? a = _offeredAddress;
    if (a == null) return;
    setState(() {
      _address.text = a;
      _address.selection = TextSelection.collapsed(offset: a.length);
      _userEdited = false;
      _offeredAddress = null;
    });
  }

  String _formatCoordinates(LatLng position) {
    return '${position.latitude.toStringAsFixed(5)}, '
        '${position.longitude.toStringAsFixed(5)}';
  }

  String _formatRadius(double meters) =>
      UnitPreferenceService.units.value.formatRadius(meters);

  void _save() {
    final String name = _name.text.trim();
    if (name.isEmpty) {
      // The backend rejects places without a name, so require one here
      // instead of silently saving a blank label.
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Add a name for this place first.')),
      );
      return;
    }
    if (_noFamily && _circleId == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Choose who to share this place with first.')),
      );
      return;
    }
    final String address = _address.text.trim();
    final Place place = Place(
      id: widget.initial?.id ??
          '${name.toLowerCase()}-'
              '${DateTime.now().millisecondsSinceEpoch}',
      name: name,
      icon: widget.icon,
      address: address.isEmpty ? 'Pinned location' : address,
      position: _position,
      radiusMeters: _radiusMeters,
      type: widget.initial?.type ?? widget.type,
      alertsOn: widget.initial?.alertsOn ?? false,
      circleId: _circleId,
      circleName: _circleId == null ? null : _circleName,
    );
    Navigator.of(context).pop(place);
  }

  /// "Share with": the whole family (for those who have one), or one circle. Only that circle's members
  /// see the place and get its arrival/departure alerts.
  Widget _shareWithField() {
    final Map<String, String> options = <String, String>{
      if (!_noFamily) '': 'Whole family',
      for (final Circle c in _circles) c.id: c.name,
      // A circle the user can no longer pick (left it) stays visible so saving
      // does not silently change who sees the place.
      if (_circleId != null && !_circles.any((Circle c) => c.id == _circleId))
        _circleId!: _circleName ?? 'Circle',
    };
    return DsSelectField(
      key: const ValueKey<String>('share-with'),
      label: 'Share with',
      icon: OrbIcons.people,
      value: options[_circleId ?? ''] ?? 'Choose a circle',
      placeholder: _noFamily && _circleId == null,
      helper: 'Only the people you share with see this place and get its arrival and departure alerts.',
      onTap: () async {
        final String? v = await showDsPicker<String>(
          context,
          title: 'Share with',
          options: options,
          selected: _circleId ?? '',
        );
        if (v == null || !mounted) return;
        setState(() {
          _circleId = v.isEmpty ? null : v;
          _circleName = v.isEmpty ? null : options[v];
        });
      },
    );
  }

  /// One status line under the address field: detecting, failure, an offer to
  /// use a detected address, or the standing hint.
  Widget _addressStatus() {
    final TextStyle style = inter(12, line: 1.4, color: DsColors.of(context).muted);
    if (!GeocodingService.isEnabled) {
      return Text(
        'Drag the map to drop a pin, then save. Address search is off on this '
        'server — you can still save the pin, and type a label here if you '
        'want.',
        style: style,
      );
    }
    if (_detecting) {
      return Semantics(
        liveRegion: true,
        child: Row(
          children: <Widget>[
            const SizedBox(
              width: 14,
              height: 14,
              child: CircularProgressIndicator(strokeWidth: 2),
            ),
            const SizedBox(width: AppSpace.sm),
            Expanded(child: Text('Detecting address…', style: style)),
          ],
        ),
      );
    }
    if (_offeredAddress != null) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Semantics(
            liveRegion: true,
            child: Text(
              'You moved the pin. Use "$_offeredAddress" as the address?',
              style: style,
            ),
          ),
          const SizedBox(height: AppSpace.sm),
          DsPillButton.small(
            label: 'Use detected address',
            onPressed: _useOfferedAddress,
          ),
        ],
      );
    }
    if (_detectFailed) {
      return Semantics(
        liveRegion: true,
        child: Text(
          'Couldn\'t detect an address here. It will be saved as "Pinned '
          'location" unless you type one.',
          style: style,
        ),
      );
    }
    // The suggestion box already speaks (matches / no matches); do not stack
    // the standing hint on top of it.
    if (_suggester.visible) return const SizedBox.shrink();
    return Text(
      'Start typing an address for suggestions, or drag the map and the '
      'address fills in automatically.',
      style: style,
    );
  }

  @override
  Widget build(BuildContext context) {
    // Read here: the Scaffold strips the keyboard inset from its body's
    // MediaQuery (it resizes the body instead), so inside the body it is
    // always zero.
    final bool keyboard = MediaQuery.viewInsetsOf(context).bottom > 0;
    // A short window with the keyboard up: a slimmer Save (and at large text a one-line title)
    // leave room for the field being typed in and the suggestions under it.
    final bool tight = keyboard &&
        MediaQuery.sizeOf(context).height - MediaQuery.viewInsetsOf(context).bottom < 480;
    final String title =
        widget.placeName.isEmpty ? 'Add a place' : 'Set ${widget.placeName} location';
    return DsScreen(
      title: title,
      backSize: 46,
      header: tight && largeText(context, 1.4)
          ? DsPageHeader(
              title: title,
              backSize: 46,
              titleWidget: Text(
                title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: inter(17, weight: FontWeight.w700, color: DsColors.of(context).text),
              ),
            )
          : null,
      maxWidth: double.infinity,
      body: Padding(
        padding: const EdgeInsets.only(top: AppSpace.md),
        child: LayoutBuilder(
          builder: (BuildContext context, BoxConstraints box) {
            final bool wide = box.maxWidth >= 720 ||
                (box.maxWidth > box.maxHeight * 1.2 && box.maxWidth >= 560);
            final Widget mapPane = _mapPane(
              // Full-height map in two-pane mode runs under the gesture bar.
              wide ? MediaQuery.paddingOf(context).bottom : 0,
            );
            if (wide) {
              // Map beside the form: both stay usable in landscape.
              return Row(
                children: <Widget>[
                  Expanded(child: mapPane),
                  SizedBox(
                    width: (box.maxWidth * 0.4).clamp(360.0, 440.0),
                    child: _panel(tight, saveInline: tight && box.maxHeight < 180),
                  ),
                ],
              );
            }
            // The map is 270 dp high, less on short screens (a thin strip while
            // the keyboard is up, hidden on very short screens) and the form
            // gets the rest: it scrolls, with Save pinned below it.
            final double mapH = keyboard
                ? (box.maxHeight < 260
                    ? 0.0
                    : (box.maxHeight * 0.18).clamp(72.0, 120.0))
                : (box.maxHeight * 0.38).clamp(160.0, 270.0);
            return Column(
              children: <Widget>[
                // Hidden, not removed: a suggestion picked meanwhile still moves the map.
                SizedBox(
                  height: mapH,
                  child: ClipRect(
                    child: OverflowBox(
                      minHeight: math.max(mapH, 72),
                      maxHeight: math.max(mapH, 72),
                      child: mapPane,
                    ),
                  ),
                ),
                Expanded(child: _panel(tight, saveInline: tight && box.maxHeight < 180)),
              ],
            );
          },
        ),
      ),
    );
  }

  /// The form with Save pinned under it, or at its end ([saveInline]) where the window has no
  /// room for both.
  Widget _panel(bool tight, {bool saveInline = false}) {
    final DsColors c = DsColors.of(context);
    final bool search = GeocodingService.isEnabled;
    final Widget save = tight
        ? DsPillButton(label: 'Save place', height: 48, fontSize: largeText(context, 1.4) ? 13 : 15, onPressed: _save)
        : FormButton(label: 'Save place', onPressed: _save);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        Expanded(
          child: SingleChildScrollView(
            keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
            padding: const EdgeInsets.fromLTRB(AppSpace.lg, AppSpace.s14, AppSpace.lg, AppSpace.sm),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: <Widget>[
                DsTextField(
                  inset: 0,
                  label: 'Name',
                  controller: _name,
                  textCapitalization: TextCapitalization.words,
                  textInputAction: TextInputAction.next,
                  hint: 'e.g. Grandma',
                  icon: placeGlyph(widget.initial?.type ?? widget.type),
                ),
                const SizedBox(height: AppSpace.md),
                DsTextField(
                  inset: 0,
                  label: search ? 'Address' : 'Address (optional)',
                  controller: _address,
                  focusNode: _addressFocus,
                  textCapitalization: TextCapitalization.words,
                  textInputAction: search ? TextInputAction.search : TextInputAction.done,
                  onChanged: _onAddressEdited,
                  onSubmitted: search ? _submitAddress : null,
                  hint: 'e.g. 123 Maple St',
                  icon: OrbIcons.pin,
                  suffix: !search
                      ? null
                      : DsIconButton(
                          plain: true,
                          icon: OrbIcons.search,
                          color: c.text,
                          tooltip: 'Search address',
                          onPressed: () => _submitAddress(_address.text),
                        ),
                ),
                if (search)
                  AddressSuggestionList(
                    suggester: _suggester,
                    onSelected: _selectSuggestion,
                  ),
                const SizedBox(height: 6),
                ListenableBuilder(
                  listenable: _suggester,
                  builder: (BuildContext context, _) => _addressStatus(),
                ),
                if (_circles.isNotEmpty || _circleId != null) ...<Widget>[
                  const SizedBox(height: AppSpace.md),
                  _shareWithField(),
                ],
                const SizedBox(height: AppSpace.lg),
                ExcludeSemantics(
                  child: Row(
                    children: <Widget>[
                      Expanded(
                        child: Text('Radius', style: inter(14, weight: FontWeight.w600, color: c.text)),
                      ),
                      Text(
                        _formatRadius(_radiusMeters),
                        style: inter(14, weight: FontWeight.w700, color: c.accentInk),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: AppSpace.xs),
                DsTapTarget(
                  child: SizedBox(
                    height: 44,
                    child: MergeSemantics(
                      child: Semantics(
                        label: 'Radius',
                        child: Slider(
                          value: _sliderOf(_radiusMeters),
                          semanticFormatterCallback: (double v) => _formatRadius(_radiusAt(v)),
                          onChanged: (double v) => setState(() => _radiusMeters = _radiusAt(v)),
                        ),
                      ),
                    ),
                  ),
                ),
                const SizedBox(height: AppSpace.xs),
                _presets(),
                if (saveInline) ...<Widget>[const SizedBox(height: AppSpace.md), save],
              ],
            ),
          ),
        ),
        // Pinned so the primary action is always reachable, above both the
        // keyboard and the gesture bar.
        if (!saveInline)
          Padding(
            padding: EdgeInsets.fromLTRB(
              AppSpace.lg,
              AppSpace.sm,
              AppSpace.lg,
              tight ? AppSpace.sm : dsPageBottom(context),
            ),
            child: save,
          ),
      ],
    );
  }

  /// The slider gives small radii more room, as in the mockup: 500 ft stands at 8% of the track
  /// (a straight scale puts it under the thumb at the very start).
  static const double _radiusCurve = 0.68;

  static double _sliderOf(double meters) => math
      .pow(
        ((meters - kMinPlaceRadiusMeters) / (kMaxPlaceRadiusMeters - kMinPlaceRadiusMeters)).clamp(0.0, 1.0),
        _radiusCurve,
      )
      .toDouble();

  static double _radiusAt(double v) =>
      kMinPlaceRadiusMeters + (kMaxPlaceRadiusMeters - kMinPlaceRadiusMeters) * math.pow(v, 1 / _radiusCurve);

  /// The preset radii: five equal pills in a row, or as many lines as large text needs.
  Widget _presets() {
    final List<Widget> chips = <Widget>[
      for (final double preset in _radiusPresets)
        _RadiusPill(
          key: ValueKey<String>('radius-${preset.round()}'),
          label: _formatRadius(preset),
          selected: (_radiusMeters - preset).abs() < 1,
          onTap: () => setState(() => _radiusMeters = preset),
        ),
    ];
    if (largeText(context, 1.15) || MediaQuery.sizeOf(context).width < 350) {
      return Wrap(
        spacing: AppSpace.sm,
        runSpacing: AppSpace.sm,
        children: <Widget>[for (final Widget w in chips) IntrinsicWidth(child: w)],
      );
    }
    return Row(
      children: <Widget>[
        for (int i = 0; i < chips.length; i++) ...<Widget>[
          if (i > 0) const SizedBox(width: 6),
          Expanded(child: chips[i]),
        ],
      ],
    );
  }

  /// Shows a saved place with its whole alert area, 64 dp in radius.
  double _fittedZoom() {
    final double lat = _position.latitude.clamp(-80.0, 80.0) * math.pi / 180;
    return (math.log(156543.03392 * math.cos(lat) * 64 / _radiusMeters) / math.ln2).clamp(9.0, 18.0);
  }

  Widget _mapPane(double bottomInset) {
    final DsColors c = DsColors.of(context);
    return Stack(
      children: <Widget>[
        FlutterMap(
          mapController: _mapController,
          options: MapOptions(
            backgroundColor: mapBackground(context),
            initialCenter: _position,
            initialZoom: widget.initial != null ? _fittedZoom() : 2,
            minZoom: 3,
            maxZoom: 18,
            interactionOptions: const InteractionOptions(
              flags: InteractiveFlag.all & ~InteractiveFlag.rotate,
            ),
            onPositionChanged: (MapCamera camera, bool hasGesture) {
              _onMapMoved(camera.center, hasGesture);
            },
          ),
          children: <Widget>[
            OpenFamilyTileLayer(tileProvider: widget.tileProvider),
            // The geofence radius, drawn live around the pin.
            CircleLayer(
              circles: <CircleMarker>[
                CircleMarker(
                  point: _position,
                  radius: _radiusMeters,
                  useRadiusInMeter: true,
                  color: c.accent.withValues(alpha: 0.18),
                  borderColor: c.accentInk,
                  borderStrokeWidth: 2,
                ),
              ],
            ),
          ],
        ),
        // Drop-pin fixed at the map center; dragging the map moves the
        // pin. Its tip sits on the center.
        IgnorePointer(
          child: Center(
            child: Transform.translate(
              offset: const Offset(0, -22),
              child: CustomPaint(size: const Size(32, 44), painter: _PinPainter(c.accent, c.onAccent)),
            ),
          ),
        ),
        // Live coordinates so pin-drop is usable without address search.
        Positioned(
          left: AppSpace.lg,
          right: AppSpace.lg,
          top: AppSpace.md,
          child: IgnorePointer(
            child: Center(
              child: Semantics(
                label: 'Pin position ${_formatCoordinates(_position)}',
                excludeSemantics: true,
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                  decoration: BoxDecoration(
                    color: c.card,
                    borderRadius: BorderRadius.circular(AppRadius.pill),
                    border: Border.all(color: c.borderStrong),
                  ),
                  // One line at any text size: a second one would hide the pin.
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    child: Text(
                      _formatCoordinates(_position),
                      maxLines: 1,
                      style: inter(13, weight: FontWeight.w700, color: c.text),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
        // "Use my location" affordance, shown while locating or as a
        // way to re-center after the user has dragged away.
        Positioned(
          right: AppSpace.lg,
          bottom: AppSpace.md + bottomInset,
          child: DsMapButton(
            icon: OrbIcons.locate,
            tooltip: 'Use my location',
            onPressed: _locating ? null : _locateUser,
          ),
        ),
      ],
    );
  }
}

/// One preset radius.
class _RadiusPill extends StatelessWidget {
  const _RadiusPill({super.key, required this.label, required this.selected, required this.onTap});

  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final DsColors c = DsColors.of(context);
    return DsTapTarget(
      child: Semantics(
        container: true,
        button: true,
        selected: selected,
        child: Material(
          color: selected ? Color.alphaBlend(c.accentSoft, c.page) : c.card,
          shape: StadiumBorder(side: BorderSide(color: selected ? c.accentInk : c.borderStrong)),
          child: InkWell(
            customBorder: const StadiumBorder(),
            onTap: onTap,
            child: ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 44, minWidth: 48),
              child: Center(
                widthFactor: 1,
                heightFactor: 1,
                child: Padding(
                  padding: EdgeInsets.symmetric(horizontal: largeText(context, 1.15) ? 14 : 2),
                  child: Text(
                    label,
                    maxLines: 1,
                    style: inter(12, weight: FontWeight.w600, color: c.text),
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

/// The mockup's map pin: a 32 x 44 drop with a hole, the tip at the bottom centre.
class _PinPainter extends CustomPainter {
  const _PinPainter(this.fill, this.ink);

  final Color fill;
  final Color ink;

  @override
  void paint(Canvas canvas, Size size) {
    final Path p = Path()
      ..moveTo(16, 44)
      ..cubicTo(16, 44, 0, 29, 0, 16)
      ..arcToPoint(const Offset(32, 16), radius: const Radius.circular(16))
      ..cubicTo(32, 29, 16, 44, 16, 44)
      ..close();
    canvas
      ..drawPath(p, Paint()..color = fill)
      ..drawPath(
        p,
        Paint()
          ..color = ink
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.5,
      )
      ..drawCircle(const Offset(16, 16), 5.5, Paint()..color = ink);
  }

  @override
  bool shouldRepaint(_PinPainter old) => old.fill != fill || old.ink != ink;
}
