import 'dart:math' as math;

import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:flutter/material.dart';

import '../models/circle.dart';
import '../models/member.dart';
import '../utils/family_pulse.dart';
import '../utils/person_lines.dart';
import '../models/place.dart';
import '../screens/chat_screen.dart';
import '../services/person_launcher.dart';
import '../services/place_alert_rules_service.dart';
import '../services/weekly_summary_service.dart';
import '../services/member_day_service.dart';
import 'person_panel.dart';
import 'package:latlong2/latlong.dart' show LatLng;
import '../theme/app_theme.dart';
import 'ago_text.dart';
import 'attention_center.dart';
import 'map_strip.dart';
import 'private_circle_widgets.dart';
import '../services/perf/perf_monitor.dart';
import 'ds/ds.dart';
import '../services/driving_presence.dart';
import '../services/speed_units.dart';
import 'live_speed.dart';
import 'invite_hero_card.dart';
import 'member_avatar_bubble.dart';
import 'visible_value_builder.dart';
import '../services/error_copy.dart';

/// Loads saved places for the Places tab. Injected in tests.
typedef PlacesLoader = Future<List<Place>> Function();

/// Presentational "Location" tab: a full-bleed [map] with floating controls,
/// a circle-switcher pill and a draggable People / Places sheet.
///
/// The map is a black box supplied by the caller, and every action is a
/// callback, so this widget owns no services and can be rendered in tests.
class LocationTabView extends StatefulWidget {
  /// The layout rule: wide or landscape bodies show the map beside a fixed
  /// panel, narrow ones a bottom sheet. Also used by the map screen to know
  /// whether a sheet covers the lower map.
  static bool isTwoPaneSize(Size s) =>
      s.width >= 720 || (s.width > s.height * 1.2 && s.width >= 560);

  /// The sheet as the tab opens: handle, actions, People / Places and three rows (mockup:
  /// 359 of 771 dp). A short screen or large text caps it at half the tab.
  static const double _restPx = 359;

  /// The sheet with a person open: the map keeps the top third (mockup: 576 of 844 dp).
  static const double personFraction = 576 / 844;

  /// Resting height of the sheet as a fraction of a tab body of [height].
  static double restFraction(double height, double textScale) =>
      (_restPx * textScale.clamp(1.0, 2.0) / height).clamp(0.2, 0.5);

  /// How much of the map's lower part the sheet covers, in dp (0 beside a panel).
  static double sheetCover(Size body, double textScale, {bool person = false}) => isTwoPaneSize(body)
      ? 0
      : body.height * (person ? personFraction : restFraction(body.height, textScale));

  /// Where the floating top row starts: 48 dp as in the mockup, or 8 dp under a taller status
  /// bar. Short windows only keep clear of the bar.
  static double topInset(BuildContext context) {
    final double safe = MediaQuery.paddingOf(context).top;
    return MediaQuery.sizeOf(context).height < 560 ? safe + AppSpace.sm : math.max(48, safe + AppSpace.sm);
  }

  const LocationTabView({
    super.key,
    required this.map,
    required this.circleName,
    required this.members,
    required this.placesLoader,
    this.circles = const <Circle>[],
    this.membersListenable,
    this.selfId,
    this.sharingPaused = false,
    this.selectedCircleId,
    this.circleSharingPaused = false,
    this.onSelectCircle,
    this.onRefreshCircles,
    this.onResumeCircleSharing,
    this.loading = false,
    this.error,
    this.hasFamily = true,
    this.locationOff = false,
    this.satellite = false,
    this.onRetry,
    this.onEnableLocation,
    this.onToggleSatellite,
    this.onLocate,
    this.onOpenSettings,
    this.onInvite,
    this.onQuickInvite,
    this.onCheckIn,
    this.onOpenSharing,
    this.onSos,
    this.onSelectMember,
    this.onOpenMember,
    this.personId,
    this.onClosePerson,
    this.placeAlerts,
    this.weeklyApi,
    this.dayLoader,
    this.uriLauncher,
    this.requestUpdate,
    this.onManageCircles,
    this.onOpenCircle,
    this.onJoinCircle,
    this.onOpenPlaces,
    this.topOverlay,
  });

  final Widget map;
  final String circleName;
  final List<Circle> circles;
  final List<Member> members;

  /// Live roster. When given, ONLY the People list listens to it (and skips
  /// rebuilds while the tab is hidden); the rest of the tab (map, floating
  /// controls, sheet chrome) is untouched by roster updates. [members] is
  /// then just the initial value.
  final ValueListenable<List<Member>>? membersListenable;
  final String? selfId;
  final bool sharingPaused;

  /// The circle the map is scoped to: a circle id, `all`, or null when there
  /// is only one circle (nothing to choose).
  final String? selectedCircleId;

  /// The user turned sharing off in the selected circle: show a clear
  /// "sharing paused" state with a way to resume.
  final bool circleSharingPaused;

  /// A circle (or `all`) was picked in the pill sheet. When null the sheet
  /// falls back to opening the circle's detail (legacy behaviour).
  final ValueChanged<String>? onSelectCircle;

  /// Asked each time the circle list opens, so a circle added or joined elsewhere (the admin page, another phone) shows
  /// without restarting the app.
  final VoidCallback? onRefreshCircles;
  final VoidCallback? onResumeCircleSharing;
  final bool loading;
  final String? error;
  final bool hasFamily;
  final bool locationOff;
  final bool satellite;
  final PlacesLoader placesLoader;

  final VoidCallback? onRetry;
  final VoidCallback? onEnableLocation;
  final VoidCallback? onToggleSatellite;
  final VoidCallback? onLocate;
  final VoidCallback? onOpenSettings;
  final VoidCallback? onInvite;

  /// One-tap invite (create a link and open the share sheet). When null the
  /// solo-circle card falls back to [onInvite].
  final Future<void> Function()? onQuickInvite;
  final VoidCallback? onCheckIn;

