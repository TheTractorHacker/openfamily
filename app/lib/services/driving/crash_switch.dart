import '../api_client.dart';
import 'driving_settings.dart';

/// Tells the server whether to run its own crash check (`PUT /crashes/settings`). Throws when it cannot be told.
typedef TellServerCrash = Future<void> Function(bool enabled);

Future<void> _tellServer(bool enabled) async {
  await ApiClient.putJson('/crashes/settings', body: <String, dynamic>{'enabled': enabled});
}

/// Turns crash detection on or off in both places it runs: on this phone and in the server's own check of the hard
/// stops it receives.
///
/// On: the server first, so a failure leaves this phone as it was. Off: this phone first, so it stops at once even when
/// the server cannot be told. Throws when the server could not be told.
Future<void> setCrashDetection(bool on, {TellServerCrash? tellServer}) async {
  final TellServerCrash tell = tellServer ?? _tellServer;
  if (on) {
    await tell(true);
    await DrivingSettings.setCrashEnabled(true);
  } else {
    await DrivingSettings.setCrashEnabled(false);
    await tell(false);
  }
}
