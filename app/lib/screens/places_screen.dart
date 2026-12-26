import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';

import '../models/member.dart';
import '../models/place.dart';
import '../services/api_client.dart';
import '../services/family_service.dart';
import '../services/geofence_service.dart';
import '../services/place_service.dart';
import '../theme/app_theme.dart';
import '../widgets/drive_kit.dart';
import '../widgets/ds/ds.dart';
import '../widgets/openfamily_map_layers.dart';
import 'place_picker_screen.dart';

/// What [PlacesScreen] needs to render: the places (with `alertsOn` set), and
/// who is looking.
class PlacesSnapshot {
  const PlacesSnapshot({
    required this.places,
    this.role = 'member',
    this.userId = '',
    this.members = const <Member>[],
  });

  final List<Place> places;

  /// For "Alex is here" under a place.
  final List<Member> members;
  final String role;
  final String userId;
}

/// The Places / geofences list screen. Lists saved Places with their radius
/// and an arrive/leave alert toggle, and lets the user add a new Place.
class PlacesScreen extends StatefulWidget {
  const PlacesScreen({
    super.key,
    this.loader,
    this.updater,
    this.deleter,
    this.unsharedLoader,
    this.sharer,
    this.tileProvider,
  });

  /// Overrides the base-map tiles (tests and pictures).
  final TileProvider? tileProvider;

  /// Replaces the network load (tests and screenshots). Returns the places
  /// with their alert state already applied, plus the caller's role and id.
  final Future<PlacesSnapshot> Function()? loader;

  /// Replaces the PATCH call (tests). Receives the place with its edited
  /// values and returns what the server saved.
  final Future<Place> Function(Place edited)? updater;

  /// Replaces the DELETE call (tests).
  final Future<void> Function(String placeId)? deleter;

  /// Replaces [PlaceService.circlesToShare] (tests): Private circles whose
  /// places on this phone the other members cannot read yet.
  final Future<Set<String>> Function()? unsharedLoader;

  /// Replaces [PlaceService.sharePlacesWithCircle] (tests).
  final Future<int> Function(String circleId)? sharer;

  @override
  State<PlacesScreen> createState() => _PlacesScreenState();
}

class _PlacesScreenState extends State<PlacesScreen> {
  final FamilyService _familyService = FamilyService();

  List<Place>? _places;
  List<Member> _members = const <Member>[];

  /// Moves on with every change, so an open place sheet redraws too.
  final ValueNotifier<int> _changes = ValueNotifier<int>(0);
  String? _error;
  String _role = 'member';
  String _userId = '';

  /// True while a geofence create/delete is in flight, to disable the toggle.
  bool _toggling = false;

  /// Why the last alert switch did not work; said in the place's sheet, which covers snack bars.
  String? _alertError;
  bool _sheetOpen = false;

  /// Private circles whose places on this phone the others cannot read yet.
  Set<String> _unshared = <String>{};

  /// The circle whose places are being shared right now.
  String? _sharing;