  /// Opens the check-in / pause / live-share sheet.
  final VoidCallback? onOpenSharing;
  final VoidCallback? onSos;

  /// A person row was tapped: the map should center on them.
  final ValueChanged<Member>? onSelectMember;

  /// "Details" on the selected person: profile, history, location request.
  final ValueChanged<Member>? onOpenMember;

  /// The person whose full view is open (tapped on the map or in the list).
  /// The sheet shows their view instead of the People / Places tabs.
  final String? personId;

  /// The person view's back arrow; the host stops following them.
  final VoidCallback? onClosePerson;

  /// Injected services for the person view (tests); defaults use the API.
  final MemberPlaceAlertsApi? placeAlerts;
  final WeeklySummaryApi? weeklyApi;
  final MemberDayLoader? dayLoader;
  final UriLauncher? uriLauncher;
  final Future<void> Function(String memberId)? requestUpdate;
  final VoidCallback? onManageCircles;
  final ValueChanged<Circle>? onOpenCircle;
  final VoidCallback? onJoinCircle;
  final VoidCallback? onOpenPlaces;

  /// Notices under the top row; with a person open, what sits next to the back button.
  final Widget? topOverlay;

  @override
  State<LocationTabView> createState() => _LocationTabViewState();
}

class _LocationTabViewState extends State<LocationTabView> {
  /// The smallest sheet: handle, actions, People / Places and one row.
  static const double _peekPx = 194;

  final DraggableScrollableController _sheet = DraggableScrollableController();

  /// The map is moved (not recreated) between the bottom-sheet layout and the
  /// two-pane layout, so unfolding the phone keeps the camera, zoom and tiles.
  final GlobalKey _mapKey = GlobalKey(debugLabel: 'location-map');
  Widget get _map => KeyedSubtree(key: _mapKey, child: widget.map);

  // A solo circle has nothing to look at but the invite card, so the sheet
  // opens to half height once (never higher, so your own pin stays visible; never reopened, so the
  // user's own dragging wins).
  bool _soloOpened = false;
  final ValueNotifier<int> _circlesTick = ValueNotifier<int>(0);

  // Tall enough for the handle, tabs, your own row and the whole invite card;
  // clamped to the sheet's maximum in build.
  double _soloTarget = 0.6;

  bool get _isSolo =>
      !widget.loading && widget.hasFamily && widget.members.length <= 1;

  @override
  void initState() {
    super.initState();
    _selectedId = widget.personId;
    _soloOpened = _isSolo;
    if (_selectedId != null) _openSheetFor();
  }

