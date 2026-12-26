import 'package:flutter/material.dart';

import '../services/speed_units.dart';
import 'settings_parts.dart';

/// The one units setting: miles and mph, or kilometers and km/h, everywhere
/// the app shows a distance or speed. Defaults to miles.
class UnitsSettingTile extends StatefulWidget {
  const UnitsSettingTile({super.key});

  @override
  State<UnitsSettingTile> createState() => _UnitsSettingTileState();
}

class _UnitsSettingTileState extends State<UnitsSettingTile> {
  @override
  void initState() {
    super.initState();
    UnitPreferenceService.ensureLoaded();
  }

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<UnitSystem>(
      valueListenable: UnitPreferenceService.units,
      builder: (BuildContext context, UnitSystem units, _) {
        return SettingsChoiceBlock<UnitSystem>(
          title: 'Distance & speed units',
          options: const <UnitSystem, String>{UnitSystem.imperial: 'Miles', UnitSystem.metric: 'Kilometers'},
          selected: units,
          onChanged: UnitPreferenceService.setUnits,
        );
      },
    );
  }
}