  /// Whether the caller can manage places (add/delete). Children cannot.
  bool get _canManage => _role != 'child';

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() {
      _places = null;
      _error = null;
    });
    try {
      final Future<PlacesSnapshot> Function()? custom = widget.loader;
      if (custom != null) {
        final PlacesSnapshot snap = await custom();
        if (!mounted) return;
        setState(() {
          _role = snap.role;
          _userId = snap.userId;
          _members = snap.members;
          _places = List<Place>.of(snap.places);
        });
        await _loadUnshared();
        return;
      }
      final List<dynamic> results = await Future.wait<dynamic>([
        _familyService.fetchFamilyOrSelf(),
        PlaceService.fetchPlaces(force: true),
        GeofenceService.fetchGeofences(),
      ]);
      final FamilyInfo family = results[0] as FamilyInfo;
      final List<Place> places = results[1] as List<Place>;
      final List<Geofence> geofences = results[2] as List<Geofence>;
      if (!mounted) return;
      setState(() {
        _role = family.role;
        _userId = family.userId;
        _places = _applyGeofences(places, geofences);
      });
      unawaited(_loadMembers());
      await _loadUnshared();
    } catch (e) {
      if (!mounted) return;
      setState(() => _error = _errorMessage(e));
    }
  }

  /// Who is where is an extra: the list works without it.
  Future<void> _loadMembers() async {
    try {
      final List<Member> m = await _familyService.fetchMembers();
      if (mounted) setState(() => _members = m);
    } catch (_) {}
  }

  @override
  void setState(VoidCallback fn) {
    super.setState(fn);
    _changes.value++;
  }

  @override
  void dispose() {
    _changes.dispose();
    super.dispose();
  }

  Future<void> _loadUnshared() async {
    Set<String> s = <String>{};
    try {
      // A custom loader (tests, screenshots) without its own answer: nothing to share.
      s = await (widget.unsharedLoader ??
          (widget.loader != null
              ? () async => <String>{}
              : PlaceService.circlesToShare))();
    } catch (_) {}
    if (!mounted) return;
    setState(() => _unshared = s);
  }

  String _circleLabel(String circleId) {
    for (final Place p in _places ?? const <Place>[]) {
      if (p.circleId == circleId && (p.circleName ?? '').isNotEmpty) {
        return p.circleName!;
      }
    }
    return 'the circle';
  }

  /// "Share places with the circle": seals this phone's places of [circleId]
  /// again under the circle's current key, so every member's phone can read them.
  Future<void> _sharePlaces(String circleId) async {
    if (_sharing != null) return;
    setState(() => _sharing = circleId);
    String msg;
    try {
      final int n =
          await (widget.sharer ?? PlaceService.sharePlacesWithCircle)(circleId);
      msg = n == 0
          ? 'There were no places to share.'
          : '$n ${n == 1 ? 'place was' : 'places were'} shared with '
              '${_circleLabel(circleId)}. They appear on the other members\' '
              'phones the next time those phones open Orbitly.';
    } catch (_) {
      msg = 'Places could not be shared yet: this phone does not have the '
          'circle\'s current key. Open the circle\'s Encryption keys, then try '
          'again.';
    }
    if (!mounted) return;
    setState(() => _sharing = null);
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg)));
    await _loadUnshared();
  }

  /// Marks each place's [Place.alertsOn] from the geofences that belong to the
  /// caller (or are family-wide, i.e. `user_id == null`).
  List<Place> _applyGeofences(List<Place> places, List<Geofence> geofences) {
    return places.map((Place p) {
      Geofence? match;
      for (final Geofence g in geofences) {
        if (g.placeId == p.id && (g.userId == null || g.userId == _userId)) {
          match = g;
          break;
        }
      }
      if (match == null) {
        return p.copyWith(alertsOn: false, geofenceId: Place.clearGeofence);
      }
      return p.copyWith(alertsOn: true, geofenceId: match.id);
    }).toList();
  }

  String _errorMessage(Object e) {
    if (e is ApiException) return e.message;
    return 'Couldn\'t load places. Please try again.';
  }

  /// A sentence for a failed edit/delete: permission, vanished place, clash
  /// with another place, offline, or the server's own text.
  String _changeError(Object e, String verb) {
    if (e is ApiException) {
      switch (e.status) {
        case 403:
          return 'You can\'t $verb this place. Only the person who added it '
              '(or a family admin) can.';
        case 404:
          return 'This place no longer exists. The list was refreshed.';
        case 409:
          return 'This place was changed by someone else. The list was '
              'refreshed: try again.';
        case 0:
          return '${e.message} Your change was not saved.';
        default:
          return e.message;
      }
    }
    return 'Couldn\'t $verb this place. Please try again.';
  }

  bool _refreshNeeded(Object e) =>
      e is ApiException && (e.status == 404 || e.status == 409);

  bool _editing = false;

  /// Opens the picker pre-filled with [place]; on save, updates optimistically
  /// and rolls back if the server refuses.
  Future<void> _editPlace(Place place) async {
    if (_editing) return;
    final Place? edited = await Navigator.of(context).push<Place>(
      MaterialPageRoute<Place>(
        builder: (_) => PlacePickerScreen(
          placeName: place.name,
          icon: place.icon,
          type: place.type,
          initial: place,
        ),
      ),
    );
    if (edited == null || !mounted) return;
    final List<Place> before = List<Place>.of(_places ?? const <Place>[]);
    final int index = before.indexWhere((Place p) => p.id == place.id);
    if (index < 0) return;
    // Alerts belong to the geofence, not the picker: keep them as they were.
    final Place optimistic = edited.copyWith(
      alertsOn: place.alertsOn,
      geofenceId: place.geofenceId ?? Place.clearGeofence,
    );
    setState(() {
      _editing = true;
      _places = <Place>[...before]..[index] = optimistic;
    });
    try {
      final Place saved = await (widget.updater ??
          (Place p) => PlaceService.updatePlace(
                p.id,
                name: p.name,
                type: p.type,
                lat: p.position.latitude,
                lon: p.position.longitude,
                radiusMeters: p.radiusMeters,
                address: p.address,
                setCircle: true,
                circleId: p.circleId,
              ))(optimistic);
      if (!mounted) return;
      setState(() {
        final List<Place> now = List<Place>.of(_places ?? before);
        final int i = now.indexWhere((Place p) => p.id == place.id);
        if (i >= 0) {
          now[i] = saved.copyWith(
            icon: Place.iconForType(saved.type),
            alertsOn: place.alertsOn,
            geofenceId: place.geofenceId ?? Place.clearGeofence,
          );
        }
        _places = now;
      });
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Place updated')),
      );
    } catch (e) {
      if (!mounted) return;
      setState(() => _places = before); // roll back
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(_changeError(e, 'edit'))),
      );
      if (_refreshNeeded(e)) _load();
    } finally {
      if (mounted) {
        setState(() => _editing = false);
      } else {
        _editing = false;
      }
    }
  }

  Future<void> _addPlace() async {
    final Place? picked = await Navigator.of(context).push<Place>(
      MaterialPageRoute<Place>(
        builder: (_) => const PlacePickerScreen(
          placeName: '',
          icon: Icons.place_outlined,
        ),
      ),
    );
    if (picked == null || !mounted) return;
    try {
      final Place created = await PlaceService.createPlace(
        name: picked.name,
        type: picked.type,
        lat: picked.position.latitude,
        lon: picked.position.longitude,
        radiusMeters: picked.radiusMeters,
        address: picked.address,
        circleId: picked.circleId,
      );
      if (!mounted) return;
      setState(() => _places = <Place>[...?_places, created]);
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(_errorMessage(e))),
      );
    }
  }

  Future<void> _deletePlace(Place place) async {
    final bool confirmed = await showDsConfirm(
      context,
      title: 'Delete place?',
      message: 'Remove "${place.name}" from your family\'s places?',
      confirmLabel: 'Delete',
      destructive: true,
    );
    if (!confirmed || !mounted) return;
    try {
      await (widget.deleter ?? PlaceService.deletePlace)(place.id);
      if (!mounted) return;
      setState(() {
        _places = _places!.where((Place p) => p.id != place.id).toList();
      });
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(_changeError(e, 'delete'))),
      );
      if (_refreshNeeded(e)) _load();
    }
  }

  Future<void> _toggleAlerts(int index) async {
    if (_toggling) return;
    final List<Place> places = _places!;
    final Place place = places[index];
    final bool turningOn = !place.alertsOn;

    // Optimistically flip the toggle; revert on failure.
    setState(() {
      _toggling = true;
      _alertError = null;
      places[index] = place.copyWith(alertsOn: turningOn);
    });

    try {
      if (turningOn) {
        final Geofence geofence = await GeofenceService.createGeofence(
          placeId: place.id,
          userId: _userId.isEmpty ? null : _userId,
          enterNotify: true,
          exitNotify: true,
        );
        if (!mounted) return;
        setState(() {
          places[index] = places[index].copyWith(geofenceId: geofence.id);
        });
      } else {
        final String? geofenceId = place.geofenceId;
        if (geofenceId != null) {
          await GeofenceService.deleteGeofence(geofenceId);
        }
        if (!mounted) return;
        setState(() {
          places[index] = places[index].copyWith(
            geofenceId: Place.clearGeofence,
          );
        });
      }
    } catch (e) {
      if (!mounted) return;
      final String why = e is ApiException ? e.message : 'Couldn\'t change the alerts. Please try again.';
      setState(() {
        places[index] = place; // revert
        if (_sheetOpen) _alertError = why;
      });
      if (!_sheetOpen) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(why)));
      }
    } finally {
      if (mounted) {
        setState(() => _toggling = false);
      } else {
        _toggling = false;
      }
    }
  }

  /// Who is inside [p] right now, in words: "Alex is here", "Alex and Sam are here".
  String? _whoIsHere(Place p) {
    final List<String> names = <String>[
      for (final Member m in _members)
        if ((m.placePresence?.isAt ?? false) && m.placePresence!.placeId == p.id) m.name,
    ];
    return switch (names.length) {
      0 => null,
      1 => '${names[0]} is here',
      2 => '${names[0]} and ${names[1]} are here',
      _ => '${names[0]}, ${names[1]} and ${names.length - 2} more are here',
    };
  }

  /// Everything there is to do with one place besides editing it: the alert switch, and delete.
  Future<void> _openPlace(String id) async {
    _alertError = null;
    _sheetOpen = true;
    await showDsSheet<void>(
        context,
        builder: (BuildContext sheet) => ValueListenableBuilder<int>(
          valueListenable: _changes,
          builder: (BuildContext _, int __, Widget? ___) {
            final int i = _places?.indexWhere((Place p) => p.id == id) ?? -1;
            if (i < 0) return const DsSheet(title: 'Place');
            final Place place = _places![i];
            void then(VoidCallback action) {
              Navigator.of(sheet).pop();
              action();
            }

            return DsSheet(
              title: place.name,
              subtitle: place.address.isEmpty ? place.radiusLabel : '${place.address} · ${place.radiusLabel}',
              children: <Widget>[
                DsRowGroup(
                  nested: true,
                  children: <Widget>[
                    DsToggleRow(
                      icon: place.alertsOn ? OrbIcons.bell : OrbIcons.bellOff,
                      title: 'Arrival and departure alerts',
                      subtitle: 'Get a notification when someone arrives or leaves',
                      value: place.alertsOn,
                      onChanged: _toggling ? null : (_) => _toggleAlerts(i),
                    ),
                    DsListRow(
                      leading: DsListRow.iconTile(context, OrbIcons.pencil),
                      title: 'Edit place',
                      subtitle: 'Name, address, radius and who it is shared with',
                      chevron: true,
                      onTap: () => then(() => _editPlace(place)),
                    ),
                  ],
                ),
                if (_alertError != null) DsMessage(_alertError!, topGap: 0),
                DsPillButton(
                  label: 'Delete place',
                  icon: OrbIcons.trash,
                  style: DsPillStyle.dangerOutline,
                  onPressed: () => then(() => _deletePlace(place)),
                ),
              ],
            );
          },
        ),
      );
    _sheetOpen = false;
  }

  @override
  Widget build(BuildContext context) {
    final DsColors c = DsColors.of(context);
    final List<Place>? places = _places;
    return DsScreen(
      title: 'Places',
      backSize: 46,
      actions: <Widget>[
        if (_canManage && _error == null && places != null)
          DsPillButton(label: 'Add a place', height: 52, onPressed: _addPlace),
      ],
      children: <Widget>[
        Para(
          'Get a notification when someone in your circle arrives or leaves.',
          style: inter(14, line: 1.5, color: c.muted),
        ),
        const DsGap(AppSpace.lg),
        if (_error != null)
          DsErrorState(
            icon: OrbIcons.cloudOff,
            title: 'Could not load places',
            message: _error!,
            onRetry: _load,
          )
        else if (places == null)
          Semantics(label: 'Loading places', child: const DsSkeletonList(rows: 4))
        else if (places.isEmpty)
          const QuietEmpty(
            icon: OrbIcons.pin,
            title: 'No places yet',
            message: 'Add one to start getting arrival and departure alerts.',
          )
        else ...<Widget>[
          for (final String id in _unshared) ...<Widget>[
            DsNotice(
              live: true,
              message: 'Other members of ${_circleLabel(id)} may not see these places. The circle '
                  'is end-to-end encrypted and its key changed after the places were '
                  'shared (for example when a phone joined or was replaced), so phones '
                  'that joined since cannot open them. Share them again to fix it.',
            ),
            // The fix sits right under the problem.
            _ShareCard(
              subtitle: 'Off for ${_circleLabel(id)}: only this phone can read them',
              value: false,
              busy: _sharing == id,
              onChanged: _sharing == null ? () => _sharePlaces(id) : null,
            ),
          ],
          for (int i = 0; i < places.length; i++)
            _PlaceCard(
              key: ValueKey<String>('place-${places[i].id}'),
              place: places[i],
              here: _whoIsHere(places[i]),
              notShared: places[i].circleId != null &&
                  _unshared.contains(places[i].circleId),
              tileProvider: widget.tileProvider,
              onOpen: _canManage ? () => _openPlace(places[i].id) : null,
              onEdit: _canManage ? () => _editPlace(places[i]) : null,
            ),
          if (_unshared.isEmpty)
            _ShareCard(
              subtitle: places.any((Place p) => p.circleId != null)
                  ? 'Everyone a place is shared with sees it'
                  : 'Everyone sees the same list',
              value: true,
              onChanged: () => ScaffoldMessenger.of(context).showSnackBar(
                const SnackBar(
                  content: Text(
                    'Your places are shared. To keep one to fewer people, edit it and change "Share with".',
                  ),
                ),
              ),
            ),
        ],
      ],
    );
  }
}