  @override
  void didUpdateWidget(LocationTabView old) {
    super.didUpdateWidget(old);
    if (widget.circles != old.circles || widget.selectedCircleId != old.selectedCircleId) _circlesTick.value++;
    if (widget.personId != old.personId) {
      _selectedId = widget.personId;
      _selectedId != null ? _openSheetFor() : _restSheet();
    }
    if (_soloOpened || !_isSolo) return;
    _soloOpened = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_sheet.isAttached) return;
      _sheet.animateTo(
        _soloTarget,
        duration: const Duration(milliseconds: 280),
        curve: Curves.easeOutCubic,
      );
    });
  }
  final ValueNotifier<double> _extent = ValueNotifier<double>(0);

  int _tab = 0;
  String? _selectedId;

  /// Loaded the first time the Places tab opens, not before.
  Future<List<Place>>? _places;

  @override
  void dispose() {
    _circlesTick.dispose();
    _circlesOpen.dispose();
    _sheet.dispose();
    _panelScroll.dispose();
    _extent.dispose();
    super.dispose();
  }

  void _reloadPlaces() => setState(() => _places = widget.placesLoader());

  /// Tapping a person opens their full view straight away (no extra
  /// "details" tap) and asks the map to follow them.
  void _select(Member m) {
    setState(() => _selectedId = m.id);
    widget.onSelectMember?.call(m);
    _openSheetFor();
  }

  void _closePerson() {
    setState(() => _selectedId = null);
    widget.onClosePerson?.call();
    _restSheet();
  }

  /// The person left the roster (another circle, removed): their view has nothing to show.
  void _closeLater() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && _selectedId != null && _personMember() == null) _closePerson();
    });
  }

  /// The system back button closes the person view first. Another tab on top handles its own back.
  void _onBack(bool didPop, Object? _) {
    if (didPop || _selectedId == null) return;
    if (TickerMode.getValuesNotifier(context).value.enabled) _closePerson();
  }

  /// Lifts the sheet so the person's card is readable with the map above it.
  void _openSheetFor() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_sheet.isAttached) return;
      if (_sheet.size >= LocationTabView.personFraction) return;
      _sheet.animateTo(
        math.min(LocationTabView.personFraction, _full),
        duration: const Duration(milliseconds: 280),
        curve: Curves.easeOutCubic,
      );
    });
  }

  /// Back to the People list: the sheet returns to its resting height.
  void _restSheet() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || _selectedId != null || !_sheet.isAttached) return;
      if (_sheet.size <= _rest) return;
      _sheet.animateTo(
        _rest,
        duration: const Duration(milliseconds: 280),
        curve: Curves.easeOutCubic,
      );
    });
  }

  /// Resting and fully open heights of this layout, as fractions (set in build).
  double _rest = 0.5;
  double _full = 0.9;

  Member? _personMember() {
    final String? id = _selectedId;
    if (id == null) return null;
    final List<Member> ms = widget.membersListenable?.value ?? widget.members;
    for (final Member m in ms) {
      if (m.id == id) return m;
    }
    return null;
  }

  LatLng? _myPosition() {
    final String? me = widget.selfId;
    if (me == null) return null;
    final List<Member> ms = widget.membersListenable?.value ?? widget.members;
    for (final Member m in ms) {
      if (m.id == me) return m.position;
    }
    return null;
  }

  /// Message: the circle's chat when one is known, else the phone's SMS app.
  VoidCallback? _messageFor(Member m) {
    final Circle? c = _activeCircle ??
        (widget.circles.isEmpty
            ? null
            : widget.circles.firstWhere((Circle x) => x.isPrimary,
                orElse: () => widget.circles.first));
    if (c == null) return null;
    return () => Navigator.of(context).push(MaterialPageRoute<void>(
          builder: (_) => ChatScreen(
              circleId: c.id, circleName: c.name, isAdmin: c.isAdmin),
        ));
  }

  /// The pill's chevron points up while the sheet is open.
  final ValueNotifier<bool> _circlesOpen = ValueNotifier<bool>(false);

  Future<void> _showCircles() async {
    widget.onRefreshCircles?.call();
    _circlesOpen.value = true;
    await showDsSheet<void>(
      context,
      // Rebuilt whenever the refreshed list arrives while the sheet is open.
      builder: (BuildContext ctx) => ValueListenableBuilder<int>(
        valueListenable: _circlesTick,
        builder: (BuildContext ctx, int _, Widget? __) => _circlesSheet(ctx),
      ),
    );
    if (mounted) _circlesOpen.value = false;
  }

  Widget _circlesSheet(BuildContext ctx) {
    final DsColors c = DsColors.of(ctx);
    final List<Circle> circles = widget.circles;
    return DsSheet(
      title: 'Your circles',
      children: <Widget>[
        Text(
          'Choose who the map shows.',
          style: AppType.secondary.copyWith(height: 19 / 13, color: c.muted),
        ),
        DsRowGroup(
          nested: true,
          metrics: DsRowMetrics.roomy,
          children: <Widget>[
            if (circles.isEmpty)
              DsListRow(
                title: widget.circleName,
                leading: const DsIconTile(OrbIcons.people, tone: DsTileTone.accent),
                trailing: _shownCheck(c),
                onTap: () => Navigator.of(ctx).pop(),
              ),
            if (circles.length > 1 && widget.onSelectCircle != null)
              DsListRow(
                title: 'All circles',
                subtitle: 'Everyone from every circle',
                leading: DsIconTile(
                  OrbIcons.globe,
                  tone: widget.selectedCircleId == 'all' ? DsTileTone.accent : DsTileTone.neutral,
                ),
                trailing: widget.selectedCircleId == 'all' ? _shownCheck(c) : null,
                onTap: () {
                  Navigator.of(ctx).pop();
                  widget.onSelectCircle?.call('all');
                },
              ),
            for (final Circle x in circles) _circleRow(ctx, c, x),
          ],
        ),
        DsRowGroup(
          nested: true,
          metrics: DsRowMetrics.roomy,
          children: <Widget>[
            if (_activeCircle != null && widget.onOpenCircle != null)
              DsListRow(
                title: 'Details for ${_activeCircle!.name}',
                leading: const DsIconTile(OrbIcons.gear),
                chevron: true,
                onTap: () {
                  final Circle active = _activeCircle!;
                  Navigator.of(ctx).pop();
                  widget.onOpenCircle!.call(active);
                },
              ),
            DsListRow(
              title: 'Create or join a circle',
              leading: const DsIconTile(OrbIcons.plus),
              chevron: true,
              onTap: () {
                Navigator.of(ctx).pop();
                widget.onManageCircles?.call();
              },
            ),
          ],
        ),
      ],
    );
  }

  Widget _circleRow(BuildContext ctx, DsColors c, Circle x) {
    final bool active = _isActive(x);
    final Widget row = DsListRow(
      title: x.name,
      subtitle: dsMeta(<String?>[
        '${x.memberCount} ${x.memberCount == 1 ? 'person' : 'people'}',
        if (x.isAdmin) 'Admin',
        if (!x.sharingEnabled) 'Sharing paused',
        if (active) 'On the map now',
      ]),
      leading: _circleLeading(c, x, active),
      trailing: active || widget.onOpenCircle != null
          ? Row(
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                if (active) _shownCheck(c),
                if (active && widget.onOpenCircle != null) const SizedBox(width: AppSpace.md),
                // Room for the (i), which lies over the row.
                if (widget.onOpenCircle != null) const SizedBox(width: 34, height: 44),
              ],
            )
          : null,
      chevron: !active && widget.onSelectCircle == null && widget.onOpenCircle == null,
      onTap: () {
        Navigator.of(ctx).pop();
        if (widget.onSelectCircle != null) {
          widget.onSelectCircle!.call(x.id);
        } else if (!active) {
          widget.onOpenCircle?.call(x);
        }
      },
    );
    if (widget.onOpenCircle == null) return row;
    return Stack(
      children: <Widget>[
        row,
        // Lines up with the chevrons of the card below, with its full 48 dp to tap.
        PositionedDirectional(
          end: 5,
          top: 0,
          bottom: 0,
          width: 48,
          child: Center(
            child: SizedBox.square(
              dimension: 48,
              child: Center(
                child: DsIconButton(
                  key: ValueKey<String>('circle-info-${x.id}'),
                  plain: true,
                  icon: OrbIcons.info,
                  tooltip: 'More about ${x.name}',
                  onPressed: () {
                    Navigator.of(ctx).pop();
                    widget.onOpenCircle!.call(x);
                  },
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }

  /// The single circle the map is scoped to, or null for "All circles" or
  /// when the circle list is not known.
  Circle? get _activeCircle {
    if (widget.selectedCircleId == 'all') return null;
    for (final Circle c in widget.circles) {
      if (_isActive(c)) return c;
    }
    return null;
  }

  bool _isActive(Circle c) {
    if (widget.selectedCircleId != null) {
      return widget.selectedCircleId == c.id;
    }
    return widget.circles.any((Circle x) => x.isPrimary)
        ? c.isPrimary
        : c.name == widget.circleName;
  }

  /// The trailing check of the circle shown on the map.
  Widget _shownCheck(DsColors c) => Icon(
        OrbIcons.checkW22,
        size: 20,
        color: c.accentInk,
        semanticLabel: 'Shown on the map',
      );

  Widget _circleLeading(DsColors c, Circle x, bool active) {
    final String? icon = x.icon;
    if (icon == null) {
      return DsIconTile(OrbIcons.people, tone: active ? DsTileTone.accent : DsTileTone.neutral);
    }
    return Container(
      width: 36,
      height: 36,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: active ? c.accentSoft : c.raised,
        borderRadius: BorderRadius.circular(AppRadius.tile),
      ),
      child: Text(icon, textScaler: TextScaler.noScaling, style: const TextStyle(fontSize: 18)),
    );
  }

  @override
  Widget build(BuildContext context) {
    PerfMonitor.instance.countBuild('LocationTabView');
    final DsColors c = DsColors.of(context);
    return PopScope<Object?>(
      canPop: _selectedId == null,
      onPopInvokedWithResult: _onBack,
      child: Scaffold(
        resizeToAvoidBottomInset: false,
        body: LayoutBuilder(
          builder: (BuildContext context, BoxConstraints box) {
            if (isTwoPane(box)) return _buildTwoPane(context, box);
            final double h = box.maxHeight;
            final double textScale = MediaQuery.textScalerOf(context).scale(1).clamp(1.0, 2.0);
            final double minSize = (_peekPx / h).clamp(0.12, 0.4);
            // Capped so a peeking sheet leaves most of the map at huge text.
            final double peek = (minSize * textScale).clamp(minSize, math.max(minSize, 0.38));
            // The top row (settings, circle, back) stays visible when fully open.
            _full = (1 - (LocationTabView.topInset(context) + 46 + AppSpace.md) / h).clamp(0.5, 0.92);
            _rest = math.max(peek, LocationTabView.restFraction(h, textScale));
            _soloTarget = math.max(_rest, math.min(0.6, _full));
            final double stop =
                _selectedId == null ? _rest : math.min(LocationTabView.personFraction, _full);
            return Stack(
              children: <Widget>[
                Positioned.fill(child: _map),
                _buildTop(context),
                _buildFloating(context, h, peek),
                _buildSpeedChip(context, h, peek),
                NotificationListener<DraggableScrollableNotification>(
                  onNotification: (DraggableScrollableNotification n) {
                    _extent.value = n.extent;
                    return false;
                  },
                  child: DraggableScrollableSheet(
                    controller: _sheet,
                    initialChildSize: _isSolo ? _soloTarget : _rest,
                    minChildSize: peek,
                    maxChildSize: _full,
                    snap: true,
                    snapSizes: <double>[if (stop > peek + 0.02 && stop < _full - 0.02) stop],
                    builder: (BuildContext ctx, ScrollController sc) {
                      return DecoratedBox(
                        decoration: BoxDecoration(
                          borderRadius: AppRadius.sheet,
                          boxShadow: c.isDark ? null : kFloatShadow,
                        ),
                        child: Material(
                          color: c.card,
                          shape: const RoundedRectangleBorder(borderRadius: AppRadius.sheet),
                          clipBehavior: Clip.antiAlias,
                          child: CustomPaint(
                            foregroundPainter: _SheetEdge(c.border),
                            child: DsSurface(child: _buildSheetBody(ctx, sc)),
                          ),
                        ),
                      );
                    },
                  ),
                ),
              ],
            );
          },
        ),
      ),
    );
  }

  /// Wide or landscape bodies show the map beside a fixed People / Places
  /// panel instead of a bottom sheet that would cover most of the map.
  static bool isTwoPane(BoxConstraints box) =>
      LocationTabView.isTwoPaneSize(Size(box.maxWidth, box.maxHeight));

  final ScrollController _panelScroll = ScrollController();

  Widget _buildTwoPane(BuildContext context, BoxConstraints box) {
    final DsColors c = DsColors.of(context);
    final double panelW = (box.maxWidth * 0.38).clamp(340.0, 440.0);
    final EdgeInsets pad = MediaQuery.paddingOf(context);
    return Row(
      children: <Widget>[
        Expanded(
          child: Stack(
            children: <Widget>[
              Positioned.fill(child: _map),
              _buildTop(context),
              if (_selectedId == null)
                Positioned(
                  right: AppSpace.lg,
                  bottom: AppSpace.md + pad.bottom,
                  child: _sideButtons(),
                ),
            ],
          ),
        ),
        SizedBox(
          width: panelW,
          child: Material(
            color: c.card,
            shape: Border(left: BorderSide(color: c.border)),
            // The panel is full height, so it clears the status bar itself.
            child: DsSurface(
              child: _buildSheetBody(
                context,
                _panelScroll,
                handle: false,
                topInset: pad.top + AppSpace.md,
              ),
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildTop(BuildContext context) {
    return Positioned(
      top: 0,
      left: 0,
      right: 0,
      child: SafeArea(
        top: false,
        bottom: false,
        child: Padding(
          padding: EdgeInsets.fromLTRB(AppSpace.lg, LocationTabView.topInset(context), AppSpace.lg, 0),
          child: _selectedId != null ? _personTop() : _mainTop(context),
        ),
      ),
    );
  }

  /// First that you are not being seen, whatever is open below; then the host's own notices.
  List<Widget> _notices() => <Widget>[
        if (widget.circleSharingPaused)
          MapStrip(
            message: 'Sharing paused. People in ${widget.circleName} can\'t see where you are.',
            actionLabel: 'Resume',
            onAction: widget.onResumeCircleSharing,
          ),
        if (widget.locationOff)
          MapStrip(
            message: 'Location sharing is off, so your family can\'t see where you are.',
            actionLabel: 'Enable',
            onAction: widget.onEnableLocation,
          ),
        if (widget.topOverlay != null) widget.topOverlay!,
      ];

  /// With a person open only the way back stays over the map; what must not be missed sits
  /// next to it, off the person.
  Widget _personTop() {
    final List<Widget> notices = _notices();
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        DsIconButton(
          key: const Key('person_close'),
          icon: OrbIcons.back,
          tooltip: 'Back to everyone',
          size: 46,
          floating: true,
          onPressed: _closePerson,
        ),
        const SizedBox(width: AppSpace.md),
        Expanded(child: Column(children: dsSpaced(notices, AppSpace.s10))),
      ],
    );
  }

  Widget _mainTop(BuildContext context) {
    final Circle? active = _activeCircle;
    return Column(
      children: <Widget>[
        Row(
          children: <Widget>[
            DsMapButton(
              icon: OrbIcons.sliders,
              tooltip: 'Settings',
              onPressed: widget.onOpenSettings,
            ),
            const SizedBox(width: AppSpace.md),
            Expanded(child: Center(child: _pill())),
            const SizedBox(width: AppSpace.md),
            // Hidden unless something needs attention (then it adds its own gap).
            const AttentionButton(onMap: true),
            DsMapButton(
              icon: OrbIcons.personAdd,
              tooltip: 'Invite people',
              onPressed: widget.onInvite,
            ),
          ],
        ),
        if (active?.isPrivate == true)
          Padding(
            padding: const EdgeInsets.only(top: AppSpace.sm),
            child: PrivateCircleBadge(
              serverMember: active?.e2eeServerMember == true,
              serverAssist: active?.serverAssist == true,
            ),
          ),
        for (final Widget n in _notices())
          Padding(padding: const EdgeInsets.only(top: AppSpace.s10), child: n),
      ],
    );
  }

  /// The circle switcher. Its dot follows the live roster.
  Widget _pill() {
    Widget pill(List<Member> ms) => ValueListenableBuilder<bool>(
          valueListenable: _circlesOpen,
          builder: (BuildContext _, bool open, __) => _CirclePill(
            name: widget.circleName,
            open: open,
            sharingPaused: widget.circleSharingPaused,
            pulse: familyPulse(ms, selfId: widget.selfId),
            onTap: _showCircles,
          ),
        );
    final ValueListenable<List<Member>>? live = widget.membersListenable;
    if (live == null) return pill(widget.members);
    return VisibleValueBuilder<List<Member>>(
      valueListenable: live,
      builder: (BuildContext _, List<Member> ms, __) => pill(ms),
    );
  }

  /// Life360-style speed chip over the map while the open person is driving.
  Widget _buildSpeedChip(BuildContext context, double h, double peek) {
    final Member? m = _personMember();
    if (m == null || m.movement != MovementType.car) {
      return const SizedBox.shrink();
    }
    return ValueListenableBuilder<double>(
      valueListenable: _extent,
      builder: (BuildContext context, double raw, _) => Positioned(
        right: AppSpace.lg,
        bottom: (raw < peek ? peek : raw) * h + AppSpace.md,
        child: LiveSpeedBuilder(
          member: m,
          builder: (BuildContext context, double? mps, UnitSystem u) {
            // The one driving rule: no chip for "Stopped", an unknown speed
            // or a car tag that no longer holds.
            final double? shown = m.drivingView(liveSpeedMps: mps).speedMps;
            if (shown == null) return const SizedBox.shrink();
            final DsColors c = DsColors.of(context);
            return DecoratedBox(
              key: const Key('person_speed_chip'),
              decoration: BoxDecoration(
                color: c.card,
                borderRadius: BorderRadius.circular(AppRadius.md),
                border: Border.all(color: c.borderStrong),
                boxShadow: kFloatShadow,
              ),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: AppSpace.md, vertical: AppSpace.s10),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: <Widget>[
                    Icon(OrbIcons.car, size: 20, color: c.textSecondary),
                    const SizedBox(width: AppSpace.sm),
                    Text(u.formatSpeed(shown), style: AppType.body.copyWith(color: c.text)),
                  ],
                ),
              ),
            );
          },
        ),
      ),
    );
  }

  Widget _buildFloating(BuildContext context, double h, double peek) {
    if (_selectedId != null) return const SizedBox.shrink();
    // The buttons are built once per tab rebuild and passed as the
    // builder's `child`, so a drag frame only repositions them.
    return ValueListenableBuilder<double>(
      valueListenable: _extent,
      child: _sideButtons(),
      builder: (BuildContext context, double raw, Widget? child) {
        // Before the first drag the sheet sits at its resting height.
        final double extent = raw == 0 ? (_isSolo ? _soloTarget : _rest) : math.max(raw, peek);
        final bool visible = extent < 0.62;
        return Positioned(
          right: AppSpace.lg,
          bottom: extent * h + AppSpace.md,
          child: IgnorePointer(
            ignoring: !visible,
            child: AnimatedOpacity(
              opacity: visible ? 1 : 0,
              duration: AppMotion.of(context, AppMotion.fast),
              child: child,
            ),
          ),
        );
      },
    );
  }

  /// Layers and recenter, just above the sheet at the right edge, so the map's centre and its
  /// people are never covered.
  Widget _sideButtons() => Column(
        key: const ValueKey<String>('map-side-buttons'),
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          DsMapButton(
            icon: widget.satellite ? OrbIcons.map : OrbIcons.layers,
            tooltip: widget.satellite ? 'Switch to standard map' : 'Switch to satellite',
            onPressed: widget.onToggleSatellite,
          ),
          const SizedBox(height: AppSpace.sm),
          DsMapButton(
            icon: OrbIcons.locate,
            tooltip: 'Center on my location',
            onPressed: widget.onLocate,
          ),
        ],
      );

  /// Check in, Share and SOS at the top of the sheet: on screen at every sheet height.
  Widget _quickActions() {
    Widget button(String label, VoidCallback? onPressed, {bool danger = false, String? semanticLabel}) => Expanded(
          child: DsPillButton(
            label: label,
            onPressed: onPressed,
            style: danger ? DsPillStyle.danger : DsPillStyle.tonal,
            height: 44,
            fontSize: 14,
            padding: AppSpace.sm,
            semanticLabel: semanticLabel,
          ),
        );
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: AppSpace.lg),
      child: Row(
        key: const ValueKey<String>('map-quick-actions'),
        children: <Widget>[
          button('Check in', widget.onCheckIn),
          if (widget.onOpenSharing != null) ...<Widget>[
            const SizedBox(width: AppSpace.sm),
            button('Share', widget.onOpenSharing, semanticLabel: 'Check in, pause sharing or share live location'),
          ],
          const SizedBox(width: AppSpace.sm),
          button('SOS', widget.onSos, danger: true, semanticLabel: 'Send an SOS to your circle'),
        ],
      ),
    );
  }

  Widget _buildSheetBody(
    BuildContext context,
    ScrollController sc, {
    bool handle = true,
    double topInset = 0,
  }) {
    if (_selectedId != null) {
      Widget panel(Member m) => PersonPanel(
            key: ValueKey<String>('person-panel-${m.id}'),
            member: m,
            controller: sc,
            selfId: widget.selfId,
            myPosition: _myPosition(),
            handle: handle,
            topInset: topInset,
            onMessage: _messageFor(m),
            alerts: widget.placeAlerts,
            weekly: widget.weeklyApi,
            dayLoader: widget.dayLoader,
            launcher: widget.uriLauncher,
            requestUpdate: widget.requestUpdate,
          );
      final ValueListenable<List<Member>>? live = widget.membersListenable;
      if (live != null) {
        return ValueListenableBuilder<List<Member>>(
          valueListenable: live,
          builder: (BuildContext _, List<Member> __, Widget? ___) {
            final Member? m = _personMember();
            if (m != null) return panel(m);
            _closeLater();
            return _peopleBody(context, sc, handle, topInset);
          },
        );
      }
      final Member? m = _personMember();
      if (m != null) return panel(m);
      _closeLater();
    }
    return _peopleBody(context, sc, handle, topInset);
  }

  Widget _peopleBody(
      BuildContext context, ScrollController sc, bool handle, double topInset) {
    return CustomScrollView(
      controller: sc,
      slivers: <Widget>[
        // Stays put while the list scrolls: SOS is always one tap away, and so is the handle.
        PinnedHeaderSliver(
          child: ColoredBox(
            color: DsColors.of(context).card,
            child: Column(
            children: <Widget>[
              if (handle) const DsDragHandle() else SizedBox(height: topInset),
              const SizedBox(height: 2),
              _quickActions(),
              const SizedBox(height: AppSpace.s10),
              DsSegmentedTabs(
                labels: const <String>['People', 'Places'],
                selected: _tab,
                onChanged: (int i) => setState(() => _tab = i),
                // As drawn: a little taller above the places than above the people.
                height: _tab == 0 ? 34 : 38,
                track: DsColors.of(context).nav,
                outlined: false,
              ),
            ],
          ),
          ),
        ),
        if (_tab == 0)
          ..._peopleSection(context)
        else
          ..._placesSlivers(context),
        SliverToBoxAdapter(
          child: SizedBox(
            height: MediaQuery.paddingOf(context).bottom + AppSpace.xl,
          ),
        ),
      ],
    );
  }

  /// The People slivers. With a live [LocationTabView.membersListenable] they
  /// sit behind a listener of their own, so roster updates rebuild nothing
  /// else in the tab.
  List<Widget> _peopleSection(BuildContext context) {
    final ValueListenable<List<Member>>? live = widget.membersListenable;
    if (live == null) return _peopleSlivers(context, widget.members);
    return <Widget>[
      VisibleValueBuilder<List<Member>>(
        valueListenable: live,
        builder: (BuildContext ctx, List<Member> ms, _) {
          PerfMonitor.instance.countBuild('PeopleList');
          return SliverMainAxisGroup(slivers: _peopleSlivers(ctx, ms));
        },
      ),
    ];
  }

  /// Person rows by member id. A row's widget is reused (and therefore NOT
  /// rebuilt) while its member instance and flags are unchanged, so a
  /// location frame for one person rebuilds one row, not the whole list.
  final Map<String, _RowMemo> _rows = <String, _RowMemo>{};

  Widget _personRow(Member m, bool last) {
    final bool self = m.id == widget.selfId;
    final bool paused = self && widget.sharingPaused;
    final _RowMemo? memo = _rows[m.id];
    if (memo != null &&
        identical(memo.member, m) &&
        memo.paused == paused &&
        memo.last == last) {
      return memo.widget;
    }
    final Widget w = _PersonRow(
      key: ValueKey<String>('person-${m.id}'),
      member: self && !m.isSelf ? m.copyWith(isSelf: true) : m,
      paused: paused,
      last: last,
      onTap: () => _select(m),
    );
    _rows[m.id] = _RowMemo(m, paused, last, w);
    return w;
  }

  List<Widget> _peopleSlivers(BuildContext context, List<Member> members) {
    if (widget.error != null && members.isEmpty) {
      // Compact on purpose: the retry must be visible at the sheet's peek.
      return <Widget>[
        SliverToBoxAdapter(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(AppSpace.lg, AppSpace.sm, AppSpace.lg, AppSpace.sm),
            child: DsOfflineBanner(
              message: widget.error!,
              onRetry: widget.onRetry,
            ),
          ),
        ),
      ];
    }
    if (widget.loading && members.isEmpty) {
      return const <Widget>[
        SliverToBoxAdapter(
          child: Padding(
            padding: EdgeInsets.all(AppSpace.xxl),
            child: Center(child: CircularProgressIndicator()),
          ),
        ),
      ];
    }
    if (!widget.hasFamily) {
      return <Widget>[
        SliverToBoxAdapter(
          child: DsEmptyState(
            icon: OrbIcons.people,
            title: 'You are not in a circle yet',
            message: 'Join with an invite code to see your people here.',
            actionLabel: 'Join a circle',
            onAction: widget.onJoinCircle,
          ),
        ),
      ];
    }
    final List<Member> ms = members;
    if (_rows.length > ms.length) {
      final Set<String> ids = <String>{for (final Member m in ms) m.id};
      _rows.removeWhere((String id, _) => !ids.contains(id));
    }
    return <Widget>[
      if (widget.error != null)
        SliverToBoxAdapter(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(AppSpace.lg, AppSpace.sm, AppSpace.lg, AppSpace.sm),
            child: DsOfflineBanner(
              message: widget.error!,
              onRetry: widget.onRetry,
            ),
          ),
        ),
      SliverList.builder(
        itemCount: ms.length,
        itemBuilder: (BuildContext ctx, int i) => _personRow(ms[i], i == ms.length - 1),
      ),
      SliverToBoxAdapter(
        child: ms.length <= 1 && widget.hasFamily
            ? InviteHeroCard(
                onSend: widget.onQuickInvite ??
                    () async => widget.onInvite?.call(),
                onShowCode: () => widget.onInvite?.call(),
              )
            // Below the last person's space: the resting sheet ends with the people.
            : Padding(
                padding: const EdgeInsets.only(top: AppSpace.xl),
                child: _SheetRow(
                  icon: OrbIcons.personAdd,
                  title: 'Add a person',
                  subtitle: 'Send an invite to this circle',
                  last: true,
                  onTap: widget.onInvite,
                ),
              ),
      ),
    ];
  }

  List<Widget> _placesSlivers(BuildContext context) {
    return <Widget>[
      SliverToBoxAdapter(
        child: FutureBuilder<List<Place>>(
          future: _places ??= widget.placesLoader(),
          builder: (BuildContext ctx, AsyncSnapshot<List<Place>> snap) {
            if (snap.connectionState != ConnectionState.done) {
              return const Padding(
                padding: EdgeInsets.all(AppSpace.xxl),
                child: Center(child: CircularProgressIndicator()),
              );
            }
            if (snap.hasError) {
              return DsErrorState(
                title: 'Could not load places',
                message: describeError(snap.error!).message,
                onRetry: _reloadPlaces,
              );
            }
            // Only this circle's places (and whole-family ones), as every
            // other member of the circle sees them.
            final List<Place> places = placesForScope(
              snap.data ?? const <Place>[],
              widget.selectedCircleId,
            );
            if (places.isEmpty) {
              return DsEmptyState(
                icon: OrbIcons.pin,
                title: 'No places yet',
                message:
                    'Add Home, School or Work to see who arrives and '
                    'leaves.',
                actionLabel: 'Add a place',
                onAction: widget.onOpenPlaces,
              );
            }
            return Column(
              children: <Widget>[
                for (final Place p in places)
                  _SheetRow(
                    icon: _placeGlyph(p),
                    title: p.name,
                    subtitle: p.address.isEmpty ? '${p.radiusLabel} radius' : p.address,
                    onTap: widget.onOpenPlaces,
                  ),
                _SheetRow(
                  icon: OrbIcons.pinAdd,
                  title: 'Manage places',
                  subtitle: 'Add or edit places',
                  last: true,
                  onTap: widget.onOpenPlaces,
                ),
              ],
            );
          },
        ),
      ),
    ];
  }
}

