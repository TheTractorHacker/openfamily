import 'package:flutter/material.dart';

import '../services/e2ee/private_runtime.dart';
import '../services/processing/on_device_setting.dart';
import '../theme/app_theme.dart';
import 'circle_ds.dart';
import 'ds/ds.dart';

/// "Compute driving reports on this phone": off by default, with the battery and CPU warning.
/// Setting key: [OnDeviceReportsSetting.kvKey].
class OnDeviceReportsTile extends StatefulWidget {
  const OnDeviceReportsTile({super.key});

  @override
  State<OnDeviceReportsTile> createState() => _OnDeviceReportsTileState();
}

class _OnDeviceReportsTileState extends State<OnDeviceReportsTile> {
  bool? _on;

  @override
  void initState() {
    super.initState();
    OnDeviceReportsSetting.isOn(PrivateRuntime.instance.kv).then((bool v) {
      if (mounted) setState(() => _on = v);
    });
  }

  Future<void> _toggle(bool v) async {
    setState(() => _on = v);
    await OnDeviceReportsSetting.set(PrivateRuntime.instance.kv, v);
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        // 20 dp under the block before it, in a list with 12 dp gaps.
        const SizedBox(height: 8),
        const CircleSectionLabel('This phone'),
        const SizedBox(height: 8),
        DsRowGroup(metrics: DsRowMetrics.roomy, children: <Widget>[
          DsToggleRow(
            key: const ValueKey<String>('on-device-reports-switch'),
            leading: circleTile(context, OrbIcons.gaugeWide),
            title: 'Reports on this phone',
            subtitle: 'Uses battery. Works out your trips, driving figures and weekly summary here and shares them with '
                'your circle. When off, reports need the server.',
            value: _on ?? false,
            onChanged: _on == null ? null : _toggle,
          ),
        ]),
      ],
    );
  }
}
