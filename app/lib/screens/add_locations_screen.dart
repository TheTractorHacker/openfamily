import 'package:flutter/material.dart';

import '../models/place.dart';
import '../services/circle_service.dart';
import '../services/geofence_service.dart';
import '../services/place_service.dart';
import '../theme/app_theme.dart';
import '../widgets/ds/ds.dart';
import '../widgets/onboarding_ui.dart';
import 'app_shell.dart';
import 'place_picker_screen.dart';
import '../services/error_copy.dart';

/// Onboarding step: add home/work/school places to the map (shared with all
/// family members), then land on the map.
///
/// Each place opens a real map picker that captures a lat/lon, address, and
/// radius — producing actual [Place] data, not a decorative toggle.
class AddLocationsScreen extends StatefulWidget {
  const AddLocationsScreen({super.key, this.circleName, this.step});

  final String? circleName;

  /// Onboarding step number (6 of 6). Null when reached outside onboarding.
  final int? step;

  @override
  State<AddLocationsScreen> createState() => _AddLocationsScreenState();
}

/// A preset place the user can add to the map.
class _PlacePreset {
  const _PlacePreset({
    required this.id,
    required this.icon,
    required this.tile,
    required this.name,
    required this.subtitle,
  });

  final String id;

  /// Stored with the place and shown by the map picker.
  final IconData icon;

  /// Drawn in this list.
  final IconData tile;
  final String name;
  final String subtitle;
}

/// Maps a preset id to the backend place type.
String _typeForPresetId(String id) {
  switch (id) {
    case 'home':
      return 'home';
    case 'work':
      return 'work';
    case 'school':
      return 'school';
    case 'gym':
      return 'gym';
    default:
      return 'custom';
  }
}

class _AddLocationsScreenState extends State<AddLocationsScreen> {
  static const List<_PlacePreset> _presets = [
    _PlacePreset(
      id: 'home',
      icon: Icons.home,
      tile: OrbIcons.home,
      name: 'Home',
      subtitle: 'Where you live',
    ),
    _PlacePreset(
      id: 'work',
      icon: Icons.business_center,
      tile: OrbIcons.briefcase,
      name: 'Work',
      subtitle: 'Where you work',
    ),
    _PlacePreset(
      id: 'school',
      icon: Icons.school,
      tile: OrbIcons.school,
      name: 'School',
      subtitle: 'Where the kids go to school',
    ),
    _PlacePreset(
      id: 'gym',
      icon: Icons.fitness_center,
      tile: OrbIcons.gym,
      name: 'Gym',
      subtitle: 'Where you work out',
    ),
  ];

  /// Preset id → the real [Place] the user captured.
  final Map<String, Place> _places = <String, Place>{};

  /// Custom (non-preset) places the user added, in insertion order.
  final List<Place> _customPlaces = <Place>[];

  /// Re-entry guard so a double-tap on "Continue" doesn't fire concurrent POSTs.
  bool _finishing = false;

  /// Local ids of places already created on the backend, so a retry skips them
  /// (the backend's overlap check would reject duplicate submissions).
  final Set<String> _createdPlaceIds = <String>{};

  Future<void> _addPlace(_PlacePreset preset) async {
    final Place? place = await Navigator.of(context).push<Place>(
      MaterialPageRoute<Place>(
        builder: (_) => PlacePickerScreen(
          placeName: preset.name,
          icon: preset.icon,
          type: _typeForPresetId(preset.id),
          initial: _places[preset.id],
        ),
      ),
    );
    if (place != null && mounted) {
      setState(() => _places[preset.id] = place);
    }
  }

  /// Toggles the arrive/leave notification (bell) for a captured place.
  void _toggleAlerts(_PlacePreset preset) {
    final Place? place = _places[preset.id];
    if (place == null) return;
    setState(() {
      _places[preset.id] = place.copyWith(alertsOn: !place.alertsOn);
    });
  }