/// The icon of a saved place, in the app's own icon set.
IconData _placeGlyph(Place p) => switch (p.type) {
      'home' => OrbIcons.home,
      'work' => OrbIcons.briefcase,
      'school' => OrbIcons.school,
      'gym' => OrbIcons.gym,
      _ => p.icon.fontFamily == OrbIcons.pin.fontFamily ? p.icon : OrbIcons.pin,
    };

/// The 1 px line along the rounded top of the sheet.
class _SheetEdge extends CustomPainter {
  const _SheetEdge(this.color);

  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    const double r = AppRadius.xl;
    final Path outer = Path()
      ..addRRect(RRect.fromLTRBAndCorners(0, 0, size.width, size.height + r,
          topLeft: const Radius.circular(r), topRight: const Radius.circular(r)));
    final Path inner = Path()
      ..addRRect(RRect.fromLTRBAndCorners(0, 1, size.width, size.height + r,
          topLeft: const Radius.elliptical(r, r - 1), topRight: const Radius.elliptical(r, r - 1)));
    canvas.drawPath(Path.combine(PathOperation.difference, outer, inner), Paint()..color = color);
  }

  @override
  bool shouldRepaint(_SheetEdge old) => old.color != color;
}

/// Circle-switcher button: the circle's name and a chevron (up while the list is open). With a
/// single circle it still shows the name (and still opens the list so Create/Join is
/// reachable). A small amber dot in front of the name says that sharing is paused or that
/// someone's phone went quiet; a screen reader hears it in words (see [familyPulse]).
class _CirclePill extends StatelessWidget {
  const _CirclePill({
    required this.name,
    required this.onTap,
    this.open = false,
    this.sharingPaused = false,
    this.pulse,
  });