/// "Share places with the circle": on while everyone can read the list, off when a Private
/// circle's key moved on and this phone has to share its places again.
class _ShareCard extends StatelessWidget {
  const _ShareCard({
    required this.subtitle,
    required this.value,
    required this.onChanged,
    this.busy = false,
  });

  final String subtitle;
  final bool value;
  final bool busy;
  final VoidCallback? onChanged;

  @override
  Widget build(BuildContext context) {
    final DsColors c = DsColors.of(context);
    return MergeSemantics(
      child: DsCard(
        onTap: onChanged,
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
        child: Row(
          children: <Widget>[
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Text(
                    'Share places with the circle',
                    style: inter(14, weight: FontWeight.w600, color: c.text),
                  ),
                  Text(subtitle, style: inter(12, color: c.muted)),
                ],
              ),
            ),
            const SizedBox(width: AppSpace.md),
            if (busy)
              SizedBox.square(
                dimension: 28,
                child: Padding(
                  padding: const EdgeInsets.all(AppSpace.xs),
                  child: CircularProgressIndicator(strokeWidth: 2, color: c.accentInk),
                ),
              )
            else
              DsToggle(value: value, onChanged: onChanged == null ? null : (_) => onChanged!()),
          ],
        ),
      ),
    );
  }
}

/// A place as a small map with its alert area, its name and who is there. Tapping the card
/// opens its alerts and delete; "Edit" opens the picker.
class _PlaceCard extends StatelessWidget {
  const _PlaceCard({
    super.key,
    required this.place,
    required this.here,
    required this.onOpen,
    this.onEdit,
    this.notShared = false,
    this.tileProvider,
  });