  /// Adds a custom (non-preset) place: prompt for a name, then open the map
  /// picker with that name and a generic pin icon.
  Future<void> _addCustomPlace() async {
    final String? name = await _promptForPlaceName();
    if (name == null || name.trim().isEmpty || !mounted) return;
    final Place? place = await Navigator.of(context).push<Place>(
      MaterialPageRoute<Place>(
        builder: (_) => PlacePickerScreen(
          placeName: name.trim(),
          icon: Icons.place,
        ),
      ),
    );
    if (place != null && mounted) {
      setState(() => _customPlaces.add(place));
    }
  }

  /// Prompts for a custom place name; returns `null` when cancelled.
  ///
  /// Uses a captured local (no [TextEditingController]) so we don't dispose a
  /// controller while the dialog's exit transition is still running.
  Future<String?> _promptForPlaceName() async {
    String name = '';
    return showDsDialog<String>(
      context,
      builder: (BuildContext context) => DsDialog(
        title: 'Name your place',
        actions: <Widget>[
          DsButton(label: 'Next', onPressed: () => Navigator.of(context).pop(name)),
          DsButton.secondary(label: 'Cancel', onPressed: () => Navigator.of(context).pop()),
        ],
        children: <Widget>[
          DsTextField(
            label: 'Place name',
            hint: 'e.g. Grandma\'s house',
            autofocus: true,
            textCapitalization: TextCapitalization.words,
            onChanged: (String value) => name = value,
          ),
        ],
      ),
    );
  }

  /// Toggles the arrive/leave notification (bell) for a custom place.
  void _toggleCustomAlerts(int index) {
    final Place place = _customPlaces[index];
    setState(() {
      _customPlaces[index] = place.copyWith(alertsOn: !place.alertsOn);
    });
  }

  /// Re-opens the picker to edit a custom place.
  Future<void> _editCustomPlace(int index) async {
    final Place? updated = await Navigator.of(context).push<Place>(
      MaterialPageRoute<Place>(
        builder: (_) => PlacePickerScreen(
          placeName: _customPlaces[index].name,
          icon: _customPlaces[index].icon,
          initial: _customPlaces[index],
        ),
      ),
    );
    if (updated != null && mounted) {
      setState(() => _customPlaces[index] = updated);
    }
  }

