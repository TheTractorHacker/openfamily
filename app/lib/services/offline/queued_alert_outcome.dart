import 'dart:async';

import 'package:flutter/material.dart';

import '../../main.dart' show navigatorKey;
import '../../screens/help_alert_screen.dart';
import '../../screens/sos_screen.dart';
import '../../widgets/ds/ds.dart';
import '../../widgets/nobody_told.dart';
import '../alert_reach.dart';
import '../api_client.dart';
import 'offline_queue.dart';

/// An SOS or help alert that waited on this phone can go out after its screen was closed. When it then turns out
/// that nobody can be told, the person still believes help is on its way: this says so, wherever they are in the app.
class QueuedAlertOutcome {
  QueuedAlertOutcome._();

  /// Open screens; each answers whether it shows the end of this alert itself.
  static final List<bool Function(QueuedItem item)> screens = <bool Function(QueuedItem)>[];

  /// Hooked to the queue by `OfflineSync.start`.
  static void attach(OfflineQueue queue) {
    if (!queue.onDelivered.contains(_delivered)) queue.onDelivered.add(_delivered);
    if (!queue.onRejected.contains(_rejected)) queue.onRejected.add(_rejected);
  }

  static void _delivered(QueuedItem item, dynamic response) {
    if (nobodyTold(response)) _show(item, response is Map ? response['id'] : null, null);
  }

  static void _rejected(QueuedItem item, String reason, Object? error) {
    if (error != null && isNoCircleError(error)) _show(item, null, (error as ApiException).message);
  }

  static void _show(QueuedItem item, Object? alertId, String? reason) {
    final bool sos = item.path == '/alerts/sos';
    if (!sos && item.path != '/alerts/help') return;
    if (screens.any((bool Function(QueuedItem) f) => f(item))) return;
    // The SOS screen then offers "I'm safe" for it.
    if (sos && alertId is String && alertId.isNotEmpty) unawaited(SosScreen.remember(alertId, nobody: true));
    unawaited(navigatorKey.currentState?.push(MaterialPageRoute<void>(
      builder: (BuildContext context) => NobodyToldPage(
        pageTitle: sos ? 'SOS' : 'Help alert',
        reason: reason,
        lat: (item.body?['lat'] as num?)?.toDouble(),
        lon: (item.body?['lon'] as num?)?.toDouble(),
        smsText: sos ? SosScreen.contactText : HelpAlertScreen.contactText,
        footer: <Widget>[
          DsPillButton(label: 'Done', style: DsPillStyle.tonal, onPressed: () => Navigator.of(context).pop()),
        ],
      ),
    )));
  }
}