  final Place place;
  final String? here;
  final VoidCallback? onOpen;
  final VoidCallback? onEdit;

  /// The place is on this phone only: the circle's members cannot read it yet.
  final bool notShared;
  final TileProvider? tileProvider;

  @override
  Widget build(BuildContext context) {
    final DsColors c = DsColors.of(context);
    final bool large = largeText(context, 1.4);
    final String where = <String>[
      place.address.isEmpty ? place.radiusLabel : place.address,
      if (here != null) here!,
    ].join(' · ');
    final String? sharedWith = place.circleId == null
        ? null
        : notShared
            ? 'Only on this phone: not shared with '
                '${place.circleName ?? 'the circle'} yet'
            : 'Shared with ${place.circleName ?? 'a circle'}';
    final TextStyle quiet = inter(13, color: c.muted);
    final Widget words = Semantics(
      container: true,
      button: onOpen != null,
      onTap: onOpen,
      label: <String>[
        place.name,
        where,
        'Alert area ${place.radiusLabel}',
        'Arrival and departure alerts ${place.alertsOn ? 'on' : 'off'}',
        if (sharedWith != null) sharedWith,
      ].join(', '),
      hint: onOpen == null ? null : 'Alerts and more',
      excludeSemantics: true,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Text(place.name, style: inter(16, weight: FontWeight.w600, color: c.text)),
          Text(where, style: quiet),
          // Said only when it is not what the page promises.
          if (!place.alertsOn) Text('Alerts are off', style: quiet),
          if (sharedWith != null)
            Text(sharedWith, style: notShared ? quiet.copyWith(color: c.warningText) : quiet),
        ],
      ),
    );
    final Widget? edit = onEdit == null
        ? null
        : Tooltip(
            message: 'Edit place',
            excludeFromSemantics: true,
            child: DsPillButton.small(
              label: 'Edit',
              semanticLabel: 'Edit ${place.name}',
              padding: 17,
              onPressed: onEdit,
            ),
          );
    return DsCard(
      clip: true,
      padding: EdgeInsets.zero,
      child: InkWell(
        excludeFromSemantics: true,
        onTap: onOpen,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            _PlaceMap(place: place, tileProvider: tileProvider),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
              child: large
                  ? Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: <Widget>[
                        words,
                        if (edit != null) ...<Widget>[const SizedBox(height: AppSpace.md), edit],
                      ],
                    )
                  : ConstrainedBox(
                      constraints: const BoxConstraints(minHeight: 44),
                      child: Row(
                        children: <Widget>[
                          Expanded(child: words),
                          if (edit != null) ...<Widget>[const SizedBox(width: AppSpace.md), edit],
                        ],
                      ),
                    ),
            ),
          ],
        ),
      ),
    );
  }
}