  final String name;
  final bool open;
  final bool sharingPaused;

  /// How everyone is doing; null keeps "Location sharing: on".
  final FamilyPulse? pulse;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final DsColors c = DsColors.of(context);
    final BorderRadius corners = BorderRadius.circular(AppRadius.md);
    final bool alert = sharingPaused || (pulse?.needsAttention ?? false);
    return DsTapTarget(
      child: Semantics(
        button: true,
        label: 'Circle: $name. '
            '${sharingPaused || pulse == null ? 'Location sharing: ${sharingPaused ? 'paused' : 'on'}' : pulse!.text}'
            '. Switch circle or open details',
        excludeSemantics: true,
        onTap: onTap,
        child: DecoratedBox(
          decoration: BoxDecoration(borderRadius: corners, boxShadow: kFloatShadow),
          child: Material(
            color: c.card,
            shape: RoundedRectangleBorder(borderRadius: corners, side: BorderSide(color: c.borderStrong)),
            child: InkWell(
              borderRadius: corners,
              onTap: onTap,
              child: ConstrainedBox(
                constraints: const BoxConstraints(minHeight: 44),
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 17, vertical: AppSpace.xs),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: <Widget>[
                      if (alert) ...<Widget>[
                        Container(
                          key: const Key('circle-pill-alert'),
                          width: 8,
                          height: 8,
                          decoration: BoxDecoration(color: c.warningAccent, shape: BoxShape.circle),
                        ),
                        const SizedBox(width: AppSpace.sm),
                      ],
                      Flexible(
                        child: Text(
                          name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: AppType.body.copyWith(color: c.text),
                        ),
                      ),
                      const SizedBox(width: AppSpace.sm),
                      Icon(open ? OrbIcons.chevronUp : OrbIcons.chevronDownW20, size: 16, color: c.text),
                    ],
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

class _RowMemo {
  const _RowMemo(this.member, this.paused, this.last, this.widget);
  final Member member;
  final bool paused;
  final bool last;
  final Widget widget;
}

/// Frame of every row in the sheet: the 16 dp gutter, a minimum height and the hairline that
/// starts and ends on the gutter.
class _RowFrame extends StatelessWidget {
  const _RowFrame({required this.minHeight, required this.last, required this.onTap, required this.child});

  final double minHeight;
  final bool last;
  final VoidCallback? onTap;
  final Widget child;

  @override
  Widget build(BuildContext context) => Column(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          MergeSemantics(
            child: Semantics(
              button: onTap != null,
              child: InkWell(
                onTap: onTap,
                child: ConstrainedBox(
                  constraints: BoxConstraints(minHeight: minHeight),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: AppSpace.lg, vertical: AppSpace.sm),
                    child: child,
                  ),
                ),
              ),
            ),
          ),
          if (!last)
            Divider(height: 1, indent: AppSpace.lg, endIndent: AppSpace.lg, color: DsColors.of(context).divider),
        ],
      );
}

/// A place, "Manage places" or "Add a person": 44 dp icon tile, title, one line, chevron.
class _SheetRow extends StatelessWidget {
  const _SheetRow({required this.icon, required this.title, required this.onTap, this.subtitle, this.last = false});

  final IconData icon;
  final String title;
  final String? subtitle;
  final bool last;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final DsColors c = DsColors.of(context);
    return _RowFrame(
      minHeight: 68,
      last: last,
      onTap: onTap,
      child: Row(
        children: <Widget>[
          DsIconTile(icon, size: 44, color: c.accentInk),
          const SizedBox(width: AppSpace.md),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                Text(title, style: AppType.body.copyWith(height: AppType.normalLine, color: c.text)),
                if (subtitle != null)
                  Text(subtitle!, style: AppType.helper.copyWith(height: AppType.normalLine, color: c.muted)),
              ],
            ),
          ),
          const SizedBox(width: AppSpace.md),
          Icon(OrbIcons.chevronRight, size: 16, color: c.faint),
        ],
      ),
    );
  }
}