  Future<void> _finish() async {
    if (_finishing) return;
    setState(() => _finishing = true);
    final List<Place> all = <Place>[
      ..._places.values,
      ..._customPlaces,
    ];
    var failed = false;
    String? callerUserId;
    var idAsked = false;
    for (final Place place in all) {
      if (_createdPlaceIds.contains(place.id)) continue;
      try {
        final Place created = await PlaceService.createPlace(
          name: place.name,
          type: place.type,
          lat: place.position.latitude,
          lon: place.position.longitude,
          radiusMeters: place.radiusMeters,
          address: place.address,
          circleId: place.circleId,
        );
        _createdPlaceIds.add(place.id);
        if (place.alertsOn) {
          if (!idAsked) {
            // From the account, not the family: people who joined a circle by invite have no family.
            try {
              callerUserId = await CircleService.instance.myUserId();
            } catch (_) {
              callerUserId = null;
            }
            idAsked = true;
          }
          if (callerUserId != null && callerUserId.isNotEmpty) {
            try {
              await GeofenceService.createGeofence(
                placeId: created.id,
                userId: callerUserId,
                enterNotify: true,
                exitNotify: true,
              );
            } catch (e) {
              if (!mounted) return;
              ScaffoldMessenger.of(context).showSnackBar(
                SnackBar(
                  content: Text(
                    'Saved "${place.name}" but couldn\'t enable alerts. '
                    '${_errorMessage(e)}',
                  ),
                ),
              );
            }
          } else if (mounted) {
            ScaffoldMessenger.of(context).showSnackBar(
              SnackBar(
                content: Text(
                  'Saved "${place.name}" but couldn\'t enable alerts. '
                  'You can toggle them later in Places.',
                ),
              ),
            );
          }
        }
      } catch (e) {
        failed = true;
        if (!mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Couldn\'t save "${place.name}". ${_errorMessage(e)}'),
          ),
        );
      }
    }
    if (!mounted) return;
    if (failed) {
      setState(() => _finishing = false);
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Some places couldn\'t be saved. Try again.'),
        ),
      );
      return;
    }
    // Onboarding is complete; MapScreen starts background location reporting
    // once it is shown (and the app is in the foreground).
    Navigator.of(context).pushAndRemoveUntil(
      MaterialPageRoute<void>(builder: (_) => const AppShell()),
      (route) => false,
    );
  }

  String _errorMessage(Object e) {
    return describeError(e).message;
  }

  @override
  Widget build(BuildContext context) {
    return DsScreen(
      title: 'Add locations',
      showBack: false,
      step: widget.step,
      totalSteps: widget.step == null ? null : 6,
      topGap: 16,
      actions: <Widget>[
        DsBusyButton(label: 'Continue', busy: _finishing, onPressed: _finish),
        DsButton.secondary(label: 'Skip for now', onPressed: _finishing ? null : _finish),
      ],
      children: <Widget>[
        const DsTitle('Add places to your map'),
        const DsParagraph('Places are shared with all circle members, so everyone '
            'gets arrival and departure alerts.'),
        DsRowGroup(
          metrics: DsRowMetrics.event,
          children: <Widget>[
            for (final _PlacePreset preset in _presets)
              _PlaceRow(
                icon: preset.tile,
                name: preset.name,
                emptyHint: preset.subtitle,
                place: _places[preset.id],
                onOpen: () => _addPlace(preset),
                onToggleAlerts: () => _toggleAlerts(preset),
              ),
            for (int i = 0; i < _customPlaces.length; i++)
              _PlaceRow(
                icon: OrbIcons.pin,
                name: _customPlaces[i].name,
                emptyHint: '',
                place: _customPlaces[i],
                onOpen: () => _editCustomPlace(i),
                onToggleAlerts: () => _toggleCustomAlerts(i),
              ),
            TileRow(
              icon: OrbIcons.plus,
              title: 'Add a custom place',
              subtitle: 'Any other place, e.g. Grandma\'s house',
              chevron: true,
              onTap: _addCustomPlace,
            ),
          ],
        ),
      ],
    );
  }
}

/// One place row. Before it is added it offers an "Add" button; once added it
/// shows "Added" with the captured address and radius, and a bell toggle for
/// arrive/leave alerts (state also spelled out in words). Tapping the row
/// opens the picker to add or edit.
class _PlaceRow extends StatelessWidget {
  const _PlaceRow({
    required this.icon,
    required this.name,
    required this.emptyHint,
    required this.place,
    required this.onOpen,
    required this.onToggleAlerts,
  });

  final IconData icon;
  final String name;
  final String emptyHint;
  final Place? place;
  final VoidCallback onOpen;
  final VoidCallback onToggleAlerts;

  @override
  Widget build(BuildContext context) {
    final DsColors c = DsColors.of(context);
    final Place? p = place;
    return TileRow(
      icon: p == null ? icon : OrbIcons.check,
      done: p != null,
      minHeight: p == null ? 63 : 71,
      title: name,
      subtitle: p == null
          ? emptyHint
          : 'Added \u00B7 ${p.address} \u00B7 ${p.radiusLabel}\n'
              'Arrive and leave alerts ${p.alertsOn ? 'on' : 'off'}',
      onTap: onOpen,
      trailing: p == null
          ? DsButton.small(label: 'Add', padding: AppSpace.lg, onPressed: onOpen, semanticLabel: 'Add $name')
          : DsIconButton(
              icon: p.alertsOn ? OrbIcons.bell : OrbIcons.bellOff,
              color: p.alertsOn ? c.accentInk : c.muted,
              borderColor: c.borderStrong,
              tooltip: p.alertsOn ? 'Turn off alerts for $name' : 'Turn on alerts for $name',
              onPressed: onToggleAlerts,
            ),
    );
  }
}