/// A still 104 dp map centred on the place, its alert area drawn to scale around it.
class _PlaceMap extends StatelessWidget {
  const _PlaceMap({required this.place, this.tileProvider});

  final Place place;
  final TileProvider? tileProvider;

  /// Drawn radius of the alert area: 34 dp for the usual 500 ft, up to 42 for the largest.
  static double _drawn(double meters) {
    final double t = math.log(meters.clamp(152.4, 3218.69) / 152.4) / math.log(3218.69 / 152.4);
    return 34 + 8 * t;
  }

  @override
  Widget build(BuildContext context) {
    final DsColors c = DsColors.of(context);
    final double r = _drawn(place.radiusMeters);
    final double lat = place.position.latitude.clamp(-80.0, 80.0);
    final double zoom = (math.log(156543.03392 * math.cos(lat * math.pi / 180) * r / place.radiusMeters) / math.ln2)
        .clamp(2.0, 18.0);
    final Color ink = place.type == 'home' ? c.accentInk : c.infoAccent;
    return Semantics(
      label: 'Map of ${place.name} with its alert area',
      child: ExcludeSemantics(
        child: IgnorePointer(
          child: SizedBox(
            height: 104,
            child: Stack(
              alignment: Alignment.center,
              children: <Widget>[
                FlutterMap(
                  // A moved place gets a new still map.
                  key: ValueKey<String>('${place.position} ${place.radiusMeters}'),
                  options: MapOptions(
                    backgroundColor: mapBackground(context),
                    initialCenter: place.position,
                    initialZoom: zoom,
                    interactionOptions: const InteractionOptions(flags: InteractiveFlag.none),
                  ),
                  children: <Widget>[OpenFamilyTileLayer(tileProvider: tileProvider)],
                ),
                Container(
                  width: r * 2 + 1,
                  height: r * 2 + 1,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: ink.withValues(alpha: 0.14),
                    border: Border.all(color: ink),
                  ),
                ),
                Container(
                  width: 14,
                  height: 14,
                  decoration: BoxDecoration(shape: BoxShape.circle, color: ink),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