class _PersonRow extends StatelessWidget {
  const _PersonRow({
    super.key,
    required this.member,
    required this.paused,
    required this.last,
    required this.onTap,
  });

  final Member member;
  final bool paused;
  final bool last;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    PerfMonitor.instance.countBuild('PersonRow');
    // A driving member's speed text follows the live fix; everyone else's
    // row has nothing live in it.
    if (member.movement != MovementType.car) return _row(context, null, UnitSystem.imperial);
    return LiveSpeedBuilder(
      member: member,
      builder: (BuildContext ctx, double? mps, UnitSystem units) => _row(ctx, mps, units),
    );
  }

  Widget _row(BuildContext context, double? mps, UnitSystem units) {
    final DsColors c = DsColors.of(context);
    final PersonLines lines = personLines(member, sharingPaused: paused, speedMps: mps, units: units);
    return _RowFrame(
      minHeight: 72,
      last: last,
      onTap: onTap,
      child: Row(
        children: <Widget>[
          StatusAvatar(member: member, size: 44, plain: true, fontSize: 16),
          const SizedBox(width: AppSpace.md),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                Text(member.displayName, style: AppType.body.copyWith(height: AppType.normalLine, color: c.text)),
                Text(
                  lines.main,
                  style: AppType.secondary.copyWith(height: AppType.normalLine, color: c.textSecondary),
                ),
                if (lines.detail != null)
                  Text(lines.detail!, style: AppType.helper.copyWith(height: AppType.normalLine, color: c.muted)),
              ],
            ),
          ),
          const SizedBox(width: AppSpace.md),
          _RowEnd(member: member),
        ],
      ),
    );
  }
}

/// Battery level over the age of the last report. A low battery is red, a charging phone has a
/// bolt.
class _RowEnd extends StatelessWidget {
  const _RowEnd({required this.member});

  final Member member;

  @override
  Widget build(BuildContext context) {
    final DsColors c = DsColors.of(context);
    final TextStyle style = AppType.helper.copyWith(height: AppType.normalLine, color: c.muted);
    final int pct = member.batteryPercent;
    final bool charging = member.showsCharging;
    final bool low = pct > 0 && pct <= 20 && !charging;
    final DateTime? seen = member.lastSeen;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.end,
      mainAxisSize: MainAxisSize.min,
      children: <Widget>[
        if (pct > 0)
          Row(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              if (charging || low) ...<Widget>[
                Icon(
                  charging ? OrbIcons.bolt : OrbIcons.batteryLow,
                  key: charging ? const Key('person_row_charging') : null,
                  size: 12,
                  color: charging ? c.success : c.dangerLink,
                ),
                const SizedBox(width: AppSpace.xxs),
              ],
              Text(
                '$pct%',
                semanticsLabel: 'Battery $pct%${charging ? ', charging' : low ? ', low' : ''}',
                style: low ? style.copyWith(fontWeight: FontWeight.w600, color: c.dangerLink) : style,
              ),
            ],
          ),
        if (seen != null)
          MinuteBuilder(
            builder: (BuildContext _, DateTime now) {
              final String ago = agoLabel(seen, now);
              return Text(ago, semanticsLabel: 'Updated $ago', style: style);
            },
          ),
      ],
    );
  }
}
